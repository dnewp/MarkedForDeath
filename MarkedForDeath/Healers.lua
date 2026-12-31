local addonName, ns = ...

--[[
Healers: who heals what, and the line that tells the raid. Pure but for the last section: the
rows, the choices and the lines take their tables as arguments.

    Healers.Rows(members, jobs)     the healers here, each with a job
    Healers.Choices(members)        the jobs one can have: { value, label } list
    Healers.JobText(job)            "Tanks", "Raid", "Group 2", a tank's name
    Healers.Lines(rows)             what the callout posts
    Healers.SetJob(jobs, name, job)
    Healers.Now()                   Rows for this group and the saved jobs
    Healers.Call()                  posts them; returns DeathWatch.SayLines' plan

Saved per character: cdb.healers.jobs = { [name key] = job }, so a regular keeps their job from
week to week. job: "tank", "raid", "dispel", "g1" to "g8", "t:<tank's name>", or "off" (not
healing). A healer with no saved job heals the raid.
]]

ns.Healers = ns.Healers or {}
local Healers = ns.Healers

local Name = LibStub("LibICName-1.0")

local JOBS = { tank = "Tanks", raid = "Raid", dispel = "Dispels", off = "Not healing" }
local SEPARATOR = " / "    -- not |, which chat reads as the start of a code
local TITLE = "Healing: "

local function IsHealer(member) return member.role == "HEALER" end

-- First and last name, what a player is listed and saved under.
local function Whole(member) return member.display or member.name end

function Healers.JobText(job)
    if JOBS[job] then return JOBS[job] end
    local group = tostring(job):match("^g(%d)$")
    if group then return "Group " .. group end
    return tostring(job):match("^t:(.+)$") or JOBS.raid
end

-- Everyone whose group role is healer, and anyone else given a job by hand. Returns
-- { { name, short, class, job, byRole }, ... } by name; short: the first name, for chat, unless
-- two here share it.
function Healers.Rows(members, jobs)
    jobs = jobs or {}
    local out, same = {}, {}
    for _, m in ipairs(members or {}) do
        if m.name then same[m.name] = (same[m.name] or 0) + 1 end
    end
    for _, m in ipairs(members or {}) do
        local key = Name.Key(Whole(m))
        local job = key and jobs[key]
        if key and (job or IsHealer(m)) then
            out[#out + 1] = { name = Whole(m), short = same[m.name] == 1 and m.name or Whole(m), class = m.class,
                job = job or "raid", byRole = IsHealer(m) }
        end
    end
    table.sort(out, function(a, b) return a.name < b.name end)
    return out
end

function Healers.Choices(members)
    local out = { { "tank", "Tank healing" }, { "raid", "Raid healing" }, { "dispel", "Dispels" } }
    local tanks = {}
    for _, m in ipairs(members or {}) do
        if m.role == "TANK" and m.name then tanks[#tanks + 1] = m.name end
    end
    table.sort(tanks)
    for _, name in ipairs(tanks) do out[#out + 1] = { "t:" .. name, "Only " .. name } end
    local groups = math.min(8, math.ceil(#(members or {}) / 5))
    if groups > 1 then
        for g = 1, groups do out[#out + 1] = { "g" .. g, "Group " .. g } end
    end
    out[#out + 1] = { "off", "Not healing" }
    return out
end

-- "raid" is kept for a player whose role is not healer, or the row would vanish.
function Healers.SetJob(jobs, name, job)
    local key = Name.Key(name)
    if key then jobs[key] = job end
end

local function Order(job)
    if job == "tank" then return "1" end
    if job:find("^t:") then return "2" .. job end
    if job == "raid" then return "3" end
    if job:find("^g") then return "4" .. job end
    return "5"
end

-- "Healing: Tanks: Ann, Jam / Raid: Kim, Lee". Cut into lines between whole jobs, and inside
-- one only when its names alone are too long.
function Healers.Lines(rows)
    local names, jobs = {}, {}
    for _, row in ipairs(rows or {}) do
        if row.job ~= "off" then
            if not names[row.job] then
                names[row.job] = {}
                jobs[#jobs + 1] = row.job
            end
            table.insert(names[row.job], row.short or row.name)
        end
    end
    table.sort(jobs, function(a, b) return Order(a) < Order(b) end)
    local lines, current = {}, nil
    local function Put(text, joiner)
        if current and #current + #joiner + #text <= ns.Announce.MAX_BYTES then
            current = current .. joiner .. text
            return true
        end
        return false
    end
    for _, job in ipairs(jobs) do
        local title = Healers.JobText(job) .. ": "
        local part = title .. table.concat(names[job], ", ")
        if not Put(part, current == TITLE and "" or SEPARATOR) then
            if current then lines[#lines + 1] = current end
            current = nil
            for i, name in ipairs(names[job]) do
                if not Put(name, i == 1 and "" or ", ") then
                    if current then lines[#lines + 1] = current end
                    current = TITLE .. title .. name
                end
            end
        end
    end
    if current then lines[#lines + 1] = current end
    return lines
end

--------------------------------------------------------------------------------
-- The group and the saved jobs
--------------------------------------------------------------------------------

function Healers.Jobs()
    local cdb = ns.cdb
    if not cdb then return {} end
    if type(cdb.healers) ~= "table" then cdb.healers = {} end
    if type(cdb.healers.jobs) ~= "table" then cdb.healers.jobs = {} end
    return cdb.healers.jobs
end

function Healers.Members()
    local roster = ns.UI.ReadRoster()
    return roster and roster.members or {}
end

function Healers.Now()
    return Healers.Rows(Healers.Members(), Healers.Jobs())
end

function Healers.Call()
    local plan = ns.DeathWatch.SayLines(Healers.Lines(Healers.Now()), "healers")
    if plan.action ~= "send" then ns.Print("healers not called out: " .. tostring(plan.reason) .. ".") end
    return plan
end

ns.AddCommand("healers", "who heals what; call posts it to the group", function(rest)
    if tostring(rest or ""):lower():match("^%s*call") then
        Healers.Call()
    elseif ns.UI.Open then
        ns.UI.Open("healers")
    end
end, "healers [call]")

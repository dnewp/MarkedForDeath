local addonName, ns = ...

--[[
RosterApply: puts tonight's roster on the raid. The roster lane; design in
Docs/forever/specs/2026-11-10-mfd-roster-design.md ("The apply run", "Size choice").

When the group turns into a raid and the player leads, a popup asks which roster to use
tonight (10, 20 or 40). With one chosen, each run reads the raid, asks Roster.Diff what is
still wrong, and issues the first step not yet refused. It then waits for the client:
the next roster or loot method event re-reads, and a 3 second timer re-reads when none
comes. Master loot always goes to the raid leader (the only one the game takes), so a leader
who is handed the raid part way through is asked for a roster too. A step still needed after 3 tries is reported refused once and skipped until the
plan or the size changes. Each step that lands says so in one line.

Leader only, out of combat only: in combat the run holds, says so once, and goes on when
combat ends. With the watcher off, group moves run only for players not yet placed this
group, so a leader shuffling by hand is left alone; with it on, a player found out of
their group is moved back after 2 seconds, so a drag in progress is not fought.

    RosterApply.WAIT, MAX_TRIES, SETTLE, DRIFT_SETTLE
    RosterApply.NewTracker()        the retry bookkeeping (pure)
        tracker:Next(steps, now)    -> step to issue or nil, a refusal line or nil
        tracker:Done(steps)         -> steps issued earlier that the raid no longer needs
        tracker:Refuse(step, why)   -> the line for a step the client threw on
        tracker:Reset()
    RosterApply.Key(step), RosterApply.Describe(step)   (pure)

    RosterApply.ReadRaid()          the raid as Roster.Diff wants it, every value plain
    RosterApply.Tonight()           "10" | "20" | "40", false ("not tonight") or nil
    RosterApply.Choose(size)        set tonight's roster and run
    RosterApply.Run(reason)         one pass now
    RosterApply.ShowPopup(suggest)

Client calls (all confirmed on Forever 2026-11-10, Docs/client-reference.md):
GetRaidRosterInfo, PromoteToAssistant, SetPartyAssignment, C_PartyInfo.SetLootMethod and
GetLootMethod, SetLootThreshold and GetLootThreshold, SetRaidSubgroup, SwapRaidSubgroup.
]]

ns.RosterApply = ns.RosterApply or {}
local RosterApply = ns.RosterApply
local Roster = ns.Roster
local Restrict = LibStub("LibICRestrict-1.0")

RosterApply.WAIT = 3            -- seconds between tries of one step
RosterApply.MAX_TRIES = 3
RosterApply.SETTLE = 0.5        -- seconds a burst of roster events is gathered into one run
RosterApply.DRIFT_SETTLE = 2    -- seconds a moved player is left before being moved back

local THRESHOLD_NAME = { [2] = "uncommon (green)", [3] = "rare (blue)", [4] = "epic (purple)" }

--------------------------------------------------------------------------------
-- Pure
--------------------------------------------------------------------------------

function RosterApply.Key(step)
    return table.concat({ step.kind, tostring(step.name or step.value or ""), tostring(step.group or "") }, ":")
end

function RosterApply.Describe(step)
    local kind = step.kind
    if kind == "assist" then return "promote " .. step.name .. " to assistant" end
    if kind == "tank" then return "make " .. step.name .. " a Main Tank" end
    if kind == "loot" then return "set master loot to the raid leader, " .. step.name end
    if kind == "threshold" then return "set the loot threshold to " .. (THRESHOLD_NAME[step.value] or tostring(step.value)) end
    if kind == "move" then return "move " .. step.name .. " to group " .. step.group end
    if kind == "swap" then
        return "swap " .. step.name .. " into group " .. step.group .. " with " .. tostring(step.otherName or "a player there")
    end
    return kind
end

function RosterApply.NewTracker()
    local t = { issued = {}, refused = {} }

    function t:Next(steps, now)
        local report
        for _, step in ipairs(steps or {}) do
            local key = RosterApply.Key(step)
            if not self.refused[key] then
                local rec = self.issued[key]
                if not rec then
                    self.issued[key] = { at = now, tries = 1, step = step }
                    return step, report
                end
                if now - rec.at < RosterApply.WAIT then return nil, report end
                if rec.tries >= RosterApply.MAX_TRIES then
                    self.refused[key] = true
                    self.issued[key] = nil
                    report = report or ("couldn't " .. RosterApply.Describe(step)
                        .. ": the client didn't do it after " .. RosterApply.MAX_TRIES .. " tries.")
                else
                    rec.tries, rec.at = rec.tries + 1, now
                    return step, report
                end
            end
        end
        return nil, report
    end

    function t:Done(steps)
        local still = {}
        for _, step in ipairs(steps or {}) do still[RosterApply.Key(step)] = true end
        local done = {}
        for key, rec in pairs(self.issued) do
            if not still[key] then done[#done + 1] = rec.step; self.issued[key] = nil end
        end
        table.sort(done, function(a, b) return RosterApply.Key(a) < RosterApply.Key(b) end)
        return done
    end

    function t:Refuse(step, why)
        local key = RosterApply.Key(step)
        self.refused[key] = true
        self.issued[key] = nil
        return "couldn't " .. RosterApply.Describe(step) .. ": " .. tostring(why or "the client refused it") .. "."
    end

    function t:Reset()
        self.issued, self.refused = {}, {}
    end

    return t
end

--------------------------------------------------------------------------------
-- Reading the raid
--------------------------------------------------------------------------------

local function Call(fn, ...)
    if type(fn) ~= "function" then return nil end
    local ok, a, b, c, d, e, f, g, h, i, j, k, l = pcall(fn, ...)
    if not ok then return nil end
    return a, b, c, d, e, f, g, h, i, j, k, l
end

local R = function(v) return Restrict.Readable(v) end

function RosterApply.ReadRaid()
    local raid = { inRaid = Call(IsInRaid) == true, members = {} }
    if not raid.inRaid then return raid end
    local count = R(Call(GetNumGroupMembers)) or 0
    for i = 1, count do
        local name, rank, group, _, _, class, zone, online, _, role, isML, combatRole = Call(GetRaidRosterInfo, i)
        name = R(name)
        if type(name) == "string" and name ~= "" then
            local unit = "raid" .. i
            raid.members[#raid.members + 1] = {
                index = i, name = name, rank = R(rank) or 0, group = R(group), class = R(class),
                zone = R(zone), online = R(online) ~= false, mainTank = R(role) == "MAINTANK",
                isML = R(isML) == true, combatRole = R(combatRole),
                guid = R(Call(UnitGUID, unit)), visible = R(Call(UnitIsVisible, unit)) == true,
            }
        end
    end
    if C_PartyInfo and Enum and Enum.LootMethod then
        local method, _, raidIndex = Call(C_PartyInfo.GetLootMethod)
        method, raidIndex = R(method), R(raidIndex)
        raid.lootMethod = (method ~= nil and method == Enum.LootMethod.Masterlooter) and "master" or "other"
        raid.looterIndex = raidIndex
        if raidIndex == nil then
            for _, m in ipairs(raid.members) do
                if m.isML then raid.looterIndex = m.index end
            end
        end
    end
    raid.threshold = R(Call(GetLootThreshold))
    return raid
end

--------------------------------------------------------------------------------
-- Driver
--------------------------------------------------------------------------------

local KEY = "rosterapply"
local tracker = RosterApply.NewTracker()
local tonight = nil         -- "10" | "20" | "40" | false | nil
local wasRaid = false
local wasLeader = false     -- led the raid at the last roster event
local held = false          -- a run was held for combat
local notesSaid = {}        -- note text -> true, this group
local placed = {}           -- name key -> true once seen in their planned group, this group
local drift = {}            -- name key -> when first seen out of place after being placed
local generation = 0        -- a newer scheduled run cancels an older one
local popup

local function Settings()
    local s = ns.db and ns.db.settings
    if not s or s.enabled == false then return nil end
    return s.roster
end

local function Now() return R(Call(GetTime)) or 0 end
local function Leader() return Call(UnitIsGroupLeader, "player") == true end

function RosterApply.Tonight() return tonight end

local function Schedule(seconds, reason)
    generation = generation + 1
    local mine = generation
    C_Timer.After(seconds, function()
        if mine == generation then RosterApply.Run(reason) end
    end)
end

local function ForgetGroup()
    tonight, held = nil, false
    tracker:Reset()
    notesSaid, placed, drift = {}, {}, {}
end

-- Group steps the watcher setting allows now: off, only players never placed this
-- group; on, also players who drifted, once they have stayed out for DRIFT_SETTLE.
local function FilterGroupSteps(steps, watcher, now)
    local out, waiting = {}, false
    for _, step in ipairs(steps) do
        if step.kind == "move" or step.kind == "swap" then
            local key = Roster.NameKey(step.name)
            if not placed[key] then
                out[#out + 1] = step
            elseif watcher then
                drift[key] = drift[key] or now
                if now - drift[key] >= RosterApply.DRIFT_SETTLE then
                    out[#out + 1] = step
                else
                    waiting = true
                end
            end
        else
            out[#out + 1] = step
        end
    end
    return out, waiting
end

-- steps without the loot step, and whether anything now waits. Pure.
function RosterApply.WithoutLoot(steps, waiting)
    local out = {}
    for _, step in ipairs(steps) do
        if step.kind == "loot" then waiting = true else out[#out + 1] = step end
    end
    return out, waiting
end

local function AnyoneFighting(raid)
    for _, m in ipairs(raid.members) do
        if R(Call(UnitAffectingCombat, "raid" .. m.index)) == true then return true end
    end
    return false
end

-- Players seen in their planned group count as placed; a drift that fixed itself is forgotten.
local function MarkPlaced(r, raid)
    local want = {}
    for g = 1, Roster.GROUPS do
        for _, name in ipairs(r.groups[g] or {}) do want[Roster.NameKey(name) or ""] = g end
    end
    for _, m in ipairs(raid.members) do
        local key = Roster.NameKey(m.name)
        if key and want[key] and want[key] == m.group then
            placed[key] = true
            drift[key] = nil
        end
    end
end

function RosterApply.Run(reason)
    local s = Settings()
    if not s or s.apply == false or not tonight then return end
    local raid = RosterApply.ReadRaid()
    if not raid.inRaid or not Leader() then return end
    local r = ns.db.rosters and ns.db.rosters[tonight]
    if not r or Roster.IsEmpty(r) then return end
    if Restrict.InCombat() then
        if not held then ns.Print("holding roster changes until combat ends.") end
        held = true
        return
    end
    held = false
    local now = Now()
    local steps, notes = Roster.Diff(r, raid, { groups = true })
    for _, step in ipairs(tracker:Done(steps)) do
        ns.Print(RosterApply.Describe(step) .. ": done.")
    end
    MarkPlaced(r, raid)
    for _, note in ipairs(notes) do
        if not notesSaid[note] then notesSaid[note] = true; ns.Print(note .. ".") end
    end
    local allowed, waiting = FilterGroupSteps(steps, s.watcher ~= false, now)
    -- The client refuses a loot method while anyone in the raid is fighting: wait, not try.
    if AnyoneFighting(raid) then
        allowed, waiting = RosterApply.WithoutLoot(allowed, waiting)
    end
    local step, report = tracker:Next(allowed, now)
    if report then ns.Print(report) end
    if step then
        local ok, err = RosterApply.Issue(step)
        if not ok then ns.Print(tracker:Refuse(step, err)) end
        Schedule(RosterApply.WAIT, "retry")
    elseif waiting then
        Schedule(RosterApply.DRIFT_SETTLE, "drift")
    elseif next(tracker.issued) ~= nil then
        Schedule(RosterApply.WAIT, "retry")
    end
end

-- One client call for one step. Returns true, or false and why.
function RosterApply.Issue(step)
    local unit = step.index and ("raid" .. step.index)
    local fn, args
    if step.kind == "assist" then
        fn, args = PromoteToAssistant, { unit }
    elseif step.kind == "tank" then
        fn, args = SetPartyAssignment, { "MAINTANK", unit }
    elseif step.kind == "loot" then
        if not (C_PartyInfo and Enum and Enum.LootMethod) then return false, "this client has no master loot" end
        fn, args = C_PartyInfo.SetLootMethod, { Enum.LootMethod.Masterlooter, step.name }
    elseif step.kind == "threshold" then
        fn, args = SetLootThreshold, { step.value }
    elseif step.kind == "move" then
        fn, args = SetRaidSubgroup, { step.index, step.group }
    elseif step.kind == "swap" then
        fn, args = SwapRaidSubgroup, { step.index, step.other }
    end
    if type(fn) ~= "function" then return false, "this client has no call for it" end
    local ok, err = pcall(fn, unpack(args))
    if not ok then return false, "the client refused it (" .. tostring(err) .. ")" end
    return true
end

function RosterApply.Choose(size)
    tonight = size
    tracker:Reset()
    notesSaid = {}
    if popup then popup:Hide() end
    if size then
        local r = ns.db and ns.db.rosters and ns.db.rosters[size]
        if not r or Roster.IsEmpty(r) then
            ns.Print("the " .. size .. " roster is empty: set it up on the Roster tab (/mfd roster).")
        else
            ns.Print("using the " .. size .. " roster tonight.")
        end
        RosterApply.Run("chosen")
    elseif size == false then
        ns.Print("no roster tonight. /mfd roster size 10|20|40 picks one.")
    end
    if ns.UI and ns.UI.Changed then pcall(ns.UI.Changed, "roster") end
end

--------------------------------------------------------------------------------
-- The size popup
--------------------------------------------------------------------------------

local function BuildPopup()
    local W = LibStub("LibICWidgets-1.0")
    local p = W.Panel(UIParent, { name = "MarkedForDeathRosterPopup", width = 300, height = 96,
        strata = "DIALOG", movable = true, art = "window" })
    p:SetPoint("TOP", UIParent, "TOP", 0, -160)
    local title = W.Label(p, "Marked For Death: which roster tonight?", { font = "title", color = "accent" })
    title:SetPoint("TOPLEFT", p, "TOPLEFT", 10, -10)
    p.hint = W.Label(p, "", { font = "small", color = "textDim" })
    p.hint:SetWidth(280)
    p.hint:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -4)
    p.sizes = {}
    local x = 10
    for _, size in ipairs(Roster.SIZES) do
        local b = W.Button(p, size, 52, 22, { onClick = function() RosterApply.Choose(size) end })
        b:SetPoint("BOTTOMLEFT", p, "BOTTOMLEFT", x, 10)
        p.sizes[size] = b
        x = x + 58
    end
    local no = W.Button(p, "Not tonight", 100, 22, { kind = "flat", onClick = function() RosterApply.Choose(false) end })
    no:SetPoint("BOTTOMRIGHT", p, "BOTTOMRIGHT", -10, 10)
    if type(UISpecialFrames) == "table" then table.insert(UISpecialFrames, "MarkedForDeathRosterPopup") end
    p:Hide()
    return p
end

function RosterApply.ShowPopup(suggest)
    if IC_HEADLESS then return end
    popup = popup or BuildPopup()
    for size, b in pairs(popup.sizes) do
        b.icKind = (size == suggest) and "accent" or "normal"
    end
    LibStub("LibICWidgets-1.0").Repaint()
    popup.hint:SetText(suggest and ("This raid is a " .. suggest .. "-player raid.")
        or "Loot, assists and groups follow it. Esc: later.")
    popup:Show()
end

--------------------------------------------------------------------------------
-- Events
--------------------------------------------------------------------------------

local settling = false
local function OnRoster()
    local inRaid = Call(IsInRaid) == true
    local inGroup = Call(IsInGroup) == true
    if not inGroup then
        if wasRaid or tonight ~= nil then ForgetGroup() end
        wasRaid, wasLeader = false, false
        if popup then popup:Hide() end
        return
    end
    -- Asked when the raid forms, and when lead is passed to this player: master loot follows
    -- the leader, so whoever gives out loot takes lead part way through a night.
    local leads = inRaid and Leader()
    if leads and not wasLeader and tonight == nil then
        local s = Settings()
        if s and s.apply ~= false then RosterApply.ShowPopup(nil) end
    end
    wasRaid, wasLeader = inRaid, leads
    if settling then return end
    settling = true
    C_Timer.After(RosterApply.SETTLE, function()
        settling = false
        RosterApply.Run("roster")
    end)
end

local function OnZone()
    local where = ns.Attendance and ns.Attendance.Where and ns.Attendance.Where() or {}
    if where.kind ~= "raid" or not Leader() then return end
    local s = Settings()
    if not s or s.apply == false then return end
    local size = Roster.SizeFor(where.maxPlayers)
    if size and tonight ~= false and tonight ~= size then RosterApply.ShowPopup(size) end
end

local function OnCombatEnd()
    if held then RosterApply.Run("after combat") end
end

ns.AddCommand("roster", "the raid roster: open the tab; apply; on or off; size 10|20|40",
    function(rest)
        local word, arg = (rest or ""):match("^%s*(%S*)%s*(%S*)")
        word = string.lower(word or "")
        local s = ns.db and ns.db.settings and ns.db.settings.roster
        if word == "" then
            if ns.UI and ns.UI.Open then ns.UI.Open("roster") end
        elseif word == "apply" then
            tracker:Reset()
            notesSaid = {}
            if not tonight then ns.Print("pick tonight's roster first: /mfd roster size 10|20|40.") return end
            RosterApply.Run("by hand")
        elseif (word == "on" or word == "off") and s then
            s.apply = word == "on"
            ns.Print("roster apply is " .. word .. ".")
            if ns.UI and ns.UI.Changed then pcall(ns.UI.Changed, "roster") end
        elseif word == "size" and Roster.IsSize(arg) then
            RosterApply.Choose(arg)
        else
            ns.Print("use /mfd roster, /mfd roster apply, /mfd roster on|off, or /mfd roster size 10|20|40.")
        end
    end, "roster [apply|on|off|size 10|20|40]")

local function TeamLine(db, size)
    local r = db.rosters and db.rosters[size]
    if type(r) ~= "table" or r.teamId == nil then return size .. ": no team" end
    return size .. ": " .. (r.teamName and (r.teamName .. " (" .. r.teamId .. ")") or tostring(r.teamId))
end

-- The guild's inbox entry for the player, or nil and nil.
local function InboxGuild()
    local ok, name = pcall(GetGuildInfo, "player")
    if not ok or type(name) ~= "string" or name == "" then return nil, nil end
    if not (ns.Inbox and ns.Inbox.Guild) then return nil, name end
    local okG, guild = pcall(ns.Inbox.Guild, name)
    return okG and guild or nil, name
end

local NO_TEAMS = "no teams from Logs Forever yet: the companion's inbox brings them."

local function TeamList(db)
    for _, size in ipairs(Roster.SIZES) do ns.Print(TeamLine(db, size)) end
    local guild = InboxGuild()
    local teams = guild and guild.teams
    if type(teams) ~= "table" or #teams == 0 then ns.Print(NO_TEAMS) return end
    local parts = {}
    for _, team in ipairs(teams) do parts[#parts + 1] = tostring(team.name) .. " (" .. team.id .. ")" end
    ns.Print("Teams on Logs Forever: " .. table.concat(parts, ", "))
end

local function TeamBind(db, want)
    local id, name
    if want.kind == "none" then
        id = nil
    else
        local guild, guildName = InboxGuild()
        if guild then
            local team = Roster.FindTeam(guild.teams, want)
            if not team then
                ns.Print("no team " .. tostring(want.id or want.name) .. " on Logs Forever for " .. tostring(guildName))
                return
            end
            id, name = team.id, team.name
        elseif want.kind == "id" then
            id = want.id   -- no inbox to name it: the number alone binds
        else
            ns.Print("no team " .. want.name .. " on Logs Forever" .. (guildName and (" for " .. guildName) or "")
                .. ": the companion's inbox brings the names.")
            return
        end
    end
    db.rosters = db.rosters or {}
    if want.kind == "none" and not db.rosters[want.size] then
        ns.Print(TeamLine(db, want.size))
        return
    end
    local r = db.rosters[want.size] or Roster.Empty()
    r.teamId, r.teamName = id, Roster.TeamName(name)
    db.rosters[want.size] = r
    ns.Print(TeamLine(db, want.size))
    if ns.UI and ns.UI.Changed then pcall(ns.UI.Changed, "roster") end
end

ns.AddCommand("team", "bind a roster to a Logs Forever team", function(rest)
    local db = ns.db
    if not db then return end
    local want = Roster.ParseTeamArgs(rest)
    if not want then
        ns.Print("use /mfd team, /mfd team 10|20|40 <team id or name>, or /mfd team 10|20|40 none.")
    elseif want.kind == "list" then
        TeamList(db)
    else
        TeamBind(db, want)
    end
end, "team [10|20|40] [team id, name or none]")

ns.OnReady("rosterapply", function()
    if IC_HEADLESS then return end
    wasRaid = Call(IsInRaid) == true
    wasLeader = wasRaid and Leader()
    ns.Events.On("GROUP_ROSTER_UPDATE", KEY, OnRoster)
    ns.Events.On("PLAYER_REGEN_ENABLED", KEY, OnCombatEnd)
    ns.Events.On("PLAYER_ENTERING_WORLD", KEY, OnZone)
    -- Not probed here, though other addons use it on this client; without it the 3 second
    -- timer re-reads as before.
    pcall(ns.Events.On, "PARTY_LOOT_METHOD_CHANGED", KEY, function()
        if tonight then Schedule(RosterApply.SETTLE, "loot method") end
    end)
end)

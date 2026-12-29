local addonName, ns = ...

--[[
Roster: a raid's setup plan and what it takes to get there. Pure: no client call, ever.
Design: Docs/forever/specs/2026-11-10-mfd-roster-design.md.

A roster is one of three, by raid size ("10", "20", "40"), and says whether to set master
loot, the loot threshold, the assistants, the Main Tanks and each player's group:

    { lootMaster = "Raid leader" | nil, lootThreshold = "uncommon" | "rare" | "epic",
      assists = { names }, tanks = { names }, groups = { { names, at most 5 } x 8 },
      enchanter = name | nil, lootMode = "roll" | "council",
      council = { names }, councilRanks = { guild rank indexes },
      teamId = whole number >= 1 | nil, teamName = text | nil }

lootMaster set means "use master loot"; nil leaves the loot method alone. The game lets only
the raid leader be master looter (Dillon, 2026-12-29), so Diff always sets it on the leader.
The field stays a name because plan files and older rosters hold one: Roster.LEADER is what
MFD writes now, and any other name is read as "master loot, please" with a note that it
cannot go to them.

enchanter, lootMode, council and councilRanks are the loot design's additions
(Docs/forever/specs/2026-11-10-mfd-loot-design.md): who "Send to enchanter" gives to, the
default way to decide an item, and who sits on the loot council. All are optional in a file.

teamId and teamName bind the roster to one raid team on Logs Forever (the companion's inbox
lists them). teamId is a whole number from 1: anything else refuses the roster. teamName is
only a label (1 to 64 bytes, no "|", no control byte): a bad one is dropped, the roster kept.
Roster.Empty sets neither.

Names are the full two-part Forever name as the game shows it; they are compared through
NameKey (LibICName), so case, spacing, "First-Surname" and a "-Realm" suffix never stop a match.

    Roster.SIZES                    { "10", "20", "40" }
    Roster.THRESHOLD                { uncommon = 2, rare = 3, epic = 4 }
    Roster.NameKey(name)            the comparable form of a name, or nil
    Roster.Empty()                  a new empty roster
    Roster.Check(r)                 a checked copy, or nil and why
    Roster.IsEmpty(r)               nobody and nothing named
    Roster.LootByLeader(r)          master loot is on, with no older name in the field
    Roster.SizeFor(maxPlayers)      the roster an instance of that size uses, or nil
    Roster.TeamFor(db, maxPlayers)  teamId, teamName of that roster, or nil
    Roster.ParseTeamArgs(text)      /mfd team's words: { kind = list | none | id | name, ... }, or nil
    Roster.FindTeam(teams, parsed)  the inbox team an id or name picks, or nil
    Roster.Diff(r, raid, opts)      steps, notes: what to change, in order
    Roster.Snapshot(raid)           the live raid as a roster

`raid` is what RosterApply reads: { members = { { index, name, rank, group, online,
mainTank, isML } }, lootMethod = "master" | other, looterIndex, threshold }. A step is
{ kind = "assist" | "tank" | "loot" | "threshold" | "move" | "swap", index, name, group,
other, method, value }.
]]

ns.Roster = ns.Roster or {}
local Roster = ns.Roster
local Util = LibStub("LibICUtil-1.0")
local Name = LibStub("LibICName-1.0")

Roster.SIZES = { "10", "20", "40" }
Roster.GROUPS = 8
Roster.GROUP_SIZE = 5
Roster.THRESHOLD = { uncommon = 2, rare = 3, epic = 4 }
Roster.DEFAULT_THRESHOLD = "rare"
Roster.LOOT_MODES = { roll = true, council = true }
Roster.DEFAULT_LOOT_MODE = "roll"
Roster.LEADER = "Raid leader"   -- lootMaster as MFD writes it
Roster.MAX_RANK = 9         -- guild rank indexes run 0 (guild master) to 9

local THRESHOLD_NAME = { [2] = "uncommon", [3] = "rare", [4] = "epic" }

function Roster.IsSize(size)
    return size == "10" or size == "20" or size == "40"
end

function Roster.NameKey(name)
    return Name.Key(name)
end

function Roster.Empty()
    local r = { lootMaster = nil, lootThreshold = Roster.DEFAULT_THRESHOLD, assists = {}, tanks = {}, groups = {},
        enchanter = nil, lootMode = Roster.DEFAULT_LOOT_MODE, council = {}, councilRanks = {} }
    for g = 1, Roster.GROUPS do r.groups[g] = {} end
    return r
end

-- A list of names, trimmed, blanks dropped, repeats dropped. Nil when `list` is not a table.
local function Names(list)
    if list == nil then return {} end
    if type(list) ~= "table" then return nil end
    local out, seen = {}, {}
    for _, name in ipairs(list) do
        if type(name) ~= "string" then return nil end
        local key = Roster.NameKey(name)
        if key and not seen[key] then
            seen[key] = true
            out[#out + 1] = Util.Trim(name):gsub("%s+", " ")
        end
    end
    return out
end

Roster.MAX_TEAM_NAME = 64   -- bytes

-- A team name as kept: trimmed, spaces collapsed, 1 to 64 bytes, no "|" and no control
-- byte. Anything else is nil (a label is never worth refusing a roster for).
function Roster.TeamName(name)
    if type(name) ~= "string" or name:find("|", 1, true) or name:find("[%z-]") then return nil end
    local text = Util.Trim(name):gsub("%s+", " ")
    if #text < 1 or #text > Roster.MAX_TEAM_NAME then return nil end
    return text
end

function Roster.Check(r)
    if type(r) ~= "table" then return nil, "a roster is a table" end
    local out = Roster.Empty()
    if r.lootMaster ~= nil then
        if type(r.lootMaster) ~= "string" then return nil, "the loot master is not a name" end
        if Roster.NameKey(r.lootMaster) then out.lootMaster = (Util.Trim(r.lootMaster):gsub("%s+", " ")) end
    end
    local threshold = r.lootThreshold or Roster.DEFAULT_THRESHOLD
    if not Roster.THRESHOLD[threshold] then
        return nil, "the loot threshold '" .. tostring(threshold) .. "' is not uncommon, rare or epic"
    end
    out.lootThreshold = threshold
    out.assists = Names(r.assists)
    if not out.assists then return nil, "assistants should be a list of names" end
    out.tanks = Names(r.tanks)
    if not out.tanks then return nil, "tanks should be a list of names" end
    if r.enchanter ~= nil then
        if type(r.enchanter) ~= "string" then return nil, "the enchanter is not a name" end
        if Roster.NameKey(r.enchanter) then out.enchanter = (Util.Trim(r.enchanter):gsub("%s+", " ")) end
    end
    local mode = r.lootMode or Roster.DEFAULT_LOOT_MODE
    if not Roster.LOOT_MODES[mode] then return nil, "the loot mode '" .. tostring(mode) .. "' is not roll or council" end
    out.lootMode = mode
    if r.teamId ~= nil then
        if type(r.teamId) ~= "number" or r.teamId % 1 ~= 0 or r.teamId < 1 then
            return nil, "the team id should be a whole number from 1"
        end
        out.teamId = r.teamId
    end
    out.teamName = Roster.TeamName(r.teamName)
    out.council = Names(r.council)
    if not out.council then return nil, "the council should be a list of names" end
    local ranks = r.councilRanks or {}
    if type(ranks) ~= "table" then return nil, "council ranks should be a list of rank numbers" end
    local seenRank = {}
    for _, rank in ipairs(ranks) do
        if type(rank) ~= "number" or rank % 1 ~= 0 or rank < 0 or rank > Roster.MAX_RANK then
            return nil, "a council rank should be a whole number from 0 to " .. Roster.MAX_RANK
        end
        if not seenRank[rank] then
            seenRank[rank] = true
            out.councilRanks[#out.councilRanks + 1] = rank
        end
    end
    table.sort(out.councilRanks)

    local groups = r.groups or {}
    if type(groups) ~= "table" then return nil, "groups should be a list" end
    if #groups > Roster.GROUPS then return nil, "a raid has only 8 groups" end
    local where = {}
    for g = 1, Roster.GROUPS do
        local names = Names(groups[g])
        if not names then return nil, "group " .. g .. " should be a list of names" end
        if #names > Roster.GROUP_SIZE then return nil, "group " .. g .. " has more than 5 names" end
        for _, name in ipairs(names) do
            local key = Roster.NameKey(name)
            if where[key] then
                return nil, where[key].name .. " is in group " .. where[key].group .. " and group " .. g
            end
            where[key] = { name = name, group = g }
        end
        out.groups[g] = names
    end
    return out
end

-- Whether the roster's master loot goes to whoever leads, with no older name kept in it.
function Roster.LootByLeader(r)
    return type(r) == "table" and Roster.NameKey(r.lootMaster) == Roster.NameKey(Roster.LEADER)
end

function Roster.IsEmpty(r)
    if type(r) ~= "table" then return true end
    if Roster.NameKey(r.lootMaster) then return false end
    if #(r.assists or {}) > 0 or #(r.tanks or {}) > 0 then return false end
    for g = 1, Roster.GROUPS do
        if #((r.groups or {})[g] or {}) > 0 then return false end
    end
    return true
end

function Roster.SizeFor(maxPlayers)
    if type(maxPlayers) ~= "number" or maxPlayers <= 0 then return nil end
    if maxPlayers <= 10 then return "10" end
    if maxPlayers <= 25 then return "20" end
    return "40"
end

-- The team of the roster an instance of `maxPlayers` uses: teamId, teamName. Nil when that
-- roster is not there or has no team.
function Roster.TeamFor(db, maxPlayers)
    local size = Roster.SizeFor(maxPlayers)
    local r = size and type(db) == "table" and type(db.rosters) == "table" and db.rosters[size]
    if type(r) ~= "table" or r.teamId == nil then return nil end
    return r.teamId, r.teamName
end

local function Collapse(text)
    return (Util.Trim(text):gsub("%s+", " "))
end

-- "", "<size> none", "<size> <number>" or "<size> <name>". Nil when it is none of these.
function Roster.ParseTeamArgs(text)
    text = Collapse(tostring(text or ""))
    if text == "" then return { kind = "list" } end
    local size, value = text:match("^(%S+)%s+(.+)$")
    if not size or not Roster.IsSize(size) then return nil end
    if value:lower() == "none" then return { kind = "none", size = size } end
    local id = value:match("^%d+$") and tonumber(value)
    if id then
        if id < 1 then return nil end
        return { kind = "id", size = size, id = id }
    end
    return { kind = "name", size = size, name = value }
end

-- The team in `teams` (the inbox guild's list) that `parsed` (from ParseTeamArgs) names.
function Roster.FindTeam(teams, parsed)
    if type(teams) ~= "table" or type(parsed) ~= "table" then return nil end
    local want = parsed.kind == "name" and Collapse(parsed.name):lower() or nil
    for _, team in ipairs(teams) do
        if parsed.kind == "id" and team.id == parsed.id then return team end
        if want and type(team.name) == "string" and Collapse(team.name):lower() == want then return team end
    end
end

--------------------------------------------------------------------------------
-- Diff
--------------------------------------------------------------------------------

-- Online members by name key.
local function Present(raid)
    local byKey = {}
    for _, m in ipairs(raid.members or {}) do
        local key = Roster.NameKey(m.name)
        if key and m.online ~= false then byKey[key] = m end
    end
    return byKey
end

-- The groups half: one step at a time against a working copy of who sits where, so two
-- moves never both count on the same free place.
local function GroupSteps(r, raid, steps)
    local planned = {}       -- name key -> group
    local order = {}         -- name keys in plan order
    for g = 1, Roster.GROUPS do
        for _, name in ipairs((r.groups or {})[g] or {}) do
            local key = Roster.NameKey(name)
            if key then planned[key] = g; order[#order + 1] = key end
        end
    end
    local at = {}            -- raid index -> group, every member (offline ones hold a place)
    local keyOf = {}         -- raid index -> name key
    local indexOf = {}       -- name key -> raid index, online members only
    local indices = {}
    for _, m in ipairs(raid.members or {}) do
        at[m.index] = m.group
        keyOf[m.index] = Roster.NameKey(m.name)
        if keyOf[m.index] and m.online ~= false then indexOf[keyOf[m.index]] = m.index end
        indices[#indices + 1] = m.index
    end
    table.sort(indices)
    local nameOf = {}
    for _, m in ipairs(raid.members or {}) do nameOf[m.index] = m.name end

    for _, key in ipairs(order) do
        local index = indexOf[key]
        local want = planned[key]
        if index and at[index] ~= want then
            local count, best, fallback, any = 0, nil, nil, nil
            for _, i in ipairs(indices) do
                if at[i] == want then
                    count = count + 1
                    local theirs = planned[keyOf[i] or ""]
                    if theirs ~= want then
                        if theirs == at[index] and not best then best = i end
                        if theirs == nil and not fallback then fallback = i end
                        if not any then any = i end
                    end
                end
            end
            if count < Roster.GROUP_SIZE then
                steps[#steps + 1] = { kind = "move", index = index, name = nameOf[index], group = want }
                at[index] = want
            else
                local other = best or fallback or any
                if other then
                    steps[#steps + 1] = { kind = "swap", index = index, name = nameOf[index], group = want,
                        other = other, otherName = nameOf[other] }
                    at[other], at[index] = at[index], want
                end
                -- No `other` cannot happen: Check allows at most 5 names per group and this
                -- player is one of them, so a full group holds someone not planned there.
            end
        end
    end
end

local function Leader(raid)
    for _, m in ipairs(raid.members or {}) do
        if m.rank == 2 then return m end
    end
    return nil
end

function Roster.Diff(r, raid, opts)
    local steps, notes = {}, {}
    opts = opts or {}
    raid = raid or {}
    r = r or Roster.Empty()
    local here = Present(raid)

    for _, name in ipairs(r.assists or {}) do
        local m = here[Roster.NameKey(name) or ""]
        if m and (m.rank or 0) == 0 then
            steps[#steps + 1] = { kind = "assist", index = m.index, name = m.name }
        end
    end
    for _, name in ipairs(r.tanks or {}) do
        local m = here[Roster.NameKey(name) or ""]
        if m and m.mainTank ~= true then
            steps[#steps + 1] = { kind = "tank", index = m.index, name = m.name }
        end
    end
    if Roster.NameKey(r.lootMaster) then
        -- The game takes only the raid leader as master looter, so a name here says that the
        -- roster wants master loot, never who gets it.
        local leader = Leader(raid)
        if leader then
            if raid.lootMethod ~= "master" or raid.looterIndex ~= leader.index then
                steps[#steps + 1] = { kind = "loot", index = leader.index, name = leader.name, method = "master" }
            end
            if not Roster.LootByLeader(r) and Roster.NameKey(r.lootMaster) ~= Roster.NameKey(leader.name) then
                notes[#notes + 1] = "the game only lets the raid leader be master looter, so master loot goes to "
                    .. leader.name .. ", not " .. r.lootMaster .. ". To have " .. r.lootMaster
                    .. " give out loot, pass them raid lead"
            end
        end
    end
    local want = Roster.THRESHOLD[r.lootThreshold or Roster.DEFAULT_THRESHOLD]
    if want and raid.threshold ~= nil and raid.threshold ~= want then
        steps[#steps + 1] = { kind = "threshold", value = want }
    end
    if opts.groups then GroupSteps(r, raid, steps) end
    return steps, notes
end

--------------------------------------------------------------------------------
-- Snapshot
--------------------------------------------------------------------------------

function Roster.Snapshot(raid)
    local r = Roster.Empty()
    local members = {}
    for _, m in ipairs((raid or {}).members or {}) do members[#members + 1] = m end
    table.sort(members, function(a, b) return (a.index or 0) < (b.index or 0) end)
    for _, m in ipairs(members) do
        if Roster.NameKey(m.name) then
            local g = r.groups[m.group]
            if g and #g < Roster.GROUP_SIZE then g[#g + 1] = m.name end
            if m.rank == 1 then r.assists[#r.assists + 1] = m.name end
            if m.mainTank == true then r.tanks[#r.tanks + 1] = m.name end
        end
    end
    if raid and raid.lootMethod == "master" then r.lootMaster = Roster.LEADER end
    r.lootThreshold = THRESHOLD_NAME[raid and raid.threshold] or Roster.DEFAULT_THRESHOLD
    return r
end

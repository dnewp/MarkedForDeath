local addonName, ns = ...

--[[
Tests_Roster: cases for the roster lane's pure halves: Roster, the v4 plan file, Invite,
Attendance and RosterApply's tracker. Every case builds its own tables; none touches the
saved ones or the real globals.
]]

local T = ns.Tests
local Roster = ns.Roster
local Schema = ns.Schema

-- A raid member as RosterApply reads one.
local function M(index, name, group, extra)
    local m = { index = index, name = name, group = group, rank = 0, online = true }
    for k, v in pairs(extra or {}) do m[k] = v end
    return m
end

local function Kinds(steps)
    local out = {}
    for i, s in ipairs(steps) do out[i] = s.kind end
    return table.concat(out, ",")
end

local function Has(list, text)
    for _, line in ipairs(list) do
        if line:find(text, 1, true) then return true end
    end
    return false
end

-- A roster with the given fields over Roster.Empty().
local function R(fields)
    local r = Roster.Empty()
    for k, v in pairs(fields or {}) do r[k] = v end
    return r
end

--------------------------------------------------------------------------------
-- Schema and Roster
--------------------------------------------------------------------------------

T.Case("Schema: roster defaults", function()
    local db = Schema.Boot({})
    local s = db.settings.roster
    T.Eq(s.apply, true, "apply on")
    T.Eq(s.watcher, true, "watcher on")
    T.Eq(s.invite.on, true, "auto-invite on")
    T.Eq(s.invite.keyword, "inv", "keyword inv")
    T.Eq(s.invite.guild, true, "guild members")
    T.Eq(s.invite.friends, true, "and friends")
    T.Eq(s.invite.anyone, false, "not anyone")
    T.Eq(type(db.rosters), "table", "a roster table")
    T.Eq(type(db.attendance.nights), "table", "an attendance list")
end)

T.Case("Roster.NameKey: case, spaces and a realm suffix do not matter", function()
    T.Eq(Roster.NameKey(" Arlyn  Stone "), "arlyn stone", "trimmed and collapsed")
    T.Eq(Roster.NameKey("Arlyn Stone-ClassicBetaPvE2"), "arlyn stone", "realm dropped")
    T.Eq(Roster.NameKey(""), nil, "empty")
    T.Eq(Roster.NameKey(nil), nil, "nil")
end)

T.Case("Roster.Check: the loot fields (enchanter, mode, council, council ranks)", function()
    local r = Roster.Check({ enchanter = "  Dee  Chanter ", lootMode = "council",
        council = { "Arlyn Stone", "arlyn stone", "Bo" }, councilRanks = { 1, 0, 1 } })
    T.Eq(r.enchanter, "Dee Chanter", "the enchanter, tidied")
    T.Eq(r.lootMode, "council", "the mode")
    T.Eq(#r.council, 2, "a repeat dropped")
    T.Eq(table.concat(r.councilRanks, ","), "0,1", "ranks sorted, repeats dropped")
    local plain = Roster.Check({})
    T.Eq(plain.lootMode, "roll", "roll by default")
    T.Eq(#plain.council, 0, "no council by default")
    T.Eq(plain.enchanter, nil, "no enchanter by default")
    T.Eq((Roster.Check({ lootMode = "dkp" })), nil, "an unknown mode")
    T.Eq((Roster.Check({ councilRanks = { 12 } })), nil, "a rank past 9")
    T.Eq((Roster.Check({ enchanter = 5 })), nil, "an enchanter that is not a name")
end)

T.Case("Roster.Check refuses a name twice, a full group and a bad threshold", function()
    local r = R({ groups = { { "A B" }, { "a b" }, {}, {}, {}, {}, {}, {} } })
    local ok, why = Roster.Check(r)
    T.Eq(ok, nil, "a name in two groups")
    T.True(why and why:find("A B", 1, true), "the reason names them")
    local six = R()
    six.groups[1] = { "A", "B", "C", "D", "E", "F" }
    T.Eq((Roster.Check(six)), nil, "six names in one group")
    T.Eq((Roster.Check(R({ lootThreshold = "legendary" }))), nil, "an unknown threshold")
    local good = Roster.Check(R({ lootMaster = " Arlyn Stone ", assists = { "B C" } }))
    T.True(good ~= nil, "a good roster")
    T.Eq(good.lootMaster, "Arlyn Stone", "names trimmed")
end)

T.Case("Roster.SizeFor: instance size to roster size", function()
    T.Eq(Roster.SizeFor(10), "10", "10")
    T.Eq(Roster.SizeFor(20), "20", "20")
    T.Eq(Roster.SizeFor(25), "20", "25 uses the 20 roster")
    T.Eq(Roster.SizeFor(40), "40", "40")
    T.Eq(Roster.SizeFor(0), nil, "0")
    T.Eq(Roster.SizeFor(nil), nil, "nil")
end)

T.Case("Roster.Diff: every step, in order", function()
    local r = R({ lootMaster = Roster.LEADER, assists = { "Ass Ist" }, tanks = { "Tan K" } })
    r.groups[2] = { "Mov Er" }
    local raid = {
        members = { M(1, "Ass Ist", 1), M(2, "Tan K", 1), M(3, "Lead Er", 1, { rank = 2 }), M(4, "Mov Er", 1) },
        lootMethod = "group", threshold = 2,
    }
    local steps = Roster.Diff(r, raid, { groups = true })
    T.Eq(Kinds(steps), "assist,tank,loot,threshold,move", "assist, tank, loot, threshold, groups")
end)

T.Case("Roster.Diff: master loot always goes to the raid leader", function()
    local raid = { members = { M(1, "Loot Er", 1), M(2, "Lead Er", 1, { rank = 2 }) }, lootMethod = "group", threshold = 3 }
    local steps, notes = Roster.Diff(R({ lootMaster = Roster.LEADER }), raid, {})
    T.Eq(Kinds(steps), "loot", "one loot step")
    T.Eq(steps[1].name, "Lead Er", "the leader")
    T.Eq(steps[1].index, 2, "by raid index")
    T.Eq(steps[1].method, "master", "master loot")
    T.Eq(#notes, 0, "nothing to say")

    steps, notes = Roster.Diff(R({ lootMaster = "loot er" }), raid, {})
    T.Eq(steps[1].name, "Lead Er", "an older roster's name is not tried: the game refuses it")
    T.Eq(#notes, 1, "and it says so")
    T.True(notes[1]:find("only lets the raid leader", 1, true) ~= nil, "in plain words")
    T.True(notes[1]:find("pass them raid lead", 1, true) ~= nil, "with the way round it")
    T.Eq(select(2, Roster.Diff(R({ lootMaster = "Lead-Er" }), raid, {}))[1], nil, "the name is the leader: no note")

    raid.lootMethod, raid.looterIndex = "master", 2
    T.Eq(#Roster.Diff(R({ lootMaster = Roster.LEADER }), raid, {}), 0, "already right")
    raid.looterIndex = 1
    T.Eq(Roster.Diff(R({ lootMaster = Roster.LEADER }), raid, {})[1].name, "Lead Er", "lead moved: master loot follows")
    T.Eq(#Roster.Diff(R(), raid, {}), 0, "master loot off: the loot method is left alone")
    raid.members[2].rank = 0
    T.Eq(#Roster.Diff(R({ lootMaster = Roster.LEADER }), raid, {}), 0, "no leader read: nothing tried")
end)

T.Case("RosterApply.WithoutLoot: a fight in the raid holds only the loot method", function()
    local out, waiting = ns.RosterApply.WithoutLoot({ { kind = "assist" }, { kind = "loot" }, { kind = "move" } }, false)
    T.Eq(Kinds(out), "assist,move", "the rest goes on")
    T.Eq(waiting, true, "and it looks again")
    out, waiting = ns.RosterApply.WithoutLoot({ { kind = "move" } }, false)
    T.Eq(waiting, false, "no loot step: nothing waits")
end)

T.Case("Roster.Diff: threshold", function()
    local steps = Roster.Diff(R(), { members = {}, lootMethod = "master", threshold = 2 }, {})
    T.Eq(steps[1].kind, "threshold", "a threshold step")
    T.Eq(steps[1].value, 3, "rare is 3")
end)

T.Case("Roster.Diff: moves into room, swaps into a full group", function()
    local r = R()
    r.groups[4] = { "P1" }
    local raid = { members = { M(1, "P1", 1) }, lootMethod = "master", threshold = 3 }
    local steps = Roster.Diff(r, raid, { groups = true })
    T.Eq(Kinds(steps), "move", "room: move")
    T.Eq(steps[1].group, 4, "to group 4")
    T.Eq(steps[1].index, 1, "raid index 1")

    for i = 2, 6 do raid.members[i] = M(i, "X" .. i, 4) end
    steps = Roster.Diff(r, raid, { groups = true })
    T.Eq(Kinds(steps), "swap", "full: swap")
    T.Eq(steps[1].other, 2, "with the first member of group 4 not planned there")
end)

T.Case("Roster.Diff: a swap prefers the occupant planned for the mover's group", function()
    -- X6 sits in 4, planned for 1. Group 1 is full: P1 (planned for 4) and four unplanned.
    local r = R()
    r.groups[1] = { "X6" }
    r.groups[4] = { "P1" }
    local raid = { members = { M(1, "P1", 1), M(2, "U2", 1), M(3, "U3", 1), M(4, "U4", 1), M(5, "U5", 1),
        M(6, "X6", 4) }, lootMethod = "master", threshold = 3 }
    local steps, notes = Roster.Diff(r, raid, { groups = true })
    T.Eq(Kinds(steps), "swap", "one swap fixes both")
    T.Eq(steps[1].index, 6, "X6")
    T.Eq(steps[1].other, 1, "with P1, who belongs in group 4")
    T.Eq(#notes, 0, "no notes")
end)

T.Case("Roster.Diff: nothing to do when everyone is placed", function()
    local r = R()
    r.groups[4] = { "X2", "X3" }
    local raid = { members = { M(2, "X2", 4), M(3, "X3", 4), M(4, "Free", 7) }, lootMethod = "master", threshold = 3 }
    T.Eq(#Roster.Diff(r, raid, { groups = true }), 0, "no steps")
end)

T.Case("Roster.Diff: offline or absent planned players get no step", function()
    local r = R({ assists = { "Gone Guy" }, tanks = { "Gone Guy" } })
    r.groups[3] = { "Gone Guy", "Off Line" }
    local raid = { members = { M(1, "Off Line", 1, { online = false }) }, lootMethod = "master", threshold = 3 }
    T.Eq(#Roster.Diff(r, raid, { groups = true }), 0, "nothing to do")
end)

T.Case("Roster.Diff: groups off means no moves", function()
    local r = R()
    r.groups[4] = { "P1" }
    local raid = { members = { M(1, "P1", 1) }, lootMethod = "master", threshold = 3 }
    T.Eq(#Roster.Diff(r, raid, { groups = false }), 0, "no move")
end)

T.Case("Roster.Snapshot: the live raid becomes a roster", function()
    local raid = {
        members = { M(1, "Lead Er", 1, { rank = 2 }), M(2, "Ass Ist", 1, { rank = 1 }),
            M(3, "Tan K", 2, { mainTank = true }), M(4, "Loot Er", 2, { isML = true }) },
        lootMethod = "master", looterIndex = 4, threshold = 4,
    }
    local r = Roster.Snapshot(raid)
    T.Eq(r.groups[1][1], "Lead Er", "group 1")
    T.Eq(r.groups[2][2], "Loot Er", "group 2")
    T.Eq(r.assists[1], "Ass Ist", "assist (the leader is not listed)")
    T.Eq(#r.assists, 1, "one assist")
    T.Eq(r.tanks[1], "Tan K", "tank")
    T.Eq(r.lootMaster, Roster.LEADER, "master loot is on: it goes to whoever leads, not to a name")
    T.Eq(r.lootThreshold, "epic", "threshold 4 is epic")
    T.True(Roster.Check(r) ~= nil, "a snapshot passes Check")
end)

--------------------------------------------------------------------------------
-- The plan file, v4
--------------------------------------------------------------------------------

local Rules = ns.Rules
local JSON = LibStub("LibICJSON-1.0")

T.Case("Plan v4: rosters round trip", function()
    local r = R({ lootMaster = "Loot Er", lootThreshold = "epic", assists = { "Ass Ist" } })
    r.groups[4] = { "Four Guy" }
    local text = Rules.ToJSON({}, { rosters = { ["20"] = r, ["10"] = Roster.Empty() } })
    T.True(text ~= nil, "written")
    local rules, version, rosters = Rules.FromJSON(text)
    T.Eq(version, 4, "version 4")
    T.Eq(next(rules), nil, "no rules")
    T.Eq(rosters["20"].lootMaster, "Loot Er", "the looter")
    T.Eq(rosters["20"].lootThreshold, "epic", "the threshold")
    T.Eq(rosters["20"].groups[4][1], "Four Guy", "group 4")
    T.Eq(rosters["10"], nil, "an empty roster is not written")
end)

T.Case("Plan v4: a file of rosters only loads without touching rules", function()
    local text = JSON.Encode({ addon = "MarkedForDeath", formatVersion = 4,
        rosters = { ["40"] = { lootMaster = "A B", groups = { { "A B" } } } } })
    local rules, version, rosters = Rules.FromJSON(text)
    T.True(rules ~= nil, "loaded, not refused for having no rules")
    T.Eq(next(rules), nil, "an empty rule set")
    T.Eq(version, 4, "v4")
    T.Eq(rosters["40"].groups[1][1], "A B", "the roster")
end)

T.Case("Plan v2: rules without rosters are written exactly as before", function()
    local text = Rules.ToJSON({ ["i:1"] = { ["n:Mob"] = { name = "Mob", intent = "KILL", rank = 10 } } }, {})
    local doc = JSON.Decode(text)
    T.Eq(doc.formatVersion, 2, "version 2")
    T.Eq(doc.rosters, nil, "no rosters key")
    local _, _, rosters = Rules.FromJSON(text)
    T.Eq(rosters, nil, "no rosters read")
end)

T.Case("Plan v4: a bad roster refuses the whole file", function()
    local bad = JSON.Encode({ addon = "MarkedForDeath", formatVersion = 4, rosters = { ["25"] = {} } })
    local ok, why = Rules.FromJSON(bad)
    T.Eq(ok, nil, "size 25 refused")
    T.True(why:find("25", 1, true), "why names it")
    local dup = JSON.Encode({ addon = "MarkedForDeath", formatVersion = 4,
        rosters = { ["10"] = { groups = { { "A B" }, { "A B" } } } } })
    T.Eq((Rules.FromJSON(dup)), nil, "a name in two groups refused")
    local v5 = JSON.Encode({ addon = "MarkedForDeath", formatVersion = 5, rules = {} })
    local none, why5 = Rules.FromJSON(v5)
    T.Eq(none, nil, "v5 refused")
    T.Eq(why5, "that file was made by a newer version of the addon", "with the newer-version reason")
end)

--------------------------------------------------------------------------------
-- Invite
--------------------------------------------------------------------------------

local Invite = ns.Invite

T.Case("Invite.Matches: the whole whisper, any case", function()
    T.Eq(Invite.Matches("inv", "inv"), true, "inv")
    T.Eq(Invite.Matches(" INV ", "inv"), true, "spaces and case")
    T.Eq(Invite.Matches("can i get an inv later", "inv"), false, "inside a sentence")
    T.Eq(Invite.Matches("!inv", "!inv"), true, "a custom keyword")
    T.Eq(Invite.Matches("inv", "!inv"), false, "not the custom keyword")
    T.Eq(Invite.Matches("inv", ""), false, "an empty keyword never matches")
    T.Eq(Invite.Matches(nil, "inv"), false, "a secret or missing text")
end)

T.Case("Invite.Allowed: guild and friends by default, anyone when ticked", function()
    local default = { guild = true, friends = true, anyone = false }
    T.Eq(Invite.Allowed(default, { guild = true }), true, "a guild member")
    T.Eq(Invite.Allowed(default, { friend = true }), true, "a friend")
    local ok, why = Invite.Allowed(default, {})
    T.Eq(ok, false, "a stranger")
    T.Eq(why, "not a guild member or a friend", "and why")
    T.Eq(Invite.Allowed({ anyone = true }, {}), true, "anyone")
    T.Eq(Invite.Allowed({ guild = true }, { friend = true }), false, "friends not ticked")
end)

T.Case("Invite.Decide: who invites, and when the party converts first", function()
    T.Eq(Invite.Decide({ on = false, solo = true }), nil, "off")
    T.Eq(Invite.Decide({ on = true, solo = true, size = 0 }), "invite", "alone")
    T.Eq(Invite.Decide({ on = true, leader = true, size = 3 }), "invite", "leading a party of 3")
    T.Eq(Invite.Decide({ on = true, leader = true, size = 5 }), "convert", "leading a party of 5")
    T.Eq(Invite.Decide({ on = true, leader = true, inRaid = true, size = 12 }), "invite", "leading a raid")
    T.Eq(Invite.Decide({ on = true, leader = false, size = 3 }), nil, "someone else leads")
    T.Eq(Invite.Decide({ on = true, solo = true, already = true }), nil, "already in the group")
    T.Eq(Invite.Decide({ on = true, leader = true, inRaid = true, size = 40 }), nil, "a full raid")
end)

--------------------------------------------------------------------------------
-- Attendance
--------------------------------------------------------------------------------

local Attendance = ns.Attendance

local function Kill(at, id, difficulty)
    return { at = at, instanceId = id or 2999, instanceName = "Raid", difficulty = difficulty or 9,
        encounterId = 1, bossName = "Boss", players = { { guid = "Player-1", name = "A B", class = "MAGE" } } }
end

T.Case("Attendance: a kill starts a night unless the same raid had one in the last 12 hours", function()
    local nights, t = {}, 1000000
    T.True(Attendance.Consider(nights, Kill(t)) ~= nil, "the first kill is a night")
    T.Eq(Attendance.Consider(nights, Kill(t + 3600)), nil, "an hour later, the same night")
    T.True(Attendance.Consider(nights, Kill(t + 3600, 2999, 3)) ~= nil, "another difficulty is its own night")
    T.Eq(Attendance.Consider(nights, Kill(t + 3600 + 43199)), nil, "12 hours less a second after the last kill")
    T.True(Attendance.Consider(nights, Kill(t + 3600 + 43199 + 43201)) ~= nil, "over 12 hours after: a new night")
    T.Eq(#nights, 3, "three nights")
    T.Eq(nights[1].night, t, "a night is keyed by its first kill")
    T.Eq(nights[1].last, t + 3600 + 43199, "and remembers its latest")
end)

T.Case("Attendance.Present: in the instance by zone, or visible when there is no zone", function()
    local rows = {
        { guid = "g1", name = "In Side", class = "MAGE", zone = "Raid" },
        { guid = "g2", name = "Out Side", class = "MAGE", zone = "Stormwind" },
        { guid = "g3", name = "No Zone", class = "MAGE", visible = true },
        { guid = "g4", name = "Not Seen", class = "MAGE" },
    }
    local present = Attendance.Present(rows, "Raid")
    T.Eq(#present, 2, "two present")
    T.Eq(present[1].name, "In Side", "by zone")
    T.Eq(present[2].name, "No Zone", "by sight")
end)

T.Case("Attendance.Export: the shared mfd-attendance shape", function()
    local nights = {}
    Attendance.Consider(nights, Kill(1000))
    local doc = JSON.Decode(Attendance.Export(nights))
    T.Eq(doc.format, "mfd-attendance", "format")
    T.Eq(doc.version, 2, "version")
    T.Eq(doc.source, "addon", "source")
    T.Eq(doc.raids[1].night, 1000, "the night")
    T.Eq(doc.raids[1].instanceId, 2999, "the instance")
    T.Eq(doc.raids[1].players[1].guid, "Player-1", "players by GUID")
    T.Eq(doc.raids[1].last, 1000, "v2 carries the latest kill")
end)

-- Attendance v2: the watch before and after the first kill. All times from T0.
local T0 = 1764457000
local WHERE = { kind = "raid", instanceId = 2999, instanceName = "Raid", difficulty = 9, maxPlayers = 40 }

local function Row(guid, name, zone)
    return { guid = guid, name = name, class = "MAGE", zone = zone or "Raid" }
end
local A, B, C = Row("Player-A", "Al Pha"), Row("Player-B", "Be Ta"), Row("Player-C", "Ce Ta")

-- The driver's ENCOUNTER_END: Sight with the rows, then Consider with the watch.
local function KillAt(att, rows, at, teamId)
    Attendance.Sight(att, rows, at, WHERE, true)
    return Attendance.Consider(att.nights, { at = at, instanceId = WHERE.instanceId, instanceName = WHERE.instanceName,
        difficulty = WHERE.difficulty, encounterId = 1, bossName = "Boss", teamId = teamId,
        players = Attendance.Present(rows, WHERE.instanceName), watch = att.watch })
end

local function Player(night, guid)
    local found, count = nil, 0
    for _, p in ipairs(night.players) do
        if p.guid == guid then found = p; count = count + 1 end
    end
    return found, count
end

T.Case("Attendance v2: first seen before the first kill counts", function()
    local att = { nights = {} }
    T.Eq(Attendance.Sight(att, { A, B }, T0, WHERE, true), true, "a raid sighting changes the watch")
    local night = KillAt(att, { A, B }, T0 + 3600, 3)
    T.True(night ~= nil, "the kill starts a night")
    T.Eq(night.watchedFrom, T0, "watched from the first sighting")
    T.Eq(night.watchedTo, T0 + 3600, "watched to the kill")
    T.Eq(night.teamId, 3, "the team the driver hands in")
    for _, g in ipairs({ "Player-A", "Player-B" }) do
        local p = Player(night, g)
        T.Eq(p.present, true, g .. " present")
        T.Eq(p.firstSeen, T0, g .. " first seen before the kill")
        T.Eq(p.lastSeen, T0 + 3600, g .. " last seen at the kill")
    end
end)

T.Case("Attendance v2: a late arrival is listed, not present", function()
    local att = { nights = {} }
    Attendance.Sight(att, { A, B }, T0, WHERE, true)
    local night = KillAt(att, { A, B }, T0 + 3600)
    Attendance.Sight(att, { A, B, C }, T0 + 5000, WHERE, true)
    local c, count = Player(night, "Player-C")
    T.Eq(count, 1, "C listed once")
    T.Eq(c.present, false, "not at the first kill")
    T.Eq(c.firstSeen, T0 + 5000, "first seen when sighted")
    T.Eq(c.lastSeen, T0 + 5000, "last seen then too")
    T.Eq(c.name, "Ce Ta", "with a name for show")
    T.Eq(night.watchedTo, T0 + 5000, "the watched span moves on")
    T.Eq(Player(night, "Player-A").firstSeen, T0, "A keeps the earlier first sighting")
end)

T.Case("Attendance v2: leaving keeps the time MFD noticed", function()
    local att = { nights = {} }
    Attendance.Sight(att, { A, B }, T0, WHERE, true)
    local night = KillAt(att, { A, B }, T0 + 3600)
    Attendance.Sight(att, { A, B }, T0 + 5900, WHERE, true)
    Attendance.Sight(att, { A, Row("Player-B", "Be Ta", "Stormwind") }, T0 + 6000, WHERE, true)
    Attendance.Sight(att, { A }, T0 + 9000, WHERE, true)
    T.Eq(Player(night, "Player-B").lastSeen, T0 + 6000, "B last seen when MFD noticed them gone")
    T.Eq(Player(night, "Player-A").lastSeen, T0 + 9000, "A last seen at the latest sighting")
    T.Eq(att.watch.players["Player-B"].here, false, "B is not here")
    T.Eq(Player(night, "Player-B").present, true, "B was still at the first kill")
end)

T.Case("Attendance v2: a player who leaves and returns", function()
    local att = { nights = {} }
    Attendance.Sight(att, { A, B }, T0, WHERE, true)
    local night = KillAt(att, { A, B }, T0 + 3600)
    Attendance.Sight(att, { A, B }, T0 + 5900, WHERE, true)
    Attendance.Sight(att, { A }, T0 + 6000, WHERE, true)
    Attendance.Sight(att, { A }, T0 + 6500, WHERE, true)
    T.Eq(Player(night, "Player-B").lastSeen, T0 + 6000, "gone, the time stays put")
    Attendance.Sight(att, { A, B }, T0 + 7000, WHERE, true)
    Attendance.Sight(att, { A, B }, T0 + 8000, WHERE, true)
    local b, count = Player(night, "Player-B")
    T.Eq(count, 1, "the night lists B once")
    T.Eq(b.lastSeen, T0 + 8000, "back again, last seen moves on")
    T.Eq(b.firstSeen, T0, "first seen unchanged")
    T.Eq(att.watch.players["Player-B"].here, true, "here again")
end)

T.Case("Attendance v2: unwatched time is not credited to a player who left", function()
    local att = { nights = {} }
    local night = KillAt(att, { A, B }, T0)
    Attendance.Sight(att, { A }, T0 + 3000, WHERE, true)
    T.Eq(Attendance.WATCH_GAP, 600, "the gap")
    T.Eq(att.watch.players["Player-B"].last, T0, "B last seen when anyone was last watching")
    T.Eq(Player(night, "Player-B").lastSeen, T0, "and so on the night")
    T.Eq(Player(night, "Player-A").lastSeen, T0 + 3000, "A, still here, moves on")
end)

T.Case("Attendance v2: last never moves backwards", function()
    local att = { nights = {} }
    local night = KillAt(att, { A, B }, T0 + 500)
    Attendance.Sight(att, { A }, T0 + 400, WHERE, true)
    T.Eq(att.watch.players["Player-A"].last, T0 + 500, "A keeps the later time")
    T.Eq(att.watch.players["Player-B"].last, T0 + 500, "B gone, the time does not go back")
    T.Eq(att.watch.to, T0 + 500, "the watch keeps its end")
    T.Eq(Player(night, "Player-A").lastSeen, T0 + 500, "the night keeps it too")
end)

T.Case("Attendance v2: a time that is not above 0 changes nothing", function()
    local att = { nights = {} }
    T.Eq(Attendance.Sight(att, { A }, 0, WHERE, true), false, "zero")
    T.Eq(Attendance.Sight(att, { A }, -5, WHERE, true), false, "negative")
    T.Eq(Attendance.Sight(att, { A }, "1", WHERE, true), false, "text")
    T.Eq(att.watch, nil, "no watch")
end)

T.Case("Attendance.PresentCount: present = false is not counted, v1 players are", function()
    T.Eq(Attendance.PresentCount({ players = { { guid = "a", present = true }, { guid = "b", present = false },
        { guid = "c" } } }), 2, "present and v1")
    T.Eq(Attendance.PresentCount({}), 0, "no players")
    T.Eq(Attendance.PresentCount(nil), 0, "no night")
end)

T.Case("Attendance v2: a reload keeps the watch", function()
    local att = { nights = {} }
    Attendance.Sight(att, { A, B }, T0, WHERE, true)
    KillAt(att, { A, B }, T0 + 3600)
    local g = { MarkedForDeathDB = { attendance = LibStub("LibICUtil-1.0").DeepCopy(att) } }
    local db = Schema.Boot(g)
    T.Eq(db.attendance.watch.from, T0, "the watch survives the boot")
    T.Eq(Attendance.Sight(db.attendance, { A, B }, T0 + 4000, WHERE, true), true, "sighting after the reload")
    T.Eq(#db.attendance.nights, 1, "no new night")
    T.Eq(db.attendance.watch.from, T0, "the same watch")
    local a = Player(db.attendance.nights[1], "Player-A")
    T.Eq(a.firstSeen, T0, "first seen unchanged")
    T.Eq(a.lastSeen, T0 + 4000, "last seen moves on")
end)

T.Case("Attendance v2: a new night 13 hours later starts a new watch", function()
    local att = { nights = {} }
    Attendance.Sight(att, { A, B }, T0, WHERE, true)
    local first = KillAt(att, { A, B }, T0 + 3600)
    local later = T0 + 3600 + 13 * 3600
    Attendance.Sight(att, { A }, later, WHERE, true)
    T.Eq(att.watch.from, later, "a new watch")
    T.Eq(att.watch.players["Player-B"], nil, "holding only who is seen now")
    T.Eq(Player(first, "Player-A").lastSeen, T0 + 3600, "the old night is left alone")
    local second = KillAt(att, { A }, later + 600)
    T.True(second ~= nil and second ~= first, "the kill starts a second night")
    T.Eq(#att.nights, 2, "two nights")
    T.Eq(second.watchedFrom, later, "watched from the new watch")
    T.Eq(Player(second, "Player-A").firstSeen, later, "first seen on the new night")
    T.Eq(Player(second, "Player-B"), nil, "B was not seen on the new night")
end)

T.Case("Attendance v2: another raid starts a new watch", function()
    local att = { nights = {} }
    Attendance.Sight(att, { A }, T0, WHERE, true)
    local other = { kind = "raid", instanceId = 3000, instanceName = "Raid", difficulty = 9 }
    Attendance.Sight(att, { A }, T0 + 60, other, true)
    T.Eq(att.watch.key, "3000:9", "keyed by instance and difficulty")
    T.Eq(att.watch.from, T0 + 60, "watching from the move")
end)

T.Case("Attendance v2: outside a raid group nothing moves", function()
    local att = { nights = {} }
    T.Eq(Attendance.Sight(att, { A }, T0, WHERE, false), false, "not in a raid group")
    T.Eq(att.watch, nil, "no watch")
    Attendance.Sight(att, { A }, T0, WHERE, true)
    local party = { kind = "party", instanceId = 2999, instanceName = "Raid", difficulty = 9 }
    T.Eq(Attendance.Sight(att, {}, T0 + 100, party, true), false, "a party instance")
    T.Eq(Attendance.Sight(att, {}, T0 + 200, WHERE, false), false, "a party in the raid")
    T.Eq(att.watch.to, T0, "the watch did not move")
    T.Eq(att.watch.players["Player-A"].here, true, "A not marked gone")
    T.Eq(att.watch.players["Player-A"].last, T0, "A's time unchanged")
end)

T.Case("Attendance v2: a row without a GUID is ignored by Sight", function()
    local att = { nights = {} }
    Attendance.Sight(att, { { name = "No Guid", class = "MAGE", zone = "Raid" }, A }, T0, WHERE, true)
    local n = 0
    for k in pairs(att.watch.players) do n = n + 1; T.Eq(k, "Player-A", "keyed by GUID") end
    T.Eq(n, 1, "only the row with a GUID")
end)

T.Case("Attendance.Export: v2, and a v1 night reads as present", function()
    local nights = {
        { night = 5000, last = 6000, instanceId = 1, instanceName = "R", difficulty = 9, encounterId = 2,
          bossName = "B", teamId = 4, watchedFrom = 4000, watchedTo = 7000,
          players = { { guid = "g2", name = "Late R", class = "PRIEST", present = false, firstSeen = 5500, lastSeen = 7000 } } },
        { night = 1000, last = 2000, instanceId = 1, instanceName = "R", difficulty = 9, encounterId = 2,
          bossName = "B", players = { { guid = "g1", name = "Old V", class = "MAGE" } } },
    }
    local doc = JSON.Decode(Attendance.Export(nights))
    T.Eq(doc.version, 2, "version 2")
    T.Eq(doc.raids[1].night, 1000, "sorted by night")
    local old = doc.raids[1].players[1]
    T.Eq(old.present, true, "a v1 player reads as present")
    T.Eq(old.firstSeen, nil, "no first seen")
    T.Eq(old.lastSeen, nil, "no last seen")
    T.Eq(doc.raids[1].teamId, nil, "no team")
    T.Eq(doc.raids[1].watchedFrom, nil, "no watched span")
    local v2 = doc.raids[2]
    T.Eq(v2.teamId, 4, "team")
    T.Eq(v2.last, 6000, "latest kill")
    T.Eq(v2.watchedFrom, 4000, "watched from")
    T.Eq(v2.watchedTo, 7000, "watched to")
    T.Eq(v2.players[1].present, false, "present false kept")
    T.Eq(v2.players[1].firstSeen, 5500, "first seen")
    T.Eq(v2.players[1].lastSeen, 7000, "last seen")
end)

T.Case("Attendance.ExportDoc: shares no table with its input", function()
    local att = { nights = {} }
    Attendance.Sight(att, { A, B }, T0, WHERE, true)
    KillAt(att, { A, B }, T0 + 3600, 2)
    Attendance.Sight(att, { A, C }, T0 + 5000, WHERE, true)
    local function Walk(t, into)
        if type(t) ~= "table" or into[t] then return into end
        into[t] = true
        for k, v in pairs(t) do Walk(k, into); Walk(v, into) end
        return into
    end
    local inputs = Walk(att, {})
    local doc = Attendance.ExportDoc(att.nights)
    T.Eq(doc.format, "mfd-attendance", "format")
    T.Eq(doc.version, 2, "version")
    T.Eq(#doc.raids[1].players, 3, "A, B and C")
    local shared = 0
    for t in pairs(Walk(doc, {})) do if inputs[t] then shared = shared + 1 end end
    T.Eq(shared, 0, "no table shared with the nights")
end)

T.Case("Attendance.GuildExport: GetGuildRosterInfo rows", function()
    local row = { "Thorne Gloomweaver", "Initiate", 4, 8, "Warlock", "Elwynn Forest", "", "", true, 0, "WARLOCK",
        -1, 3, false, false, 3, "Player-6796-0001" }
    local short = { "No Guid", "Member", 5, 60, "Mage", "", "", "", false, 0, "MAGE" }
    local doc = JSON.Decode(Attendance.GuildExport({ guild = "IC", realm = "R" }, { row, short }, 5))
    T.Eq(doc.format, "mfd-guild-roster", "format")
    T.Eq(doc.taken, 5, "taken")
    local by = {}
    for _, m in ipairs(doc.members) do by[m.name] = m end
    T.Eq(by["Thorne Gloomweaver"].rankIndex, 4, "rank index")
    T.Eq(by["Thorne Gloomweaver"].class, "WARLOCK", "class token")
    T.Eq(by["Thorne Gloomweaver"].guid, "Player-6796-0001", "GUID")
    T.Eq(by["No Guid"].guid, nil, "no GUID left out")
end)

T.Case("Attendance.SnapshotExport: roles and groups", function()
    local raid = { members = {
        { index = 1, name = "Tan K", group = 1, rank = 2, mainTank = true, isML = true, guid = "g1", class = "WARRIOR" },
        { index = 2, name = "Hea L", group = 2, rank = 1, combatRole = "HEALER", guid = "g2", class = "PRIEST" },
    }, lootMethod = "master", looterIndex = 1 }
    local doc = JSON.Decode(Attendance.SnapshotExport(raid, { instanceId = 1, instanceName = "R", difficulty = 9 }, 7))
    T.Eq(doc.format, "mfd-raid-snapshot", "format")
    local p1, p2 = doc.players[1], doc.players[2]
    T.Eq(p1.group, 1, "group kept")
    T.Eq(table.concat(p1.roles, ","), "TANK,LOOTER,LEADER", "tank, looter, leader")
    T.Eq(table.concat(p2.roles, ","), "HEALER,ASSIST", "healer, assist")
    T.Eq(doc.seats, nil, "no plan handed in, no seats")
    T.Eq(doc.seatsSource, nil, "no plan handed in, no source")
    local empty = JSON.Decode(Attendance.SnapshotExport(raid, { instanceId = 1 }, 7, {}, false))
    T.Eq(empty.seats, nil, "an empty plan (settings not loaded) leaves seats out")
    T.Eq(empty.seatsSource, nil, "and the source with it")
end)

local Util = LibStub("LibICUtil-1.0")

-- A db with the default plan seeded and, for i:42, a plan of its own with changed seats.
local function SeatDb()
    local db = { plans = { default = Util.DeepCopy(Schema.DEFAULT_PLAN) } }
    local own = Util.DeepCopy(Schema.DEFAULT_PLAN)
    own[8] = { intent = "KILL", ordinal = 2, pin = "Pinned Player", reserved = true }
    own[7] = { intent = "KILL", ordinal = 1, pin = "Other Pin", lastResort = true }
    own[5] = nil
    db.plans["i:42"] = own
    return db
end

local SNAP_RAID = { members = { { index = 1, name = "Tan K", group = 1, rank = 2, guid = "g1", class = "WARRIOR" } } }

T.Case("Attendance.SnapshotExport: carries the default seat plan", function()
    local plan, isOwn = ns.Seats.PlanFor(SeatDb(), "i:7")
    local doc = JSON.Decode(Attendance.SnapshotExport(SNAP_RAID, { instanceId = 7 }, 1, plan, isOwn))
    T.Eq(doc.seatsSource, "default", "default plan named")
    local want = { ["8"] = "KILL1", ["7"] = "KILL2", ["6"] = "KILL3", ["2"] = "KILL4",
        ["5"] = "SHEEP1", ["1"] = "SHEEP2", ["4"] = "BANISH1", ["3"] = "BANISH2" }
    for icon, job in pairs(want) do
        local seat = doc.seats[icon]
        T.Eq(seat and (seat.intent .. seat.ordinal), job, "icon " .. icon)
        T.Eq(seat and seat.reserved, nil, "icon " .. icon .. " not reserved")
        T.Eq(seat and seat.lastResort, nil, "icon " .. icon .. " not last resort")
    end
end)

T.Case("Attendance.SnapshotExport: carries an instance's own changed seats", function()
    local plan, isOwn = ns.Seats.PlanFor(SeatDb(), ns.Rules.InstanceKey("raid", 42))
    local doc = JSON.Decode(Attendance.SnapshotExport(SNAP_RAID, { instanceId = 42 }, 1, plan, isOwn))
    T.Eq(doc.seatsSource, "instance", "instance plan named")
    T.Eq(doc.seats["8"].ordinal, 2, "Skull moved to Kill 2")
    T.Eq(doc.seats["8"].reserved, true, "reserved kept")
    T.Eq(doc.seats["7"].ordinal, 1, "Cross moved to Kill 1")
    T.Eq(doc.seats["7"].lastResort, true, "last resort kept")
    T.Eq(doc.seats["5"], nil, "a cleared seat stays out")
    T.Eq(doc.seats["4"].intent, "BANISH", "untouched seats kept")
end)

T.Case("Attendance.SnapshotExport: seats carry no names", function()
    local plan, isOwn = ns.Seats.PlanFor(SeatDb(), "i:42")
    local text = Attendance.SnapshotExport(SNAP_RAID, { instanceId = 42 }, 1, plan, isOwn)
    T.True(not text:find("Pinned Player", 1, true), "pin name left out")
    T.True(not text:find("Other Pin", 1, true), "second pin name left out")
    T.True(not text:find('"pin"', 1, true), "no pin field")
    T.True(not text:find('"owner"', 1, true), "no owner field")
    for icon, seat in pairs(JSON.Decode(text).seats) do
        for k in pairs(seat) do
            T.True(k == "intent" or k == "ordinal" or k == "reserved" or k == "lastResort",
                "icon " .. icon .. " field " .. k)
        end
    end
end)

T.Case("Attendance.SnapshotExport: a full seat plan encodes as an object", function()
    local plan, isOwn = ns.Seats.PlanFor(SeatDb(), "i:7")
    local text = Attendance.SnapshotExport(SNAP_RAID, { instanceId = 7 }, 1, plan, isOwn)
    T.True(text:find('"seats":%s*{') ~= nil, "seats is an object, not an array")
    T.True(text:find('"1":%s*{') ~= nil and text:find('"8":%s*{') ~= nil, "icons are text keys")
end)

T.Case("Attendance.SeatPlanHere: keyed as marking keys it", function()
    local saved = ns.db
    ns.db = SeatDb()
    local ok, err = pcall(function()
        local _, own = Attendance.SeatPlanHere({ kind = "raid", instanceId = 42 })
        T.Eq(own, true, "the instance's own plan")
        local _, own7 = Attendance.SeatPlanHere({ kind = "raid", instanceId = 7 })
        T.Eq(own7, false, "no own plan, the default")
        local _, ownOpen = Attendance.SeatPlanHere({ kind = "none" })
        T.Eq(ownOpen, false, "open world follows the default")
    end)
    ns.db = saved
    if not ok then error(err, 0) end
end)

--------------------------------------------------------------------------------
-- RosterApply's tracker
--------------------------------------------------------------------------------

local RosterApply = ns.RosterApply
local LOOT = { kind = "loot", index = 3, name = "Arlyn Stone", method = "master" }
local LOOT_WORDS = "set master loot to the raid leader, Arlyn Stone"

T.Case("RosterApply tracker: three tries, then refused once", function()
    local t = RosterApply.NewTracker()
    local step, report = t:Next({ LOOT }, 0)
    T.Eq(step, LOOT, "first try")
    T.Eq(report, nil, "no report")
    T.Eq((t:Next({ LOOT }, 3)), LOOT, "second try at 3 s")
    T.Eq((t:Next({ LOOT }, 6)), LOOT, "third try at 6 s")
    step, report = t:Next({ LOOT }, 9)
    T.Eq(step, nil, "no fourth try")
    T.Eq(report, "couldn't " .. LOOT_WORDS .. ": the client didn't do it after 3 tries.", "said once")
    step, report = t:Next({ LOOT }, 12)
    T.Eq(step, nil, "still skipped")
    T.Eq(report, nil, "not said again")
end)

T.Case("RosterApply tracker: waits between tries, and moves past a refused step", function()
    local t = RosterApply.NewTracker()
    local move = { kind = "move", index = 4, name = "Brok", group = 4 }
    t:Next({ LOOT, move }, 0)
    T.Eq((t:Next({ LOOT, move }, 1)), nil, "one second later: still waiting")
    t:Next({ LOOT, move }, 3)
    t:Next({ LOOT, move }, 6)
    T.Eq((t:Next({ LOOT, move }, 9)), move, "loot refused, the move goes next")
end)

T.Case("RosterApply tracker: done steps and reset", function()
    local t = RosterApply.NewTracker()
    t:Next({ LOOT }, 0)
    local done = t:Done({})
    T.Eq(#done, 1, "the loot step landed")
    T.Eq(done[1].name, "Arlyn Stone", "which one")
    t:Next({ LOOT }, 0); t:Next({ LOOT }, 3); t:Next({ LOOT }, 6); t:Next({ LOOT }, 9)
    T.Eq((t:Next({ LOOT }, 20)), nil, "refused")
    t:Reset()
    T.Eq((t:Next({ LOOT }, 21)), LOOT, "back after a reset")
    local line = t:Refuse(LOOT, "the client refused it")
    T.Eq(line, "couldn't " .. LOOT_WORDS .. ": the client refused it.", "a thrown call is one line")
end)

T.Case("RosterApply.Describe: plain words for each step", function()
    T.Eq(RosterApply.Describe(LOOT), LOOT_WORDS, "loot")
    T.Eq(RosterApply.Describe({ kind = "move", name = "Brok", group = 4 }), "move Brok to group 4", "move")
    T.Eq(RosterApply.Describe({ kind = "threshold", value = 3 }), "set the loot threshold to rare (blue)", "threshold")
    T.Eq(RosterApply.Describe({ kind = "assist", name = "A" }), "promote A to assistant", "assist")
    T.Eq(RosterApply.Describe({ kind = "tank", name = "T" }), "make T a Main Tank", "tank")
    T.Eq(RosterApply.Describe({ kind = "swap", name = "A", group = 2, otherName = "B" }), "swap A into group 2 with B", "swap")
end)

T.Case("Roster.NameKey: the whisper form is the roster form", function()
    T.Eq(Roster.NameKey("Arlyn-Stone"), "arlyn stone", "First-Surname is not a realm")
    T.Eq(Roster.NameKey("Arlyn-Stone"), Roster.NameKey("Arlyn Stone"), "one player, one key")
end)

--------------------------------------------------------------------------------
-- Team binding
--------------------------------------------------------------------------------

T.Case("Roster.Check: keeps a whole teamId and a clean teamName", function()
    local r = Roster.Check({ teamId = 3, teamName = "  Core   A " })
    T.True(r ~= nil, "checked")
    T.Eq(r.teamId, 3, "the id")
    T.Eq(r.teamName, "Core A", "trimmed, spaces collapsed")
    local plain = Roster.Check({})
    T.Eq(plain.teamId, nil, "no team by default")
    T.Eq(plain.teamName, nil, "no name by default")
    T.Eq(Roster.Empty().teamId, nil, "Empty sets no teamId")
    T.Eq(Roster.Empty().teamName, nil, "Empty sets no teamName")
end)

T.Case("Roster.Check: a bad teamId refuses the roster", function()
    for _, bad in ipairs({ 0, "3", 2.5, -1, true, {} }) do
        local r, why = Roster.Check({ teamId = bad })
        T.Eq(r, nil, "refused: " .. tostring(bad))
        T.True(type(why) == "string" and why:find("team", 1, true) ~= nil, "a reason naming the team")
    end
end)

T.Case("Roster.Check: a bad teamName is dropped and the roster kept", function()
    for _, bad in ipairs({ "a|b", "", "   ", 5, string.rep("x", 65), "tab\there" }) do
        local r = Roster.Check({ teamId = 3, teamName = bad, lootMaster = "Keep Me" })
        T.True(r ~= nil, "kept: " .. tostring(bad))
        T.Eq(r.teamId, 3, "id survives")
        T.Eq(r.teamName, nil, "name dropped")
        T.Eq(r.lootMaster, "Keep Me", "the rest is kept")
    end
    T.Eq(Roster.Check({ teamName = string.rep("x", 64) }).teamName, string.rep("x", 64), "64 bytes is fine")
end)

T.Case("Roster.TeamFor: the team of the roster the size picks", function()
    local db = { rosters = { ["20"] = { teamId = 3, teamName = "Core A" }, ["10"] = { teamId = 9 } } }
    local id, name = Roster.TeamFor(db, 25)
    T.Eq(id, 3, "25 players uses the 20 roster")
    T.Eq(name, "Core A", "and its name")
    local id10, name10 = Roster.TeamFor(db, 10)
    T.Eq(id10, 9, "10")
    T.Eq(name10, nil, "no name")
    T.Eq(Roster.TeamFor(db, 40), nil, "no roster for 40 gives nil")
    T.Eq(Roster.TeamFor(db, 0), nil, "no size gives nil")
    T.Eq(Roster.TeamFor(nil, 10), nil, "no db gives nil")
    T.Eq(Roster.TeamFor({}, 10), nil, "no rosters gives nil")
end)

T.Case("Plan v4: a top-level teamId reaches rosters without their own", function()
    local text = JSON.Encode({ addon = "MarkedForDeath", formatVersion = 4, teamId = 3, teamName = "Core A",
        rosters = { ["10"] = { lootMaster = "A B" }, ["20"] = { teamId = 4, teamName = "Core B" },
            ["40"] = { lootMaster = "C D", teamName = "Own Name" } } })
    local _, version, rosters = Rules.FromJSON(text)
    T.Eq(version, 4, "still version 4")
    T.Eq(rosters["10"].teamId, 3, "10 gets the file's team")
    T.Eq(rosters["10"].teamName, "Core A", "and its name")
    T.Eq(rosters["20"].teamId, 4, "20 keeps its own")
    T.Eq(rosters["20"].teamName, "Core B", "and its own name")
    T.Eq(rosters["40"].teamId, 3, "40 has no id of its own")
end)

T.Case("Plan v4: a per-roster teamId alone is kept, a bad top-level teamId refuses the file", function()
    local ok = JSON.Encode({ addon = "MarkedForDeath", formatVersion = 4,
        rosters = { ["10"] = { teamId = 7 } } })
    local _, _, rosters = Rules.FromJSON(ok)
    T.Eq(rosters["10"].teamId, 7, "kept")
    local bad = JSON.Encode({ addon = "MarkedForDeath", formatVersion = 4, teamId = "3",
        rosters = { ["10"] = { lootMaster = "A B" } } })
    local rules, why = Rules.FromJSON(bad)
    T.Eq(rules, nil, "refused")
    T.True(type(why) == "string" and why:find("team", 1, true) ~= nil, "with a reason: " .. tostring(why))
end)

T.Case("Plan v4: a roster's team survives the write and the read", function()
    local r = Roster.Check({ lootMaster = "A B", teamId = 3, teamName = "Core A" })
    local text = Rules.ToJSON({}, { rosters = { ["10"] = r } })
    local _, _, rosters = Rules.FromJSON(text)
    T.Eq(rosters["10"].teamId, 3, "id")
    T.Eq(rosters["10"].teamName, "Core A", "name")
end)

T.Case("Roster.ParseTeamArgs: nothing lists, a size and a value binds", function()
    local a = Roster.ParseTeamArgs("")
    T.Eq(a.kind, "list", "no arguments lists")
    local none = Roster.ParseTeamArgs("20 none")
    T.Eq(none.kind, "none", "none")
    T.Eq(none.size, "20", "size")
    local num = Roster.ParseTeamArgs("  10   42 ")
    T.Eq(num.kind, "id", "a number")
    T.Eq(num.id, 42, "the id")
    local name = Roster.ParseTeamArgs("40 Core   A")
    T.Eq(name.kind, "name", "text")
    T.Eq(name.name, "Core A", "spaces collapsed")
    T.Eq(Roster.ParseTeamArgs("15 none"), nil, "not a size")
    T.Eq(Roster.ParseTeamArgs("10"), nil, "a size alone")
    T.Eq(Roster.ParseTeamArgs("10 0"), nil, "zero is not an id")
end)

T.Case("Roster.FindTeam: by id, or by name ignoring case and spacing", function()
    local teams = { { id = 3, name = "Core A" }, { id = 4, name = "Core B" } }
    T.Eq(Roster.FindTeam(teams, { kind = "id", id = 4 }).name, "Core B", "by id")
    T.Eq(Roster.FindTeam(teams, { kind = "name", name = "core  a" }).id, 3, "by name")
    T.Eq(Roster.FindTeam(teams, { kind = "id", id = 9 }), nil, "no such id")
    T.Eq(Roster.FindTeam(teams, { kind = "name", name = "Core C" }), nil, "no such name")
end)

T.Case("Review fixes: Import keeps a bound team, a team-only roster is written, a nil file name wipes nothing", function()
    local UIRoster = ns.UIRoster
    local mine = Roster.Check({ lootMaster = "Mine Guy", teamId = 3, teamName = "Core A" })
    local db = { rosters = { ["10"] = mine, ["20"] = mine } }
    UIRoster.Import(db, { ["10"] = Roster.Check({ lootMaster = "New Guy" }),
        ["20"] = Roster.Check({ lootMaster = "Other", teamId = 8 }) }, function(_, yes) yes() end)
    T.Eq(db.rosters["10"].lootMaster, "New Guy", "replaced")
    T.Eq(db.rosters["10"].teamId, 3, "an incoming roster with no team keeps the bound id")
    T.Eq(db.rosters["10"].teamName, "Core A", "and name")
    T.Eq(db.rosters["20"].teamId, 8, "an incoming team wins")
    local now = { rosters = { ["40"] = Roster.Check({ teamId = 5, teamName = "Five" }) } }
    UIRoster.Import(now, { ["40"] = Roster.Check({ lootMaster = "X Y" }) }, function() end)
    T.Eq(now.rosters["40"].teamId, 5, "kept on the immediate path too (a team-only roster counts as empty)")

    local text = Rules.ToJSON({}, { rosters = { ["10"] = Roster.Check({ teamId = 3, teamName = "Core A" }) } })
    T.True(text ~= nil, "a team-only roster is written")
    local _, _, rosters = Rules.FromJSON(text)
    T.Eq(rosters["10"].teamId, 3, "and read back")

    local file = JSON.Encode({ addon = "MarkedForDeath", formatVersion = 4, teamId = 3,
        rosters = { ["10"] = { teamName = "Own" } } })
    local _, _, got = Rules.FromJSON(file)
    T.Eq(got["10"].teamId, 3, "id applied")
    T.Eq(got["10"].teamName, "Own", "a nil file name wipes nothing")
end)

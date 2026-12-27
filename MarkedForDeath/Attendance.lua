local addonName, ns = ...

--[[
Attendance: who was there for the first boss kill of each raid night, kept for good, and
the copy-out texts Logs Forever reads. The roster lane; design in
Docs/forever/specs/2026-11-10-mfd-roster-design.md ("Attendance" and "Formats"). The
definition is shared with logsforever.com, so the two records match:

  - the first ENCOUNTER_END with success in an instanceType "raid" instance;
  - a kill starts a new night for an instance and difficulty when that pair had no kill
    in the 12 hours before it (so a raid past midnight is one night);
  - present means in the group and in the instance: the raid roster's zone is the
    instance's name (or, with no zone, the member is visible). No bench;
  - players are keyed by GUID; names are for show.

v2 (formats doc, "`mfd-attendance` v2") also watches the raid before and after the first
kill, on roster, zone and encounter events only (no timer, so idle is zero work). One watch,
db.attendance.watch, saved so a /reload keeps it, holds each player's first and last time
seen in the group and in the instance, keyed by GUID. Sight copies it onto the night: each
player's firstSeen and lastSeen, the watched span (watchedFrom, watchedTo), and players seen
during the night but not at the first kill, with present = false.

    Attendance.NIGHT_GAP            43200 seconds
    Attendance.Consider(nights, kill)   the new night, or nil when the kill is in one.
                                    kill.watch (db.attendance.watch, optional) gives the new
                                    night's firstSeen and watched span; kill.teamId its team
    Attendance.Present(rows, instanceName)  { guid, name, class } of those present
    Attendance.Sight(att, rows, at, where, inRaid)   updates att.watch and the night it
                                    belongs to; true when it did, false outside a raid group
                                    in a raid instance (then nothing changes)
    Attendance.WatchKey(instanceId, difficulty)   "<instanceId>:<difficulty>"
    Attendance.WATCH_GAP            600 seconds: longer between sightings is unwatched time
    Attendance.PresentCount(night)  players present at the first kill (v1 players count)
    Attendance.ExportDoc(nights)    the "mfd-attendance" v2 document, fresh tables only
    Attendance.Export(nights)       JSON.Encode(ExportDoc(nights))
    Attendance.GuildExport(info, rows, at)   "mfd-guild-roster" v1 JSON
    Attendance.SnapshotDoc(raid, inst, at, plan, isOwn)   the "mfd-raid-snapshot" v1 document
    Attendance.SnapshotExport(raid, inst, at, plan, isOwn)   JSON.Encode(SnapshotDoc(...))
    Attendance.KeepSnapshot(att, doc)   appends doc to att.snapshots for the export, keeping
                                    the newest SNAPSHOTS_KEPT (20); true when kept. A doc
                                    without a positive numeric taken is refused; one for the
                                    same instance and difficulty within SNAPSHOT_SAME (300 s)
                                    of the newest replaces it. The export drops the ones the
                                    inbox acknowledges
    Attendance.SnapshotSeats(plan)  the seat plan as the snapshot carries it
    Attendance.SeatPlanHere(where)  the seat plan marking follows here, and whether it is its own
    Attendance.NUDGE                the end-of-raid line

The driver sights on GROUP_ROSTER_UPDATE, ZONE_CHANGED_NEW_AREA, PLAYER_ENTERING_WORLD,
ENCOUNTER_START, PLAYER_LOGOUT and ENCOUNTER_END (before it records the kill), and prints the
nudge once per night when the group ends (GROUP_ROSTER_UPDATE, no longer in a group) or the
player leaves the raid instance. db.attendance.nights holds one entry per night: the
exported fields, `last` among them (the latest kill, for the 12-hour rule).
]]

ns.Attendance = ns.Attendance or {}
local Attendance = ns.Attendance
local JSON = LibStub("LibICJSON-1.0")
local Restrict = LibStub("LibICRestrict-1.0")

Attendance.NIGHT_GAP = 43200
Attendance.WATCH_GAP = 600    -- a sighting further than this after the last is a gap in watching
Attendance.SNAPSHOTS_KEPT = 20   -- copied snapshots kept for the export, newest
Attendance.SNAPSHOT_SAME = 300   -- seconds: a copy this close to the newest is the same snapshot
Attendance.NUDGE = "Upload tonight's combat log to logsforever.com for attendance and the kill order report:"
    .. " log in at https://logsforever.com and press Upload (top right)."

--------------------------------------------------------------------------------
-- Pure
--------------------------------------------------------------------------------

-- Players present at a night's first kill. A v1 player (no `present`) counts.
function Attendance.PresentCount(night)
    local n = 0
    for _, p in ipairs(type(night) == "table" and type(night.players) == "table" and night.players or {}) do
        if p.present ~= false then n = n + 1 end
    end
    return n
end

function Attendance.WatchKey(instanceId, difficulty)
    if instanceId == nil or difficulty == nil then return nil end
    return tostring(instanceId) .. ":" .. tostring(difficulty)
end

-- Copies a watch onto one night: the watched span, each watched player's firstSeen (the
-- earlier of the two) and lastSeen, and the watched players the night lacks, not present.
local function ApplyWatch(night, watch)
    if type(watch.from) == "number" and (night.watchedFrom == nil or watch.from < night.watchedFrom) then
        night.watchedFrom = watch.from
    end
    if type(watch.to) == "number" and (night.watchedTo == nil or watch.to > night.watchedTo) then
        night.watchedTo = watch.to
    end
    if type(night.players) ~= "table" then night.players = {} end
    local byGuid = {}
    for _, p in ipairs(night.players) do
        if type(p.guid) == "string" and not byGuid[p.guid] then byGuid[p.guid] = p end
    end
    local added = {}
    for guid, w in pairs(watch.players or {}) do
        local p = byGuid[guid]
        if p then
            if type(w.first) == "number" and (p.firstSeen == nil or w.first < p.firstSeen) then p.firstSeen = w.first end
            if type(w.last) == "number" and (p.lastSeen == nil or w.last > p.lastSeen) then p.lastSeen = w.last end
        else
            added[#added + 1] = { guid = guid, name = w.name, class = w.class, present = false,
                firstSeen = w.first, lastSeen = w.last }
        end
    end
    table.sort(added, function(a, b)
        if (a.name or "") ~= (b.name or "") then return (a.name or "") < (b.name or "") end
        return a.guid < b.guid
    end)
    for _, p in ipairs(added) do night.players[#night.players + 1] = p end
end

-- kill: { at, instanceId, instanceName, difficulty, encounterId, bossName, players,
-- teamId?, watch? }. A new night marks its players present; with kill.watch for the same
-- instance and difficulty it takes firstSeen and the watched span from it (so time before
-- the first kill counts), else firstSeen and lastSeen are the kill.
function Attendance.Consider(nights, kill)
    if type(nights) ~= "table" or type(kill) ~= "table" or type(kill.at) ~= "number" then return nil end
    for i = #nights, 1, -1 do
        local n = nights[i]
        if n.instanceId == kill.instanceId and n.difficulty == kill.difficulty then
            local last = n.last or n.night or 0
            if kill.at >= last and kill.at - last <= Attendance.NIGHT_GAP then
                n.last = kill.at
                return nil
            end
        end
    end
    local players = {}
    for i, p in ipairs(kill.players or {}) do
        players[i] = { guid = p.guid, name = p.name, class = p.class, present = true,
            firstSeen = kill.at, lastSeen = kill.at }
    end
    local night = {
        night = kill.at, last = kill.at,
        instanceId = kill.instanceId, instanceName = kill.instanceName, difficulty = kill.difficulty,
        encounterId = kill.encounterId, bossName = kill.bossName, teamId = kill.teamId,
        watchedFrom = kill.at, watchedTo = kill.at,
        players = players,
    }
    local watch = kill.watch
    if type(watch) == "table" and watch.key ~= nil and watch.key == Attendance.WatchKey(kill.instanceId, kill.difficulty) then
        ApplyWatch(night, watch)
    end
    nights[#nights + 1] = night
    return night
end

-- rows: { guid, name, class, zone, visible }.
function Attendance.Present(rows, instanceName)
    local out = {}
    for _, row in ipairs(rows or {}) do
        local here
        if row.zone ~= nil then here = row.zone == instanceName else here = row.visible == true end
        if here and type(row.name) == "string" and row.name ~= "" then
            out[#out + 1] = { guid = row.guid, name = row.name, class = row.class }
        end
    end
    table.sort(out, function(a, b) return a.name < b.name end)
    return out
end

-- att: db.attendance. rows: as Present takes. where: Attendance.Where()'s answer. inRaid:
-- ReadRaid's inRaid. In a raid group in a raid instance: a watch for another instance or
-- difficulty, or one last moved over NIGHT_GAP ago, is replaced; each present player with
-- a GUID gets `first` once and `last = at`; a watched player no longer present gets
-- `last = at` once (when MFD noticed) and moves no further until seen again. After more
-- than WATCH_GAP unwatched, a newly missing player gets the watch's previous `to` instead,
-- so time nobody was watching is never credited. `last` never moves backwards. Then the
-- latest night of that instance and difficulty whose latest kill is within NIGHT_GAP takes
-- the watch (ApplyWatch). Returns true, or false (nothing changed) anywhere else, and for
-- an `at` that is not a number above 0.
function Attendance.Sight(att, rows, at, where, inRaid)
    if type(att) ~= "table" or type(at) ~= "number" or at <= 0 or inRaid ~= true then return false end
    if type(where) ~= "table" or where.kind ~= "raid" then return false end
    local key = Attendance.WatchKey(where.instanceId, where.difficulty)
    if not key then return false end
    local watch = att.watch
    if type(watch) ~= "table" or watch.key ~= key or type(watch.to) ~= "number"
        or type(watch.players) ~= "table" or at - watch.to > Attendance.NIGHT_GAP then
        watch = { key = key, from = at, to = at, players = {} }
        att.watch = watch
    end
    local seen = {}
    for _, p in ipairs(Attendance.Present(rows, where.instanceName)) do
        local guid = p.guid
        if type(guid) == "string" and guid ~= "" and not seen[guid] then
            seen[guid] = true
            local w = watch.players[guid]
            if type(w) ~= "table" then
                w = { first = at }
                watch.players[guid] = w
            end
            w.name, w.class, w.here = p.name, p.class, true
            if type(w.last) ~= "number" or at > w.last then w.last = at end
        end
    end
    local goneAt = (at - watch.to > Attendance.WATCH_GAP) and watch.to or at
    for guid, w in pairs(watch.players) do
        if not seen[guid] and type(w) == "table" and w.here ~= false then
            w.here = false
            if type(w.last) ~= "number" or goneAt > w.last then w.last = goneAt end
        end
    end
    if at > watch.to then watch.to = at end
    local nights = type(att.nights) == "table" and att.nights or {}
    for i = #nights, 1, -1 do
        local n = nights[i]
        if n.instanceId == where.instanceId and n.difficulty == where.difficulty then
            local last = n.last or n.night or 0
            if at - last <= Attendance.NIGHT_GAP then ApplyWatch(n, watch) end
            break
        end
    end
    return true
end

-- The full "mfd-attendance" v2 document. Every table is new, so a caller may keep it in
-- saved variables. A v1 night (no v2 fields) gives present = true and no seen times.
function Attendance.ExportDoc(nights)
    local raids = {}
    for _, n in ipairs(type(nights) == "table" and nights or {}) do
        local players = {}
        for i, p in ipairs(n.players or {}) do
            players[i] = { guid = p.guid, name = p.name, class = p.class,
                present = p.present ~= false, firstSeen = p.firstSeen, lastSeen = p.lastSeen }
        end
        raids[#raids + 1] = {
            night = n.night, last = n.last, instanceId = n.instanceId, instanceName = n.instanceName,
            difficulty = n.difficulty, encounterId = n.encounterId, bossName = n.bossName,
            teamId = n.teamId, watchedFrom = n.watchedFrom, watchedTo = n.watchedTo,
            players = players,
        }
    end
    table.sort(raids, function(a, b) return (a.night or 0) < (b.night or 0) end)
    return { format = "mfd-attendance", version = 2, source = "addon", raids = raids }
end

function Attendance.Export(nights)
    return JSON.Encode(Attendance.ExportDoc(nights))
end

-- info: { guild, realm }. rows: GetGuildRosterInfo's answers, each a list of its returns.
function Attendance.GuildExport(info, rows, at)
    local members = {}
    for _, row in ipairs(rows or {}) do
        local name = row[1]
        if type(name) == "string" and name ~= "" then
            local guid = row[17]
            members[#members + 1] = {
                name = name, rank = row[2], rankIndex = row[3], level = row[4], class = row[11],
                guid = (type(guid) == "string" and guid ~= "") and guid or nil,
            }
        end
    end
    table.sort(members, function(a, b) return a.name < b.name end)
    return JSON.Encode({ format = "mfd-guild-roster", version = 1, guild = info and info.guild,
        realm = info and info.realm, taken = at, members = members })
end

local COMBAT_ROLE = { HEALER = "HEALER", DAMAGER = "DPS", TANK = "TANK" }

-- plan: a seat plan (Seats). Returns { ["1".."8"] = { intent, ordinal, reserved?, lastResort? } }
-- for the seats Seats.Resolve would read, so logsforever.com grades kill order against the
-- raid lead's seats. Keys are text: a full plan's keys are 1..8, which LibICJSON writes as
-- an array. Pins (player names) stay out.
function Attendance.SnapshotSeats(plan)
    local out = {}
    for icon, seat in pairs(type(plan) == "table" and plan or {}) do
        if type(icon) == "number" and icon >= 1 and icon <= 8 and icon % 1 == 0 and type(seat) == "table"
            and ns.CC.IsKnown(seat.intent) then
            out[tostring(icon)] = {
                intent = seat.intent, ordinal = seat.ordinal or 1,
                reserved = seat.reserved and true or nil, lastResort = seat.lastResort and true or nil,
            }
        end
    end
    return out
end

-- raid: RosterApply.ReadRaid's answer. inst: { instanceId, instanceName, difficulty }.
-- plan, isOwn: Seats.PlanFor's answer for the instance; seats is left out without a plan.
function Attendance.SnapshotDoc(raid, inst, at, plan, isOwn)
    local players = {}
    for _, m in ipairs((raid or {}).members or {}) do
        if type(m.name) == "string" and m.name ~= "" then
            local roles, seen = {}, {}
            local function Add(role) if not seen[role] then seen[role] = true; roles[#roles + 1] = role end end
            if m.mainTank == true then Add("TANK") end
            if COMBAT_ROLE[m.combatRole or ""] then Add(COMBAT_ROLE[m.combatRole]) end
            if m.isML == true or (raid.lootMethod == "master" and raid.looterIndex == m.index) then Add("LOOTER") end
            if m.rank == 2 then Add("LEADER") elseif m.rank == 1 then Add("ASSIST") end
            players[#players + 1] = { guid = m.guid, name = m.name, class = m.class, group = m.group, roles = roles }
        end
    end
    table.sort(players, function(a, b)
        if (a.group or 9) ~= (b.group or 9) then return (a.group or 9) < (b.group or 9) end
        return a.name < b.name
    end)
    inst = inst or {}
    -- No seats at all (settings not loaded yet) leaves both fields out, so the site falls
    -- back to its defaults instead of reading an empty plan as "default".
    local seats = type(plan) == "table" and Attendance.SnapshotSeats(plan) or nil
    if seats and next(seats) == nil then seats = nil end
    return { format = "mfd-raid-snapshot", version = 1, taken = at, instanceId = inst.instanceId,
        instanceName = inst.instanceName, difficulty = inst.difficulty, players = players,
        seats = seats, seatsSource = seats and (isOwn and "instance" or "default") or nil }
end

function Attendance.SnapshotExport(raid, inst, at, plan, isOwn)
    return JSON.Encode(Attendance.SnapshotDoc(raid, inst, at, plan, isOwn))
end

-- att: db.attendance. The oldest go first once more than SNAPSHOTS_KEPT are held.
-- The Export view rebuilds its text on every open, so a repeat copy replaces the newest
-- rather than pushing unsent snapshots out.
function Attendance.KeepSnapshot(att, doc)
    if type(att) ~= "table" or type(doc) ~= "table" then return false end
    local taken = doc.taken
    if type(taken) ~= "number" or taken ~= taken or taken <= 0 or taken == math.huge then return false end
    if type(att.snapshots) ~= "table" then att.snapshots = {} end
    local list = att.snapshots
    local last = list[#list]
    if type(last) == "table" and last.instanceId == doc.instanceId and last.difficulty == doc.difficulty
        and type(last.taken) == "number" and math.abs(taken - last.taken) <= Attendance.SNAPSHOT_SAME then
        list[#list] = doc
        return true
    end
    list[#list + 1] = doc
    while #list > Attendance.SNAPSHOTS_KEPT do table.remove(list, 1) end
    return true
end

--------------------------------------------------------------------------------
-- Driver
--------------------------------------------------------------------------------

local KEY = "attendance"
local nudged = {}           -- night start -> true, this session
local lastNight = nil       -- the night recorded most recently this session
local wasInRaidInstance = false

local function Call(fn, ...)
    if type(fn) ~= "function" then return nil end
    local ok, a, b, c, d, e, f, g, h = pcall(fn, ...)
    if not ok then return nil end
    return a, b, c, d, e, f, g, h
end

local function R(v) return Restrict.Readable(v) end

-- where: Attendance.Where()'s answer. Keyed exactly as marking keys it (UI.Here), so the
-- snapshot carries the plan marking follows. Returns Seats.PlanFor's plan and isOwn.
function Attendance.SeatPlanHere(where)
    where = where or {}
    return ns.Seats.PlanFor(ns.db, ns.Rules.InstanceKey(where.kind, where.instanceId))
end

-- The instance the player is in: name, type, difficulty, maxPlayers, instanceID.
function Attendance.Where()
    local name, kind, difficulty, _, maxPlayers, _, _, id = Call(GetInstanceInfo)
    return { instanceName = R(name), kind = R(kind), difficulty = R(difficulty), maxPlayers = R(maxPlayers),
        instanceId = R(id) }
end

local function Nights()
    local a = ns.db and ns.db.attendance
    if not a then return nil end
    if type(a.nights) ~= "table" then a.nights = {} end
    return a.nights
end

local function Nudge()
    if not lastNight or nudged[lastNight.night] then return end
    nudged[lastNight.night] = true
    ns.Print(Attendance.NUDGE)
end

-- The raid's rows as Present takes them, from RosterApply.ReadRaid: rows, inRaid.
local function RaidRows()
    local read = ns.RosterApply and ns.RosterApply.ReadRaid
    if not read then return nil, false end
    local raid = read()
    local rows = {}
    for _, m in ipairs(raid.members or {}) do
        rows[#rows + 1] = { guid = m.guid, name = m.name, class = m.class, zone = m.zone, visible = m.visible }
    end
    return rows, raid.inRaid == true
end

-- One sighting for the watch. Outside a raid instance it reads nothing. Returns where,
-- rows, inRaid and at for a caller that goes on to record a kill.
local function SightNow()
    local where = Attendance.Where()
    local att = ns.db and ns.db.attendance
    if where.kind ~= "raid" or type(att) ~= "table" then return where end
    local rows, inRaid = RaidRows()
    local at = R(Call(GetServerTime)) or 0
    if rows then Attendance.Sight(att, rows, at, where, inRaid) end
    return where, rows, inRaid, at
end

local function OnEncounterEnd(_, encounterID, name, difficulty, size, success)
    local where, rows, inRaid, at = SightNow()
    success = R(success)
    if not (success == 1 or success == true) then return end
    if where.kind ~= "raid" then return end
    local nights = Nights()
    if not nights or not rows then return end
    if not inRaid then return end   -- a party in a raid instance is not a raid night
    local teamId = ns.Roster and ns.Roster.TeamFor and ns.Roster.TeamFor(ns.db, where.maxPlayers)
    local night = Attendance.Consider(nights, {
        at = at, instanceId = where.instanceId, instanceName = where.instanceName, difficulty = where.difficulty,
        encounterId = R(encounterID), bossName = R(name), teamId = teamId,
        players = Attendance.Present(rows, where.instanceName), watch = ns.db.attendance.watch,
    })
    if night then
        lastNight = night
        ns.Print(string.format("attendance: %d present at %s (%s).", Attendance.PresentCount(night),
            tostring(night.bossName or "the first boss"), tostring(night.instanceName or "this raid")))
        if ns.UI and ns.UI.Changed then pcall(ns.UI.Changed, "roster") end
    elseif not lastNight then
        -- a later kill of a night recorded before a reload: remember it for the nudge
        for i = #nights, 1, -1 do
            if nights[i].instanceId == where.instanceId and nights[i].difficulty == where.difficulty then
                lastNight = nights[i]
                break
            end
        end
    end
end

-- The group ending: GROUP_ROSTER_UPDATE with the player no longer in a group.
local wasInGroup = false
local function OnRoster()
    SightNow()
    local inGroup = Call(IsInGroup) == true
    if wasInGroup and not inGroup then Nudge() end
    wasInGroup = inGroup
end

local function OnZone()
    local where = SightNow()
    local inRaid = where.kind == "raid"
    if wasInRaidInstance and not inRaid then Nudge() end
    wasInRaidInstance = inRaid
end

-- One handler per event under KEY: OnZone serves both zone events, and each handler that
-- was here before v2 sights first and then does what it did.
ns.OnReady("attendance", function()
    if IC_HEADLESS then return end
    ns.Events.On("ENCOUNTER_END", KEY, OnEncounterEnd)
    ns.Events.On("ENCOUNTER_START", KEY, function() SightNow() end)
    ns.Events.On("PLAYER_ENTERING_WORLD", KEY, OnZone)
    ns.Events.On("ZONE_CHANGED_NEW_AREA", KEY, OnZone)
    ns.Events.On("GROUP_ROSTER_UPDATE", KEY, OnRoster)
    -- Used live by GuildOS on Forever, not yet probed (Docs/client-reference.md): guarded.
    -- Its body runs in pcall too: handlers share one delivery, and an error here would stop
    -- the companion export (Export.lua, key "export") that runs after it.
    pcall(ns.Events.On, "PLAYER_LOGOUT", KEY, function() pcall(SightNow) end)
end)

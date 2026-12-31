local addonName, ns = ...

--[[
RaidStats: every Marked For Death client sends a compact copy of its own stats to the
group at each boss pull and on /mfd stats, and a client with "Collect raid stats" on keeps
what the others send. The exact numbers from the game, for lining up with combat logs.

Sending has no switch: every install sends at each pull (design, 2026-12-27). The player's
own "Stat snapshots" switch (Stats.lua) only decides whether this client saves its own
snapshots; "Collect raid stats" only decides whether it saves the others'.

Frame module. The top half is pure (Encode, Decode, FromGroup, Accept, PickSnapshot) and
has cases in Tests_RaidStats.lua; the client half runs from the ns.OnReady hook, which
returns early on IC_HEADLESS.

Messages go on their own LibICComm prefix, MFDStats, so the client's per-prefix throttle
and LibICComm's frame budget are not shared with rules and plans. A message is about two
to four frames; each sender waits a random 0 to 3 s first, so a 40-player pull spreads out.
When the client holds addon messages (locked in an encounter), the message is taken back
and tried again every 5 s with a fresh 0 to 3 s wait, for up to 15 minutes, so the raid
does not all send the moment the lock lifts. A drop is written to /mfd log.

The receiver trusts only CHAT_MSG_ADDON: the sender's name and the channel (RAID or PARTY)
find the group member, and the row is keyed by that member's guid; the payload's own guid
must agree. A message without stats is not kept, and one sender is kept at most once per
encounter and never twice in 10 seconds.

    ss  { v, mv, ts, e, s, r, c, sc, h, a, m, b }   one snapshot, layout in Encode below
]]

ns.RaidStats = ns.RaidStats or {}
local RaidStats = ns.RaidStats

local Env = LibStub("LibICEnv-1.0")
local IsSecret = Env.IsSecret

RaidStats.PREFIX = "MFDStats"   -- LibICComm prefix, at most 16 characters
RaidStats.TYPE = "ss"           -- the message type
RaidStats.WIRE = 1              -- the payload's version
RaidStats.CAP = 3000            -- raid rows kept per character
RaidStats.MAX_BUFFS = 32        -- aura ids sent per message
RaidStats.JITTER = 3            -- seconds: the most a send waits, at random
RaidStats.TTL = 900             -- seconds a message may wait, in LibICComm's queue or held here
RaidStats.HOLD_RETRY = 5        -- seconds between tries while the client holds addon messages
RaidStats.MIN_GAP = 10          -- seconds: the least time between two stored rows from one sender
RaidStats.ENCOUNTER_REPEAT = 120   -- seconds: the same encounter from one sender again is refused
RaidStats.FRESH = 120           -- seconds: how old the last complete read may be to stand in for a secret one
RaidStats.MAX_VERSION = 16      -- bytes in the sender's version text

local floor = math.floor

local function Round2(x)
    return floor(x * 100 + 0.5) / 100
end

local function Num(v)
    if IsSecret(v) or type(v) ~= "number" or v ~= v or v == math.huge or v == -math.huge then return nil end
    return v
end

--------------------------------------------------------------------------------
-- Pure: the payload
--------------------------------------------------------------------------------

--[[
snap: a Stats.Read snapshot. version: ns.VERSION. Returns the message table:
    t   "ss"
    v   the payload version, 1
    mv  the sender's Marked For Death version
    ts  the snapshot's time() (epoch seconds)
    e   the encounter id, when the snapshot was taken in one
    s   20 numbers: base, effective, posBuff, negBuff for Strength, Agility, Stamina,
        Intellect, Spirit in that order; absent unless all 20 were read
    r   { notCasting, casting } mana per second, 2 decimals
    c   melee crit percent, sc Holy spell crit percent (2 decimals)
    h   bonus healing, a effective armor, m max mana
    b   up to 32 buff spell ids
]]
function RaidStats.Encode(snap, version)
    snap = snap or {}
    local msg = { t = RaidStats.TYPE, v = RaidStats.WIRE, mv = version, ts = Num(snap.time), e = Num(snap.encounterID) }
    if type(snap.stats) == "table" then
        local flat, whole = {}, true
        for i = 1, 5 do
            local row = snap.stats[i]
            for j = 1, 4 do
                local v = type(row) == "table" and Num(row[j]) or nil
                if v == nil then whole = false end
                flat[(i - 1) * 4 + j] = v
            end
        end
        if whole then msg.s = flat end
    end
    local regen = snap.manaRegen
    if type(regen) == "table" and Num(regen[1]) and Num(regen[2]) then
        msg.r = { Round2(regen[1]), Round2(regen[2]) }
    end
    if Num(snap.meleeCrit) then msg.c = Round2(snap.meleeCrit) end
    if Num(snap.spellCrit) then msg.sc = Round2(snap.spellCrit) end
    if Num(snap.bonusHealing) then msg.h = floor(snap.bonusHealing + 0.5) end
    if type(snap.armor) == "table" and Num(snap.armor[2]) then msg.a = floor(snap.armor[2] + 0.5) end
    if Num(snap.maxMana) then msg.m = floor(snap.maxMana + 0.5) end
    if type(snap.buffs) == "table" then
        local b = {}
        for _, id in ipairs(snap.buffs) do
            if #b >= RaidStats.MAX_BUFFS then break end
            if Num(id) then b[#b + 1] = id end
        end
        msg.b = b
    end
    return msg
end

-- A number in [lo, hi], else nil.
local function Range(v, lo, hi)
    if type(v) ~= "number" or v ~= v or v == math.huge or v < lo or v > hi then return nil end
    return v
end

local function Whole(v, lo, hi)
    v = Range(v, lo, hi)
    if v and v ~= floor(v) then return nil end
    return v
end

--[[
msg: a decoded message from another client, never trusted. Returns the row to store
(without guid, name and at, which the caller adds) or nil and why. Every field is checked
for type and range; an optional field that fails makes the message fail, so a client
sending nonsense is not half kept.
]]
function RaidStats.Decode(msg)
    if type(msg) ~= "table" or msg.t ~= RaidStats.TYPE then return nil, "not a stats message" end
    if msg.v ~= RaidStats.WIRE then return nil, "unknown payload version" end
    local row = {}
    local mv = msg.mv
    if type(mv) ~= "string" or #mv == 0 or #mv > RaidStats.MAX_VERSION or not mv:match("^%d+%.%d+%.%d+$") then
        return nil, "bad version"
    end
    row.version = mv
    row.time = Whole(msg.ts, 1e9, 4e9)
    if not row.time then return nil, "bad time" end
    if msg.e ~= nil then
        row.encounterID = Whole(msg.e, 1, 1e7)
        if not row.encounterID then return nil, "bad encounter" end
    end
    if msg.s ~= nil then
        local s = msg.s
        if type(s) ~= "table" or #s ~= 20 then return nil, "bad stats" end
        local stats = {}
        for i = 1, 5 do
            local base = Range(s[(i - 1) * 4 + 1], 0, 10000)
            local eff = Range(s[(i - 1) * 4 + 2], 0, 10000)
            local pos = Range(s[(i - 1) * 4 + 3], 0, 10000)
            local neg = Range(s[(i - 1) * 4 + 4], -10000, 10000)
            if not (base and eff and pos and neg) then return nil, "bad stats" end
            stats[i] = { base, eff, pos, neg }
        end
        row.stats = stats
    end
    if msg.r ~= nil then
        local r = msg.r
        if type(r) ~= "table" or #r ~= 2 or not Range(r[1], 0, 10000) or not Range(r[2], 0, 10000) then
            return nil, "bad mana regen"
        end
        row.manaRegen = { r[1], r[2] }
    end
    local checks = {
        { "c", "meleeCrit", 0, 100 }, { "sc", "spellCrit", 0, 100 }, { "h", "bonusHealing", 0, 20000 },
        { "a", "armor", 0, 100000 }, { "m", "maxMana", 0, 200000 },
    }
    for _, c in ipairs(checks) do
        local v = msg[c[1]]
        if v ~= nil then
            v = Range(v, c[3], c[4])
            if not v then return nil, "bad " .. c[2] end
            row[c[2]] = v
        end
    end
    if msg.b ~= nil then
        if type(msg.b) ~= "table" or #msg.b > RaidStats.MAX_BUFFS then return nil, "bad buffs" end
        local b = {}
        for i, id in ipairs(msg.b) do
            if not Whole(id, 1, 1e7) then return nil, "bad buffs" end
            b[i] = id
        end
        -- ipairs stops at a hole; a table with more keys than its run is not a list.
        local n = 0
        for _ in pairs(msg.b) do n = n + 1 end
        if n ~= #b then return nil, "bad buffs" end
        row.buffs = b
    end
    return row
end

-- The name part of an addon message sender: everything before the first dash, so
-- "Name-Realm" and Forever's "Name-Realm-" both give "Name". nil for nothing usable.
function RaidStats.SenderName(from)
    if type(from) ~= "string" or from == "" or #from > 64 then return nil end
    local base = from:match("^([^%-]+)")
    if not base or base == "" then return nil end
    return base
end

RaidStats.CHANNELS = { RAID = true, PARTY = true }

--[[
The group member a message came from, or nil and why. group: a LibICGroup snapshot;
from and channel: what CHAT_MSG_ADDON said; claimed: the guid the payload names (msg.f,
written by the sender, so only a cross-check). The member is found by the sender's name
against each member's name and display name; the row is keyed by that member's guid. A
claimed guid that disagrees, a name that matches nobody, or a channel other than RAID or
PARTY drops the message. Two members with the same name are told apart by the claim.
]]
function RaidStats.FromGroup(group, from, channel, claimed)
    if not RaidStats.CHANNELS[channel] then return nil, "not on RAID or PARTY" end
    local base = RaidStats.SenderName(from)
    if not base then return nil, "no sender name" end
    if claimed ~= nil and (type(claimed) ~= "string" or #claimed > 64) then return nil, "bad sender guid" end
    local members = type(group) == "table" and type(group.members) == "table" and group.members or {}
    local found = {}
    for _, m in ipairs(members) do
        if type(m) == "table" and type(m.guid) == "string" and (m.name == base or m.display == base) then
            found[#found + 1] = m
        end
    end
    local member
    if #found == 1 then
        member = found[1]
        if claimed ~= nil and claimed ~= member.guid then return nil, "sender name and guid disagree" end
    elseif #found > 1 then
        for _, m in ipairs(found) do
            if claimed ~= nil and m.guid == claimed then member = m end
        end
        if not member then return nil, "sender name is ambiguous" end
    else
        return nil, "sender not in the group"
    end
    if member.isMe then return nil, "that is me" end
    return member
end

-- Appends row to store.raid, dropping the oldest past cap. Returns the count kept.
function RaidStats.Accept(store, row, cap)
    if type(store.raid) ~= "table" then store.raid = {} end
    local list = store.raid
    list[#list + 1] = row
    cap = cap or RaidStats.CAP
    local over = #list - cap
    if over > 0 then
        local n = #list
        for i = 1, n - over do list[i] = list[i + over] end
        for i = n - over + 1, n do list[i] = nil end
    end
    return #list
end

-- True when all 20 stat values (base, effective, posBuff, negBuff for each of the five)
-- are numbers a reader can use.
function RaidStats.FullStats(snap)
    if type(snap) ~= "table" or type(snap.stats) ~= "table" then return false end
    for i = 1, 5 do
        local row = snap.stats[i]
        if type(row) ~= "table" then return false end
        for j = 1, 4 do
            if not Num(row[j]) then return false end
        end
    end
    return true
end

-- The snapshot to send: fresh when all its stats read, else `good` (the sender's last
-- complete read) when it is no older than FRESH seconds, with fresh's encounter id and
-- time. nil when neither will do: a message without stats is not sent.
function RaidStats.PickSnapshot(fresh, good, now)
    if RaidStats.FullStats(fresh) then return fresh end
    if not RaidStats.FullStats(good) or type(good.time) ~= "number" or now - good.time > RaidStats.FRESH then
        return nil
    end
    local out = {}
    for k, v in pairs(good) do out[k] = v end
    if type(fresh) == "table" then out.time, out.encounterID, out.reason = fresh.time, fresh.encounterID, fresh.reason end
    return out
end

-- The channel for the group: RAID in a raid, PARTY in a party, nil alone or when the
-- client could not say whether the group is a raid.
function RaidStats.Channel(group)
    if type(group) ~= "table" or group.kindKnown == false then return nil end
    if group.kind == "raid" then return "RAID" end
    if group.kind == "party" then return "PARTY" end
    return nil
end

-- Whether a row from guid may be stored now: at most one per encounter (the same
-- encounter again within ENCOUNTER_REPEAT seconds is refused) and never two within
-- MIN_GAP seconds. last: { at, encounterID } of the last stored row, or nil.
function RaidStats.Allowed(last, row, now)
    if type(last) ~= "table" then return true end
    if now - last.at < RaidStats.MIN_GAP then return false end
    if row.encounterID and row.encounterID == last.encounterID and now - last.at < RaidStats.ENCOUNTER_REPEAT then
        return false
    end
    return true
end

-- Whether LibICComm's answer to a send means the client is holding addon messages.
function RaidStats.Held(result)
    return type(result) == "table" and result.action == "queue" and result.reason == "addon messages are locked down"
end

--------------------------------------------------------------------------------
-- Pure: the sender and the receiver, with the client handed in
--------------------------------------------------------------------------------

--[[
deps = {
    read      fn(reason, encounter) -> a fresh Stats.Read snapshot
    group     fn() -> a LibICGroup snapshot (cached by the caller)
    send      fn(msg, channel)
    after     fn(seconds, callback)
    random    fn() -> a number in [0, 1)
    now       fn() -> time()
    version   the version text
    collect   fn() -> true when others' rows are saved
    store     fn() -> the Stats store, or nil
    satisfied fn(guid) optional: told when a member's exact stats arrive
}
Returns rs with rs.Share(reason, encounter), rs.Receive(msg, from, channel),
rs.Handle(event, ...), rs.Remember() and rs.Encounter().
]]
function RaidStats.New(deps)
    local rs = {}
    local encounter
    local good           -- the last read with every stat, kept in memory whatever the snapshot setting
    local lastBy = {}    -- guid -> { at, encounterID } of the last row stored from them

    local function Read(reason, enc)
        local snap = deps.read(reason, enc)
        if RaidStats.FullStats(snap) then good = snap end
        return snap
    end

    -- A read with nothing sent: PLAYER_REGEN_DISABLED takes one, while stats still read.
    function rs.Remember()
        Read("combat", encounter)
        return good
    end

    function rs.Share(reason, enc)
        if not RaidStats.Channel(deps.group()) then return false, "not in a group" end
        deps.after(deps.random() * RaidStats.JITTER, function()
            local snap = RaidStats.PickSnapshot(Read(reason, enc), good, deps.now())
            if not snap then return end
            local ch = RaidStats.Channel(deps.group())
            if not ch then return end
            deps.send(RaidStats.Encode(snap, deps.version), ch)
        end)
        return true
    end

    function rs.Receive(msg, from, channel)
        if deps.collect() ~= true then return nil, "collect is off" end
        local store = deps.store()
        if not store then return nil, "no store" end
        local claimed = type(msg) == "table" and msg.f or nil
        local member, why = RaidStats.FromGroup(deps.group(), from, channel, claimed)
        if not member then return nil, why end
        local row
        row, why = RaidStats.Decode(msg)
        if not row then return nil, why end
        if not row.stats then return nil, "no stats" end
        local now = deps.now()
        if not RaidStats.Allowed(lastBy[member.guid], row, now) then return nil, "too soon" end
        lastBy[member.guid] = { at = now, encounterID = row.encounterID }
        row.guid = member.guid
        row.name = type(member.display) == "string" and member.display or member.name
        row.at = now
        RaidStats.Accept(store, row)
        if deps.satisfied then deps.satisfied(member.guid) end
        return row
    end

    function rs.Handle(event, ...)
        if event == "ENCOUNTER_START" then
            local id, name = ...
            encounter = {
                id = (not IsSecret(id) and type(id) == "number") and id or nil,
                name = (not IsSecret(name) and type(name) == "string") and name or nil,
            }
            rs.Share("encounter", encounter)
        elseif event == "ENCOUNTER_END" then
            encounter = nil
        elseif event == "PLAYER_REGEN_DISABLED" then
            rs.Remember()
        end
    end

    function rs.Encounter()
        return encounter
    end

    return rs
end

--------------------------------------------------------------------------------
-- The client side
--------------------------------------------------------------------------------

local KEY = "raidstats"
local ROSTER_SETTLE = 1     -- seconds a burst of roster events waits before one read

local live
local comm
local SendOrHold
local group = { kind = "solo", byGuid = {}, members = {} }

local function Collect()
    return ns.db ~= nil and ns.db.settings.collectRaidStats == true
end

local function ReadGroup()
    local Group = LibStub("LibICGroup-1.0")
    local ok, snap = pcall(Group.Now)
    if ok and type(snap) == "table" then group = snap end
    if ns.Inspect and ns.Inspect.RosterChanged then pcall(ns.Inspect.RosterChanged) end
end

local rosterSoon = false
local function ReadGroupSoon()
    if rosterSoon then return end
    rosterSoon = true
    C_Timer.After(ROSTER_SETTLE, function()
        rosterSoon = false
        ReadGroup()
    end)
end

local function Write(text)
    if ns.Log and ns.Log.Write then pcall(ns.Log.Write, "held", text, "raidstats") end
end

-- Sends msg; when the client is holding addon messages, takes it back out of LibICComm's
-- queue and tries again after HOLD_RETRY plus a fresh jitter, until deadline (GetTime()).
SendOrHold = function(msg, channel, deadline)
    local result = comm:Send(msg, channel)
    if not RaidStats.Held(result) then return end
    local queue = comm:Queue()
    for i = #queue, 1, -1 do
        if queue[i].msg == msg then table.remove(queue, i) end
    end
    if GetTime() >= deadline then
        Write("stat message dropped: addon messages stayed locked for " .. RaidStats.TTL .. " s")
        return
    end
    C_Timer.After(RaidStats.HOLD_RETRY + math.random() * RaidStats.JITTER, function()
        SendOrHold(msg, channel, deadline)
    end)
end

function RaidStats.Group()
    return group
end

-- Sends this client's stats now (after the jitter). /mfd stats calls it.
function RaidStats.ShareNow(reason)
    if not live then return false, "not started" end
    return live.Share(reason or "manual", live.Encounter())
end

function RaidStats.Count()
    local store = ns.cdb and ns.cdb.stats
    return type(store) == "table" and type(store.raid) == "table" and #store.raid or 0
end

ns.OnReady("raidstats", function()
    if IC_HEADLESS then return end
    local Comm = LibStub("LibICComm-1.0")
    comm = Comm.New(RaidStats.PREFIX, { version = ns.VERSION, ttl = RaidStats.TTL, onDrop = function(entry, reason)
        Write("stat message dropped: " .. tostring(reason))
    end })
    live = RaidStats.New({
        read = function(reason, enc)
            return ns.Stats.Read(ns.Stats.ClientAPI(), { reason = reason, now = time(), clock = GetTime(), encounter = enc })
        end,
        group = function() return group end,
        send = function(msg, channel)
            -- The helper has one switch, and off there means nothing is shared.
            if ns.HELPER and ns.db.settings.enabled == false then return end
            SendOrHold(msg, channel, GetTime() + RaidStats.TTL)
        end,
        after = function(seconds, fn) C_Timer.After(seconds, fn) end,
        random = math.random,
        now = time,
        version = ns.VERSION,
        collect = Collect,
        store = function() return ns.Stats.Store(ns.cdb) end,
        satisfied = function(guid)
            if ns.Inspect and ns.Inspect.Satisfied then ns.Inspect.Satisfied(guid) end
        end,
    })
    comm:On(RaidStats.TYPE, function(msg, from, channel) live.Receive(msg, from, channel) end)
    ns.Events.On("PLAYER_REGEN_DISABLED", KEY, function() live.Handle("PLAYER_REGEN_DISABLED") end)
    ns.Events.On("ENCOUNTER_START", KEY, function(_, ...)
        live.Handle("ENCOUNTER_START", ...)
        if ns.Inspect and ns.Inspect.OnPull then pcall(ns.Inspect.OnPull) end
    end)
    ns.Events.On("ENCOUNTER_END", KEY, function(_, ...) live.Handle("ENCOUNTER_END", ...) end)
    ns.Events.On("GROUP_ROSTER_UPDATE", KEY, ReadGroupSoon)
    ns.Events.On("PLAYER_ENTERING_WORLD", KEY, ReadGroupSoon)
    ReadGroup()
end)

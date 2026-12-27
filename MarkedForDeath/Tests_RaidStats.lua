local addonName, ns = ...

--[[
Tests_RaidStats: cases for RaidStats.lua (stats over the addon channel) and Inspect.lua
(gear estimates). Every case builds its own store, group and fake client; none touches
the saved tables, the real comm or the event frame.
]]

local T = ns.Tests
local RaidStats, Inspect, Stats = ns.RaidStats, ns.Inspect, ns.Stats
local JSON = LibStub("LibICJSON-1.0")

local function Snap()
    return {
        time = 1766870000, clock = 50, reason = "encounter", encounterID = 1107,
        stats = { { 30, 35, 5, 0 }, { 40, 40, 0, 0 }, { 60, 80, 20, 0 }, { 120, 150, 30, 0 }, { 130, 185, 55, 0 } },
        manaRegen = { 12.3456, 4.1 }, spellCrit = 7.512, meleeCrit = 5.25, bonusHealing = 900.4,
        armor = { 1000, 1200, 1200, 200, 0 }, maxMana = 8000, buffs = { 1250981, 27681 },
    }
end

local ANN = { guid = "Player-1-AAA", display = "Ann Aster", name = "Ann" }
local ME = { guid = "Player-1-ME", display = "Me Mine", name = "Me", isMe = true }
local GROUP = { kind = "raid", kindKnown = true, members = { ANN, ME },
    byGuid = { [ANN.guid] = ANN, [ME.guid] = ME } }

-- A RaidStats instance on a fresh store with a hand-run timer queue.
local function Rig(opts)
    opts = opts or {}
    local rig = { store = Stats.Store({}), sent = {}, timers = {}, collect = opts.collect ~= false,
        group = opts.group or GROUP, satisfied = {}, now = 1766870100 }
    rig.rs = RaidStats.New({
        read = function(reason, enc)
            rig.reads = (rig.reads or 0) + 1
            local s = rig.nextRead and rig.nextRead() or Snap()
            s.reason, s.encounterID = reason, enc and enc.id
            return s
        end,
        group = function() return rig.group end,
        send = function(msg, channel) rig.sent[#rig.sent + 1] = { msg = msg, channel = channel } end,
        after = function(seconds, fn) rig.timers[#rig.timers + 1] = { seconds = seconds, fn = fn } end,
        random = function() return opts.random or 0.5 end,
        now = function() return rig.now end,
        version = "0.7.8",
        collect = function() return rig.collect end,
        store = function() return rig.store end,
        satisfied = function(guid) rig.satisfied[#rig.satisfied + 1] = guid end,
    })
    function rig.Run()
        local due = rig.timers
        rig.timers = {}
        for _, t in ipairs(due) do t.fn() end
    end
    return rig
end

-- A message as it arrives: through JSON and back, with the sender's guid.
local function Wire(msg, guid)
    msg.f = guid
    return JSON.Decode(JSON.Encode(msg, { compact = true }))
end

--------------------------------------------------------------------------------
-- The payload
--------------------------------------------------------------------------------

T.Case("RaidStats.Encode and Decode: a round trip keeps every field", function()
    local msg = RaidStats.Encode(Snap(), "0.7.8")
    local text = JSON.Encode(msg, { compact = true })
    T.True(#text < 400, "small enough for two frames: " .. #text .. " bytes")
    local row, why = RaidStats.Decode(JSON.Decode(text))
    T.True(row ~= nil, "decodes: " .. tostring(why))
    T.Eq(row.version, "0.7.8", "version")
    T.Eq(row.time, 1766870000, "time")
    T.Eq(row.encounterID, 1107, "encounter")
    T.Eq(row.stats[5][1], 130, "spirit base")
    T.Eq(row.stats[5][2], 185, "spirit effective")
    T.Eq(row.stats[5][3], 55, "spirit posBuff")
    T.Eq(row.stats[5][4], 0, "spirit negBuff")
    T.Eq(row.manaRegen[1], 12.35, "regen to 2 decimals")
    T.Eq(row.manaRegen[2], 4.1, "casting regen")
    T.Eq(row.spellCrit, 7.51, "spell crit")
    T.Eq(row.meleeCrit, 5.25, "melee crit")
    T.Eq(row.bonusHealing, 900, "healing rounded")
    T.Eq(row.armor, 1200, "effective armor")
    T.Eq(row.maxMana, 8000, "max mana")
    T.Eq(row.buffs[1], 1250981, "buff ids")

    local partial = Snap()
    partial.stats[2][3] = nil
    partial.buffs = nil
    local m2 = RaidStats.Encode(partial, "0.7.8")
    T.Eq(m2.s, nil, "a stat row with a hole is not sent")
    T.True(RaidStats.Decode(Wire(m2, "x")) ~= nil, "and the rest still decodes")
    local many = Snap()
    many.buffs = {}
    for i = 1, 50 do many.buffs[i] = 1000 + i end
    T.Eq(#RaidStats.Encode(many, "0.7.8").b, RaidStats.MAX_BUFFS, "buffs trimmed to 32")
end)

T.Case("RaidStats.Decode: never trusts the payload", function()
    local function Bad(mutate, label)
        local msg = Wire(RaidStats.Encode(Snap(), "0.7.8"), "x")
        mutate(msg)
        local row, why = RaidStats.Decode(msg)
        T.Eq(row, nil, label)
        T.True(type(why) == "string", label .. " says why")
    end
    Bad(function(m) m.t = "zz" end, "wrong type")
    Bad(function(m) m.v = 2 end, "unknown version")
    Bad(function(m) m.mv = string.rep("1", 40) end, "long version text")
    Bad(function(m) m.mv = "1.2|cff" end, "version with an escape")
    Bad(function(m) m.ts = "now" end, "time not a number")
    Bad(function(m) m.ts = 12 end, "time out of range")
    Bad(function(m) m.e = 1.5 end, "fractional encounter")
    Bad(function(m) m.s[18] = 99999 end, "a stat out of range")
    Bad(function(m) m.s[3] = "x" end, "a stat not a number")
    Bad(function(m) m.s[21] = 1 end, "21 stats")
    Bad(function(m) m.r = { 1 } end, "regen with one value")
    Bad(function(m) m.c = 150 end, "crit over 100")
    Bad(function(m) m.sc = -1 end, "negative spell crit")
    Bad(function(m) m.h = {} end, "healing a table")
    Bad(function(m) m.m = 1e9 end, "absurd mana")
    Bad(function(m) m.b = { 1, "two" } end, "a buff not a number")
    Bad(function(m) m.b = { 1, 2.5 } end, "a fractional buff id")
    Bad(function(m) m.b = { 1, 2, x = 3 } end, "buffs not a list")
    T.Eq(RaidStats.Decode(nil), nil, "nil")
    T.Eq(RaidStats.Decode("text"), nil, "text")
end)

--------------------------------------------------------------------------------
-- Sending and receiving
--------------------------------------------------------------------------------

local function Msg(guid) return Wire(RaidStats.Encode(Snap(), "0.7.8"), guid) end

T.Case("RaidStats.Receive: a group member's row is kept, keyed by the sender's guid", function()
    local rig = Rig()
    local row = rig.rs.Receive(Msg("Player-1-AAA"), "Ann-Realm", "RAID")
    T.True(row ~= nil, "kept")
    T.Eq(#rig.store.raid, 1, "one row")
    T.Eq(rig.store.raid[1].guid, "Player-1-AAA", "guid")
    T.Eq(rig.store.raid[1].name, "Ann Aster", "the group's name for them")
    T.Eq(rig.store.raid[1].at, 1766870100, "received at")
    T.Eq(rig.satisfied[1], "Player-1-AAA", "the inspect queue is told")
    rig.now = rig.now + 200
    T.True(rig.rs.Receive(Msg("Player-1-AAA"), "Ann-Realm-", "PARTY") ~= nil, "Forever's Name-Realm- and PARTY")
    rig.now = rig.now + 200
    T.True(rig.rs.Receive(Msg(nil), "Ann Aster", "RAID") ~= nil, "a display name, no claimed guid")
    T.Eq(rig.store.raid[3].guid, "Player-1-AAA", "keyed by the member found by name")
end)

T.Case("RaidStats.Receive: spoofed, whispered, unknown and my own are dropped", function()
    local rig = Rig()
    local function Drop(msg, from, channel, want, label)
        local row, why = rig.rs.Receive(msg, from, channel)
        T.Eq(row, nil, label)
        T.Eq(why, want, label .. ": why")
    end
    Drop(Msg("Player-1-AAA"), "Ann-Realm", "WHISPER", "not on RAID or PARTY", "a whisper")
    Drop(Msg("Player-1-AAA"), "Ann-Realm", "GUILD", "not on RAID or PARTY", "guild chat")
    Drop(Msg("Player-1-AAA"), "Ann-Realm", nil, "not on RAID or PARTY", "no channel")
    Drop(Msg("Player-1-ME"), "Ann-Realm", "RAID", "sender name and guid disagree", "Ann claiming my guid")
    Drop(Msg("Player-1-AAA"), "Bob-Realm", "RAID", "sender not in the group", "a name not in the group")
    Drop(Msg("Player-9-ZZZ"), "Stranger", "RAID", "sender not in the group", "a stranger")
    Drop(Msg("Player-1-ME"), "Me-Realm", "RAID", "that is me", "my own")
    Drop(Msg("Player-1-AAA"), "", "RAID", "no sender name", "no name")
    T.Eq(#rig.store.raid, 0, "nothing stored")
    T.Eq(#rig.satisfied, 0, "nobody satisfied")

    local twin = { guid = "Player-1-BBB", display = "Ann Birch", name = "Ann" }
    local twins = { kind = "raid", kindKnown = true, members = { ANN, twin, ME }, byGuid = {} }
    local r2 = Rig({ group = twins })
    T.Eq(r2.rs.Receive(Msg(nil), "Ann-Realm", "RAID"), nil, "two Anns and no claim: dropped")
    local row = r2.rs.Receive(Msg("Player-1-BBB"), "Ann-Realm", "RAID")
    T.Eq(row and row.guid, "Player-1-BBB", "two Anns: the claim picks one of them")
    T.Eq(r2.rs.Receive(Msg("Player-9-ZZZ"), "Ann-Realm", "RAID"), nil, "a claim matching neither Ann: dropped")
end)

T.Case("RaidStats.Receive: a message without stats is not kept and satisfies nobody", function()
    local rig = Rig()
    local snap = Snap()
    snap.stats = nil
    local row, why = rig.rs.Receive(Wire(RaidStats.Encode(snap, "0.7.8"), "Player-1-AAA"), "Ann", "RAID")
    T.Eq(row, nil, "dropped")
    T.Eq(why, "no stats", "and why")
    T.Eq(#rig.store.raid, 0, "nothing stored")
    T.Eq(#rig.satisfied, 0, "the inspect queue is not told")
end)

T.Case("RaidStats.Receive: one row per sender per encounter, never two in 10 s", function()
    local rig = Rig()
    T.True(rig.rs.Receive(Msg("Player-1-AAA"), "Ann", "RAID") ~= nil, "the first")
    rig.now = rig.now + 5
    local _, why = rig.rs.Receive(Msg("Player-1-AAA"), "Ann", "RAID")
    T.Eq(why, "too soon", "5 s later: refused")
    rig.now = rig.now + 30
    T.Eq(select(2, rig.rs.Receive(Msg("Player-1-AAA"), "Ann", "RAID")), "too soon", "the same encounter again: refused")
    local other = Snap()
    other.encounterID = 1108
    T.True(rig.rs.Receive(Wire(RaidStats.Encode(other, "0.7.8"), "Player-1-AAA"), "Ann", "RAID") ~= nil,
        "another encounter: kept")
    rig.now = rig.now + 200
    T.True(rig.rs.Receive(Msg("Player-1-AAA"), "Ann", "RAID") ~= nil, "the first encounter re-pulled later: kept")
    T.Eq(#rig.store.raid, 3, "three rows")
end)

T.Case("RaidStats.Receive: collect off stores nothing", function()
    local rig = Rig({ collect = false })
    local row, why = rig.rs.Receive(Msg("Player-1-AAA"), "Ann", "RAID")
    T.Eq(row, nil, "refused")
    T.Eq(why, "collect is off", "and why")
    T.Eq(#rig.store.raid, 0, "nothing stored")
end)

T.Case("RaidStats.Accept: capped, oldest dropped", function()
    local store = {}
    for i = 1, 6 do RaidStats.Accept(store, { time = i }, 4) end
    T.Eq(#store.raid, 4, "four kept")
    T.Eq(store.raid[1].time, 3, "oldest gone")
    T.Eq(RaidStats.CAP, 3000, "the real cap")
end)

T.Case("RaidStats.Share: always sends after a 0 to 3 s jitter, on RAID or PARTY", function()
    local rig = Rig({ random = 0.9 })
    T.Eq(rig.rs.Share("manual"), true, "queued")
    T.Eq(#rig.sent, 0, "nothing before the jitter")
    T.Near(rig.timers[1].seconds, 2.7, 0.001, "random times 3 seconds")
    rig.Run()
    T.Eq(#rig.sent, 1, "sent once")
    T.Eq(rig.sent[1].channel, "RAID", "on RAID in a raid")
    T.Eq(rig.sent[1].msg.mv, "0.7.8", "with the version")

    rig.group = { kind = "party", kindKnown = true, members = {} }
    rig.rs.Share("manual")
    rig.Run()
    T.Eq(rig.sent[2].channel, "PARTY", "PARTY in a party")

    rig.group = { kind = "party", kindKnown = false, members = {} }
    T.Eq(rig.rs.Share("manual"), false, "a group that may be a raid: nothing, not PARTY")
    rig.group = { kind = "solo", kindKnown = true, members = {} }
    T.Eq(rig.rs.Share("manual"), false, "alone, nothing")
    T.Eq(#rig.timers, 0, "no timer")
end)

T.Case("RaidStats: sharing still happens with the local recording switch off", function()
    local rig = Rig()
    local saved = {}
    local rec = Stats.NewRecorder({
        api = {}, store = function() return saved end, enabled = function() return false end,
        after = function() end, now = function() return 1 end, clock = function() return 1 end,
    })
    rec.Handle("ENCOUNTER_START", 1107, "Anub'Rekhan")
    rig.rs.Handle("ENCOUNTER_START", 1107, "Anub'Rekhan")
    rig.Run()
    T.Eq(saved.snapshots, nil, "nothing saved locally")
    T.Eq(#rig.sent, 1, "but the pull's stats went to the group")
    T.Eq(rig.sent[1].msg.e, 1107, "tagged with the encounter")
end)

T.Case("RaidStats: a secret or partly secret read at the pull sends the last complete read", function()
    local rig = Rig()
    rig.rs.Handle("PLAYER_REGEN_DISABLED")
    T.Eq(#rig.sent, 0, "combat start reads, sends nothing")
    rig.nextRead = function()
        local s = Snap()
        s.stats[3][2] = nil   -- one of the 20 hidden
        s.spellCrit = nil
        return s
    end
    rig.now = rig.now + 5
    rig.rs.Handle("ENCOUNTER_START", 1107, "Anub'Rekhan")
    rig.Run()
    T.Eq(#rig.sent, 1, "sent")
    T.Eq(rig.sent[1].msg.s[10], 80, "the hidden value from the last complete read")
    T.Eq(rig.sent[1].msg.e, 1107, "with the pull's encounter")
    T.Eq(rig.sent[1].msg.sc, 7.51, "and its other fields")

    rig.nextRead = function()
        local s = Snap()
        s.stats = nil
        return s
    end
    rig.now = rig.now + RaidStats.FRESH + 1
    rig.rs.Share("manual")
    rig.Run()
    T.Eq(#rig.sent, 1, "nothing complete within 2 minutes: nothing sent")
    T.True(RaidStats.FullStats(Snap()), "FullStats: all 20")
    local s = Snap()
    s.stats[5][4] = nil
    T.Eq(RaidStats.FullStats(s), false, "FullStats: one missing")
end)

T.Case("RaidStats.Held: only a lockdown answer is held", function()
    T.Eq(RaidStats.Held({ action = "queue", reason = "addon messages are locked down" }), true, "locked")
    T.Eq(RaidStats.Held({ action = "queue", reason = "throttled" }), false, "throttled waits in LibICComm")
    T.Eq(RaidStats.Held({ action = "send" }), false, "sent")
    T.Eq(RaidStats.Held(nil), false, "nothing")
    T.Eq(RaidStats.TTL, 900, "15 minutes")
end)

--------------------------------------------------------------------------------
-- Inspect
--------------------------------------------------------------------------------

-- A fake client for inspects. units: unit -> { guid, offline, hidden, far, cannot, items }.
local function InspectRig(opts)
    opts = opts or {}
    local rig = { now = 1000, epoch = 1766890000, store = Stats.Store({}), notified = {}, cleared = 0,
        shown = false, combat = false, enabled = true }
    rig.units = {
        raid1 = { guid = "G1", name = "One", items = { [1] = "item:100:0", [5] = "item:200:1883" } },
        raid2 = { guid = "G2", name = "Two", items = { [1] = "item:300:0" } },
    }
    rig.itemStats = {
        ["item:100:0"] = { ITEM_MOD_SPIRIT_SHORT = 10, ITEM_MOD_INTELLECT_SHORT = 5 },
        ["item:200:1883"] = { ITEM_MOD_SPIRIT_SHORT = 7 },
        ["item:300:0"] = { ITEM_MOD_STAMINA_SHORT = 12 },
    }
    local function U(unit) return rig.units[unit] or {} end
    rig.api = {
        NotifyInspect = function(unit)
            rig.notified[#rig.notified + 1] = unit
            if rig.onNotify then rig.onNotify(unit) end
        end,
        CanInspect = function(unit) return not U(unit).cannot end,
        UnitIsVisible = function(unit) return not U(unit).hidden end,
        UnitIsConnected = function(unit) return not U(unit).offline end,
        CheckInteractDistance = function(unit) return not U(unit).far end,
        UnitGUID = function(unit) return U(unit).guid end,
        GetInventoryItemLink = function(unit, slot)
            local u = U(unit)
            if u.noLink and u.noLink[slot] then return nil end
            return u.items and u.items[slot]
        end,
        GetInventoryItemID = function(unit, slot)
            local link = U(unit).items and U(unit).items[slot]
            return link and tonumber(link:match("item:(%d+)")) or nil
        end,
        GetItemStats = function(link)
            if rig.uncached and rig.uncached[link] then return nil end
            return rig.itemStats[link]
        end,
        GetAuraDataByIndex = function(_, i) if i == 1 then return { spellId = 27681 } end end,
        ClearInspectPlayer = function()
            rig.cleared = rig.cleared + 1
            if rig.onClear then rig.onClear() end
        end,
        InspectBusy = function(guid) return rig.shown or (guid ~= nil and guid == rig.staleFor) end,
        InCombat = function() return rig.combat end,
    }
    rig.q = Inspect.NewQueue({
        api = rig.api,
        store = function() return rig.store end,
        enabled = function() return rig.enabled end,
        roster = function()
            local list = { { unit = "player", guid = "ME", isMe = true } }
            for _, unit in ipairs({ "raid1", "raid2" }) do
                local u = rig.units[unit]
                if u then list[#list + 1] = { unit = unit, guid = u.guid, name = u.name } end
            end
            return list
        end,
        now = function() return rig.now end,
        epoch = function() return rig.epoch end,
        dateFn = os.date,
        timeFn = os.time,
    })
    if opts.only then rig.units.raid2 = nil end
    -- Queued and past the first pull's grace, unless the case wants otherwise.
    function rig.Ready()
        local n = rig.q.Sync()
        rig.q.OnPull()
        rig.now = rig.now + Inspect.ARM_GRACE
        return n
    end
    function rig.Step(seconds)
        rig.now = rig.now + (seconds or 1)
        return rig.q.Tick()
    end
    function rig.Reasons()
        local out = {}
        for i, row in ipairs(rig.store.inspectLog) do out[i] = row.reason end
        return table.concat(out, ",")
    end
    return rig
end

T.Case("Inspect: an estimate sums item stats and keeps enchant ids; one per member per night", function()
    local rig = InspectRig({ only = true })
    T.Eq(rig.Ready(), 1, "one member queued, never myself")
    T.Eq(rig.q.Tick(), "sent", "inspect sent")
    T.Eq(rig.notified[1], "raid1", "the member")
    rig.q.OnInspectReady("G1")
    local row = rig.store.estimates[1]
    T.True(row ~= nil, "an estimate row")
    T.Eq(row.kind, "estimate", "kind")
    T.Eq(row.status, "ok", "status")
    T.Eq(row.totals.SPIRIT, 17, "spirit summed across items")
    T.Eq(row.totals.INTELLECT, 5, "intellect")
    T.Eq(row.items[5], 200, "item ids by slot")
    T.Eq(row.enchants[5], 1883, "enchant id kept")
    T.Eq(row.enchants[1], nil, "no enchant, none kept")
    T.Eq(row.auras[1], 27681, "auras as ids")
    T.Eq(row.missing, Inspect.MISSING_CODE, "what is missing, as a code")
    T.True(#Inspect.MISSING[row.missing] >= 3, "the code names the list")
    T.Eq(row.attempts, 1, "first attempt")
    T.Eq(rig.cleared, 1, "the inspect cleared")
    T.Eq(rig.q.Size(), 0, "out of the queue")
    T.Eq(rig.q.Sync(), 0, "not queued again tonight")
    rig.epoch = rig.epoch + 86400
    T.Eq(rig.q.Sync(), 1, "queued again the next night")
end)

T.Case("Inspect: one NotifyInspect every few seconds, nobody before a pull plus a minute", function()
    local rig = InspectRig()
    T.Eq(rig.q.Sync(), 2, "two queued")
    T.Eq(rig.q.Tick(), "idle", "nobody inspected before a pull")
    rig.q.OnPull()
    T.Eq(rig.Step(Inspect.ARM_GRACE - 1), "idle", "nor within a minute of it")
    T.Eq(rig.Step(1), "sent", "then the first goes")
    rig.q.OnInspectReady("G1")
    T.Eq(rig.Step(1), "gap", "the next waits for the gap")
    T.Eq(rig.Step(1), "gap", "still waiting")
    T.Eq(rig.Step(Inspect.INSPECT_GAP), "sent", "then goes")
    T.Eq(#rig.notified, 2, "two calls in all")
end)

T.Case("Inspect: a member who joins after the pull waits for the next pull", function()
    local rig = InspectRig()
    local late = rig.units.raid2
    rig.units.raid2 = nil
    rig.Ready()
    rig.units.raid2 = late
    rig.q.Sync()
    T.Eq(rig.q.ReadyCount(), 1, "only the member from before the pull is ready")
    T.Eq(rig.q.Tick(), "sent", "they go")
    rig.q.OnInspectReady("G1")
    T.Eq(rig.Step(Inspect.INSPECT_GAP), "idle", "the late joiner waits")
    rig.q.OnPull()
    T.Eq(rig.Step(Inspect.ARM_GRACE), "sent", "until a minute after the next pull")
    T.Eq(rig.notified[2], "raid2", "the late joiner")
end)

T.Case("Inspect: backs off while the player inspects, and for a window a stale unit would open", function()
    local rig = InspectRig({ only = true })
    rig.Ready()
    rig.shown = true
    T.Eq(rig.q.Tick(), "user", "the inspect window is open")
    rig.shown = false
    rig.q.OnUserInspect()
    T.Eq(rig.Step(1), "user", "a fresh NotifyInspect of theirs backs us off")
    rig.staleFor = "G1"
    T.Eq(rig.Step(Inspect.USER_QUIET), "idle", "InspectFrame's stale unit is our target: not sent")
    T.Eq(rig.Reasons(), "user_window", "logged")
    rig.staleFor = nil
    T.Eq(rig.Step(Inspect.REQUEUE), "sent", "then ours goes")
    rig.q.OnUserInspect()
    T.Eq(rig.q.Pending(), nil, "theirs mid-flight drops ours")
    T.Eq(rig.q.Entry("G1").attempts, 0, "and it is not a failure")
    T.Eq(rig.Reasons(), "user_window,user_inspect", "logged")

    local self = InspectRig({ only = true })
    self.Ready()
    self.onNotify = function() self.q.OnUserInspect() end   -- the hook firing on our own call
    T.Eq(self.q.Tick(), "sent", "our own call through the hook")
    T.True(self.q.Pending() ~= nil, "does not cancel itself")

    local busy = InspectRig({ only = true })
    busy.Ready()
    busy.q.Tick()
    busy.staleFor = "G1"
    busy.q.OnInspectReady("G1")
    T.Eq(#busy.store.estimates, 1, "read")
    T.Eq(busy.cleared, 0, "but not cleared under the player's window")
end)

T.Case("Inspect: another addon clearing the inspect requeues it, our own clear does not", function()
    local rig = InspectRig({ only = true })
    rig.Ready()
    rig.q.Tick()
    rig.q.OnClear()
    T.Eq(rig.q.Pending(), nil, "the inspect in flight is gone")
    T.Eq(rig.q.Entry("G1").attempts, 0, "not a failure")
    T.Eq(rig.Reasons(), "cleared", "logged")
    T.Eq(rig.Step(Inspect.REQUEUE), "sent", "tried again")
    rig.onClear = function() rig.q.OnClear() end   -- the hook firing on our own clear
    rig.q.OnInspectReady("G1")
    T.Eq(#rig.store.estimates, 1, "our own clear after a read changes nothing")
end)

T.Case("Inspect failures: timeout and combat count; a late answer for someone else is ignored", function()
    local rig = InspectRig({ only = true })
    rig.Ready()
    rig.q.Tick()
    T.Eq(rig.Step(Inspect.INSPECT_WAIT), "timeout", "no INSPECT_READY in time")
    T.Eq(rig.q.Entry("G1").attempts, 1, "one attempt")
    T.Eq(rig.cleared, 1, "our failed inspect is cleared too")

    rig.Step(Inspect.Backoff(1))
    T.True(rig.q.Pending() ~= nil, "retried after the backoff")
    rig.q.OnInspectReady("G2")
    T.True(rig.q.Pending() ~= nil, "an answer for someone else is ignored")
    T.Eq(rig.q.Entry("G1").attempts, 1, "and not counted")
    T.Eq(rig.Step(Inspect.INSPECT_WAIT), "timeout", "the member in flight still times out")

    rig.Step(Inspect.Backoff(2))
    T.True(rig.q.Pending() ~= nil, "retried again")
    rig.q.OnCombat(true)
    T.Eq(rig.q.Entry("G1").attempts, 3, "combat mid-inspect is a failure")
    T.Eq(rig.Reasons(), "timeout,timeout,combat", "each reason saved")
    T.Eq(rig.store.inspectLog[2].failed, true, "marked failed")
    T.Eq(rig.store.inspectLog[2].attempt, 2, "with the attempt number")
end)

T.Case("Inspect failures: no items read, or the unit changing hands", function()
    local rig = InspectRig({ only = true })
    rig.units.raid1.items = {}
    rig.Ready()
    rig.q.Tick()
    rig.q.OnInspectReady("G1")
    T.Eq(#rig.store.estimates, 0, "an empty read is not saved as ok")
    T.Eq(rig.q.Entry("G1").attempts, 1, "it is a failure")
    T.Eq(rig.Reasons(), "no_items", "as no_items")

    local moved = InspectRig({ only = true })
    moved.Ready()
    moved.q.Tick()
    moved.units.raid1.guid = "G9"
    moved.q.OnInspectReady("G1")
    T.Eq(#moved.store.estimates, 0, "not read from someone else")
    T.Eq(moved.q.Entry("G1").attempts, 0, "not a failure")
    T.Eq(moved.Reasons(), "moved", "requeued as moved")
end)

T.Case("Inspect failures: a worn item with no link, or uncached, waits then fails", function()
    local rig = InspectRig({ only = true })
    rig.units.raid1.noLink = { [5] = true }
    rig.Ready()
    rig.q.Tick()
    rig.q.OnInspectReady("G1")
    T.Eq(#rig.store.estimates, 0, "not saved incomplete")
    T.True(rig.q.Pending() ~= nil, "waiting for item data")
    T.Eq(rig.Step(1), "reading", "re-read while it waits")
    T.Eq(rig.Step(Inspect.ITEM_WAIT), "reading", "the wait ends")
    T.Eq(rig.q.Pending(), nil, "given up")
    T.Eq(rig.q.Entry("G1").attempts, 1, "counted")
    T.Eq(rig.Reasons(), "incomplete_items", "as incomplete items")

    local slow = InspectRig({ only = true })
    slow.uncached = { ["item:200:1883"] = true }
    slow.Ready()
    slow.q.Tick()
    slow.q.OnInspectReady("G1")
    T.Eq(#slow.store.estimates, 0, "uncached: no row yet")
    slow.uncached = nil
    slow.Step(1)
    T.Eq(#slow.store.estimates, 1, "saved once the item data arrives within the wait")

    local empty = InspectRig({ only = true })
    empty.units.raid1.items = { [1] = "item:100:0" }   -- slot 5 truly empty
    empty.Ready()
    empty.q.Tick()
    empty.q.OnInspectReady("G1")
    T.Eq(#empty.store.estimates, 1, "an empty slot is fine")
end)

T.Case("Inspect: out of range, hidden, offline, cannot inspect requeue without an attempt", function()
    local rig = InspectRig({ only = true })
    local u = rig.units.raid1
    rig.Ready()
    u.far = true
    T.Eq(rig.q.Tick(), "idle", "out of range: not sent")
    T.Eq(rig.q.Entry("G1").attempts, 0, "no attempt")
    T.Eq(rig.Step(1), "idle", "waits the requeue")
    u.far, u.hidden = false, true
    rig.Step(Inspect.REQUEUE)
    u.hidden, u.offline = false, true
    rig.Step(Inspect.REQUEUE)
    u.offline, u.cannot = false, true
    rig.Step(Inspect.REQUEUE)
    rig.Step(Inspect.REQUEUE)
    T.Eq(rig.Reasons(), "out_of_range,not_visible,offline,cannot_inspect", "each reason once, when it changes")
    T.Eq(rig.q.Entry("G1").attempts, 0, "still no attempt")
    T.Eq(#rig.notified, 0, "never sent")
    u.cannot = false
    rig.Step(Inspect.REQUEUE)
    T.Eq(#rig.notified, 1, "sent once inspectable")
end)

T.Case("Inspect: backoff 30 s, 2 min, 5 min, and 5 failures save inspect failed", function()
    T.Eq(Inspect.Backoff(1), 30, "after the first")
    T.Eq(Inspect.Backoff(2), 120, "after the second")
    T.Eq(Inspect.Backoff(3), 300, "after the third")
    T.Eq(Inspect.Backoff(4), 300, "and on")

    local rig = InspectRig({ only = true })
    rig.Ready()
    rig.q.Tick()
    rig.Step(Inspect.INSPECT_WAIT)
    T.Eq(rig.Step(29 - Inspect.INSPECT_WAIT), "idle", "not before 30 s")
    for attempt = 1, 4 do
        rig.Step(Inspect.Backoff(attempt))
        T.True(rig.q.Pending() ~= nil, "attempt " .. (attempt + 1) .. " sent after its backoff")
        rig.Step(Inspect.INSPECT_WAIT)
    end
    T.Eq(rig.q.Entry("G1"), nil, "out of the queue after 5")
    local row = rig.store.estimates[1]
    T.Eq(row.status, "inspect failed", "saved as failed")
    T.Eq(row.attempts, 5, "with the count")
    T.Eq(rig.q.Sync(), 0, "not queued again tonight")
    local fresh = InspectRig({ only = true })
    fresh.store = rig.store
    T.Eq(fresh.q.Sync(), 0, "a reload reads tonight's failures and does not start over")
end)

T.Case("Inspect: paused in combat, resumed after", function()
    local rig = InspectRig({ only = true })
    rig.Ready()
    rig.q.OnCombat(true)
    T.Eq(rig.q.Tick(), "paused", "paused in combat")
    T.Eq(#rig.notified, 0, "nothing sent")
    rig.q.OnCombat(false)
    rig.combat = true
    T.Eq(rig.q.Tick(), "paused", "the client's own combat flag pauses too")
    rig.combat = false
    T.Eq(rig.q.Tick(), "sent", "resumed")
end)

T.Case("Inspect: exact stats arriving take a member out of the queue at once", function()
    local rig = InspectRig()
    rig.Ready()
    rig.q.Tick()
    T.Eq(rig.q.Pending().guid, "G1", "G1 in flight")
    rig.q.Satisfied("G1")
    T.Eq(rig.q.Pending(), nil, "dropped mid-flight")
    T.Eq(rig.q.Entry("G1"), nil, "out of the queue")
    rig.q.Satisfied("G2")
    T.Eq(rig.q.Size(), 0, "empty")
    T.Eq(rig.q.Sync(), 0, "not re-added tonight")

    local again = InspectRig()
    again.store.raid = { { guid = "G2", at = again.epoch } }
    T.Eq(again.q.Sync(), 1, "a raid row tonight keeps a member out after a reload")
    local before = InspectRig()
    before.store.raid = { { guid = "G2", at = before.epoch - 86400 } }
    T.Eq(before.q.Sync(), 2, "a row from last night does not")
end)

T.Case("Inspect: off does nothing; the log and estimates are capped", function()
    local rig = InspectRig()
    rig.enabled = false
    T.Eq(rig.q.Sync(), 0, "nothing queued")
    T.Eq(rig.q.Tick(), "off", "nothing done")
    T.Eq(#rig.notified, 0, "no inspect")

    local list = {}
    for i = 1, 7 do Inspect.Push(list, { n = i }, 5) end
    T.Eq(#list, 5, "push caps")
    T.Eq(list[1].n, 3, "oldest dropped")
    T.Eq(Inspect.CAP, 1000, "estimates cap")
    T.Eq(Inspect.LOG_CAP, 500, "log cap")
    T.Eq(Inspect.ParseLink("|cff|Hitem:19019:1900:0:0|h[Thunderfury]|h|r"), 19019, "parse a link")
    T.Eq(select(2, Inspect.ParseLink("|Hitem:19019:1900:0|h")), 1900, "and its enchant")
    local oneAm = os.time({ year = 2026, month = 12, day = 28, hour = 1 })
    T.Eq(Inspect.Night(oneAm, os.date), "2026-12-27", "1 am is still the night before")
    local a, b = Inspect.NightBounds(oneAm, os.date, os.time)
    T.Eq(a, os.time({ year = 2026, month = 12, day = 27, hour = 6, min = 0, sec = 0 }), "the night starts at 06:00")
    T.Eq(b - a, 86400, "and runs a day")
end)

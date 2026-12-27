local addonName, ns = ...

--[[
Tests_Stats: cases for Stats.lua, the stat snapshots. Every case builds its own store and a
fake client; none touches the saved tables or the real event frame.
]]

local T = ns.Tests
local Stats = ns.Stats
local Env = LibStub("LibICEnv-1.0")

-- A fake client with every call present. calls counts how often any of them ran.
local function FakeAPI(calls)
    calls = calls or { n = 0 }
    local function Hit() calls.n = calls.n + 1 end
    local buffs = { { spellId = 1250981, name = "Elixir of the Whale" }, { spellId = 27681, name = "Prayer of Spirit" } }
    local debuffs = { { spellId = 6788, name = "Weakened Soul" } }
    return {
        UnitStat = function(_, i) Hit(); return 100 + i, 110 + i, 10, 0 end,
        GetManaRegen = function() Hit(); return 12.5, 4.25 end,
        GetSpellCritChance = function(school) Hit(); return school == 2 and 7.5 or 0 end,
        GetCritChance = function() Hit(); return 5.25 end,
        GetSpellBonusHealing = function() Hit(); return 900 end,
        UnitArmor = function() Hit(); return 1000, 1200, 1200, 200, 0 end,
        UnitPowerMax = function(_, kind) Hit(); return kind == 0 and 8000 or 0 end,
        GetAuraDataByIndex = function(_, i, filter)
            Hit()
            local list = filter == "HELPFUL" and buffs or debuffs
            return list[i]
        end,
        ShouldAurasBeSecret = function() return false end,
    }, calls
end

-- A recorder on a fresh store, with a timer queue the case runs by hand.
local function Rig(opts)
    opts = opts or {}
    local rig = { store = Stats.Store({}), timers = {}, on = opts.on ~= false, clock = 100 }
    if opts.api then
        rig.api, rig.calls = opts.api, { n = 0 }
    else
        rig.api, rig.calls = FakeAPI()
    end
    rig.rec = Stats.NewRecorder({
        api = rig.api,
        store = function() return rig.store end,
        enabled = function() return rig.on end,
        after = function(seconds, fn) rig.timers[#rig.timers + 1] = { seconds = seconds, fn = fn } end,
        now = function() return 1766870000 end,
        clock = function() return rig.clock end,
        cap = opts.cap,
    })
    function rig.RunTimers()
        local due = rig.timers
        rig.timers = {}
        for _, t in ipairs(due) do t.fn() end
    end
    return rig
end

T.Case("Stats.Read: every field from the client, auras as ids, names kept apart", function()
    local names = {}
    local snap = Stats.Read(FakeAPI(), { reason = "manual", now = 5, clock = 6.5, names = names })
    T.Eq(snap.time, 5, "time() epoch")
    T.Eq(snap.clock, 6.5, "GetTime()")
    T.Eq(snap.reason, "manual", "reason")
    T.Eq(snap.stats[5][1], 105, "spirit base")
    T.Eq(snap.stats[5][2], 115, "spirit effective")
    T.Eq(snap.stats[5][3], 10, "spirit posBuff")
    T.Eq(snap.stats[5][4], 0, "spirit negBuff")
    T.Eq(snap.manaRegen[1], 12.5, "regen not casting")
    T.Eq(snap.manaRegen[2], 4.25, "regen while casting")
    T.Eq(snap.spellCrit, 7.5, "holy spell crit")
    T.Eq(snap.meleeCrit, 5.25, "melee crit")
    T.Eq(snap.bonusHealing, 900, "bonus healing")
    T.Eq(snap.armor[2], 1200, "effective armor")
    T.Eq(snap.maxMana, 8000, "max mana")
    T.Eq(#snap.buffs, 2, "two buffs")
    T.Eq(snap.buffs[1], 1250981, "buffs are spell ids")
    T.Eq(snap.debuffs[1], 6788, "debuff id")
    T.Eq(names[1250981], "Elixir of the Whale", "names go to the shared table")
    T.Eq(snap.secret, nil, "nothing secret")
    T.Eq(snap.encounterID, nil, "no encounter outside one")
end)

T.Case("Stats.Read: missing or throwing client calls store nil and never error", function()
    local snap = Stats.Read({}, { reason = "manual", now = 1, clock = 2, names = {} })
    T.Eq(snap.stats, nil, "no UnitStat, no stats")
    T.Eq(snap.manaRegen, nil, "no GetManaRegen")
    T.Eq(snap.spellCrit, nil, "no GetSpellCritChance")
    T.Eq(snap.meleeCrit, nil, "no GetCritChance")
    T.Eq(snap.bonusHealing, nil, "no GetSpellBonusHealing")
    T.Eq(snap.armor, nil, "no UnitArmor")
    T.Eq(snap.maxMana, nil, "no UnitPowerMax")
    T.Eq(snap.buffs, nil, "no aura call")
    T.Eq(snap.time, 1, "the time is still there")

    local api = FakeAPI()
    api.GetManaRegen = function() error("not on this client") end
    api.GetAuraDataByIndex = function() error("Auras cannot be accessed when secret while tainted") end
    api.GetSpellCritChance = "not a function"
    local snap2 = Stats.Read(api, { reason = "combat", names = {} })
    T.Eq(snap2.manaRegen, nil, "a throwing call is nil")
    T.Eq(snap2.spellCrit, nil, "a non-function is nil")
    T.Eq(snap2.buffs, nil, "refused auras are nil")
    T.Eq(snap2.secret, 2, "a refused aura list counts as hidden, once per filter")
    T.Eq(snap2.stats[1][1], 101, "the rest still read")

    local legacy = FakeAPI()
    legacy.GetAuraDataByIndex = nil
    legacy.UnitAura = function(_, i, filter)
        if filter == "HELPFUL" and i == 1 then return "Divine Spirit", nil, 0, nil, 0, 0, nil, nil, nil, 27841 end
    end
    local names = {}
    local snap3 = Stats.Read(legacy, { names = names })
    T.Eq(snap3.buffs[1], 27841, "UnitAura's tenth return is the spell id")
    T.Eq(#snap3.debuffs, 0, "an empty list when none")
    T.Eq(names[27841], "Divine Spirit", "its name")
end)

T.Case("Stats.Read: a secret value is stored as nil and counted", function()
    local hidden = setmetatable({}, { __index = function() error("touched a secret") end })
    local api = FakeAPI()
    api.GetSpellBonusHealing = function() return hidden end
    Env.SetSecretCheck(function(v) return rawequal(v, hidden) end)
    local ok, snap = pcall(Stats.Read, api, { names = {} })
    Env.SetSecretCheck(nil)
    T.True(ok, "no error")
    T.Eq(snap.bonusHealing, nil, "secret is nil")
    T.Eq(snap.secret, 1, "and counted")
end)

T.Case("Stats.Push: capped, oldest dropped", function()
    local store = Stats.Store({})
    for i = 1, 7 do Stats.Push(store, { time = i }, 5) end
    T.Eq(#store.snapshots, 5, "five kept")
    T.Eq(store.snapshots[1].time, 3, "the two oldest went")
    T.Eq(store.snapshots[5].time, 7, "the newest is last")
    T.Eq(Stats.CAP, 3000, "the real cap")

    local rig = Rig({ cap = 3 })
    for _ = 1, 4 do rig.rec.Snapshot("manual") end
    T.Eq(#rig.store.snapshots, 3, "the recorder keeps to its cap")
end)

T.Case("Stats.Store: fills a missing or broken store", function()
    local cdb = { stats = { snapshots = "junk" } }
    local store = Stats.Store(cdb)
    T.Eq(type(store.snapshots), "table", "snapshots made")
    T.Eq(type(store.spellNames), "table", "spellNames made")
    T.Eq(store.version, 1, "version set")
    T.Eq(Stats.Store(nil), nil, "no cdb, no store")
end)

T.Case("Stats recorder: a burst of UNIT_AURA is one snapshot a second", function()
    local rig = Rig()
    for _ = 1, 10 do rig.rec.Handle("UNIT_AURA", "player") end
    rig.rec.Handle("UNIT_AURA", "party1")
    T.Eq(#rig.timers, 1, "one settle timer for the burst")
    T.Eq(rig.timers[1].seconds, Stats.AURA_SETTLE, "a second")
    T.Eq(#rig.store.snapshots, 0, "nothing until it settles")
    rig.RunTimers()
    T.Eq(#rig.store.snapshots, 1, "one snapshot")
    T.Eq(rig.store.snapshots[1].reason, "aura", "tagged aura")
    rig.api.GetCritChance = function() return 6 end   -- something changed, so it is not a duplicate
    rig.rec.Handle("UNIT_AURA", "player")
    T.Eq(#rig.timers, 1, "the next change starts a new timer")
    rig.RunTimers()
    T.Eq(#rig.store.snapshots, 2, "and a second snapshot")
    rig.rec.Handle("UNIT_AURA", "target")
    T.Eq(#rig.timers, 0, "another unit's auras are ignored")
end)

T.Case("Stats recorder: no aura snapshot while the client hides auras", function()
    local rig = Rig()
    local hiddenNow = true
    rig.api.ShouldAurasBeSecret = function() return hiddenNow end
    rig.rec.Handle("UNIT_AURA", "player")
    rig.RunTimers()
    T.Eq(#rig.store.snapshots, 0, "skipped in combat")
    hiddenNow = false
    rig.rec.Handle("UNIT_AURA", "player")
    rig.RunTimers()
    T.Eq(#rig.store.snapshots, 1, "taken once auras read again")
end)

T.Case("Stats recorder: snapshots inside an encounter carry its id and name", function()
    local rig = Rig()
    rig.rec.Handle("ENCOUNTER_START", 1107, "Anub'Rekhan", 3, 40)
    local first = rig.store.snapshots[1]
    T.Eq(first.reason, "encounter", "ENCOUNTER_START snapshots")
    T.Eq(first.encounterID, 1107, "its id")
    T.Eq(first.encounterName, "Anub'Rekhan", "its name")
    rig.rec.Handle("PLAYER_REGEN_DISABLED")
    T.Eq(rig.store.snapshots[2].reason, "combat", "combat start snapshots")
    T.Eq(rig.store.snapshots[2].encounterID, 1107, "tagged while the encounter runs")
    rig.rec.Handle("ENCOUNTER_END", 1107, "Anub'Rekhan", 3, 40, 1)
    T.Eq(rig.rec.Encounter(), nil, "cleared at the end")
    T.Eq(#rig.store.snapshots, 2, "the end itself takes none")
    rig.rec.Handle("PLAYER_REGEN_DISABLED")
    T.Eq(rig.store.snapshots[3].encounterID, nil, "untagged after")
end)

T.Case("Stats recorder: off does no work at all", function()
    local rig = Rig({ on = false })
    rig.rec.Handle("ENCOUNTER_START", 1, "Boss")
    rig.rec.Handle("PLAYER_REGEN_DISABLED")
    rig.rec.Handle("UNIT_AURA", "player")
    T.Eq(rig.rec.Snapshot("manual"), nil, "a manual snapshot is refused")
    T.Eq(#rig.timers, 0, "no timer")
    T.Eq(#rig.store.snapshots, 0, "nothing stored")
    T.Eq(rig.calls.n, 0, "no client call made")
    T.Eq(rig.rec.Encounter(), nil, "not even the encounter noted")

    rig.on = true
    rig.rec.Handle("UNIT_AURA", "player")
    rig.on = false
    rig.RunTimers()
    T.Eq(#rig.store.snapshots, 0, "a timer pending when it went off takes nothing")
end)

T.Case("Stats.Sync: shared events when on, the player's UNIT_AURA on its own frame", function()
    local listening = {}
    local events = {
        On = function(event, key) listening[event .. "/" .. key] = true end,
        Off = function(event, key) listening[event .. "/" .. key] = nil end,
    }
    local frame = { unit = {}, all = {} }
    function frame:RegisterUnitEvent(event, unit) self.unit[event] = unit end
    function frame:RegisterEvent(event) self.all[event] = true end
    function frame:UnregisterEvent(event) self.unit[event], self.all[event] = nil, nil end

    T.Eq(Stats.Sync(events, true, false, frame), true, "on")
    T.True(listening["ENCOUNTER_START/stats"], "ENCOUNTER_START on the shared frame")
    T.True(listening["ENCOUNTER_END/stats"], "ENCOUNTER_END on the shared frame")
    T.True(listening["PLAYER_REGEN_DISABLED/stats"], "PLAYER_REGEN_DISABLED on the shared frame")
    T.Eq(listening["UNIT_AURA/stats"], nil, "UNIT_AURA never on the shared frame")
    T.Eq(frame.unit.UNIT_AURA, "player", "UNIT_AURA for the player only, on its own frame")
    T.Eq(frame.all.UNIT_AURA, nil, "not for every unit")
    T.Eq(Stats.Sync(events, false, true, frame), false, "off")
    T.Eq(next(listening), nil, "nothing on the shared frame")
    T.Eq(frame.unit.UNIT_AURA, nil, "and the aura frame dropped it")
    T.Eq(Stats.Sync(events, false, false, frame), false, "off stays off")

    local old = { all = {} }
    function old:RegisterEvent(event) self.all[event] = true end
    function old:UnregisterEvent(event) self.all[event] = nil end
    Stats.Sync(events, true, false, old)
    T.True(old.all.UNIT_AURA, "a frame without RegisterUnitEvent takes them all")
    Stats.Sync(events, false, true, old)
end)

T.Case("Stats recorder: an aura snapshot equal to the last saved one is skipped", function()
    local rig = Rig()
    rig.rec.Snapshot("manual")
    rig.rec.Handle("UNIT_AURA", "player")
    rig.RunTimers()
    T.Eq(#rig.store.snapshots, 1, "nothing changed: no aura snapshot")
    local spirit = rig.api.UnitStat
    rig.api.UnitStat = function(u, i)
        local a, b, c, d = spirit(u, i)
        if i == 5 then return a, b + 25, c + 25, d end
        return a, b, c, d
    end
    rig.rec.Handle("UNIT_AURA", "player")
    rig.RunTimers()
    T.Eq(#rig.store.snapshots, 2, "a stat changed: saved")
    rig.rec.Handle("UNIT_AURA", "player")
    rig.RunTimers()
    T.Eq(#rig.store.snapshots, 2, "the same again: skipped")
    rig.rec.Handle("PLAYER_REGEN_DISABLED")
    T.Eq(#rig.store.snapshots, 3, "a combat snapshot is never skipped")
    T.Eq(Stats.Same({ buffs = { 1 } }, { buffs = { 1, 2 } }), false, "a buff more differs")
    T.Eq(Stats.Same({ buffs = { 1 }, time = 1 }, { buffs = { 1 }, time = 2 }), true, "time is not compared")
    T.Eq(Stats.Same({}, nil), false, "nothing saved yet differs")
end)

local addonName, ns = ...

--[[
Stats: snapshots of the player's own stats, to line up with combat logs afterwards. The
log's COMBATANT_INFO stats are not reliable, so this reads the numbers from the game.

Frame module: nothing here calls the client at file scope. The recorder is built by
Stats.NewRecorder with every client call handed in, so the cases drive it with fakes; the
ns.OnReady hook builds the real one and returns early on IC_HEADLESS.

    Stats.ClientAPI()               the client functions a snapshot reads, any of them nil
    Stats.Read(api, ctx)            one snapshot, pure apart from the api calls
    Stats.Push(store, snap, cap)    appends, dropping the oldest past cap; returns the count
    Stats.NewRecorder(deps)         the event logic: triggers, the aura debounce, encounters
    Stats.Sync(events, on, was, auraFrame)  register or drop this module's events
    Stats.Apply()                   listen when the setting is on, drop every event when off

Triggers: ENCOUNTER_START, PLAYER_REGEN_DISABLED, the player's UNIT_AURA (settled for a
second, so at most one snapshot a second), and /mfd stats. An aura change is not recorded
while the client hides auras (in combat on this client), because the snapshot would hold no
aura list. Every call is checked to be a function and run in pcall; a value the client
hides (a secret) is stored as nil and counted in the snapshot's `secret` field.

The saved shape is MarkedForDeathCharDB.stats, documented in Docs/forever/MarkedForDeath.md
under "Stat snapshots".
]]

ns.Stats = ns.Stats or {}
local Stats = ns.Stats

local Env = LibStub("LibICEnv-1.0")

Stats.VERSION = 1           -- the saved shape's version
Stats.CAP = 3000            -- snapshots kept per character
Stats.AURA_SETTLE = 1       -- seconds: a burst of UNIT_AURA on the player reads once
Stats.MAX_AURAS = 40        -- aura slots read per filter
Stats.CRIT_SCHOOL = 2       -- GetSpellCritChance's school: 2 is Holy

local KEY = "stats"         -- this module's key on the shared event frame
local EVENTS = { "ENCOUNTER_START", "ENCOUNTER_END", "PLAYER_REGEN_DISABLED" }   -- on the shared frame
-- UNIT_AURA goes on a small frame of its own, registered for the player only, so the
-- raid's aura traffic never reaches the shared frame's dispatcher.

local IsSecret = Env.IsSecret

--------------------------------------------------------------------------------
-- Reads
--------------------------------------------------------------------------------

-- Every client function a snapshot uses, looked up now. A missing one is nil and its
-- fields are stored as nil.
function Stats.ClientAPI()
    local auras = C_UnitAuras
    local secrets = C_Secrets
    return {
        UnitStat = UnitStat,
        GetManaRegen = GetManaRegen,
        GetSpellCritChance = GetSpellCritChance,
        GetCritChance = GetCritChance,
        GetSpellBonusHealing = GetSpellBonusHealing,
        UnitArmor = UnitArmor,
        UnitPowerMax = UnitPowerMax,
        GetAuraDataByIndex = type(auras) == "table" and auras.GetAuraDataByIndex or nil,
        UnitAura = UnitAura,
        ShouldAurasBeSecret = type(secrets) == "table" and secrets.ShouldAurasBeSecret or nil,
    }
end

local function Pack(ok, ...)
    return ok, select("#", ...), { ... }
end

-- fn(...) guarded: a list of its returns with secrets made nil, and how many were secret.
-- nil when fn is not a function, throws, or returns nothing.
local function Values(fn, ...)
    if type(fn) ~= "function" then return nil, 0 end
    local ok, n, got = Pack(pcall(fn, ...))
    if not ok or n == 0 then return nil, 0 end
    local out, secret = {}, 0
    for i = 1, n do
        local v = got[i]
        if IsSecret(v) then
            secret = secret + 1
        elseif type(v) == "number" then
            out[i] = v
        end
    end
    return out, secret
end

-- The first return only, as a number or nil.
local function Value(fn, ...)
    local list, secret = Values(fn, ...)
    return list and list[1], secret
end

-- The player's aura spell ids for one filter, in slot order, and names into `names`.
-- Returns ids, hidden: ids is nil when no aura call exists or the client refused (it
-- throws while auras are secret); hidden is true for a refusal or a secret entry.
local function ReadAuras(api, filter, names)
    local byIndex, legacy = api.GetAuraDataByIndex, api.UnitAura
    if type(byIndex) ~= "function" and type(legacy) ~= "function" then return nil, false end
    local ids = {}
    for i = 1, Stats.MAX_AURAS do
        local id, name
        if type(byIndex) == "function" then
            local ok, data = pcall(byIndex, "player", i, filter)
            if not ok or IsSecret(data) then return nil, true end
            if type(data) ~= "table" then break end
            id, name = data.spellId, data.name
        else
            local ok, n, got = Pack(pcall(legacy, "player", i, filter))
            if not ok then return nil, true end
            if n == 0 or got[1] == nil then break end
            id, name = got[10], got[1]
        end
        if IsSecret(id) then return nil, true end
        if type(id) == "number" then
            ids[#ids + 1] = id
            if names and names[id] == nil and type(name) == "string" and not IsSecret(name) then
                names[id] = name
            end
        end
    end
    return ids, false
end

--[[
One snapshot. ctx = { reason, now (time()), clock (GetTime()), encounter = { id, name } or
nil, names (the shared spell id -> name table, written to) }. Returns the snapshot table;
the layout is in the doc named at the top.
]]
function Stats.Read(api, ctx)
    api = api or {}
    ctx = ctx or {}
    local snap = { time = ctx.now, clock = ctx.clock, reason = ctx.reason }
    local secret = 0
    local function Add(n) secret = secret + (n or 0) end

    if ctx.encounter then
        snap.encounterID = ctx.encounter.id
        snap.encounterName = ctx.encounter.name
    end

    local stats = {}
    local anyStat = false
    for i = 1, 5 do
        local row, n = Values(api.UnitStat, "player", i)
        Add(n)
        if row then
            stats[i] = { row[1], row[2], row[3], row[4] }
            anyStat = true
        end
    end
    if anyStat then snap.stats = stats end

    local regen, n = Values(api.GetManaRegen)
    Add(n)
    if regen then snap.manaRegen = { regen[1], regen[2] } end

    snap.spellCrit, n = Value(api.GetSpellCritChance, Stats.CRIT_SCHOOL)
    Add(n)
    snap.meleeCrit, n = Value(api.GetCritChance)
    Add(n)
    snap.bonusHealing, n = Value(api.GetSpellBonusHealing)
    Add(n)
    local armor
    armor, n = Values(api.UnitArmor, "player")
    Add(n)
    if armor then snap.armor = { armor[1], armor[2], armor[3], armor[4], armor[5] } end
    snap.maxMana, n = Value(api.UnitPowerMax, "player", 0)
    Add(n)

    local hidden
    snap.buffs, hidden = ReadAuras(api, "HELPFUL", ctx.names)
    if hidden then Add(1) end
    snap.debuffs, hidden = ReadAuras(api, "HARMFUL", ctx.names)
    if hidden then Add(1) end

    if secret > 0 then snap.secret = secret end
    return snap
end

local MEASURED = { "stats", "manaRegen", "spellCrit", "meleeCrit", "bonusHealing", "armor", "maxMana", "buffs", "debuffs" }

local function Equal(a, b)
    if type(a) ~= "table" or type(b) ~= "table" then return a == b end
    for k, v in pairs(a) do
        if not Equal(v, b[k]) then return false end
    end
    for k in pairs(b) do
        if a[k] == nil then return false end
    end
    return true
end

-- True when two snapshots hold the same measurements (every stat, aura id and number;
-- time, reason and encounter are not compared). A nil snapshot is never the same.
function Stats.Same(a, b)
    if type(a) ~= "table" or type(b) ~= "table" then return false end
    for _, k in ipairs(MEASURED) do
        if not Equal(a[k], b[k]) then return false end
    end
    return true
end

-- True when the client says auras are hidden right now (in combat on this client).
function Stats.AurasHidden(api)
    local fn = api and api.ShouldAurasBeSecret
    if type(fn) ~= "function" then return false end
    local ok, hidden = pcall(fn)
    return ok and hidden == true
end

--------------------------------------------------------------------------------
-- Storage
--------------------------------------------------------------------------------

-- The per-character store in cdb, made whole if a field is missing. nil without a cdb.
function Stats.Store(cdb)
    if type(cdb) ~= "table" then return nil end
    local store = cdb.stats
    if type(store) ~= "table" then
        store = {}
        cdb.stats = store
    end
    if type(store.snapshots) ~= "table" then store.snapshots = {} end
    if type(store.spellNames) ~= "table" then store.spellNames = {} end
    for _, k in ipairs({ "raid", "estimates", "inspectLog" }) do
        if type(store[k]) ~= "table" then store[k] = {} end
    end
    store.version = store.version or Stats.VERSION
    return store
end

-- Appends snap and drops the oldest until at most cap remain. Returns the count kept.
function Stats.Push(store, snap, cap)
    local list = store.snapshots
    list[#list + 1] = snap
    cap = cap or Stats.CAP
    local over = #list - cap
    if over > 0 then
        -- One shift for the whole overflow, not one table.remove per dropped entry.
        local n = #list
        for i = 1, n - over do list[i] = list[i + over] end
        for i = n - over + 1, n do list[i] = nil end
    end
    return #list
end

--------------------------------------------------------------------------------
-- The recorder
--------------------------------------------------------------------------------

--[[
deps = {
    api       Stats.ClientAPI()'s shape
    store     fn() -> the store, or nil when the saved tables are not in hand
    enabled   fn() -> true when snapshots are on; false makes every call return at once
    after     fn(seconds, callback), C_Timer.After's shape
    now       fn() -> time()
    clock     fn() -> GetTime()
    cap       snapshots kept (Stats.CAP by default)
}
Returns rec with rec.Handle(event, ...), rec.Snapshot(reason) -> snap or nil,
rec.Encounter() -> { id, name } or nil, and rec.Reset().
]]
function Stats.NewRecorder(deps)
    local rec = {}
    local encounter
    local auraPending = false

    local function On()
        return deps.enabled() == true
    end

    -- dedupe: skip when nothing measured differs from the newest saved snapshot.
    function rec.Snapshot(reason, dedupe)
        if not On() then return nil end
        local store = deps.store()
        if not store then return nil end
        local snap = Stats.Read(deps.api, {
            reason = reason, now = deps.now(), clock = deps.clock(),
            encounter = encounter, names = store.spellNames,
        })
        if dedupe and Stats.Same(snap, store.snapshots[#store.snapshots]) then return nil end
        Stats.Push(store, snap, deps.cap)
        return snap
    end

    local function SettledAuras()
        auraPending = false
        if not On() or Stats.AurasHidden(deps.api) then return end
        rec.Snapshot("aura", true)
    end

    function rec.Handle(event, ...)
        if not On() then return end
        if event == "ENCOUNTER_START" then
            local id, name = ...
            encounter = {
                id = (not IsSecret(id) and type(id) == "number") and id or nil,
                name = (not IsSecret(name) and type(name) == "string") and name or nil,
            }
            rec.Snapshot("encounter")
        elseif event == "ENCOUNTER_END" then
            encounter = nil
        elseif event == "PLAYER_REGEN_DISABLED" then
            rec.Snapshot("combat")
        elseif event == "UNIT_AURA" then
            local unit = ...
            if unit ~= "player" or auraPending then return end
            auraPending = true
            deps.after(Stats.AURA_SETTLE, SettledAuras)
        end
    end

    function rec.Encounter()
        return encounter
    end

    function rec.Reset()
        encounter = nil
        auraPending = false
    end

    return rec
end

--------------------------------------------------------------------------------
-- The client side
--------------------------------------------------------------------------------

local recorder
local listening = false

local function Enabled()
    return ns.db ~= nil and ns.db.settings.statSnapshots == true
end

local function Recorder()
    if recorder then return recorder end
    recorder = Stats.NewRecorder({
        api = Stats.ClientAPI(),
        store = function() return Stats.Store(ns.cdb) end,
        enabled = Enabled,
        after = function(seconds, fn) C_Timer.After(seconds, fn) end,
        now = time,
        clock = GetTime,
    })
    return recorder
end

local function Deliver(event, ...)
    Recorder().Handle(event, ...)
end

-- Brings `events` (ns.Events' shape) and `auraFrame` (a frame for the player's UNIT_AURA)
-- in line with `on`, given whether it was listening. Returns whether it is listening now.
-- RegisterUnitEvent keeps other units' auras off the frame; without it the frame takes
-- every UNIT_AURA and its handler drops the rest.
function Stats.Sync(events, on, was, auraFrame)
    on = on == true
    if on == (was == true) then return on end
    for _, event in ipairs(EVENTS) do
        if on then
            if not pcall(events.On, event, KEY, Deliver) then pcall(events.Off, event, KEY) end
        else
            events.Off(event, KEY)
        end
    end
    if auraFrame then
        if on then
            local unitOnly = type(auraFrame.RegisterUnitEvent) == "function"
                and pcall(auraFrame.RegisterUnitEvent, auraFrame, "UNIT_AURA", "player")
            if not unitOnly then pcall(auraFrame.RegisterEvent, auraFrame, "UNIT_AURA") end
        else
            pcall(auraFrame.UnregisterEvent, auraFrame, "UNIT_AURA")
        end
    end
    return on
end

local auraFrame

local function AuraFrame()
    if auraFrame then return auraFrame end
    auraFrame = CreateFrame("Frame")
    auraFrame:SetScript("OnEvent", function(_, event, unit)
        if unit == "player" then Deliver(event, unit) end
    end)
    return auraFrame
end

-- Listens while the setting is on and drops every event while it is off.
function Stats.Apply()
    listening = Stats.Sync(ns.Events, Enabled(), listening, AuraFrame())
    if not listening and recorder then recorder.Reset() end
    return listening
end

function Stats.IsListening()
    return listening
end

-- On/off from the settings page and /mfd stats on|off.
function Stats.SetEnabled(on)
    if not ns.db then return end
    ns.db.settings.statSnapshots = on and true or false
    Stats.Apply()
end

local function Count()
    local store = ns.cdb and ns.cdb.stats
    return type(store) == "table" and type(store.snapshots) == "table" and #store.snapshots or 0
end

local function Others()
    local raid = ns.RaidStats and ns.RaidStats.Count and ns.RaidStats.Count() or 0
    local est = ns.Inspect and ns.Inspect.Count and ns.Inspect.Count() or 0
    return raid, est
end

-- One line, always. A bare /mfd stats takes a snapshot when on, and always sends this
-- client's stats to the group (RaidStats; sending has no switch).
local function Command(rest)
    if not ns.db then
        ns.Print("the saved settings are not in hand yet.")
        return
    end
    local word = ((rest or ""):match("^%s*(%S*)") or ""):lower()
    if word == "on" or word == "off" then
        Stats.SetEnabled(word == "on")
        if ns.UISettings and ns.UISettings.Refresh then pcall(ns.UISettings.Refresh) end
    else
        if Enabled() then Recorder().Snapshot("manual") end
        if ns.RaidStats and ns.RaidStats.ShareNow then pcall(ns.RaidStats.ShareNow, "manual") end
    end
    local raid, est = Others()
    if Enabled() then
        ns.Printf("stat snapshots are |cff44ff44on|r: %d stored (at most %d), %d from the group, %d gear estimates.",
            Count(), Stats.CAP, raid, est)
    else
        ns.Printf("stat snapshots are |cffff4444off|r: %d stored, %d from the group, %d gear estimates.",
            Count(), raid, est)
    end
end

ns.AddCommand("stats", "snapshot and send your stats now; on|off saves your own", Command, "stats [on|off]")

ns.OnReady("stats", function()
    if IC_HEADLESS then return end
    Stats.Apply()
end)

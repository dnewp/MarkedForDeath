local addonName, ns = ...

--[[
Inspect: an estimate of a raider's stats from their gear, for anyone whose Marked For
Death sent no exact stats that night (RaidStats.lua). Runs only while "Collect raid
stats" is on.

A member is inspected only from a minute after the first pull since they joined, so
clients that send their exact stats at the pull are never inspected. One unit at a time, out of combat, at most one NotifyInspect every INSPECT_GAP seconds,
never while the player's own inspect window is open or for USER_QUIET seconds after the
player inspected someone themselves (NotifyInspect is hooked to see that). Each member is
done once per night; an estimate sums GetItemStats over the worn items and keeps each
item's enchant id. Enchant stats, set bonuses, talents and base stats are not in it, and
the row says so in `missing`.

Failures (no INSPECT_READY in INSPECT_WAIT seconds, no items read at all, a worn item
with no link, item data that stays uncached after one ITEM_WAIT, combat starting
mid-inspect) count an attempt and retry after BACKOFF; after MAX_ATTEMPTS in a night the
member is saved as "inspect failed". Out of range, not visible, offline, CanInspect false,
the player's own inspect, the unit changing hands and another addon clearing the inspect
(ClearInspectPlayer is hooked) are not failures: the member waits REQUEUE seconds. Every
attempt's reason goes in the saved inspect log, so the data shows why a row is missing.

The queue is Inspect.NewQueue with the client handed in, so Tests_RaidStats.lua drives it
with fakes; the ns.OnReady hook builds the real one and returns early on IC_HEADLESS.
]]

ns.Inspect = ns.Inspect or {}
local Inspect = ns.Inspect

local Env = LibStub("LibICEnv-1.0")
local IsSecret = Env.IsSecret

Inspect.INSPECT_GAP = 4         -- seconds between our NotifyInspect calls
Inspect.INSPECT_WAIT = 5        -- seconds INSPECT_READY may take
Inspect.ITEM_WAIT = 2           -- seconds uncached item data gets before it counts as incomplete
Inspect.REQUEUE = 20            -- seconds a member who cannot be inspected now waits
Inspect.ARM_GRACE = 60          -- seconds after a pull before members with no exact stats are queued
Inspect.USER_QUIET = 10         -- seconds after the player's own NotifyInspect
Inspect.BACKOFF = { 30, 120, 300 }   -- seconds before attempt 2, 3, then 4 and 5
Inspect.MAX_ATTEMPTS = 5        -- failed attempts in a night before giving up
Inspect.CAP = 1000              -- estimate rows kept per character
Inspect.LOG_CAP = 500           -- inspect log entries kept
Inspect.NIGHT_SHIFT = 6 * 3600  -- seconds: a night runs 06:00 to 06:00 local, so a raid past midnight is one night
Inspect.MAX_AURAS = 40
Inspect.SLOTS = { 1, 2, 3, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18 }   -- worn slots, no shirt or tabard
-- What an estimate leaves out, by code: a row stores the code, not the words.
Inspect.MISSING_CODE = 1
Inspect.MISSING = { [1] = { "enchant stats", "set bonuses", "talents", "base stats", "buff effects" } }

--------------------------------------------------------------------------------
-- Pure
--------------------------------------------------------------------------------

-- The night a time() belongs to, as "YYYY-MM-DD". dateFn is date (os.date in the cases).
function Inspect.Night(t, dateFn)
    return (dateFn or date)("%Y-%m-%d", t - Inspect.NIGHT_SHIFT)
end

-- The epoch seconds a night ("YYYY-MM-DD") starts and ends, for comparing rows by number
-- rather than formatting every row's time. timeFn is time (os.time in the cases).
function Inspect.NightBounds(t, dateFn, timeFn)
    local d = (dateFn or date)("*t", t - Inspect.NIGHT_SHIFT)
    local start = (timeFn or time)({ year = d.year, month = d.month, day = d.day, hour = 0, min = 0, sec = 0 })
        + Inspect.NIGHT_SHIFT
    return start, start + 86400
end

-- Seconds before the next try after `attempts` failures (1 -> 30, 2 -> 120, 3+ -> 300).
function Inspect.Backoff(attempts)
    local b = Inspect.BACKOFF
    return b[math.min(math.max(attempts, 1), #b)]
end

-- An item link's item id and enchant id (nil when none), or nil.
function Inspect.ParseLink(link)
    if type(link) ~= "string" then return nil end
    local id, enchant = link:match("item:(%d+):(%-?%d*)")
    id = tonumber(id)
    if not id then return nil end
    enchant = tonumber(enchant)
    if enchant == 0 then enchant = nil end
    return id, enchant
end

-- "ITEM_MOD_SPIRIT_SHORT" -> "SPIRIT"; other keys as they are.
function Inspect.StatKey(key)
    return (tostring(key):gsub("^ITEM_MOD_", ""):gsub("_SHORT$", ""))
end

local function Push(list, row, cap)
    list[#list + 1] = row
    local over = #list - cap
    if over > 0 then
        local n = #list
        for i = 1, n - over do list[i] = list[i + over] end
        for i = n - over + 1, n do list[i] = nil end
    end
    return #list
end
Inspect.Push = Push

--[[
deps = {
    api       { NotifyInspect, CanInspect, UnitIsVisible, UnitIsConnected,
                CheckInteractDistance, UnitGUID, GetInventoryItemLink, GetInventoryItemID,
                GetItemStats, GetAuraDataByIndex, ClearInspectPlayer, RequestItem,
                InspectBusy(guid), InCombat }, any of them missing. InspectBusy says the
                player's own inspect window is open, or would open for guid.
    store     fn() -> the Stats store (estimates, inspectLog and raid are read and written)
    enabled   fn() -> true while collecting
    roster    fn() -> { { unit, guid, name, isMe }, ... } the group now
    now       fn() -> seconds; GetTime() in game, used for every wait
    epoch     fn() -> time(), stamped on rows and used for the night
    dateFn    date's shape, timeFn time's shape
}
A member is inspected only from ARM_GRACE seconds after the first pull since they joined
(q.OnPull), so a client that sends exact stats at the pull is never inspected.
Returns q with Sync, Tick, OnPull, OnInspectReady, OnUserInspect, OnClear, OnCombat,
Satisfied, Entry, Pending, Paused, Size, ReadyCount.
]]
function Inspect.NewQueue(deps)
    local q = {}
    local api = deps.api or {}
    local entries = {}          -- guid -> { guid, unit, name, attempts, nextAt, lastReason }
    local order = {}            -- guids in the order they joined
    local doneTonight = {}      -- guid -> true: an estimate, a failure or exact stats tonight
    local night
    local pending               -- { guid, unit, name, at, itemWaitUntil }
    local lastSent = -math.huge
    local userAt = -math.huge
    local paused = false
    local selfCalling = false
    local selfClearing = false
    local nightStart, nightEnd

    local function Call(fn, ...)
        if type(fn) ~= "function" then return nil end
        local ok, a, b = pcall(fn, ...)
        if not ok then return nil end
        if IsSecret(a) then return nil end
        return a, b
    end

    local function Store()
        return deps.store()
    end

    local function Busy(guid)
        return Call(api.InspectBusy, guid) == true
    end

    -- Clears the client's inspect data, unless the player's own window wants it.
    local function Clear(guid)
        if Busy(guid) or type(api.ClearInspectPlayer) ~= "function" then return end
        selfClearing = true
        pcall(api.ClearInspectPlayer)
        selfClearing = false
    end

    local function Tonight()
        return Inspect.Night(deps.epoch(), deps.dateFn)
    end

    local function Log(entry, reason, failed)
        local store = Store()
        if not store then return end
        if type(store.inspectLog) ~= "table" then store.inspectLog = {} end
        Push(store.inspectLog, { guid = entry.guid, name = entry.name, at = deps.epoch(), night = night,
            reason = reason, attempt = entry.attempts, failed = failed or nil }, Inspect.LOG_CAP)
    end

    local function Remove(guid)
        entries[guid] = nil
        for i, g in ipairs(order) do
            if g == guid then table.remove(order, i) break end
        end
    end

    -- Who is already done tonight, read from the saved rows, and the failures already
    -- counted tonight per guid (so a reload does not start a member's count afresh).
    local function ReadSaved()
        local failures = {}
        local store = Store()
        if not store then return failures end
        for _, row in ipairs(type(store.estimates) == "table" and store.estimates or {}) do
            if row.night == night and row.guid then doneTonight[row.guid] = true end
        end
        for _, row in ipairs(type(store.raid) == "table" and store.raid or {}) do
            if row.guid and type(row.at) == "number" and row.at >= nightStart and row.at < nightEnd then
                doneTonight[row.guid] = true
            end
        end
        for _, row in ipairs(type(store.inspectLog) == "table" and store.inspectLog or {}) do
            if row.night == night and row.failed and row.guid then
                failures[row.guid] = (failures[row.guid] or 0) + 1
            end
        end
        return failures
    end

    -- Brings the queue in line with the group: members not done tonight join, members
    -- who left go. A new night starts every count afresh.
    function q.Sync()
        if deps.enabled() ~= true then
            entries, order, pending = {}, {}, nil
            return 0
        end
        local tonight = Tonight()
        if tonight ~= night then
            night = tonight
            nightStart, nightEnd = Inspect.NightBounds(deps.epoch(), deps.dateFn, deps.timeFn)
            entries, order, doneTonight = {}, {}, {}
        end
        local failures = ReadSaved()
        local present = {}
        for _, m in ipairs(deps.roster() or {}) do
            if type(m.guid) == "string" and not m.isMe then
                present[m.guid] = true
                local e = entries[m.guid]
                if e then
                    e.unit, e.name = m.unit, m.name or e.name
                elseif not doneTonight[m.guid] and (failures[m.guid] or 0) < Inspect.MAX_ATTEMPTS then
                    entries[m.guid] = { guid = m.guid, unit = m.unit, name = m.name,
                        attempts = failures[m.guid] or 0, nextAt = -math.huge }
                    order[#order + 1] = m.guid
                end
            end
        end
        for _, guid in ipairs({ unpack(order) }) do
            if not present[guid] or doneTonight[guid] then Remove(guid) end
        end
        if pending and not present[pending.guid] then pending = nil end
        return #order
    end

    -- A failed attempt: count it, log it, and either wait the backoff or give up for the night.
    local function Fail(entry, reason)
        entry.attempts = entry.attempts + 1
        entry.lastReason = reason
        Log(entry, reason, true)
        if entry.attempts >= Inspect.MAX_ATTEMPTS then
            local store = Store()
            if store then
                if type(store.estimates) ~= "table" then store.estimates = {} end
                Push(store.estimates, { kind = "estimate", status = "inspect failed", guid = entry.guid,
                    name = entry.name, night = night, at = deps.epoch(), attempts = entry.attempts,
                    reason = reason }, Inspect.CAP)
            end
            doneTonight[entry.guid] = true
            Remove(entry.guid)
            return
        end
        entry.nextAt = deps.now() + Inspect.Backoff(entry.attempts)
    end

    -- Not a failure: wait and try again. The reason is logged when it changes.
    local function Requeue(entry, reason)
        entry.nextAt = deps.now() + Inspect.REQUEUE
        if entry.lastReason ~= reason then
            entry.lastReason = reason
            Log(entry, reason, false)
        end
    end

    local function FailPending(reason)
        local p = pending
        pending = nil
        if p then Clear(p.guid) end
        local entry = p and entries[p.guid]
        if entry then Fail(entry, reason) end
    end

    -- The inspect in flight ends without counting: the member waits and is tried again.
    local function RequeuePending(reason)
        local p = pending
        pending = nil
        local entry = p and entries[p.guid]
        if entry then Requeue(entry, reason) end
    end

    -- Why a unit cannot be inspected now, or nil when it can.
    local function NotNow(entry)
        if Call(api.UnitGUID, entry.unit) ~= entry.guid then return "moved" end
        if Call(api.UnitIsConnected, entry.unit) == false then return "offline" end
        if type(api.UnitIsVisible) == "function" and Call(api.UnitIsVisible, entry.unit) ~= true then return "not_visible" end
        if type(api.CanInspect) == "function" and Call(api.CanInspect, entry.unit) ~= true then return "cannot_inspect" end
        if type(api.CheckInteractDistance) == "function" and Call(api.CheckInteractDistance, entry.unit, 1) ~= true then
            return "out_of_range"
        end
        return nil
    end

    -- Reads the inspected unit's gear. Returns the row, or nil and why: "moved" (the unit
    -- is someone else now), "incomplete" (an item has no link or no stats yet) or
    -- "no_items" (nothing read at all, which no raider is).
    local function ReadGear(p)
        if Call(api.UnitGUID, p.unit) ~= p.guid then return nil, "moved" end
        local items, enchants, totals = {}, {}, {}
        local incomplete = false
        local read = 0
        for _, slot in ipairs(Inspect.SLOTS) do
            local link = Call(api.GetInventoryItemLink, p.unit, slot)
            local id, enchant = Inspect.ParseLink(link)
            if not id then
                local worn = Call(api.GetInventoryItemID, p.unit, slot)
                if worn then
                    incomplete = true
                    if type(api.RequestItem) == "function" then pcall(api.RequestItem, worn) end
                end
            else
                read = read + 1
                items[slot] = id
                enchants[slot] = enchant
                local stats = Call(api.GetItemStats, link)
                if type(stats) ~= "table" then
                    incomplete = true
                    if type(api.RequestItem) == "function" then pcall(api.RequestItem, id) end
                else
                    for key, v in pairs(stats) do
                        if type(v) == "number" and not IsSecret(v) then
                            local k = Inspect.StatKey(key)
                            totals[k] = (totals[k] or 0) + v
                        end
                    end
                end
            end
        end
        if incomplete then return nil, "incomplete" end
        if read == 0 then return nil, "no_items" end
        local auras = {}
        if type(api.GetAuraDataByIndex) == "function" then
            for i = 1, Inspect.MAX_AURAS do
                local data = Call(api.GetAuraDataByIndex, p.unit, i, "HELPFUL")
                if type(data) ~= "table" then break end
                local sid = data.spellId
                if type(sid) == "number" and not IsSecret(sid) then auras[#auras + 1] = sid end
            end
        end
        return { kind = "estimate", status = "ok", guid = p.guid, name = p.name, night = night,
            at = deps.epoch(), items = items, enchants = enchants, totals = totals, auras = auras,
            missing = Inspect.MISSING_CODE }
    end

    local function Finish(p, row)
        pending = nil
        local entry = entries[p.guid]
        local store = Store()
        if store then
            if type(store.estimates) ~= "table" then store.estimates = {} end
            row.attempts = (entry and entry.attempts or 0) + 1
            Push(store.estimates, row, Inspect.CAP)
        end
        doneTonight[p.guid] = true
        Remove(p.guid)
        Clear(p.guid)
    end

    local function TryRead(p)
        local row, why = ReadGear(p)
        if row then
            Finish(p, row)
        elseif why == "moved" then
            RequeuePending("moved")
        elseif why == "no_items" then
            FailPending("no_items")
        elseif not p.itemWaitUntil then
            p.itemWaitUntil = deps.now() + Inspect.ITEM_WAIT
        elseif deps.now() >= p.itemWaitUntil then
            FailPending("incomplete_items")
        end
    end

    -- One step: watch the inspect in flight, or start the next one. Called once a second.
    -- Returns what it did, for the cases.
    function q.Tick()
        if deps.enabled() ~= true then return "off" end
        if paused or Call(api.InCombat) then return "paused" end
        local now = deps.now()
        if pending then
            if pending.ready then
                TryRead(pending)
                return "reading"
            end
            if now - pending.at >= Inspect.INSPECT_WAIT then
                FailPending("timeout")
                return "timeout"
            end
            return "waiting"
        end
        if Busy(nil) or now - userAt < Inspect.USER_QUIET then return "user" end
        if now - lastSent < Inspect.INSPECT_GAP then return "gap" end
        for _, guid in ipairs({ unpack(order) }) do
            local entry = entries[guid]
            if entry and entry.readyAt and now >= entry.readyAt and now >= entry.nextAt then
                local why = NotNow(entry)
                if not why and Busy(entry.guid) then why = "user_window" end
                if why then
                    Requeue(entry, why)
                else
                    if type(api.NotifyInspect) ~= "function" then return "no api" end
                    selfCalling = true
                    local ok = pcall(api.NotifyInspect, entry.unit)
                    selfCalling = false
                    lastSent = now
                    if not ok then
                        Fail(entry, "notify_error")
                        return "failed"
                    end
                    pending = { guid = entry.guid, unit = entry.unit, name = entry.name, at = now }
                    return "sent"
                end
            end
        end
        return "idle"
    end

    -- An answer for anyone but the member in flight is late or someone else's: ignored,
    -- and the member in flight still times out normally.
    function q.OnInspectReady(guid)
        if not pending then return end
        if IsSecret(guid) or guid ~= pending.guid then return end
        pending.ready = true
        if not paused then TryRead(pending) end
    end

    -- The hook on NotifyInspect: our own call is ignored, the player's backs us off.
    function q.OnUserInspect()
        if selfCalling then return end
        userAt = deps.now()
        if pending then RequeuePending("user_inspect") end
    end

    -- The hook on ClearInspectPlayer: another addon (VuhDo and DBM do this) wiped the
    -- inspect in flight. Not a failure; the member is tried again.
    function q.OnClear()
        if selfClearing or not pending then return end
        RequeuePending("cleared")
    end

    -- A pull started: every member not yet waiting for one is inspected ARM_GRACE seconds
    -- from now. A member who joins later waits for the next pull.
    function q.OnPull()
        local at = deps.now() + Inspect.ARM_GRACE
        for _, e in pairs(entries) do
            if not e.readyAt then e.readyAt = at end
        end
    end

    function q.ReadyCount()
        local n = 0
        for _, e in pairs(entries) do
            if e.readyAt then n = n + 1 end
        end
        return n
    end

    function q.OnCombat(inCombat)
        paused = inCombat == true
        if paused and pending then FailPending("combat") end
    end

    -- Exact stats arrived for guid: it leaves the queue at once.
    function q.Satisfied(guid)
        doneTonight[guid] = true
        if pending and pending.guid == guid then pending = nil end
        Remove(guid)
    end

    function q.Entry(guid) return entries[guid] end
    function q.Pending() return pending end
    function q.Paused() return paused end
    function q.Size() return #order end

    return q
end

--------------------------------------------------------------------------------
-- The client side
--------------------------------------------------------------------------------

local KEY = "inspect"
local queue
local ticker

local function Enabled()
    return ns.db ~= nil and ns.db.settings.collectRaidStats == true
end

local function ClientAPI()
    local items = C_Item
    -- Busy when the player's own inspect window is open, or would open on INSPECT_READY
    -- for guid (InspectFrame keeps a stale unit), or the talent frame is inspecting.
    local function Busy(guid)
        local frame = InspectFrame
        if type(frame) == "table" then
            if type(frame.IsShown) == "function" and frame:IsShown() == true then return true end
            if guid and type(frame.unit) == "string" and type(UnitGUID) == "function" then
                local ok, g = pcall(UnitGUID, frame.unit)
                if ok and g == guid then return true end
            end
        end
        local spells = PlayerSpellsFrame
        if type(spells) == "table" and type(spells.IsInspecting) == "function" then
            local ok, inspecting = pcall(spells.IsInspecting, spells)
            if ok and inspecting == true then return true end
        end
        return false
    end
    return {
        NotifyInspect = NotifyInspect,
        CanInspect = CanInspect,
        UnitIsVisible = UnitIsVisible,
        UnitIsConnected = UnitIsConnected,
        CheckInteractDistance = CheckInteractDistance,
        UnitGUID = UnitGUID,
        GetInventoryItemLink = GetInventoryItemLink,
        GetInventoryItemID = GetInventoryItemID,
        GetItemStats = (type(items) == "table" and items.GetItemStats) or GetItemStats,
        GetAuraDataByIndex = type(C_UnitAuras) == "table" and C_UnitAuras.GetAuraDataByIndex or nil,
        ClearInspectPlayer = ClearInspectPlayer,
        RequestItem = type(items) == "table" and items.RequestLoadItemDataByID or nil,
        InspectBusy = Busy,
        InCombat = function() return LibStub("LibICRestrict-1.0").InCombat() end,
    }
end

local function Roster()
    local group = ns.RaidStats and ns.RaidStats.Group and ns.RaidStats.Group() or {}
    return type(group.members) == "table" and group.members or {}
end

local function StopTicker()
    if ticker then ticker:Cancel() ticker = nil end
end

local function StartTicker()
    if ticker or not queue or queue.Size() == 0 then return end
    ticker = C_Timer.NewTicker(1, function()
        if not queue or queue.Size() == 0 or not Enabled() then
            StopTicker()
            return
        end
        queue.Tick()
    end)
end

-- Called by RaidStats after it reads the group.
function Inspect.RosterChanged()
    if not queue then return end
    queue.Sync()
    if queue.ReadyCount() > 0 then StartTicker() else StopTicker() end
end

-- A pull started: members with no exact stats yet are inspected ARM_GRACE seconds later.
function Inspect.OnPull()
    if not queue then return end
    queue.Sync()
    queue.OnPull()
    C_Timer.After(Inspect.ARM_GRACE + 1, Inspect.RosterChanged)
end

function Inspect.Satisfied(guid)
    if queue then queue.Satisfied(guid) end
end

function Inspect.Count()
    local store = ns.cdb and ns.cdb.stats
    return type(store) == "table" and type(store.estimates) == "table" and #store.estimates or 0
end

ns.OnReady("inspect", function()
    if IC_HEADLESS then return end
    queue = Inspect.NewQueue({
        api = ClientAPI(),
        store = function() return ns.Stats.Store(ns.cdb) end,
        enabled = Enabled,
        roster = Roster,
        now = GetTime,
        epoch = time,
    })
    if type(hooksecurefunc) == "function" and type(ClearInspectPlayer) == "function" then
        hooksecurefunc("ClearInspectPlayer", function() queue.OnClear() end)
    end
    if type(hooksecurefunc) == "function" and type(NotifyInspect) == "function" then
        hooksecurefunc("NotifyInspect", function() queue.OnUserInspect() end)
    end
    ns.Events.On("INSPECT_READY", KEY, function(_, guid) queue.OnInspectReady(guid) end)
    ns.Events.On("PLAYER_REGEN_DISABLED", KEY, function() queue.OnCombat(true) end)
    ns.Events.On("PLAYER_REGEN_ENABLED", KEY, function()
        queue.OnCombat(false)
        Inspect.RosterChanged()
    end)
    Inspect.RosterChanged()
end)

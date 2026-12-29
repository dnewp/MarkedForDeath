local addonName, ns = ...

--[[
LootHistory: who got what, per raid night, and the drops seen after kills. Pure: no client
call, ever. Saved in db.lootHistory; exported as "mfd-loot-history" v1 for Logs Forever
(format agreed in Docs/forever/specs/2026-11-10-mfd-loot-design.md).

    history = { nights = { { night, last, instanceId, instanceName, difficulty, awards, drops, n } } }

    LootHistory.Award(history, a)   -> the stored award, with its id
        a = { at, itemId, instanceId, instanceName, difficulty, boss = { name, encounterId? },
              winner = { name, guid, class }, how = "roll"|"council"|"lockbox"|"enchanter"|"direct",
              roll?, council? = { answer, votes, voters? }, prio? = { place, teamId, phase }, lockbox?, lootMaster = { name, guid } }
    LootHistory.Drop(history, d)    -> the stored drop, or nil when that drop is already in
        d = { at, itemId, instanceId, instanceName, difficulty, boss, via = "window"|"chat", lootMaster }
    LootHistory.ForPlayer(history, guid)  -> { award, ... } oldest first
    LootHistory.Since(history, guid, at)  -> how many awards that player had since `at`
    LootHistory.Find(history, id)         -> the stored award with that id, or nil
    LootHistory.MarkUndone(entry, at)     -> true once; sets entry.undone = at. The row is never
        deleted (history is an audit trail); ForPlayer and Since skip undone awards, the export
        carries `undone` (additive: absent on a live award).
    LootHistory.ExportDoc(history, lootMaster) -> the "mfd-loot-history" v1 document, fresh tables only
    LootHistory.Export(history, lootMaster) -> JSON.Encode(ExportDoc(history, lootMaster))

Nights follow the attendance rule: a new night for an instance and difficulty when nothing
was recorded there in the 12 hours before. Ids are "<lootMasterGuid>-<at>-<itemId>-<n>", n
counting within the night, so the site can upsert overlapping uploads.
]]

ns.LootHistory = ns.LootHistory or {}
local LootHistory = ns.LootHistory
local JSON = LibStub("LibICJSON-1.0")

-- A drop seen again within this many seconds of the first sighting is the same drop.
LootHistory.SAME_DROP = 120

local function Gap()
    return (ns.Attendance and ns.Attendance.NIGHT_GAP) or 43200
end

local function NightFor(history, e)
    history.nights = history.nights or {}
    for i = #history.nights, 1, -1 do
        local n = history.nights[i]
        -- In the night when it falls within the gap of the night's span on either side:
        -- a drop recorded just before the first award belongs to the same night.
        if n.instanceId == e.instanceId and n.difficulty == e.difficulty
            and e.at >= n.night - Gap() and e.at - n.last <= Gap() then
            if e.at > n.last then n.last = e.at end
            if e.at < n.night then n.night = e.at end
            return n
        end
    end
    local n = { night = e.at, last = e.at, instanceId = e.instanceId, instanceName = e.instanceName,
        difficulty = e.difficulty, awards = {}, drops = {}, n = 0 }
    history.nights[#history.nights + 1] = n
    return n
end

local function NewId(night, e)
    night.n = (night.n or 0) + 1
    local guid = e.lootMaster and e.lootMaster.guid or "unknown"
    return string.format("%s-%d-%d-%d", guid, e.at, e.itemId, night.n)
end

local function Boss(b)
    if type(b) ~= "table" then return b end
    return { name = b.name, encounterId = b.encounterId }
end

function LootHistory.Award(history, a)
    local night = NightFor(history, a)
    local w = a.winner or {}
    local award = { id = NewId(night, a), at = a.at, itemId = a.itemId, boss = Boss(a.boss),
        winner = { name = w.name, guid = w.guid, class = w.class }, how = a.how,
        roll = a.roll, council = a.council, lockbox = a.lockbox, prio = a.prio }
    night.awards[#night.awards + 1] = award
    return award
end

local function SameBoss(x, y)
    if type(x) ~= "table" or type(y) ~= "table" then return x == y end
    if x.encounterId and y.encounterId then return x.encounterId == y.encounterId end
    return x.name == y.name
end

function LootHistory.Drop(history, d)
    local night = NightFor(history, d)
    for _, old in ipairs(night.drops) do
        if old.itemId == d.itemId and SameBoss(old.boss, d.boss)
            and math.abs(d.at - old.at) <= LootHistory.SAME_DROP then
            return nil
        end
    end
    local drop = { id = NewId(night, d), at = d.at, itemId = d.itemId, boss = Boss(d.boss), via = d.via }
    night.drops[#night.drops + 1] = drop
    return drop
end

function LootHistory.ForPlayer(history, guid)
    local out = {}
    for _, n in ipairs(history.nights or {}) do
        for _, a in ipairs(n.awards) do
            if a.winner and a.winner.guid == guid and not a.undone then out[#out + 1] = a end
        end
    end
    table.sort(out, function(x, y) return x.at < y.at end)
    return out
end

function LootHistory.Since(history, guid, at)
    local count = 0
    for _, a in ipairs(LootHistory.ForPlayer(history, guid)) do
        if a.at >= at then count = count + 1 end
    end
    return count
end

function LootHistory.Find(history, id)
    if id == nil then return nil end
    for _, n in ipairs(type(history) == "table" and history.nights or {}) do
        for _, a in ipairs(n.awards) do
            if a.id == id then return a end
        end
    end
    return nil
end

function LootHistory.MarkUndone(entry, at)
    if type(entry) ~= "table" or entry.undone then return false end
    entry.undone = at
    return true
end

local function Copy(v)
    if type(v) ~= "table" then return v end
    local out = {}
    for k, x in pairs(v) do out[k] = Copy(x) end
    return out
end

-- Every table is new (awards and drops are copied), so a caller may keep the document in
-- saved variables beside the history it came from.
function LootHistory.ExportDoc(history, lootMaster)
    local nights = {}
    for _, n in ipairs(type(history) == "table" and history.nights or {}) do
        nights[#nights + 1] = { night = n.night, instanceId = n.instanceId, instanceName = n.instanceName,
            difficulty = n.difficulty, awards = Copy(n.awards), drops = Copy(n.drops) }
    end
    table.sort(nights, function(a, b) return a.night < b.night end)
    local lm = lootMaster or {}
    return { format = "mfd-loot-history", version = 1, source = "addon",
        lootMaster = { name = lm.name, guid = lm.guid }, nights = nights }
end

function LootHistory.Export(history, lootMaster)
    return JSON.Encode(LootHistory.ExportDoc(history, lootMaster))
end

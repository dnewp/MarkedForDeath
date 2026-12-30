local addonName, ns = ...

--[[
LootHistory: who got what, per raid night, and the drops seen after kills. Pure: no client
call, ever. Saved in db.lootHistory (account wide, never pruned); exported as
"mfd-loot-history" v1 for Logs Forever (format agreed in
Docs/forever/specs/2026-11-10-mfd-loot-design.md).

    history = { nights = { { night, last, instanceId, instanceName, difficulty, awards, drops, n,
                             received } } }

    awards     what this client gave out as the looter: exported, and counted as "awarded"
    drops      what loot windows showed: exported
    received   what this client only saw. Local: never exported, never counted by ForPlayer or
               Since. Compact rows { at, itemId, name, guid } plus, when they apply:
        n, q      the item's name and quality, only when the bundled data has no name for it
        how, by   the looter's addon said it was awarded (an "lw" message), and who that was;
                  without `how` the row is a loot line from chat
        passed    the `at` of the award that covers this loot line: the looter carrying an item
                  to its winner, or the winner's own line seen before the award. Kept, not shown
        undone    when the looter took the award back

One item makes one row on the screen however many of these see it. An award or a told row
carries `got` once its loot line is accounted for: "line" (the winner's own line) or "held"
(the looter's: it reaches the winner by trade, which prints no loot line). `got` stops a
second copy's line from being taken for the first's. It is left out of the export.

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
    LootHistory.Received(history, e)      -> the stored row, or nil when an award already covers it
        e = { at, itemId, instanceId, instanceName, difficulty, name, guid, n?, q?, me = this player }
    LootHistory.Told(history, e)          -> the stored row for an award another client made
        e = the same, with how and by (the looter's name)
    LootHistory.Settle(history, entry, itemId, looter) -> hides the loot line a new award covers
    LootHistory.Release(history, entry, itemId)  -> shows it again (an undone award)
    LootHistory.UndoTold(history, itemId, name, by, at) -> marks a told award undone, or nil
    LootHistory.HeldNight(history, itemId, looter, at)  -> the night whose loot line has the looter
        still holding this item, or nil: an award made after leaving the raid belongs there
    LootHistory.LinePatterns(strings)     -> patterns from the client's LOOT_ITEM* strings
    LootHistory.ParseLine(text, patterns) -> { itemId, link, name | self = true }, or nil
    LootHistory.LEVELS, Level(v), Keeps(level, quality)  the "Keep history for" setting
    LootHistory.LinkQuality(link)         -> 0..8 from a link's colour, or nil
    LootHistory.ExportDoc(history, lootMaster) -> the "mfd-loot-history" v1 document, fresh tables only
    LootHistory.Export(history, lootMaster) -> JSON.Encode(ExportDoc(history, lootMaster))

Nights follow the attendance rule: a new night for an instance and difficulty when nothing
was recorded there in the 12 hours before. Ids are "<lootMasterGuid>-<at>-<itemId>-<n>", n
counting within the night, so the site can upsert overlapping uploads.
]]

ns.LootHistory = ns.LootHistory or {}
local LootHistory = ns.LootHistory
local JSON = LibStub("LibICJSON-1.0")
local Name = LibStub("LibICName-1.0")

-- A drop seen again within this many seconds of the first sighting is the same drop.
LootHistory.SAME_DROP = 120
-- Seconds between an award and the winner's own loot line, either way round, for one item.
LootHistory.SAME_LOOT = 120
-- Seconds after an award in which its loot line may still come (the trade window).
LootHistory.LINE_WAIT = 7200

-- "Keep history for": the lowest item quality saved, and its words. 0 keeps everything.
LootHistory.LEVELS = { { 0, "Everything" }, { 2, "Uncommon and better" }, { 3, "Rare and better" },
    { 4, "Epic and better" } }
LootHistory.DEFAULT_LEVEL = 3

local function Gap()
    return (ns.Attendance and ns.Attendance.NIGHT_GAP) or 43200
end

--------------------------------------------------------------------------------
-- What is kept, and reading a loot line
--------------------------------------------------------------------------------

-- A saved level this version offers, else the default.
function LootHistory.Level(v)
    for _, l in ipairs(LootHistory.LEVELS) do
        if l[1] == v then return v end
    end
    return LootHistory.DEFAULT_LEVEL
end

-- An unknown quality is kept: a row too many beats a drop lost.
function LootHistory.Keeps(level, quality)
    return type(quality) ~= "number" or quality >= LootHistory.Level(level)
end

local HEX_QUALITY = { ["9d9d9d"] = 0, ["ffffff"] = 1, ["1eff00"] = 2, ["0070dd"] = 3, ["a335ee"] = 4,
    ["ff8000"] = 5, ["e6cc80"] = 6, ["00ccff"] = 7 }

-- Forever writes "|cnIQ4:" before a link; older links carry the colour itself.
function LootHistory.LinkQuality(link)
    if type(link) ~= "string" then return nil end
    local q = link:match("|cnIQ(%d):")
    if q then return tonumber(q) end
    local hex = link:match("|c%x%x(%x%x%x%x%x%x)|Hitem:")
    return hex and HEX_QUALITY[hex:lower()] or nil
end

-- The strings a loot line is made from: the player's own first, then everyone's. "Receives
-- item" lines (quests, vendors, mail) are not loot and are left alone.
LootHistory.SELF_STRINGS = { "LOOT_ITEM_SELF_MULTIPLE", "LOOT_ITEM_SELF" }
LootHistory.OTHER_STRINGS = { "LOOT_ITEM_MULTIPLE", "LOOT_ITEM" }

-- strings: { [global name] = text }. One that is missing gives no pattern, so its lines are
-- not read rather than guessed at.
function LootHistory.LinePatterns(strings)
    local out = {}
    for _, key in ipairs(LootHistory.SELF_STRINGS) do
        local p = ns.Loot.RollPattern(strings[key])
        if p then out[#out + 1] = { pattern = p, own = true } end
    end
    for _, key in ipairs(LootHistory.OTHER_STRINGS) do
        local p = ns.Loot.RollPattern(strings[key])
        if p then out[#out + 1] = { pattern = p } end
    end
    return out
end

-- The caller has already made sure the text is plain. A language may put the item before the
-- player, so the captures are told apart by which one holds the link.
function LootHistory.ParseLine(text, patterns)
    if type(text) ~= "string" then return nil end
    for _, p in ipairs(patterns or {}) do
        local a, b = text:match(p.pattern)
        local link, who = a, b
        if a and not a:find("|Hitem:", 1, true) then link, who = b, a end
        local itemId = type(link) == "string" and tonumber(link:match("|Hitem:(%d+)"))
        if itemId then
            if p.own then return { itemId = itemId, link = link, self = true } end
            if type(who) == "string" and Name.Key(who) then return { itemId = itemId, link = link, name = who } end
        end
    end
    return nil
end

--------------------------------------------------------------------------------
-- Nights, awards and drops
--------------------------------------------------------------------------------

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

--------------------------------------------------------------------------------
-- What was only seen: loot lines, and awards another client made
--------------------------------------------------------------------------------

-- The same player: by GUID when both sides have one, else by name.
local function Same(nameA, guidA, nameB, guidB)
    if guidA and guidB then return guidA == guidB end
    local key = Name.Key(nameA)
    return key ~= nil and key == Name.Key(nameB)
end

-- The nights near enough to `at` for any match: a year of them is not read on every line.
local function Near(history, at)
    local out = {}
    for _, n in ipairs(history.nights or {}) do
        if at - (n.last or at) <= Gap() then out[#out + 1] = n end
    end
    return out
end

-- fn(entry, name, guid, looter) for each award of this item that still stands, this client's
-- own and the ones it was told of. me: this player, the looter of the awards made here.
local function EachAward(history, itemId, at, me, fn)
    for _, n in ipairs(Near(history, at)) do
        for _, a in ipairs(n.awards or {}) do
            if a.itemId == itemId and not a.undone and a.winner then fn(a, a.winner.name, a.winner.guid, me) end
        end
        for _, r in ipairs(n.received or {}) do
            if r.how and r.itemId == itemId and not r.undone then fn(r, r.name, r.guid, r.by) end
        end
    end
end

-- fn(row, night) for each loot line of this item no award covers yet.
local function EachLine(history, itemId, at, fn)
    for _, n in ipairs(Near(history, at)) do
        for _, r in ipairs(n.received or {}) do
            if r.itemId == itemId and not r.how and not r.passed then fn(r, n) end
        end
    end
end

local function Store(history, e, extra)
    local night = NightFor(history, e)
    night.received = night.received or {}
    local row = { at = e.at, itemId = e.itemId, name = e.name, guid = e.guid, n = e.n, q = e.q }
    for k, v in pairs(extra or {}) do row[k] = v end
    night.received[#night.received + 1] = row
    return row
end

-- The oldest loot line that has the looter holding this item, and its night.
local function HeldLine(history, itemId, looter, at)
    local row, night
    EachLine(history, itemId, at, function(r, n)
        if Same(r.name, nil, looter, nil) and math.abs(at - r.at) <= Gap() and (not row or r.at < row.at) then
            row, night = r, n
        end
    end)
    return row, night
end

function LootHistory.HeldNight(history, itemId, looter, at)
    local _, night = HeldLine(history, itemId, looter, at)
    return night
end

-- The winner's own line when it came first, else the looter's: they carry it to the winner.
function LootHistory.Settle(history, entry, itemId, looter)
    local w = entry.winner or entry
    local own
    EachLine(history, itemId, entry.at, function(r)
        local apart = math.abs(entry.at - r.at)
        if apart <= LootHistory.SAME_LOOT and Same(r.name, r.guid, w.name, w.guid)
            and (not own or apart < math.abs(entry.at - own.at)) then
            own = r
        end
    end)
    local row = own or HeldLine(history, itemId, looter, entry.at)
    if not row then return nil end
    row.passed = entry.at
    entry.got = (own or Same(row.name, row.guid, w.name, w.guid)) and "line" or "held"
    -- A told row for an item the bundled data lacks takes the name the line carried.
    if entry.how and not entry.winner then entry.n, entry.q = entry.n or row.n, entry.q or row.q end
    return row
end

-- One line only: two copies awarded in the same second each hold their own.
function LootHistory.Release(history, entry, itemId)
    for _, n in ipairs(Near(history, entry.at)) do
        for _, r in ipairs(n.received or {}) do
            if r.itemId == itemId and r.passed ~= nil and r.passed == entry.at then
                r.passed = nil
                return r
            end
        end
    end
    return nil
end

--[[
A loot line. In order: the line an award to this player was waiting for; an award that took
the looter's copy for its own when the winner was in fact handed another (the looter's line is
shown again); the looter picking up what they have already awarded to someone, who is never
shown as its winner; else a new row.
]]
function LootHistory.Received(history, e)
    local waiting, wrong, carrying
    EachAward(history, e.itemId, e.at, e.me, function(a, name, guid, looter)
        local apart = math.abs(e.at - a.at)
        if Same(name, guid, e.name, e.guid) then
            if a.got == nil and apart <= LootHistory.LINE_WAIT and (not waiting or a.at < waiting.at) then waiting = a end
            if a.got == "held" and apart <= LootHistory.SAME_LOOT and (not wrong or a.at < wrong.at) then wrong = a end
        elseif a.got == nil and apart <= LootHistory.LINE_WAIT and Same(looter, nil, e.name, nil)
            and (not carrying or a.at < carrying.at) then
            carrying = a
        end
    end)
    if waiting then
        waiting.got = "line"
        return nil
    end
    if wrong then
        wrong.got = "line"
        LootHistory.Release(history, wrong, e.itemId)
        return nil
    end
    if carrying then
        carrying.got = "held"
        return Store(history, e, { passed = carrying.at })
    end
    return Store(history, e)
end

function LootHistory.Told(history, e)
    local row = Store(history, e, { how = e.how, by = e.by })
    LootHistory.Settle(history, row, e.itemId, e.by)
    return row
end

-- The newest standing award of this item the looter `by` told of, within a night's gap.
-- name: the winner, when the undo message said.
function LootHistory.UndoTold(history, itemId, name, by, at)
    local found
    for _, n in ipairs(Near(history, at)) do
        for _, r in ipairs(n.received or {}) do
            if r.how and r.itemId == itemId and not r.undone and Same(r.by, nil, by, nil)
                and (name == nil or Same(r.name, nil, name, nil))
                and math.abs(at - r.at) <= Gap() and (not found or r.at >= found.at) then
                found = r
            end
        end
    end
    if not found then return nil end
    LootHistory.MarkUndone(found, at)
    LootHistory.Release(history, found, itemId)
    return found
end

--------------------------------------------------------------------------------
-- Reading it back
--------------------------------------------------------------------------------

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
-- saved variables beside the history it came from. The v1 format has no place for `received`:
-- it is left out, and so is a night that holds nothing else. A night starts at its first
-- exported entry, not at a loot line seen before it.
function LootHistory.ExportDoc(history, lootMaster)
    local nights = {}
    for _, n in ipairs(type(history) == "table" and history.nights or {}) do
        local awards, drops, first = Copy(n.awards or {}), Copy(n.drops or {}), nil
        for _, a in ipairs(awards) do
            a.got = nil
            if not first or a.at < first then first = a.at end
        end
        for _, d in ipairs(drops) do
            if not first or d.at < first then first = d.at end
        end
        if first then
            nights[#nights + 1] = { night = first, instanceId = n.instanceId, instanceName = n.instanceName,
                difficulty = n.difficulty, awards = awards, drops = drops }
        end
    end
    table.sort(nights, function(a, b) return a.night < b.night end)
    local lm = lootMaster or {}
    return { format = "mfd-loot-history", version = 1, source = "addon",
        lootMaster = { name = lm.name, guid = lm.guid }, nights = nights }
end

function LootHistory.Export(history, lootMaster)
    return JSON.Encode(LootHistory.ExportDoc(history, lootMaster))
end

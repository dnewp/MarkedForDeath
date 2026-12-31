local addonName, ns = ...

--[[
Wishlist: ranked wanted-item lists per character and phase. Pure: no client call, ever.
Saved in db.wishlists; exported in the companion block's `wishlists` section.

    store = { [guid] = { [phaseId] = { items = { itemId, ... }, extras = { [itemId] = { offspec?, note? } },
                                       updatedAt } } }

phaseId is a number; 0 means the site has not named a phase yet. items is in rank order
(position 1 = rank 1 = most wanted). A list is stored only once it is changed.

    Wishlist.MAX                                 50 items to a list
    Wishlist.NOTE_MAX                            120 UTF-8 characters to a note (control characters removed first)
    Wishlist.Get(store, guid, phaseId)           -> list { items, extras, updatedAt|nil }, never nil, read only
    Wishlist.Add(store, guid, phaseId, itemId, now)            -> ok, why  ("already on it" | "full" | "not an item")
    Wishlist.Remove(store, guid, phaseId, itemId, now)         -> ok, why  ("not on it")
    Wishlist.Move(store, guid, phaseId, itemId, delta, now)    -> ok, why  (clamped; "not on it")
    Wishlist.SetItem(store, guid, phaseId, itemId, { offspec = bool, note = text }, now) -> ok, why ("not on it")
        SetItem replaces both extras: pass both offspec and note, an omitted one is cleared.
    Wishlist.Rank(list, itemId)                  -> n | nil
    Wishlist.Extra(list, itemId)                 -> { offspec, note } | nil
    Wishlist.Adopt(store, guid, phaseId, entry)  -> boolean
        entry = { updatedAt, items = { { itemId, rank, offspec?, note? } } } from the inbox; taken
        only when its updatedAt is newer than the stored list's.
    Wishlist.Settle(store, guid, phaseId, now)   -> a phase 0 list moves into phaseId when that list is empty; updatedAt = now
    Wishlist.Export(store) -> { { guid, phaseId, updatedAt, items = { { itemId, rank, offspec?, note? } } } }
        phase 0 left out; sorted by guid then phaseId; offspec always written (false when unset) and note always
        written ("" when none), so clearing either in game reaches the site.
]]

ns.Wishlist = ns.Wishlist or {}
local Wishlist = ns.Wishlist

Wishlist.MAX = 50
Wishlist.NOTE_MAX = 120

local function Find(list, itemId)
    for i, id in ipairs(list.items) do
        if id == itemId then return i end
    end
end

local function Stored(store, guid, phaseId)
    local g = store[guid]
    return g and g[phaseId]
end

-- The list to change: made on first change, so a refused change never calls this.
local function Edit(store, guid, phaseId)
    local g = store[guid]
    if not g then g = {}; store[guid] = g end
    local l = g[phaseId]
    if not l then l = { items = {}, extras = {} }; g[phaseId] = l end
    return l
end

-- Control characters out, then at most NOTE_MAX UTF-8 characters: a byte outside 0x80-0xBF
-- starts one, so the cut falls before the first byte of the next character, never inside it.
local function CleanNote(note)
    if type(note) ~= "string" then return nil end
    note = string.gsub(note, "%c", "")   -- bytes 0-31 and 127
    if note == "" then return nil end
    local chars = 0
    for i = 1, #note do
        local b = string.byte(note, i)
        if b < 0x80 or b > 0xBF then
            chars = chars + 1
            if chars > Wishlist.NOTE_MAX then return string.sub(note, 1, i - 1) end
        end
    end
    return note
end

-- ~= math.huge is what refuses NaN in game, where NaN equals every number.
local function IsItem(id)
    return type(id) == "number" and id ~= math.huge and id > 0 and id % 1 == 0
end

local function SetExtra(list, itemId, offspec, note)
    note = CleanNote(note)
    offspec = offspec == true or nil
    if offspec or note then
        list.extras[itemId] = { offspec = offspec, note = note }
    else
        list.extras[itemId] = nil
    end
end

function Wishlist.Get(store, guid, phaseId)
    return Stored(store, guid, phaseId) or { items = {}, extras = {} }
end

function Wishlist.Rank(list, itemId)
    return Find(list, itemId)
end

function Wishlist.Extra(list, itemId)
    local x = list.extras and list.extras[itemId]
    if not x then return nil end
    return { offspec = x.offspec, note = x.note }
end

function Wishlist.Add(store, guid, phaseId, itemId, now)
    if not IsItem(itemId) then return false, "not an item" end
    local cur = Stored(store, guid, phaseId)
    if cur and Find(cur, itemId) then return false, "already on it" end
    if cur and #cur.items >= Wishlist.MAX then return false, "full" end
    local l = Edit(store, guid, phaseId)
    l.items[#l.items + 1] = itemId
    l.updatedAt = now
    return true
end

function Wishlist.Remove(store, guid, phaseId, itemId, now)
    local l = Stored(store, guid, phaseId)
    local i = l and Find(l, itemId)
    if not i then return false, "not on it" end
    table.remove(l.items, i)
    l.extras[itemId] = nil
    l.updatedAt = now
    return true
end

function Wishlist.Move(store, guid, phaseId, itemId, delta, now)
    local l = Stored(store, guid, phaseId)
    local i = l and Find(l, itemId)
    if not i then return false, "not on it" end
    local to = math.max(1, math.min(#l.items, i + (delta or 0)))
    table.remove(l.items, i)
    table.insert(l.items, to, itemId)
    l.updatedAt = now
    return true
end

function Wishlist.SetItem(store, guid, phaseId, itemId, fields, now)
    local l = Stored(store, guid, phaseId)
    if not (l and Find(l, itemId)) then return false, "not on it" end
    fields = fields or {}
    SetExtra(l, itemId, fields.offspec, fields.note)
    l.updatedAt = now
    return true
end

function Wishlist.Adopt(store, guid, phaseId, entry)
    if type(entry) ~= "table" or type(entry.updatedAt) ~= "number" or type(entry.items) ~= "table" then
        return false
    end
    local cur = Stored(store, guid, phaseId)
    if cur and cur.updatedAt and entry.updatedAt <= cur.updatedAt then return false end
    local rows = {}
    for n, r in ipairs(entry.items) do
        if type(r) == "table" and IsItem(r.itemId) and type(r.rank) == "number" and r.rank == r.rank
            and r.rank ~= math.huge then
            rows[#rows + 1] = { row = r, n = n }
        end
    end
    -- Equal ranks keep the order the entry listed them in.
    table.sort(rows, function(a, b)
        if a.row.rank ~= b.row.rank then return a.row.rank < b.row.rank end
        return a.n < b.n
    end)
    local l = { items = {}, extras = {}, updatedAt = entry.updatedAt }
    local seen = {}
    for _, w in ipairs(rows) do
        local r = w.row
        if #l.items >= Wishlist.MAX then break end
        if not seen[r.itemId] then
            seen[r.itemId] = true
            l.items[#l.items + 1] = r.itemId
            SetExtra(l, r.itemId, r.offspec, r.note)
        end
    end
    store[guid] = store[guid] or {}
    store[guid][phaseId] = l
    return true
end

function Wishlist.Settle(store, guid, phaseId, now)
    if phaseId == 0 then return end
    local zero = Stored(store, guid, 0)
    if not zero or #zero.items == 0 then return end
    local target = Stored(store, guid, phaseId)
    if target and #target.items > 0 then return end
    zero.updatedAt = now or zero.updatedAt
    store[guid][phaseId] = zero
    store[guid][0] = nil
end

function Wishlist.Export(store)
    local out = {}
    for guid, phases in pairs(store) do
        for phaseId, l in pairs(phases) do
            if phaseId ~= 0 and l.updatedAt then
                local items = {}
                for rank, itemId in ipairs(l.items) do
                    local row = { itemId = itemId, rank = rank }
                    local x = l.extras[itemId] or {}
                    row.offspec = x.offspec == true
                    row.note = x.note or ""
                    items[rank] = row
                end
                out[#out + 1] = { guid = guid, phaseId = phaseId, updatedAt = l.updatedAt, items = items }
            end
        end
    end
    table.sort(out, function(a, b)
        if a.guid ~= b.guid then return a.guid < b.guid end
        return a.phaseId < b.phaseId
    end)
    return out
end

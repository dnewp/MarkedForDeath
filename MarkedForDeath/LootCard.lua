local addonName, ns = ...

--[[
LootCard: the rows of the loot card, one per council answer, with what the master needs to
decide. Pure: no client call anywhere. Everything the client knows arrives in ctx, every inbox
read goes through GuildData, and the inbox tables are read only (nothing is written into them).

    LootCard.Rows(councilRows, ctx) -> rows
        councilRows: LootCouncil.Rows rows { who, answer, note, equipped, votes, voters, first }
        ctx = { itemId, slots = { slotId, ... }, doc, guild, team, phaseId, phaseStart,
                member = fn(who) -> { guid, class }|nil, ilvl = fn(itemId) -> n|nil, history,
                crossed = { [guid] = at }, attendance = fn(guid, team) -> n|nil,
                ownWish = fn(guid) -> list|nil }
        Each row is the council row plus:
            guid, class
            prio    { place, crossed, order }|nil   the current team's inbox prio; place is the
                    inbox position (1, 2, 3, or 4 meaning "4+"); crossed also when ctx.crossed has the guid
            wish    n|nil, wishOff bool             the inbox entry for the phase, else ctx.ownWish(guid);
                    the own list also wins when its updatedAt is newer than the entry's
            upgrade { from, pct, by, unknown }|nil  LootCard.Upgrade over the old item; nil when
                    ctx.slots is empty (the item is not worn)
            bis     { own, general }|nil            nil without ctx.doc
            att     { present, nights } from evidence, else the number ctx.attendance gives, else nil
            last    { at, itemId, phaseItems }|nil  newer of evidence.lastLoot and the newest local award
            flags   { infractions, notes }|nil
            skill   percentile|nil, ench missing enchants|nil, act { dungeons, otherRaids }|nil
        Evidence is read only when ctx.team is set, for that team.
    LootCard.Upgrade(newIlvl, oldIlvl, hasOld) -> { from, pct, by, unknown }
        no newIlvl: unknown; not hasOld: known, no percent (empty slot); hasOld without oldIlvl:
        unknown; else pct = floor((new - old) / old * 100 + 0.5), by = "ilvl"
    LootCard.Cross(store, phaseId, teamId, itemId, guid, at)
        store = db.prioCrossed[phaseId][teamId][itemId][guid] = at; kept, append-only, small
    LootCard.Uncross(store, phaseId, teamId, itemId, guid) -> true when the guid was crossed and is not now
        (an undone award; the mirror of Cross)
    LootCard.Crossed(store, phaseId, teamId, itemId) -> { [guid] = at }   read only; ctx.crossed
    LootCard.Why(row, teamId, phaseId) -> { prio = { place, teamId, phase }|nil,
        council = { answer, votes, voters }|nil }   what an award keeps of the winner's card row
    LootCard.Sort(rows)   in place: a place and not crossed first, by place then inbox order;
        then the rest; within each: answer (BIS, MS, OS), votes, who answered first
]]

ns.LootCard = ns.LootCard or {}
local LootCard = ns.LootCard

local type, ipairs, floor = type, ipairs, math.floor
local ANSWER = { BIS = 3, MS = 2, OS = 1 }

local function Num(v) return type(v) == "number" and v == v and v ~= math.huge and v or nil end

function LootCard.Upgrade(newIlvl, oldIlvl, hasOld)
    newIlvl, oldIlvl = Num(newIlvl), Num(oldIlvl)
    if not newIlvl or newIlvl <= 0 then return { unknown = true } end
    if not hasOld then return { unknown = false } end
    if not oldIlvl or oldIlvl <= 0 then return { unknown = true } end
    return { pct = floor((newIlvl - oldIlvl) / oldIlvl * 100 + 0.5), by = "ilvl", unknown = false }
end

-- The lowest worn item level over the item's equip slots, or nil when none is known.
local function LowestWorn(ev, slots)
    local low
    for _, w in ipairs(ev and ev.worn or {}) do
        for _, s in ipairs(slots or {}) do
            if w.slot == s and (not low or w.itemLevel < low) then low = w.itemLevel end
        end
    end
    return low
end

-- The inbox's entry, unless this client's own list for its own character (ctx.ownWish) was
-- changed after the site's copy was written.
local function WishFor(ctx, guid, row)
    local entry = ctx.guild and ns.GuildData.Wish(ctx.guild, ctx.phaseId, guid)
    local list = ctx.ownWish and ctx.ownWish(guid)
    if type(list) ~= "table" then list = nil end
    if entry and list and (Num(list.updatedAt) or 0) > (Num(entry.updatedAt) or 0) then entry = nil end
    if entry then
        for _, it in ipairs(type(entry.items) == "table" and entry.items or {}) do
            if type(it) == "table" and it.itemId == ctx.itemId then
                row.wish = Num(it.rank)
                row.wishOff = it.offspec == true
                return
            end
        end
        return
    end
    if list then
        row.wish = ns.Wishlist.Rank(list, ctx.itemId)
        local x = row.wish and ns.Wishlist.Extra(list, ctx.itemId)
        row.wishOff = x ~= nil and x.offspec == true
    end
end

local function LastFor(ctx, guid, ev)
    local at, itemId
    if ev and ev.lastLoot and ev.lastLoot.at then at, itemId = ev.lastLoot.at, ev.lastLoot.itemId end
    local local_, mine = 0, ctx.history and ns.LootHistory.ForPlayer(ctx.history, guid) or {}
    for _, a in ipairs(mine) do
        if a.at >= (ctx.phaseStart or 0) then local_ = local_ + 1 end
    end
    local newest = mine[#mine]
    if newest and (not at or newest.at > at) then at, itemId = newest.at, newest.itemId end
    local phaseItems = ev and ev.phaseItems or local_
    if not at and phaseItems == 0 then return nil end
    return { at = at, itemId = itemId, phaseItems = phaseItems }
end

function LootCard.Rows(councilRows, ctx)
    ctx = ctx or {}
    local GuildData = ns.GuildData
    local team = ctx.team
    local prio = ctx.guild and team and GuildData.Prio(ctx.guild, team.id, ctx.phaseId, ctx.itemId) or nil
    local out = {}
    for i, c in ipairs(councilRows or {}) do
        local row = {}
        for k, v in pairs(c) do row[k] = v end
        local m = ctx.member and ctx.member(c.who) or nil
        local guid, class = m and m.guid, m and m.class
        row.guid, row.class = guid, class

        local p = prio and guid and prio[guid]
        local crossed = guid ~= nil and ctx.crossed ~= nil and ctx.crossed[guid] ~= nil
        if p then
            row.prio = { place = p.position, crossed = p.crossed or crossed, order = p.order }
        end

        if guid then WishFor(ctx, guid, row) end
        local ev = guid and ctx.guild and team and GuildData.Evidence(ctx.guild, team.id, guid) or nil
        row.bis = guid and ctx.doc and GuildData.Bis(ctx.doc, ctx.phaseId, guid, class, ctx.itemId, ev and ev.spec)
            or nil
        row.flags = guid and ctx.guild and GuildData.Flags(ctx.guild, guid) or nil
        if ev then
            row.skill = ev.parse and ev.parse.percentile or nil
            row.ench = ev.missingEnchants
            row.act = ev.activity
        end
        if ev and ev.attendance and ev.attendance.present and ev.attendance.nights then
            row.att = { present = ev.attendance.present, nights = ev.attendance.nights }
        elseif guid and ctx.attendance then
            row.att = Num(ctx.attendance(guid, team))
        end
        row.last = guid and LastFor(ctx, guid, ev) or nil

        local old = LowestWorn(ev, ctx.slots)
        local wornOld, hasOld = old ~= nil, true
        if not old then
            hasOld = c.equipped ~= nil and c.equipped ~= 0
            old = hasOld and ctx.ilvl and ctx.ilvl(c.equipped) or nil
        end
        if #(ctx.slots or {}) == 0 then
            row.upgrade = nil       -- not worn (a token, a pattern): no upgrade to speak of
        else
            row.upgrade = LootCard.Upgrade(ctx.ilvl and ctx.ilvl(ctx.itemId) or nil, old, hasOld)
            if not wornOld and hasOld then row.upgrade.from = c.equipped end
        end
        out[i] = row
    end
    return out
end

local function Placed(r) return r.prio ~= nil and not r.prio.crossed end

function LootCard.Sort(rows)
    table.sort(rows, function(x, y)
        local px, py = Placed(x), Placed(y)
        if px ~= py then return px end
        if px then
            if x.prio.place ~= y.prio.place then return x.prio.place < y.prio.place end
            if (x.prio.order or 0) ~= (y.prio.order or 0) then return (x.prio.order or 0) < (y.prio.order or 0) end
        end
        local ax, ay = ANSWER[x.answer] or 0, ANSWER[y.answer] or 0
        if ax ~= ay then return ax > ay end
        if (x.votes or 0) ~= (y.votes or 0) then return (x.votes or 0) > (y.votes or 0) end
        if (x.first or 0) ~= (y.first or 0) then return (x.first or 0) < (y.first or 0) end
        return tostring(x.who) < tostring(y.who)
    end)
    return rows
end

function LootCard.Cross(store, phaseId, teamId, itemId, guid, at)
    if type(store) ~= "table" or phaseId == nil or teamId == nil or itemId == nil or guid == nil then return false end
    store[phaseId] = store[phaseId] or {}
    store[phaseId][teamId] = store[phaseId][teamId] or {}
    store[phaseId][teamId][itemId] = store[phaseId][teamId][itemId] or {}
    local t = store[phaseId][teamId][itemId]
    t[guid] = t[guid] or at
    return true
end

function LootCard.Uncross(store, phaseId, teamId, itemId, guid)
    local t = LootCard.Crossed(store, phaseId, teamId, itemId)
    if guid == nil or t[guid] == nil then return false end
    t[guid] = nil
    return true
end

function LootCard.Crossed(store, phaseId, teamId, itemId)
    local p = type(store) == "table" and phaseId ~= nil and teamId ~= nil and itemId ~= nil
        and store[phaseId] and store[phaseId][teamId]
    local out = p and p[itemId]
    return type(out) == "table" and out or {}
end

function LootCard.Why(row, teamId, phaseId)
    row = row or {}
    local why = {}
    if row.prio and row.prio.place and not row.prio.crossed then
        why.prio = { place = row.prio.place, teamId = teamId, phase = phaseId }
    end
    if row.answer then
        why.council = { answer = row.answer, votes = row.votes or 0, voters = row.voters or {} }
    end
    return why
end

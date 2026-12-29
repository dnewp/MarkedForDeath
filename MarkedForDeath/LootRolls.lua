local addonName, ns = ...

--[[
LootRolls: one roll on one item, the Gargul way. Pure: no client call, ever; the master
looter driver feeds it the roll lines it reads and asks it who won.

    LootRolls.TYPE_BY_MAX               [100] = "BIS", [99] = "MS", [98] = "OS"
    LootRolls.RANK                      BIS 3, MS 2, OS 1
    LootRolls.New(itemId, item, seconds, now, only) -> session
        only: names that may roll (a reroll of a tie), or nil for everyone
    LootRolls.Add(session, roll, member, canUse, now) -> accepted, reason
        roll = { who, roll, min, max } (Loot.ParseRoll); member = { name, guid, class } or
        nil for someone not in the raid; canUse true, false or nil (type unknown).
        Reasons: "late", "not in raid", "not in the tie", "wrong range", "reroll". Refused
        rolls that came from raid members are kept, flagged, so the looter sees them.
    LootRolls.Left(session, who)        marks a roller who left the raid
    LootRolls.Ranking(session)          -> { { who, type, roll, class, guid, canUse, counts, flags } } best first
    LootRolls.Winner(session)           -> the best counting roll, or nil and the tied rolls
    LootRolls.Lockbox(members, roll)    -> the roll-th member counting group 1 to 8, then raid index

A roll counts when it is the member's first, in a loot range and inside the window. It can
win on its own unless its roller can't use the item or has left the raid; the looter can
still give it to them by hand.
]]

ns.LootRolls = ns.LootRolls or {}
local LootRolls = ns.LootRolls

LootRolls.TYPE_BY_MAX = { [100] = "BIS", [99] = "MS", [98] = "OS" }
LootRolls.RANK = { BIS = 3, MS = 2, OS = 1 }
LootRolls.GRACE = 1     -- seconds past the close a roll still counts: a line made in time can land late

local Name = LibStub("LibICName-1.0")

local function Key(name)
    return Name.Key(name)
end

function LootRolls.New(itemId, item, seconds, now, only)
    local s = { itemId = itemId, item = item, opens = now, closes = now + seconds, rolls = {}, seen = {} }
    if only then
        s.only, s.onlyFirst = {}, {}
        for _, name in ipairs(only) do
            local k = Key(name)
            if k then s.only[k] = true end
            local first = Name.First(name)
            if first then s.onlyFirst[first] = (s.onlyFirst[first] or 0) + 1 end
        end
    end
    return s
end

-- In the tie by key, or a bare first name that only one tied player has (so a surnamed
-- roller can match a surname-less tied player with the same first name: accepted).
local function InTie(session, who)
    local key = Key(who)
    if not key then return false end
    if session.only[key] then return true end
    local first = Name.First(who)
    return not key:find(" ", 1, true) and session.onlyFirst[first] == 1
end

function LootRolls.Add(session, roll, member, canUse, now)
    if type(roll) ~= "table" or type(roll.who) ~= "string" then return false, "not a roll" end
    if not Key(roll.who) then return false, "not a roll" end
    if now > session.closes + LootRolls.GRACE then return false, "late" end
    if not member then return false, "not in raid" end
    local kind = roll.min == 1 and LootRolls.TYPE_BY_MAX[roll.max] or nil
    local entry = { who = roll.who, roll = roll.roll, type = kind, class = member.class, guid = member.guid,
        canUse = canUse, at = now, flags = {} }
    local reason
    if session.only and not InTie(session, roll.who) then
        reason = "not in the tie"
    elseif not kind then
        reason = "wrong range"
    elseif session.seen[Key(roll.who)] then
        reason = "reroll"
    end
    if reason then
        entry.flags[1] = reason
        entry.counts = false
    else
        session.seen[Key(roll.who)] = true
        entry.counts = true
        if canUse == false then entry.flags[#entry.flags + 1] = "can't use" end
    end
    session.rolls[#session.rolls + 1] = entry
    return reason == nil, reason
end

function LootRolls.Left(session, who)
    for _, r in ipairs(session.rolls) do
        local k = Key(who)
        if k and Key(r.who) == k and not r.left then
            r.left = true
            r.flags[#r.flags + 1] = "left raid"
        end
    end
end

local function Better(a, b)
    if a.counts ~= b.counts then return a.counts end
    local ra, rb = LootRolls.RANK[a.type] or 0, LootRolls.RANK[b.type] or 0
    if ra ~= rb then return ra > rb end
    if a.roll ~= b.roll then return a.roll > b.roll end
    return a.at < b.at
end

function LootRolls.Ranking(session)
    local out = {}
    for i, r in ipairs(session.rolls) do out[i] = r end
    table.sort(out, Better)
    return out
end

local function CanWin(r)
    return r.counts and r.canUse ~= false and not r.left
end

function LootRolls.Winner(session)
    local best, tied
    for _, r in ipairs(LootRolls.Ranking(session)) do
        if CanWin(r) then
            if not best then
                best, tied = r, { r }
            elseif r.type == best.type and r.roll == best.roll then
                tied[#tied + 1] = r
            else
                break
            end
        end
    end
    if not best then return nil end
    if #tied > 1 then return nil, tied end
    return best
end

function LootRolls.Lockbox(members, roll)
    local sorted = {}
    for i, m in ipairs(members or {}) do sorted[i] = m end
    table.sort(sorted, function(a, b)
        if a.group ~= b.group then return a.group < b.group end
        return a.index < b.index
    end)
    if type(roll) ~= "number" or roll < 1 then return nil end
    return sorted[roll]
end

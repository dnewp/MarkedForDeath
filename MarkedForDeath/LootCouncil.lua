local addonName, ns = ...

--[[
LootCouncil: one council session over a boss's items, the EllesmereUI way. Pure: no client
call, ever; the driver feeds it answers and votes from addon messages.

    LootCouncil.ANSWERS                 BIS, MS, OS, Pass, best first
    LootCouncil.New(items, seconds, now, council) -> session
        items = { itemId, ... }; council = { "Full Name", ... }
    LootCouncil.IsMember(name, rankIndex, council, councilRanks) -> bool
        councilRanks = { [rankIndex] = true } or nil
    LootCouncil.Answer(session, who, itemId, answer, note, equipped, now) -> ok, reason
        reasons: "closed", "not in this session", "not an answer". A later answer replaces
        an earlier one until the close; anyone who never answers counts as Pass.
    LootCouncil.Vote(session, voter, itemId, candidate, allowSelf) -> ok, reason
        reasons: "not on the council", "not in this session", "did not answer",
        "no voting for yourself". One vote per council member per item; voting again moves it.
    LootCouncil.Rows(session, itemId, lootSince) -> { { who, answer, note, equipped, votes, voters, tonight } }
        Pass left out; BIS before MS before OS, then most votes, then who answered first.
        lootSince(who) -> loot already received (from LootHistory), optional.

The looter decides: votes guide, they do not award (design, 2026-11-10).
]]

ns.LootCouncil = ns.LootCouncil or {}
local LootCouncil = ns.LootCouncil

LootCouncil.ANSWERS = { "BIS", "MS", "OS", "Pass" }
local RANK = { BIS = 3, MS = 2, OS = 1, Pass = 0 }

local Name = LibStub("LibICName-1.0")

-- One key for every spelling of a player: "Sam-Oak", "sam oak" and a realm on the end.
local function Key(name)
    return Name.Key(name) or ""
end

function LootCouncil.New(items, seconds, now, council)
    local s = { items = {}, opens = now, closes = now + seconds, council = {}, answers = {}, votes = {}, order = 0 }
    for _, id in ipairs(items or {}) do
        s.items[id] = true
        s.answers[id] = {}
        s.votes[id] = {}
    end
    for _, name in ipairs(council or {}) do s.council[Key(name)] = true end
    return s
end

function LootCouncil.IsMember(name, rankIndex, council, councilRanks)
    for _, n in ipairs(council or {}) do
        if Key(n) == Key(name) then return true end
    end
    return councilRanks ~= nil and rankIndex ~= nil and councilRanks[rankIndex] == true
end

function LootCouncil.Answer(session, who, itemId, answer, note, equipped, now)
    if now > session.closes then return false, "closed" end
    if not session.items[itemId] then return false, "not in this session" end
    if RANK[answer] == nil then return false, "not an answer" end
    local prev = session.answers[itemId][Key(who)]
    session.order = session.order + 1
    session.answers[itemId][Key(who)] = { who = who, answer = answer, note = note or "", equipped = equipped,
        first = prev and prev.first or session.order }
    return true
end

function LootCouncil.Vote(session, voter, itemId, candidate, allowSelf)
    if not session.council[Key(voter)] then return false, "not on the council" end
    if not session.items[itemId] then return false, "not in this session" end
    local a = session.answers[itemId][Key(candidate)]
    if not a or a.answer == "Pass" then return false, "did not answer" end
    if not allowSelf and Key(voter) == Key(candidate) then return false, "no voting for yourself" end
    session.votes[itemId][Key(voter)] = { voter = voter, candidate = Key(candidate) }
    return true
end

function LootCouncil.Rows(session, itemId, lootSince)
    local counts, voters = {}, {}
    for _, v in pairs(session.votes[itemId] or {}) do
        counts[v.candidate] = (counts[v.candidate] or 0) + 1
        voters[v.candidate] = voters[v.candidate] or {}
        table.insert(voters[v.candidate], v.voter)
    end
    local out = {}
    for key, a in pairs(session.answers[itemId] or {}) do
        local who = a.who
        if a.answer ~= "Pass" then
            local names = voters[key] or {}
            table.sort(names)
            out[#out + 1] = { who = who, answer = a.answer, note = a.note, equipped = a.equipped,
                votes = counts[key] or 0, voters = names, first = a.first,
                tonight = lootSince and lootSince(who) or nil }
        end
    end
    table.sort(out, function(x, y)
        if RANK[x.answer] ~= RANK[y.answer] then return RANK[x.answer] > RANK[y.answer] end
        if x.votes ~= y.votes then return x.votes > y.votes end
        return x.first < y.first
    end)
    return out
end

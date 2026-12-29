local addonName, ns = ...

--[[
Tests_LootRolls: cases for the roll model (LootRolls.lua) and the roll line reader in Loot.lua.
]]

local T = ns.Tests
local Loot = ns.Loot
local LootRolls = ns.LootRolls

local function Member(name, class, inRaid)
    return { name = name, guid = "Player-1-" .. name, class = class or "WARRIOR", inRaid = inRaid ~= false }
end

local function Roll(who, value, max)
    return { who = who, roll = value, min = 1, max = max or 100 }
end

T.Case("Loot.ParseRoll: the client's roll format read as a pattern", function()
    local pattern = Loot.RollPattern("%s rolls %d (%d-%d)")
    local r = Loot.ParseRoll("Arlyn Stone rolls 87 (1-100)", pattern)
    T.Eq(r.who, "Arlyn Stone", "a two-part name")
    T.Eq(r.roll, 87, "the roll")
    T.Eq(r.max, 100, "the top of the range")
    T.Eq(Loot.ParseRoll("Arlyn Stone has gone offline.", pattern), nil, "not a roll")
    T.Eq(Loot.ParseRoll("Arlyn rolls 5 (1-98) x", pattern), nil, "the whole line must match")
    T.Eq(Loot.RollPattern(nil), nil, "no format")
    local positional = Loot.RollPattern("%1$s rolls %2$d (%3$d-%4$d)")
    T.Eq(Loot.ParseRoll("Bo rolls 3 (1-99)", positional).roll, 3, "positional formats")
end)

T.Case("LootRolls.Add: types by range, first roll only, late and wrong rolls refused", function()
    local s = LootRolls.New(100, {}, 20, 1000)
    T.Eq(s.closes, 1020, "closes after the timer")
    local ok, why = LootRolls.Add(s, Roll("Arlyn", 40, 100), Member("Arlyn"), true, 1001)
    T.True(ok, "a BIS roll is taken")
    ok, why = LootRolls.Add(s, Roll("Arlyn", 99, 100), Member("Arlyn"), true, 1002)
    T.Eq(why, "reroll", "a second roll is a reroll")
    ok, why = LootRolls.Add(s, Roll("Bo", 50, 50), Member("Bo"), true, 1003)
    T.Eq(why, "wrong range", "/roll 50 is not a loot roll")
    ok, why = LootRolls.Add(s, Roll("Cy", 99, 99), Member("Cy"), true, 1021.5)
    T.Eq(why, "late", "after the window closes")
    T.True(LootRolls.Add(LootRolls.New(100, {}, 20, 1000), Roll("Cy", 99, 99), Member("Cy"), true, 1020.8),
        "a line that lands within the second after still counts")
    ok, why = LootRolls.Add(s, Roll("Dee", 10, 98), nil, true, 1004)
    T.Eq(why, "not in raid", "a stranger's roll")
    local rank = LootRolls.Ranking(s)
    T.Eq(rank[1].who, "Arlyn", "the counted roll leads")
    T.Eq(rank[1].roll, 40, "with its first value")
    T.Eq(rank[1].type, "BIS", "as BIS")
end)

T.Case("LootRolls.Winner: BIS beats MS beats OS, then the high roll", function()
    local s = LootRolls.New(100, {}, 20, 0)
    LootRolls.Add(s, Roll("Arlyn", 99, 99), Member("Arlyn"), true, 1)
    LootRolls.Add(s, Roll("Bo", 50, 100), Member("Bo"), true, 2)
    LootRolls.Add(s, Roll("Cy", 98, 98), Member("Cy"), true, 3)
    LootRolls.Add(s, Roll("Dee", 70, 100), Member("Dee"), true, 4)
    local w = LootRolls.Winner(s)
    T.Eq(w.who, "Dee", "the higher BIS")
    local rank = LootRolls.Ranking(s)
    local order = {}
    for i, r in ipairs(rank) do order[i] = r.who end
    T.Eq(table.concat(order, ","), "Dee,Bo,Arlyn,Cy", "BIS, BIS, MS, OS")
end)

T.Case("LootRolls.Winner: who can't use it or left the raid never wins on their own", function()
    local s = LootRolls.New(100, {}, 20, 0)
    LootRolls.Add(s, Roll("Mage", 100, 100), Member("Mage", "MAGE"), false, 1)
    LootRolls.Add(s, Roll("Gone", 99, 100), Member("Gone"), true, 2)
    LootRolls.Add(s, Roll("Unknown", 98, 100), Member("Unknown"), nil, 3)
    LootRolls.Add(s, Roll("Tank", 10, 100), Member("Tank"), true, 4)
    LootRolls.Left(s, "Gone")
    local w = LootRolls.Winner(s)
    T.Eq(w.who, "Unknown", "a type-unknown roller can win; can't-use and left cannot")
    local flags = {}
    for _, r in ipairs(LootRolls.Ranking(s)) do flags[r.who] = table.concat(r.flags, "+") end
    T.Eq(flags.Mage, "can't use", "flagged")
    T.Eq(flags.Gone, "left raid", "flagged")
end)

T.Case("LootRolls.Winner: a top tie returns the tied players", function()
    local s = LootRolls.New(100, {}, 20, 0)
    LootRolls.Add(s, Roll("Arlyn", 77, 99), Member("Arlyn"), true, 1)
    LootRolls.Add(s, Roll("Bo", 77, 99), Member("Bo"), true, 2)
    LootRolls.Add(s, Roll("Cy", 5, 99), Member("Cy"), true, 3)
    local w, tied = LootRolls.Winner(s)
    T.Eq(w, nil, "no single winner")
    T.Eq(#tied, 2, "two tied")
    local t = LootRolls.New(100, {}, 20, 0)
    T.Eq(LootRolls.Winner(t), nil, "no rolls, no winner")
end)

T.Case("LootRolls.Lockbox: the Nth member counting group 1 to 8, then raid order", function()
    local members = {
        { name = "G3a", group = 3, index = 2 }, { name = "G1a", group = 1, index = 5 },
        { name = "G1b", group = 1, index = 9 }, { name = "G3b", group = 3, index = 1 },
        { name = "G4a", group = 4, index = 3 },
    }
    T.Eq(LootRolls.Lockbox(members, 1).name, "G1a", "first in group 1 by raid index")
    T.Eq(LootRolls.Lockbox(members, 3).name, "G3b", "group 2 is empty, so 3 is group 3's first")
    T.Eq(LootRolls.Lockbox(members, 5).name, "G4a", "the last")
    T.Eq(LootRolls.Lockbox(members, 6), nil, "past the raid")
    T.Eq(LootRolls.Lockbox(members, 0), nil, "below it")
end)

T.Case("LootRolls.Add: namesakes are two rollers, one player's spellings are one", function()
    local s = LootRolls.New(1, "x", 30, 0)
    T.Eq(LootRolls.Add(s, Roll("Sam-Oak", 50), Member("Sam Oak"), true, 1), true, "Sam Oak counts")
    T.Eq(LootRolls.Add(s, Roll("Sam Ash", 40), Member("Sam Ash"), true, 2), true, "Sam Ash counts as a second roller")
    local ok, why = LootRolls.Add(s, Roll("Sam Oak", 90), Member("Sam Oak"), true, 3)
    T.Eq(ok, false, "Sam Oak again is a reroll")
    T.Eq(why, "reroll", "reason")
end)

T.Case("LootRolls.Add: a roll with no usable name is not a roll", function()
    local s = LootRolls.New(1, "x", 30, 0)
    T.Eq(LootRolls.Add(s, Roll("Sam Oak", 60), Member("Sam Oak"), true, 1), true, "a counted roll")
    local ok, why = LootRolls.Add(s, Roll("|cffff0000", 50), Member("Sam Oak"), true, 1)
    T.Eq(ok, false, "refused")
    T.Eq(why, "not a roll", "reason")
    LootRolls.Left(s, "")
    T.Eq(#s.rolls, 1, "the bad roll was not recorded")
    T.Eq(s.rolls[1].left, nil, "Left with no key leaves the roll unmarked")
end)

T.Case("LootRolls.Add: a surnamed roller is not a tied namesake", function()
    local s = LootRolls.New(1, "x", 30, 0, { "Sam Oak" })
    local ok, why = LootRolls.Add(s, Roll("Sam Ash", 50), Member("Sam Ash"), true, 1)
    T.Eq(ok, false, "Sam Ash is out of the tie")
    T.Eq(why, "not in the tie", "reason")
end)

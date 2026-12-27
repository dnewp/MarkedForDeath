local addonName, ns = ...

--[[
Tests_LootMaster: cases for the master looter's pure half (LootMaster.lua) and the roll
model's reroll of a tie.
]]

local T = ns.Tests
local LM = ns.LootMaster
local LootRolls = ns.LootRolls

local LINK = "|cnIQ3:|Hitem:9623::::::::60:::::::::|h[Robe of Shadow]|h|r"

T.Case("LootMaster.ItemId and LinkName: Forever's cnIQ colour prefix", function()
    T.Eq(LM.ItemId(LINK), 9623, "the item id")
    T.Eq(LM.LinkName(LINK), "Robe of Shadow", "the name")
    T.Eq(LM.ItemId("|cff0070dd|Hitem:19019:0:0:0|h[Thunderfury]|h|r"), 19019, "the classic colour form")
    T.Eq(LM.ItemId("not a link"), nil, "not a link")
    T.Eq(LM.ItemId(nil), nil, "nothing")
end)

T.Case("LootMaster.LootMethod: 2 is master loot, party index 0 is the player", function()
    local m = LM.LootMethod(2, 0, nil, nil, nil)
    T.True(m.master, "the probe's answer after setting master loot")
    T.Eq(m.isMe, true, "party index 0 is me")
    T.Eq(LM.LootMethod(3, nil, nil).master, false, "the probe's answer before: not master loot")
    T.Eq(LM.LootMethod(2, 2, nil).isMe, false, "another party member")
    T.Eq(LM.LootMethod(2, nil, 7, 2, 7).isMe, true, "raid index matches mine")
    T.Eq(LM.LootMethod(2, nil, 7, 2, 3).isMe, false, "someone else in the raid")
    T.Eq(LM.LootMethod(5, nil, nil, 5).master, true, "the client's own enum value wins")
end)

T.Case("LootMaster.GroupLooter: the master looter, else the leader", function()
    local raid = {
        { name = "Lead-Realm", index = 1, unit = "raid1", leader = true },
        { name = "Looty-Realm", index = 2, unit = "raid2" },
        { name = "Raider-Realm", index = 3, unit = "raid3" },
    }
    local ml = LM.LootMethod(2, nil, 2, 2, 3)
    T.Eq(LM.GroupLooter(raid, ml, "Raider-Realm"), "Looty-Realm", "master loot on someone else in a raid")
    T.Eq(LM.GroupLooter(raid, LM.LootMethod(2, nil, 3, 2, 3), "Raider-Realm"), "Raider-Realm", "master loot on me")
    T.Eq(LM.GroupLooter(raid, LM.LootMethod(3, nil, nil), "Raider-Realm"), "Lead-Realm", "no master loot: the leader")
    local party = { { name = "Me-Realm", unit = "player" }, { name = "Pal-Realm", unit = "party2" } }
    T.Eq(LM.GroupLooter(party, LM.LootMethod(2, 2, nil), "Me-Realm"), "Pal-Realm", "master loot by party index")
    T.Eq(LM.GroupLooter(party, LM.LootMethod(3, nil, nil), "Me-Realm"), nil, "no leader read: nil")
end)

T.Case("LootMaster.FromLooter: names match as the rest of loot does, never a raider", function()
    local mem = { { name = "Looty-Realm" }, { name = "Lee Looter" }, { name = "Sam" }, { name = "Raider-Realm" } }
    T.True(LM.FromLooter(mem, "looty-realm", "Looty-Realm"), "case does not matter")
    T.True(LM.FromLooter(mem, "Lee-Looter", "Lee Looter"), "hyphen and space spell one player")
    T.True(LM.FromLooter(mem, "Sam-Realm", "Sam"), "a member known only by first name")
    T.Eq(LM.FromLooter(mem, "Raider-Realm", "Looty-Realm"), false, "a raider")
    T.Eq(LM.FromLooter(mem, "Raider-Realm", nil), false, "no looter given: the pure check refuses")
    T.Eq(LM.FromLooter(mem, nil, nil), false, "nothing")
    T.True(LM.FromLooter({}, "Looty-Realm", "looty-realm"), "sender not in members: own name")
end)

T.Case("LootMaster: a raider's forged session start and award are refused", function()
    local raid = {
        { name = "Lead-Realm", index = 1, unit = "raid1", leader = true },
        { name = "Raider-Realm", index = 2, unit = "raid2" },
    }
    local looter = LM.GroupLooter(raid, LM.LootMethod(3, nil, nil), "Raider-Realm")
    T.Eq(LM.FromLooter(raid, "Raider-Realm", looter), false, "forged cs / lr / lw is refused")
    T.True(LM.FromLooter(raid, "Lead-Realm", looter), "the leader's is taken")
    T.Eq(LM.GroupLooter({ { name = "A-Realm" } }, LM.LootMethod(3, nil, nil), "A-Realm"), nil,
        "no leader read: nil, which the handlers accept and log (the looter is unknown)")
end)

T.Case("LootMaster.Admit: ok, no, or unknown (the looter cannot be told)", function()
    local lead = { name = "Lead-Realm", index = 1, unit = "raid1", leader = true }
    local looty = { name = "Looty-Realm", index = 2, unit = "raid2" }
    local raider = { name = "Raider-Realm", index = 3, unit = "raid3" }
    local raid = { lead, looty, raider }
    local noML = LM.LootMethod(3, nil, nil)
    local ml = LM.LootMethod(2, nil, 2, 2, 3)
    T.Eq(LM.Admit(raid, noML, "Raider-Realm", "Lead-Realm"), "ok", "the leader without master loot")
    T.Eq(LM.Admit(raid, ml, "Raider-Realm", "Looty-Realm"), "ok", "a master looter who is not the leader")
    T.Eq(LM.Admit(raid, ml, "Raider-Realm", "Lead-Realm"), "no", "the leader when someone else is master looter")
    T.Eq(LM.Admit(raid, noML, "Lead-Realm", "Raider-Realm"), "no", "a raider")
    local unreadable = { master = false, unknown = true }
    T.Eq(LM.GroupLooter(raid, unreadable, "Raider-Realm"), nil, "an unreadable method: no looter")
    T.Eq(LM.Admit(raid, unreadable, "Raider-Realm", "Looty-Realm"), "unknown", "unreadable method, sender in the group")
    T.Eq(LM.Admit(raid, unreadable, "Raider-Realm", "Stranger-Realm"), "no", "unknown looter, sender outside the group")
    T.Eq(LM.Admit({ raider }, noML, "Raider-Realm", "Stranger-Realm"), "unknown", "only the self fallback row")
    local before = { looty, raider }
    T.Eq(LM.Admit(before, noML, "Raider-Realm", "Lead-Realm"), "no", "leader not read yet, sender outside the roster")
    T.Eq(LM.Admit(raid, noML, "Raider-Realm", "Lead-Realm"), "ok", "after the re-read the leader is known")
end)

T.Case("LootMaster.MayLoot: master looter, leader, or alone", function()
    T.True(LM.MayLoot({ grouped = false }), "alone: practice")
    T.True(LM.MayLoot({ grouped = true, master = { master = true, isMe = true } }), "I am the master looter")
    local ok, why = LM.MayLoot({ grouped = true, master = { master = true, isMe = false }, leader = true })
    T.Eq(ok, false, "someone else is master looter, even for the leader")
    T.True(why:find("someone else") ~= nil, "and says so")
    T.True(LM.MayLoot({ grouped = true, master = { master = false }, leader = true }), "no master loot: the leader trades")
    T.Eq(LM.MayLoot({ grouped = true, master = { master = false }, leader = false }), false, "a raider may not")
end)

T.Case("LootMaster chat lines: roll, award, lockbox, tie", function()
    T.Eq(LM.RollLine("[X]", 20), "Roll [X]: BIS /roll 100, MS /roll 99, OS /roll 98. 20 seconds.", "the design's roll line")
    T.Eq(LM.RollLine("[X]", 10, { "Arlyn", "Bo" }), "Reroll [X]: Arlyn, Bo. Same ranges. 10 seconds.", "a reroll names the tied")
    T.Eq(LM.AwardLine("[X]", "Arlyn", "roll", { type = "BIS", value = 87 }), "[X] to Arlyn (BIS 87)", "the design's award line")
    T.Eq(LM.AwardLine("[X]", "Bo", "lockbox", { roll = 3, of = 25 }), "Lockbox [X]: rolled 3 of 25, goes to Bo", "lockbox")
    T.Eq(LM.AwardLine("[X]", "Cy", "council", { votes = 4 }), "[X] to Cy (council, 4 votes)", "council")
    T.Eq(LM.AwardLine("[X]", "Di", "direct"), "[X] to Di", "given by hand")
    T.Eq(LM.TieLine("[X]", { { who = "A", type = "MS", roll = 90 }, { who = "B", type = "MS", roll = 90 } }),
        "Tie on [X]: A, B (MS 90). Reroll coming.", "tie")
    for _, line in ipairs({ LM.RollLine("[X]", 20), LM.AwardLine("[X]", "A", "direct"), LM.NoRollLine("[X]") }) do
        T.True(not line:find("\226\128\148"), "no em dash in " .. line)
    end
end)

T.Case("LootMaster.Countdown: 5 to 1 inside the window", function()
    local c = LM.Countdown(20)
    T.Eq(#c, 5, "five numbers")
    T.Eq(c[1].after, 15, "5 at fifteen seconds in")
    T.Eq(c[5].text, "1", "ends on 1")
    T.Eq(#LM.Countdown(5), 4, "a 5-second roll has room for 4..1")
    T.Eq(LM.Clamp(500, 5, 120, 20), 120, "clamped to the top")
    T.Eq(LM.Clamp("x", 5, 120, 20), 20, "nonsense is the default")
end)

T.Case("LootMaster message checks refuse bad input", function()
    T.Eq(LM.CheckRollStart({ s = "a1", i = 9623, sec = 20 }).i, 9623, "a roll start")
    T.Eq(LM.CheckRollStart({ s = "a1", i = 9623, sec = 2 }), nil, "too short")
    T.Eq(LM.CheckRollStart({ s = "a|1", i = 9623, sec = 20 }), nil, "an escape in the id")
    T.Eq(LM.CheckRollStart({ s = "a1", i = -1, sec = 20 }), nil, "a bad item")
    T.Eq(#LM.CheckRollStart({ s = "a1", i = 1, sec = 20, only = { "A", "B" } }).only, 2, "a reroll's names")
    T.Eq(LM.CheckRollStart({ s = "a1", i = 1, sec = 20, only = {} }), nil, "a reroll of nobody")
    T.Eq(LM.CheckAward({ s = "a", i = 1, w = "Bo", how = "roll" }).w, "Bo", "an award")
    T.Eq(LM.CheckAward({ s = "a", i = 1, w = "Bo", how = "steal" }), nil, "an unknown how")
    local cs = LM.CheckCouncilStart({ s = "c", items = { 1, 2 }, sec = 60, c = { "Al" } })
    T.Eq(#cs.items, 2, "a council session")
    T.Eq(LM.CheckCouncilStart({ s = "c", items = {}, sec = 60, c = { "Al" } }), nil, "no items")
    T.Eq(LM.CheckCouncilStart({ s = "c", items = { 1 }, sec = 60, c = {} }), nil, "no council")
    T.Eq(LM.CheckAnswer({ s = "c", i = 1, a = "BIS", n = "upgrade", e = 55 }).e, 55, "an answer")
    T.Eq(LM.CheckAnswer({ s = "c", i = 1, a = "BIS" }).n, "", "a note is optional")
    T.Eq(LM.CheckAnswer({ s = "c", i = 1, a = "Need" }), nil, "not an answer")
    T.Eq(LM.CheckAnswer({ s = "c", i = 1, a = "MS", n = "a|cffff" }), nil, "an escape in the note")
    T.Eq(LM.CheckAnswer({ s = "c", i = 1, a = "MS", n = string.rep("x", 49) }), nil, "too long a note")
    T.Eq(LM.CheckVote({ s = "c", i = 1, c = "Al" }).c, "Al", "a vote")
    T.Eq(LM.CheckVote({ s = "c", i = 1 }), nil, "a vote for nobody")
end)

T.Case("LootMaster.FindMember and CouncilNames", function()
    local members = { { name = "Arlyn" }, { name = "Bo-Realm" }, { name = "Cy" } }
    T.Eq(LM.FindMember(members, "Bo").name, "Bo-Realm", "a realm is ignored")
    T.Eq(LM.FindMember(members, "arlyn").name, "Arlyn", "case is ignored")
    T.Eq(LM.FindMember(members, "Zed"), nil, "not in the group")
    local names = LM.CouncilNames({ council = { "Arlyn", "Zed" }, councilRanks = { 1 } }, members,
        { cy = 1, arlyn = 0, ["bo"] = 4 }, "Me")
    T.Eq(table.concat(names, ","), "Arlyn,Zed,Cy,Me", "named, then by rank, then the looter, each once")
    T.Eq(table.concat(LM.CouncilNames(nil, members, nil, "Arlyn"), ","), "Arlyn", "with no roster, the looter alone")
end)

T.Case("LootMaster.BindState: free, inside the trade time, or bound", function()
    T.Eq(LM.BindState({ "Robe", "Binds when picked up", "Chest" }), "free", "not bound yet")
    T.Eq(LM.BindState({ "Robe", "Soulbound", "Chest" }), "bound", "soulbound")
    T.Eq(LM.BindState({ "Robe", "Soulbound",
        "You may trade this item with players that were also eligible to loot this item for the next 1 hour 50 min." }),
        "window", "soulbound with time left to trade")
    T.Eq(LM.BindState({ "Robe", "Seelengebunden" }, "Seelengebunden"), "bound", "the client's own word")
    T.Eq(LM.BindState(nil), "free", "nothing read")
end)

T.Case("LootMaster trade queue: add, close, remove", function()
    local q = LM.NewQueue()
    local e = LM.QueueAdd(q, { itemId = 1, link = "[X]", to = "Bo", how = "roll" })
    local f = LM.QueueAdd(q, { itemId = 1, link = "[X]", to = "Cy", how = "roll" })
    T.True(e.id ~= f.id, "two entries for one item id stay apart")
    T.Eq(e.state, "waiting", "waits for the trade")
    LM.QueueClosed(e, true, "Trade target is too far away.")
    T.Eq(e.state, "waiting", "still held: back to waiting")
    T.True(e.note:find("too far") ~= nil, "with the client's reason")
    LM.QueueClosed(e, false)
    T.Eq(e.state, "done", "gone from the bags: traded")
    T.Eq(LM.QueueRemove(q, f.id).to, "Cy", "removed")
    T.Eq(LM.QueueGet(q, f.id), nil, "and gone")
end)

T.Case("LootRolls reroll: only the tied may roll", function()
    local s = LootRolls.New(1, {}, 10, 0, { "Arlyn", "Bo-Realm" })
    local member = function(n) return { name = n, guid = "g-" .. n, class = "MAGE" } end
    local ok, why = LootRolls.Add(s, { who = "Cy", roll = 99, min = 1, max = 100 }, member("Cy"), true, 1)
    T.Eq(why, "not in the tie", "someone outside the tie")
    T.True((LootRolls.Add(s, { who = "Bo", roll = 10, min = 1, max = 99 }, member("Bo"), true, 2)), "a tied player, realm dropped")
    T.True((LootRolls.Add(s, { who = "Arlyn", roll = 50, min = 1, max = 99 }, member("Arlyn"), true, 3)), "the other")
    T.Eq(LootRolls.Winner(s).who, "Arlyn", "the reroll's winner")
end)

T.Case("LootMaster.ItemFromInstant: slot and type in the loot data's words", function()
    local r = LM.ItemFromInstant("INVTYPE_ROBE", 4, 1)
    T.Eq(r.s, "chest", "a robe is chest")
    T.Eq(r.t, "cloth", "cloth")
    r = LM.ItemFromInstant("INVTYPE_2HWEAPON", 2, 8)
    T.Eq(r.s .. "," .. r.t, "2h,sword", "a two-handed sword")
    r = LM.ItemFromInstant("INVTYPE_SHIELD", 4, 6)
    T.Eq(r.s, "shield", "a shield")
    r = LM.ItemFromInstant("INVTYPE_RELIC", 4, 7)
    T.Eq(r.s .. "," .. r.t, "relic,libram", "a libram")
    r = LM.ItemFromInstant("INVTYPE_CLOAK", 4, 1)
    T.Eq(r.s, "back", "a cloak")
    T.Eq(r.t, nil, "anyone wears a cloak, so no armor type")
    r = LM.ItemFromInstant(nil, nil, nil)
    T.Eq(r.s, nil, "nothing known")
    T.Eq(ns.Loot.CanUse("MAGE", LM.ItemFromInstant("INVTYPE_CHEST", 4, 4)), false, "a mage can't wear plate")
end)

T.Case("UILootMaster and UILootPopup pure halves", function()
    local UIM, UIP = ns.UILootMaster, ns.UILootPopup
    T.Eq((UIM.StateText({ state = "awarded", awardedTo = "Bo" })), "to Bo", "given")
    T.Eq((UIM.StateText({ state = "decided", winner = { who = "Arlyn" } })), "Arlyn wins", "a winner")
    T.Eq((UIM.StateText({ state = "decided", tied = { 1, 2 } })), "tie", "a tie")
    T.Eq((UIM.StateText({ state = "decided" })), "no rolls", "nobody rolled")
    T.Eq((UIM.StateText({ state = "waiting" })), "waiting", "not started")
    T.Eq(UIM.RollNote({ counts = true, canUse = nil, flags = {} }), "type unknown", "a hidden type says so")
    T.Eq(UIM.RollNote({ counts = false, flags = { "reroll" } }), "reroll", "a reroll")
    T.Eq(UIM.RollNote({ counts = true, canUse = false, flags = { "can't use" } }), "can't use", "can't use")
    T.Eq(UIP.SecondsLeft(20.2, 10), 11, "rounded up")
    T.Eq(UIP.SecondsLeft(5, 10), 0, "never below zero")
    T.Eq(UIP.ItemName(1, LINK), "Robe of Shadow", "a link's name")
end)

T.Case("LootMaster.NameKey: namesakes stay apart, forms agree", function()
    T.Eq(LM.NameKey("Sam-Oak"), LM.NameKey("Sam Oak"), "one player")
    T.Eq(LM.NameKey("Sam-Oak") == LM.NameKey("Sam-Ash"), false, "two players")
end)

T.Case("LootMaster.CandidateIndex: same fallback rule as FindMember", function()
    T.Eq(LM.CandidateIndex({ "Chehul" }, "Chehul-Costa"), 1, "a surname-less candidate")
    T.Eq(LM.CandidateIndex({ "Sam", "Sam" }, "Sam-Oak"), nil, "two Sams: no guess")
    T.Eq(LM.CandidateIndex({ "Sam Oak", "Sam Ash" }, "Sam-Ash"), 2, "exact key")
    T.Eq(LM.CandidateIndex({ "Sam Oak" }, "Sam-Ash"), nil, "a namesake with a surname")
end)

T.Case("LootMaster.FindMember: a surnamed name never lands on a namesake", function()
    local members = { { name = "Sam Oak" } }
    T.Eq(LM.FindMember(members, "Sam-Ash"), nil, "Sam Ash is not Sam Oak")
    T.Eq(LM.FindMember(members, "Sam").name, "Sam Oak", "a bare first name finds the one Sam")
end)

T.Case("LootMaster.AttendedCount: only nights the player was present for", function()
    local nights = {
        { night = 100, players = { { guid = "g1" } } },                                     -- v1: counts
        { night = 200, players = { { guid = "g1", present = true } } },
        { night = 300, players = { { guid = "g2", present = true }, { guid = "g1", present = false } } },
        { night = 50, players = { { guid = "g1", present = true } } },                     -- before since
    }
    T.Eq(LM.AttendedCount(nights, "g1", 90), 2, "a present = false night does not count")
    T.Eq(LM.AttendedCount(nights, "g2", 90), 1, "present at the third")
    T.Eq(LM.AttendedCount(nights, nil, 0), nil, "no GUID")
end)

T.Case("LootMaster.TakeAnswer and TakeVote: the sender arrives as a name", function()
    local LootCouncil = ns.LootCouncil
    local members = { { name = "Lee Looter", guid = "G1" }, { name = "Bo Raider", guid = "G2" },
        { name = "Arlyn Stone", guid = "G3" } }
    local s = LootCouncil.New({ 100 }, 60, 0, { "Lee Looter", "Arlyn Stone" })
    T.Eq(LM.CouncilFrom(members, "Bo Raider"), "Bo Raider", "a member by name")
    T.Eq(LM.CouncilFrom(members, "Not Here"), nil, "a stranger")
    T.Eq((LM.TakeAnswer(s, members, "Bo Raider", { i = 100, a = "MS", n = "", e = nil }, 1)), true,
        "a non-looter's answer is counted")
    local rows = LootCouncil.Rows(s, 100)
    T.Eq(#rows, 1, "one row")
    T.Eq(rows[1].who, "Bo Raider", "Bo is in it")
    T.Eq((LM.TakeAnswer(s, members, "Not Here", { i = 100, a = "MS", n = "" }, 1)), false, "a stranger's answer is refused")
    T.Eq((LM.TakeVote(s, members, "Arlyn Stone", { i = 100, c = "Bo Raider" })), true, "a council vote counts")
    T.Eq(LootCouncil.Rows(s, 100)[1].votes, 1, "Bo has 1 vote")
    T.Eq((LM.TakeVote(s, members, "Bo Raider", { i = 100, c = "Bo Raider" })), false, "Bo is not on the council")
    T.Eq(LootCouncil.Rows(s, 100)[1].votes, 1, "still 1 vote")
end)

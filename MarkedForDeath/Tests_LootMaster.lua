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

T.Case("LootMaster.Accept: loot messages count only from the group channels", function()
    for _, kind in ipairs({ "lr", "lx", "lw", "cs", "ca", "cv" }) do
        T.Eq(LM.Accept(kind, "RAID"), true, kind .. " on raid")
        T.Eq(LM.Accept(kind, "PARTY"), true, kind .. " on party")
        T.Eq(LM.Accept(kind, "INSTANCE_CHAT"), true, kind .. " on instance chat")
        T.Eq(LM.Accept(kind, "WHISPER"), false, kind .. " on a whisper is ignored")
        T.Eq(LM.Accept(kind, "GUILD"), false, kind .. " on guild is ignored")
        T.Eq(LM.Accept(kind, nil), false, kind .. " with no channel is ignored")
    end
    -- A solo client reads the looter as "unknown", which Admit lets through; the channel gate is
    -- what keeps a whispered start from a stranger out.
    local solo = { { name = "Me-Realm", index = 1, unit = "player" } }
    local noML = LM.LootMethod(3, nil, nil)
    T.Eq(LM.Admit(solo, noML, "Me-Realm", "Stranger-Realm"), "unknown", "the solo client cannot tell the looter")
    T.Eq(LM.Accept("lr", "WHISPER") and LM.Admit(solo, noML, "Me-Realm", "Stranger-Realm") ~= "no", false,
        "so a whispered start is not taken")
    local raid = { { name = "Lead-Realm", index = 1, unit = "raid1", leader = true }, { name = "Me-Realm", index = 2, unit = "raid2" } }
    T.Eq(LM.Accept("lr", "RAID") and LM.Admit(raid, noML, "Me-Realm", "Lead-Realm") == "ok", true,
        "the same start on raid from the looter is taken")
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

T.Case("LootMaster queue survives a reload: saved, rebuilt, old entries dropped", function()
    local q = LM.NewQueue()
    local e = LM.QueueAdd(q, { itemId = 9623, link = LINK, to = "Bo", guid = "g-Bo", how = "roll", at = 1000 })
    local old = LM.QueueAdd(q, { itemId = 1, link = "[X]", to = "Cy", how = "roll", at = 1000 - 3 * 3600 })
    e.state = "placed"
    local saved = LM.SaveQueue(q)
    local back = LM.RestoreQueue(saved, 1000 + 60)
    T.Eq(#back.entries, 1, "the three-hour-old entry is gone")
    local r = LM.QueueGet(back, e.id)
    T.Eq(r.itemId .. "," .. r.to .. "," .. r.guid, "9623,Bo,g-Bo", "the entry is back")
    T.Eq(r.state, "waiting", "a half-done trade starts again")
    T.Eq(LM.QueueGet(back, old.id), nil, "the old one stays gone")
    local f = LM.QueueAdd(back, { itemId = 2, link = "[Y]", to = "Di", how = "roll", at = 1100 })
    T.True(f.id ~= e.id and f.id ~= old.id, "new ids do not reuse saved ones")
    T.Eq(#LM.RestoreQueue(saved, 1000 + 7200).entries, 1, "exactly two hours old is still tradable")
    T.Eq(#LM.RestoreQueue(saved, 1000 + 7201).entries, 0, "past two hours is dropped")
    T.Eq(#LM.RestoreQueue({}, 5).entries, 0, "the empty default")
    T.Eq(#LM.RestoreQueue(nil, 5).entries, 0, "nothing saved")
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

T.Case("LootMaster.GivePlan: give a winner on the list, refuse one who is not, trade with no list", function()
    local list = { [1] = "Lee Looter-Realm", [3] = "Bo Raider-Realm" }
    local plan = LM.GivePlan(list, "Bo Raider")
    T.Eq(plan.action, "give", "the winner is on the list")
    T.Eq(plan.index, 3, "their index, holes and all")
    local no = LM.GivePlan(list, "Away Person")
    T.Eq(no.action, "refuse", "a winner who is not a candidate")
    T.True(type(no.why) == "string" and no.why ~= "", "says why")
    T.Eq(LM.GivePlan({}, "Bo Raider").action, "trade", "an empty list: trade it later")
    T.Eq(LM.GivePlan(nil, "Bo Raider").action, "trade", "no list at all")
    local forever = LM.GivePlan({ [2] = "Bo-Raider" }, "Bo Raider")
    T.Eq(forever.action, "give", "Forever sender form: hyphen, no realm")
    T.Eq(forever.index, 2, "the right index")
    T.Eq(LM.GivePlan({ [1] = "Bo-Other" }, "Bo Raider").action, "refuse", "a different Bo is not the winner")
end)

T.Case("LootMaster.SlotOf: finds a moved item by its link, nil when it is gone", function()
    local other = "|cnIQ3:|Hitem:1111::::::::60:::::::::|h[Other]|h|r"
    T.Eq(LM.SlotOf({ LINK, other }, 1, LINK), 1, "still in its slot")
    T.Eq(LM.SlotOf({ other, LINK }, 1, LINK), 2, "the window shifted: found by link")
    T.Eq(LM.SlotOf({ other }, 2, LINK), nil, "taken from the window")
    T.Eq(LM.SlotOf({}, 1, LINK), nil, "an empty window")
    T.Eq(LM.SlotOf({ LINK }, 1, nil), nil, "no link to look for")
end)

T.Case("LootMaster.TradeMatches: a trade carries the item only to its winner", function()
    local entry = { to = "Ana Lima" }
    local members = { { name = "Ana Lima" }, { name = "Bo Raider" } }
    T.Eq(LM.TradeMatches(entry, "Ana Lima", members), true, "the full name")
    T.Eq(LM.TradeMatches(entry, "ana lima-Realm", members), true, "case and a realm are ignored")
    T.Eq(LM.TradeMatches(entry, "Ana", members), true, "a first name held by one member")
    T.Eq(LM.TradeMatches(entry, "Bo", members), false, "someone else")
    T.Eq(LM.TradeMatches(entry, "Bo Raider", members), false, "someone else, full name")
    local twins = { { name = "Ana Lima" }, { name = "Ana Stone" } }
    T.Eq(LM.TradeMatches(entry, "Ana", twins), false, "two Anas: a first name says nothing")
    T.Eq(LM.TradeMatches(entry, "Ana Lima", twins), true, "the full name still matches")
    T.Eq(LM.TradeMatches(entry, "Ana Stone", twins), false, "the other Ana")
    T.Eq(LM.TradeMatches(entry, nil, members), false, "no partner read")
    T.Eq(LM.TradeMatches(entry, "", members), false, "an empty partner")
    T.Eq(LM.TradeMatches(nil, "Ana", members), false, "no entry")
end)

T.Case("LootMaster.CheckUndo: lu needs a session and an item id", function()
    local m = LM.CheckUndo({ s = "x1", i = 9623 })
    T.Eq(m.s, "x1", "session")
    T.Eq(m.i, 9623, "item")
    T.Eq(LM.CheckUndo({ s = "x1" }), nil, "no item")
    T.Eq(LM.CheckUndo({ i = 5 }), nil, "no session")
    T.Eq(LM.CheckUndo({ s = "x1", i = -4 }), nil, "bad item")
    T.Eq(LM.CheckUndo("lu"), nil, "not a table")
end)

T.Case("LootMaster.Admit: an lu from anyone but the looter is not admitted", function()
    local raid = {
        { name = "Looty-Realm", index = 2, unit = "raid2" },
        { name = "Raider-Realm", index = 3, unit = "raid3" },
    }
    local ml = LM.LootMethod(2, nil, 2, 2, 3)
    T.Eq(LM.Admit(raid, ml, "Raider-Realm", "Raider-Realm"), "no", "a raider's undo is dropped")
    T.Eq(LM.Admit(raid, ml, "Raider-Realm", "Looty-Realm"), "ok", "the looter's undo is taken")
end)

T.Case("LootMaster.QueueDropFor: the winner's entries for that item leave the queue", function()
    local q = LM.NewQueue()
    LM.QueueAdd(q, { itemId = 100, to = "Bo", guid = "G-bo" })
    LM.QueueAdd(q, { itemId = 100, to = "Cy", guid = "G-cy" })
    LM.QueueAdd(q, { itemId = 200, to = "Bo", guid = "G-bo" })
    local ids = LM.QueueDropFor(q, 100, "G-bo", "Bo")
    T.Eq(#ids, 1, "one entry")
    T.Eq(#q.entries, 2, "two remain")
    T.Eq(LM.QueueGet(q, ids[1]), nil, "that one is gone")
    T.Eq(#LM.QueueDropFor(q, 100, "G-bo", "Bo"), 0, "nothing more")
end)

T.Case("LootMaster.Undo and award again: Undo refuses what was never awarded; the item reopens", function()
    local it = { key = 1, itemId = 100, state = "awarded", awardedTo = "Bo", how = "roll", winner = { who = "Bo" } }
    T.Eq(LM.Reopen(it), true, "reopened")
    T.Eq(it.state, "decided", "back to decided: the roll's winner is still there")
    T.Eq(it.awardedTo, nil, "no winner of record")
    T.Eq(it.how, nil, "no how")
    T.Eq(LM.Reopen(it), false, "not awarded any more")
    local c = { key = 2, itemId = 100, state = "awarded", awardedTo = "Bo", mode = "council", s = "s1" }
    LM.Reopen(c)
    T.Eq(c.state, "council", "a council item goes back to its session")
    local d = { key = 3, itemId = 100, state = "awarded", awardedTo = "Bo" }
    LM.Reopen(d)
    T.Eq(d.state, "waiting", "a given item with no roll is waiting")
    local over = { key = 4, itemId = 100, state = "awarded", mode = "council", s = "s1" }
    LM.Reopen(over, "s2")
    T.Eq(over.state, "waiting", "its session is over: it can be started again")
end)

T.Case("LootMaster.UndoBlock: a trade under way, a finished trade or a handed-over item blocks Undo", function()
    local q = LM.NewQueue()
    local it = { itemId = 100, state = "awarded" }
    T.Eq(LM.UndoBlock(it, q, "G-bo", "Bo"), nil, "nothing queued: free to undo")
    local e = LM.QueueAdd(q, { itemId = 100, to = "Bo", guid = "G-bo" })
    T.Eq(LM.UndoBlock(it, q, "G-bo", "Bo"), nil, "waiting in the queue: free")
    for _, s in ipairs({ "opening", "open", "placed" }) do
        e.state = s
        T.Eq(LM.UndoBlock(it, q, "G-bo", "Bo"), "close the trade first", s .. " blocks")
    end
    T.Eq(LM.UndoBlock(it, q, "G-cy", "Cy"), nil, "another winner's trade does not")
    e.state = "done"
    T.True(LM.UndoBlock(it, q, "G-bo", "Bo") ~= nil, "a done trade blocks")
    T.True(LM.UndoBlock({ itemId = 100, given = true }, LM.NewQueue(), "G-bo", "Bo") ~= nil, "the window gave it")
end)

T.Case("LootMaster undo bookkeeping end to end: award, undo, award again", function()
    local h, store, q = { nights = {} }, {}, LM.NewQueue()
    local a = ns.LootHistory.Award(h, { at = 1000, itemId = 100, instanceId = 1, difficulty = 1,
        winner = { name = "Bo", guid = "G-bo" }, how = "direct", lootMaster = { name = "L", guid = "G-l" } })
    ns.LootCard.Cross(store, 12, 3, 100, "G-bo", 1000)
    LM.QueueAdd(q, { itemId = 100, to = "Bo", guid = "G-bo" })
    local it = { itemId = 100, state = "awarded", awardedTo = "Bo", how = "direct" }
    T.Eq(LM.UndoBlock(it, q, "G-bo", "Bo"), nil, "allowed")
    ns.LootHistory.MarkUndone(ns.LootHistory.Find(h, a.id), 1100)
    ns.LootCard.Uncross(store, 12, 3, 100, "G-bo")
    T.Eq(#LM.QueueDropFor(q, 100, "G-bo", "Bo"), 1, "queue entry dropped")
    LM.Reopen(it)
    T.Eq(it.state, "waiting", "open again")
    T.Eq(ns.LootHistory.Since(h, "G-bo", 0), 0, "not counted")
    T.Eq(next(ns.LootCard.Crossed(store, 12, 3, 100)), nil, "not crossed")
    local b = ns.LootHistory.Award(h, { at = 1200, itemId = 100, instanceId = 1, difficulty = 1,
        winner = { name = "Cy", guid = "G-cy" }, how = "direct", lootMaster = { name = "L", guid = "G-l" } })
    T.True(b.id ~= a.id, "a new row for the second award")
    T.Eq(#h.nights[1].awards, 2, "both rows kept")
    T.Eq(ns.LootHistory.Since(h, "G-cy", 0), 1, "the new award counts")
end)

T.Case("LootMaster.WindowText: the part of a client line that never changes", function()
    T.Eq(LM.WindowText("You may trade this item for the next %s."), "You may trade this item for the next", "English")
    T.Eq(LM.WindowText("%s left to trade this item"), "left to trade this item", "the time first")
    T.Eq(LM.WindowText("%1$s: tradable"), ": tradable", "a numbered placeholder")
    T.Eq(LM.WindowText("%s"), nil, "nothing to look for")
    T.Eq(LM.WindowText(nil), nil, "no string")
    T.Eq(LM.BindState({ "Robe", "Soulbound", "2 hours left to trade this item" }, "Soulbound",
        LM.WindowText("%s left to trade this item")), "window", "found wherever it sits in the line")
end)

T.Case("LootMaster.MatchDrops: a corpse opened again lists nothing twice", function()
    local a = { itemId = 1, dropped = true, source = "C1", state = "waiting" }
    local b = { itemId = 1, dropped = true, source = "C1", state = "awarded" }
    local items = { a, b, { itemId = 1, state = "waiting" } }
    local fresh = LM.MatchDrops(items, { { slot = 2, itemId = 1, source = "C1" }, { slot = 4, itemId = 1, source = "C1" } })
    T.Eq(#fresh, 0, "two copies, both listed already")
    T.Eq(a.slot .. "," .. b.slot, "2,4", "each has its slot back")
    T.Eq(#LM.MatchDrops(items, { { slot = 1, itemId = 1, source = "C2" } }), 1, "another corpse's drop is new")
    a.cleared = true
    T.Eq(#LM.MatchDrops({ a }, { { slot = 1, itemId = 1, source = "C1" } }), 1, "an item that left the window is not matched")
    T.Eq(#LM.MatchDrops({ b }, { { slot = 1, itemId = 1 } }), 1, "no corpse known: an awarded item is not taken for a new drop")
end)

T.Case("LootMaster.OwedTo and TradeGone: one trade, several items", function()
    local q = LM.NewQueue()
    local members = { { name = "Ana Lima" }, { name = "Bo Raider" } }
    local one = LM.QueueAdd(q, { itemId = 5, to = "Ana Lima" })
    LM.QueueAdd(q, { itemId = 6, to = "Bo Raider" })
    local two = LM.QueueAdd(q, { itemId = 5, to = "Ana Lima" })
    LM.QueueAdd(q, { itemId = 7, to = "Ana Lima" }).state = "done"
    local owed = LM.OwedTo(q, "Ana-Lima", members)
    T.Eq(#owed, 2, "both of Ana's, not Bo's and not the finished one")
    T.Eq(#LM.OwedTo(q, nil, members), 0, "no partner read: nothing goes in")
    for _ = 1, 9 do LM.QueueAdd(q, { itemId = 8, to = "Ana Lima" }) end
    T.Eq(#LM.OwedTo(q, "Ana Lima", members), 6, "a trade holds six")
    local gone = LM.TradeGone({ one, two }, { [5] = 2 }, { [5] = 1 })
    T.Eq(gone[one.id], true, "one copy left the bags")
    T.Eq(gone[two.id], nil, "the other is still owed")
    T.Eq(next(LM.TradeGone({ one }, { [5] = 1 }, { [5] = 1 })), nil, "a cancelled trade gives nothing")
end)

--[[
A whole hand-out against a stand-in client: a raid of three led by Lee Looter, one boss
corpse, bags, a trade window and a clock moved by hand. Headless only; in game it would
fight the real client.
]]
local tipNow       -- the lines the hidden tooltip shows: it is made once and outlives a case
local current      -- the raid of the case running now
local clock = 1000 -- goes on from raid to raid, as a real one would
local function Raid(run)
    clock = clock + 1000
    local link = function(id) return "|cnIQ4:|Hitem:" .. id .. "::::::::60:::::::::|h[Item" .. id .. "]|h|r" end
    local c = { now = clock, timers = {}, window = {}, bags = {}, trade = {}, said = {}, given = {}, list = { "Lee", "Bo", "Ana" },
        last = { "Looter", "Raider", "Lima" }, corpse = "Creature-1", bagTip = {} }
    c.link = link
    current = c
    local fake = {
        GetTime = function() return c.now end,
        GetServerTime = function() return c.now end,
        C_Timer = { After = function(s, fn) c.timers[#c.timers + 1] = { at = c.now + s, fn = fn } end },
        IsInGroup = function() return true end, IsInRaid = function() return true end,
        GetNumGroupMembers = function() return 3 end,
        GetRaidRosterInfo = function(i)
            local n = ({ "Lee Looter", "Bo Raider", "Ana Lima" })[i]
            return n, i == 1 and 2 or 0, 1, 60, "Mage", "MAGE", "Raid", true, false, nil, i == 1
        end,
        UnitGUID = function(u) return ({ player = "G1", raid1 = "G1", raid2 = "G2", raid3 = "G3" })[u] end,
        UnitName = function(u)
            if u == "NPC" then return c.partner, c.partner2 end
            return "Lee", "Looter"
        end,
        UnitIsGroupLeader = function() return true end,
        Enum = { LootMethod = { Masterlooter = 2 } },
        C_PartyInfo = { GetLootMethod = function() return 2, 0, 1 end },
        GetLootThreshold = function() return 3 end,
        GetNumLootItems = function() return 3 end,
        GetLootSlotLink = function(s) return c.window[s] and link(c.window[s]) end,
        GetLootSlotInfo = function() return 1, "x", 1, nil, 4 end,
        GetLootSourceInfo = function() return c.corpse, 1 end,
        GetMasterLootCandidate = function(_, i) return c.list[i], c.last[i] end,
        GiveMasterLoot = function(s, i) c.given[#c.given + 1] = c.window[s] .. ">" .. c.list[i]; if c.onGive then c.onGive(s) end end,
        C_Container = {
            GetContainerItemLink = function(b, s) if b == 0 and c.bags[s] then return link(c.bags[s]) end end,
            GetContainerItemInfo = function(b, s) return b == 0 and c.bags[s] and { isLocked = c.locked == s } or nil end,
            PickupContainerItem = function(_, s) c.held = s end,
        },
        ClickTradeButton = function(n) if c.held and not c.bounce then c.trade[n] = c.held end c.held = nil end,
        GetTradePlayerItemLink = function(n) return c.trade[n] and link(c.bags[c.trade[n]]) or nil end,
        ClearCursor = function() c.held = nil end,
        InitiateTrade = function(u) c.asked = u end,
        ERR_LOOT_MASTER_INV_FULL = "That player's inventory is full", ERR_TRADE_COMPLETE = "Trade complete.",
        ITEM_SOULBOUND = "Soulbound", BIND_TRADE_TIME_REMAINING = "You may trade this item for the next %s",
        -- As on Forever: there, and raising an error.
        C_TooltipInfo = { GetBagItem = function() error("unable to find mixin or metatable (ColorMixin)") end },
    }
    local real, tipFrame = {}, CreateFrame
    fake.CreateFrame = function(kind, name, ...)
        local f = tipFrame(kind, name, ...)
        if name == "MarkedForDeathScanTooltip" then
            f.SetBagItem = function(_, _, slot) tipNow = current.bagTip[slot] or { "Item" } end
            f.NumLines = function() return #tipNow end
            for i = 1, 5 do _G[name .. "TextLeft" .. i] = { GetText = function() return tipNow[i] end } end
        end
        return f
    end
    for k in pairs(fake) do real[k] = _G[k] or false end
    for k, v in pairs(fake) do _G[k] = v end
    function c.wait(seconds)
        local stop = c.now + seconds
        while true do
            local best
            for i, t in ipairs(c.timers) do if t.at <= stop and (not best or t.at < c.timers[best].at) then best = i end end
            if not best then break end
            local t = table.remove(c.timers, best)
            c.now = math.max(c.now, t.at)
            t.fn()
        end
        c.now = stop
    end
    function c.fire(event, ...) LM.Handlers[event](event, ...) end
    function c.open(...) c.window = { ... }; c.fire("LOOT_OPENED") end
    function c.clear(slot) c.window[slot] = nil; c.fire("LOOT_SLOT_CLEARED", slot) end
    c.quiet, ns.Print = ns.Print, function(text) c.said[#c.said + 1] = text end
    local printf = ns.Printf
    ns.Printf = function(...) c.said[#c.said + 1] = string.format(...) end
    local list, queue = LM.Items(), LM.Queue()
    local function Empty() for i = #list, 1, -1 do list[i] = nil end; for i = #queue, 1, -1 do queue[i] = nil end end
    local ok, err = pcall(function() Empty(); c.fire("GROUP_ROSTER_UPDATE"); run(c, list, queue) end)
    c.fire("LOOT_CLOSED"); c.fire("TRADE_CLOSED"); c.wait(60); Empty()
    for k, v in pairs(real) do if v == false then _G[k] = nil else _G[k] = v end end
    ns.Print, ns.Printf = c.quiet, printf
    if not ok then error(err, 0) end
end

T.Case("LootMaster hand-out: given from the window to a two-part name, and never listed twice", function()
    if not IC_HEADLESS then return end
    Raid(function(c, items, queue)
        c.open(101, 102)
        T.Eq(#items, 2, "both listed")
        c.fire("LOOT_CLOSED")
        c.open(101, 102)
        T.Eq(#items, 2, "opened again: still two")
        c.onGive = function(s) c.clear(s) end
        T.Eq((LM.Award(items[1].key, "Bo Raider", "direct")), true, "awarded")
        T.Eq(c.given[1], "101>Bo", "to Bo Raider, matched on both names")
        c.wait(10)
        T.Eq(#queue, 0, "nothing owed")
        T.Eq((LM.Undo(items[1].key)), false, "it has gone: no undo")
        T.Eq((LM.Award(items[2].key, "Gone Guy", "direct")), false, "not in the raid")
    end)
end)

T.Case("LootMaster hand-out: full bags give the game's reason, and a click gives it again", function()
    if not IC_HEADLESS then return end
    Raid(function(c, items, queue)
        c.open(101)
        LM.Award(items[1].key, "Ana Lima", "direct")
        T.Eq((LM.Undo(items[1].key)), false, "no undo while it is being handed over")
        c.fire("UI_ERROR_MESSAGE", 1, "That player's inventory is full")
        T.Eq(#queue, 1, "waits in the queue")
        T.Eq(queue[1].note, "That player's inventory is full", "with the game's own reason")
        c.fire("LOOT_CLOSED")
        c.open(101)
        c.onGive = function(s) c.clear(s) end
        T.Eq((LM.Trade(queue[1].id)), true, "a click with the loot open")
        T.Eq(c.asked, nil, "opens no trade")
        T.Eq(queue[1].state, "done", "it is given from the window")
        c.wait(10)
        T.Eq(queue[1].state, "done", "and stays given")
    end)
end)

T.Case("LootMaster hand-out: a slow server is not taken for a refusal, a silent one is", function()
    if not IC_HEADLESS then return end
    Raid(function(c, items, queue)
        c.open(101, 102)
        LM.Award(items[1].key, "Ana Lima", "direct")
        c.wait(3)
        T.Eq(#queue, 0, "three seconds: still waiting")
        c.clear(1)
        c.wait(10)
        T.Eq(#queue, 0, "it went late: nothing owed")
        LM.Award(items[2].key, "Ana Lima", "direct")
        c.wait(10)
        T.Eq(#queue, 1, "never went: owed")
    end)
end)

T.Case("LootMaster trade: the winner opens it, everything owed goes in, only what left is done", function()
    if not IC_HEADLESS then return end
    Raid(function(c, items, queue)
        c.open(101, 102, 103)
        for s = 1, 3 do c.clear(s) end          -- the leader took them to trade later
        c.fire("LOOT_CLOSED")
        c.bags = { [4] = 101, [5] = 102, [6] = 103 }
        LM.Award(items[1].key, "Ana Lima", "direct")
        LM.Award(items[2].key, "Bo Raider", "direct")
        LM.Award(items[3].key, "Ana Lima", "direct")
        T.Eq(#queue, 3, "three owed")
        c.partner, c.partner2 = "Bo", "Other"
        c.fire("TRADE_SHOW"); c.wait(5)
        T.Eq(next(c.trade), nil, "a stranger called Bo gets nothing")
        c.fire("TRADE_CLOSED"); c.wait(3)
        c.partner, c.partner2 = "Ana", "Lima"
        c.fire("TRADE_SHOW"); c.wait(5)
        T.Eq(c.trade[1] .. "," .. c.trade[2], "4,6", "both of Ana's, and not Bo's")
        T.Eq(queue[1].state .. "," .. queue[2].state .. "," .. queue[3].state, "placed,waiting,placed", "said so")
        c.fire("TRADE_CLOSED"); c.trade = {}; c.wait(3)
        T.Eq(queue[1].state, "waiting", "cancelled: still owed")
        c.fire("TRADE_SHOW"); c.wait(5)
        c.fire("TRADE_CLOSED"); c.fire("UI_INFO_MESSAGE", 1, "Trade complete.")
        c.wait(1)
        c.bags, c.trade = { [5] = 102 }, {}     -- the bags catch up a second after the trade
        c.wait(3)
        T.Eq(queue[1].state .. "," .. queue[2].state .. "," .. queue[3].state, "done,waiting,done", "Ana's are done")
    end)
end)

T.Case("LootMaster trade: bound and locked copies are passed over, a bounced item is tried twice", function()
    if not IC_HEADLESS then return end
    Raid(function(c, items, queue)
        c.open(101)
        c.clear(1)
        c.fire("LOOT_CLOSED")
        c.bags = { [1] = 101 }
        c.bagTip = { [1] = { "Item101", "Soulbound" }, [3] = { "Item101", "Soulbound", "You may trade this item for the next 1 hour" } }
        LM.Award(items[1].key, "Ana Lima", "direct")
        local ok, why = LM.Trade(queue[1].id)
        T.Eq(ok, false, "only a bound copy")
        T.True(why:find("can no longer be traded", 1, true) ~= nil, "says why, though C_TooltipInfo errors here")
        c.bags = { [1] = 101, [2] = 101, [3] = 101 }
        c.locked = 2
        T.Eq((LM.Trade(queue[1].id)), true, "a tradable copy")
        T.Eq(c.asked, "raid3", "asks Ana")
        c.partner, c.partner2, c.bounce = "Ana", "Lima", true
        c.fire("TRADE_SHOW"); c.wait(1)
        T.Eq(next(c.trade), nil, "it bounced")
        c.bounce = false
        c.wait(5)
        T.Eq(c.trade[1], 3, "put in again: the copy inside its trade time")
        T.Eq(queue[1].state, "placed", "placed")
    end)
end)

T.Case("LootMaster hand-out: two copies, a window closed early, the game's loot line settles it", function()
    if not IC_HEADLESS then return end
    Raid(function(c, items, queue)
        c.open(101, 101)
        LM.Award(items[1].key, "Ana Lima", "direct")
        c.window[1] = nil
        c.fire("LOOT_CLOSED")
        c.wait(3)
        T.Eq(queue[1].state, "waiting", "no clear seen: owed for now")
        c.fire("CHAT_MSG_LOOT", "Ana Lima receives loot: " .. c.link(101), "Ana-Lima")
        T.Eq(queue[1].state, "done", "the loot line says it went")
        c.corpse = "Creature-1"
        c.fire("LOOT_OPENED")
        T.Eq(#items, 2, "the other copy is the second item, not a new one")
        T.Eq(items[2].slot, 2, "with its own slot")
        c.onGive = function(s) c.clear(s) end
        LM.Award(items[2].key, "Ana Lima", "direct")
        T.Eq(#c.given, 2, "each copy was given once")
        c.fire("CHAT_MSG_LOOT", "Ana Lima receives loot: " .. c.link(101), "Ana Lima")
        T.Eq(#queue, 1, "nothing more is owed")
    end)
end)

T.Case("LootMaster hand-out: refused, then the leader takes it: still owed, never marked delivered", function()
    if not IC_HEADLESS then return end
    Raid(function(c, items, queue)
        c.open(101)
        c.onGive = function() c.fire("UI_ERROR_MESSAGE", 1, "That player's inventory is full") end
        LM.Award(items[1].key, "Ana Lima", "direct")
        T.Eq(#queue, 1, "owed at once")
        c.clear(1)
        c.wait(10)
        T.Eq(queue[1].state, "waiting", "the leader took it: still owed to Ana")
        T.Eq((LM.Undo(items[1].key)), true, "and the award can be undone")
    end)
end)

T.Case("LootMaster queue: one copy undone leaves the other's debt, and nothing is dropped mid trade", function()
    if not IC_HEADLESS then return end
    Raid(function(c, items, queue)
        c.open(101, 101)
        LM.Award(items[1].key, "Ana Lima", "direct")
        T.Eq((LM.Remove(items[1].key)), false, "not off the list while it is handed over")
        c.wait(10)
        LM.Award(items[2].key, "Ana Lima", "direct")
        c.wait(10)
        T.Eq(#queue, 2, "two owed")
        LM.Undo(items[2].key)
        T.Eq(#queue, 1, "one undone, one still owed")
        T.Eq(queue[1].key, items[1].key, "the right one")
        c.fire("LOOT_CLOSED")
        c.bags = { [2] = 101 }
        c.partner, c.partner2 = "Ana", "Lima"
        c.fire("TRADE_SHOW"); c.wait(5)
        T.Eq((LM.Drop(queue[1].id)), false, "not off the queue while it is in the trade")
        c.fire("TRADE_CLOSED"); c.wait(5)
        T.Eq((LM.Drop(queue[1].id)), true, "free again after")
    end)
end)

T.Case("LootMaster trade: items not in the bags take no slot, the one asked for goes in", function()
    if not IC_HEADLESS then return end
    Raid(function(c, items, queue)
        for i = 1, 7 do
            local _, it = LM.AddLink(c.link(200 + i))
            LM.Award(it.key, "Ana Lima", "direct")
        end
        c.bags = { [9] = 207 }
        T.Eq((LM.Trade(queue[7].id)), true, "the seventh")
        c.partner, c.partner2 = "Ana", "Lima"
        c.fire("TRADE_SHOW"); c.wait(5)
        T.Eq(c.trade[1], 9, "went in")
        T.Eq(queue[7].state .. "," .. queue[1].state, "placed,waiting", "and only it")
    end)
end)

T.Case("LootMaster council: a second session frees what the first left undecided", function()
    if not IC_HEADLESS then return end
    Raid(function(c, items)
        c.open(101, 102)
        LM.SetMode(items[1].key, "council")
        LM.StartCouncil()
        T.Eq(items[1].state, "council", "in session")
        LM.SetMode(items[2].key, "council")
        LM.StartCouncil()
        T.Eq(items[1].state .. "," .. items[2].state, "waiting,council", "the first can be started again")
        T.Eq((LM.StartRoll(items[2].key)), false, "one in session is not rolled")
        T.Eq((LM.SetMode(items[1].key, "roll")), true, "or switched to a roll")
    end)
end)

T.Case("LootMaster hand-out: a late clear and its loot line still settle the debt", function()
    if not IC_HEADLESS then return end
    Raid(function(c, items, queue)
        c.open(101)
        LM.Award(items[1].key, "Ana Lima", "direct")
        c.wait(6)
        T.Eq(queue[1].state, "waiting", "nothing heard: owed")
        c.clear(1)
        c.fire("CHAT_MSG_LOOT", "Ana Lima receives loot: " .. c.link(101), "Ana Lima")
        T.Eq(queue[1].state, "done", "it went after all")
    end)
end)

T.Case("LootMaster hand-out: a refused copy does not take the other copy's loot line", function()
    if not IC_HEADLESS then return end
    Raid(function(c, items, queue)
        c.open(101, 101)
        LM.Award(items[1].key, "Ana Lima", "direct")
        c.fire("UI_ERROR_MESSAGE", 1, "That player's inventory is full")
        LM.Award(items[2].key, "Ana Lima", "direct")
        c.fire("CHAT_MSG_LOOT", "Ana Lima receives loot: " .. c.link(101), "Ana Lima")
        c.clear(2)
        T.Eq(queue[1].state, "waiting", "the refused copy is still owed")
        T.Eq(items[2].given, true, "the other went")
    end)
end)

T.Case("LootMaster corpse: an owed item is found again after a reload or once taken off the list", function()
    if not IC_HEADLESS then return end
    Raid(function(c, items, queue)
        c.open(101, 101)
        c.fire("LOOT_CLOSED")
        LM.Award(items[1].key, "Ana Lima", "direct")
        LM.Award(items[2].key, "Ana Lima", "direct")
        LM.Remove(items[1].key)
        c.open(101, 101)
        T.Eq(#items, 2, "two again")
        T.Eq(items[1].state .. "," .. items[2].state, "awarded,awarded", "the removed one is Ana's, not a new drop")
        -- A /reload: no list, no keys; one copy was looted meanwhile.
        for i = #items, 1, -1 do items[i] = nil end
        for _, e in ipairs(queue) do e.key, e.awardId = nil, "h" .. e.id end
        c.bags = { [1] = 101 }
        c.open(101)
        T.Eq(items[1].state, "awarded", "the bags pay one debt, the corpse the other")
        T.Eq(items[1].awardId, queue[1].awardId, "with its history row, so an undo marks it")
        c.bags = { [1] = 101, [2] = 101 }
        for i = #items, 1, -1 do items[i] = nil end
        c.open(101)
        T.Eq(items[1].state, "waiting", "both debts are in the bags: this one is new")
    end)
end)

--------------------------------------------------------------------------------
-- The loot history on the looter's client and on a raider's
--------------------------------------------------------------------------------

-- A Raid with an empty history, inside a raid instance, and the client's loot strings. o.raider:
-- this client is Bo Raider and Lee Looter is the master looter. o.level: "Keep history for".
local function History(o, run)
    Raid(function(c, items, queue)
        local fake = {
            GetInstanceInfo = function() return "Hyjal Summit", c.kind, 9, "", 40, 0, false, 2981 end,
            LOOT_ITEM = "%s receives loot: %s.", LOOT_ITEM_MULTIPLE = "%s receives loot: %sx%d.",
            LOOT_ITEM_SELF = "You receive loot: %s", LOOT_ITEM_SELF_MULTIPLE = "You receive loot: %sx%d",
        }
        if o.raider then
            fake.UnitGUID = function(u) return ({ player = "G2", raid1 = "G1", raid2 = "G2", raid3 = "G3" })[u] end
            fake.UnitName = function() return "Bo", "Raider" end
            fake.UnitIsGroupLeader = function() return false end
            fake.C_PartyInfo = { GetLootMethod = function() return 2, nil, 1 end }
        end
        c.kind = "raid"
        local real, db, loot = {}, ns.db.lootHistory, ns.db.settings.loot
        for k in pairs(fake) do real[k] = _G[k] or false end
        for k, v in pairs(fake) do _G[k] = v end
        ns.db.lootHistory = { nights = {} }
        ns.db.settings.loot = { historyQuality = o.level }
        c.link = function(id, q)
            return "|cnIQ" .. (q or 4) .. ":|Hitem:" .. id .. "::::::::60:::::::::|h[Item" .. id .. "]|h|r"
        end
        function c.loot(who, id, q)
            if who == "You" then c.fire("CHAT_MSG_LOOT", "You receive loot: " .. c.link(id, q), "x")
            else c.fire("CHAT_MSG_LOOT", who .. " receives loot: " .. c.link(id, q) .. ".", who) end
        end
        function c.told(kind, id, w, from)
            LM.Messages[kind]({ s = "direct", i = id, w = w, how = "direct" }, from or "Lee-Looter", "RAID")
        end
        function c.shown()
            local out, rows = {}, ns.UILoot.HistoryRows(ns.db.lootHistory, {}, "")
            for i = #rows, 1, -1 do out[#out + 1] = rows[i].winner .. ": " .. rows[i].how end
            return table.concat(out, ", ")
        end
        local ok, err = pcall(function() c.fire("GROUP_ROSTER_UPDATE"); run(c, items, queue) end)
        ns.db.lootHistory, ns.db.settings.loot = db, loot
        for k, v in pairs(real) do if v == false then _G[k] = nil else _G[k] = v end end
        c.fire("GROUP_ROSTER_UPDATE")
        if not ok then error(err, 0) end
    end)
end

T.Case("LootMaster history: a raider's client keeps who got what", function()
    if not IC_HEADLESS then return end
    History({ raider = true }, function(c)
        c.loot("Ana Lima", 990001)
        c.loot("You", 990002)
        T.Eq(c.shown(), "Ana Lima: looted, Bo Raider: looted", "another player's line and our own")
        local r = ns.db.lootHistory.nights[1].received
        T.Eq(r[1].guid .. "," .. r[2].guid, "G3,G2", "with who they are")
        T.Eq(r[1].n .. "," .. r[1].q, "Item990001,4", "and the name of an item the addon has no data for")
        c.told("lw", 990003, "Ana Lima")
        c.wait(1)
        c.loot("Ana Lima", 990003)
        T.Eq(#ns.db.lootHistory.nights[1].received, 3, "the award and its loot line are one row")
        c.told("lu", 990003, "Ana Lima")
        T.Eq(c.shown(), "Ana Lima: looted, Bo Raider: looted, Ana Lima: undone (given)", "an undo is followed")
        c.told("lw", 990004, "Ana Lima", "Ana Lima")
        T.Eq(#ns.db.lootHistory.nights[1].received, 3, "an award from someone who is not the looter is not")
    end)
end)

T.Case("LootMaster history: looted by the looter, traded to the winner, on both clients", function()
    if not IC_HEADLESS then return end
    History({ raider = true }, function(c)
        c.loot("Lee Looter", 990001)
        c.wait(1800)
        c.told("lw", 990001, "Ana Lima")
        T.Eq(c.shown(), "Ana Lima: given", "a raider sees the winner")
    end)
    History({}, function(c, items)
        c.open(990001)
        c.clear(1)
        c.loot("You", 990001)
        T.Eq(c.shown(), "Lee Looter: looted", "in the looter's bags")
        c.fire("LOOT_CLOSED")
        c.wait(3600)
        c.kind = "none"
        LM.Award(items[1].key, "Ana Lima", "direct")
        T.Eq(c.shown(), "Ana Lima: given", "given out in the city: still that raid's loot")
        T.Eq(#ns.db.lootHistory.nights, 1, "in that night")
        T.Eq((LM.Undo(items[1].key)), true, "undone")
        T.Eq(c.shown(), "Lee Looter: looted, Ana Lima: undone (given)", "the looter has it again")
        LM.Award(items[1].key, "Bo Raider", "direct")
        T.Eq(c.shown(), "Ana Lima: undone (given), Bo Raider: given", "and gives it to Bo")
    end)
end)

T.Case("LootMaster history: given from the loot window, one row", function()
    if not IC_HEADLESS then return end
    History({}, function(c, items)
        c.open(990001)
        c.onGive = function(s) c.clear(s) end
        LM.Award(items[1].key, "Ana Lima", "direct")
        c.loot("Ana Lima", 990001)
        T.Eq(c.shown(), "Ana Lima: given", "the award, not the line beside it")
        T.Eq(#ns.LootHistory.ExportDoc(ns.db.lootHistory).nights[1].awards, 1, "exported once")
    end)
end)

T.Case("LootMaster history: raids only, and what a dungeon award still does", function()
    if not IC_HEADLESS then return end
    for _, kind in ipairs({ "party", "none", "pvp" }) do
        History({}, function(c, items, queue)
            c.kind = kind
            c.fire("ENCOUNTER_END", 1, "Some Boss", 9, 40, 1)
            c.open(990001)
            c.loot("Ana Lima", 990005)
            T.Eq((LM.Award(items[1].key, "Ana Lima", "direct")), true, kind .. ": awarded")
            local night = ns.db.lootHistory.nights[1]
            T.Eq(night and #night.awards or 0, 0, "no award saved")
            T.Eq(night and night.received, nil, "nor a loot line")
            T.Eq(#ns.UILoot.HistoryRows(ns.db.lootHistory, {}), 0, "the history shows nothing")
            T.Eq(night and #night.drops or 0, kind == "party" and 1 or 0, "a dungeon boss's drop still feeds the loot tables")
            c.wait(10)
            T.Eq(#queue, 1, "it is still handed over")
            T.Eq((LM.Undo(items[1].key)), true, "it can be undone")
            T.Eq(items[1].state, "waiting", "and is open again")
            T.Eq((LM.Award(items[1].key, "Bo Raider", "direct")), true, "for someone else")
        end)
    end
    History({ raider = true }, function(c)
        c.kind = nil
        c.loot("Ana Lima", 990001)
        c.told("lw", 990001, "Ana Lima")
        T.Eq(#ns.db.lootHistory.nights, 0, "an instance that cannot be read saves nothing seen")
    end)
end)

T.Case("LootMaster history: the level filters what is new and deletes nothing", function()
    if not IC_HEADLESS then return end
    History({ level = 0 }, function(c, items, queue)
        c.loot("Ana Lima", 990001, 0)
        c.loot("Ana Lima", 990002, 2)
        T.Eq(#ns.db.lootHistory.nights[1].received, 2, "everything")
        ns.db.settings.loot.historyQuality = 4
        c.loot("Ana Lima", 990003, 3)
        c.loot("Ana Lima", 990004, 4)
        T.Eq(#ns.db.lootHistory.nights[1].received, 3, "a rare is not added, an epic is, the grey stays")
        c.fire("CHAT_MSG_LOOT", "Ana Lima receives loot: |Hitem:990005::|h[Odd Thing]|h.", "Ana Lima")
        T.Eq(#ns.db.lootHistory.nights[1].received, 4, "a quality nobody knows is kept")
        -- An item under the level that the looter gives out by hand.
        local _, it = LM.AddLink(c.link(990006, 2))
        T.Eq((LM.Award(it.key, "Ana Lima", "direct")), true, "awarded")
        T.Eq(#ns.db.lootHistory.nights[1].awards, 0, "not saved")
        T.Eq(#queue, 1, "still owed")
        T.Eq((LM.Undo(it.key)), true, "undone")
        T.Eq(#queue, 0, "and no longer owed")
    end)
end)

T.Case("LootMaster history: boss drops ignore the level, never under uncommon", function()
    if not IC_HEADLESS then return end
    local function Drops(level, quality)
        local n
        History({ level = level }, function(c)
            GetLootSlotInfo = function() return 1, "x", 1, nil, quality end     -- Raid puts it back
            c.fire("ENCOUNTER_END", 3349, "The Wild King", 9, 40, 1)
            c.open(990001)
            n = ns.db.lootHistory.nights[1] and #ns.db.lootHistory.nights[1].drops or 0
        end)
        return n
    end
    T.Eq(Drops(3, 3), 1, "a rare at rare and better")
    T.Eq(Drops(4, 2), 1, "an uncommon at epic and better")
    T.Eq(Drops(0, 2), 1, "an uncommon with everything")
    T.Eq(Drops(0, 1), 0, "a common never: the site's loot tables read these")
end)

T.Case("LootMaster history: a line the client hides is left alone", function()
    if not IC_HEADLESS then return end
    local Env = LibStub("LibICEnv-1.0")
    History({ raider = true }, function(c)
        Env.SetSecretCheck(function(v) return type(v) == "string" and v:find("receive", 1, true) ~= nil end)
        local ok, err = pcall(function() c.loot("Ana Lima", 990001); c.loot("You", 990002) end)
        Env.SetSecretCheck(nil)
        T.True(ok, "no error: " .. tostring(err))
        T.Eq(#ns.db.lootHistory.nights, 0, "and nothing guessed")
    end)
end)

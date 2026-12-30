local addonName, ns = ...

--[[
Tests_LootHistory: cases for loot history (LootHistory.lua) and its mfd-loot-history v1 export.
]]

local T = ns.Tests
local LootHistory = ns.LootHistory
local JSON = LibStub("LibICJSON-1.0")

local ML = { name = "Aemon Dezeron", guid = "Player-1-ML" }

local function A(at, itemId, extra)
    local a = { at = at, itemId = itemId, instanceId = 2981, instanceName = "Hyjal Summit", difficulty = 9,
        boss = { name = "The Wild King", encounterId = 3349 }, how = "roll",
        winner = { name = "Arlyn Stone", guid = "Player-1-A", class = "WARRIOR" },
        roll = { type = "BIS", value = 87 }, lootMaster = ML }
    for k, v in pairs(extra or {}) do a[k] = v end
    return a
end

T.Case("LootHistory.Award: nights by the 12-hour rule, ids never repeat", function()
    local h = { nights = {} }
    local a1 = LootHistory.Award(h, A(1000, 50))
    local a2 = LootHistory.Award(h, A(1000, 50))
    T.True(a1.id ~= a2.id, "the same item twice in one second gets two ids")
    T.Eq(a1.id, "Player-1-ML-1000-50-1", "the agreed id shape")
    LootHistory.Award(h, A(1000 + 11 * 3600, 51))
    T.Eq(#h.nights, 1, "11 hours later is the same night")
    LootHistory.Award(h, A(1000 + 11 * 3600 + 13 * 3600, 52))
    T.Eq(#h.nights, 2, "13 hours after the last award is a new night")
    LootHistory.Award(h, A(1001, 53, { instanceId = 3052, instanceName = "Barrow Deeps" }))
    T.Eq(#h.nights, 3, "another instance is its own night")
end)

T.Case("LootHistory.Drop: one drop per item and boss per kill", function()
    local h = { nights = {} }
    local d = { at = 500, itemId = 70, instanceId = 249, instanceName = "Onyxia's Lair", difficulty = 9,
        boss = { name = "Onyxia", encounterId = 1084 }, via = "window", lootMaster = ML }
    T.True(LootHistory.Drop(h, d) ~= nil, "first sighting kept")
    d.at, d.via = 560, "chat"
    T.Eq(LootHistory.Drop(h, d), nil, "the same drop seen again a minute later is not a second drop")
    d.at = 500 + 3 * 3600
    T.True(LootHistory.Drop(h, d) ~= nil, "a later kill's drop is new")
    T.Eq(#h.nights[1].drops, 2, "two drops")
end)

T.Case("LootHistory: per player, and since a time", function()
    local h = { nights = {} }
    LootHistory.Award(h, A(1000, 1))
    LootHistory.Award(h, A(2000, 2))
    LootHistory.Award(h, A(2000, 3, { winner = { name = "Bo", guid = "Player-1-B", class = "MAGE" } }))
    T.Eq(#LootHistory.ForPlayer(h, "Player-1-A"), 2, "two for Arlyn")
    T.Eq(LootHistory.Since(h, "Player-1-A", 1500), 1, "one since 1500")
    T.Eq(LootHistory.Since(h, "Player-1-B", 0), 1, "one for Bo")
end)

T.Case("UILoot.HistoryRows: newest first, the filter matches item, winner, raid or date", function()
    local h = { nights = {} }
    LootHistory.Award(h, A(1000, 50))
    LootHistory.Award(h, A(1100, 51, { how = "lockbox", roll = nil, lockbox = { roll = 3, of = 25 },
        winner = { name = "Bo Rider", guid = "Player-1-B", class = "MAGE" } }))
    LootHistory.Award(h, A(1200, 52, { how = "council", roll = nil, council = { answer = "MS", votes = 1 } }))
    local items = { [50] = { n = "Gleaming Axe" }, [51] = { n = "Lockbox" } }
    local rows = ns.UILoot.HistoryRows(h, items, "", function(at) return "d" .. at end)
    T.Eq(#rows, 3, "every award")
    T.Eq(rows[1].itemId, 52, "newest first")
    T.Eq(rows[1].how, "council (MS, 1 vote)", "council detail")
    T.Eq(rows[2].how, "lockbox 3 of 25", "lockbox detail")
    T.Eq(rows[3].how, "BIS 87", "roll detail")
    T.Eq(#ns.UILoot.HistoryRows(h, items, "gleaming"), 1, "by item name, any case")
    T.Eq(select(2, ns.UILoot.HistoryRows(h, items, "gleaming")), 2, "and says how many it left out")
    local aged = ns.UILoot.HistoryRows(h, items, "", function(at) return "d" .. at end, function() return "1 hour ago" end)
    T.Eq(aged[1].when, "1 hour ago", "When is the age")
    T.Eq(aged[1].exact, "d1200", "the exact time rides along")
    T.Eq(#ns.UILoot.HistoryRows(h, items, "d1100", function(at) return "d" .. at end, function() return "x" end), 1,
        "a date search still finds the exact time")
    T.Eq(#ns.UILoot.HistoryRows(h, items, " bo rider "), 1, "by winner, spaces trimmed")
    T.Eq(#ns.UILoot.HistoryRows(h, items, "hyjal"), 3, "by raid")
    T.Eq(#ns.UILoot.HistoryRows(h, items, "d1100", function(at) return "d" .. at end), 1, "by date text")
    T.Eq(#ns.UILoot.HistoryRows(nil, items, ""), 0, "no history yet")
end)

T.Case("LootHistory.Export: the agreed mfd-loot-history v1 fields", function()
    local h = { nights = {} }
    LootHistory.Award(h, A(1000, 50))
    LootHistory.Award(h, A(1100, 51, { how = "lockbox", lockbox = { roll = 3, of = 25 } }))
    LootHistory.Drop(h, { at = 990, itemId = 50, instanceId = 2981, instanceName = "Hyjal Summit", difficulty = 9,
        boss = { name = "The Wild King", encounterId = 3349 }, via = "window", lootMaster = ML })
    local doc = JSON.Decode(LootHistory.Export(h, ML))
    T.Eq(doc.format, "mfd-loot-history", "format")
    T.Eq(doc.version, 1, "version")
    T.Eq(doc.source, "addon", "source")
    T.Eq(doc.lootMaster.guid, "Player-1-ML", "looter with guid")
    local n = doc.nights[1]
    T.Eq(#doc.nights, 1, "a drop just before the first award is the same night")
    T.Eq(n.night, 990, "night is the earliest time in it")
    T.Eq(n.instanceId, 2981, "instance")
    T.Eq(n.difficulty, 9, "difficulty")
    T.Eq(#n.awards, 2, "two awards")
    local a = n.awards[1]
    T.Eq(a.winner.guid, "Player-1-A", "winner guid")
    T.Eq(a.roll.type, "BIS", "roll type")
    T.Eq(a.boss.encounterId, 3349, "boss")
    T.Eq(n.awards[2].lockbox.of, 25, "lockbox detail")
    T.Eq(n.drops[1].via, "window", "drops")
    T.True(type(n.drops[1].id) == "string", "drop id")
end)

T.Case("UILoot.HowText: the prio place rides along when the award has one", function()
    local c = { how = "council", council = { answer = "BIS", votes = 2 } }
    T.Eq(ns.UILoot.HowText(c), "council (BIS, 2 votes)", "no prio, no suffix")
    c.prio = { place = 1 }
    T.Eq(ns.UILoot.HowText(c), "council (BIS, 2 votes, prio 1)", "council with prio")
    c.prio = { place = 4 }
    T.Eq(ns.UILoot.HowText(c), "council (BIS, 2 votes, prio 4+)", "the fourth place and below")
    T.Eq(ns.UILoot.HowText({ how = "direct", prio = { place = 2 } }), "given (prio 2)", "given with prio")
end)

T.Case("LootHistory.Award keeps prio and voters; the export carries them", function()
    local h = { nights = {} }
    LootHistory.Award(h, { at = 1, itemId = 5, instanceId = 1, difficulty = 1, winner = { name = "Bo", guid = "g" },
        how = "council", council = { answer = "BIS", votes = 2, voters = { "a", "b" } },
        prio = { place = 1, teamId = 3, phase = 12 }, lootMaster = { name = "L", guid = "lg" } })
    local doc = LibStub("LibICJSON-1.0").Decode(LootHistory.Export(h, { name = "L", guid = "lg" }))
    local a = doc.nights[1].awards[1]
    T.Eq(a.prio.place, 1, "prio exported")
    T.Eq(#a.council.voters, 2, "voters exported")
end)

T.Case("LootHistory.MarkUndone: the row stays, no longer counts, and the export says so", function()
    local h = { nights = {} }
    local a1 = LootHistory.Award(h, A(1000, 50))
    LootHistory.Award(h, A(1100, 51))
    T.Eq(LootHistory.Since(h, "Player-1-A", 0), 2, "two awards count")
    T.Eq(LootHistory.Find(h, a1.id), a1, "found by id")
    T.Eq(LootHistory.MarkUndone(a1, 1200), true, "marked")
    T.Eq(a1.undone, 1200, "carries when")
    T.Eq(LootHistory.MarkUndone(a1, 1300), false, "a second undo changes nothing")
    T.Eq(a1.undone, 1200, "first time kept")
    T.Eq(LootHistory.MarkUndone(nil, 1), false, "no entry")
    T.Eq(LootHistory.Since(h, "Player-1-A", 0), 1, "an undone award is not counted")
    T.Eq(#LootHistory.ForPlayer(h, "Player-1-A"), 1, "nor listed for the player")
    T.Eq(#h.nights[1].awards, 2, "the row is never deleted")
    local doc = JSON.Decode(LootHistory.Export(h, ML))
    T.Eq(doc.nights[1].awards[1].undone, 1200, "exported with undone")
    T.Eq(doc.nights[1].awards[2].undone, nil, "live awards have none")
end)

T.Case("UILoot.HistoryRows: an undone award stays listed, marked", function()
    local h = { nights = {} }
    local a = LootHistory.Award(h, A(1000, 50))
    LootHistory.Award(h, A(1100, 51))
    LootHistory.MarkUndone(a, 1200)
    local rows = ns.UILoot.HistoryRows(h, {}, "")
    T.Eq(#rows, 2, "the undone row is kept")
    T.Eq(rows[2].undone, true, "marked")
    T.Eq(rows[2].how, "undone (BIS 87)", "the How cell says so")
    T.Eq(rows[1].undone, false, "a live award is not")
end)

--------------------------------------------------------------------------------
-- Loot lines, and awards another client made
--------------------------------------------------------------------------------

local ENGLISH = { LOOT_ITEM = "%s receives loot: %s.", LOOT_ITEM_MULTIPLE = "%s receives loot: %sx%d.",
    LOOT_ITEM_SELF = "You receive loot: %s", LOOT_ITEM_SELF_MULTIPLE = "You receive loot: %sx%d" }
local LINK = "|cnIQ4:|Hitem:50::::::::60:::::::::|h[Gleaming Axe]|h|r"
local LOOTER = "Lee Looter"

-- What a client saw: name got item 50 at that time. me: whose client it is.
local function Seen(at, name, me, extra)
    local e = { at = at, itemId = 50, instanceId = 2981, instanceName = "Hyjal Summit", difficulty = 9,
        name = name, me = me or "Ana Lima" }
    for k, v in pairs(extra or {}) do e[k] = v end
    return e
end

local function Told(at, name, how)
    return Seen(at, name, nil, { how = how or "council", by = LOOTER })
end

-- An award made on the looter's own client, settled as LootMaster's Record does.
local function Given(h, at, name)
    local a = LootHistory.Award(h, A(at, 50, { winner = { name = name }, how = "direct", roll = nil }))
    LootHistory.Settle(h, a, 50, LOOTER)
    return a
end

-- "Bo Raider: council, Ana Lima: looted", oldest first: what the History view shows.
local function Shown(h)
    local out = {}
    local rows = ns.UILoot.HistoryRows(h, {}, "")
    for i = #rows, 1, -1 do out[#out + 1] = rows[i].winner .. ": " .. rows[i].how end
    return table.concat(out, ", ")
end

T.Case("LootHistory.ParseLine: who and what, from the client's own strings", function()
    local p = LootHistory.LinePatterns(ENGLISH)
    local line = LootHistory.ParseLine("Bo Raider receives loot: " .. LINK .. ".", p)
    T.Eq(line.name, "Bo Raider", "a two-part name")
    T.Eq(line.itemId, 50, "the item")
    T.Eq(line.link, LINK, "its link")
    T.Eq(LootHistory.ParseLine("Bo Raider receives loot: " .. LINK .. "x3.", p).itemId, 50, "a stack")
    line = LootHistory.ParseLine("You receive loot: " .. LINK, p)
    T.Eq(line.self, true, "our own line")
    T.Eq(line.name, nil, "and never a player called You")
    T.Eq(LootHistory.ParseLine("You receive loot: " .. LINK .. "x2", p).self, true, "our own stack")
    T.Eq(LootHistory.ParseLine("You receive item: " .. LINK, p), nil, "a quest or vendor item is not loot")
    T.Eq(LootHistory.ParseLine("Bo Raider creates: " .. LINK .. ".", p), nil, "nor is a craft")
    T.Eq(LootHistory.ParseLine("|HlootHistory:4|h[Loot]|h: Bo Raider won: " .. LINK, p), nil, "nor a roll won")
    T.Eq(LootHistory.ParseLine("Bo Raider receives loot: 5 Gold.", p), nil, "no item in it")
    T.Eq(LootHistory.ParseLine(nil, p), nil, "a line that could not be read")
    T.Eq(LootHistory.ParseLine("Bo Raider receives loot: " .. LINK .. ".", LootHistory.LinePatterns({})), nil,
        "no strings from the client: nothing is guessed")
    local turned = LootHistory.LinePatterns({ LOOT_ITEM = "%2$s goes to %1$s." })
    line = LootHistory.ParseLine(LINK .. " goes to Bo Raider.", turned)
    T.Eq(line.name .. " " .. line.itemId, "Bo Raider 50", "a language that puts the item first")
end)

T.Case("LootHistory: the quality from a link, and which ones a level keeps", function()
    T.Eq(LootHistory.LinkQuality(LINK), 4, "Forever's prefix")
    T.Eq(LootHistory.LinkQuality("|cff0070dd|Hitem:5::|h[X]|h|r"), 3, "a plain colour")
    T.Eq(LootHistory.LinkQuality("|Hitem:5::|h[X]|h"), nil, "no colour")
    T.Eq(LootHistory.LinkQuality(nil), nil, "no link")
    T.Eq(LootHistory.Keeps(3, 3), true, "rare at rare and better")
    T.Eq(LootHistory.Keeps(3, 2), false, "not uncommon")
    T.Eq(LootHistory.Keeps(4, 3), false, "epic only")
    T.Eq(LootHistory.Keeps(0, 0), true, "everything")
    T.Eq(LootHistory.Keeps(4, nil), true, "an unknown quality is kept")
    T.Eq(LootHistory.Keeps(nil, 2), false, "no setting: rare and better")
    T.Eq(LootHistory.Level("junk"), 3, "nor from a broken one")
    T.Eq(ns.Schema.Defaults.settings.loot.historyQuality, LootHistory.DEFAULT_LEVEL, "one default")
end)

T.Case("LootHistory.Received: a compact row, one per line", function()
    local h = { nights = {} }
    local r = LootHistory.Received(h, Seen(1000, "Bo Raider", nil, { guid = "G2" }))
    local keys = 0
    for _ in pairs(r) do keys = keys + 1 end
    T.Eq(keys, 4, "time, item, name and guid")
    LootHistory.Received(h, Seen(1001, "Bo Raider"))
    T.Eq(Shown(h), "Bo Raider: looted, Bo Raider: looted", "two copies are two rows")
    T.Eq(#h.nights, 1, "one night")
end)

T.Case("LootHistory: an award and the winner's own loot line make one row, in either order", function()
    local h = { nights = {} }
    Given(h, 1000, "Bo Raider")
    T.Eq(LootHistory.Received(h, Seen(1002, "Bo Raider", LOOTER)), nil, "the line after the award")
    T.Eq(Shown(h), "Bo Raider: given", "one row")
    LootHistory.Received(h, Seen(1003, "Bo Raider", LOOTER))
    T.Eq(Shown(h), "Bo Raider: given, Bo Raider: looted", "a second copy is its own")
    h = { nights = {} }
    LootHistory.Received(h, Seen(1000, "Bo Raider"))
    LootHistory.Told(h, Told(1030, "Bo Raider"))
    T.Eq(Shown(h), "Bo Raider: council", "the award message came late")
    h = { nights = {} }
    LootHistory.Received(h, Seen(1000, "Bo Raider"))
    LootHistory.Told(h, Told(1000 + 3600, "Bo Raider"))
    T.Eq(Shown(h), "Bo Raider: looted, Bo Raider: council", "an hour apart is another copy")
end)

T.Case("LootHistory: the looter carrying an item to its winner is never shown as the winner", function()
    -- Looted first and awarded later, on the looter's client and on another's.
    local h = { nights = {} }
    LootHistory.Received(h, Seen(1000, LOOTER, LOOTER))
    T.Eq(Shown(h), "Lee Looter: looted", "held for now")
    Given(h, 1000 + 3 * 3600, "Bo Raider")
    T.Eq(Shown(h), "Bo Raider: given", "given out at the end of the raid")
    h = { nights = {} }
    LootHistory.Received(h, Seen(1000, LOOTER))
    LootHistory.Told(h, Told(1600, "Bo Raider"))
    T.Eq(Shown(h), "Bo Raider: council", "the same on a raider's client")
    -- Awarded first (full bags, out of range), then looted by the looter to trade.
    h = { nights = {} }
    Given(h, 1000, "Bo Raider")
    LootHistory.Received(h, Seen(1300, LOOTER, LOOTER))
    T.Eq(Shown(h), "Bo Raider: given", "awarded while it was on the corpse")
    h = { nights = {} }
    LootHistory.Told(h, Told(1000, "Bo Raider"))
    LootHistory.Received(h, Seen(1300, LOOTER))
    T.Eq(Shown(h), "Bo Raider: council", "the same on a raider's client")
    LootHistory.Received(h, Seen(1310, LOOTER))
    T.Eq(Shown(h), "Bo Raider: council, Lee Looter: looted", "the looter's second copy is still theirs")
    LootHistory.Received(h, Seen(1320, "Cy Other"))
    T.Eq(#h.nights[1].received, 4, "every line is kept, shown or not")
end)

T.Case("LootHistory: the looter wins it themselves", function()
    local h = { nights = {} }
    LootHistory.Received(h, Seen(1000, LOOTER, LOOTER))
    Given(h, 4000, LOOTER)
    T.Eq(Shown(h), "Lee Looter: given", "looted, then awarded")
    h = { nights = {} }
    LootHistory.Told(h, Told(1000, LOOTER, "roll"))
    LootHistory.Received(h, Seen(1002, LOOTER))
    T.Eq(Shown(h), "Lee Looter: roll", "awarded, then looted")
end)

T.Case("LootHistory: two copies, one carried and one handed straight over", function()
    local h = { nights = {} }
    LootHistory.Received(h, Seen(1000, LOOTER, LOOTER))     -- the first copy, in the looter's bags
    Given(h, 1100, "Bo Raider")                             -- the second, from the loot window
    LootHistory.Received(h, Seen(1101, "Bo Raider", LOOTER))
    T.Eq(Shown(h), "Lee Looter: looted, Bo Raider: given", "the looter still holds the first")
    Given(h, 1200, "Cy Other")
    T.Eq(Shown(h), "Bo Raider: given, Cy Other: given", "until it goes too")
end)

T.Case("LootHistory: an award taken back", function()
    local h = { nights = {} }
    LootHistory.Received(h, Seen(1000, LOOTER))
    LootHistory.Told(h, Told(1100, "Bo Raider"))
    T.True(LootHistory.UndoTold(h, 50, "Bo Raider", "Lee-Looter", 1200) ~= nil, "found, whichever way the name is spelled")
    T.Eq(Shown(h), "Lee Looter: looted, Bo Raider: undone (council)", "the looter has it again")
    LootHistory.Told(h, Told(1300, "Cy Other"))
    T.Eq(Shown(h), "Bo Raider: undone (council), Cy Other: council", "and it is given again")
    T.Eq(LootHistory.UndoTold(h, 50, "Bo Raider", LOOTER, 1400), nil, "nothing left to undo for Bo")
    T.Eq(LootHistory.UndoTold(h, 50, "Cy Other", "Ana Lima", 1400), nil, "only by the looter who gave it")
    local mine = { nights = {} }
    LootHistory.Received(mine, Seen(1000, LOOTER, LOOTER))
    local a = Given(mine, 1100, "Bo Raider")
    LootHistory.MarkUndone(a, 1200)
    LootHistory.Release(mine, a, 50)
    T.Eq(Shown(mine), "Lee Looter: looted, Bo Raider: undone (given)", "the same on the looter's client")
end)

T.Case("LootHistory: loot lines never count as awards and never leave in the v1 export", function()
    local h = { nights = {} }
    LootHistory.Received(h, Seen(900, "Arlyn Stone", nil, { guid = "Player-1-A" }))
    LootHistory.Told(h, Seen(950, "Arlyn Stone", nil, { guid = "Player-1-A", how = "roll", by = LOOTER }))
    T.Eq(LootHistory.Since(h, "Player-1-A", 0), 0, "not in Tonight")
    T.Eq(#LootHistory.ForPlayer(h, "Player-1-A"), 0, "not in the card's last loot")
    T.Eq(#LootHistory.ExportDoc(h, ML).nights, 0, "a night of only those is not sent")
    local db = { lootHistory = h, settings = {} }
    local out = ns.Export.Build(db, { now = 2000, me = { guid = "Player-1-A", name = "Arlyn Stone" }, version = "x" })
    T.True(out ~= nil, "the companion export still builds")
    T.Eq(out.lootHistory, nil, "with no empty loot document")
    local a = LootHistory.Award(h, A(1000, 51))
    LootHistory.Settle(h, a, 51, LOOTER)
    LootHistory.Received(h, Seen(1001, "Arlyn Stone", nil, { itemId = 51, guid = "Player-1-A" }))
    T.Eq(a.got, "line", "the award knows its line came")
    local night = JSON.Decode(LootHistory.Export(h, ML)).nights[1]
    T.Eq(night.night, 1000, "the night starts at its first exported entry, as before")
    T.Eq(night.received, nil, "no loot lines")
    T.Eq(#night.awards, 1, "the award")
    T.Eq(night.awards[1].got, nil, "without the local mark")
    T.Eq(a.got, "line", "which the history keeps")
end)

T.Case("UILoot.HistoryRows: a season of loot lines, newest first, found by name", function()
    local h = { nights = {} }
    local people = { "Bo Raider", "Ana Lima", "Cy Other" }
    for night = 0, 19 do
        for i = 1, 30 do
            local e = Seen(1000 + night * 86400 + i, people[i % 3 + 1], nil, { itemId = i % 2 == 0 and 50 or 77 })
            if e.itemId == 77 then e.n, e.q = "Trash Blade", 3 end
            LootHistory.Received(h, e)
        end
    end
    T.Eq(#h.nights, 20, "twenty nights")
    local items = { [50] = { n = "Gleaming Axe", q = 4 } }
    local rows = ns.UILoot.HistoryRows(h, items, "")
    T.Eq(#rows, 600, "every row")
    local sorted = true
    for i = 2, #rows do if rows[i].at > rows[i - 1].at then sorted = false end end
    T.True(sorted, "newest first")
    T.Eq(rows[1].how, "looted", "the How column")
    T.True((ns.UILoot.QualityName(50, rows[1].item)):find("^|cff.*Gleaming Axe") ~= nil, "bundled name in its colour")
    T.True((ns.UILoot.QualityName(77, rows[2].item)):find("^|cff.*Trash Blade") ~= nil, "and the name the row kept")
    local found, hidden = ns.UILoot.HistoryRows(h, items, "trash blade")
    T.Eq(#found .. "," .. hidden, "300,300", "found by the kept name")
    T.Eq(#ns.UILoot.HistoryRows(h, items, "bo raider"), 200, "and by player")
    local asked = ns.UILoot.HistoryRows({ nights = { { instanceId = 1, received = { { at = 1, itemId = 9, name = "Bo" } } } } },
        items, "", nil, nil, function(id) return { n = "Client " .. id, q = 4 } end)
    T.Eq(asked[1].item.n, "Client 9", "else the client is asked")
end)

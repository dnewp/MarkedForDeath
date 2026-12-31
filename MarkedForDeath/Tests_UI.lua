local addonName, ns = ...

--[[
Tests_UI: the window lane's cases, the pure halves of UI_Main, UI_Roles, UI_Rules,
UI_Assignments, UI_Settings and Launcher.
Owned by lane G (window and config). Every case builds its own tables; none touches the
saved ones, and none adds a tab to the real window.
]]

local T = ns.Tests
local UI, UIRoles, UIRules, UIA, UIS, Launcher = ns.UI, ns.UIRoles, ns.UIRules, ns.UIAssignments, ns.UISettings,
    ns.Launcher
local Schema, Seats, Rules = ns.Schema, ns.Seats, ns.Rules

local function Copy(t)
    local out = {}
    for k, v in pairs(t) do out[k] = type(v) == "table" and Copy(v) or v end
    return out
end

local function DefaultPlan()
    return Copy(Schema.DEFAULT_PLAN)
end

local function Keys(list, field)
    local out = {}
    for i, item in ipairs(list) do out[i] = tostring(item[field or 1]) end
    return table.concat(out, ",")
end

local NAMES = {
    [189] = { name = "Scarlet Monastery" },
    [36] = { name = "Deadmines" },
}

--------------------------------------------------------------------------------
-- UI_Main
--------------------------------------------------------------------------------

T.Case("UI.SortTabs: known tabs in their fixed order, others after in the order added", function()
    local sorted = UI.SortTabs({
        { key = "deaths", seq = 1 }, { key = "zeta", seq = 2 }, { key = "roles", seq = 3 },
        { key = "alpha", seq = 4 }, { key = "assign", seq = 5 }, { key = "settings", seq = 6 },
    })
    T.Eq(Keys(sorted, "key"), "assign,roles,deaths,settings,zeta,alpha", "fixed order, then by seq")
end)

T.Case("UI.Size: saved size held between the minimum and the screen", function()
    local w, h = UI.Size(nil, 680, 500)
    T.Eq(w, UI.DEFAULT_W, "default width")
    T.Eq(h, UI.DEFAULT_H, "default height")
    w, h = UI.Size({ w = 100, h = 100 }, 680, 500)
    T.Eq(w .. "x" .. h, "680x500", "never below the minimum")
    w, h = UI.Size({ w = 3000, h = 2000 }, 680, 500, 1920, 1080)
    T.Eq(w .. "x" .. h, "1920x1080", "never past the screen")
    w, h = UI.Size({ w = 900, h = 600 }, 680, 500, 640, 480)
    T.Eq(w .. "x" .. h, "680x500", "a screen smaller than the minimum keeps the minimum")
    local pw, ph = UI.PageSize(720, 540)
    T.Eq(pw .. "x" .. ph, "704x454", "page room: pads, tabs and footer taken off")
end)

T.Case("UI.PickTab: the saved tab when it exists, else the first", function()
    local sorted = { { key = "assign" }, { key = "roles" } }
    T.Eq(UI.PickTab("roles", sorted), "roles", "saved tab kept")
    T.Eq(UI.PickTab("gone", sorted), "assign", "a tab that went away falls back to the first")
    T.Eq(UI.PickTab(nil, {}), nil, "no tabs, no pick")
end)

T.Case("UI.PowerPlan: /mfd on and off say what changed, and nothing when it is already so", function()
    local p = UI.PowerPlan("off", nil)
    T.Eq(p.action, "set", "nil counts as on, so off changes it")
    T.Eq(p.value, false, "to off")
    T.True(p.text:find("/mfd on", 1, true), "and says how to undo it")
    T.Eq(UI.PowerPlan("off", false).action, "same", "off when off does nothing")
    T.Eq(UI.PowerPlan("on", true).action, "same", "on when on does nothing")
    local on = UI.PowerPlan("on", false)
    T.Eq(on.action .. tostring(on.value), "settrue", "on when off turns it on")
end)

T.Case("UI.Age: relative ages for lists and status lines", function()
    T.Eq(UI.Age(12), "12s", "seconds")
    T.Eq(UI.Age(300), "5m", "minutes")
    T.Eq(UI.Age(3 * 3600 + 5), "3h", "hours")
    T.Eq(UI.Age(2 * 86400), "2d", "days")
    T.Eq(UI.Age(-5), "0s", "a clock that went backwards reads as now")
    T.Eq(UI.Age(nil), "0s", "nothing reads as now")
end)

T.Case("UI.KeyLabel and FooterText: how instance keys read", function()
    T.Eq(UI.KeyLabel("default", NAMES), "Default plan", "default")
    T.Eq(UI.KeyLabel("open", NAMES), "Open world", "open world")
    T.Eq(UI.KeyLabel("i:189", NAMES), "Scarlet Monastery (189)", "a known instance")
    T.Eq(UI.KeyLabel("i:999", NAMES), "Instance 999", "an unknown one")
    T.Eq(UI.KeyLabel("legacy:Karazhan", NAMES), "Karazhan (Anniversary)", "an Anniversary leftover")
    T.Eq(UI.KeyLabel("name:Hyjal Summit", NAMES), "Hyjal Summit (not open yet)", "a raid with no id yet")
    local choices = ns.UIRules.KeyChoices({ rules = {} }, NAMES, { { name = "Hyjal Summit" }, { name = "" } })
    local found = false
    for _, c in ipairs(choices) do if c[1] == "name:Hyjal Summit" then found = c[2] == "Hyjal Summit (not open yet)" end end
    T.True(found, "the Rules picker offers a pending raid by name")
    local known = { [2981] = { name = "Hyjal Summit", kind = "raid" } }
    T.Eq(UI.KeyLabel("name:hyjal summit", known), "Hyjal Summit (2981)", "a pending key of a now listed raid reads as it")
    choices = ns.UIRules.KeyChoices({ rules = { ["name:Hyjal Summit"] = {} } }, known, {})
    local keys = {}
    for _, c in ipairs(choices) do keys[#keys + 1] = c[1] end
    T.Eq(table.concat(keys, ","), "here,open,i:2981", "the picker offers the id, not a stale pending entry")
    T.Eq(ns.Comms.SharedKey("name:Hyjal Summit"), false, "a pending set never travels over addon chat")
    local off = UI.FooterText({ enabled = false, key = "i:189", names = NAMES, rules = 1, lead = "Raid Lead: Ann" })
    T.True(off:find("Off", 1, true) and off:find("1 rule", 1, true) and off:find("Ann", 1, true), "all of it when off")
    T.Eq(UI.FooterText({ key = "open" }):find("Off", 1, true), nil, "no Off when on")
    T.True(UI.FooterText({ enabled = false, badHex = "|cffabcdef" }):find("|cffabcdefOff|r", 1, true),
        "Off in the colour handed in")
end)

T.Case("UI.AddTab: a tab without a key, label or build is refused before it is kept", function()
    T.Eq((UI.AddTab(nil, "X", function() end)), false, "no key")
    T.Eq((UI.AddTab("x", "", function() end)), false, "no label")
    T.Eq((UI.AddTab("x", "X", nil)), false, "no build")
end)

--------------------------------------------------------------------------------
-- UI_Roles
--------------------------------------------------------------------------------

T.Case("UIRoles.PlanChoices: default, here, then raids; a dungeon only with a plan of its own", function()
    local names = {
        [189] = { name = "Scarlet Monastery", kind = "party" },
        [36] = { name = "Deadmines", kind = "party" },
        [2981] = { name = "Hyjal Summit", kind = "raid" },
        [249] = { name = "Onyxia's Lair", kind = "raid" },
    }
    local db = { plans = { default = {}, ["i:36"] = {} },
        rules = { ["legacy:Karazhan"] = {}, ["i:777"] = {}, ["i:189"] = {} } }
    local choices = UIRoles.PlanChoices(db, "i:2981", names)
    T.Eq(choices[1][1], "default", "default first")
    T.Eq(choices[2][1], "i:2981", "a raid I am in second")
    local seen = {}
    for _, c in ipairs(choices) do
        T.True(not seen[c[1]], c[1] .. " once")
        seen[c[1]] = true
    end
    T.True(seen["i:249"], "every known raid")
    T.True(seen["i:36"], "a dungeon that already has a plan of its own is kept")
    T.True(not seen["i:189"], "a dungeon with only rules is not offered")
    T.True(not seen["i:777"], "an unknown instance with only rules is not offered")
    T.True(not seen["legacy:Karazhan"], "Anniversary leftovers have no plan to pick")
    local inDungeon = UIRoles.PlanChoices(db, "i:189", names)
    local offered = {}
    for _, c in ipairs(inDungeon) do offered[c[1]] = true end
    T.True(not offered["i:189"] and offered["i:2981"], "in a dungeon, the dungeon is not offered; the raids are")
    T.Eq(UIRoles.PlanChoices(db, "open", names)[2][1] ~= "open", true, "the open world is not a plan")
    T.Eq(UIRoles.Offered(inDungeon, "i:189"), "default", "a dungeon no longer offered shows the default plan")
    T.Eq(UIRoles.Offered(inDungeon, "i:2981"), "i:2981", "an offered raid is kept")
end)

T.Case("UIRoles.JobChoices: no Never mark and no hidden job for a seat", function()
    local seen = {}
    for _, c in ipairs(UIRoles.JobChoices()) do seen[c[1]] = true end
    T.True(seen.KILL and seen.SHEEP and seen.BANISH, "the usual jobs")
    T.True(not seen.IGNORE, "Never mark is a rule's answer, not a seat's")
    T.True(not seen.REPENTANCE, "a hidden job is not offered")
end)

T.Case("UIRoles.SetJob: a seat moving job goes last there, both jobs renumbered, plan still valid", function()
    local plan = DefaultPlan()
    T.True(UIRoles.SetJob(plan, 2, "SHEEP"), "Circle becomes a Sheep seat")
    T.Eq(plan[2].intent .. plan[2].ordinal, "SHEEP3", "last of the Sheep seats")
    T.Eq(plan[8].ordinal .. plan[7].ordinal .. plan[6].ordinal, "123", "Kill seats unchanged")
    T.True(Seats.Validate(plan), "no two seats share a number")
    T.Eq(UIRoles.SetJob(plan, 8, "IGNORE"), false, "a seat cannot be Never mark")
    T.True(UIRoles.SetJob(plan, 6, "KILL"), "the same job is a no-op")
    T.Eq(plan[6].ordinal, 3, "and keeps its number")
end)

T.Case("UIRoles.MoveSeat: swaps within a job, nothing at the ends", function()
    local plan = DefaultPlan()
    T.True(UIRoles.MoveSeat(plan, 7, -1), "Cross moves up")
    T.Eq(plan[7].ordinal .. plan[8].ordinal, "12", "Cross is Kill 1, Skull Kill 2")
    T.Eq(UIRoles.MoveSeat(plan, 7, -1), false, "Kill 1 cannot go higher")
    T.Eq(UIRoles.MoveSeat(plan, 2, 1), false, "Kill 4 cannot go lower")
    T.Eq(UIRoles.MoveSeat(plan, 5, 1) and plan[5].ordinal, 2, "Moon moves to Sheep 2")
    T.True(Seats.Validate(plan), "still valid")
end)

T.Case("UIRoles.SetPin and SetReserved: trimmed, empty clears, a seat with no job becomes Kill", function()
    local plan = DefaultPlan()
    T.Eq(UIRoles.SetPin(plan, 5, "  Ann Example "), "Ann Example", "trimmed")
    T.Eq(UIRoles.SetPin(plan, 5, "   "), nil, "empty clears")
    T.Eq(plan[5].pin, nil, "and it is gone")
    plan[3] = nil
    UIRoles.SetReserved(plan, 3, true)
    T.Eq(plan[3].intent .. tostring(plan[3].reserved), "KILLtrue", "an empty seat becomes Kill, kept")
    UIRoles.SetReserved(plan, 3, false)
    T.Eq(plan[3].reserved, nil, "unticked is nil, not false")
    T.True(Seats.Validate(plan), "still valid")
end)

T.Case("UIRoles.OwnerText: every owner and pin state has its words and colour", function()
    local function Text(record) return table.concat({ UIRoles.OwnerText(record) }, "|") end
    T.Eq(Text(nil), "no job|textDim", "no seat")
    T.Eq(Text({ owner = true }):match("|(%a+)$"), "textDim", "a kill seat is anyone's, grey as on Assignments")
    T.Eq(Text({ owner = "Ann", pin = "Ann", pinState = "held" }), "Ann (pinned)|good", "pin held")
    T.Eq(Text({ owner = "Bob", pin = "Ann", pinState = "offline" }), "Bob; Ann is offline|warn", "pin offline, Bob has it")
    T.Eq(Text({ owner = false, pin = "Ann", pinState = "wrong class" }), "nobody: Ann cannot do this job|bad",
        "pin wrong class, nobody else")
    T.Eq(Text({ owner = false }), "nobody in the group can do this|bad", "nobody")
    T.Eq(Text({ owner = "Cy" }), "Cy|good", "by name")
end)

--------------------------------------------------------------------------------
-- UI_Rules
--------------------------------------------------------------------------------

local function Set(list)
    local set = {}
    for i, name in ipairs(list) do
        local rule = Rules.New({ name = name, rank = i * 10 })
        set[Rules.Key(rule)] = rule
    end
    return set
end

local function Order(set)
    local out = {}
    for i, rule in ipairs((Rules.Ranked(set))) do out[i] = rule.name or tostring(rule.npcID) end
    return table.concat(out, ",")
end

T.Case("UIRules.KeyChoices: where I am, the open world, raids by name, Anniversary leftovers last; no dungeon", function()
    local names = {
        [36] = { name = "Deadmines", kind = "party" }, [2921] = { name = "Unknown Place", kind = "unknown" },
        [249] = { name = "Onyxia's Lair", kind = "raid" }, [3052] = { name = "Barrow Deeps", kind = "raid" },
    }
    local choices = UIRules.KeyChoices({ rules = { ["legacy:Karazhan"] = {}, ["i:36"] = {} } }, names, {})
    T.Eq(Keys(choices), "here,open,i:3052,i:249,legacy:Karazhan", "raids by name; not a dungeon, even one with rules")
    choices = UIRules.KeyChoices({ rules = { ["legacy:Karazhan"] = {} } }, names,
        { { name = "Hyjal Summit", kind = "raid" }, { name = "Some Dungeon", kind = "party" } })
    T.Eq(Keys(choices), "here,open,i:3052,i:249,name:Hyjal Summit,legacy:Karazhan", "not open yet after the open ones")
end)

T.Case("UIRules.Apply: a mark of its own and a job replace each other", function()
    local set = Set({ "A" })
    UIRules.Apply(set, { ["n:A"] = true }, "intent", "IGNORE")
    UIRules.Apply(set, { ["n:A"] = true }, "icon", 5)
    T.Eq(set["n:A"].icon, 5, "marked"); T.Eq(set["n:A"].intent, "KILL", "no longer never marked")
    T.Eq(select(2, UIRules.Apply(set, { ["n:A"] = true }, "icon", 9)), 1, "no ninth mark")
    UIRules.Apply(set, { ["n:A"] = true }, "maxCount", 2)
    T.Eq(set["n:A"].icon, 5, "another change keeps it")
    UIRules.Apply(set, { ["n:A"] = true }, "intent", "SHEEP")
    T.Eq(set["n:A"].icon, nil, "a job ends it"); T.Eq(set["n:A"].intent, "SHEEP", "and is taken")
end)

T.Case("UIRules.Sort: a boss heads its fight, blanks last both ways", function()
    local function Rows()
        return {
            { name = "Ghoul", creature = "Undead" }, { name = "Fungus", fight = "Ancient of Decay", add = true },
            { name = "Ancient of Decay", boss = true, creature = "Elemental" },
            { name = "Wisp", likely = true }, { name = "Lady Starsong", boss = true, fight = "Council of Thorns" },
        }
    end
    local function Names(rows)
        local out = {}
        for i, row in ipairs(rows) do out[i] = row.name end
        return table.concat(out, ",")
    end
    T.Eq(Names(UIRules.Sort(Rows(), "where", true)), "Ancient of Decay,Fungus,Lady Starsong,Ghoul,Wisp", "by fight")
    T.Eq(Names(UIRules.Sort(Rows(), "where", false)), "Lady Starsong,Ancient of Decay,Fungus,Ghoul,Wisp", "Z to A")
    T.Eq(Names(UIRules.Sort(Rows(), "boss", true)), "Ancient of Decay,Lady Starsong,Fungus,Ghoul,Wisp", "by kind")
    T.Eq(Names(UIRules.Sort(Rows(), "mob", false)), "Wisp,Lady Starsong,Ghoul,Fungus,Ancient of Decay", "by name")
    T.Eq(Names(UIRules.Sort(Rows(), "creature", true)), "Ancient of Decay,Ghoul,Lady Starsong,Fungus,Wisp", "by type")
end)

T.Case("UIRules.Items: rank order, yours apart from the group's", function()
    local mine = Set({ "A", "B" })
    local merged = Copy(mine)
    local theirs = Rules.New({ name = "C", rank = 15 })
    merged["n:C"] = theirs
    local items = UIRules.Items(merged, mine, { ["n:C"] = "Ann Example" })
    T.Eq(Keys(items, "key"), "n:A,n:C,n:B", "by rank")
    T.Eq(tostring(items[2].mine) .. items[2].from, "falseAnn Example", "the group's rule names its owner")
    T.Eq(items[1].from, nil, "yours has no from")
    T.Eq(items[3].pos, 3, "position, not rank")
end)

T.Case("UIRules.Add: by name or npc id, last in the order, duplicates and bad names refused", function()
    local set = Set({ "Scarlet Monk" })
    local key = UIRules.Add(set, "Scarlet Sorcerer", "SHEEP")
    T.Eq(key, "n:Scarlet Sorcerer", "added by name")
    T.Eq(set[key].rank .. set[key].intent, "20SHEEP", "last, with its job")
    T.Eq(UIRules.Add(set, "4294"), "id:4294", "an npc id")
    local none, why = UIRules.Add(set, "scarlet monk")
    T.Eq(none, nil, "the same mob in another case is refused")
    T.True(why:find("already", 1, true), "saying so")
    T.Eq((UIRules.Add(set, "Bad;Name")), nil, "a name a macro cannot hold is refused")
    T.Eq((UIRules.Add(set, "   ")), nil, "nothing typed is refused")
end)

local FIND_MOBS = {
    [3065] = {
        [261306] = { name = "Faldrim Anvilmar", boss = true },
        [261316] = { name = "Magmatus", boss = true },
        [263438] = { name = "Dark Iron Summoner" },
        [263396] = { name = "Dark Iron Looter" },
    },
    [2998] = {
        [260803] = { name = "Highland Spider" },
    },
}

T.Case("UIRules.KnownMobs: an instance's own mobs bosses first; elsewhere every instance's", function()
    T.Eq(Keys(UIRules.KnownMobs("i:3065", FIND_MOBS, {}), "name"),
        "Faldrim Anvilmar,Magmatus,Dark Iron Looter,Dark Iron Summoner", "one instance")
    local all = UIRules.KnownMobs("open", FIND_MOBS, {})
    T.Eq(#all, 5, "the open world searches every instance")
    T.Eq(all[1].name .. all[1].instance, "Dark Iron Looter3065", "by name, with the instance")
    T.Eq(#UIRules.KnownMobs("i:1", FIND_MOBS, {}), 0, "an instance with no data")
    T.True(#UIRules.KnownMobs("i:3065") > 0, "the shipped data has Hall of Thanes")
end)

local FIND_LIKELY = {
    [3065] = { [263394] = "Bethra'zel", [263426] = "Mazzogore the Weak", [263438] = "Dark Iron Summoner" },
    [2998] = { [260807] = "Highland Creeper" },
}

T.Case("UIRules.KnownMobs: likely mobs come after the known ones, marked", function()
    local here = UIRules.KnownMobs("i:3065", FIND_MOBS, FIND_LIKELY)
    T.Eq(Keys(here, "name"),
        "Faldrim Anvilmar,Magmatus,Dark Iron Looter,Dark Iron Summoner,Bethra'zel,Mazzogore the Weak",
        "known first, then likely by name; a known id is not offered twice")
    T.Eq(here[4].likely, nil, "a known mob is not likely")
    T.Eq(here[5].likely, true, "a likely one says so")
    local all = UIRules.KnownMobs("open", FIND_MOBS, FIND_LIKELY)
    T.Eq(#all, 8, "every instance's, likely included")
    T.Eq(all[6].name .. all[6].instance, "Bethra'zel3065", "likely last, by name, with the instance")
    T.Eq(all[8].name .. all[8].instance, "Mazzogore the Weak3065", "the last likely one")
    local rows = UIRules.Search(here, "mazz")
    T.Eq(rows[1].likely, true, "Search keeps the mark")
    T.Eq(#UIRules.KnownMobs("i:2999"), #ns.Mobs.ForInstance(2999) + #ns.Mobs.Likely(2999),
        "the shipped data: known mobs plus likely ones")
end)

T.Case("UIRules.OnePerName: copies of a name are one row, a boss first, types and fights joined", function()
    local own = { [7] = {
        [1] = { name = "Sentinel", creature = "Humanoid" },
        [2] = { name = "Sentinel", creature = "Humanoid", fight = "The Wild King" },
        [3] = { name = "Druid", creature = "Humanoid", fight = "The Wild King" },
        [4] = { name = "Druid", creature = "Beast", fight = "The Wild King" },
        [5] = { name = "Kathris", fight = "Kathris the Haunted" },
        [6] = { name = "Kathris", boss = true, creature = "Undead", fight = "Kathris the Haunted" },
    } }
    local rows = UIRules.KnownMobs("i:7", own, {})
    T.Eq(Keys(rows, "name"), "Kathris,Druid,Sentinel", "three rows of six npcs")
    T.Eq(rows[1].boss, true, "the boss copy leads")
    T.Eq(rows[1].id, 6, "with its npc id")
    T.Eq(rows[1].add, nil, "a boss is no add")
    T.Eq(rows[2].creature, "Humanoid, Beast", "both forms' types")
    T.Eq(rows[2].add, true, "only in a fight: an add")
    T.Eq(rows[3].add, nil, "also met outside it: not only an add")
    T.Eq(rows[3].fight, "The Wild King", "the fight still shows")
    T.Eq(own[7][3].creature, "Humanoid", "the data is not touched")
    T.Eq(#UIRules.KnownMobs("open", { [7] = own[7], [8] = own[7] }, {}), 6, "per instance when searching all")
end)

T.Case("UIRules.Search and Pick: a fight's name finds its members, Enter takes the exact name", function()
    local hyjal = UIRules.KnownMobs("i:2981")
    T.Eq(Keys(UIRules.Search(hyjal, "council"), "name"),
        "Baelin Ashleaf,Elder Sendariel,Lady Starsong,Mave Whisperwind,Treant", "the Council of Thorns")
    T.Eq(UIRules.Search(hyjal, "wild king")[1].name, "Valdrus Blackthorne", "the Wild King by his fight")
    local rows = UIRules.Search(hyjal, "Huntress")
    T.True(#rows > 1, "several huntresses")
    T.Eq(UIRules.Pick(rows, " huntress ").name, "Huntress", "the exact one")
    T.Eq(UIRules.Pick(rows, "huntr"), nil, "part of several is no pick")
    T.Eq(UIRules.Pick({ rows[2] }, "x"), rows[2], "a single match")
    T.Eq(UIRules.Pick({}, "x"), nil, "none")
end)

T.Case("UIRules.Search: any part of the name in any case, rows already listed say so", function()
    local mobs = UIRules.KnownMobs("i:3065", FIND_MOBS, {})
    T.Eq(Keys(UIRules.Search(mobs, "dark iron"), "name"), "Dark Iron Looter,Dark Iron Summoner", "substring")
    T.Eq(#UIRules.Search(mobs, ""), 4, "nothing typed lists all")
    T.Eq(#UIRules.Search(mobs, "  MAG "), 1, "case and spaces ignored")
    T.Eq(#UIRules.Search(mobs, "%a"), 0, "plain text, not a pattern")
    local set = Set({ "Magmatus" })
    local rows = UIRules.Search(mobs, "", set)
    local added = {}
    for _, row in ipairs(rows) do if row.added then added[#added + 1] = row.name end end
    T.Eq(table.concat(added, ","), "Magmatus", "the listed one is marked")
end)

T.Case("UIRules.AddMob: by name and npc id, last, with the job; a second time refused", function()
    local set = Set({ "Faldrim Anvilmar" })
    local key = UIRules.AddMob(set, { id = 263438, name = "Dark Iron Summoner" }, "SHEEP")
    T.Eq(key, "n:Dark Iron Summoner", "keyed by name")
    T.Eq(set[key].npcID .. set[key].intent .. set[key].rank, "263438SHEEP20", "npc id, job, last")
    local none, why = UIRules.AddMob(set, { id = 263438, name = "Dark Iron Summoner" })
    T.Eq(none, nil, "already listed")
    T.True(why:find("already", 1, true), "saying so")
end)

T.Case("UIRules.Move: chosen rules move together one place, ranks renumbered", function()
    local set = Set({ "A", "B", "C", "D" })
    T.True(UIRules.Move(set, { ["n:C"] = true, ["n:D"] = true }, -1), "C and D up")
    T.Eq(Order(set), "A,C,D,B", "together, order kept")
    T.Eq(set["n:B"].rank, 40, "renumbered in tens")
    T.Eq(UIRules.Move(set, { ["n:A"] = true }, -1), false, "the top cannot go higher")
    T.True(UIRules.Move(set, { ["n:A"] = true, ["n:C"] = true }, 1), "A and C down")
    T.Eq(Order(set), "D,A,C,B", "each one place, the block keeps its order")
end)

T.Case("UIRules.Apply: job, fallback and max count for many; an invalid change is refused", function()
    local set = Set({ "A", "B" })
    local all = { ["n:A"] = true, ["n:B"] = true }
    T.Eq((UIRules.Apply(set, all, "intent", "SHEEP")), 2, "both to Sheep")
    T.Eq((UIRules.Apply(set, all, "fallback", "KILL")), 2, "else Kill")
    T.Eq(set["n:A"].fallback, "KILL", "set")
    local changed, refused = UIRules.Apply(set, all, "fallback", "SHEEP")
    T.Eq(changed .. "/" .. refused, "2/0", "a fallback equal to the job is dropped by Rules.New, not refused")
    T.Eq(set["n:A"].fallback, nil, "so it reads as none")
    T.Eq((UIRules.Apply(set, all, "maxCount", 2)), 2, "max two")
    changed, refused = UIRules.Apply(set, all, "maxCount", 0)
    T.Eq(changed .. "/" .. refused, "0/2", "zero is refused")
    T.Eq(set["n:B"].maxCount, 2, "and left as it was")
    UIRules.Apply(set, all, "maxCount", nil)
    T.Eq(set["n:B"].maxCount, nil, "nil clears it")
    UIRules.Apply(set, all, "fallback", "KILL")
    UIRules.Apply(set, all, "fallback", "none")
    T.Eq(set["n:B"].fallback, nil, "none clears the fallback")
end)

T.Case("UIRules.Delete: gone, and the rest renumbered", function()
    local set = Set({ "A", "B", "C" })
    T.Eq(UIRules.Delete(set, { ["n:B"] = true, ["n:Z"] = true }), 1, "one deleted, a missing key ignored")
    T.Eq(set["n:C"].rank, 20, "C moves up to 20")
end)

T.Case("UIRules.Paste: the pasted order goes on top, matches updated, the rest follow", function()
    local set = Set({ "A", "B", "C" })
    local rules = Rules.ParseBulk("C = sheep\nNew\na")
    local added, updated = UIRules.Paste(set, rules)
    T.Eq(added .. "/" .. updated, "1/2", "New added, C and A updated")
    T.Eq(Order(set), "C,New,A,B", "pasted order, then B")
    T.Eq(set["n:C"].intent, "SHEEP", "C took the pasted job")
    T.Eq(set["n:B"].rank, 40, "renumbered")
end)

T.Case("UIRules.Import: a loaded file updates matches and adds the rest, deleting nothing", function()
    local byKey = { ["i:36"] = Set({ "A", "B" }) }
    local loaded = assert(Rules.FromJSON(assert(Rules.ToJSON({
        ["i:36"] = { ["n:A"] = Rules.New({ name = "A", intent = "SHEEP", rank = 10 }),
                     ["n:N"] = Rules.New({ name = "N", rank = 20 }) },
        ["i:189"] = { ["n:Q"] = Rules.New({ name = "Q", rank = 10 }) },
    }))))
    local zones, added, updated = UIRules.Import(byKey, loaded)
    T.Eq(zones .. "/" .. added .. "/" .. updated, "2/2/1", "two instances, N and Q added, A updated")
    T.Eq(byKey["i:36"]["n:A"].intent, "SHEEP", "A took the file's job")
    T.True(byKey["i:36"]["n:B"] ~= nil, "B, not in the file, is kept")
end)

T.Case("UIRules.MoveLegacy: an Anniversary zone moves under an instance; rules already there win", function()
    local byKey = {
        ["legacy:Karazhan"] = Set({ "A", "B" }),
        ["i:36"] = { ["n:A"] = Rules.New({ name = "A", intent = "SHEEP", rank = 10 }) },
    }
    T.Eq(UIRules.MoveLegacy(byKey, "legacy:Karazhan", "i:36"), 1, "B came across")
    T.Eq(byKey["legacy:Karazhan"], nil, "the leftover is gone")
    T.Eq(byKey["i:36"]["n:A"].intent, "SHEEP", "the rule already there won")
    T.Eq((UIRules.MoveLegacy(byKey, "i:36", "i:189")), nil, "only legacy keys move")
    byKey["legacy:X"] = Set({ "Z" })
    T.Eq((UIRules.MoveLegacy(byKey, "legacy:X", "open")), nil, "not into the open world")
end)

T.Case("UIRules.NpcFromGuid: creatures only", function()
    T.Eq(UIRules.NpcFromGuid("Creature-0-4372-189-12-4294-0000ABCDEF"), 4294, "a creature")
    T.Eq(UIRules.NpcFromGuid("Vehicle-0-4372-189-12-1234-0000ABCDEF"), 1234, "a vehicle")
    T.Eq(UIRules.NpcFromGuid("Player-4372-0ABCDEF1"), nil, "a player")
    T.Eq(UIRules.NpcFromGuid("Pet-0-4372-189-12-416-0100ABCDEF"), nil, "a pet")
    T.Eq(UIRules.NpcFromGuid(nil), nil, "nothing")
end)

T.Case("UIRules.Note: counts, the group's share, the choice, and the leftover warning", function()
    local items = { { mine = true }, { mine = false }, { mine = true } }
    local note = UIRules.Note({ label = "X", items = items, selected = 2 })
    T.True(note:find("3 rules", 1, true) and note:find("1 from the group", 1, true) and note:find("2 chosen", 1, true),
        "all three counts")
    local short, shortRole = UIRules.Note({ label = "X", items = { { mine = true }, { mine = true, why = "no icon left" } } })
    T.True(short:find("1 gets no mark", 1, true) ~= nil, "a rule with no icon is said out loud")
    T.Eq(shortRole, "warn", "in amber")
    T.True(UIRules.Note({ label = "Deadmines", items = {} }):find("No rules for Deadmines", 1, true), "empty")
    local legacy, role = UIRules.Note({ legacy = true })
    T.True(legacy:find("Move here", 1, true), "a leftover says how to move it")
    T.Eq(role, "warn", "in the theme's amber, not a colour code")
    T.Eq(legacy:find("|c", 1, true), nil, "no literal colour in the text")
end)

--------------------------------------------------------------------------------
-- UI_Assignments
--------------------------------------------------------------------------------

T.Case("UIAssignments.IconText: an inline icon for 1 to 8 only", function()
    local skull = UIA.IconText(8, 14)
    T.True(skull:find("UI-RaidTargetingIcons", 1, true), "the kit's icon sheet")
    T.True(skull:find(":192:256:64:128|t", 1, true), "skull is the last cell of the second row")
    T.Eq(UIA.IconText(9), "", "nine is nothing")
    T.Eq(UIA.IconText(nil), "", "nil is nothing")
end)

T.Case("UIAssignments.Preview: rules and seats give the plan a press would mark, blind", function()
    local set = {
        ["n:Monk"] = Rules.New({ name = "Monk", rank = 10 }),
        ["n:Sorcerer"] = Rules.New({ name = "Sorcerer", intent = "SHEEP", rank = 20 }),
        ["id:99"] = Rules.New({ npcID = 99, rank = 30 }),
    }
    local members = { { name = "Mage", class = "MAGE" }, { name = "Lock", class = "WARLOCK" } }
    local steps, alloc = UIA.Preview(DefaultPlan(), set, members)
    T.Eq(#steps, 2, "two names; the id-only rule cannot be targeted")
    T.Eq(steps[1].iconName .. ":" .. steps[1].name, "Skull:Monk", "Skull first")
    T.Eq(steps[2].owner, "Mage", "the sheep seat's owner")
    T.Eq(#alloc.skipped, 1, "the id-only rule is reported")
    local none = UIA.Preview(DefaultPlan(), set, {})
    T.Eq(#none, 1, "no mage: the sheep rule has no seat (no fallback)")
end)

T.Case("UIAssignments.Source: lane B first, then someone else's published plan, then the preview", function()
    local preview = { { icon = 8 } }
    local _, _, role = UIA.Source({ preview = preview })
    T.Eq(role, "warn", "the preview is amber")
    local steps, text = UIA.Source({ preview = preview, unmet = 2 })
    T.Eq(steps, preview, "preview steps")
    T.True(text:find("2 crowd control rules", 1, true), "unmet counted")
    local pub = { from = "Ann", at = 100, steps = { { icon = 7 } } }
    steps, text = UIA.Source({ preview = preview, published = pub, me = "Bob", now = 220 })
    T.Eq(steps, pub.steps, "the Raid Lead's plan")
    T.True(text:find("Ann, 2m ago", 1, true), "who and how long ago")
    T.Eq(select(4, UIA.Source({ published = pub, me = "Bob", now = 220 })), 100, "the send time, for the tooltip")
    steps = UIA.Source({ preview = preview, published = pub, me = "Ann" })
    T.Eq(steps, preview, "my own published plan is not shown back to me")
    local provided = { { icon = 1 } }
    steps = UIA.Source({ provided = provided, published = pub, me = "Bob", preview = preview })
    T.Eq(steps, provided, "lane B's provider wins")
end)

T.Case("UIAssignments.Rows: seat, mob and holder with their colours", function()
    local rows = UIA.Rows({
        { icon = 8, seatLabel = "Kill 1", name = "Monk", owner = true },
        { icon = 5, seatLabel = "Sheep 1", name = "Sorcerer", owner = "Mage" },
        { icon = 1, seatLabel = "Sheep 2", name = "Adept", owner = false },
        { icon = 4, name = "Guard", borrowed = true },
    })
    T.Eq(rows[1].iconName .. "|" .. rows[1].who .. "|" .. rows[1].whoRole, "Skull|anyone|textDim", "kill")
    T.Eq(rows[2].who .. "|" .. rows[2].whoRole, "Mage|good", "owner")
    T.Eq(rows[3].whoRole, "bad", "nobody can")
    T.Eq(rows[4].seat .. "|" .. rows[4].seatRole, "lent: Kill|warn", "a lent icon")
end)

--------------------------------------------------------------------------------
-- UI_Settings
--------------------------------------------------------------------------------

T.Case("UISettings.DeathsSummary: each kind and the chat cue in a line", function()
    local db = { deaths = {
        tank = { on = true, trash = true, override = "auto" },
        healer = { on = false, override = "auto" },
    }, settings = { cue = { enabled = true, word = "", sound = "" } } }
    local line = UIS.DeathsSummary(db)
    T.True(line:find("Tank deaths on, bosses and trash", 1, true), "tank")
    T.True(line:find("Healer deaths off", 1, true), "healer")
    T.True(line:find("no word or sound", 1, true), "a cue switched on with nothing set says so")
    db.deaths.healer.override = "on"
    T.True(UIS.DeathsSummary(db):find("Healer deaths on everywhere", 1, true), "override")
end)

T.Case("UISettings.WhyState and WhyLines: what this tab knows, lane B's extra, colours by level", function()
    local state = UIS.WhyState({
        enabled = true, ruleCount = 3,
        roster = { kind = "raid", canMark = false },
        conflicts = { { addon = "Quickdraw", topic = ns.Conflicts.TOPIC_ICONS }, { addon = "X", topic = "combat logging" } },
        extra = { blind = true },
    })
    T.Eq(tostring(state.inGroup) .. tostring(state.inRaid) .. tostring(state.canMark), "truetruefalse", "group")
    T.Eq(#state.conflicts .. state.conflicts[1], "1Quickdraw", "only marker addons count")
    T.Eq(state.blind, true, "lane B's field kept")
    local lines = UIS.WhyLines(ns.DebugWhy.WhyNot(state))
    T.Eq(lines[1][2], "bad", "no rights blocks: red")
    T.Eq(UIS.WhyLines({})[1][2], "good", "nothing in the way: green")
    T.Eq(UIS.WhyState({}).inGroup, nil, "no roster: not known, not solo")
end)

T.Case("UISettings.ConflictLines and ListedText", function()
    T.Eq(UIS.ConflictLines({ "a", "b" })[2][2], "warn", "findings amber")
    T.Eq(UIS.ConflictLines({})[1][2], "good", "none green")
    T.True(UIS.ListedText({ instances = {} }, NAMES):find("nothing is logged", 1, true), "nothing listed")
    T.True(UIS.ListedText({ enabled = true, raids = true, instances = {} }, NAMES):find("Raids are logged", 1, true),
        "nothing listed, raids on")
    T.True(UIS.ListedText({ enabled = false, raids = true, instances = {} }, NAMES):find("nothing is logged", 1, true),
        "the switch off: nothing is logged, raids or not")
    T.True(UIS.ListedText({ enabled = true, every = true, raids = false, instances = {} }, NAMES)
        :find("Every dungeon and raid", 1, true), "nothing listed, every on")
    T.Eq(UIS.ListedText({ instances = { ["i:189"] = true, ["i:36"] = true } }, NAMES),
        "Listed: Deadmines (36), Scarlet Monastery (189).", "both, by name")
end)

--------------------------------------------------------------------------------
-- Launcher
--------------------------------------------------------------------------------

T.Case("Launcher.MenuItems: every entry reaches its action; ticks follow the state", function()
    local did = {}
    local items = Launcher.MenuItems({
        enabled = false, minimap = true,
        act = {
            open = function(key) did[#did + 1] = "open:" .. key end,
            check = function() did[#did + 1] = "check" end,
            me = function() did[#did + 1] = "me" end,
            float = function() did[#did + 1] = "float" end,
            toggleEnabled = function() did[#did + 1] = "toggle" end,
            minimap = function(on) did[#did + 1] = "minimap:" .. tostring(on) end,
        },
    })
    for _, item in ipairs(items) do
        if item.onClick then item.onClick() end
    end
    T.Eq(table.concat(did, ","), "open:assign,open:roles,open:rules,check,me,open:settings,float,toggle,minimap:false",
        "each entry once, in order")
    local ticks = {}
    for _, item in ipairs(items) do
        if item.checked then ticks[#ticks + 1] = tostring(item.checked()) end
    end
    T.Eq(table.concat(ticks, ","), "false,true", "off shows unticked, the button shown ticked")
end)

--------------------------------------------------------------------------------
-- The Roster tab's pure half
--------------------------------------------------------------------------------

local UIRoster = ns.UIRoster
local Roster = ns.Roster

T.Case("UI.SortTabs: the Loot tab sits after the raid check, before Deaths", function()
    local sorted = UI.SortTabs({ { key = "deaths", seq = 1 }, { key = "loot", seq = 2 }, { key = "check", seq = 3 } })
    T.Eq(Keys(sorted, "key"), "check,loot,deaths", "raid check, loot, deaths")
end)

T.Case("UILoot: item labels, slot text and status words", function()
    local UILoot = ns.UILoot
    local text, role = UILoot.ItemText(5, { n = "Rockslicer", q = 3 })
    T.Eq(text, "Rockslicer", "a named item")
    T.Eq(role, "text", "names are plain text: the status colours keep their meaning")
    T.Eq(select(2, UILoot.ItemText(6, { n = "Grey Thing", q = 0 })), "textDim", "a poor item reads dim")
    T.Eq((UILoot.ItemText(280450, { v = "hidden" })), "Hidden item 280450", "a hidden item with no name")
    T.Eq((UILoot.ItemText(16900, { n = "Stormrage Cover", v = "hidden" })), "Stormrage Cover (not shown on Forever yet)",
        "a hidden classic item keeps its name and says so")
    T.Eq(UILoot.SlotText({ s = "2h", t = "axe" }), "Two-hand, axe", "slot and type")
    T.Eq(UILoot.SlotText({ s = "finger" }), "Finger", "a slot alone")
    T.Eq(UILoot.SlotText({}), "Unknown", "nothing known")
    T.Eq(UILoot.STATUS.removed[2], "bad", "removed reads as bad")
end)

T.Case("UILoot: quality colours, drop chance text and the hover detail lines", function()
    local UILoot = ns.UILoot
    local theme = { colors = { qualityEpic = { r = 1, g = 0, b = 1 }, qualityRare = { r = 0, g = 0, b = 1 } } }
    T.Eq((UILoot.QualityName(1, { n = "Eventide Blade", q = 4 }, theme)), "|cffff00ffEventide Blade|r",
        "an epic in the theme's epic colour")
    T.Eq((UILoot.QualityName(2, { n = "Cloak", q = 3 }, theme)), "|cff0000ffCloak|r", "a rare in its rare colour")
    T.Eq((UILoot.QualityName(7, { n = "Belt", q = 2 }, theme)), "Belt", "a theme without the role: plain")
    T.True((UILoot.QualityName(8, { n = "Ring", q = 4 })):find("^|cff") ~= nil, "the current theme has the roles")
    T.Eq((UILoot.QualityName(3, { n = "Plain", q = 1 })), "Plain", "a common item stays theme text")
    T.Eq(select(2, UILoot.QualityName(4, { n = "Grey", q = 0 })), "textDim", "a poor one stays dim")
    T.Eq((UILoot.QualityName(5, { v = "hidden", q = 4 })), "Hidden item 5", "no name, no colour")
    T.Eq(UILoot.ChanceText(14.29), "14.29%", "two places as given")
    T.Eq(UILoot.ChanceText(5.5), "5.5%", "no trailing zero")
    T.Eq(UILoot.ChanceText(20), "20%", "a whole percent")
    T.Eq(UILoot.ChanceText(100), "100%", "a hundred keeps its zeros")
    T.Eq(UILoot.ChanceText(nil), "", "blank when not known")
    T.Eq(UILoot.SourceText("wowhead-1220"), "Wowhead's Forever tooltips: dropped by this boss (2026-12-20)",
        "the 12-20 raid research")
    T.Eq(UILoot.SourceText("wowhead-1213"), "Wowhead's Forever tooltips: dropped by this boss (2026-12-13)",
        "the 12-13 one, for the rows 12-20 kept from it")
    T.Eq(UILoot.SourceText("new-tag"), "new-tag", "an unknown tag as itself")
    local lines = UILoot.DetailLines({ bop = true, stats = { "50 Armor", "+9 Stamina" } })
    T.Eq(table.concat(lines, "; "), "Binds when picked up; 50 Armor; +9 Stamina", "binding, then stats")
    T.Eq(#UILoot.DetailLines({}), 0, "nothing known, no lines")
end)

T.Case("UI.SortTabs: the Roster tab sits after Rules", function()
    local sorted = UI.SortTabs({ { key = "check", seq = 1 }, { key = "roster", seq = 2 }, { key = "rules", seq = 3 } })
    T.Eq(Keys(sorted, "key"), "rules,roster,check", "rules, roster, raid check")
end)

T.Case("UIRoster.Import: only the sizes in the file, one ask for every roster in use", function()
    local mine = Roster.Empty()
    mine.lootMaster = "Mine Guy"
    local db = { rosters = { ["10"] = mine, ["40"] = mine } }
    local incoming = Roster.Empty()
    incoming.lootMaster = "New Guy"
    local asks = {}
    local now = UIRoster.Import(db, { ["20"] = incoming, ["10"] = incoming, ["40"] = incoming }, function(sizes, yes)
        asks[#asks + 1] = table.concat(sizes, ",")
    end)
    T.Eq(table.concat(now, ","), "20", "the empty 20 is replaced at once")
    T.Eq(db.rosters["20"].lootMaster, "New Guy", "with the file's")
    T.Eq(#asks, 1, "one question, never one per size")
    T.Eq(asks[1], "10,40", "naming both rosters in use")
    T.Eq(db.rosters["10"].lootMaster, "Mine Guy", "kept when declined")
    UIRoster.Import(db, { ["10"] = incoming }, function(sizes, yes) yes() end)
    T.Eq(db.rosters["10"].lootMaster, "New Guy", "replaced when accepted")
    T.Eq(db.rosters["40"].lootMaster, "Mine Guy", "a size not in the file is untouched")
end)

T.Case("UIRoster.AgeText: how long ago, in the largest whole unit", function()
    T.Eq(UIRoster.AgeText(100, 130), "just now", "seconds")
    T.Eq(UIRoster.AgeText(0, 300), "5 minutes ago", "minutes")
    T.Eq(UIRoster.AgeText(0, 3600), "1 hour ago", "one hour")
    T.Eq(UIRoster.AgeText(0, 86400 * 3), "3 days ago", "days")
    T.Eq(UIRoster.AgeText(nil, 5), "?", "no time")
end)

T.Case("UIRoster.FromFields: the loot dialog's fields reach the roster", function()
    local UIRoster = ns.UIRoster
    local r = UIRoster.FromFields({ threshold = "rare", enchanter = " Ench ", lootMode = "council",
        council = "Al, Bo", ranks = "1, 0, 1", groups = {} })
    T.Eq(r.enchanter, "Ench", "the enchanter, trimmed")
    T.Eq(r.lootMode, "council", "the loot mode")
    T.Eq(table.concat(r.council, ","), "Al,Bo", "the council names")
    T.Eq(table.concat(r.councilRanks, ","), "0,1", "ranks sorted, repeats dropped")
    T.Eq(UIRoster.FromFields({ enchanter = "", groups = {} }).enchanter, nil, "an empty enchanter is none")
    local bad, why = UIRoster.FromFields({ ranks = "officer", groups = {} })
    T.Eq(bad, nil, "a rank that is not a number")
    T.True(why:find("rank") ~= nil, "says so")
end)

T.Case("UIRoster.FromFields: commas split names, a name in two groups is refused", function()
    local groups = {}
    for g = 1, 8 do groups[g] = { "", "", "", "", "" } end
    groups[2][1] = "Two Guy"
    local r = UIRoster.FromFields({ masterLoot = false, threshold = "epic", assists = "A B, C D", tanks = "", groups = groups })
    T.True(r ~= nil, "a good roster")
    T.Eq(#r.assists, 2, "two assistants")
    T.Eq(r.lootMaster, nil, "master loot off")
    T.Eq(UIRoster.FromFields({ masterLoot = true }).lootMaster, ns.Roster.LEADER, "on: to the raid leader")
    T.Eq(r.groups[2][1], "Two Guy", "group 2")
    groups[5][3] = "two guy"
    local bad, why = UIRoster.FromFields({ groups = groups })
    T.Eq(bad, nil, "refused")
    T.True(why:find("Two Guy", 1, true), "naming the player")
end)

T.Case("UIRoster.DateText: a date with or without the client's date()", function()
    local saved = date
    date = nil
    T.Eq(UIRoster.DateText(0), "1970-01-01 00:00 UTC", "the epoch")
    T.Eq(UIRoster.DateText(1793322000), "2026-10-30 01:00 UTC", "a Forever raid night")
    date = saved
    T.Eq(UIRoster.DateText(nil), "?", "no time")
end)

T.Case("UIRoster.TeamText and FromFields: the team label, and the team kept through a save", function()
    T.Eq(UIRoster.TeamText(nil), "Team: none", "no roster")
    T.Eq(UIRoster.TeamText({}), "Team: none", "no team")
    T.Eq(UIRoster.TeamText({ teamId = 3, teamName = "Core A" }), "Team: Core A", "the name")
    T.Eq(UIRoster.TeamText({ teamId = 3 }), "Team: 3", "the id when the name is nil")
    local r = UIRoster.FromFields({ teamId = 3, teamName = "Core A", groups = {} })
    T.Eq(r.teamId, 3, "Save keeps the id")
    T.Eq(r.teamName, "Core A", "and the name")
    local db = { rosters = {} }
    local incoming = Roster.Check({ lootMaster = "A B", teamId = 5 })
    UIRoster.Import(db, { ["10"] = incoming }, function() end)
    T.Eq(db.rosters["10"].teamId, 5, "Import keeps the team")
end)

T.Case("UIRules.Grouped: rules under their fights, one list on request, only trash on request", function()
    local set = {}
    for i, name in ipairs({ "Bandalar, Summit Guardian", "Rotting Keeper", "Ancient of Decay" }) do
        local rule = ns.Rules.New({ name = name, intent = "KILL", rank = i * 10, from = "me" })
        set[ns.Rules.Key(rule)] = rule
    end
    local groups = ns.MarkButtons.Groups({ rules = set, plan = DefaultPlan() }, ns.Mobs.Sections(2981))
    local items = UIRules.Items(set, set)
    local function Show(view)
        local out = {}
        for i, row in ipairs(UIRules.Grouped(items, groups, view, "b3337")) do
            out[i] = row.header and ((row.current and "*" or "#") .. row.section.name) or row.rule.name
        end
        return table.concat(out, ",")
    end
    T.Eq(Show("fight"), "*Bandalar,Bandalar, Summit Guardian,#Trash before Ancient of Decay,Rotting Keeper,#Ancient of Decay,Ancient of Decay",
        "by fight")
    T.Eq(Show("trash"), "#Trash before Ancient of Decay,Rotting Keeper", "trash")
    T.Eq(Show("order"), "Bandalar, Summit Guardian,Rotting Keeper,Ancient of Decay", "one list")
    T.Eq(UIRules.Grouped(items, groups, "order")[3].icon, 8, "with the mark it has in its fight")
end)

T.Case("UIRules.Move: inside a fight a rule passes its neighbour there, whatever lies between", function()
    local set = {}
    for i, name in ipairs({ "A", "X", "B" }) do set["n:" .. name:lower()] = { name = name, intent = "KILL", rank = i * 10 } end
    T.True(UIRules.Move(set, { ["n:b"] = true }, -1, { "n:a", "n:b" }), "moved")
    T.True(set["n:b"].rank < set["n:x"].rank and set["n:x"].rank < set["n:a"].rank, "B and A changed places, X stayed")
end)

T.Case("UIRules.FoundGroups: a heading adds its fight, the maybes come last", function()
    local set = {}
    local rows = UIRules.Search(UIRules.KnownMobs("i:2981"), "", set)
    local out = UIRules.FoundGroups(rows, ns.Mobs.Sections(2981))
    T.True(out[1].header and out[1].name:find("^Trash before") ~= nil, "a heading first")
    local last
    for _, row in ipairs(out) do if row.header then last = row.name end end
    T.Eq(last, "Maybe here, not seen yet", "the maybes")
    T.Eq(UIRules.AddMany(set, out[1].rows, "KILL"), #out[1].rows, "all of it added")
    T.Eq(UIRules.AddMany(set, out[1].rows, "KILL"), 0, "once only")
end)

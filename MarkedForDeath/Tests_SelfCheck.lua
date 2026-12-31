local addonName, ns = ...

--[[
Tests_SelfCheck: "my raid check": SelfCheck, and the plumbing it shares with the raid check.
Shared with Marked For Death Helper (scripts/sync-helper.py copies it there).
]]

local T = ns.Tests
local SelfCheck, Model = ns.SelfCheck, ns.RaidCheckModel

local MAGE = { guid = "Me", name = "Me", class = "MAGE", isMe = true }
local RAID = { MAGE, { class = "PRIEST" }, { class = "DRUID" }, { class = "PALADIN" }, { class = "PALADIN" } }

local function View(ids, extra)
    local auras = {}
    for i, id in ipairs(ids) do auras[i] = { id = id } end
    local view = { state = Model.Classify(auras, ns.Auras.Lookup(), ns.Auras), members = RAID,
        durability = 92, broken = 0, enchants = {}, enchantsUnknown = 0 }
    for k, v in pairs(extra or {}) do view[k] = v end
    return view
end

local function ByKey(rows)
    local out = {}
    for _, row in ipairs(rows) do out[row.key] = row end
    return out
end

-- Int, Mark, Fort, Kings, Might, Flask of Supreme Power.
local FULL = { 10157, 9885, 10938, 20217, 19740, 17628 }

T.Case("SelfCheck.Rows: six rows, and everything missing named once", function()
    local rows = SelfCheck.Rows(View({ 10157, 20217, 17539 }, { durability = 40, broken = 1, enchants = { "Back" } }))
    T.Eq(#rows, 6, "always six")
    local by = ByKey(rows)
    T.Eq(by.BUFFS.text, "Missing Mark, Fort", "what the druid and the priest can give")
    T.Eq(by.BLESSING.text, "Only Kings of 2", "one of two paladins")
    T.Eq(by.FLASK.text, "1 elixir, needs two", "half a flask")
    T.Eq(by.FOOD.text, "None", "no food")
    T.Eq(by.DURABILITY.text, "40%, 1 broken", "a broken item is named")
    T.Eq(by.ENCHANTS.text, "None on Back", "a bare cloak")
    T.Eq(table.concat(SelfCheck.Missing(rows), ","), "Mark,Fort,Blessing,Second elixir,Food,Repair (1 broken)",
        "the enchant is not something to fix before a pull")
end)

T.Case("SelfCheck.Rows: nothing wrong, nothing to fix", function()
    local food = next(ns.Auras.FOOD)
    local ids = { food }
    for _, id in ipairs(FULL) do ids[#ids + 1] = id end
    local rows = SelfCheck.Rows(View(ids))
    T.Eq(#SelfCheck.Missing(rows), 0, "ready")
    for _, row in ipairs(rows) do T.Eq(row.status, Model.OK, row.key) end
    T.Eq(ByKey(rows).FOOD.text, "Well Fed", "in words")
end)

T.Case("SelfCheck.Rows: what the client hides is not known, never missing", function()
    local rows = SelfCheck.Rows({ state = Model.Classify(nil, ns.Auras.Lookup(), ns.Auras), members = RAID })
    T.Eq(#SelfCheck.Missing(rows), 0, "nothing is called missing")
    for _, row in ipairs(rows) do T.Eq(row.text, "Not known", row.key) end
end)

T.Case("SelfCheck.State and Ready: no buffs at all is missing everything; eating is not ready", function()
    local bare = View({})
    bare.state = SelfCheck.State({}, ns.Auras)
    local rows = SelfCheck.Rows(bare)
    T.Eq(table.concat(SelfCheck.Missing(rows), ","):find("Int", 1, true), 1, "buffs are named")
    T.True(#SelfCheck.Missing(rows) >= 6, "and blessing, flask and food")
    T.Eq(SelfCheck.Ready(rows), false, "not ready")
    T.Eq(SelfCheck.State(nil, ns.Auras).readable, false, "unreadable stays unreadable")

    rows = SelfCheck.Rows({ state = SelfCheck.State(nil, ns.Auras), members = RAID })
    T.Eq(SelfCheck.Ready(rows), false, "nor is what nobody could read")
    local food = next(ns.Auras.FOOD)
    local ids = { food }
    for _, id in ipairs(FULL) do ids[#ids + 1] = id end
    rows = SelfCheck.Rows(View(ids, { enchants = { "Back" } }))
    T.True(SelfCheck.Ready(rows), "a bare cloak does not hold up a pull")
    ByKey(rows).FOOD.status = Model.EATING
    T.Eq(SelfCheck.Ready(rows), false, "still eating")
end)

T.Case("SelfCheck.Rows: alone, only your own class's buff is expected", function()
    local warrior = SelfCheck.Rows(View({ 17628 }, { members = { { class = "WARRIOR" } } }))
    T.Eq(ByKey(warrior).BUFFS.text, "Nobody here gives one", "a warrior alone")
    T.Eq(ByKey(warrior).BLESSING.text, "No paladin here", "and no blessing")
    local mage = SelfCheck.Rows(View({ 17628 }, { members = { MAGE } }))
    T.Eq(ByKey(mage).BUFFS.text, "Missing Int", "a mage can buff themselves")
end)

T.Case("SelfCheck.Enchants: only slots that take one, only when worn", function()
    local function Item(enchant, classID, subclassID, equipLoc)
        return { link = "|cnIQ4:|Hitem:123:" .. enchant .. ":0:0|h[X]|h|r", classID = classID, subclassID = subclassID, equipLoc = equipLoc }
    end
    local gear = { [1] = Item("", 4, 1), [5] = Item("0", 4, 1), [9] = Item("1886", 4, 1), [2] = Item("", 4, 0),
        [17] = Item("", 4, 0, "INVTYPE_HOLDABLE"), [18] = Item("", 2, 19, "INVTYPE_RANGEDRIGHT") }
    local missing, unknown = SelfCheck.Enchants(gear, "MAGE")
    T.Eq(table.concat(missing, ","), "Head,Chest", "not the neck, the held item, the wand or an empty slot")
    T.Eq(unknown, 0, "all judged")
    T.Eq(SelfCheck.Enchants({ [17] = Item("", 4, 6, "INVTYPE_SHIELD") }, "PALADIN")[1], "Off hand", "a shield")
    T.Eq(SelfCheck.Enchants({ [17] = Item("", 2, 15, "INVTYPE_WEAPON") }, "ROGUE")[1], "Off hand", "a second dagger")
    local bow = { [18] = Item("", 2, 2, "INVTYPE_RANGED") }
    T.Eq(SelfCheck.Enchants(bow, "HUNTER")[1], "Ranged", "a hunter's bow")
    T.Eq(#SelfCheck.Enchants(bow, "WARRIOR"), 0, "a warrior's is left alone")
    T.Eq(#SelfCheck.Enchants({ [18] = Item("", 2, 16, "INVTYPE_THROWN") }, "HUNTER"), 0, "nor a thrown one")
    missing, unknown = SelfCheck.Enchants({ [17] = Item("") }, "ROGUE")
    T.Eq(#missing + unknown, 1, "an item the client did not describe")
    T.Eq(unknown, 1, "is unknown")
    T.Eq(SelfCheck.Enchants({}, "MAGE"), nil, "no gear at all is no answer")
end)

T.Case("SelfCheck.PopUp: raids only, never over the leader's grid, never for nothing", function()
    local function Up(extra)
        local view = { on = true, enabled = true, kind = "raid", grid = false, missing = { "Food" } }
        for k, v in pairs(extra or {}) do view[k] = v end
        return SelfCheck.PopUp(view)
    end
    T.Eq(Up(), true, "a raid, and no food")
    T.Eq(Up({ kind = "party" }), false, "a five-man")
    T.Eq(Up({ grid = true }), false, "the leader has the whole grid")
    T.Eq(Up({ missing = {} }), false, "nothing to say")
    T.Eq(Up({ on = false }), false, "turned off")
    T.Eq(Up({ enabled = false }), false, "the addon is off")
end)

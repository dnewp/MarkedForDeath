local addonName, ns = ...

--[[
Tests_RaidCheck: the raid check lane's cases (Data_Auras, RaidCheckModel, and the pure
halves of RaidCheck and UI_RaidCheck). Owned by lane C. Cases registered on ns.Tests with T.Case;
Tests.lua runs them all. Every case builds its own tables.
]]

local T = ns.Tests
local Auras = ns.Auras
local Model = ns.RaidCheckModel

-- Shorthand: an aura list from ids, each { id }.
local function Ids(...)
    local list = {}
    for i = 1, select("#", ...) do list[#list + 1] = { id = (select(i, ...)) } end
    return list
end

local FORT, INT, MARK, SPIRIT, SPROT = 1244, 1459, 21849, 14752, 976
local KINGS, MIGHT = 25898, 19740
local TITANS = 17626
local MONGOOSE, SAGES, BRUTE = 17538, 17535, 17537
local WELL_FED = 1248406   -- what every Stamina dish gives

local function ColumnByKey(key)
    for _, c in ipairs(Model.Columns({})) do
        if c.key == key then return c end
    end
end

local function Cell(state, key, providers, extra, ctx)
    ctx = ctx or {}
    ctx.providers = providers or ctx.providers or {}
    return Model.Status(state, ColumnByKey(key), ctx, extra)
end

local ALL = { INT = true, MARK = true, FORT = true, SPIRIT = true, SHADOW = true, blessings = 1 }

--------------------------------------------------------------------------------
-- Data_Auras
--------------------------------------------------------------------------------

T.Case("Data_Auras: no id is claimed twice, and every entry names its source", function()
    local _, problems = Auras.Index()
    T.Eq(#problems, 0, "duplicates: " .. table.concat(problems, "; "))
    local SOURCES = { eui = true, vuhdo = true, client = true }
    for _, b in ipairs(Auras.BUFFS) do T.True(SOURCES[b.src], "buff " .. b.key .. " source") end
    for _, b in ipairs(Auras.BLESSINGS) do T.True(SOURCES[b.src], "blessing " .. b.key .. " source") end
    for id, c in pairs(Auras.CONSUMABLES) do
        T.True(SOURCES[c.src], tostring(id) .. " source")
        T.True(c.kind == "flask" or c.kind == "elixir", tostring(id) .. " kind")
    end
    for id, f in pairs(Auras.FOOD) do T.True(SOURCES[f.src], tostring(id) .. " food source") end
end)

T.Case("Data_Auras: an id claimed twice is reported, not overwritten", function()
    local ids, problems = Auras.Index({
        BUFFS = { { key = "A", ids = { 1, 2 } } },
        BLESSINGS = { { key = "B", ids = { 2 } } },
        CONSUMABLES = {}, FOOD = {}, IGNORED = {},
    })
    T.Eq(#problems, 1, "one clash")
    T.True(problems[1]:find("2 is in buff A and blessing B", 1, true), problems[1])
    T.Eq(ids[2].what, "buff", "the first claim stands")
end)

T.Case("Data_Auras: the Forever-only ids are present", function()
    local ids = Auras.Lookup()
    T.Eq(ids[1291335].key, "MARK", "Mark of the Wild, Forever 1291335")
    T.Eq(ids[1310503].key, "MARK", "Mark of the Wild, Forever 1310503")
    T.Eq(ids[1213408].key, "Kings", "Kings, Forever 1213408")
    T.Eq(ids[WELL_FED].what, "food", "Well Fed, Stamina")
    T.Eq(ids[1245244].what, "elixir", "Minor Arcane Elixir")
    T.Eq(ids[1327736].what, "elixir", "Elixir of Endless Intellect")
    T.Eq(ids[1328127].what, "ignored", "Endless Experience is not raid preparation")
    T.Eq(ids[FORT].key, "FORT", "Fortitude rank seen by the probe")
    T.Eq(ids[INT].key, "INT", "Arcane Intellect rank seen by the probe")
    T.Eq(ids[11371].what, "elixir", "Gift of Arthas is an elixir")
end)

-- Every flask, elixir and food buff in nine nights of Forever raid logs (December 2026).
T.Case("Data_Auras: every flask, elixir and food seen in the raid logs is listed", function()
    local SEEN = {
        flask = {
            17626, 17627, 17628, 17629, 1293740, 1293741, 1293742, 1293743,
        },
        elixir = {
            673, 2367, 2374, 2378, 3164, 3166, 3219, 3220, 3222, 3223, 3593, 7844, 11328, 11334,
            11348, 11349, 11371, 11390, 11396, 11405, 11474, 17038, 17535, 17537, 17538, 17539, 21920,
            27652, 27653, 1245244, 1245249, 1250918, 1250920, 1250924, 1250926, 1250928, 1250931,
            1250940, 1250941, 1250942, 1250944, 1250948, 1250971, 1250972, 1250974, 1250981, 1250984,
            1250985, 1250986, 1250988, 1310077,
        },
        food = {
            18141, 19710, 1248406, 1248420, 1248421, 1248422, 1249519, 1249520, 1249523, 1249926,
            1249927,
        },
    }
    for kind, list in pairs(SEEN) do
        for _, id in ipairs(list) do T.Eq((Auras.Lookup()[id] or {}).what, kind, kind .. " " .. id) end
    end
end)

T.Case("Data_Auras: nothing Forever does not have", function()
    local ids = Auras.Lookup()
    for _, id in ipairs({
        1038, 25895, 19977, 25890, 26650,   -- Blessing of Salvation and of Light
        17638,                              -- a recipe, not a buff
        26276, 18192, 18194, 22730,         -- Greater Firepower and food no item gives any more
        28520, 28518, 28490, 33257, 35272,  -- TBC flasks, elixir and food
    }) do T.Eq(ids[id], nil, "id " .. id) end
    T.Eq(#Auras.BLESSINGS, 3, "Kings, Might, Wisdom")
end)

T.Case("Data_Auras: a buff is called what the item is called", function()
    local ids = Auras.Lookup()
    T.Eq(ids[11405].name, "Elixir of Greater Strength", "its buff is Greater Strength")
    T.Eq(ids[24363].name, "Mageblood Elixir", "its buff is Mana Regeneration")
    T.Eq(ids[19710].name, "Clamlette Surprise", "the one dish that gives it")
    T.Eq(ids[1249927].name, "Well Fed", "six teas give this one")
    -- The client calls the Swiftness flask's buff Natural Accuracy too.
    T.Eq(ids[1293743].name, "Flask of Natural Swiftness", "by its item")
end)

T.Case("Classify: a German client's elixirs and food count by id", function()
    local s = Model.Classify({
        { id = 11334, name = "Gro\195\159e Beweglichkeit" }, { id = 24363, name = "Manaregeneration" },
        { id = 1249519, name = "Satt" },
    })
    T.Eq((Cell(s, "FLASK")), Model.OK, "two elixirs")
    T.Eq((Cell(s, "FOOD", ALL)), Model.OK, "fed")
    T.Eq(#Model.Unlisted({ s }), 0, "nothing by name")
end)

T.Case("Classify: Well Fed XP Boost and Noggenfogger are not food or an elixir", function()
    local s = Model.Classify({ { id = 1243969, name = "Well Fed XP Boost", icon = 894556 }, { id = 16595, name = "Noggenfogger Elixir" } })
    T.Eq(s.food, nil, "everybody wears the XP one all the time")
    T.Eq(#s.elixirs, 0, "Noggenfogger is for fun")
end)

T.Case("Data_Auras: Buff finds a column by key", function()
    T.Eq(Auras.Buff("SHADOW").required, false, "Shadow Protection is never required")
    T.Eq(Auras.Buff("SPIRIT").proven, true, "Divine Spirit needs proof")
    T.Eq(Auras.Buff("NOPE"), nil, "an unknown key is nil")
end)

--------------------------------------------------------------------------------
-- Classify
--------------------------------------------------------------------------------

T.Case("Classify: buffs, blessings, flask and food by spell id", function()
    local s = Model.Classify(Ids(FORT, INT, MARK, KINGS, MIGHT, TITANS, WELL_FED))
    T.Eq(s.readable, true, "readable")
    T.Eq(s.partial, false, "nothing hidden")
    T.True(s.buffs.FORT and s.buffs.INT and s.buffs.MARK, "three buffs")
    T.True(s.blessings.Kings and s.blessings.Might, "two blessings, greater and single")
    T.Eq(s.flask, "Flask of the Titans", "flask")
    T.Eq(s.food, "Well Fed", "food")
    T.Eq(#Model.Unlisted({ s }), 0, "nothing unlisted")
end)

T.Case("Classify: nothing readable, or nothing at all, is unknown", function()
    local s = Model.Classify(nil)
    T.Eq(s.readable, false, "nil is unreadable")
    T.True(s.why ~= nil, "with a reason")
    local empty = Model.Classify({})
    T.Eq(empty.readable, false, "an empty aura list is a unit we were not given, not a naked raider")
end)

T.Case("Classify: a secret aura makes the answer partial", function()
    local s = Model.Classify({ { id = FORT }, { secret = true }, { id = nil, name = "x" } })
    T.Eq(s.secret, 2, "the secret entry and the one with no id")
    T.Eq(s.partial, true, "partial")
    T.Eq(s.buffs.FORT, true, "what was readable still counts")
end)

T.Case("Classify: unlisted ids fall back by name, and are listed for the table", function()
    local s = Model.Classify({
        { id = 999001, name = "Flask of Something New" },
        { id = 999002, name = "Elixir of the New Thing" },
        { id = 999003, name = "Gift of Arthas" },
        { id = 999004, name = "Hearty Meal", icon = 133943 },
        { id = 999005, name = "Some Quest Buff" },
    })
    T.Eq(s.flask, "Flask of Something New", "flask by prefix")
    T.Eq(#s.elixirs, 2, "two elixirs, one by the word and one by name")
    T.Eq(s.food, "Hearty Meal", "food by its icon")
    local unlisted = Model.Unlisted({ s })
    T.Eq(#unlisted, 4, "the four fallbacks are listed")
    T.Eq(unlisted[1], "Elixir of the New Thing", "sorted")
    T.True(not s.unlisted["Some Quest Buff"], "an ordinary buff is not listed")
end)

T.Case("Classify: an ignored consumable counts for nothing", function()
    local s = Model.Classify(Ids(1328127, FORT))
    T.Eq(#s.elixirs, 0, "Endless Experience is not an elixir here")
    T.Eq(#Model.Unlisted({ s }), 0, "and is not unlisted")
end)

T.Case("Classify: the same elixir twice is one elixir", function()
    local s = Model.Classify({ { id = MONGOOSE }, { id = MONGOOSE } })
    T.Eq(#s.elixirs, 1, "one")
end)

--------------------------------------------------------------------------------
-- Flask or two elixirs
--------------------------------------------------------------------------------

T.Case("Flask rule: a flask, or two elixirs, meets it", function()
    T.Eq((Cell(Model.Classify(Ids(TITANS)), "FLASK")), Model.OK, "a flask")
    local status, text = Cell(Model.Classify(Ids(MONGOOSE, SAGES)), "FLASK")
    T.Eq(status, Model.OK, "two elixirs")
    T.Eq(text, "2 elixirs", "says how many")
    T.Eq((Cell(Model.Classify(Ids(MONGOOSE, 17539)), "FLASK")), Model.OK, "any two")
    T.Eq((Cell(Model.Classify(Ids(1327736, 1327737)), "FLASK")), Model.OK, "two Endless elixirs")
end)

T.Case("Flask rule: one elixir wants a second, whichever it is", function()
    local status, text, label = Cell(Model.Classify(Ids(MONGOOSE)), "FLASK")
    T.Eq(status, Model.MISSING, "half is missing")
    T.Eq(text, "1 elixir", "the cell says one")
    T.Eq(label, "Second elixir", "Mongoose")
    T.Eq(select(3, Cell(Model.Classify(Ids(BRUTE)), "FLASK")), "Second elixir", "Brute Force")
    T.Eq(select(3, Cell(Model.Classify(Ids(1327736)), "FLASK")), "Second elixir", "an Endless one")
    T.Eq(select(3, Cell(Model.Classify(Ids(FORT)), "FLASK")), "Flask or elixirs", "nothing at all")
end)

-- Anniversary, 2026-09-14: a raider wore Major Agility and Gift of Arthas at every pull and
-- was called out at all eleven, because the table did not know Gift of Arthas. Listed or
-- not, it must count.
T.Case("Flask rule: Gift of Arthas beside another elixir is two elixirs", function()
    T.Eq((Cell(Model.Classify(Ids(MONGOOSE, 11371)), "FLASK")), Model.OK, "by id")
    local s = Model.Classify({ { id = MONGOOSE }, { id = 999009, name = "Gift of Arthas" } })
    T.Eq((Cell(s, "FLASK")), Model.OK, "and by name when its id is not the classic one")
    local rows = Model.Rows({ { guid = "g1", name = "Moophie" } }, { g1 = s }, nil,
        { columns = { ColumnByKey("FLASK") }, providers = {} })
    T.Eq(#Model.Callout(rows), 0, "nothing to call out")
end)

T.Case("Flask rule: a partial read never says missing", function()
    local s = Model.Classify({ { id = MONGOOSE }, { secret = true } })
    T.Eq((Cell(s, "FLASK")), Model.UNKNOWN, "the hidden aura may be the second elixir")
    T.Eq((Cell(Model.Classify({ { secret = true }, { id = FORT } }), "FOOD")), Model.UNKNOWN, "food too")
end)

--------------------------------------------------------------------------------
-- Buffs and providers
--------------------------------------------------------------------------------

T.Case("Providers: classes present, paladin count, and proof for a talent buff", function()
    local members = { { class = "MAGE" }, { class = "PRIEST" }, { class = "PALADIN" }, { class = "PALADIN" } }
    local p = Model.Providers(members, {})
    T.Eq(p.INT, true, "a mage gives Int")
    T.Eq(p.FORT, true, "a priest gives Fort")
    T.Eq(p.MARK, false, "no druid, no Mark")
    T.Eq(p.SPIRIT, false, "a priest alone does not prove Divine Spirit")
    T.Eq(p.blessings, 2, "two paladins, two blessings")
    local seen = Model.Providers(members, { a = Model.Classify(Ids(SPIRIT)) })
    T.Eq(seen.SPIRIT, true, "somebody wearing it proves it")
    T.Eq(Model.Providers(nil, nil).blessings, 0, "an empty group gives nothing")
    local five = { { class = "PALADIN" }, { class = "PALADIN" }, { class = "PALADIN" }, { class = "PALADIN" }, { class = "PALADIN" } }
    T.Eq(Model.Providers(five, {}).blessings, 3, "Forever has three blessings, however many paladins came")
end)

T.Case("Buff cell: nobody can cast it is not missing", function()
    local s = Model.Classify(Ids(FORT))
    T.Eq((Cell(s, "MARK", { MARK = false })), Model.NONE, "no druid")
    T.Eq((Cell(s, "MARK", { MARK = true })), Model.MISSING, "a druid present")
    T.Eq(select(3, Cell(s, "MARK", { MARK = true })), "Mark", "labelled for chat")
    T.Eq((Cell(s, "FORT", { FORT = true })), Model.OK, "has it")
    T.Eq((Cell(s, "FORT", { FORT = false })), Model.OK, "has it even with no priest here")
end)

T.Case("Buff cell: Shadow Protection is shown, never missing", function()
    local s = Model.Classify(Ids(FORT))
    T.Eq((Cell(s, "SHADOW", { SHADOW = true })), Model.NONE, "absent and not required")
    T.Eq((Cell(Model.Classify(Ids(SPROT)), "SHADOW", { SHADOW = true })), Model.OK, "shown when worn")
end)

T.Case("Buff cell: secret or unreadable is grey unknown, never red missing", function()
    T.Eq((Cell(Model.Classify(nil), "INT", ALL)), Model.UNKNOWN, "unreadable")
    T.Eq((Cell(Model.Classify({ { secret = true }, { id = FORT } }), "INT", ALL)), Model.UNKNOWN, "partial")
    T.Eq((Cell(nil, "INT", ALL)), Model.UNKNOWN, "no state at all")
    T.Eq((Cell(Model.Classify(nil), "BLESS", ALL)), Model.UNKNOWN, "blessings too")
end)

T.Case("Blessing cell: one per paladin, shown by name", function()
    local one = Model.Classify(Ids(KINGS, FORT))
    local status, text, label = Cell(one, "BLESS", { blessings = 2 })
    T.Eq(status, Model.MISSING, "one of two")
    T.Eq(text, "Kings", "says which")
    T.Eq(label, "Blessing", "one plain label so everyone short groups on one line")
    T.Eq((Cell(Model.Classify(Ids(KINGS, MIGHT)), "BLESS", { blessings = 2 })), Model.OK, "two of two")
    T.Eq((Cell(one, "BLESS", { blessings = 0 })), Model.OK, "no paladin, but carrying one")
    T.Eq((Cell(Model.Classify(Ids(FORT)), "BLESS", { blessings = 0 })), Model.NONE, "no paladin, none")
end)

--------------------------------------------------------------------------------
-- Durability and version
--------------------------------------------------------------------------------

T.Case("Durability: percent of the sums, broken items counted", function()
    local pct, broken = Model.Durability({ { cur = 50, max = 100 }, { cur = 0, max = 50 }, nil, { cur = 75, max = 75 } })
    T.Eq(pct, 55, "125 of 225")
    T.Eq(broken, 1, "one at zero")
    T.Eq(Model.Durability({}), nil, "nothing equipped")
    T.Eq(Model.Durability({ { cur = 1, max = 0 } }), nil, "a zero max is ignored")
end)

T.Case("Durability cell: under the floor or broken is missing; unknown is grey", function()
    local col = { key = "DUR", kind = "durability", label = "Dur" }
    T.Eq((Model.Status(nil, col, { minDurability = 50 }, { durability = 80, broken = 0 })), Model.OK, "fine")
    T.Eq((Model.Status(nil, col, { minDurability = 50 }, { durability = 40 })), Model.MISSING, "low")
    T.Eq(select(3, Model.Status(nil, col, { minDurability = 50 }, { durability = 90, broken = 1 })),
        "Repair (1 broken)", "a broken item is called out even at 90%")
    T.Eq((Model.Status(nil, col, {}, {})), Model.UNKNOWN, "nobody said")
end)

T.Case("Version cell: older is amber, unknown grey, never missing", function()
    local col = { key = "VER", kind = "version", label = "Ver" }
    T.Eq((Model.Status(nil, col, { myVersion = "0.2.0" }, { version = "0.1.9" })), Model.OLD, "older")
    T.Eq((Model.Status(nil, col, { myVersion = "0.2.0" }, { version = "0.2.0" })), Model.OK, "same")
    T.Eq((Model.Status(nil, col, { myVersion = "0.2.0" }, { version = "0.10.0" })), Model.OK, "newer, by number")
    T.Eq((Model.Status(nil, col, { myVersion = "0.2.0" }, {})), Model.UNKNOWN, "no hello")
    T.Eq(Model.Older("1.2", "1.2.0"), false, "a missing part is zero")
    T.Eq(Model.Older(nil, "1"), nil, "not a version")
end)

--------------------------------------------------------------------------------
-- Columns, rows, callout
--------------------------------------------------------------------------------

T.Case("Columns: the saved switches hide whole groups", function()
    local all = Model.Columns({})
    T.Eq(#all, #Auras.BUFFS + 5, "every buff, blessings, flask, food, durability, version")
    T.Eq(all[1].key, "INT", "Int first")
    local some = Model.Columns({ buffs = false, version = false })
    T.Eq(#some, 3, "flask, food, durability")
    T.Eq(some[1].key, "FLASK", "flask first")
end)

T.Case("Rows: sorted by name, missing and unknown counted, unknown never called out", function()
    local members = {
        { guid = "c", display = "Cid Dee", class = "WARRIOR" },
        { guid = "a", display = "Ann Bee", class = "MAGE" },
        { guid = "b", display = "Bob Cat", class = "PRIEST" },
    }
    local states = {
        a = Model.Classify(Ids(INT, FORT, TITANS, WELL_FED)),
        b = Model.Classify(Ids(INT, WELL_FED)),
        c = Model.Classify(nil),
    }
    local ctx = { columns = Model.Columns({ durability = false, version = false }), data = Auras }
    ctx.providers = Model.Providers(members, states)
    local rows = Model.Rows(members, states, nil, ctx)
    T.Eq(rows[1].name, "Ann Bee", "sorted")
    T.Eq(#rows[1].missing, 0, "Ann has it all")
    T.Eq(Model.MissingLine(rows[1]), nil, "nothing to say")
    T.Eq(Model.MissingLine(rows[2]), "Fort, Flask or elixirs", "Bob")
    T.Eq(#rows[3].missing, 0, "Cid could not be read: nothing missing")
    T.True(rows[3].unknown > 0, "but unknown cells counted")
    local lines = Model.Callout(rows)
    T.Eq(#lines, 2, "two fixes")
    T.Eq(lines[1], "Fortitude [1/2] missing: Bob Cat", "the count leaves out Cid, who could not be read")
    T.Eq(lines[2], "Flask or elixirs [1/2] missing: Bob Cat", "in the order they appear")
end)

T.Case("Callout: names sorted, capped, long lists carried over whole", function()
    local function Lacks(name, label) return { name = name, missing = { { key = label, label = label } } } end
    local rows = {}
    for i, label in ipairs({ "A", "B", "C", "D", "E", "F", "G", "H", "I", "J" }) do
        rows[#rows + 1] = Lacks("P" .. i, label)
    end
    rows[#rows + 1] = Lacks("Aaa", "A")
    local lines = Model.Callout(rows)
    T.Eq(#lines, Model.CALLOUT_MAX_LINES, "capped")
    T.Eq(lines[1], "A [0/2] missing: Aaa, P1", "names sorted")
    T.True(lines[#lines]:find("(and 2 more)", 1, true), "says what was left out")
    local long = { { name = "Has it", cells = { X = { status = Model.OK } }, missing = {} } }
    for i = 1, 40 do long[#long + 1] = Lacks("Longname" .. i .. " Surname", "X") end
    local wrapped = Model.Callout(long)
    local all = table.concat(wrapped, "; ")
    T.Eq(wrapped[1]:sub(1, 17), "X [1/41] missing:", "the count comes first")
    T.Eq(wrapped[2]:sub(1, 9), "X (more):", "carried to the next line")
    for i = 1, 40 do T.True(all:find("Longname" .. i .. " Surname", 1, true), i .. " is named") end
    for _, line in ipairs(wrapped) do
        T.True(#("[MFD] " .. line .. " (and 9 more)") <= ns.Announce.MAX_BYTES, "fits in chat")
    end
    table.remove(long, 1)
    T.Eq(Model.Callout(long)[1], "X [0/40] missing: everyone", "nobody has it")
    T.Eq(#Model.Callout({}), 0, "nothing missing, nothing said")
end)

T.Case("Callout: each blessing on its own line, for those with a use for it", function()
    local WISDOM = 25918
    local members = {
        { guid = "p1", name = "Pal", class = "PALADIN" }, { guid = "p2", name = "Pol", class = "PALADIN" },
        { guid = "m", name = "Mage", class = "MAGE" }, { guid = "w", name = "War", class = "WARRIOR" },
        { guid = "r", name = "Rog", class = "ROGUE" }, { guid = "x", name = "Far", class = "MAGE" },
    }
    local states = {
        p1 = Model.Classify(Ids(KINGS, WISDOM)), p2 = Model.Classify(Ids(KINGS, WISDOM)),
        m = Model.Classify(Ids(KINGS)), w = Model.Classify(Ids(FORT)), r = Model.Classify(Ids(KINGS, WISDOM)),
        x = Model.Classify(nil),
    }
    local ctx = { columns = { ColumnByKey("BLESS") }, data = Auras, providers = Model.Providers(members, states) }
    local lines = Model.Callout(Model.Rows(members, states, nil, ctx), ctx.columns)
    T.Eq(table.concat(lines, "; "),
        "Blessing [3/4] missing: War; Kings [4/5] missing: War; Wisdom [3/4] missing: Mage",
        "Might is on nobody yet, so the warrior's second is not named; Far could not be read")
    states.r = Model.Classify(Ids(KINGS, MIGHT))
    ctx.providers = Model.Providers(members, states)
    lines = Model.Callout(Model.Rows(members, states, nil, ctx), ctx.columns)
    T.Eq(table.concat(lines, "; "),
        "Kings [4/5] missing: War; Might [1/2] missing: War; Wisdom [2/3] missing: Mage", "now it is")
    local five = { blessings = 3, blessingsSeen = { Kings = true, Might = true, Wisdom = true } }
    T.Eq((Cell(Model.Classify(Ids(KINGS, MIGHT)), "BLESS", five, nil, nil)), Model.MISSING, "class not known: all three")
    T.Eq((Model.Status(Model.Classify(Ids(KINGS, MIGHT)), ColumnByKey("BLESS"), { providers = five }, nil, "WARRIOR")),
        Model.OK, "a warrior has no use for Wisdom")
end)

T.Case("Callout: too few paladins for every blessing asks for no more, and does not guess", function()
    local WISDOM = 25918
    local members = { { guid = "p", name = "Pal", class = "PALADIN" }, { guid = "m", name = "Mage", class = "MAGE" },
        { guid = "w", name = "War", class = "WARRIOR" }, { guid = "r", name = "Rog", class = "ROGUE" } }
    local states = { p = Model.Classify(Ids(KINGS)), m = Model.Classify(Ids(WISDOM)), w = Model.Classify(Ids(MIGHT)),
        r = Model.Classify(Ids(FORT)) }
    local ctx = { columns = { ColumnByKey("BLESS") }, data = Auras }
    local function Lines()
        ctx.providers = Model.Providers(members, states)
        return table.concat(Model.Callout(Model.Rows(members, states, nil, ctx), ctx.columns), "; ")
    end
    T.Eq(Lines(), "Blessing [3/4] missing: Rog", "one paladin, one blessing each: Kings or Might, not ours to say")
    members[5] = { guid = "q", name = "Away", class = "PALADIN", online = false }
    T.Eq(Lines(), "Blessing [3/4] missing: Rog", "a paladin who is offline gives nothing")
    members[5].online = true
    states.q = Model.Classify(Ids(KINGS, WISDOM))
    T.Eq(Lines(), "Kings [2/5] missing: Mage, Rog, War; Might [1/2] missing: Rog; Wisdom [2/3] missing: Pal",
        "two paladins are enough for both a class can use")
    members[2].class, states.m = "HUNTER", Model.Classify(Ids(KINGS))
    T.True(Lines():find("Blessing [1/2] missing: Mage", 1, true), "a hunter's second is Might or Wisdom: " .. Lines())
    T.Eq(#Model.Callout(Model.Rows({ members[3] }, { w = Model.Classify(Ids(FORT)) }, nil,
        { columns = ctx.columns, data = Auras, providers = { blessings = 0 } })), 0, "no paladin, nothing asked")
end)

T.Case("Callout: no Intellect for a rogue; one elixir and broken gear are notes", function()
    local members = { { guid = "r", name = "Rog", class = "ROGUE" }, { guid = "m", name = "Mage", class = "MAGE" },
        { guid = "d", name = "Dru", class = "DRUID" } }
    local states = { r = Model.Classify(Ids(MONGOOSE)), m = Model.Classify(Ids(INT, TITANS)), d = Model.Classify(Ids(FORT)) }
    local extras = { r = { durability = 90, broken = 2 }, m = { durability = 90 }, d = { durability = 20 } }
    local ctx = { columns = Model.Columns({ food = false, version = false }), data = Auras, minDurability = 50,
        providers = { INT = true, blessings = 0 } }
    local rows = Model.Rows(members, states, extras, ctx)
    T.Eq(table.concat(Model.Callout(rows, ctx.columns), "; "), "Intellect [1/2] missing: Dru; "
        .. "Flask or elixirs [1/3] missing: Dru, Rog (1 elixir); Repair [1/3] missing: Dru (20%), Rog (2 broken)", "")
    T.Eq(Model.MissingLine(rows[3]), "Second elixir, Repair (2 broken)", "their own line keeps its words")
end)

--------------------------------------------------------------------------------
-- Reads and the ready check
--------------------------------------------------------------------------------

T.Case("MayRead: the regen event alone still reads; lockdown, combat or secrecy does not", function()
    T.Eq(Model.MayRead({ lockdown = false, combat = false, aurasSecret = false }), true, "out of combat")
    -- At PLAYER_REGEN_DISABLED the lock is about three seconds away: that read is the
    -- snapshot a pull keeps.
    T.Eq(Model.MayRead({ lockdown = false, combat = false, aurasSecret = false, regen = true }), true,
        "at the regen event")
    T.Eq(Model.MayRead({ lockdown = true, aurasSecret = false }), false, "lockdown")
    T.Eq(Model.MayRead({ combat = true, aurasSecret = false }), false, "Combat restriction")
    local ok, why = Model.MayRead({ aurasSecret = true })
    T.Eq(ok, false, "secret auras")
    T.True(why:find("hiding", 1, true), "says why")
    T.Eq(Model.MayRead({}), false, "an unanswered secrecy check is taken as secret")
end)

T.Case("ShouldAutoOpen: leader or assist only, and the switch wins", function()
    local function Roster(kind, rank, everyone)
        return { kind = kind, me = { rank = rank }, everyoneAssist = everyone }
    end
    T.Eq(Model.ShouldAutoOpen(Roster("raid", "leader"), {}), true, "raid leader")
    T.Eq(Model.ShouldAutoOpen(Roster("raid", "assist"), {}), true, "assistant")
    T.Eq(Model.ShouldAutoOpen(Roster("raid", "member"), {}), false, "a member")
    T.Eq(Model.ShouldAutoOpen(Roster("raid", nil), {}), false, "a rank that could not be read")
    T.Eq(Model.ShouldAutoOpen(Roster("raid", "member", true), {}), true, "everyone is assistant")
    T.Eq(Model.ShouldAutoOpen(Roster("party", "leader"), {}), true, "party leader")
    T.Eq(Model.ShouldAutoOpen(Roster("solo", "leader"), {}), false, "alone")
    T.Eq(Model.ShouldAutoOpen(Roster("raid", "leader"), { autoOpen = false }), false, "switched off")
    T.Eq(Model.ShouldAutoOpen(nil, {}), false, "no roster")
end)

T.Case("RaidCheckUI.ListColumns: name fills, each cell column keeps its kind's width", function()
    local UI = ns.RaidCheckUI
    local columns = Model.Columns({})
    local list = UI.ListColumns(columns)
    T.Eq(#list, #columns + 1, "a name column plus one per model column")
    T.Eq(list[1].key, "name", "name first")
    T.Eq(list[1].width, nil, "the name column fills")
    for i, c in ipairs(columns) do
        T.Eq(list[i + 1].key, c.key, "same order: " .. c.key)
        T.True(type(list[i + 1].width) == "number" and list[i + 1].width > 0, "fixed width: " .. c.key)
    end
    local flask = UI.ListColumns({ { key = "flask", label = "Flask", kind = "flask" } })[2]
    T.Eq(flask.justify, "LEFT", "flask text reads from the left")
    local odd = UI.ListColumns({ { key = "x", label = "X", kind = "nothing known" } })[2]
    T.Eq(odd.width, 40, "an unknown kind gets the narrow width")
end)

T.Case("RaidCheckUI.GridCell: colour roles, and grey is never red", function()
    local UI = ns.RaidCheckUI
    local row = { name = "Ann", missing = {}, unknown = 0, cells = {
        fort = { status = "ok", text = "yes" },
        int = { status = "missing", text = "no" },
        mark = { status = "unknown", text = "?" },
        ver = { status = "old", text = "0.0.9" },
        sprot = { status = "none", text = "-" },
        odd = { status = "made up", text = "x" },
    } }
    local function Role(key) return select(2, UI.GridCell(row, { key = key })) end
    T.Eq(Role("fort"), "good", "ok")
    T.Eq(Role("int"), "bad", "missing")
    T.Eq(Role("mark"), "textDim", "unknown is grey")
    T.Eq(Role("ver"), "warn", "older version")
    T.Eq(Role("sprot"), "textDisabled", "nothing expected")
    T.Eq(Role("odd"), "textDim", "a status the grid does not know is grey, not red")
    T.Eq(UI.GridCell(row, { key = "fort" }), "yes", "the cell's text")
    T.Eq(UI.GridCell(row, { key = "absent" }), "", "a column with no cell is blank")
    T.Eq(select(2, UI.GridCell(row, { key = "name" })), "good", "nothing missing: green name")
    row.unknown = 1
    T.Eq(select(2, UI.GridCell(row, { key = "name" })), "textDim", "only unread: grey name")
    row.missing = { "Fort" }
    T.Eq(select(2, UI.GridCell(row, { key = "name" })), "bad", "missing something: red name")
end)

--------------------------------------------------------------------------------
-- Icons in met cells
--------------------------------------------------------------------------------

-- Shorthand: an aura list from { id, icon, name } triples.
local function WithIcons(...)
    local list = {}
    for i = 1, select("#", ...) do
        local a = select(i, ...)
        list[#list + 1] = { id = a[1], icon = a[2], name = a[3] }
    end
    return list
end

T.Case("Icons: a met buff, flask and food carry the icon of the aura that met them", function()
    local s = Model.Classify(WithIcons(
        { INT, 135932, "Arcane Brilliance" }, { TITANS, 134842, "Flask of the Titans" },
        { WELL_FED, 133943, "Well Fed" }, { KINGS, 135995, "Greater Blessing of Kings" },
        { MIGHT, "Interface\\Icons\\Spell_Holy_FistOfJustice", "Blessing of Might" }))
    local status, text, label, icons = Cell(s, "INT", ALL)
    T.Eq(status, Model.OK, "has Int")
    T.Eq(text, "+", "the text is still the plus, for chat and any surface without icons")
    T.Eq(label, nil, "no label on a met cell")
    T.Eq(#icons, 1, "one icon")
    T.Eq(icons[1].icon, 135932, "the aura's own icon, a fileID")
    T.Eq(icons[1].name, "Arcane Brilliance", "and its own name")
    T.Eq(select(4, Cell(s, "FLASK"))[1].icon, 134842, "the flask's icon")
    T.Eq(select(4, Cell(s, "FOOD"))[1].icon, 133943, "the food's icon")
    local bless = select(4, Cell(s, "BLESS", { blessings = 2 }))
    T.Eq(#bless, 2, "one icon per blessing")
    T.Eq(bless[1].name, "Greater Blessing of Kings", "in the text's order, Kings before Might")
    T.Eq(bless[2].icon, "Interface\\Icons\\Spell_Holy_FistOfJustice", "a path is kept as given")
    local two = Model.Classify(WithIcons({ MONGOOSE, 134812, "Elixir of the Mongoose" }, { SAGES, 134810, "Elixir of the Sages" }))
    local elixirs = select(4, Cell(two, "FLASK"))
    T.Eq(#elixirs, 2, "two elixirs, two icons")
    T.Eq(elixirs[1].name, "Elixir of the Mongoose", "named")
    local rows = Model.Rows({ { guid = "g", name = "Ann" } }, { g = s }, nil,
        { columns = { ColumnByKey("INT") }, providers = ALL })
    T.Eq(rows[1].cells.INT.icons[1].icon, 135932, "Rows keeps the icons on the cell")
end)

T.Case("Icons: no icon from the client means no icons, and the plus stays", function()
    local s = Model.Classify(Ids(INT, TITANS, KINGS, MONGOOSE))
    local status, text, _, icons = Cell(s, "INT", ALL)
    T.Eq(status, Model.OK, "has Int")
    T.Eq(text, "+", "plus")
    T.Eq(icons, nil, "nothing to draw")
    T.Eq(select(4, Cell(s, "FLASK")), nil, "flask with no icon")
    T.Eq(select(4, Cell(s, "BLESS", { blessings = 1 })), nil, "blessing with no icon")
    -- One of two blessings with an icon: the cell keeps its words rather than half icons.
    local half = Model.Classify(WithIcons({ KINGS, 135995, "Kings" }, { MIGHT, nil, "Might" }))
    T.Eq(select(4, Cell(half, "BLESS", { blessings = 2 })), nil, "all or none")
    local UI = ns.RaidCheckUI
    local rows = Model.Rows({ { guid = "g", name = "Ann" } }, { g = s }, nil,
        { columns = { ColumnByKey("INT") }, providers = ALL })
    local text2, role = UI.GridCell(rows[1], { key = "INT", kind = "buff" })
    T.Eq(text2, "+", "the grid falls back to the green plus")
    T.Eq(role, "good", "in green")
end)

T.Case("Icons: missing, unknown and nothing-expected cells carry none and draw as before", function()
    local s = Model.Classify(WithIcons({ FORT, 135987, "Power Word: Fortitude" }, { MONGOOSE, 134812, "Mongoose" }))
    local status, text, label, icons = Cell(s, "INT", ALL)
    T.Eq(status, Model.MISSING, "Int missing")
    T.Eq(text, "-", "the red minus")
    T.Eq(label, "Int", "still called out")
    T.Eq(icons, nil, "no icon on a missing cell")
    T.Eq(select(4, Cell(s, "FLASK")), nil, "one elixir is missing half: no icon")
    T.Eq(select(4, Cell(s, "MARK", { MARK = false })), nil, "nothing expected: no icon")
    T.Eq(select(4, Cell(Model.Classify({ { secret = true }, { id = FORT } }), "INT", ALL)), nil, "unknown: none")
    local UI = ns.RaidCheckUI
    local row = { name = "Ann", missing = {}, unknown = 0, cells = {
        INT = { status = "missing", text = "-", icons = { { icon = 1, name = "x" } } },
    } }
    local t, role = UI.GridCell(row, { key = "INT", kind = "buff" })
    T.Eq(t, "-", "a missing cell never draws an icon, even if handed one")
    T.Eq(role, "bad", "and stays red")
end)

T.Case("RaidCheckUI.GridCell: a met cell draws its icons, a flask its icon and name", function()
    local UI = ns.RaidCheckUI
    local row = { name = "Ann", missing = {}, unknown = 0, cells = {
        INT = { status = "ok", text = "+", icons = { { icon = 135932, name = "Arcane Brilliance" } } },
        BLESS = { status = "ok", text = "Kings Might", icons = {
            { icon = 135995, name = "Kings" }, { icon = "Interface\\Icons\\X", name = "Might" } } },
        FLASK = { status = "ok", text = "Flask of the Titans", icons = { { icon = 134842, name = "Flask of the Titans" } } },
        FLASK2 = { status = "ok", text = "2 elixirs", icons = { { icon = 1, name = "A" }, { icon = 2, name = "B" } } },
    } }
    local text, role = UI.GridCell(row, { key = "INT", kind = "buff" })
    T.Eq(text, "|T135932:14:14|t", "the icon in place of the plus")
    T.Eq(role, "text", "untinted")
    T.Eq(UI.GridCell(row, { key = "BLESS", kind = "blessing" }), "|T135995:14:14|t|TInterface\\Icons\\X:14:14|t",
        "one icon per blessing, side by side with no gap")
    local flask, flaskRole = UI.GridCell(row, { key = "FLASK", kind = "flask" })
    T.Eq(flask:sub(1, 17), "|T134842:14:14|t ", "a flask's icon first")
    T.True(flask:find("Flask of the Titans|r", 1, true) ~= nil, "then its name, painted")
    T.Eq(flaskRole, "text", "the cell role cannot tint the icon")
    T.Eq(UI.GridCell(row, { key = "FLASK2", kind = "flask" }), "|T1:14:14|t|T2:14:14|t", "two elixirs: two icons")
    T.Eq(UI.IconText({ icons = { { icon = 7, name = "Seven" } } }, 12, true), "|T7:12:12|t Seven", "named, for the tooltip")
    T.Eq(UI.IconText({}, 12), nil, "no icons, nil")
    T.Eq(UI.ListColumns({ { key = "INT", label = "Int", kind = "buff" } })[2].kind, "buff", "the list column keeps its kind")
end)

--------------------------------------------------------------------------------
-- Eating: sat down to eat, no food buff yet
--------------------------------------------------------------------------------

local EATING = 433   -- "Food", the aura of sitting down to eat

T.Case("Eating: the eating aura is eating, not food and not missing", function()
    T.Eq(Auras.Lookup()[EATING].what, "eating", "a listed eating id")
    local s = Model.Classify(WithIcons({ FORT, 135987, "Power Word: Fortitude" }, { EATING, 134062, "Food" }))
    T.True(s.eating, "eating")
    T.Eq(s.food, nil, "eating is not a food buff")
    local status, text, label, icons = Cell(s, "FOOD", ALL)
    T.Eq(status, Model.EATING, "the food cell says eating")
    T.Eq(text, "eating", "in words, for any surface without icons")
    T.Eq(label, nil, "never called out")
    T.Eq(icons[1].icon, 134062, "the eating aura's icon")
    local rows = Model.Rows({ { guid = "g", name = "Ann" } }, { g = s }, nil,
        { columns = { ColumnByKey("FOOD") }, providers = ALL })
    T.Eq(#rows[1].missing, 0, "not on the missing list")
    T.Eq(rows[1].unknown, 0, "and not unknown")
    T.Eq(#Model.Callout(rows), 0, "so no callout")
end)

T.Case("Eating: Well Fed wins, a partial read still says eating", function()
    local fed = Model.Classify(Ids(EATING, WELL_FED))
    T.Eq((Cell(fed, "FOOD", ALL)), Model.OK, "eating with Well Fed already: has food")
    local partial = Model.Classify({ { secret = true }, { id = EATING } })
    T.Eq((Cell(partial, "FOOD", ALL)), Model.EATING, "eating is seen, so it is not unknown")
    local unlisted = Model.Classify(WithIcons({ 999101, 134062, "Essen" }, { 999102, 1, "Food" }))
    T.True(unlisted.eating, "an unlisted id is eating by the fork and knife icon or the name")
    local noIcon = Model.Classify(Ids(FORT, EATING))
    local status, _, _, icons = Cell(noIcon, "FOOD", ALL)
    T.Eq(status, Model.EATING, "eating with no icon from the client")
    T.Eq(icons, nil, "nothing to draw")
end)

-- A buff tea or smoothie shows only "Drink", the aura water shows, until Well Fed lands at
-- ten seconds.
local DRINK = 1137
local function Drinker(elapsed, ...)
    local list = Ids(FORT, ...)
    list[#list + 1] = { id = DRINK, icon = 132794, name = "Drink", elapsed = elapsed }
    return Model.Classify(list)
end

T.Case("Drinking: may be a buff tea until Well Fed is due, then it was water", function()
    local s = Drinker(9)
    local status, text, label, icons = Cell(s, "FOOD", ALL)
    T.Eq(status, Model.EATING, "nine seconds in: not missing yet")
    T.Eq(text, "drink", "and it says so")
    local rows = Model.Rows({ { guid = "g", name = "Ann" }, { guid = "h", name = "Bo" } },
        { g = s, h = Drinker(9, WELL_FED) }, nil, { columns = { ColumnByKey("FOOD") }, providers = ALL })
    T.Eq(Model.EatingCount(rows), 1, "one of the two is still waiting for Well Fed")
    T.Eq(label, nil, "never called out")
    T.Eq(icons[1].icon, 132794, "the drink's icon")
    T.Eq((Cell(Drinker(Model.DRINK_WINDOW), "FOOD", ALL)), Model.MISSING, "past the window with no Well Fed: water")
    T.Eq((Cell(Drinker(nil), "FOOD", ALL)), Model.EATING, "no times from the client: the benefit of the doubt")
    T.Eq((Cell(Drinker(9, WELL_FED), "FOOD", ALL)), Model.OK, "Well Fed wins")
    T.Eq(select(2, Cell(Drinker(20, EATING), "FOOD", ALL)), "eating", "eating as well: eating")
    local named = Model.Classify({ { id = 999103, name = "Drink", elapsed = 2 } })
    T.Eq((Cell(named, "FOOD", ALL)), Model.EATING, "an unlisted Drink counts by name")
    local wrapper = Model.Classify({ { id = 1249925, elapsed = 2 } })
    T.Eq(select(2, Cell(wrapper, "FOOD", ALL)), "eating", "a buff tea's own aura is certain, if the client shows it")
end)

T.Case("Drinking: DrinkRecheck is when the first drinker's window ends", function()
    T.Eq(Model.DrinkRecheck({ a = Drinker(2), b = Drinker(9) }), Model.DRINK_WINDOW - 9, "the soonest")
    T.Eq(Model.DrinkRecheck({ a = Drinker(20), b = Drinker(3, WELL_FED), c = Drinker(nil) }), nil, "nobody to wait for")
end)

T.Case("Data_Auras: the Well Fed of tea and smoothies is listed, whatever the client's language", function()
    for _, id in ipairs({ 1249907, 1249926, 1249927, 1248406 }) do
        T.Eq((Auras.Lookup()[id] or {}).what, "food", "Well Fed " .. id)
    end
end)

T.Case("OwnRead.Elapsed: from an aura's duration and end, nil when it cannot be known", function()
    T.Eq(ns.OwnRead.Elapsed(30, 121, 100), 9, "30 s long, 21 s left")
    T.Eq(ns.OwnRead.Elapsed(0, 0, 100), nil, "no duration")
    T.Eq(ns.OwnRead.Elapsed(nil, nil, 100), nil, "hidden")
end)

T.Case("RaidCheckUI.GridCell: eating draws the dimmed icon, or amber words", function()
    local UI = ns.RaidCheckUI
    local row = { name = "Ann", missing = {}, unknown = 0, cells = {
        FOOD = { status = "eating", text = "eating", icons = { { icon = 134062, name = "Food" } } },
        FOOD2 = { status = "eating", text = "eating" },
    } }
    local text, role = UI.GridCell(row, { key = "FOOD", kind = "food" })
    T.Eq(text, "|T134062:14:14:0:0:64:64:0:64:0:64:140:140:140|t", "the icon, tinted grey")
    T.Eq(role, "text", "the cell role cannot tint it")
    local words, wordsRole = UI.GridCell(row, { key = "FOOD2", kind = "food" })
    T.Eq(words, "eating", "no icon: the word")
    T.Eq(wordsRole, "warn", "in amber")
    T.Eq(select(2, UI.GridCell(row, { key = "name" })), "good", "eating is nothing missing")
end)

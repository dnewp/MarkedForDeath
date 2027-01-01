local addonName, ns = ...

--[[
Data_Auras: the raid buffs and consumables the raid check knows, by aura spell id.
Owned by lane C (raid check). Pure: no client call, ever.

On Forever an aura is matched by its spell id. A name is only a fallback for an aura whose
id is not listed here yet, and a fallback never makes anyone read as missing: it can only
turn a "missing" into a "has it". That is the Gift of Arthas lesson from Anniversary
(2026-09-14): an elixir the table did not know called one raider out at all eleven pulls.

Every id carries where it came from, so a wrong one can be traced:

    eui     EllesmereUI_BuffPresets.lua on the Forever client (FOREVER_BUFF_FAMILIES and the
            Forever consumables list), EllesmereUIAuraBuffReminders.lua (food ids, the Well
            Fed icon). All rights reserved: ids typed in, no code or layout copied.
    vuhdo   VuhDo/Flavors/Forever (Shadow Protection ranks). Ids only.
    client  The Forever client's own tables (build 71619): every item it has, the spell it
            casts and the buff that leaves. Checked against nine nights of raid logs.

Every other id was checked against the client too, 2026-12-31: Forever has no Blessing
of Salvation, Light or Sanctuary, and none of TBC's flasks, elixirs or food.

    Auras.BUFFS        the class buff columns, in grid order
    Auras.BLESSINGS    paladin blessings, single and greater as one label
    Auras.CONSUMABLES  [spellId] = { kind = "flask" | "elixir", name, src }
    Auras.FOOD         [spellId] = { name, src }; FOOD_ICONS and FOOD_NAMES are fallbacks
    Auras.EATING       spell ids of sitting down to eat; EATING_ICON and EATING_NAMES are fallbacks
    Auras.DRINKING     spell ids of drinking, water and buff tea alike; DRINKING_NAMES is the fallback
    Auras.IGNORED      [spellId] = name: consumables that are not raid preparation
    Auras.FALLBACK     name rules for an aura whose id is not listed
    Auras.Lookup()     spellId -> what it is, built once from the tables above
]]

ns.Auras = ns.Auras or {}
local Auras = ns.Auras

--------------------------------------------------------------------------------
-- Class buffs
--------------------------------------------------------------------------------

--[[
One column each. `classes` are who can cast it: a buff nobody present can cast is never
missing. `required = false` shows the column and never calls anyone out. `proven = true`
means a class is not enough to know the buff can be given (Divine Spirit is a talent, and
on Forever there is no inspect of talents), so it is required only once somebody in the
group is seen wearing it. `wants` are the classes with a use for it, everybody when absent:
Intellect on a warrior is nothing to call out. `say` is its name in a callout.
]]
local MANA = { DRUID = true, HUNTER = true, MAGE = true, PALADIN = true, PRIEST = true, SHAMAN = true, WARLOCK = true }

Auras.BUFFS = {
    { key = "INT", label = "Int", name = "Arcane Intellect", classes = { "MAGE" }, src = "eui",
      say = "Intellect", wants = MANA,
      ids = { 1459, 1460, 1461, 10156, 10157, 13326, 16876, 364161, 23028 } },
    { key = "MARK", label = "Mark", name = "Mark of the Wild", classes = { "DRUID" }, src = "eui",
      say = "Mark of the Wild",
      ids = { 1126, 5232, 5234, 5286, 5287, 6756, 8907, 8908, 9884, 9885, 16878, 24752,
              364163, 1291335, 1310503, 21849, 21850 } },
    { key = "FORT", label = "Fort", name = "Power Word: Fortitude", classes = { "PRIEST" }, src = "eui",
      say = "Fortitude",
      ids = { 1243, 1244, 1245, 2791, 10937, 10938, 10939, 10940, 13864, 23947, 23948,
              21562, 21564, 450086 } },
    { key = "SPIRIT", label = "Spirit", name = "Divine Spirit", classes = { "PRIEST" }, src = "eui",
      proven = true, say = "Spirit", wants = MANA,
      ids = { 14752, 14818, 14819, 16875, 27841, 27681 } },
    -- Shown, never required: on Anniversary it named about twenty people at every callout
    -- on fights where nobody needed it, and a line the raid learns to skip teaches it to
    -- skip the others too.
    { key = "SHADOW", label = "SProt", name = "Shadow Protection", classes = { "PRIEST" }, src = "vuhdo",
      required = false,
      ids = { 976, 10957, 10958, 27683 } },
}

--------------------------------------------------------------------------------
-- Blessings
--------------------------------------------------------------------------------

-- Which blessings someone carries is shown, never judged: the count expected is one per
-- paladin present, up to those the class has a use for. `wants` is who is asked about one:
-- Might only for the classes that always fight with weapons, since a talent tree cannot be
-- seen. 1213408 is the client's other copy of Kings.
-- "Blessing of Light" is the name of one spell here, 26650, and it does nothing.
Auras.BLESSING_CLASSES = { "PALADIN" }
Auras.BLESSINGS = {
    { key = "Kings", src = "eui", ids = { 20217, 1213408, 25898 } },
    { key = "Might", src = "eui", wants = { HUNTER = true, ROGUE = true, WARRIOR = true }, ids = { 19740, 19834, 19835, 19836, 19837, 19838, 25291, 25782, 25916 } },
    { key = "Wisdom", src = "eui", wants = MANA, ids = { 19742, 19850, 19852, 19853, 19854, 25290, 25894, 25918 } },
}

--------------------------------------------------------------------------------
-- Flasks, elixirs and food
--------------------------------------------------------------------------------

--[[
Forever has no battle and guardian elixirs: any elixirs stack, with each other and with a
flask (raid logs of 2026-12-16 and 12-23: a flask, Shadow Power, Greater Arcane Elixir and
Elixir of the Owl on one warlock, every pull).

Food: the dishes for one stat all give the same Well Fed, weakest to best, so which one
somebody ate is not known. A food buff one dish gives is named after the dish. Several are
not called Well Fed and share their name with other buffs, so those match by id only.
]]

-- GENERATED by scripts/mfd-consumables.py: begin
-- Client build 71619.
Auras.CONSUMABLES = {
    [17624] = { kind = "flask", name = "Flask of Petrification", src = "client" },
    [17626] = { kind = "flask", name = "Flask of the Titans", src = "client" },
    [17627] = { kind = "flask", name = "Flask of Distilled Wisdom", src = "client" },
    [17628] = { kind = "flask", name = "Flask of Supreme Power", src = "client" },
    [17629] = { kind = "flask", name = "Flask of Chromatic Resistance", src = "client" },
    [1293740] = { kind = "flask", name = "Flask of Natural Accuracy", src = "client" },
    [1293741] = { kind = "flask", name = "Flask of Natural Aggression", src = "client" },
    [1293742] = { kind = "flask", name = "Flask of Natural Precision", src = "client" },
    [1293743] = { kind = "flask", name = "Flask of Natural Swiftness", src = "client" },

    [673] = { kind = "elixir", name = "Elixir of Minor Defense", src = "client" },
    [2367] = { kind = "elixir", name = "Elixir of Minor Strength", src = "client" },
    [2374] = { kind = "elixir", name = "Elixir of Minor Agility", src = "client" },
    [2378] = { kind = "elixir", name = "Elixir of Minor Fortitude", src = "client" },
    [3160] = { kind = "elixir", name = "Elixir of Lesser Agility", src = "client" },
    [3164] = { kind = "elixir", name = "Elixir of Ogre Strength", src = "client" },
    [3166] = { kind = "elixir", name = "Elixir of Wisdom", src = "client" },
    [3219] = { kind = "elixir", name = "Minor Troll's Blood Elixir", src = "client" },
    [3220] = { kind = "elixir", name = "Elixir of Lesser Defense", src = "client" },
    [3222] = { kind = "elixir", name = "Lesser Troll's Blood Elixir", src = "client" },
    [3223] = { kind = "elixir", name = "Troll's Blood Elixir", src = "client" },
    [3593] = { kind = "elixir", name = "Elixir of Lesser Fortitude", src = "client" },
    [7844] = { kind = "elixir", name = "Elixir of Fire Power", src = "client" },
    [11328] = { kind = "elixir", name = "Elixir of Agility", src = "client" },
    [11334] = { kind = "elixir", name = "Elixir of Greater Agility", src = "client" },
    [11348] = { kind = "elixir", name = "Elixir of Greater Defense", src = "client" },
    [11349] = { kind = "elixir", name = "Elixir of Defense", src = "client" },
    [11371] = { kind = "elixir", name = "Gift of Arthas", src = "client" },
    [11390] = { kind = "elixir", name = "Arcane Elixir", src = "client" },
    [11396] = { kind = "elixir", name = "Elixir of Greater Intellect", src = "client" },
    [11405] = { kind = "elixir", name = "Elixir of Greater Strength", src = "client" },
    [11474] = { kind = "elixir", name = "Elixir of Shadow Power", src = "client" },
    [17038] = { kind = "elixir", name = "Winterfall Firewater", src = "client" },
    [17535] = { kind = "elixir", name = "Elixir of the Sages", src = "client" },
    [17537] = { kind = "elixir", name = "Elixir of Brute Force", src = "client" },
    [17538] = { kind = "elixir", name = "Elixir of the Mongoose", src = "client" },
    [17539] = { kind = "elixir", name = "Greater Arcane Elixir", src = "client" },
    [21920] = { kind = "elixir", name = "Elixir of Frost Power", src = "client" },
    [24361] = { kind = "elixir", name = "Major Troll's Blood Elixir", src = "client" },
    [24363] = { kind = "elixir", name = "Mageblood Elixir", src = "client" },
    [27652] = { kind = "elixir", name = "Bloodkelp Elixir of Resistance", src = "client" },
    [27653] = { kind = "elixir", name = "Bloodkelp Elixir of Dodging", src = "client" },
    [439959] = { kind = "elixir", name = "Lesser Arcane Elixir", src = "client" },
    [1245244] = { kind = "elixir", name = "Minor Arcane Elixir", src = "client" },
    [1245249] = { kind = "elixir", name = "Elixir of Minor Force", src = "client" },
    [1250918] = { kind = "elixir", name = "Elixir of Cunning", src = "client" },
    [1250920] = { kind = "elixir", name = "Elixir of the Phalanx", src = "client" },
    [1250922] = { kind = "elixir", name = "Minor Cleric's Elixir", src = "client" },
    [1250924] = { kind = "elixir", name = "Lesser Cleric's Elixir", src = "client" },
    [1250925] = { kind = "elixir", name = "Cleric's Elixir", src = "client" },
    [1250926] = { kind = "elixir", name = "Greater Cleric's Elixir", src = "client" },
    [1250928] = { kind = "elixir", name = "Elixir of Fortitude", src = "client" },
    [1250931] = { kind = "elixir", name = "Elixir of Greater Fortitude", src = "client" },
    [1250932] = { kind = "elixir", name = "Elixir of Wicked Regeneration", src = "client" },
    [1250940] = { kind = "elixir", name = "Elixir of the Owl", src = "client" },
    [1250941] = { kind = "elixir", name = "Elixir of Sages", src = "client" },
    [1250942] = { kind = "elixir", name = "Minor Mageblood Elixir", src = "client" },
    [1250944] = { kind = "elixir", name = "Lesser Mageblood Elixir", src = "client" },
    [1250948] = { kind = "elixir", name = "Greater Mageblood Elixir", src = "client" },
    [1250971] = { kind = "elixir", name = "Lesser Arcane Elixir", src = "client" },
    [1250972] = { kind = "elixir", name = "Elixir of Nature Power", src = "client" },
    [1250974] = { kind = "elixir", name = "Elixir of Minor Spirit", src = "client" },
    [1250976] = { kind = "elixir", name = "Elixir of Lesser Spirit", src = "client" },
    [1250978] = { kind = "elixir", name = "Elixir of Spirit", src = "client" },
    [1250979] = { kind = "elixir", name = "Elixir of Greater Spirit", src = "client" },
    [1250981] = { kind = "elixir", name = "Elixir of the Whale", src = "client" },
    [1250984] = { kind = "elixir", name = "Elixir of Strength", src = "client" },
    [1250985] = { kind = "elixir", name = "Elixir of Ferocity", src = "client" },
    [1250986] = { kind = "elixir", name = "Elixir of the Grizzly", src = "client" },
    [1250988] = { kind = "elixir", name = "Elixir of Lesser Intellect", src = "client" },
    [1250989] = { kind = "elixir", name = "Elixir of Intellect", src = "client" },
    [1310077] = { kind = "elixir", name = "Elixir of Holy Power", src = "client" },
    [1327736] = { kind = "elixir", name = "Elixir of Endless Intellect", src = "client" },
    [1327737] = { kind = "elixir", name = "Elixir of Endless Power", src = "client" },
    [1327738] = { kind = "elixir", name = "Elixir of Endless Healing", src = "client" },
    [1327751] = { kind = "elixir", name = "Elixir of Endless Rapidity", src = "client" },
    [1327753] = { kind = "elixir", name = "Elixir of Endless Opportunity", src = "client" },
    [1328032] = { kind = "elixir", name = "Elixir of Endless Mana", src = "client" },
}

-- Consumables that are not raid preparation: worn, they count for nothing and are never
-- reported as unlisted.
Auras.IGNORED = {
    [16591] = "Noggenfogger Elixir",
    [16593] = "Noggenfogger Elixir",
    [16595] = "Noggenfogger Elixir",
    [1328118] = "Elixir of Endless Growth",
    [1328127] = "Elixir of Endless Experience",
}

Auras.FOOD = {
    [18125] = { name = "Blessed Sunfruit", src = "client" },
    [18141] = { name = "Blessed Sunfruit Juice", src = "client" },
    [18191] = { name = "Windblossom Berries", src = "client" },
    [19705] = { name = "Well Fed", src = "client" },
    [19710] = { name = "Clamlette Surprise", src = "client" },
    [23697] = { name = "Bottled Alterac Spring Water", src = "client" },
    [25661] = { name = "Dirge's Kickin' Chimaerok Chops", src = "client" },
    [27720] = { name = "Buttermilk Delight", src = "client" },
    [27721] = { name = "Very Berry Cream", src = "client" },
    [27722] = { name = "Sweet Surprise", src = "client" },
    [27723] = { name = "Dark Desire", src = "client" },
    [29006] = { name = "Bubbly Beverage", src = "client" },
    [29040] = { name = "Fizzy Energy Drink", src = "client" },
    [29332] = { name = "Fire-toasted Bun", src = "client" },
    [29333] = { name = "Midsummer Sausage", src = "client" },
    [29334] = { name = "Toasted Smorc", src = "client" },
    [29335] = { name = "Elderberry Pie", src = "client" },
    [470361] = { name = "Darkclaw Bisque", src = "client" },
    [470367] = { name = "Smoked Redgill", src = "client" },
    [1225778] = { name = "Prowler Steak", src = "client" },
    [1225779] = { name = "Filet o' Flank", src = "client" },
    [1225780] = { name = "Sunrise Omelette", src = "client" },
    [1248406] = { name = "Well Fed", src = "client" },
    [1248420] = { name = "Well Fed", src = "client" },
    [1248421] = { name = "Well Fed", src = "client" },
    [1248422] = { name = "Well Fed", src = "client" },
    [1248688] = { name = "Westfall Stew", src = "client" },
    [1249519] = { name = "Well Fed", src = "client" },
    [1249520] = { name = "Well Fed", src = "client" },
    [1249521] = { name = "Well Fed", src = "client" },
    [1249523] = { name = "Well Fed", src = "client" },
    [1249907] = { name = "Goldthorn Tea", src = "client" },
    [1249926] = { name = "Well Fed", src = "client" },
    [1249927] = { name = "Well Fed", src = "client" },
    [1294007] = { name = "Sweetpaw Jam", src = "client" },
    [1319310] = { name = "Plated Armorfish", src = "client" },
}
-- GENERATED by scripts/mfd-consumables.py: end

-- Well Fed in the client with no dish that gives it yet.
for _, id in ipairs({ 1225782, 1283082, 1302064 }) do
    Auras.FOOD[id] = { name = "Well Fed", src = "client" }
end

-- The icons only food buffs wear: Forever's own Well Fed, and the classic ones.
Auras.FOOD_ICONS = { [133943] = true, [136000] = true }
Auras.FOOD_NAMES = { ["Well Fed"] = true }

-- Sitting down to eat: every spell the client (build 71427, SpellName and SpellMisc) calls
-- "Food" or "Refreshment", plain and buff food alike. It is not a food buff: the grid shows
-- it as eating, not as has-food and not as missing, since Well Fed comes after about ten
-- seconds of eating. Nearly all of them wear the fork and knife icon, 134062, which with the
-- names catches one not listed. The last 13 are "Nutritious Drink", the spell a buff tea or
-- smoothie casts: its flags say hidden, so it is here only in case the client does show it.
Auras.EATING = {
    433, 434, 435, 1127, 1129, 1131, 2639, 5004, 5005, 5006, 5007, 6410, 7737, 10256, 10257,
    18229, 18230, 18231, 18232, 18233, 18234, 22731, 24005, 24707, 24800, 24869, 25660, 25695,
    25700, 25702, 25886, 25888, 26260, 26401, 26472, 26474, 28616, 29008, 29073, 167152,
    446713, 470362, 470369, 1225769, 1225771, 1225772, 1225774, 1226808,
    1249906, 1249914, 1249915, 1249916, 1249917, 1249918, 1249919, 1249920, 1249921, 1249922,
    1249923, 1249924, 1249925,
}
Auras.EATING_ICON = 134062
Auras.EATING_NAMES = { ["Food"] = true, ["Refreshment"] = true }

-- Drinking: every spell the client (build 71619) calls "Drink". A buff tea or smoothie shows
-- the same aura as plain water, then gives Well Fed at ten seconds, so for the first
-- RaidCheckModel.DRINK_WINDOW seconds a drinker may be about to get it.
Auras.DRINKING = {
    430, 431, 432, 1133, 1135, 1137, 10250, 22734, 24355, 25696, 26261, 26402, 26473, 26475,
    29007, 446714, 468767, 1330734,
}
Auras.DRINKING_NAMES = { ["Drink"] = true }

--------------------------------------------------------------------------------
-- Name fallbacks for unlisted ids
--------------------------------------------------------------------------------

--[[
Only for an aura whose id is in no table above. A match counts the aura as held and puts
its name on the unlisted list (/mfd auras), so the id can be added here.
`names` are elixir buffs whose name does not say "Elixir" (Gift of Arthas). A buff name
shared with something else (Mageblood Elixir's is "Mana Regeneration") is never
listed: that one is matched by id or not at all.
]]
Auras.FALLBACK = {
    flaskPrefix = "Flask of ",
    elixirWord = "Elixir",
    names = {
        ["Gift of Arthas"] = true,
        ["Greater Agility"] = true,
        ["Greater Intellect"] = true,
        ["Greater Strength"] = true,
        ["Greater Armor"] = true,
        ["Winterfall Firewater"] = true,
    },
}

--------------------------------------------------------------------------------
-- Lookup
--------------------------------------------------------------------------------

--[[
Returns ids, problems. `ids` maps every listed spell id to what it is:
    { what = "buff", key }  { what = "blessing", key }  { what = "flask" | "elixir", name }
    { what = "food", name }  { what = "eating" }  { what = "drinking" }
    { what = "ignored", name }
`problems` lists every id claimed twice, as text. Built from `data` (Auras by default),
so a case hands in its own tables.
]]
function Auras.Index(data)
    data = data or Auras
    local ids, problems = {}, {}
    local function Claim(id, entry, owner)
        if ids[id] then
            problems[#problems + 1] = string.format("%d is in %s and %s", id, ids[id].owner, owner)
            return
        end
        entry.owner = owner
        ids[id] = entry
    end
    for _, buff in ipairs(data.BUFFS or {}) do
        for _, id in ipairs(buff.ids) do Claim(id, { what = "buff", key = buff.key }, "buff " .. buff.key) end
    end
    for _, blessing in ipairs(data.BLESSINGS or {}) do
        for _, id in ipairs(blessing.ids) do
            Claim(id, { what = "blessing", key = blessing.key }, "blessing " .. blessing.key)
        end
    end
    for id, c in pairs(data.CONSUMABLES or {}) do
        Claim(id, { what = c.kind, name = c.name }, c.kind .. " " .. c.name)
    end
    for id, f in pairs(data.FOOD or {}) do
        Claim(id, { what = "food", name = f.name }, "food " .. f.name)
    end
    for _, id in ipairs(data.EATING or {}) do
        Claim(id, { what = "eating" }, "eating")
    end
    for _, id in ipairs(data.DRINKING or {}) do
        Claim(id, { what = "drinking" }, "drinking")
    end
    for id, name in pairs(data.IGNORED or {}) do
        Claim(id, { what = "ignored", name = name }, "ignored " .. name)
    end
    table.sort(problems)
    return ids, problems
end

local index

-- The index of the shipped tables, built on first use.
function Auras.Lookup()
    if not index then index = Auras.Index(Auras) end
    return index
end

-- The buff column definition for `key`, or nil.
function Auras.Buff(key)
    for _, buff in ipairs(Auras.BUFFS) do
        if buff.key == key then return buff end
    end
    return nil
end

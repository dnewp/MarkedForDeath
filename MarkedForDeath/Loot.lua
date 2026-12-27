local addonName, ns = ...

--[[
Loot: reads the raid loot tables (Data_Loot.lua) for the Loot tab and the master looter.
Pure: no client call, ever. Every function takes the data it reads as its last argument and
falls back to the bundled ns.LootData, so a case can hand in its own.

    Loot.CanUse(classFile, item, data)  -> true, false, or nil when the item's type is unknown
    Loot.Instances(data, list)          -> { { id, name, kind } } the raids the data lists, by name
    Loot.Bosses(instanceId, data)       -> { { key, name, kind, enc, npc, count } } in the data's
                                           order; count is the drops listed (Unassigned's includes
                                           the shared bucket)
    Loot.ForBoss(instanceId, key, classFile, data)
                                        -> { { id, item, st, src, cf, note, chance, usable } }, hidden; with a
                                           class, rows that class cannot use are left out (unknown
                                           stays) and counted in hidden
    Loot.TierGrid(slot, data)           -> { { set, class, role, setName, raidItem, craftedItem, boss } }
    Loot.RollPattern(format)            -> a Lua pattern for the client's RANDOM_ROLL_RESULT
    Loot.ParseRoll(text, pattern)       -> { who, roll, min, max } or nil

The class words are the client's class file names ("MAGE"). The proficiencies are what each
class can train by level 60 on a classic ruleset.
]]

ns.Loot = ns.Loot or {}
local Loot = ns.Loot

-- Armor each class wears.
Loot.CLASS_ARMOR = {
    cloth = { WARRIOR = true, PALADIN = true, HUNTER = true, ROGUE = true, PRIEST = true, SHAMAN = true,
        MAGE = true, WARLOCK = true, DRUID = true },
    leather = { WARRIOR = true, PALADIN = true, HUNTER = true, ROGUE = true, SHAMAN = true, DRUID = true },
    mail = { WARRIOR = true, PALADIN = true, HUNTER = true, SHAMAN = true },
    plate = { WARRIOR = true, PALADIN = true },
}

-- Weapon types each class can train: "both" for one- and two-handed, "1h" for one-handed only.
Loot.CLASS_WEAPONS = {
    WARRIOR = { axe = "both", mace = "both", sword = "both", dagger = "1h", fist = "1h", polearm = "both",
        staff = "both", bow = "both", crossbow = "both", gun = "both", thrown = "both" },
    PALADIN = { axe = "both", mace = "both", sword = "both", polearm = "both" },
    HUNTER = { axe = "both", sword = "both", dagger = "1h", fist = "1h", polearm = "both", staff = "both",
        bow = "both", crossbow = "both", gun = "both", thrown = "both" },
    ROGUE = { dagger = "1h", fist = "1h", mace = "1h", sword = "1h", bow = "both", crossbow = "both",
        gun = "both", thrown = "both" },
    PRIEST = { mace = "1h", dagger = "1h", staff = "both", wand = "both" },
    SHAMAN = { axe = "both", mace = "both", dagger = "1h", fist = "1h", staff = "both" },
    MAGE = { sword = "1h", dagger = "1h", staff = "both", wand = "both" },
    WARLOCK = { sword = "1h", dagger = "1h", staff = "both", wand = "both" },
    DRUID = { mace = "both", dagger = "1h", fist = "1h", staff = "both" },
}

Loot.RELIC = { libram = "PALADIN", totem = "SHAMAN", idol = "DRUID" }
Loot.SHIELD = { WARRIOR = true, PALADIN = true, SHAMAN = true }
-- Off-hand weapons need dual wield.
Loot.DUAL_WIELD = { WARRIOR = true, ROGUE = true, HUNTER = true }

-- Slots anyone can wear whatever the item is made of.
local ANYONE = { neck = true, back = true, finger = true, trinket = true, holdable = true, shirt = true,
    tabard = true, bag = true, recipe = true, quest = true, other = true, token = true }
local ARMOR_SLOTS = { head = true, shoulder = true, chest = true, wrist = true, hands = true, waist = true,
    legs = true, feet = true }
local WEAPON_SLOTS = { ["1h"] = "1h", mainhand = "1h", offhand = "1h", ["2h"] = "2h", ranged = "2h", thrown = "2h" }

local function SetClass(setId, data)
    for _, t in ipairs(data.tier or {}) do
        if t.set == setId then return t.class end
    end
end

function Loot.CanUse(classFile, item, data)
    data = data or ns.LootData
    if type(classFile) ~= "string" or type(item) ~= "table" then return nil end
    if item.set then
        local owner = SetClass(item.set, data)
        if owner and owner ~= classFile then return false end
    end
    -- A class-restricted item (a tier token, a class cloak) lists its classes in `c`.
    if type(item.c) == "table" then
        local listed = false
        for _, c in ipairs(item.c) do
            if c == classFile then listed = true break end
        end
        if not listed then return false end
    end
    local slot, kind = item.s, item.t
    if slot == nil then return nil end
    if ANYONE[slot] then return true end
    if slot == "shield" then return Loot.SHIELD[classFile] == true end
    if slot == "relic" then
        local owner = kind and Loot.RELIC[kind]
        if not owner then return nil end
        return owner == classFile
    end
    if ARMOR_SLOTS[slot] then
        local wearers = kind and Loot.CLASS_ARMOR[kind]
        if not wearers then return nil end
        return wearers[classFile] == true
    end
    local hands = WEAPON_SLOTS[slot]
    if hands then
        if kind == nil then return nil end
        if kind == "fishing" then return true end
        local skills = Loot.CLASS_WEAPONS[classFile]
        if not skills then return nil end
        local skill = skills[kind]
        if not skill then return false end
        if hands == "2h" and skill ~= "both" and slot ~= "ranged" and slot ~= "thrown" then return false end
        if slot == "offhand" and not Loot.DUAL_WIELD[classFile] then return false end
        return true
    end
    return nil
end

function Loot.Instances(data, list)
    data = data or ns.LootData
    list = list or (ns.Instances and ns.Instances.list) or {}
    local out = {}
    for id in pairs(data.drops or {}) do
        local entry = list[id]
        out[#out + 1] = { id = id, name = entry and entry.name or ("Instance " .. id),
            kind = entry and entry.kind or "raid" }
    end
    table.sort(out, function(a, b) return a.name < b.name end)
    return out
end

-- The shared buckets that list this instance (the raid tier, for Hyjal and Barrow).
local function SharedFor(instanceId, data)
    local out = {}
    for _, bucket in ipairs(data.shared or {}) do
        for _, id in ipairs(bucket.instances or {}) do
            if id == instanceId then out[#out + 1] = bucket end
        end
    end
    return out
end

function Loot.Bosses(instanceId, data)
    data = data or ns.LootData
    local out = {}
    for i, row in ipairs((data.drops or {})[instanceId] or {}) do
        local count = #(row.items or {})
        if row.kind == "unassigned" then
            for _, bucket in ipairs(SharedFor(instanceId, data)) do count = count + #(bucket.items or {}) end
        end
        out[i] = { key = i, name = row.boss, kind = row.kind, enc = row.enc, npc = row.npc, count = count }
    end
    return out
end

function Loot.ForBoss(instanceId, key, classFile, data)
    data = data or ns.LootData
    local row = ((data.drops or {})[instanceId] or {})[key]
    if not row then return {}, 0 end
    local entries = {}
    for _, it in ipairs(row.items) do entries[#entries + 1] = it end
    if row.kind == "unassigned" then
        for _, bucket in ipairs(SharedFor(instanceId, data)) do
            for _, it in ipairs(bucket.items) do entries[#entries + 1] = it end
        end
    end
    local out, hidden = {}, 0
    for _, it in ipairs(entries) do
        local item = data.items[it[1]] or {}
        local usable
        if classFile then usable = Loot.CanUse(classFile, item, data) end
        if usable == false then
            hidden = hidden + 1
        else
            out[#out + 1] = { id = it[1], item = item, st = it.st, src = it.src, cf = it.cf, note = it.note,
                chance = it.chance, usable = usable }
        end
    end
    return out, hidden
end

-- The boss whose list names this item, or nil while it is unassigned.
local function BossOf(itemId, data)
    for _, rows in pairs(data.drops or {}) do
        for _, row in ipairs(rows) do
            if row.kind == "boss" then
                for _, it in ipairs(row.items) do
                    if it[1] == itemId then return row.boss end
                end
            end
        end
    end
end

-- The boss that drops an item, for the Wishlist view; nil while it is unassigned.
function Loot.BossOfItem(itemId, data)
    return BossOf(itemId, data or ns.LootData)
end

function Loot.TierGrid(slot, data)
    data = data or ns.LootData
    local out = {}
    for _, t in ipairs(data.tier or {}) do
        local raidItem = t.raid and t.raid[slot]
        out[#out + 1] = { set = t.set, class = t.class, role = t.role, setName = t.name, raidItem = raidItem,
            craftedItem = t.crafted and t.crafted[slot], boss = raidItem and BossOf(raidItem, data) }
    end
    return out
end

--------------------------------------------------------------------------------
-- Roll lines (lifted from MFDProbe's Loot.lua, where the probe proves them in game)
--------------------------------------------------------------------------------

-- RANDOM_ROLL_RESULT is "%s rolls %d (%d-%d)" in English. Every pattern-special character
-- is escaped first, then each %s becomes a name capture and each %d a number capture.
-- Positional forms ("%1$s") are read the same way. nil when the format is not text.
function Loot.RollPattern(format)
    if type(format) ~= "string" or format == "" then return nil end
    local p = format:gsub("([%(%)%.%[%]%*%+%-%?%^%$])", "%%%1")
    -- Markers first, captures last, so a capture's own "%d" is never read as a token.
    p = p:gsub("%%%d%%%$s", "\1"):gsub("%%%d%%%$d", "\2")
    p = p:gsub("%%s", "\1"):gsub("%%d", "\2")
    p = p:gsub("\1", "(.+)"):gsub("\2", "(%%d+)")
    return "^" .. p .. "$"
end

-- A roll line read with that pattern: { who, roll, min, max } or nil. The caller has
-- already made sure the text is plain.
function Loot.ParseRoll(text, pattern)
    if type(text) ~= "string" or type(pattern) ~= "string" then return nil end
    local who, roll, low, high = text:match(pattern)
    if not who then return nil end
    roll, low, high = tonumber(roll), tonumber(low), tonumber(high)
    if not (roll and low and high) then return nil end
    return { who = who, roll = roll, min = low, max = high }
end

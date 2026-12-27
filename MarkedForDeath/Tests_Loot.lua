local addonName, ns = ...

--[[
Tests_Loot: cases for the loot model (Loot.lua) and the generated loot data (Data_Loot.lua).
Cases that need their own data build a small table; the rest read the bundled data.
]]

local T = ns.Tests
local Loot = ns.Loot

T.Case("Loot.CanUse: armor, weapons, relics and slots anyone can wear", function()
    T.Eq(Loot.CanUse("MAGE", { s = "chest", t = "cloth" }), true, "cloth on a mage")
    T.Eq(Loot.CanUse("MAGE", { s = "chest", t = "leather" }), false, "leather is not for a mage")
    T.Eq(Loot.CanUse("HUNTER", { s = "legs", t = "mail" }), true, "mail on a hunter")
    T.Eq(Loot.CanUse("DRUID", { s = "legs", t = "mail" }), false, "mail is not for a druid")
    T.Eq(Loot.CanUse("PALADIN", { s = "head", t = "plate" }), true, "plate on a paladin")
    T.Eq(Loot.CanUse("ROGUE", { s = "2h", t = "axe" }), false, "no axes for a rogue")
    T.Eq(Loot.CanUse("ROGUE", { s = "1h", t = "sword" }), true, "a one-hand sword for a rogue")
    T.Eq(Loot.CanUse("ROGUE", { s = "2h", t = "sword" }), false, "but not a two-hand one")
    T.Eq(Loot.CanUse("WARRIOR", { s = "ranged", t = "wand" }), false, "no wands for a warrior")
    T.Eq(Loot.CanUse("PRIEST", { s = "ranged", t = "wand" }), true, "a wand for a priest")
    T.Eq(Loot.CanUse("DRUID", { s = "relic", t = "idol" }), true, "an idol for a druid")
    T.Eq(Loot.CanUse("SHAMAN", { s = "relic", t = "idol" }), false, "not for a shaman")
    T.Eq(Loot.CanUse("SHAMAN", { s = "shield" }), true, "shields for a shaman")
    T.Eq(Loot.CanUse("MAGE", { s = "shield" }), false, "not for a mage")
    T.Eq(Loot.CanUse("PRIEST", { s = "finger" }), true, "a ring for anyone")
    T.Eq(Loot.CanUse("WARRIOR", { s = "back", t = "cloth" }), true, "a cloak for anyone")
    T.Eq(Loot.CanUse("MAGE", { s = "holdable" }), true, "an off-hand item for anyone")
    T.Eq(Loot.CanUse("WARLOCK", { s = "recipe" }), true, "recipes are not class gear")
    T.Eq(Loot.CanUse("PRIEST", { v = "hidden" }), nil, "a hidden item's type is unknown")
    T.Eq(Loot.CanUse("PRIEST", { s = "head" }), nil, "a head piece with no armor type is unknown")
    T.Eq(Loot.CanUse(nil, { s = "head", t = "cloth" }), nil, "no class, no answer")
end)

T.Case("Loot.CanUse: a tier piece belongs to its set's class", function()
    local data = { tier = { { set = 2099, class = "ROGUE" } } }
    T.Eq(Loot.CanUse("MAGE", { s = "chest", t = "leather", set = 2099 }, data), false, "a rogue set piece on a mage")
    T.Eq(Loot.CanUse("DRUID", { s = "chest", t = "leather", set = 2099 }, data), false, "or on a druid, who wears leather")
    T.Eq(Loot.CanUse("ROGUE", { s = "chest", t = "leather", set = 2099 }, data), true, "a rogue can")
end)

T.Case("Loot.CanUse: a class list limits an item, a tier token included", function()
    local token = { s = "token", c = { "HUNTER", "MAGE", "DRUID" } }
    T.Eq(Loot.CanUse("MAGE", token), true, "a Warden token for a mage")
    T.Eq(Loot.CanUse("WARRIOR", token), false, "not for a warrior")
    local cloak = { s = "back", c = { "SHAMAN", "DRUID" } }
    T.Eq(Loot.CanUse("SHAMAN", cloak), true, "a class cloak for a shaman")
    T.Eq(Loot.CanUse("ROGUE", cloak), false, "not for a rogue, though anyone wears a cloak")
    T.Eq(Loot.CanUse("PRIEST", { s = "chest", t = "plate", c = { "PRIEST" } }), false, "the armor still counts")
end)

-- A small data set: Onyxia, and two raids that share a tier bucket.
local function Data()
    return {
        items = {
            [1] = { n = "Cloth Robe", s = "chest", t = "cloth", v = "yes" },
            [2] = { n = "Plate Helm", s = "head", t = "plate", v = "yes" },
            [3] = { v = "hidden" },
            [4] = { n = "Gone Dagger", s = "1h", t = "dagger", v = "deleted" },
            [5] = { s = "chest", t = "cloth", set = 9, v = "hidden" },
        },
        drops = {
            [249] = { { boss = "Onyxia", kind = "boss", items = { { 1, st = "seen", src = "wowhead-1211", chance = 14.29 },
                { 2, st = "listed", src = "datamine-70888" }, { 3, st = "listed", src = "datamine-art", note = "why it is here" },
                { 4, st = "removed", src = "datamine-70888" } } } },
            [3052] = { { boss = "Chillhowl", kind = "boss", items = {} },
                { boss = "Trash", kind = "trash", items = {} },
                { boss = "Unassigned", kind = "unassigned", items = {} } },
            [2981] = { { boss = "The Wild King", kind = "boss", enc = 3349, items = {} },
                { boss = "Unassigned", kind = "unassigned", items = {} } },
        },
        shared = { { key = "raidtier", name = "Raid tier", instances = { 2981, 3052 },
            items = { { 5, st = "listed", src = "datamine-70888" } } } },
        tier = { { set = 9, name = "Test Regalia", class = "MAGE", role = "caster dps",
            raid = { chest = 5 }, crafted = {} } },
    }
end

T.Case("Loot.ForBoss: the class filter keeps unknown types and removed rows", function()
    local data = Data()
    local rows, hidden = Loot.ForBoss(249, 1, "MAGE", data)
    T.Eq(hidden, 1, "one row held back, and counted")
    local ids = {}
    for _, r in ipairs(rows) do ids[#ids + 1] = r.id end
    T.Eq(table.concat(ids, ","), "1,3,4", "the plate helm is filtered, the hidden item and removed dagger stay")
    T.Eq(rows[2].usable, nil, "the hidden item says its type is unknown")
    T.Eq(rows[3].st, "removed", "the removed row is marked")
    T.Eq(rows[2].note, "why it is here", "a note rides along")
    T.Eq(rows[1].chance, 14.29, "and a drop chance")
    T.Eq(rows[2].chance, nil, "none when not known")
    T.Eq(#Loot.ForBoss(249, 1, nil, data), 4, "no class: every row")
    T.Eq(select(2, Loot.ForBoss(249, 1, nil, data)), 0, "and none held back")
    T.Eq(#Loot.ForBoss(249, 9, nil, data), 0, "a boss that is not there: nothing")
    T.Eq(#Loot.ForBoss(999, 1, nil, data), 0, "an instance that is not there: nothing")
end)

T.Case("Loot.Bosses: bosses, then trash, then unassigned with the shared raid tier in it", function()
    local data = Data()
    local bosses = Loot.Bosses(3052, data)
    T.Eq(#bosses, 3, "three rows")
    T.Eq(bosses[1].name, "Chillhowl", "the boss first")
    T.Eq(bosses[2].kind, "trash", "then trash")
    T.Eq(bosses[3].kind, "unassigned", "then unassigned")
    local rows = Loot.ForBoss(3052, bosses[3].key, nil, data)
    T.Eq(#rows, 1, "the shared tier piece shows under Barrow's unassigned")
    T.Eq(rows[1].id, 5, "the right one")
    T.Eq(#Loot.ForBoss(2981, 2, nil, data), 1, "and under Hyjal's")
    T.Eq(Loot.Bosses(2981, data)[1].enc, 3349, "the encounter id comes along")
    T.Eq(bosses[1].count, 0, "a boss with nothing listed counts none")
    T.Eq(bosses[3].count, 1, "Unassigned counts the shared bucket")
    T.Eq(Loot.Bosses(249, data)[1].count, 4, "Onyxia counts her four")
end)

T.Case("Loot.Instances: the raids the data lists, by name", function()
    local list = Loot.Instances(Data(), {
        [249] = { name = "Onyxia's Lair", kind = "raid" },
        [2981] = { name = "Hyjal Summit", kind = "raid" },
        [3052] = { name = "Barrow Deeps", kind = "raid" },
    })
    T.Eq(#list, 3, "three raids")
    T.Eq(list[1].name, "Barrow Deeps", "by name")
    T.Eq(list[3].name, "Onyxia's Lair", "Onyxia last")
    T.Eq(Loot.Instances(Data(), {})[1].name, "Instance 249", "an instance the list lacks keeps its id")
end)

T.Case("Loot.TierGrid: one row per set, with the boss once seen", function()
    local data = Data()
    data.drops[2981][1].items = { { 5, st = "seen", src = "capture" } }
    local rows = Loot.TierGrid("chest", data)
    T.Eq(#rows, 1, "one set")
    T.Eq(rows[1].raidItem, 5, "its chest")
    T.Eq(rows[1].boss, "The Wild King", "and who dropped it")
    T.Eq(rows[1].craftedItem, nil, "no crafted chest")
    T.Eq(Loot.TierGrid("legs", data)[1].raidItem, nil, "a slot the set lacks")
end)

T.Case("Data_Loot: the bundled tables hold together", function()
    local data = ns.LootData
    T.Eq(#data.tier, 18, "eighteen tier sets")
    for _, slot in ipairs({ "chest", "head" }) do
        local rows = Loot.TierGrid(slot)
        T.Eq(#rows, 18, slot .. ": a row per set")
        for _, r in ipairs(rows) do
            T.True(r.raidItem ~= nil, slot .. ": every set has a raid piece (" .. r.setName .. ")")
            T.Eq(r.craftedItem, nil, slot .. ": raid only")
        end
    end
    for _, r in ipairs(Loot.TierGrid("legs")) do
        T.True(r.craftedItem ~= nil, "legs: a crafted piece for " .. r.setName)
    end
    local classes, druid = {}, {}
    for _, t in ipairs(data.tier) do
        classes[t.class] = true
        if t.class == "DRUID" then druid[#druid + 1] = t.set end
    end
    local n = 0
    for _ in pairs(classes) do n = n + 1 end
    T.Eq(n, 9, "all nine classes")
    T.Eq(#druid, 4, "four druid sets")
    -- Every drop names an item that exists.
    for inst, rows in pairs(data.drops) do
        for _, row in ipairs(rows) do
            for _, it in ipairs(row.items) do
                T.True(data.items[it[1]] ~= nil, string.format("item %d in %d exists", it[1], inst))
            end
        end
    end
    local ony = Loot.ForBoss(249, 1)
    local removed = 0
    for _, r in ipairs(ony) do if r.st == "removed" then removed = removed + 1 end end
    T.Eq(removed, 2, "Vis'kag and Sapphiron Drape are removed")
    for _, bucket in ipairs(data.shared) do
        for _, it in ipairs(bucket.items) do
            T.True(data.items[it[1]] ~= nil, string.format("shared item %d exists", it[1]))
        end
    end
    -- The tier tokens: in the shared bucket until Wowhead names their boss.
    local tokens = 0
    for id, item in pairs(data.items) do
        if item.s == "token" then
            tokens = tokens + 1
            T.True(type(item.c) == "table" and #item.c == 3, "token " .. id .. " names its three classes")
        end
    end
    T.Eq(tokens, 18, "eighteen tier tokens")
    -- Raids only: dungeon loot lives on the site.
    local raids = { [249] = true, [2981] = true, [3052] = true }
    for inst in pairs(data.drops) do T.True(raids[inst] == true, "instance " .. inst .. " is a raid") end
    -- Wowhead's boss drops sit on their boss as seen, and nowhere unassigned or on trash. A boss
    -- only Wowhead's prot warrior BiS guide names stays likely and says so.
    local wowhead = { ["wowhead-1220"] = true, ["wowhead-1213"] = true, ["wowhead-1211"] = true }
    local guideNote = "Boss from Wowhead's Forever prot warrior BiS guide (2026-12-20), not a Wowhead tooltip."
    local onBoss, elsewhere, chances, guided = {}, {}, 0, 0
    for inst in pairs(raids) do
        for _, row in ipairs(data.drops[inst]) do
            for _, it in ipairs(row.items) do
                if row.kind == "boss" and wowhead[it.src] then
                    if it.st == "likely" then
                        guided = guided + 1
                        T.Eq(it.note, guideNote, "a guide-only boss says so: " .. it[1])
                        T.True(it.chance == nil, "and has no drop chance: " .. it[1])
                    else
                        T.Eq(it.st, "seen", "a Wowhead boss drop is seen")
                    end
                    onBoss[it[1]] = true
                    if it.chance then
                        chances = chances + 1
                        T.True(it.chance > 0 and it.chance <= 100, "a chance is a percent: " .. it[1])
                    end
                elseif row.kind ~= "boss" then
                    elsewhere[it[1]] = true
                end
                T.True(it.src ~= "wcl-1210", "no Warcraft Logs guesses are left")
            end
        end
    end
    for _, bucket in ipairs(data.shared) do
        for _, it in ipairs(bucket.items) do elsewhere[it[1]] = true end
    end
    local placed = 0
    for id in pairs(onBoss) do
        placed = placed + 1
        T.True(not elsewhere[id], "item " .. id .. " left Unassigned, Trash and the shared bucket")
    end
    T.True(placed > 300, "most raid drops have a boss (" .. placed .. ")")
    T.True(chances > 280, "most have a drop chance (" .. chances .. ")")
    T.Eq(guided, 3, "three guide-only items sit on a boss")
    -- Wowhead 2026-12-20: Barrow's bosses have their drops, the corrupted shards with them.
    local function bossRows(inst, name)
        for i, b in ipairs(Loot.Bosses(inst)) do
            if b.name == name then return Loot.ForBoss(inst, i) end
        end
        return {}
    end
    local function under(inst, name, id)
        for _, r in ipairs(bossRows(inst, name)) do if r.id == id then return r end end
    end
    local shard = under(3052, "Amethrax", 277179)
    T.True(shard ~= nil and shard.chance == 90.82 and shard.src == "wowhead-1220", "Amethrax's shard at 90.82%")
    T.True(under(2981, "Ancient of Decay", 272403) ~= nil, "Valiant's Waistguard under Ancient of Decay")
    T.True(under(3052, "Well of Sorrow", 278930) ~= nil, "Stillwater Striders under Well of Sorrow")
    for _, b in ipairs(Loot.Bosses(3052)) do T.True(b.name ~= "Umbrinoth", "Umbrinoth is not released") end
    -- Sonya Darkhollow on Wowhead is MFD's Sonya Darkhallow: the three Corrupted Leggings
    -- tokens are hers, likely, from Wowhead's guide and not a tooltip.
    for _, id in ipairs({ 279037, 279038, 279039 }) do
        local leg = under(3052, "Sonya Darkhallow", id)
        T.True(leg ~= nil and leg.st == "likely" and leg.note == guideNote, "Corrupted Leggings " .. id .. " on Sonya")
    end
    -- Barrow's Unassigned: Umbrinoth's two items and the two whose boss is not confirmed.
    local unassigned = {}
    for _, row in ipairs(data.drops[3052]) do
        if row.kind == "unassigned" then
            for _, it in ipairs(row.items) do unassigned[it[1]] = it end
        end
    end
    for _, id in ipairs({ 278988, 278970 }) do
        local it = unassigned[id]
        T.True(it ~= nil and it.st == "likely" and it.note == "Wowhead lists Umbrinoth, a boss not released yet.",
            "Umbrinoth's item " .. id .. " is in Barrow's Unassigned")
    end
    for _, id in ipairs({ 278979, 279503 }) do
        local it = unassigned[id]
        T.True(it ~= nil and it.st == "likely" and it.chance == nil and it.note:find("boss not confirmed yet", 1, true) ~= nil,
            "item " .. id .. " is in Barrow's Unassigned, boss not confirmed")
    end
    -- Trash: Ancient Verdict (the Enslaved Felhunter), and from the 12-21 rebuild the items many
    -- trash mobs drop (Wowhead's item page): two in Barrow, four in Hyjal.
    local function trashOf(instance)
        local ids = {}
        for _, row in ipairs(data.drops[instance]) do
            if row.kind == "trash" then
                for _, it in ipairs(row.items) do ids[it[1]] = it end
            end
        end
        return ids
    end
    local barrowTrash, hyjalTrash = trashOf(3052), trashOf(2981)
    T.True(barrowTrash[278991] ~= nil, "Ancient Verdict is Barrow trash")
    for _, id in ipairs({ 279511, 279512 }) do
        local it = barrowTrash[id]
        T.True(it ~= nil and it.st == "seen" and it.note:find("trash mobs", 1, true) ~= nil,
            "item " .. id .. " is Barrow trash")
    end
    for _, id in ipairs({ 279515, 279516, 279518, 279519 }) do
        T.True(hyjalTrash[id] ~= nil and hyjalTrash[id].st == "seen", "item " .. id .. " is Hyjal trash")
    end
    for _, id in ipairs({ 278254, 278520 }) do
        T.True(under(2981, "Time-Lost Battalion", id) ~= nil, "item " .. id .. " is on Time-Lost Battalion")
    end
    -- Removed by a hotfix, still removed.
    for _, id in ipairs({ 17078, 17075 }) do
        local it = under(249, "Onyxia", id)
        T.True(it ~= nil and it.st == "removed", "item " .. id .. " stays removed")
    end
    -- Eventide Blade: Anara Chillwind's, 10.42% (Wowhead 2026-12-20). Build 71427 raised it to
    -- item level 70 and took its Stamina; its damage is not known yet, so speed leads.
    local blade = data.items[278221]
    T.Eq(blade.il, 70, "its item level from build 71427")
    T.Eq(blade.bop, true, "binds when picked up")
    T.Eq(blade.stats[1], "Speed 2.20", "speed first, damage left out")
    T.Eq(blade.stats[2], "Equip: Improves your chance to get a critical strike by 1.0%.", "then its stats")
    local anara
    for i, b in ipairs(Loot.Bosses(2981)) do if b.name == "Anara Chillwind" then anara = i end end
    local found
    for _, r in ipairs(Loot.ForBoss(2981, anara)) do if r.id == 278221 then found = r end end
    T.True(found ~= nil and found.chance == 10.42, "under Anara Chillwind at 10.42%")
    T.Eq(Loot.Instances()[1].kind, "raid", "a raid lists first")
end)

T.Case("Data_Loot: client build 71427's item levels and stats", function()
    local items = ns.LootData.items
    local function has(id, line)
        for _, l in ipairs(items[id].stats or {}) do if l == line then return true end end
        return false
    end
    -- Stillwind's Bindings: Wowhead's 12-13 tooltip showed armor only; the client has stats.
    T.True(has(278502, "+15 Agility"), "Stillwind's Bindings: 15 Agility")
    T.True(has(278502, "+11 Stamina"), "Stillwind's Bindings: 11 Stamina")
    T.True(has(278502, "Equip: Improves your chance to hit by 1.0%."), "Stillwind's Bindings: hit rating 10 is 1.0%")
    -- Drape of the Black Thorn: Stamina 18 to 14, Attack Power 14 to 28.
    T.True(has(278215, "+14 Stamina"), "Drape of the Black Thorn: 14 Stamina")
    T.True(has(278215, "Equip: +28 Attack Power."), "Drape of the Black Thorn: 28 Attack Power")
    T.True(not has(278215, "+18 Stamina"), "Drape of the Black Thorn: the old Stamina is gone")
    -- Ironoak Breastplate: the 200 bonus armor is gone, Stamina 32 to 37.
    T.True(not has(278207, "200 Armor"), "Ironoak Breastplate: no 200 bonus armor")
    T.True(has(278207, "738 Armor"), "Ironoak Breastplate: its own armor stays")
    T.True(has(278207, "+37 Stamina"), "Ironoak Breastplate: 37 Stamina")
    -- Item levels: Bandalar's Grasp 65 to 70, a Justice tier chest 65 to 72.
    T.Eq(items[278209].il, 70, "Bandalar's Grasp at item level 70")
    T.Eq(items[280928].il, 72, "Justice Breastplate at item level 72")
end)

T.Case("Data_Loot: build 71427 rounding, signs and the newer stat lines", function()
    local items = ns.LootData.items
    local function has(id, line)
        for _, l in ipairs(items[id].stats or {}) do if l == line then return true end end
        return false
    end
    -- Stormwraith's Talon: Stamina 10.5 rounds half away from zero to 11, expertise 10.5 to 11.
    T.True(has(278220, "+11 Stamina"), "Stormwraith's Talon: 11 Stamina")
    T.True(not has(278220, "+10 Stamina"), "Stormwraith's Talon: not 10 Stamina")
    T.True(has(278220, "Equip: Reduces chance to be Dodged or Parried by 1.1%."), "Stormwraith's Talon: expertise 1.1%")
    T.True(has(280928, "+19 Strength"), "Justice Breastplate: 18.5 Strength shows as 19")
    T.True(has(278209, "Equip: Improves your chance to hit by 1.1%."), "Bandalar's Grasp: hit rating 11 is 1.1%")
    -- A stat below zero keeps its minus sign.
    T.True(has(278239, "-20 Stamina"), "Grips of Fading Life: -20 Stamina")
    T.True(has(278475, "-5 Spirit"), "Gorget of Remorse: -5 Spirit")
    T.True(not has(278475, "+-5 Spirit"), "Gorget of Remorse: no +- sign")
    -- Ranged attack power, all resistances and weapon skill lines.
    T.True(has(278436, "+24 Ranged Attack Power"), "Leggings of Borrowed Flesh: 24 ranged attack power")
    T.True(has(279273, "+21 Ranged Attack Power"), "Hyper Deluxe Sniper Rifle: 21 ranged attack power")
    T.True(has(18813, "+8 to All Resistances"), "Ring of Binding: 8 to all resistances")
    T.True(has(278222, "Equip: Increased Maces +1."), "Beastbreaker: Maces +1")
    T.True(has(278447, "Equip: Increased Swords +1."), "Sacred Glade Talwar: Swords +1")
    -- Stillwind's Bindings carries the Swords skill stat but shows no line for it in game.
    for _, l in ipairs(items[278502].stats) do
        T.True(not l:find("Swords", 1, true), "Stillwind's Bindings: no Swords line")
    end
    -- Spell damage against Dragonkin (stat 137) is only inferred, so it is not shown.
    for _, l in ipairs(items[17064].stats) do
        T.True(not l:find("damage done to Dragonkin", 1, true), "Shard of the Scale: no spell damage against Dragonkin")
    end
end)

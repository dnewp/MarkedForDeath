local addonName, ns = ...

--[[
Data_Instances: every Forever dungeon and raid this addon knows, by instance id, with the
encounter ids known for it. Pure: no client call, ever.

Owned by lane E (data and capture).

The instance id is `select(8, GetInstanceInfo())`, the key a plan and the rules are filed
under ("i:<id>"). Everything between the GENERATED markers is rewritten by
scripts/mfd-forever-capture.lua when it merges capture exports, so edit those blocks by
hand only in the same format, one entry per line.

    Instances.list                  [instanceID] = { name, kind, size, forever, src, encounters }
    Instances.pending               { name, kind, size, opens }: known by name, no id yet
    Instances.DIFFICULTIES          [difficultyID] = { name, kind, size }

    Instances.Key(instanceID)       -> "i:<id>", or "open" for the open world (0 or nil)
    Instances.IdFromKey(key)        -> the id in "i:<id>", else nil
    Instances.Get(id, list)         -> the entry, or nil for an id nobody listed
    Instances.Name(id, list)        -> its name, or nil
    Instances.Encounter(encID, list) -> name, instanceID, placeholder; nil for an unknown encounter
    Instances.IsRaid(id, list)      -> true for a listed raid; what the tabs' lists offer
    Instances.IsPlaceholder(name, encID) -> true for "<instance> boss (<encID>)"
    Instances.FindByName(name, list, pending) -> id or nil, then the pending entry or nil
    Instances.Difficulty(diffID)    -> the DIFFICULTIES row, or nil
    Instances.DifficultyFor(kind, size) -> the difficulty id expected for that kind and size

Every lookup takes the table it reads as its last argument and falls back to the bundled
one, so a case can hand in its own.

Where the ids come from (facts only; no code, file or table layout is copied):
  fdj      ForeverDungeonJournal 1.6.6 (instance-to-dungeon map; no licence stated, so
           treated as all rights reserved: ids and names only)
  questie  QuestieDB 1.0.10 Forever build, instance-to-area table (GPLv3 for new work;
           ids and names only)
  dbcache  the Forever client's own hotfix cache: DungeonEncounter rows (game data)
  capture  /mfd capture in game, merged by scripts/mfd-forever-capture.lua
  datamine the Forever client's own data, build 1.60.1.70888 (achievement, AreaTable and
           DungeonEncounter rows; game data): the ids of Hyjal Summit, Barrow Deeps,
           Onyxia's Lair, Krol'dok Stronghold, Blackmaw Hold, Alcaz Prison, The Drowned
           City and The Shaper's Terrace, and the encounter ids that are not encrypted
Hyjal Summit, Barrow Deeps and Onyxia's Lair open on 2026-12-09. Their Map rows are
encrypted, so the sizes are the announced ones and a capture's GetInstanceInfo size
replaces them. Their encounter ids are known (Hyjal 3337-3349, Barrow 3483-3491) but most
names are encrypted, so those are listed under a placeholder, "Hyjal Summit boss (3337)",
until the first capture brings the real name (the merge replaces any name it differs
from). Barrow has 9 ids for 8 bosses: one is likely a wing completion, which one is not
known yet. The client files Krol'dok Stronghold as a raid with a lockout; it is listed as a
5-player dungeon (party, 5): its encounters log a group of 5 (a test run, 2026-11-15). All 13 Hyjal ids are bosses: 3340, 3343, 3346
and 3348 are the kills that complete each wing (the client's wing trackers each need one
"defeat encounter"), not separate wing encounters. The five dungeons' encounters are listed in
the client's OrderIndex order there, which is not always kill order; here they are by id.
Krol'dok's end boss is "Overseer Mugg" in DungeonEncounter and "Overlord Mugg" in the
achievement criteria; the encounter's name is used.
The same build's DungeonEncounter rows also give, by MapID, the encounters of The Deadmines,
Sunken Temple (the rework, 3582-3589), Excavation Site: Wetlands, Hall of Thanes, City of
Dalaran and Ruins of Lordaeron. Ruins of Lordaeron's 3356 has no row, so it is left out.
Half-Pint Tavern (map 3002: Deathulus 3369, Crushfist Bloodbreaker 3371) is not listed: its
Map row is encrypted, so its kind and size are not known.
Hyjal, provisional: the client's sound emitters number the bosses ("Boss 3" is
Time-Lost Battalion, 3339), which would make 3344 "Old Gloomlurker" and 3345 "Gharalis the
Abyssal". That is an inference, and IsPlaceholder only knows the "boss (<id>)" form, so the
two stay placeholders until a capture names them.
]]

ns.Instances = ns.Instances or {}
local Instances = ns.Instances

-- What GetInstanceInfo's third return means, for the sizes Forever runs. These are the
-- client family's DifficultyID values; a capture records the id the Forever client
-- actually reports and the merge script says so when one differs. Every Forever dungeon
-- has two: 1 and 201, both called "Normal" by the client, 201 with its own lockout
-- (client data, build 1.60.1.70888). DifficultyFor keeps answering 1 for a dungeon.
Instances.DIFFICULTIES = {
    [1] = { name = "Normal", kind = "party", size = 5 },
    [201] = { name = "Normal (lockout)", kind = "party", size = 5 },
    [3] = { name = "10 Player", kind = "raid", size = 10 },
    [148] = { name = "20 Player", kind = "raid", size = 20 },
    [9] = { name = "40 Player", kind = "raid", size = 40 },
}

-- BEGIN GENERATED instances
Instances.list = {
    [33] = { name = "Shadowfang Keep", kind = "party", size = 5, src = "fdj" },
    [34] = { name = "The Stockade", kind = "party", size = 5, src = "fdj" },
    [36] = { name = "The Deadmines", kind = "party", size = 5, src = "fdj", encounters = { [3676] = "Miner Johnson" } },
    [43] = { name = "Wailing Caverns", kind = "party", size = 5, src = "fdj" },
    [47] = { name = "Razorfen Kraul", kind = "party", size = 5, src = "fdj" },
    [48] = { name = "Blackfathom Deeps", kind = "party", size = 5, src = "fdj" },
    [70] = { name = "Uldaman", kind = "party", size = 5, src = "fdj" },
    [90] = { name = "Gnomeregan", kind = "party", size = 5, src = "fdj" },
    [109] = { name = "Sunken Temple", kind = "party", size = 5, src = "fdj", encounters = { [3582] = "Atal'alarion", [3583] = "Avatar of Hakkar", [3584] = "Shade of Eranikus", [3585] = "Hazzas", [3586] = "Morphaz", [3587] = "Weaver", [3588] = "Dreamscythe", [3589] = "Jammal'an the Prophet" } },
    [129] = { name = "Razorfen Downs", kind = "party", size = 5, src = "fdj" },
    [189] = { name = "Scarlet Monastery", kind = "party", size = 5, src = "fdj" },
    [209] = { name = "Zul'Farrak", kind = "party", size = 5, src = "fdj" },
    [229] = { name = "Blackrock Spire", kind = "party", size = 5, src = "questie" },
    [230] = { name = "Blackrock Depths", kind = "party", size = 5, src = "fdj" },
    [249] = { name = "Onyxia's Lair", kind = "raid", size = 40, src = "datamine", encounters = { [1084] = "Onyxia" } },
    [289] = { name = "Scholomance", kind = "party", size = 5, src = "fdj" },
    [329] = { name = "Stratholme", kind = "party", size = 5, src = "questie" },
    [349] = { name = "Maraudon", kind = "party", size = 5, src = "fdj" },
    [389] = { name = "Ragefire Chasm", kind = "party", size = 5, src = "fdj" },
    [429] = { name = "Dire Maul", kind = "party", size = 5, src = "questie", encounters = { [349] = "Immol'thar" } },
    [2791] = { name = "Storm Cliffs", kind = "unknown", forever = true, src = "questie" },
    [2804] = { name = "The Crystal Vale", kind = "unknown", forever = true, src = "questie" },
    [2807] = { name = "Burning of Andorhal", kind = "unknown", forever = true, src = "questie" },
    [2817] = { name = "Starfall Barrow Den", kind = "unknown", forever = true, src = "questie" },
    [2902] = { name = "The Scarab Dais", kind = "unknown", forever = true, src = "questie" },
    [2921] = { name = "Naxxramas", kind = "unknown", forever = true, src = "questie" },
    [2959] = { name = "City of Dalaran", kind = "party", size = 5, forever = true, src = "fdj", encounters = { [3298] = "Arcane Anomaly", [3299] = "Fel Ancient", [3300] = "Mana Devourer", [3301] = "Mana Elemental", [3302] = "Unstable Sentinel", [3303] = "Shade of the Archmage", [3310] = "Lyn the Ignored", [3311] = "Atrexis the Grave Knight", [3312] = "Mana Wraith" } },
    [2970] = { name = "The Drowned City", kind = "party", size = 5, forever = true, src = "datamine", encounters = { [3474] = "Zul'Alai", [3475] = "Var'Taka", [3476] = "Captain Dreadrise", [3478] = "Deathless Guardians", [3479] = "Min'loth the Serpent", [3511] = "Primeval Elemental" } },
    [2974] = { name = "Blackmaw Hold", kind = "party", size = 5, forever = true, src = "datamine", encounters = { [3315] = "Withermaw", [3316] = "Impaan the Imprisoner", [3322] = "Bonesnout the Unbroken", [3323] = "Blackmaw Behemoth", [3327] = "Elder Shaman Bloodmane", [3334] = "Varrox Bleakhoof", [3336] = "Unbound Spirit" } },
    [2981] = { name = "Hyjal Summit", kind = "raid", size = 20, forever = true, src = "datamine", encounters = { [3337] = "Hyjal Summit boss (3337)", [3338] = "Hyjal Summit boss (3338)", [3339] = "Time-Lost Battalion", [3340] = "Hyjal Summit boss (3340)", [3341] = "Hyjal Summit boss (3341)", [3342] = "Hyjal Summit boss (3342)", [3343] = "Hyjal Summit boss (3343)", [3344] = "Hyjal Summit boss (3344)", [3345] = "Hyjal Summit boss (3345)", [3346] = "Hyjal Summit boss (3346)", [3347] = "Hyjal Summit boss (3347)", [3348] = "Hyjal Summit boss (3348)", [3349] = "The Wild King" } },
    [2994] = { name = "Alcaz Prison", kind = "party", size = 5, forever = true, src = "datamine", encounters = { [3403] = "Overseer Wrex", [3409] = "Blazeroar", [3410] = "Tidemistress Ca'zass", [3415] = "The Questioner", [3418] = "Katerina the Cleaner" } },
    [2997] = { name = "Darkspear Islands", kind = "unknown", forever = true, src = "questie" },
    [2998] = { name = "Excavation Site: Wetlands", kind = "party", size = 5, forever = true, src = "fdj", encounters = { [3644] = "Highland Horror" } },
    [2999] = { name = "Ruins of Lordaeron", kind = "party", size = 5, forever = true, src = "fdj", encounters = { [3353] = "Witherfang", [3354] = "Rath'mael", [3355] = "The Butcher", [3357] = "The Abandoned", [3408] = "Lordaeron Captain", [3411] = "Viktor the Vile", [3412] = "Bjork" } },
    [3001] = { name = "The Shaper's Terrace", kind = "party", size = 5, forever = true, src = "datamine", encounters = { [3498] = "Titanosaur", [3499] = "Ravasaur Hunters", [3500] = "Thunderhoof", [3501] = "Venomridge", [3502] = "Nanaya", [3503] = "Cinder", [3504] = "King Op", [3505] = "Bolt", [3507] = "Direhorn Matriarch", [3597] = "Snowtalon", [3600] = "Vitrix" } },
    [3005] = { name = "Battle for Gilneas", kind = "unknown", forever = true, src = "questie" },
    [3039] = { name = "Krol'dok Stronghold", kind = "party", size = 5, forever = true, src = "datamine", encounters = { [3449] = "Nar'gurk", [3450] = "Slavecrusher Grox", [3451] = "Overseer Mugg", [3452] = "Twilight Commander Zarmok", [3453] = "Handler Ashka" } },
    [3052] = { name = "Barrow Deeps", kind = "raid", size = 10, forever = true, src = "datamine", encounters = { [3483] = "Barrow Deeps boss (3483)", [3484] = "Barrow Deeps boss (3484)", [3485] = "Barrow Deeps boss (3485)", [3486] = "Barrow Deeps boss (3486)", [3487] = "Barrow Deeps boss (3487)", [3488] = "Barrow Deeps boss (3488)", [3489] = "Barrow Deeps boss (3489)", [3490] = "Barrow Deeps boss (3490)", [3491] = "Barrow Deeps boss (3491)" } },
    [3065] = { name = "Hall of Thanes", kind = "party", size = 5, forever = true, src = "fdj", encounters = { [3496] = "Durgen Dirgehammer" } },
    [3109] = { name = "Manor Mistmantle", kind = "unknown", forever = true, src = "questie" },
}
-- END GENERATED instances

-- BEGIN GENERATED pending
Instances.pending = {
}
-- END GENERATED pending

local OPEN_WORLD = "open"   -- the plan and rules key outside any instance

--------------------------------------------------------------------------------
-- Keys
--------------------------------------------------------------------------------

-- The key a plan and the rules are filed under. 0 is what GetInstanceInfo reports in the
-- open world, so 0 and nil are both "open".
function Instances.Key(instanceID)
    if type(instanceID) ~= "number" or instanceID <= 0 then return OPEN_WORLD end
    return "i:" .. instanceID
end

function Instances.IdFromKey(key)
    if type(key) ~= "string" then return nil end
    local id = tonumber(key:match("^i:(%d+)$"))
    return id
end

--------------------------------------------------------------------------------
-- Lookups
--------------------------------------------------------------------------------

function Instances.Get(id, list)
    list = list or Instances.list
    if type(id) ~= "number" then return nil end
    return list[id]
end

function Instances.IsRaid(id, list)
    local entry = Instances.Get(id, list)
    return entry ~= nil and entry.kind == "raid"
end

function Instances.Name(id, list)
    local entry = Instances.Get(id, list)
    return entry and entry.name or nil
end

-- Whether name is the stand-in an encounter is listed under until a capture names it:
-- "<instance> boss (<encounterID>)".
function Instances.IsPlaceholder(name, encounterID)
    if type(name) ~= "string" or type(encounterID) ~= "number" then return false end
    return name:sub(-#(" boss (" .. encounterID .. ")")) == " boss (" .. encounterID .. ")"
end

-- name, instanceID, placeholder for an encounter id; nil when no instance lists it.
-- placeholder is true while the name is only the stand-in, so a caller with the client's
-- own name for the fight can prefer that.
function Instances.Encounter(encounterID, list)
    list = list or Instances.list
    if type(encounterID) ~= "number" then return nil end
    for id, entry in pairs(list) do
        local name = entry.encounters and entry.encounters[encounterID]
        if name then return name, id, Instances.IsPlaceholder(name, encounterID) end
    end
    return nil
end

-- Case-insensitive. Returns the id of a listed instance with that name, else nil and the
-- pending entry with that name (or nil).
function Instances.FindByName(name, list, pending)
    if type(name) ~= "string" or name == "" then return nil, nil end
    list = list or Instances.list
    pending = pending or Instances.pending
    local want = name:lower()
    local found
    for id, entry in pairs(list) do
        if entry.name and entry.name:lower() == want and (found == nil or id < found) then
            found = id
        end
    end
    if found then return found, nil end
    -- A leading "The " is optional: rules saved for "Shaper's Terrace" before the client
    -- named it "The Shaper's Terrace" still find it.
    local bare = want:gsub("^the%s+", "")
    for id, entry in pairs(list) do
        if entry.name and entry.name:lower():gsub("^the%s+", "") == bare and (found == nil or id < found) then
            found = id
        end
    end
    if found then return found, nil end
    for _, entry in ipairs(pending) do
        if type(entry) == "table" and type(entry.name) == "string" and entry.name:lower() == want then
            return nil, entry
        end
    end
    return nil, nil
end

function Instances.Difficulty(difficultyID)
    if type(difficultyID) ~= "number" then return nil end
    return Instances.DIFFICULTIES[difficultyID]
end

-- The difficulty id expected for a kind ("party" or "raid") and a size, or nil.
function Instances.DifficultyFor(kind, size)
    local best
    for id, row in pairs(Instances.DIFFICULTIES) do
        if row.kind == kind and row.size == size and (best == nil or id < best) then best = id end
    end
    return best
end

local addonName, ns = ...

--[[
Data_Mobs: npc id to name per instance, for the rules editor's search, coverage and the
creature-type warning. Pure: no client call, ever.

Owned by lane E (data and capture). Everything between the GENERATED markers is rewritten
by scripts/mfd-forever-capture.lua when it merges capture exports; edit it by hand only in
the same format, one mob per line, ids ascending.

    Mobs.byInstance                 [instanceID] = { [npcID] = { name, boss, elite, creature,
                                                fight } }; fight: the boss fight it belongs to,
                                                when that is not its own name

    Mobs.Get(npcID, instanceID, byInstance)   -> the entry, or nil
    Mobs.Name(npcID, instanceID, byInstance)  -> its name, or nil
    Mobs.ForInstance(instanceID, byInstance)  -> { { id, name, boss, creature, fight }, ... },
                                                 bosses first, then by name
    Mobs.Find(name, byInstance)               -> { { id, instance }, ... } every exact (case-insensitive) match
    Mobs.Count(byInstance)                    -> mobs, instances

    Mobs.likelyByInstance           [instanceID] = { [npcID] = name }
    Mobs.unseenByInstance           the same shape, for the raids: kept by hand, joined into likely
    Mobs.renamed                    [instanceID] = { [old name] = { npcID, ... } }: names this
                                    file once gave that no npc has (Rules.FixNames)
    Mobs.fights                     [instanceID] = { { fight, encounter, boss, order, trash = {
                                    { npcID, ... }, ... } }, ... }: the raids' bosses in the
                                    order they are met, each with the trash before it, by
                                    pack. boss: who players call the fight by, when that is
                                    not its name; order: npc ids, first to kill first
    Mobs.Sections(instanceID, fights, byInstance) -> the parts a raid is marked in: { { id,
                                    kind = "trash"|"boss"|"other", name, encounter, npcs, names }, ... },
                                    or nil for an instance without fights
    Mobs.InSection(section, npcID, name) -> whether that mob belongs to it
    Mobs.Likely(instanceID, likely, byInstance) -> { { id, name, likely = true }, ... } by name,
                                                  leaving out any mob known in that instance

A missing mob only means search will not suggest it: a rule can always be typed by name,
so a gap is an inconvenience and a wrong entry is a lie. Inside instances a rule matches
by name, so the name here is the npc's own name as the client reports it.

Where the entries come from (ids and names as facts; no code or table layout copied):
  - bosses: ForeverDungeonJournal 1.6.6 (no licence stated, treated as all rights
    reserved). Where its display label differs from the npc's own name ("The Seven"),
    the npc name wins.
  - trash: QuestieDB 1.0.10 Forever build, npcs ranked elite, rare elite or boss whose
    zone is the dungeon's area (GPLv3 for new work, inherited content all rights
    reserved). The Forever-new dungeons carry almost no zone data there, so they list
    their bosses and little else until a capture fills them.
  - likely (the GENERATED likely block): QuestieDB 1.0.13 Forever npcs that have a name
    and nothing else, whose ids sit within 12 of a mob known in that dungeon
    (scripts/mfd-questie-likely.py). Find shows them marked "maybe".
  - mobs seen fighting a group in combat logs uploaded to Logs Forever
    (logsforever.com/api/mobs), merged with scripts/mfd-forever-capture.lua --feed:
    new npc ids and boss flags only, never a rename.
  - capture: /mfd capture in game, merged by scripts/mfd-forever-capture.lua.
  - Hyjal Summit, Barrow Deeps and Onyxia's Lair (2026-12-30): every enemy the uploaded
    raid logs had seen (critters, player totems and pets left out), the bosses and boss
    summons of the Forever client's own data, and each one's English name and creature
    type from Wowhead's Forever tooltips. A mob in a fight of several, and an add, names
    its fight. Krol'dok Stronghold's boss is the client's data alone.
]]

ns.Mobs = ns.Mobs or {}
local Mobs = ns.Mobs

-- BEGIN GENERATED mobs
Mobs.byInstance = {
    [33] = { -- Shadowfang Keep
        [3849] = { name = "Deathstalker Adamant" },
        [3850] = { name = "Sorcerer Ashcrombe" },
        [3851] = { name = "Shadowfang Whitescalp" },
        [3853] = { name = "Shadowfang Moonwalker" },
        [3854] = { name = "Shadowfang Wolfguard" },
        [3855] = { name = "Shadowfang Darksoul" },
        [3857] = { name = "Shadowfang Glutton" },
        [3859] = { name = "Shadowfang Ragetooth" },
        [3861] = { name = "Bleak Worg" },
        [3862] = { name = "Slavering Worg" },
        [3863] = { name = "Lupine Horror" },
        [3864] = { name = "Fel Steed", boss = true },
        [3865] = { name = "Shadow Charger" },
        [3866] = { name = "Vile Bat" },
        [3868] = { name = "Blood Seeker" },
        [3872] = { name = "Deathsworn Captain", boss = true },
        [3873] = { name = "Tormented Officer" },
        [3875] = { name = "Haunted Servitor" },
        [3877] = { name = "Wailing Guardsman" },
        [3886] = { name = "Razorclaw the Butcher", boss = true },
        [3887] = { name = "Baron Silverlaine", boss = true },
        [3914] = { name = "Rethilgore", boss = true },
        [3927] = { name = "Wolf Master Nandos", boss = true },
        [4274] = { name = "Fenrus the Devourer", boss = true },
        [4275] = { name = "Archmage Arugal", boss = true },
        [4278] = { name = "Commander Springvale", boss = true },
        [4279] = { name = "Odo the Blindwatcher", boss = true },
        [4627] = { name = "Arugal's Voidwalker", boss = true },
        [10000] = { name = "Arugal" },
        [14682] = { name = "Sever" },
    },
    [34] = { -- The Stockade
        [1663] = { name = "Dextren Ward", boss = true },
        [1666] = { name = "Kam Deepfury", boss = true },
        [1696] = { name = "Targorr the Dread", boss = true },
        [1706] = { name = "Defias Prisoner" },
        [1707] = { name = "Defias Captive" },
        [1708] = { name = "Defias Inmate" },
        [1711] = { name = "Defias Convict" },
        [1715] = { name = "Defias Insurgent" },
        [1716] = { name = "Bazil Thredd", boss = true },
        [1717] = { name = "Hamhock", boss = true },
        [1720] = { name = "Bruegal Ironknuckle", boss = true },
    },
    [36] = { -- The Deadmines
        [622] = { name = "Goblin Engineer" },
        [634] = { name = "Defias Overseer" },
        [636] = { name = "Defias Blackguard" },
        [639] = { name = "Edwin VanCleef", boss = true },
        [641] = { name = "Goblin Woodcarver" },
        [642] = { name = "Sneed's Shredder", boss = true },
        [643] = { name = "Sneed", boss = true },
        [644] = { name = "Rhahk'Zor", boss = true },
        [645] = { name = "Cookie", boss = true },
        [646] = { name = "Mr. Smite", boss = true },
        [647] = { name = "Captain Greenskin", boss = true },
        [657] = { name = "Defias Pirate" },
        [1729] = { name = "Defias Evoker" },
        [1731] = { name = "Goblin Craftsman" },
        [1732] = { name = "Defias Squallshaper" },
        [1763] = { name = "Gilnid", boss = true },
        [2520] = { name = "Remote-Controlled Golem" },
        [3586] = { name = "Miner Johnson", boss = true },
        [3947] = { name = "Goblin Shipbuilder" },
        [4417] = { name = "Defias Taskmaster" },
        [4418] = { name = "Defias Wizard" },
    },
    [43] = { -- Wailing Caverns
        [3636] = { name = "Deviate Ravager" },
        [3637] = { name = "Deviate Guardian" },
        [3640] = { name = "Evolving Ectoplasm" },
        [3653] = { name = "Kresh", boss = true },
        [3654] = { name = "Mutanus the Devourer", boss = true },
        [3669] = { name = "Lord Cobrahn", boss = true },
        [3670] = { name = "Lord Pythas", boss = true },
        [3671] = { name = "Lady Anacondra", boss = true },
        [3673] = { name = "Lord Serpentis", boss = true },
        [3674] = { name = "Skum", boss = true },
        [3678] = { name = "Disciple of Naralex" },
        [3840] = { name = "Druid of the Fang" },
        [5048] = { name = "Deviate Adder" },
        [5056] = { name = "Deviate Dreadfang" },
        [5755] = { name = "Deviate Viper" },
        [5756] = { name = "Deviate Venomwing" },
        [5761] = { name = "Deviate Shambler" },
        [5762] = { name = "Deviate Moccasin" },
        [5775] = { name = "Verdan the Everliving", boss = true },
        [5912] = { name = "Deviate Faerie Dragon", boss = true },
    },
    [47] = { -- Razorfen Kraul
        [4420] = { name = "Overlord Ramtusk", boss = true },
        [4421] = { name = "Charlga Razorflank", boss = true },
        [4422] = { name = "Agathelos the Raging", boss = true },
        [4424] = { name = "Aggem Thorncurse", boss = true },
        [4425] = { name = "Blind Hunter", boss = true },
        [4427] = { name = "Ward Guardian" },
        [4428] = { name = "Death Speaker Jargba", boss = true },
        [4435] = { name = "Razorfen Warrior" },
        [4436] = { name = "Razorfen Quilguard" },
        [4437] = { name = "Razorfen Warden" },
        [4438] = { name = "Razorfen Spearhide" },
        [4440] = { name = "Razorfen Totemic" },
        [4442] = { name = "Razorfen Defender" },
        [4508] = { name = "Willix the Importer" },
        [4511] = { name = "Agam'ar" },
        [4512] = { name = "Rotting Agam'ar" },
        [4514] = { name = "Raging Agam'ar" },
        [4515] = { name = "Death's Head Acolyte" },
        [4516] = { name = "Death's Head Adept" },
        [4517] = { name = "Death's Head Priest" },
        [4518] = { name = "Death's Head Sage" },
        [4519] = { name = "Death's Head Seer" },
        [4520] = { name = "Razorfen Geomancer" },
        [4522] = { name = "Razorfen Dustweaver" },
        [4523] = { name = "Razorfen Groundshaker" },
        [4525] = { name = "Razorfen Earthbreaker" },
        [4530] = { name = "Razorfen Handler" },
        [4531] = { name = "Razorfen Beast Trainer" },
        [4532] = { name = "Razorfen Beastmaster" },
        [4534] = { name = "Tamed Hyena" },
        [4535] = { name = "Tamed Battleboar" },
        [4538] = { name = "Kraul Bat" },
        [4539] = { name = "Greater Kraul Bat" },
        [4541] = { name = "Blood of Agamaggan" },
        [4623] = { name = "Quilguard Champion" },
        [4842] = { name = "Earthcaller Halmgar", boss = true },
        [6035] = { name = "Razorfen Stalker" },
        [6168] = { name = "Roogug", boss = true },
    },
    [48] = { -- Blackfathom Deeps
        [4798] = { name = "Fallenroot Shadowstalker" },
        [4799] = { name = "Fallenroot Hellcaller" },
        [4805] = { name = "Blackfathom Sea Witch" },
        [4807] = { name = "Blackfathom Myrmidon" },
        [4809] = { name = "Twilight Acolyte" },
        [4810] = { name = "Twilight Reaver" },
        [4811] = { name = "Twilight Aquamancer" },
        [4812] = { name = "Twilight Loreseeker" },
        [4813] = { name = "Twilight Shadowmage" },
        [4814] = { name = "Twilight Elementalist" },
        [4815] = { name = "Murkshallow Snapclaw" },
        [4818] = { name = "Blindlight Murloc" },
        [4819] = { name = "Blindlight Muckdweller" },
        [4820] = { name = "Blindlight Oracle" },
        [4821] = { name = "Skittering Crustacean" },
        [4822] = { name = "Snapping Crustacean" },
        [4823] = { name = "Barbed Crustacean" },
        [4824] = { name = "Aku'mai Fisher" },
        [4825] = { name = "Aku'mai Snapjaw" },
        [4827] = { name = "Deep Pool Threshfin" },
        [4829] = { name = "Aku'mai", boss = true },
        [4830] = { name = "Old Serra'kis", boss = true },
        [4831] = { name = "Lady Sarevess", boss = true },
        [4832] = { name = "Twilight Lord Kelris", boss = true },
        [4887] = { name = "Ghamoo-ra", boss = true },
        [6243] = { name = "Gelihast", boss = true },
        [12876] = { name = "Baron Aquanis" },
        [12902] = { name = "Lorgus Jett", boss = true },
    },
    [70] = { -- Uldaman
        [2748] = { name = "Archaedas", boss = true },
        [4847] = { name = "Shadowforge Relic Hunter" },
        [4848] = { name = "Shadowforge Darkcaster" },
        [4849] = { name = "Shadowforge Archaeologist" },
        [4850] = { name = "Stonevault Cave Lurker" },
        [4852] = { name = "Stonevault Oracle" },
        [4853] = { name = "Stonevault Geomancer" },
        [4854] = { name = "Grimlok", boss = true },
        [4855] = { name = "Stonevault Brawler" },
        [4857] = { name = "Stone Keeper" },
        [4860] = { name = "Stone Steward" },
        [4861] = { name = "Shrike Bat" },
        [4863] = { name = "Jadespine Basilisk" },
        [6906] = { name = "Baelog", boss = true },
        [6907] = { name = "Eric \"The Swift\"" },
        [6908] = { name = "Olaf" },
        [6910] = { name = "Revelosh", boss = true },
        [7022] = { name = "Venomlash Scorpid" },
        [7023] = { name = "Obsidian Sentinel" },
        [7030] = { name = "Shadowforge Geologist" },
        [7206] = { name = "Ancient Stone Keeper", boss = true },
        [7228] = { name = "Ironaya", boss = true },
        [7290] = { name = "Shadowforge Sharpshooter" },
        [7291] = { name = "Galgann Firehammer", boss = true },
        [7320] = { name = "Stonevault Mauler" },
        [7321] = { name = "Stonevault Flameweaver" },
        [10120] = { name = "Vault Warder" },
    },
    [90] = { -- Gnomeregan
        [6206] = { name = "Caverndeep Burrower" },
        [6211] = { name = "Caverndeep Reaver" },
        [6212] = { name = "Dark Iron Agent" },
        [6215] = { name = "Chomper" },
        [6218] = { name = "Irradiated Slime" },
        [6219] = { name = "Corrosive Lurker" },
        [6220] = { name = "Irradiated Horror" },
        [6223] = { name = "Leprous Defender" },
        [6225] = { name = "Mechano-Tank" },
        [6226] = { name = "Mechano-Flamewalker" },
        [6227] = { name = "Mechano-Frostwalker" },
        [6228] = { name = "Dark Iron Ambassador", boss = true },
        [6229] = { name = "Crowd Pummeler 9-60", boss = true },
        [6230] = { name = "Peacekeeper Security Suit" },
        [6232] = { name = "Arcane Nullifier X-21" },
        [6233] = { name = "Mechanized Sentry" },
        [6234] = { name = "Mechanized Guardian" },
        [6235] = { name = "Electrocutioner 6000", boss = true },
        [6329] = { name = "Irradiated Pillager" },
        [6392] = { name = "Holdout Medic" },
        [6407] = { name = "Holdout Technician" },
        [7079] = { name = "Viscous Fallout", boss = true },
        [7361] = { name = "Grubbis", boss = true },
        [7800] = { name = "Mekgineer Thermaplugg", boss = true },
        [7998] = { name = "Blastmaster Emi Shortfuse" },
    },
    [109] = { -- Sunken Temple
        [5226] = { name = "Murk Worm" },
        [5228] = { name = "Saturated Ooze" },
        [5256] = { name = "Atal'ai Warrior" },
        [5259] = { name = "Atal'ai Witch Doctor" },
        [5263] = { name = "Mummified Atal'ai" },
        [5267] = { name = "Unliving Atal'ai" },
        [5269] = { name = "Atal'ai Priest" },
        [5270] = { name = "Atal'ai Corpse Eater" },
        [5271] = { name = "Atal'ai Deathwalker" },
        [5273] = { name = "Atal'ai High Priest" },
        [5277] = { name = "Nightmare Scalebane" },
        [5280] = { name = "Nightmare Wyrmkin" },
        [5283] = { name = "Nightmare Wanderer" },
        [5291] = { name = "Hakkari Frostwing" },
        [5708] = { name = "Spawn of Hakkar" },
        [5709] = { name = "Shade of Eranikus", boss = true },
        [5710] = { name = "Jammal'an the Prophet", boss = true },
        [5711] = { name = "Ogom the Wretched", boss = true },
        [5712] = { name = "Zolo" },
        [5713] = { name = "Gasher" },
        [5714] = { name = "Loro" },
        [5715] = { name = "Hukku" },
        [5716] = { name = "Zul'Lor" },
        [5717] = { name = "Mijan" },
        [5719] = { name = "Morphaz", boss = true },
        [5720] = { name = "Weaver", boss = true },
        [5721] = { name = "Dreamscythe", boss = true },
        [5722] = { name = "Hazzas", boss = true },
        [8336] = { name = "Hakkari Sapper" },
        [8384] = { name = "Deep Lurker" },
        [8438] = { name = "Hakkari Bloodkeeper" },
        [8440] = { name = "Shade of Hakkar" },
        [8443] = { name = "Avatar of Hakkar", boss = true },
        [8497] = { name = "Nightmare Suppressor" },
        [8580] = { name = "Atal'alarion", boss = true },
        [15362] = { name = "Malfurion Stormrage", boss = true },
    },
    [129] = { -- Razorfen Downs
        [7328] = { name = "Withered Reaver" },
        [7329] = { name = "Withered Quilguard" },
        [7337] = { name = "Death's Head Necromancer" },
        [7341] = { name = "Skeletal Frostweaver" },
        [7342] = { name = "Skeletal Summoner" },
        [7345] = { name = "Splinterbone Captain" },
        [7347] = { name = "Boneflayer Ghoul" },
        [7348] = { name = "Thorn Eater Ghoul" },
        [7352] = { name = "Frozen Soul" },
        [7353] = { name = "Freezing Spirit" },
        [7354] = { name = "Ragglesnout", boss = true },
        [7355] = { name = "Tuten'kash", boss = true },
        [7356] = { name = "Plaguemaw the Rotting", boss = true },
        [7357] = { name = "Mordresh Fire Eye", boss = true },
        [7358] = { name = "Amnennar the Coldbringer", boss = true },
        [8567] = { name = "Glutton", boss = true },
        [14686] = { name = "Lady Falther'ess" },
    },
    [189] = { -- Scarlet Monastery
        [3974] = { name = "Houndmaster Loksey", boss = true },
        [3975] = { name = "Herod", boss = true },
        [3976] = { name = "Scarlet Commander Mograine", boss = true },
        [3977] = { name = "High Inquisitor Whitemane", boss = true },
        [3983] = { name = "Interrogator Vishas", boss = true },
        [4286] = { name = "Scarlet Soldier" },
        [4287] = { name = "Scarlet Gallant" },
        [4288] = { name = "Scarlet Beastmaster" },
        [4289] = { name = "Scarlet Evoker" },
        [4290] = { name = "Scarlet Guardsman" },
        [4291] = { name = "Scarlet Diviner" },
        [4292] = { name = "Scarlet Protector" },
        [4293] = { name = "Scarlet Scryer" },
        [4294] = { name = "Scarlet Sorcerer" },
        [4295] = { name = "Scarlet Myrmidon" },
        [4296] = { name = "Scarlet Adept" },
        [4297] = { name = "Scarlet Conjuror" },
        [4298] = { name = "Scarlet Defender" },
        [4299] = { name = "Scarlet Chaplain" },
        [4300] = { name = "Scarlet Wizard" },
        [4301] = { name = "Scarlet Centurion" },
        [4302] = { name = "Scarlet Champion" },
        [4303] = { name = "Scarlet Abbot" },
        [4304] = { name = "Scarlet Tracking Hound" },
        [4306] = { name = "Scarlet Torturer" },
        [4540] = { name = "Scarlet Monk" },
        [4542] = { name = "High Inquisitor Fairbanks", boss = true },
        [4543] = { name = "Bloodmage Thalnos", boss = true },
        [6426] = { name = "Anguished Dead" },
        [6427] = { name = "Haunting Phantasm" },
        [6487] = { name = "Arcanist Doan", boss = true },
        [6488] = { name = "Fallen Champion", boss = true },
        [6489] = { name = "Ironspine", boss = true },
        [6490] = { name = "Azshir the Sleepless", boss = true },
    },
    [209] = { -- Zul'Farrak
        [5648] = { name = "Sandfury Shadowcaster" },
        [5649] = { name = "Sandfury Blood Drinker" },
        [5650] = { name = "Sandfury Witch Doctor" },
        [7246] = { name = "Sandfury Shadowhunter" },
        [7247] = { name = "Sandfury Soul Eater" },
        [7267] = { name = "Chief Ukorz Sandscalp", boss = true },
        [7268] = { name = "Sandfury Guardian" },
        [7271] = { name = "Witch Doctor Zum'rah", boss = true },
        [7272] = { name = "Theka the Martyr" },
        [7273] = { name = "Gahz'rilla", boss = true },
        [7274] = { name = "Sandfury Executioner" },
        [7275] = { name = "Shadowpriest Sezz'ziz", boss = true },
        [7286] = { name = "Zul'Farrak Zombie" },
        [7604] = { name = "Sergeant Bly" },
        [7605] = { name = "Raven" },
        [7606] = { name = "Oro Eyegouge" },
        [7607] = { name = "Weegli Blastfuse" },
        [7608] = { name = "Murta Grimgut" },
        [7789] = { name = "Sandfury Cretin" },
        [7795] = { name = "Hydromancer Velratha" },
        [7796] = { name = "Nekrum Gutchewer" },
        [7797] = { name = "Ruuzlu", boss = true },
        [8095] = { name = "Sul'lithuz Sandcrawler" },
        [8120] = { name = "Sul'lithuz Abomination" },
        [8127] = { name = "Antu'sul", boss = true },
        [8130] = { name = "Sul'lithuz Hatchling" },
        [10080] = { name = "Sandarr Dunereaver", boss = true },
        [10081] = { name = "Dustwraith", boss = true },
        [10082] = { name = "Zerillis", boss = true },
    },
    [229] = { -- Blackrock Spire
        [9045] = { name = "Scarshield Acolyte" },
        [9096] = { name = "Rage Talon Dragonspawn" },
        [9097] = { name = "Scarshield Legionnaire" },
        [9098] = { name = "Scarshield Spellbinder" },
        [9196] = { name = "Highlord Omokk", boss = true },
        [9197] = { name = "Spirestone Battle Mage" },
        [9198] = { name = "Spirestone Mystic" },
        [9199] = { name = "Spirestone Enforcer" },
        [9200] = { name = "Spirestone Reaver" },
        [9201] = { name = "Spirestone Ogre Magus" },
        [9216] = { name = "Spirestone Warlord" },
        [9217] = { name = "Spirestone Lord Magus", boss = true },
        [9218] = { name = "Spirestone Battle Lord", boss = true },
        [9219] = { name = "Spirestone Butcher", boss = true },
        [9236] = { name = "Shadow Hunter Vosh'gajin", boss = true },
        [9237] = { name = "War Master Voone", boss = true },
        [9239] = { name = "Smolderthorn Mystic" },
        [9240] = { name = "Smolderthorn Shadow Priest" },
        [9241] = { name = "Smolderthorn Headhunter" },
        [9257] = { name = "Scarshield Warlock" },
        [9258] = { name = "Scarshield Raider" },
        [9259] = { name = "Firebrand Grunt" },
        [9260] = { name = "Firebrand Legionnaire" },
        [9261] = { name = "Firebrand Darkweaver" },
        [9262] = { name = "Firebrand Invoker" },
        [9263] = { name = "Firebrand Dreadweaver" },
        [9264] = { name = "Firebrand Pyromancer" },
        [9265] = { name = "Smolderthorn Shadow Hunter" },
        [9266] = { name = "Smolderthorn Witch Doctor" },
        [9267] = { name = "Smolderthorn Axe Thrower" },
        [9268] = { name = "Smolderthorn Berserker" },
        [9269] = { name = "Smolderthorn Seer" },
        [9568] = { name = "Overlord Wyrmthalak", boss = true },
        [9583] = { name = "Bloodaxe Veteran" },
        [9596] = { name = "Bannok Grimaxe", boss = true },
        [9692] = { name = "Bloodaxe Raider" },
        [9693] = { name = "Bloodaxe Evoker" },
        [9716] = { name = "Bloodaxe Warmonger" },
        [9717] = { name = "Bloodaxe Summoner" },
        [9718] = { name = "Ghok Bashguud", boss = true },
        [9736] = { name = "Quartermaster Zigris", boss = true },
        [9816] = { name = "Pyroguard Emberseer", boss = true },
        [9817] = { name = "Blackhand Dreadweaver" },
        [9818] = { name = "Blackhand Summoner" },
        [9819] = { name = "Blackhand Veteran" },
        [10083] = { name = "Rage Talon Flamescale" },
        [10220] = { name = "Halycon", boss = true },
        [10257] = { name = "Bijou" },
        [10258] = { name = "Rookery Guardian" },
        [10263] = { name = "Burning Felguard" },
        [10264] = { name = "Solakar Flamewreath", boss = true },
        [10268] = { name = "Gizrul the Slavener", boss = true },
        [10299] = { name = "Scarshield Infiltrator" },
        [10317] = { name = "Blackhand Elite" },
        [10318] = { name = "Blackhand Assassin" },
        [10319] = { name = "Blackhand Iron Guard" },
        [10339] = { name = "Gyth", boss = true },
        [10363] = { name = "General Drakkisath", boss = true },
        [10366] = { name = "Rage Talon Dragon Guard" },
        [10371] = { name = "Rage Talon Captain" },
        [10372] = { name = "Rage Talon Fire Tongue" },
        [10374] = { name = "Spire Spider" },
        [10376] = { name = "Crystal Fang", boss = true },
        [10429] = { name = "Warchief Rend Blackhand", boss = true },
        [10430] = { name = "The Beast", boss = true },
        [10447] = { name = "Chromatic Dragonspawn" },
        [10509] = { name = "Jed Runewatcher", boss = true },
        [10584] = { name = "Urok Doomhowl", boss = true },
        [10596] = { name = "Mother Smolderweb", boss = true },
        [10680] = { name = "Summoned Blackhand Dreadweaver" },
        [10681] = { name = "Summoned Blackhand Veteran" },
        [10683] = { name = "Rookery Hatcher" },
        [10740] = { name = "Awbee" },
        [10742] = { name = "Blackhand Dragon Handler" },
        [10762] = { name = "Blackhand Thug" },
        [10776] = { name = "Pip Quickwit" },
        [10814] = { name = "Chromatic Elite Guard" },
        [10899] = { name = "Goraluk Anvilcrack", boss = true },
        [16042] = { name = "Lord Valthalak", boss = true },
        [16073] = { name = "Spirit of Lord Valthalak" },
    },
    [230] = { -- Blackrock Depths
        [8889] = { name = "Anvilrage Overseer" },
        [8890] = { name = "Anvilrage Warden" },
        [8891] = { name = "Anvilrage Guardsman" },
        [8892] = { name = "Anvilrage Footman" },
        [8893] = { name = "Anvilrage Soldier" },
        [8894] = { name = "Anvilrage Medic" },
        [8895] = { name = "Anvilrage Officer" },
        [8898] = { name = "Anvilrage Marshal" },
        [8899] = { name = "Doomforge Dragoon" },
        [8903] = { name = "Anvilrage Captain" },
        [8905] = { name = "Warbringer Construct" },
        [8906] = { name = "Ragereaver Golem" },
        [8907] = { name = "Wrath Hammer Construct" },
        [8908] = { name = "Molten War Golem" },
        [8909] = { name = "Fireguard" },
        [8910] = { name = "Blazing Fireguard" },
        [8911] = { name = "Fireguard Destroyer" },
        [8912] = { name = "Twilight's Hammer Torturer" },
        [8913] = { name = "Twilight Emissary" },
        [8914] = { name = "Twilight Bodyguard" },
        [8923] = { name = "Panzor the Invincible", boss = true },
        [8929] = { name = "Princess Moira Bronzebeard", boss = true },
        [8982] = { name = "Ironhand Guardian" },
        [8983] = { name = "Golem Lord Argelmach", boss = true },
        [9016] = { name = "Bael'Gar", boss = true },
        [9017] = { name = "Lord Incendius", boss = true },
        [9018] = { name = "High Interrogator Gerstahn", boss = true },
        [9019] = { name = "Emperor Dagran Thaurissan", boss = true },
        [9020] = { name = "Commander Gor'shak" },
        [9021] = { name = "Kharan Mighthammer" },
        [9022] = { name = "Dughal Stormwing" },
        [9023] = { name = "Marshal Windsor" },
        [9024] = { name = "Pyromancer Loregrain", boss = true },
        [9025] = { name = "Lord Roccor", boss = true },
        [9027] = { name = "Gorosh the Dervish", boss = true },
        [9028] = { name = "Grizzle", boss = true },
        [9029] = { name = "Eviscerator", boss = true },
        [9030] = { name = "Ok'thor the Breaker", boss = true },
        [9031] = { name = "Anub'shiah", boss = true },
        [9032] = { name = "Hedrum the Creeper", boss = true },
        [9033] = { name = "General Angerforge", boss = true },
        [9034] = { name = "Hate'rel" },
        [9035] = { name = "Anger'rel" },
        [9036] = { name = "Vile'rel" },
        [9037] = { name = "Gloom'rel" },
        [9038] = { name = "Seeth'rel" },
        [9039] = { name = "Doom'rel", boss = true },
        [9040] = { name = "Dope'rel" },
        [9041] = { name = "Warder Stilgiss", boss = true },
        [9042] = { name = "Verek" },
        [9056] = { name = "Fineous Darkvire", boss = true },
        [9156] = { name = "Ambassador Flamelash", boss = true },
        [9319] = { name = "Houndmaster Grebmar", boss = true },
        [9398] = { name = "Twilight's Hammer Executioner" },
        [9438] = { name = "Dark Keeper Bethek" },
        [9439] = { name = "Dark Keeper Uggel" },
        [9441] = { name = "Dark Keeper Zimrel" },
        [9442] = { name = "Dark Keeper Ofgut" },
        [9443] = { name = "Dark Keeper Pelver" },
        [9445] = { name = "Dark Guard" },
        [9476] = { name = "Watchman Doomgrip" },
        [9499] = { name = "Plugger Spazzring", boss = true },
        [9500] = { name = "Mistress Nagmara" },
        [9502] = { name = "Phalanx", boss = true },
        [9537] = { name = "Hurley Blackbreath", boss = true },
        [9541] = { name = "Blackbreath Crony" },
        [9543] = { name = "Ribbly Screwspigot", boss = true },
        [9554] = { name = "Hammered Patron" },
        [9677] = { name = "Ograbisi" },
        [9678] = { name = "Shill Dinger" },
        [9679] = { name = "Tobias Seecher" },
        [9680] = { name = "Crest Killer" },
        [9681] = { name = "Jaz" },
        [9938] = { name = "Magmus", boss = true },
        [10043] = { name = "Ribbly's Crony" },
        [16059] = { name = "Theldren" },
    },
    [249] = { -- Onyxia's Lair
        [10184] = { name = "Onyxia", boss = true, creature = "Dragonkin" },
        [11262] = { name = "Onyxian Whelp", creature = "Dragonkin", fight = "Onyxia" },
        [12129] = { name = "Onyxian Warder", creature = "Dragonkin" },
        [267197] = { name = "Onyxian Lair Guard", creature = "Dragonkin", fight = "Onyxia" },
    },
    [289] = { -- Scholomance
        [1853] = { name = "Darkmaster Gandling", boss = true },
        [10432] = { name = "Vectus", boss = true },
        [10433] = { name = "Marduk Blackpool", boss = true },
        [10469] = { name = "Scholomance Adept" },
        [10470] = { name = "Scholomance Neophyte" },
        [10471] = { name = "Scholomance Acolyte" },
        [10472] = { name = "Scholomance Occultist" },
        [10475] = { name = "Scholomance Student" },
        [10476] = { name = "Scholomance Necrolyte" },
        [10477] = { name = "Scholomance Necromancer" },
        [10478] = { name = "Splintered Skeleton" },
        [10486] = { name = "Risen Warrior" },
        [10487] = { name = "Risen Protector" },
        [10488] = { name = "Risen Construct" },
        [10489] = { name = "Risen Guard" },
        [10491] = { name = "Risen Bonewarder" },
        [10495] = { name = "Diseased Ghoul" },
        [10498] = { name = "Spectral Tutor" },
        [10499] = { name = "Spectral Researcher" },
        [10500] = { name = "Spectral Teacher" },
        [10502] = { name = "Lady Illucia Barov", boss = true },
        [10503] = { name = "Jandice Barov", boss = true },
        [10504] = { name = "Lord Alexei Barov", boss = true },
        [10505] = { name = "Instructor Malicia", boss = true },
        [10506] = { name = "Kirtonos the Herald", boss = true },
        [10507] = { name = "The Ravenian", boss = true },
        [10508] = { name = "Ras Frostwhisper", boss = true },
        [10901] = { name = "Lorekeeper Polkelt", boss = true },
        [11257] = { name = "Scholomance Handler" },
        [11261] = { name = "Doctor Theolen Krastinov", boss = true },
        [11551] = { name = "Necrofiend" },
        [11582] = { name = "Scholomance Dark Summoner" },
        [11622] = { name = "Rattlegore", boss = true },
        [14516] = { name = "Death Knight Darkreaver" },
        [14518] = { name = "Aspect of Banality" },
        [14519] = { name = "Aspect of Corruption" },
        [14520] = { name = "Aspect of Malice" },
        [14521] = { name = "Aspect of Shadow" },
        [14695] = { name = "Lord Blackwood" },
        [14861] = { name = "Blood Steward of Kirtonos" },
    },
    [329] = { -- Stratholme
        [10381] = { name = "Ravaged Cadaver" },
        [10382] = { name = "Mangled Cadaver" },
        [10384] = { name = "Spectral Citizen" },
        [10385] = { name = "Ghostly Citizen" },
        [10393] = { name = "Skul", boss = true },
        [10394] = { name = "Black Guard Sentry" },
        [10398] = { name = "Thuzadin Shadowcaster" },
        [10400] = { name = "Thuzadin Necromancer" },
        [10405] = { name = "Plague Ghoul" },
        [10406] = { name = "Ghoul Ravener" },
        [10407] = { name = "Fleshflayer Ghoul" },
        [10408] = { name = "Rockwing Gargoyle" },
        [10409] = { name = "Rockwing Screecher" },
        [10412] = { name = "Crypt Crawler" },
        [10413] = { name = "Crypt Beast" },
        [10414] = { name = "Patchwork Horror" },
        [10415] = { name = "Ash'ari Crystal" },
        [10416] = { name = "Bile Spewer" },
        [10417] = { name = "Venom Belcher" },
        [10418] = { name = "Crimson Guardsman" },
        [10419] = { name = "Crimson Conjuror" },
        [10420] = { name = "Crimson Initiate" },
        [10421] = { name = "Crimson Defender" },
        [10422] = { name = "Crimson Sorcerer" },
        [10423] = { name = "Crimson Priest" },
        [10424] = { name = "Crimson Gallant" },
        [10425] = { name = "Crimson Battle Mage" },
        [10426] = { name = "Crimson Inquisitor" },
        [10435] = { name = "Magistrate Barthilas", boss = true },
        [10436] = { name = "Baroness Anastari", boss = true },
        [10437] = { name = "Nerub'enkan", boss = true },
        [10438] = { name = "Maleki the Pallid", boss = true },
        [10439] = { name = "Ramstein the Gorger", boss = true },
        [10440] = { name = "Baron Rivendare", boss = true },
        [10463] = { name = "Shrieking Banshee" },
        [10464] = { name = "Wailing Banshee" },
        [10516] = { name = "The Unforgiven", boss = true },
        [10558] = { name = "Hearthsinger Forresten", boss = true },
        [10808] = { name = "Timmy the Cruel", boss = true },
        [10809] = { name = "Stonespine", boss = true },
        [10811] = { name = "Archivist Galford", boss = true },
        [10812] = { name = "Grand Crusader Dathrohan" },
        [10813] = { name = "Balnazzar", boss = true },
        [10997] = { name = "Cannon Master Willey", boss = true },
        [11032] = { name = "Malor the Zealous" },
        [11043] = { name = "Crimson Monk" },
        [11058] = { name = "Ezra Grimm" },
        [11082] = { name = "Stratholme Courier" },
        [11120] = { name = "Crimson Hammersmith" },
        [11121] = { name = "Black Guard Swordsmith" },
        [11142] = { name = "Undead Postman" },
        [11143] = { name = "Postmaster Malown", boss = true },
        [14684] = { name = "Balzaphon" },
    },
    [349] = { -- Maraudon
        [11784] = { name = "Theradrim Guardian" },
        [11790] = { name = "Putridus Satyr" },
        [11791] = { name = "Putridus Trickster" },
        [11792] = { name = "Putridus Shadowstalker" },
        [11793] = { name = "Celebrian Dryad" },
        [11794] = { name = "Sister of Celebrian" },
        [12201] = { name = "Princess Theradras", boss = true },
        [12203] = { name = "Landslide", boss = true },
        [12206] = { name = "Primordial Behemoth" },
        [12207] = { name = "Thessala Hydra" },
        [12219] = { name = "Barbed Lasher" },
        [12220] = { name = "Constrictor Vine" },
        [12221] = { name = "Noxious Slime" },
        [12222] = { name = "Creeping Sludge" },
        [12223] = { name = "Cavern Lurker" },
        [12224] = { name = "Cavern Shambler" },
        [12225] = { name = "Celebras the Cursed", boss = true },
        [12236] = { name = "Lord Vyletongue", boss = true },
        [12237] = { name = "Meshlok the Harvester", boss = true },
        [12238] = { name = "Zaetar's Spirit" },
        [12242] = { name = "Spirit of Maraudos" },
        [12243] = { name = "Spirit of Veng" },
        [12258] = { name = "Razorlash", boss = true },
        [13141] = { name = "Deeprot Stomper" },
        [13142] = { name = "Deeprot Tangler" },
        [13282] = { name = "Noxxion", boss = true },
        [13323] = { name = "Subterranean Diemetradon" },
        [13596] = { name = "Rotgrip", boss = true },
        [13601] = { name = "Tinkerer Gizlock", boss = true },
        [13716] = { name = "Celebras the Redeemed" },
        [13738] = { name = "Veng" },
        [13739] = { name = "Maraudos" },
    },
    [389] = { -- Ragefire Chasm
        [11318] = { name = "Ragefire Trogg" },
        [11319] = { name = "Ragefire Shaman" },
        [11320] = { name = "Earthborer" },
        [11321] = { name = "Molten Elemental" },
        [11322] = { name = "Searing Blade Cultist" },
        [11323] = { name = "Searing Blade Enforcer" },
        [11324] = { name = "Searing Blade Warlock" },
        [11517] = { name = "Oggleflint", boss = true },
        [11518] = { name = "Jergosh the Invoker", boss = true },
        [11519] = { name = "Bazzalan", boss = true },
        [11520] = { name = "Taragaman the Hungerer", boss = true },
    },
    [429] = { -- Dire Maul
        [11441] = { name = "Gordok Brute" },
        [11444] = { name = "Gordok Mage-Lord" },
        [11445] = { name = "Gordok Captain" },
        [11446] = { name = "Gordok Spirit" },
        [11448] = { name = "Gordok Warlock" },
        [11450] = { name = "Gordok Reaver" },
        [11451] = { name = "Wildspawn Satyr" },
        [11452] = { name = "Wildspawn Rogue" },
        [11453] = { name = "Wildspawn Trickster" },
        [11454] = { name = "Wildspawn Betrayer" },
        [11455] = { name = "Wildspawn Felsworn" },
        [11456] = { name = "Wildspawn Shadowstalker" },
        [11457] = { name = "Wildspawn Hellcaller" },
        [11458] = { name = "Petrified Treant" },
        [11459] = { name = "Ironbark Protector" },
        [11461] = { name = "Warpwood Guardian" },
        [11462] = { name = "Warpwood Treant" },
        [11464] = { name = "Warpwood Tangler" },
        [11465] = { name = "Warpwood Stomper" },
        [11466] = { name = "Highborne Summoner" },
        [11467] = { name = "Tsu'zee", boss = true },
        [11469] = { name = "Eldreth Seether" },
        [11470] = { name = "Eldreth Sorcerer" },
        [11471] = { name = "Eldreth Apparition" },
        [11472] = { name = "Eldreth Spirit" },
        [11473] = { name = "Eldreth Spectre" },
        [11475] = { name = "Eldreth Phantasm" },
        [11480] = { name = "Arcane Aberration" },
        [11483] = { name = "Mana Remnant" },
        [11484] = { name = "Residual Monstrosity" },
        [11486] = { name = "Prince Tortheldrin", boss = true },
        [11487] = { name = "Magister Kalendris", boss = true },
        [11488] = { name = "Illyanna Ravenoak", boss = true },
        [11489] = { name = "Tendris Warpwood", boss = true },
        [11490] = { name = "Zevrim Thornhoof", boss = true },
        [11491] = { name = "Old Ironbark" },
        [11492] = { name = "Alzzin the Wildshaper", boss = true },
        [11496] = { name = "Immol'thar", boss = true },
        [11501] = { name = "King Gordok", boss = true },
        [13021] = { name = "Warpwood Crusher" },
        [13196] = { name = "Phase Lasher" },
        [13197] = { name = "Fel Lash" },
        [13280] = { name = "Hydrospawn", boss = true },
        [13285] = { name = "Death Lash" },
        [14303] = { name = "Petrified Guardian" },
        [14308] = { name = "Ferra" },
        [14321] = { name = "Guard Fengus", boss = true },
        [14322] = { name = "Stomper Kreeg", boss = true },
        [14323] = { name = "Guard Slip'kik", boss = true },
        [14324] = { name = "Cho'Rush the Observer", boss = true },
        [14325] = { name = "Captain Kromcrush", boss = true },
        [14326] = { name = "Guard Mol'dar", boss = true },
        [14327] = { name = "Lethtendris", boss = true },
        [14349] = { name = "Pimgib" },
        [14351] = { name = "Gordok Bushwacker" },
        [14353] = { name = "Mizzle the Crafty" },
        [14354] = { name = "Pusillin" },
        [14358] = { name = "Shen'dralar Ancient" },
        [14368] = { name = "Lorekeeper Lydros" },
        [14369] = { name = "Shen'dralar Zealot" },
        [14371] = { name = "Shen'dralar Provisioner" },
        [14381] = { name = "Lorekeeper Javon" },
        [14382] = { name = "Lorekeeper Mykos" },
        [14383] = { name = "Lorekeeper Kildrath" },
        [14398] = { name = "Eldreth Darter" },
        [14399] = { name = "Arcane Torrent" },
        [14502] = { name = "Xorothian Dreadsteed" },
        [14506] = { name = "Lord Hel'nurath", boss = true },
        [14690] = { name = "Revanchion" },
    },
    [2959] = { -- City of Dalaran
        [245999] = { name = "Arcane Anomaly", boss = true },
        [246003] = { name = "Fel Ancient", boss = true },
        [246008] = { name = "Mana Devourer", boss = true },
        [246016] = { name = "Arcanic Enigma", boss = true },
        [246017] = { name = "Unstable Sentinel", boss = true },
        [246020] = { name = "Shade of the Archmage", boss = true },
        [246600] = { name = "Mana Echo" },
        [246990] = { name = "Phantasm" },
        [246992] = { name = "Arcane Echo" },
        [246993] = { name = "Mana Stalker" },
        [247032] = { name = "Lyn the Ignored", boss = true },
        [247126] = { name = "Atrexis the Grave Knight", boss = true },
    },
    [2981] = { -- Hyjal Summit
        [249474] = { name = "Rustleaf Fox", creature = "Beast" },
        [249787] = { name = "Anara Chillwind", boss = true, creature = "Humanoid", fight = "Priestess of the Eclipse" },
        [249790] = { name = "Bandalar, Summit Guardian", boss = true, creature = "Humanoid", fight = "Bandalar" },
        [249823] = { name = "Treant", creature = "Elemental", fight = "Bandalar" },
        [250070] = { name = "Old Gloomlurker", boss = true, creature = "Elemental" },
        [250071] = { name = "Stormwraith", boss = true, creature = "Beast", fight = "Sylvestris Dusksong" },
        [250074] = { name = "Tracker Stillwind", boss = true, creature = "Humanoid", fight = "Wild Hunt Tracker" },
        [250075] = { name = "Gharalis the Abyssal", boss = true, creature = "Undead" },
        [250076] = { name = "Ancient of Decay", boss = true, creature = "Elemental" },
        [250077] = { name = "Kathris", boss = true, creature = "Undead", fight = "Kathris the Haunted" },
        [250078] = { name = "Nythus the Dreambound", boss = true, creature = "Dragonkin" },
        [250079] = { name = "Valdrus Blackthorne", boss = true, creature = "Humanoid", fight = "The Wild King" },
        [250080] = { name = "Basaltus", boss = true, creature = "Giant", fight = "Time-Lost Battalion" },
        [250081] = { name = "Vaelorian", boss = true, creature = "Humanoid", fight = "Time-Lost Battalion" },
        [250082] = { name = "Elder Sendariel", boss = true, creature = "Humanoid", fight = "Council of Thorns" },
        [250083] = { name = "Lady Starsong", boss = true, creature = "Humanoid", fight = "Council of Thorns" },
        [250084] = { name = "Baelin Ashleaf", boss = true, creature = "Humanoid", fight = "Council of Thorns" },
        [250085] = { name = "Mave Whisperwind", boss = true, creature = "Humanoid", fight = "Council of Thorns" },
        [253745] = { name = "Steelbark Ancient", creature = "Elemental" },
        [253861] = { name = "Elder Minderel", boss = true, creature = "Humanoid", fight = "Restoring the Polar God" },
        [254160] = { name = "Huntress Aelandra", creature = "Humanoid", fight = "Restoring the Polar God" },
        [254161] = { name = "Huntress Sylandris", creature = "Humanoid", fight = "Restoring the Polar God" },
        [254472] = { name = "Kathris", creature = "Undead", fight = "Gharalis the Abyssal" },
        [256470] = { name = "Ancient Protector", creature = "Giant" },
        [256477] = { name = "Druid of the Talon", creature = "Humanoid" },
        [256478] = { name = "Druid of the Claw", creature = "Humanoid" },
        [256479] = { name = "Snow Giant", creature = "Giant" },
        [256480] = { name = "Mountain Giant", creature = "Giant" },
        [256481] = { name = "Blackthorne Sentinel", creature = "Humanoid" },
        [256490] = { name = "Blackthorne Huntress", creature = "Humanoid" },
        [256500] = { name = "Elder Shardtooth", creature = "Beast" },
        [256502] = { name = "Frostsaber", creature = "Beast" },
        [256503] = { name = "Elder Nightsaber", creature = "Beast" },
        [256506] = { name = "Blackthorne Ranger", creature = "Humanoid" },
        [256654] = { name = "Wild Spirit", creature = "Elemental", fight = "The Wild King" },
        [256746] = { name = "Silken Tomb", fight = "The Wild King" },
        [256819] = { name = "Fragmented Soul", creature = "Undead", fight = "Kathris the Haunted" },
        [257210] = { name = "Crushing Bramble", fight = "Nythus the Dreambound" },
        [257495] = { name = "Mist-Forgotten Horror", creature = "Elemental", fight = "Old Gloomlurker" },
        [257638] = { name = "Sylvestris Dusksong", boss = true, creature = "Humanoid" },
        [260779] = { name = "Ancient Protector", creature = "Giant" },
        [260786] = { name = "Stone Giant", creature = "Giant" },
        [260787] = { name = "Elder Frostsaber", creature = "Beast" },
        [261790] = { name = "Astraea", boss = true, creature = "Dragonkin", fight = "Time-Lost Battalion" },
        [262443] = { name = "Underdusk Frenzy", creature = "Beast" },
        [262445] = { name = "Ancient Crocolisk", creature = "Beast" },
        [263294] = { name = "Priestess of the Moon", creature = "Humanoid" },
        [263298] = { name = "Dryad", creature = "Humanoid" },
        [263338] = { name = "Rotting Keeper", creature = "Humanoid" },
        [263407] = { name = "Spectral Mauler", creature = "Elemental" },
        [263450] = { name = "Mistborn Ravager", creature = "Elemental" },
        [264133] = { name = "Huntress", creature = "Humanoid", fight = "Time-Lost Battalion" },
        [264134] = { name = "Dryad", creature = "Humanoid", fight = "Time-Lost Battalion" },
        [264135] = { name = "Druid of the Claw", creature = "Humanoid", fight = "Time-Lost Battalion" },
        [264137] = { name = "Archer", creature = "Humanoid", fight = "Time-Lost Battalion" },
        [264138] = { name = "Treant Sapling", creature = "Elemental", fight = "Time-Lost Battalion" },
        [264192] = { name = "Ghoul", creature = "Undead" },
        [264193] = { name = "Banshee", creature = "Undead" },
        [265016] = { name = "Seeping Wretch", creature = "Elemental" },
        [265018] = { name = "Sunless Atrocity", creature = "Elemental" },
        [265113] = { name = "Foglurker", creature = "Humanoid", fight = "Old Gloomlurker" },
        [265265] = { name = "Howling Matriarch", creature = "Beast" },
        [265271] = { name = "Blackthorne Sentinel", creature = "Humanoid" },
        [265272] = { name = "Blackthorne Ranger", creature = "Humanoid" },
        [265462] = { name = "Umbral Void", fight = "Priestess of the Eclipse" },
        [265464] = { name = "Anara Chillwind", fight = "Priestess of the Eclipse" },
        [270731] = { name = "Blackthorne Sentinel", creature = "Humanoid", fight = "Restoring the Polar God" },
        [270764] = { name = "Druid of the Talon", creature = "Beast", fight = "Restoring the Polar God" },
        [270765] = { name = "Druid of the Claw", creature = "Beast", fight = "Restoring the Polar God" },
        [274411] = { name = "Fungus", fight = "Ancient of Decay" },
        [275929] = { name = "Treant", creature = "Elemental", fight = "Council of Thorns" },
        [276773] = { name = "Crypt Fiend", creature = "Undead" },
        [276774] = { name = "Crypt Scarab" },
        [276781] = { name = "Abomination", creature = "Undead" },
        [276806] = { name = "Giant Infernal", creature = "Demon" },
    },
    [2998] = { -- Excavation Site: Wetlands
        [260322] = { name = "Saltspine", boss = true },
        [260325] = { name = "Shadetooth", boss = true },
        [260326] = { name = "Relic Guardian", boss = true },
        [260800] = { name = "Thicket Lurker" },
        [260801] = { name = "Thicket Hunter" },
        [260802] = { name = "Thicket Matriarch" },
        [260803] = { name = "Highland Spider" },
        [260804] = { name = "Highland Lurker" },
        [260808] = { name = "Highland Horror" },
        [271732] = { name = "Thicket Stalker" },
        [275044] = { name = "Dragonmaw Warder" },
        [275045] = { name = "Dragonmaw Saboteur" },
        [275046] = { name = "Dragonmaw Thaumaturgist" },
        [275049] = { name = "Captive Fire Elemental" },
    },
    [2999] = { -- Ruins of Lordaeron
        [250483] = { name = "Witherfang", boss = true },
        [250631] = { name = "The Abandoned", boss = true },
        [250657] = { name = "Rath'mael", boss = true },
        [250660] = { name = "The Baron", boss = true },
        [256035] = { name = "Viktor the Vile", boss = true },
        [256097] = { name = "Bjork", boss = true },
    },
    [3039] = { -- Krol'dok Stronghold
        [258968] = { name = "Overseer Mugg", boss = true },
    },
    [3052] = { -- Barrow Deeps
        [259866] = { name = "Well of Sorrow", boss = true, creature = "Elemental" },
        [259867] = { name = "Chillhowl", boss = true, creature = "Beast" },
        [259902] = { name = "Khalith the Dreadspinner", boss = true, creature = "Beast" },
        [259904] = { name = "Elder Tangleclaw", boss = true, creature = "Humanoid" },
        [259905] = { name = "Ravus", boss = true, creature = "Demon", fight = "Ravus and Darlissa" },
        [259906] = { name = "Darlissa", boss = true, creature = "Demon", fight = "Ravus and Darlissa" },
        [259907] = { name = "Amethrax", boss = true, creature = "Giant" },
        [259911] = { name = "Del'lynar Songwood", boss = true, creature = "Humanoid" },
        [259912] = { name = "Sonya Darkhallow", boss = true, creature = "Humanoid", fight = "The Fallen Warden" },
        [259913] = { name = "Umbrinoth", boss = true, creature = "Demon" },
        [260151] = { name = "Hoarfrost Revenant", creature = "Elemental" },
        [260152] = { name = "Frost Elemental", creature = "Elemental" },
        [260154] = { name = "Frost Giant", creature = "Giant" },
        [260433] = { name = "Fungal Abomination", creature = "Elemental" },
        [260435] = { name = "Unstable Spore", creature = "Elemental" },
        [260451] = { name = "Forlorn Sentinel", creature = "Undead" },
        [260452] = { name = "Phantom Druid", creature = "Undead" },
        [260455] = { name = "Doomed Naturalist", creature = "Undead" },
        [260456] = { name = "Spectral Wildkin", creature = "Undead" },
        [260574] = { name = "Deathvenom Spiderling", creature = "Beast" },
        [260575] = { name = "Deathvenom Spider", creature = "Beast" },
        [261108] = { name = "Avatar of Vengeance", creature = "Humanoid", fight = "The Fallen Warden" },
        [264341] = { name = "Coiled Gallows", fight = "Khalith the Dreadspinner" },
        [264530] = { name = "Spirit of Vengeance", fight = "The Fallen Warden" },
        [264891] = { name = "Corrupted Tear", creature = "Elemental", fight = "Well of Sorrow" },
        [265648] = { name = "Blistering Carbuncle", creature = "Elemental" },
        [265694] = { name = "Deathvenom Crawler", creature = "Beast" },
        [265713] = { name = "Fungal Brute" },
        [265728] = { name = "Arcane Image", fight = "Del'lynar Songwood" },
        [265793] = { name = "Fel Imp", creature = "Demon", fight = "Umbrinoth" },
        [265803] = { name = "Infernal", creature = "Demon", fight = "Umbrinoth" },
        [266079] = { name = "Felhunter", creature = "Demon", fight = "Umbrinoth" },
        [266100] = { name = "Enraged Felguard", creature = "Demon", fight = "Umbrinoth" },
        [266586] = { name = "Deepfrost Weaver", creature = "Beast" },
        [266590] = { name = "Deepscar Yeti", creature = "Humanoid" },
        [266592] = { name = "Deepscar Wendigo", creature = "Humanoid" },
        [266595] = { name = "Deepscar Seer", creature = "Humanoid" },
        [266598] = { name = "Deepscar Brute", creature = "Humanoid" },
        [266605] = { name = "Deepfrost Matriarch", creature = "Beast" },
        [266607] = { name = "Deepfrost Spiderling", creature = "Beast" },
        [266749] = { name = "Ice Elemental", creature = "Elemental" },
        [267484] = { name = "Earth Totem", fight = "Elder Tangleclaw" },
        [267487] = { name = "Fire Totem", fight = "Elder Tangleclaw" },
        [267488] = { name = "Water Totem", fight = "Elder Tangleclaw" },
        [267489] = { name = "Wind Totem", fight = "Elder Tangleclaw" },
        [267527] = { name = "Blackmaw Totemic", creature = "Humanoid" },
        [267528] = { name = "Blackmaw Avenger", creature = "Humanoid" },
        [267530] = { name = "Blackmaw Augur", creature = "Humanoid" },
        [267531] = { name = "Blackmaw Defender", creature = "Humanoid" },
        [267532] = { name = "Blackmaw Shaman", creature = "Humanoid" },
        [267533] = { name = "Blackmaw Warrior", creature = "Humanoid" },
        [267535] = { name = "Blackmaw Ursa", creature = "Humanoid" },
        [267629] = { name = "Raging Rumbler", creature = "Elemental", fight = "Elder Tangleclaw" },
        [267799] = { name = "Blackmaw Hunter", creature = "Humanoid" },
        [267834] = { name = "Crystal Revenant", creature = "Elemental" },
        [267967] = { name = "Vor'danaar Huntress", creature = "Humanoid" },
        [267968] = { name = "Vor'danaar Sentinel", creature = "Humanoid" },
        [267969] = { name = "Vor'danaar Priestess", creature = "Humanoid" },
        [267979] = { name = "Vor'danaar Sentry", creature = "Humanoid" },
        [268017] = { name = "Vor'danaar Wildkin", creature = "Humanoid" },
        [268076] = { name = "Healing Ward" },
        [268077] = { name = "Fire Nova Totem" },
        [268252] = { name = "Nightsaber", creature = "Beast" },
        [268428] = { name = "Crushing Waters", fight = "Elder Tangleclaw" },
        [269090] = { name = "Hungering Felhound", creature = "Demon" },
        [271308] = { name = "Broodweaver Arrax", boss = true, creature = "Beast", fight = "Khalith the Dreadspinner" },
        [271356] = { name = "Stone Giant", creature = "Giant" },
        [271381] = { name = "Rime Elemental", creature = "Elemental" },
        [271405] = { name = "Legashi Spiritcaller", creature = "Demon" },
        [271408] = { name = "Fel Pollutant", creature = "Elemental" },
        [271411] = { name = "Legashi Warlock", creature = "Demon" },
        [271412] = { name = "Legashi Slayer", creature = "Demon" },
        [271413] = { name = "Enslaved Felhunter", creature = "Demon" },
        [271418] = { name = "Fel Imp", creature = "Demon" },
        [271419] = { name = "Blackmaw Screecher", creature = "Beast" },
        [271484] = { name = "Guardian Effigy", fight = "The Fallen Warden" },
        [271494] = { name = "Vor'danaar Jailer", creature = "Humanoid" },
        [272552] = { name = "Guardian Effigy", fight = "The Fallen Warden" },
        [272553] = { name = "Guardian Effigy", fight = "The Fallen Warden" },
        [277690] = { name = "Ze'flaera", creature = "Dragonkin" },
        [277691] = { name = "Oghma", creature = "Humanoid" },
    },
    [3065] = { -- Hall of Thanes
        [261306] = { name = "Faldrim Anvilmar", boss = true },
        [261311] = { name = "Plunder", boss = true },
        [261316] = { name = "Magmatus", boss = true },
        [261319] = { name = "Durgen Dirgehammer", boss = true },
        [263389] = { name = "Enraged Apparition" },
        [263390] = { name = "Tormented Soul" },
        [263396] = { name = "Dark Iron Looter" },
        [263397] = { name = "Dark Iron Engineer" },
        [263438] = { name = "Dark Iron Summoner" },
        [263466] = { name = "Lesser Stone Golem" },
        [263467] = { name = "Fiery Assistant" },
        [263470] = { name = "Bloodhound Runt" },
    },
}
-- END GENERATED mobs

-- Mobs probably in a Forever dungeon, not yet seen there: QuestieDB names whose ids sit
-- next to a known mob's. Written by scripts/mfd-questie-likely.py; a mob that becomes
-- known drops out when it is run again.
-- BEGIN GENERATED likely
Mobs.likelyByInstance = {
    [2959] = { -- City of Dalaran
        [246602] = "Mana Fiend",
        [246991] = "Magister Hawkhelm",
        [247003] = "Seeking Remnant",
        [247033] = "Bloodshrike",
    },
    [2998] = { -- Excavation Site: Wetlands
        [260796] = "Marsh Crocolisk",
        [260797] = "Elder Crocolisk",
        [260798] = "Young Crocolisk",
        [260799] = "Young Riptooth",
        [260807] = "Highland Creeper",
        [260810] = "Highland Snapper",
        [275033] = "Bluffbruiser",
        [275038] = "Brackenwall Smasher",
        [275042] = "Furious Brave",
        [275047] = "Furious Dolanaar Sentinel",
        [275048] = "Furious Feathermoon Sentinel",
        [275052] = "Furious Moonglade Warden",
        [275055] = "Everlook Enforcer",
    },
    [2999] = { -- Ruins of Lordaeron
        [250484] = "Spider",
        [250488] = "Tarantula",
        [250619] = "Broodwidow",
        [250620] = "Shrieking Banshee",
        [250621] = "Cadaver",
        [250625] = "Broodling",
        [250628] = "Dark Rider",
        [250629] = "Stone Watcher",
        [250649] = "Mindless Undead",
        [250650] = "Wailing Banshee",
        [250651] = "Vengeful Citizen",
        [250652] = "Spiteful Phantom",
        [250653] = "Spectral Citizen",
        [250654] = "Ghostly Citizen",
        [256040] = "Deep Widow",
        [256102] = "Crest of Lordaeron",
    },
    [3039] = { -- Krol'dok Stronghold
        [258976] = "Slumbering Druid",
    },
    [3065] = { -- Hall of Thanes
        [261330] = "Bik Zipzit",
        [263394] = "Bethra'zel",
        [263426] = "Mazzogore the Weak",
        [263427] = "Bethra'zel the Feeble",
    },
}
-- END GENERATED likely

-- Raid mobs the client's data or Wowhead names beside the raids' own, not seen in any uploaded
-- log yet: shown as "maybe" like the likely ones, and dropped from the list once known. Kept by
-- hand (2026-12-30), apart from the likely block so the weekly sync does not lose them.
-- BEGIN GENERATED unseen
Mobs.unseenByInstance = {
    [2981] = { -- Hyjal Summit
        [250063] = "Grizzled Timbermaw Bear",
        [250072] = "Feral Timbermaw Boar",
        [256469] = "Ancient of War",
        [256471] = "Ancient Sapling",
        [256475] = "Ancient of Lore",
        [256491] = "Enraged Hippogryph",
        [256501] = "Wolf",
        [259856] = "Force of Nature",
        [263296] = "Scout",
        [263934] = "Boulder",
        [267514] = "Dread Raven Spirit",
        [267516] = "Thunder Lizard Spirit",
        [267517] = "Spider Spirit",
        [272308] = "Rootbinder Wanolwyn",
    },
    [3052] = { -- Barrow Deeps
        [264427] = "Swollen Horror",
        [264429] = "Deathvenom Skitterer",
        [264892] = "Pure Tear",
        [266583] = "Deepfrost Skitterer",
        [266587] = "Deepfrost Creeper",
        [266602] = "Deepfrost Webspinner",
        [267526] = "Blackmaw Ambusher",
        [277474] = "Blackmaw Devotee",
    },
}
-- END GENERATED unseen

for instanceID, mobs in pairs(Mobs.unseenByInstance) do
    local likely = Mobs.likelyByInstance[instanceID] or {}
    Mobs.likelyByInstance[instanceID] = likely
    for id, name in pairs(mobs) do
        local known = Mobs.byInstance[instanceID] and Mobs.byInstance[instanceID][id]
        if not known and not likely[id] then likely[id] = name end
    end
end

-- Names earlier versions listed that are a fight's or an achievement's, not an npc's, so a
-- rule under one could never be targeted: the npcs that stand for each.
Mobs.renamed = {
    [2981] = {
        ["Bandalar"] = { 249790 },
        ["Kathris the Haunted"] = { 250077 },
        ["The Wild King"] = { 250079 },
        ["Council of Thorns"] = { 250082, 250083, 250084, 250085 },
    },
    [3052] = {
        ["Ravus and Darlissa"] = { 259905, 259906 },
    },
}

-- The raids in the order they are walked, and the trash pulled on the way to each boss, from
-- 2,310 trash pulls in the raid logs uploaded to Logs Forever by 2026-12-30. A mob is under
-- every boss it is regularly met before. One line per pack: mobs pulled together, in the order
-- they usually die. Hyjal's wings are done in any order; the bosses are in the order of Method's
-- guides (method.gg/wow-forever/raids, read 2026-12-30), and so is what to kill first in a fight
-- and which adds it has where no log shows it. Kept by hand.
Mobs.fights = {
    [249] = { -- Onyxia's Lair
        { fight = "Onyxia", encounter = 1084, trash = {
            { 12129 }, -- Onyxian Warder
        } },
    },
    [2981] = { -- Hyjal Summit
        { fight = "Bandalar", encounter = 3337,
            order = { 249823, 249790 },
            trash = {
            { 249474 }, -- Rustleaf Fox
        } },
        { fight = "Ancient of Decay", encounter = 3344, trash = {
            { 263338, 256478, 253745 }, -- Rotting Keeper, Druid of the Claw, Steelbark Ancient
        } },
        { fight = "Time-Lost Battalion", encounter = 3339,
            order = { 264137, 264133, 264134, 264135, 264138, 250081, 250080, 261790 },
            trash = {
            { 276773, 276781, 264192, 264193 }, -- Crypt Fiend, Abomination, Ghoul, Banshee
            { 276806 }, -- Giant Infernal
            { 276774 }, -- Crypt Scarab
        } },
        { fight = "Sylvestris Dusksong", encounter = 3340, trash = {
            { 265265, 265272, 263298, 265271 }, -- Howling Matriarch, Blackthorne Ranger, Dryad, Blackthorne Sentinel
            { 264138 }, -- Treant Sapling
        } },
        { fight = "Old Gloomlurker", encounter = 3338,
            order = { 257495, 265113, 250070 },
            trash = {
            { 263450, 263407, 265018, 265016 }, -- Mistborn Ravager, Spectral Mauler, Sunless Atrocity, Seeping Wretch
            { 264133 }, -- Huntress
            { 264137 }, -- Archer
        } },
        { fight = "Gharalis the Abyssal", encounter = 3345, trash = {
            { 262443 }, -- Underdusk Frenzy
            { 262445 }, -- Ancient Crocolisk
        } },
        { fight = "Kathris the Haunted", encounter = 3346,
            order = { 256819, 250077 },
            trash = {
            { 263294, 265272, 256490, 265271 }, -- Priestess of the Moon, Blackthorne Ranger, Blackthorne Huntress, Blackthorne Sentinel
            { 256477 }, -- Druid of the Talon
            { 256503, 260779, 260786 }, -- Elder Nightsaber, Ancient Protector, Stone Giant
            { 263298 }, -- Dryad
        } },
        { fight = "Priestess of the Eclipse", encounter = 3341, boss = "Anara Chillwind", trash = {
            { 256502, 263294, 260787, 265271 }, -- Frostsaber, Priestess of the Moon, Elder Frostsaber, Blackthorne Sentinel
            { 265272, 256490, 260779, 260786 }, -- Blackthorne Ranger, Blackthorne Huntress, Ancient Protector, Stone Giant
            { 256480 }, -- Mountain Giant
        } },
        { fight = "Restoring the Polar God", encounter = 3342, boss = "Elder Minderel",
            order = { 270765, 270764, 254160, 254161, 270731, 253861 },
            trash = {
            { 256502, 263294, 260787, 256490 }, -- Frostsaber, Priestess of the Moon, Elder Frostsaber, Blackthorne Huntress
            { 256500, 260786 }, -- Elder Shardtooth, Stone Giant
            { 256479 }, -- Snow Giant
        } },
        { fight = "Wild Hunt Tracker", encounter = 3343, boss = "Tracker Stillwind", trash = {} },
        { fight = "Council of Thorns", encounter = 3347, trash = {} },
        { fight = "Nythus the Dreambound", encounter = 3348,
            order = { 257210, 250078 },
            trash = {} },
        { fight = "The Wild King", encounter = 3349, boss = "Valdrus Blackthorne",
            order = { 256654, 256746, 250079 },
            trash = {} },
    },
    [3052] = { -- Barrow Deeps
        { fight = "Chillhowl", encounter = 3491, trash = {
            { 266590, 266592, 266598, 271381 }, -- Deepscar Yeti, Deepscar Wendigo, Deepscar Brute, Rime Elemental
            { 271356, 266749, 260151, 260152 }, -- Stone Giant, Ice Elemental, Hoarfrost Revenant, Frost Elemental
            { 266595 }, -- Deepscar Seer
            { 260154 }, -- Frost Giant
        } },
        { fight = "Amethrax", encounter = 3484, trash = {
            { 271356, 267834, 260152 }, -- Stone Giant, Crystal Revenant, Frost Elemental
            { 267531 }, -- Blackmaw Defender
            { 260154 }, -- Frost Giant
        } },
        { fight = "Elder Tangleclaw", encounter = 3486,
            order = { 268428, 267487, 267489, 267488, 267484, 267629, 259904 },
            trash = {
            { 267527, 268077, 267532, 267535 }, -- Blackmaw Totemic, Fire Nova Totem, Blackmaw Shaman, Blackmaw Ursa
            { 267530, 271411, 267533, 271405 }, -- Blackmaw Augur, Legashi Warlock, Blackmaw Warrior, Legashi Spiritcaller
            { 271418, 271412 }, -- Fel Imp, Legashi Slayer
            { 267531, 267528 }, -- Blackmaw Defender, Blackmaw Avenger
            { 271413, 268076 }, -- Enslaved Felhunter, Healing Ward
            { 271419, 267799 }, -- Blackmaw Screecher, Blackmaw Hunter
            { 267834 }, -- Crystal Revenant
        } },
        { fight = "Khalith the Dreadspinner", encounter = 3489, trash = {
            { 266586, 266605, 266607, 260433 }, -- Deepfrost Weaver, Deepfrost Matriarch, Deepfrost Spiderling, Fungal Abomination
            { 266592, 266598 }, -- Deepscar Wendigo, Deepscar Brute
            { 260575, 265694 }, -- Deathvenom Spider, Deathvenom Crawler
            { 267834 }, -- Crystal Revenant
        } },
        { fight = "Well of Sorrow", encounter = 3483,
            order = { 264891, 259866 },
            trash = {
            { 271408 }, -- Fel Pollutant
            { 260574, 265648, 265713, 260433 }, -- Deathvenom Spiderling, Blistering Carbuncle, Fungal Brute, Fungal Abomination
            { 266607 }, -- Deepfrost Spiderling
            { 260455, 260451, 260456, 260452 }, -- Doomed Naturalist, Forlorn Sentinel, Spectral Wildkin, Phantom Druid
            { 260575, 265694 }, -- Deathvenom Spider, Deathvenom Crawler
            { 266749 }, -- Ice Elemental
        } },
        { fight = "Del'lynar Songwood", encounter = 3487, trash = {
            { 267967, 267969, 267979, 267968 }, -- Vor'danaar Huntress, Vor'danaar Priestess, Vor'danaar Sentry, Vor'danaar Sentinel
            { 271494 }, -- Vor'danaar Jailer
            { 277690 }, -- Ze'flaera
            { 260575, 265694 }, -- Deathvenom Spider, Deathvenom Crawler
            { 268252 }, -- Nightsaber
            { 269090 }, -- Hungering Felhound
            { 268017 }, -- Vor'danaar Wildkin
        } },
        { fight = "Ravus and Darlissa", encounter = 3485, trash = {
            { 268017, 271484, 267968, 271494 }, -- Vor'danaar Wildkin, Guardian Effigy, Vor'danaar Sentinel, Vor'danaar Jailer
            { 260456 }, -- Spectral Wildkin
            { 277691 }, -- Oghma
        } },
        { fight = "The Fallen Warden", encounter = 3490, boss = "Sonya Darkhallow",
            order = { 261108, 259912 },
            trash = {
            { 267967, 267969, 267979, 267968 }, -- Vor'danaar Huntress, Vor'danaar Priestess, Vor'danaar Sentry, Vor'danaar Sentinel
            { 271484 }, -- Guardian Effigy
            { 268017 }, -- Vor'danaar Wildkin
            { 271494 }, -- Vor'danaar Jailer
            { 277691 }, -- Oghma
        } },
        { fight = "Umbrinoth", encounter = 3488,
            order = { 265793, 266100, 266079, 265803, 259913 },
            trash = {} },
    },
}

local function Lower(s)
    return type(s) == "string" and s:lower() or nil
end

function Mobs.Get(npcID, instanceID, byInstance)
    byInstance = byInstance or Mobs.byInstance
    if type(npcID) ~= "number" or type(instanceID) ~= "number" then return nil end
    local mobs = byInstance[instanceID]
    return mobs and mobs[npcID] or nil
end

function Mobs.Name(npcID, instanceID, byInstance)
    local entry = Mobs.Get(npcID, instanceID, byInstance)
    return entry and entry.name or nil
end

-- One instance's mobs as a list, bosses first, then by name, then by id.
function Mobs.ForInstance(instanceID, byInstance)
    byInstance = byInstance or Mobs.byInstance
    local list = {}
    local mobs = type(instanceID) == "number" and byInstance[instanceID]
    if not mobs then return list end
    for id, entry in pairs(mobs) do
        list[#list + 1] = { id = id, name = entry.name, boss = entry.boss == true,
            creature = entry.creature, fight = entry.fight }
    end
    table.sort(list, function(a, b)
        if a.boss ~= b.boss then return a.boss end
        if a.name ~= b.name then return a.name < b.name end
        return a.id < b.id
    end)
    return list
end

-- Every mob with exactly this name, ignoring case, by instance then id.
function Mobs.Find(name, byInstance)
    byInstance = byInstance or Mobs.byInstance
    local want = Lower(name)
    local hits = {}
    if not want or want == "" then return hits end
    for instanceID, mobs in pairs(byInstance) do
        for id, entry in pairs(mobs) do
            if Lower(entry.name) == want then hits[#hits + 1] = { id = id, instance = instanceID } end
        end
    end
    table.sort(hits, function(a, b)
        if a.instance ~= b.instance then return a.instance < b.instance end
        return a.id < b.id
    end)
    return hits
end

function Mobs.Count(byInstance)
    byInstance = byInstance or Mobs.byInstance
    local mobs, instances = 0, 0
    for _, list in pairs(byInstance) do
        instances = instances + 1
        for _ in pairs(list) do mobs = mobs + 1 end
    end
    return mobs, instances
end

-- A mob can be in several sections: some trash also joins a boss fight. npcs has one id per
-- name, in kill order: the fight's own order, then any other bosses and adds of it. The last section, "other", holds
-- the known mobs no pull and no fight places; it is also where an unknown mob belongs.
function Mobs.Sections(instanceID, fights, byInstance)
    fights = fights or Mobs.fights
    byInstance = byInstance or Mobs.byInstance
    local order = type(instanceID) == "number" and fights[instanceID]
    if not order then return nil end
    local known = Mobs.ForInstance(instanceID, byInstance)
    local out, placed = {}, {}
    local function Section(id, kind, name, encounter)
        local section = { id = id, kind = kind, name = name, encounter = encounter, npcs = {}, names = {}, has = {} }
        out[#out + 1] = section
        return section
    end
    local function Put(section, id, name)
        local key = Lower(name)
        section.has[id] = true
        placed[key] = true
        if not section.has[key] then
            section.has[key] = true
            section.npcs[#section.npcs + 1] = id
            section.names[#section.names + 1] = key
        end
    end
    for _, fight in ipairs(order) do
        local trash = Section("t" .. fight.encounter, "trash", "Trash before " .. (fight.boss or fight.fight), fight.encounter)
        for _, pack in ipairs(fight.trash) do
            for _, id in ipairs(pack) do
                local name = Mobs.Name(id, instanceID, byInstance)
                if name then Put(trash, id, name) end
            end
        end
        local boss = Section("b" .. fight.encounter, "boss",
            fight.fight .. (fight.boss and (" (" .. fight.boss .. ")") or ""), fight.encounter)
        for _, id in ipairs(fight.order or {}) do
            local name = Mobs.Name(id, instanceID, byInstance)
            if name then Put(boss, id, name) end
        end
        for _, mob in ipairs(known) do
            if mob.fight == fight.fight or (mob.boss and mob.name == fight.fight) then Put(boss, mob.id, mob.name) end
        end
    end
    local other = Section("other", "other", "Other mobs")
    for _, mob in ipairs(known) do
        if not placed[Lower(mob.name)] then Put(other, mob.id, mob.name) end
    end
    return out
end

function Mobs.InSection(section, npcID, name)
    return (npcID ~= nil and section.has[npcID] == true) or (name ~= nil and section.has[Lower(name)] == true)
end

-- One instance's likely mobs as a list, by name, minus any that byInstance knows there
-- (by id or by name), so a mob seen since the list was written is not offered twice.
function Mobs.Likely(instanceID, likely, byInstance)
    likely = likely or Mobs.likelyByInstance
    byInstance = byInstance or Mobs.byInstance
    local list = {}
    local maybe = type(instanceID) == "number" and likely[instanceID]
    if not maybe then return list end
    local known = byInstance[instanceID] or {}
    local names = {}
    for _, entry in pairs(known) do
        local n = Lower(entry.name)
        if n then names[n] = true end
    end
    for id, name in pairs(maybe) do
        if type(name) == "string" and name ~= "" and not known[id] and not names[name:lower()] then
            list[#list + 1] = { id = id, name = name, likely = true }
        end
    end
    table.sort(list, function(a, b)
        if a.name ~= b.name then return a.name < b.name end
        return a.id < b.id
    end)
    return list
end

local addonName, ns = ...

--[[
Data_Cooldowns: the big raid cooldowns the cooldown window can track. Pure: no client call.

Ids and lengths are the Forever client's own tables (build 71619: SpellName, SpellCooldowns,
ItemEffect for the Soulstone), checked against cast gaps in December 2026 raid logs. A row:

    key       the short name saved in settings and sent in messages: never change one
    class     who can have it
    label     the heading over its bars
    name      the full name, for tooltips and Settings
    ids       every rank's spell id; for the Soulstone, the spell its item casts
    cd        seconds, untalented: the longest it can be. A player's own client knows better
              (Improved Shield Wall alone turns 15 minutes into 4)
    icon      a picture the client has, by file id
    talent    only players who took a talent have it, so it is not assumed of the class
    item      an item starts it: the client's "ready" for the spell says nothing about the item
    on        tracked until the player says otherwise
]]

ns.Cooldowns = ns.Cooldowns or {}

-- In the order the window lists them.
ns.Cooldowns.SPELLS = {
    { key = "rebirth", class = "DRUID", label = "Battle res", name = "Rebirth", cd = 1800, icon = 136080, on = true,
        ids = { 20484, 20739, 20742, 20747, 20748 } },
    { key = "soulstone", class = "WARLOCK", label = "Soulstone", name = "Soulstone", cd = 1800, icon = 136210,
        on = true, item = true, ids = { 20707, 20762, 20763, 20764, 20765 } },
    { key = "ankh", class = "SHAMAN", label = "Ankh", name = "Reincarnation (Ankh)", cd = 3600, icon = 136080,
        on = true, ids = { 20608, 21169 } },
    { key = "innervate", class = "DRUID", label = "Innervate", name = "Innervate", cd = 360, icon = 136048, on = true,
        ids = { 29166 } },
    { key = "manatide", class = "SHAMAN", label = "Mana Tide", name = "Mana Tide Totem", cd = 300, icon = 135861,
        talent = true, ids = { 16190, 17354, 17359, 1325256 } },
    { key = "infusion", class = "PRIEST", label = "Power Infusion", name = "Power Infusion", cd = 180, icon = 135939,
        talent = true, ids = { 10060 } },
    { key = "layonhands", class = "PALADIN", label = "Lay on Hands", name = "Lay on Hands", cd = 1200, icon = 135928,
        ids = { 633, 2800, 10310 } },
    { key = "intervention", class = "PALADIN", label = "Divine Intervention", name = "Divine Intervention", cd = 3600,
        icon = 136106, ids = { 19752 } },
    { key = "protection", class = "PALADIN", label = "Protection", name = "Blessing of Protection", cd = 300,
        icon = 135964, ids = { 1022, 5599, 10278 } },
    { key = "tranquility", class = "DRUID", label = "Tranquility", name = "Tranquility", cd = 300, icon = 136107,
        ids = { 740, 8918, 9862, 9863 } },
    { key = "fearward", class = "PRIEST", label = "Fear Ward", name = "Fear Ward", cd = 180, icon = 135902,
        ids = { 6346 } },
    { key = "shieldwall", class = "WARRIOR", label = "Shield Wall", name = "Shield Wall", cd = 900, icon = 132362,
        ids = { 871 } },
    { key = "laststand", class = "WARRIOR", label = "Last Stand", name = "Last Stand", cd = 180, icon = 135871,
        talent = true, ids = { 12975 } },
    { key = "shout", class = "WARRIOR", label = "Challenging Shout", name = "Challenging Shout", cd = 600,
        icon = 132091, ids = { 1161 } },
    { key = "roar", class = "DRUID", label = "Challenging Roar", name = "Challenging Roar", cd = 600, icon = 132117,
        ids = { 5209 } },
}

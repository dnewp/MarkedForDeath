local addonName, ns = ...

--[[
Data_WhatsNew: the release notes the what's new panel shows, newest first. Owned by lane XA for
the shape; the coordinator writes each release's lines when it bumps the version (lanes add
theirs under "unreleased", which the coordinator renames to the new version). An entry whose
version is not a number (like "unreleased") is never shown. Pure: no client call, ever.

Plain words for players: what they can do now and where, one line each.
]]

ns.WhatsNew = ns.WhatsNew or {}

ns.WhatsNew.NOTES = {
    { version = "0.9.3", lines = {
        "Callout on the Raid check is easier to read: each buff with how many have it, then who is missing it.",
        "It names the blessing: Kings, Might or Wisdom, each on its own line, once a paladin has started on it.",
        "Warriors and rogues are no longer asked for Intellect or Spirit, or for more blessings than they can use.",
    } },
    { version = "0.9.2", lines = {
        "The raid leader tutorial shows how to bring in a kill order or roster you made on logsforever.com.",
        "Raid check and My raid check know every flask, elixir and food in Forever, in any language.",
        "Raid check asks for three blessings at most, however many paladins came: Kings, Might and Wisdom are all Forever has.",
    } },
    { version = "0.9.1", lines = {
        "The Deaths tab lists the bosses of Hyjal Summit and Barrow Deeps by name.",
    } },
    { version = "0.9.0", lines = {
        "Raid cooldowns on screen: who has battle res, Soulstone, Ankh, Innervate and more, and when each is back.",
        "It opens by itself when you lead or assist a raid. Drag it anywhere. Pick the spells in Settings, or type /mfd cd.",
        "Raiders with Marked For Death share their real cooldowns, so the more who have it, the better it gets.",
        "My raid check: a ready check in a raid shows what you are missing, enchants included. Any time: /mfd me.",
        "Raid check no longer talks about battle and guardian elixirs: a flask, or any two elixirs, is enough.",
        "The Rules tab now knows the trash, adds and bosses of Hyjal Summit, Barrow Deeps and Onyxia's Lair.",
        "Start typing a mob or a boss in the add box and the matches show below. Click one to add it.",
        "Give a mob a mark of its own: right-click its rule and pick Skull, Moon or any other. No job needed.",
        "Marks start over at Skull for every boss and the trash before it, so a long raid list no longer runs out of icons.",
        "Mark pack marks one fight at a time and moves on when a boss dies. The arrows on the marking bar change it by hand.",
        "The Rules tab lists a raid by fight. Find, then Add all trash, loads every trash mob; a heading adds just that part.",
        "New Healers tab: pick who heals tanks and who heals the raid, then one press posts it. Heals on the marking bar does too.",
        "Click a column in the mob search to sort it. Fight puts each boss with its adds.",
        "A boss heading adds its mobs in the order to kill them. Do Hyjal's wings in any order: dead bosses are skipped.",
        "The instance list on the Rules tab and the bosses on the Deaths tab are raids only. Dungeon rules still work.",
        "Five raid bosses were listed under names the game does not use. Your rules for them are fixed at login.",
    } },
    { version = "0.8.1", lines = {
        "Everyone now keeps raid loot history, not only the master looter: Loot tab, History.",
        "Pick the lowest quality it saves with Keep, in that view or in Settings. It starts at rare.",
        "The history is for raids: dungeon loot is left out.",
    } },
    { version = "0.8.0", lines = {
        "A new look: every window now wears WoW Forever's own bronze and leather.",
        "A tutorial for raiders, raid leaders and whoever hands out loot. Press Tutorial at the top of the window, or type /mfd tutorial.",
        "Master loot now follows the raid leader, the way Forever does it.",
        "/mfd whatsnew opens this again.",
    } },
}

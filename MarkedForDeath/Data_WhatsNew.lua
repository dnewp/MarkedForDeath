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

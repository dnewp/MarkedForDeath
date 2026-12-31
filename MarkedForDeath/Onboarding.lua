local addonName, ns = ...

--[[
Onboarding: the welcome on a first run, what's new after an update, and the tutorial: three
short walks through the window. Owned by lane XA. The top half is pure (Tests_Onboarding.lua); the driver at the bottom
decides when to open the panel (UI_Onboarding draws it).

When: at most once a login, never in combat, in an instance or in a raid group (it waits for
the next zone change, roster change or end of combat, then stops listening). What's new opens
by itself only when the newest notes are a new major.minor version: a patch never reopens it.
"Later" three times, and it stops opening by itself (/mfd whatsnew still works). Saved per
character in onboard = { seen, later, auto, welcome, tours = { [track] = step } }.

    Onboarding.ShouldShow(state, ctx)   "welcome" | "whatsnew" | nil
        ctx = { firstRun, inCombat, inInstance, inRaid, shownThisLogin, notes }
    Onboarding.Notes(notes, seen)       the entries newer than `seen` (only the newest when never seen)
    Onboarding.Seen(state, version), Onboarding.Later(state)
    Onboarding.TOURS                    { raider, leader, looter } = { { tab, spot, title, text }, ... }
    Onboarding.Track(word)              the walk a typed word names, or nil
    Onboarding.Step(track, i)           that step, or nil
]]

ns.Onboarding = ns.Onboarding or {}
local OB = ns.Onboarding

OB.MAX_LATER = 3

-- "0.7.3" -> 0, 7, 3; nil for anything that is not a version.
local function Parts(v)
    if type(v) ~= "string" then return nil end
    local a, b, c = v:match("^(%d+)%.(%d+)%.?(%d*)$")
    if not a then return nil end
    return tonumber(a), tonumber(b), tonumber(c) or 0
end

local function Newer(a, b)   -- whether version a is newer than b (b may be "" or junk: older)
    local a1, a2, a3 = Parts(a)
    if not a1 then return false end
    local b1, b2, b3 = Parts(b)
    if not b1 then return true end
    if a1 ~= b1 then return a1 > b1 end
    if a2 ~= b2 then return a2 > b2 end
    return a3 > b3
end

local function Shown(notes)
    for _, n in ipairs(notes or {}) do
        if Parts(n.version) then return n end
    end
    return nil
end

function OB.ShouldShow(state, ctx)
    if type(state) ~= "table" or type(ctx) ~= "table" then return nil end
    if state.auto == false then return nil end
    if ctx.inCombat or ctx.inInstance or ctx.inRaid or ctx.shownThisLogin then return nil end
    if ctx.firstRun then return "welcome" end
    if (state.later or 0) >= OB.MAX_LATER then return nil end
    local newest = Shown(ctx.notes)
    if not newest then return nil end
    local n1, n2 = Parts(newest.version)
    local s1, s2 = Parts(state.seen)
    if s1 and n1 == s1 and n2 == s2 then return nil end
    if s1 and not Newer(newest.version, state.seen) then return nil end
    return "whatsnew"
end

function OB.Notes(notes, seen)
    local out = {}
    local hasSeen = Parts(seen) ~= nil
    for _, n in ipairs(notes or {}) do
        if Parts(n.version) and (not hasSeen and #out == 0 or hasSeen and Newer(n.version, seen)) then
            out[#out + 1] = n
        end
    end
    return out
end

function OB.Seen(state, version)
    state.seen, state.later, state.welcome = version, 0, nil
end

function OB.Later(state)
    state.later = (state.later or 0) + 1
end

-- The three walks, in the order the welcome offers them. A step is { tab, spot, title, text }:
-- the tab it opens, the control it rings (UI.Spot; none rings the tab's own button), and at
-- most MAX_TEXT letters saying what the thing is for.
OB.TRACKS = {
    { key = "raider", label = "I raid", hint = "Loot and wishlists, your mark, and the raid check." },
    { key = "leader", label = "I lead or assist", hint = "Kill order, marking, rosters, raid check and death calls." },
    { key = "looter", label = "I hand out loot", hint = "Master loot, rolls and the loot council." },
}
OB.MAX_TEXT = 260

-- What players may type, and the first draft's names for the same walks.
OB.ALIASES = { member = "raider", raid = "raider", lead = "leader", officer = "leader", assist = "leader", loot = "looter" }

OB.TOURS = {
    raider = {
        { tab = "assign", spot = "list", title = "Tonight's marks",
          text = "Each mob the raid has a plan for, the icon it gets and who handles it. Look for your own name in the Who column." },
        { tab = "assign", spot = "floatButton", title = "Keep it on screen",
          text = "Float puts the same list in a small panel of its own, so you can see your job during a pull. Drag it where you like." },
        { tab = "loot", spot = "instance", title = "What drops",
          text = "Pick a raid, then a boss on the left. Hover a drop for its stats. Usable by me hides what your class can't wear." },
        { tab = "loot", spot = "wish", title = "Your wishlist",
          text = "Click a drop, then Wish, to put it on your list. Switch the first box from Tables to Wishlist to put the list in order and add notes." },
        { tab = "check", spot = "scan", title = "Raid check",
          text = "Scan reads everyone's buffs out of combat. Look at your own row before a pull: flask, food and class buffs. Grey means the game would not say." },
        { tab = "settings", spot = "minimap", title = "Your settings",
          text = "Turn the minimap button and the extras on or off here. Type /mfd help for every command. That's the walk: good luck tonight." },
    },
    leader = {
        { tab = "rules", spot = "picker", title = "Rules: which raid",
          text = "A rule says what happens to one mob: kill it, sheep it, banish it. Rules are kept for each dungeon or raid, so pick the one you are planning." },
        { tab = "rules", spot = "findButton", title = "Rules: add mobs",
          text = "Find lists the mobs known in that instance, spelled the way the game spells them. Add them best first: the top kill rule gets Skull." },
        { tab = "rules", spot = "loadButton", title = "Plan away from the game",
          text = "Build the kill order and rosters on logsforever.com and share the link with your officers. Copy the text and paste it here with Load file." },
        { tab = "roles", spot = "seats", title = "Roles: icons to jobs",
          text = "Each icon is a seat with a job. Skull is Kill 1, Moon is Sheep 1. Pin a player to a seat, or leave it empty and the next player who can do it gets it." },
        { tab = "assign", spot = "bar", title = "Marking a pack",
          text = "This is what Mark pack will place. Type /mfd keys on, then press Ctrl-1 near the pack. Check the icons after: marking by name is not proven inside raids yet." },
        { tab = "assign", spot = "announce", title = "Tell the raid",
          text = "Announce posts the plan to the group. Only one player's press posts, the Raid Lead, so nobody gets it twice. /mfd lead shows who that is." },
        { tab = "roster", spot = "snap", title = "Rosters",
          text = "On your first night, set the raid up by hand and press Save raid. Next time you form a raid as leader, MFD offers to set groups, assistants and tanks for you." },
        { tab = "check", spot = "callout", title = "Before the pull",
          text = "Scan shows who is missing a flask, food or a buff. Callout names them in chat (Raid Lead only). Board keeps the names still missing something on screen." },
        { tab = "deaths", spot = "tank", title = "Death calls",
          text = "When a tank dies, the Raid Lead's game calls it to the raid. Healers can be called too, and each boss below can be switched on its own." },
        { tab = "settings", spot = "logRaids", title = "Combat log",
          text = "MFD turns the combat log on in every raid. Upload the file to logsforever.com after for the night's report and attendance." },
    },
    looter = {
        { tab = "roster", spot = "masterLoot", title = "Master loot",
          text = "The game only lets the raid leader be master looter. Tick this and press Save. When your raid forms, pick this roster in the popup and MFD sets master loot on you." },
        { tab = "roster", spot = "lootButton", title = "Rolls or council",
          text = "Choose whether items are rolled for or go to the loot council, who sits on it, and who gets items for disenchanting. Press Save when you are done." },
        { tab = "loot", spot = "view", title = "Handing items out",
          text = "With master loot on, /mfd looter opens the window for it: start a roll or a council, then award. Try it alone first with /mfd roll and an item from your bags." },
        { tab = "loot", spot = "view", title = "Who got what",
          text = "Switch this box to History to see every item MFD gave out, who won it and how." },
        { tab = "roster", spot = "export", title = "Copy it to the site",
          text = "Export gives you loot history and attendance as text to paste into logsforever.com." },
    },
}

-- The track a typed word names: its key, an alias, or nil.
function OB.Track(word)
    word = type(word) == "string" and word:lower():match("^%s*(%S*)") or ""
    if OB.TOURS[word] then return word end
    return OB.ALIASES[word]
end

function OB.Step(track, i)
    local steps = OB.TOURS[track]
    return steps and steps[i] or nil
end

--------------------------------------------------------------------------------
-- The driver: when to open the panel
--------------------------------------------------------------------------------

local KEY = "onboarding"
local shownThisLogin = false
local waiting = false

function OB.State()
    local cdb = ns.cdb
    if type(cdb) ~= "table" then return nil end
    cdb.onboard = type(cdb.onboard) == "table" and cdb.onboard or { seen = "", later = 0, auto = true, tours = {} }
    cdb.onboard.tours = type(cdb.onboard.tours) == "table" and cdb.onboard.tours or {}
    return cdb.onboard
end

local function Ctx()
    local where = ns.Attendance and ns.Attendance.Where and ns.Attendance.Where() or {}
    local okC, combat = pcall(InCombatLockdown)
    local okG, roster = pcall(LibStub("LibICGroup-1.0").Now)
    return {
        firstRun = (OB.State() or {}).welcome == true,
        inCombat = okC and combat == true,
        inInstance = where.kind ~= nil and where.kind ~= "none",
        inRaid = okG and roster and roster.kind == "raid",
        shownThisLogin = shownThisLogin,
        notes = ns.WhatsNew.NOTES,
    }
end

local Stop

local function Check()
    local state = OB.State()
    if not state then return end
    local ctx = Ctx()
    local what = OB.ShouldShow(state, ctx)
    if not what then
        -- Not now because of where the player is: try again at the next change, then stop.
        local blocked = (ctx.inCombat or ctx.inInstance or ctx.inRaid) and not ctx.shownThisLogin
        if blocked and not waiting then
            waiting = true
            for _, e in ipairs({ "ZONE_CHANGED_NEW_AREA", "GROUP_ROSTER_UPDATE", "PLAYER_REGEN_ENABLED" }) do
                pcall(ns.Events.On, e, KEY, Check)
            end
        elseif not blocked then
            Stop()
        end
        return
    end
    OB.Opened()
    if ns.OnboardingUI then ns.OnboardingUI.Show(what) end
end

-- Something of ours is open, whoever opened it: nothing opens by itself over it this login.
function OB.Opened()
    shownThisLogin = true
    Stop()
end

Stop = function()
    if not waiting then return end
    waiting = false
    for _, e in ipairs({ "ZONE_CHANGED_NEW_AREA", "GROUP_ROSTER_UPDATE", "PLAYER_REGEN_ENABLED" }) do
        ns.Events.Off(e, KEY)
    end
end

ns.AddCommand("whatsnew", "what changed in recent versions", function()
    if ns.OnboardingUI then ns.OnboardingUI.Show("whatsnew", true) end
end, "whatsnew")

ns.AddCommand("tutorial", "a short walk through the window: raider, leader or looter", function(rest)
    if not ns.OnboardingUI then return end
    local track = OB.Track(rest)
    if track then ns.OnboardingUI.Tour(track) else ns.OnboardingUI.Show("welcome", true) end
end, "tutorial [raider|leader|looter]")

ns.OnReady(KEY, function()
    if IC_HEADLESS then return end
    -- Kept until the welcome is answered: a first login inside a raid may reload before it shows.
    local state = OB.State()
    if state and ns.loadInfo and ns.loadInfo.firstRun == true then state.welcome = true end
    if C_Timer and C_Timer.After then C_Timer.After(8, Check) end   -- after the login noise settles
end)

local addonName, ns = ...

--[[
UI_Onboarding: one small window for the welcome, what's new and the tutorial. Built the first
time it shows, never on IC_HEADLESS. Onboarding.lua decides when it opens by itself and holds
every word of the tutorial; this file only draws.

    OnboardingUI.Show(what, asked)   "welcome" | "whatsnew"; asked: the player opened it
    OnboardingUI.Tour(track, fresh)  a walk: each step opens its tab in the main window, rings
                                     one control in gold and says what it is for. It resumes
                                     where it was left, or starts over when fresh
    OnboardingUI.Body(what, notes)   pure: the text for welcome or what's new
    OnboardingUI.Resume(track, step) pure: the step a walk opens on
]]

ns.OnboardingUI = ns.OnboardingUI or {}
local OUI = ns.OnboardingUI

local W = LibStub("LibICWidgets-1.0")

OUI.NAME = "MarkedForDeathTutorial"
local WIDTH = 460                       -- px
local HEIGHT = { welcome = 252, whatsnew = 300, tour = 148 }   -- px; two versions' notes fit
local PAD, TITLE_H = 12, 24             -- px
local TRACK_W, TRACK_H = 140, 26        -- px, one of the welcome's three walks
local TRACK_TOP = 128                   -- px from the window top to those
local BUTTON_H = 22
local GAP_MAIN = 26                     -- px between the main window and the tutorial under it

function OUI.Body(what, notes)
    if what == "welcome" then
        return "Marked For Death keeps the kill order and crowd control the same every pull, checks the raid's "
            .. "buffs, hands out loot, and turns on the combat log you upload to Logs Forever.\n\n"
            .. "What do you do in the raid? Pick one for a short walk through the window."
    end
    if not notes or #notes == 0 then return "No release notes yet." end
    local lines = {}
    for _, n in ipairs(notes) do
        lines[#lines + 1] = "Version " .. n.version
        for _, l in ipairs(n.lines) do lines[#lines + 1] = "- " .. l end
        lines[#lines + 1] = ""
    end
    return table.concat(lines, "\n")
end

-- The saved step while the walk still has it, else the first.
function OUI.Resume(track, step)
    if type(step) == "number" and ns.Onboarding.Step(track, step) then return step end
    return 1
end

local panel, ring
local mode, track, step = nil, nil, 1

local function State()
    return ns.Onboarding.State()
end

local function Newest()
    for _, n in ipairs(ns.WhatsNew.NOTES) do
        if n.version:match("^%d+%.%d+") then return n.version end
    end
    return nil
end

local function MarkSeen()
    local state, v = State(), Newest()
    if state and v then ns.Onboarding.Seen(state, v) end
end

-- Under the main window, so it covers nothing a step points at. The panel is held on screen,
-- so with no room below it slides up over the window's foot.
local function PlaceTour()
    panel:ClearAllPoints()
    local main = ns.UI and _G[ns.UI.NAME]
    if main then
        panel:SetPoint("TOP", main, "BOTTOM", 0, -GAP_MAIN)
    else
        panel:SetPoint("BOTTOM", UIParent, "BOTTOM", 0, 160)
    end
end

local function PaintTour()
    local steps = ns.Onboarding.TOURS[track]
    local s = steps and steps[step]
    if not s then panel:Hide() return end
    panel.title:SetText("Tutorial: " .. s.title)
    panel.body:SetText(s.text)
    panel.count:SetText(string.format("%d of %d", step, #steps))
    panel.count:Show()
    if ns.UI and ns.UI.Open then ns.UI.Open(s.tab) end
    ring:Around(ns.UI and ns.UI.Spot and ns.UI.Spot(s.tab, s.spot) or nil)
    PlaceTour()
    panel:Raise()
    local state = State()
    if state then state.tours[track] = step end
    panel.back:SetShown(step > 1)
    panel.next:SetLabel(steps[step + 1] and "Next" or "Finish")
    panel.next:Show()
    panel.stop:Show()
end

local function PaintNotes()
    panel.title:SetText("What's new in Marked For Death")
    local state = State()
    local notes = ns.Onboarding.Notes(ns.WhatsNew.NOTES, state and state.seen or "")
    -- Asked for, and all of them seen: the newest again rather than an empty page.
    if #notes == 0 and panel.asked then notes = ns.Onboarding.Notes(ns.WhatsNew.NOTES, "") end
    panel.body:SetText(OUI.Body("whatsnew", notes))
    panel.gotIt:Show()
    panel.start:Show()
    panel.later:SetShown(not panel.asked)
end

local function PaintWelcome()
    panel.title:SetText("Welcome to Marked For Death")
    panel.body:SetText(OUI.Body("welcome"))
    for _, b in ipairs(panel.tracks) do b:Show() end
    panel.notNow:Show()
end

local function Repaint()
    for _, b in ipairs(panel.buttons) do b:Hide() end
    panel.count:Hide()
    ring:Around(nil)
    panel:SetHeight(HEIGHT[mode])
    if mode == "tour" then PaintTour() elseif mode == "welcome" then PaintWelcome() else PaintNotes() end
end

local function Button(text, width, kind, onClick)
    local b = W.Button(panel, text, width, BUTTON_H, { kind = kind, onClick = onClick })
    panel.buttons[#panel.buttons + 1] = b
    return b
end

local function BuildTracks()
    panel.tracks = {}
    for i, t in ipairs(ns.Onboarding.TRACKS) do
        local b = W.Button(panel, t.label, TRACK_W, TRACK_H, { kind = "accent", onClick = function()
            MarkSeen()
            OUI.Tour(t.key, true)
        end })
        b:SetPoint("TOPLEFT", panel, "TOPLEFT", PAD + (i - 1) * (TRACK_W + 8), -TRACK_TOP)
        b.hint = W.Label(b, t.hint, { font = "small", color = "textDim", justify = "CENTER", wrap = true })
        b.hint:SetPoint("TOP", b, "BOTTOM", 0, -6)
        b.hint:SetWidth(TRACK_W - 8)
        panel.tracks[i] = b
        panel.buttons[#panel.buttons + 1] = b
    end
end

local function BuildButtons()
    panel.gotIt = Button("Got it", 80, "accent", function() panel:Hide() end)
    panel.start = Button("Tutorial", 90, "normal", function()
        MarkSeen()
        OUI.Show("welcome", true)
    end)
    panel.later = Button("Later", 70, "flat", function()
        local state = State()
        if state then ns.Onboarding.Later(state) end
        panel.settled = true
        panel:Hide()
    end)
    panel.notNow = Button("Not now", 80, "flat", function() panel:Hide() end)
    panel.back = Button("Back", 70, "normal", function() step = step - 1; Repaint() end)
    panel.next = Button("Next", 80, "accent", function()
        if ns.Onboarding.Step(track, step + 1) then step = step + 1; Repaint() return end
        local state = State()
        if state then state.tours[track] = nil end
        panel:Hide()
    end)
    panel.stop = Button("Stop", 70, "flat", function() panel:Hide() end)
    -- One row along the bottom: the main action on the right, the way out on the left.
    for _, b in ipairs({ panel.gotIt, panel.next }) do b:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -PAD, PAD) end
    panel.start:SetPoint("RIGHT", panel.gotIt, "LEFT", -10, 0)
    panel.back:SetPoint("RIGHT", panel.next, "LEFT", -10, 0)
    for _, b in ipairs({ panel.later, panel.notNow, panel.stop }) do b:SetPoint("BOTTOMLEFT", panel, "BOTTOMLEFT", PAD, PAD) end
end

-- However it is closed (a button, the x, Escape), it is done with until asked for: only Later
-- asks to be reminded. Hiding the whole interface (Alt+Z) leaves the panel shown, so it is not
-- a close.
local function OnClosed()
    if panel:IsShown() then return end
    ring:Around(nil)
    if mode ~= "tour" and not panel.settled then MarkSeen() end
    if mode == "welcome" and not panel.asked then ns.Print("/mfd tutorial shows you around any time.") end
end

local function Build()
    panel = W.Panel(UIParent, { name = OUI.NAME, width = WIDTH, height = HEIGHT.welcome, strata = "DIALOG",
        movable = true, art = "window" })
    panel:SetToplevel(true)
    panel:Hide()
    panel.buttons, panel.asked, panel.settled = {}, false, false
    ring = W.Spotlight(UIParent)

    local bar = W.Panel(panel, { height = TITLE_H, role = "raised", edge = false, art = "title" })
    bar:SetPoint("TOPLEFT", panel, "TOPLEFT", 1, -1)
    bar:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -1, -1)
    W.DragHandle(bar, panel)
    local emblem = W.Emblem(bar)
    emblem:SetPoint("LEFT", bar, "LEFT", 8, 0)
    panel.title = W.Label(bar, "", { font = "title", color = "accent" })
    panel.title:SetPoint("LEFT", emblem, "RIGHT", 6, 0)
    panel.title:SetPoint("RIGHT", bar, "RIGHT", -30, 0)
    panel.title:SetWordWrap(false)
    local x = W.CloseButton(bar, function() panel:Hide() end)
    x:SetPoint("RIGHT", bar, "RIGHT", -3, 0)

    panel.body = W.Label(panel, "", { wrap = true })
    panel.body:SetPoint("TOPLEFT", panel, "TOPLEFT", PAD, -(TITLE_H + 12))
    panel.body:SetWidth(WIDTH - PAD * 2)
    panel.count = W.Label(panel, "", { font = "small", color = "textDim", justify = "CENTER" })
    panel.count:SetPoint("BOTTOM", panel, "BOTTOM", 0, PAD + 6)
    BuildButtons()
    BuildTracks()

    panel:HookScript("OnHide", OnClosed)
    -- The walk opens windows, so it steps aside for a fight. /mfd tutorial starts it again.
    ns.Events.On("PLAYER_REGEN_DISABLED", "uionboarding", function()
        if panel:IsShown() and mode == "tour" then panel:Hide() end
    end)
    if type(UISpecialFrames) == "table" then table.insert(UISpecialFrames, OUI.NAME) end
end

local function InFight()
    local ok, combat = pcall(InCombatLockdown)
    if ok and combat then ns.Print("the tutorial waits until the fight ends.") return true end
    return false
end

function OUI.Show(what, asked)
    if IC_HEADLESS then return end
    if not panel then Build() end
    ns.Onboarding.Opened()
    mode, panel.asked, panel.settled = what, asked == true, false
    panel:ClearAllPoints()
    panel:SetPoint("TOP", UIParent, "TOP", 0, -140)
    panel:Show()
    panel:Raise()
    Repaint()
end

-- The main window closed: a walk has nothing left to point at. Its step is kept.
function OUI.MainClosed()
    if panel and mode == "tour" then panel:Hide() end
end

function OUI.Tour(which, fresh)
    if IC_HEADLESS or InFight() then return end
    if not panel then Build() end
    ns.Onboarding.Opened()
    local state = State()
    mode, track = "tour", which
    step = fresh and 1 or OUI.Resume(which, state and state.tours[which])
    panel:Show()
    Repaint()
end

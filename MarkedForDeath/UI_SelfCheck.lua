local addonName, ns = ...

--[[
UI_SelfCheck: a small window saying what you are missing before a pull: raid buffs,
blessings, flask, food, repair, enchants. SelfCheck.lua decides every word; this file reads
and draws. Shared with Marked For Death Helper (scripts/sync-helper.py copies it there).

    UISelfCheck.Toggle()        /mfd me (/mfdh in the helper)
    UISelfCheck.Shown()         whether it is up
    UISelfCheck.SetPopUp(on)    "show it on a ready check", from Settings or the helper's menu
    UISelfCheck.Height()        pure: its height in px

A ready check in a raid brings it up only when something is missing; then it goes away by
itself once nothing is, after POPUP_SECONDS, or when a fight starts. Opened by hand, it stays.
Auras cannot be read in a fight, so it keeps the last answer then and says how old it is.

Layout, px: a TITLE_H title that drags the window; six rows of ROW_H, a label LABEL_W wide and
one line of text, the whole of it in the tooltip; a FOOT_H foot with the age and Options.
]]

ns.UISelfCheck = ns.UISelfCheck or {}
local UISC = ns.UISelfCheck
local SelfCheck, OwnRead, Model = ns.SelfCheck, ns.OwnRead, ns.RaidCheckModel

local W = LibStub("LibICWidgets-1.0")
local Group = LibStub("LibICGroup-1.0")

UISC.NAME = "MarkedForDeathSelfCheck"
local WIDTH = 290                               -- px
local TITLE_H, ROW_H, FOOT_H, PAD = 20, 19, 26, 6   -- px
local LABEL_W = 74                              -- px
local ROWS = 6
local TICK = 1                                  -- seconds between two reads while it is up
local POPUP_SECONDS = 40                        -- a ready check lasts 35 at most
local DEFAULT_FX, DEFAULT_FY = 0.62, 0.30       -- fractions of the screen

local ROLE = { [Model.OK] = "good", [Model.MISSING] = "bad", [Model.OLD] = "warn", [Model.EATING] = "warn",
    [Model.UNKNOWN] = "textDim", [Model.NONE] = "textDim" }

local window
local lines = {}
local rows, readAt                              -- the last answer, and when (GetTime)
local held                                      -- why it could not be read again, or nil
local popped                                    -- when a ready check opened it, or nil
local ticker

function UISC.Height()
    return TITLE_H + PAD + ROWS * ROW_H + FOOT_H
end

--------------------------------------------------------------------------------
-- Reading
--------------------------------------------------------------------------------

local function Saved()
    return ns.cdb.selfcheck
end

-- Reads everything again, or keeps the last answer and notes why.
local function Read()
    local may, why = Model.MayRead(OwnRead.Facts())
    if not may then
        held = why
        return false
    end
    held = nil
    local group = Group.Now()
    local me = group.me or {}
    local durability, broken = OwnRead.Durability()
    local enchants, unknown = SelfCheck.Enchants(OwnRead.Gear(), me.class)
    rows = SelfCheck.Rows({
        state = SelfCheck.State(OwnRead.Auras("player"), ns.Auras),
        members = group.members, class = me.class, durability = durability, broken = broken,
        enchants = enchants, enchantsUnknown = unknown,
        minDurability = ns.db.check.minDurability,
    })
    readAt = GetTime()
    return true
end

--------------------------------------------------------------------------------
-- Drawing
--------------------------------------------------------------------------------

local function Draw()
    if not window then return end
    for i, line in ipairs(lines) do
        local row = rows and rows[i]
        line.icRow = row
        line.label:SetText(row and row.label or "")
        line.text:SetText(row and row.text or (i == 1 and "Not read yet" or ""))
        line.text:SetRole(row and ROLE[row.status] or "textDim")
    end
    if held then
        local age = readAt and math.floor(GetTime() - readAt)
        window.foot:SetText(age and string.format("%s: read %ds ago", held == "in combat" and "In combat" or "Hidden", age)
            or "Can't be read right now")
    else
        window.foot:SetText(SelfCheck.Ready(rows) and "Ready for the pull" or "")
    end
end

local function Hide()
    popped = nil
    if window then window:Hide() end
end

-- Nothing left to do; somebody still eating is not done.
local function Done()
    return #SelfCheck.Missing(rows) == 0 and not SelfCheck.Has(rows, Model.EATING)
end

local function Tick()
    Read()
    if popped and (held or Done() or GetTime() - popped > POPUP_SECONDS) then
        Hide()
        return
    end
    Draw()
end

local function Line(i)
    local f = CreateFrame("Frame", nil, window)
    f:SetSize(WIDTH - PAD * 2, ROW_H)
    f:SetPoint("TOPLEFT", window, "TOPLEFT", PAD, -(TITLE_H + PAD + (i - 1) * ROW_H))
    f.label = W.Label(f, "", { font = "small", color = "textDim" })
    f.label:SetPoint("LEFT", f, "LEFT", 0, 0)
    f.label:SetWidth(LABEL_W)
    f.label:SetWordWrap(false)
    f.text = W.Label(f, "", { font = "small" })
    f.text:SetPoint("LEFT", f, "LEFT", LABEL_W, 0)
    f.text:SetPoint("RIGHT", f, "RIGHT", 0, 0)
    f.text:SetWordWrap(false)
    f:EnableMouse(true)
    W.Tooltip(f, function(tip, self)
        local row = self.icRow
        if not row then return end
        tip:AddLine(row.label)
        tip:AddLine(row.text, 1, 1, 1, true)
        tip:AddLine(row.tip, 1, 0.82, 0, true)
    end, "ANCHOR_LEFT")
    return f
end

local function Build()
    if window then return end
    window = W.Panel(UIParent, { name = UISC.NAME, width = WIDTH, height = UISC.Height(), movable = true,
        strata = "MEDIUM", onMoved = function(panel)
            local fx, fy = W.GetPlace(panel)
            if fx then Saved().fx, Saved().fy = fx, fy end
        end })
    window:Hide()
    local bar = W.Panel(window, { role = "raised", height = TITLE_H })
    bar:SetPoint("TOPLEFT", window, "TOPLEFT", 0, 0)
    bar:SetPoint("TOPRIGHT", window, "TOPRIGHT", 0, 0)
    W.DragHandle(bar, window)
    local title = W.Label(bar, "My raid check", { font = "small", color = "accent" })
    title:SetPoint("LEFT", bar, "LEFT", PAD, 0)
    local close = W.CloseButton(bar, Hide)
    close:SetPoint("RIGHT", bar, "RIGHT", -2, 0)
    for i = 1, ROWS do lines[i] = Line(i) end
    local options = W.Button(window, "Options", 64, 18)
    options:SetPoint("BOTTOMRIGHT", window, "BOTTOMRIGHT", -PAD, 4)
    options:SetScript("OnClick", function(self) ns.UI.Open("settings", self) end)
    window.foot = W.Label(window, "", { font = "small", color = "textDim" })
    window.foot:SetPoint("BOTTOMLEFT", window, "BOTTOMLEFT", PAD, 8)
    window.foot:SetPoint("RIGHT", options, "LEFT", -6, 0)
    window.foot:SetWordWrap(false)
    window:SetScript("OnShow", function()
        if not ticker then ticker = C_Timer.NewTicker(TICK, Tick) end
    end)
    -- Also fires when the whole interface is hidden (Alt+Z), so `popped` is left alone here.
    window:HookScript("OnHide", function()
        if ticker then
            ticker:Cancel()
            ticker = nil
        end
    end)
    W.SetPlace(window, Saved().fx or DEFAULT_FX, Saved().fy or DEFAULT_FY)
end

--------------------------------------------------------------------------------
-- Public
--------------------------------------------------------------------------------

function UISC.Shown()
    return window ~= nil and window:IsShown() == true
end

local function Show()
    Build()
    window:Show()
    Draw()
end

function UISC.Toggle()
    if UISC.Shown() then
        Hide()
        return
    end
    Read()
    Show()
end

function UISC.SetPopUp(on)
    ns.db.check.popup = on == true
    if ns.UISettings and ns.UISettings.Refresh then ns.UISettings.Refresh() end
end

local function OnReadyCheck()
    if UISC.Shown() then
        if popped then popped = GetTime() end
        return
    end
    if not Read() then return end
    local group = Group.Now()
    if not SelfCheck.PopUp({
        on = ns.db.check.popup, enabled = ns.db.settings.enabled, kind = group.kind,
        grid = ns.RaidCheckUI ~= nil and Model.ShouldAutoOpen(group, ns.db.check),
        missing = SelfCheck.Missing(rows),
    }) then return end
    Show()
    popped = GetTime()
end

ns.AddCommand("me", "what you are missing: buffs, flask, food, repair, enchants", function()
    if not ns.cdb then
        ns.Print("the saved settings are not in hand yet.")
        return
    end
    UISC.Toggle()
end)

ns.OnReady("ui_selfcheck", function()
    if IC_HEADLESS then return end
    ns.Events.On("READY_CHECK", "selfcheck", OnReadyCheck)
    ns.UI.OnChange("ui_selfcheck", function(kind)
        if kind == "enabled" and ns.db.settings.enabled == false then Hide() end
    end)
end)

local addonName, ns = ...

--[[
UI_Cooldowns: the raid cooldown window, a movable strip of bars saying who has which big
cooldown and when it is back. Cooldowns.lua decides every word on it; this file draws.

    UICooldowns.Refresh()       draws it again, when it is up
    UICooldowns.Sync()          shows or hides it as saved, for the group you are in
    UICooldowns.SetShow(show), UICooldowns.SetTracked(key, on), UICooldowns.SetLocked(on)
                                what Settings and the commands change
    UICooldowns.Test()          sample bars, on or off
    UICooldowns.Menu(owner)     the list of spells, as the title's right-click opens it
    UICooldowns.Height(rows)    pure: the window's height in px

There is no secure button on it, so it may show, move and change in combat. Left-click a bar
when someone uses that cooldown, right-click to call it ready again; right-click the title
for the list of spells.

Layout, px: a TITLE_H title that drags the window, a LINE_H line (who is down and who can
res them, or how it works in a fight) kept whether or not it says anything; then fixed rows,
ROW_H a bar and HEAD_H a heading. A click sends its bar down the list and the next player's
into its place, so a click counts only for the bar the button went down on, and none does for
CLICK_GAP after one.
]]

ns.UICooldowns = ns.UICooldowns or {}
local UIC = ns.UICooldowns
local Cooldowns, Watch = ns.Cooldowns, ns.CooldownWatch

local W = LibStub("LibICWidgets-1.0")

UIC.NAME = "MarkedForDeathCooldowns"
local WIDTH = 220                               -- px
local TITLE_H, LINE_H, PAD = 20, 16, 6          -- px
local ROW_H, HEAD_H, ICON = 18, 15, 16          -- px
local TEXT_W = 52                               -- px, the time on a bar's right
local MAX_ROWS = 34                             -- headings and bars; the rest are counted, not drawn
local CLICK_GAP = 0.6                           -- seconds
local TICK = 0.5                                -- seconds between two looks while it is up
local DEFAULT_FX, DEFAULT_FY = 0.74, 0.28       -- fractions of the screen

local window
local bars, heads = {}, {}
local testing = false
local ticker
local pressed                                   -- the row the mouse button went down on
local clickedAt = 0                             -- GetTime() of the last click taken

--------------------------------------------------------------------------------
-- Pure
--------------------------------------------------------------------------------

function UIC.Height(rows)
    local h = TITLE_H + LINE_H + PAD
    for _, row in ipairs(rows) do h = h + (row.heading and HEAD_H or ROW_H) end
    return h + PAD
end

-- Sample members and timers for /mfd cd test: { members, book, downed }.
function UIC.Sample(now)
    local members = {
        { guid = "T1", name = "Bramblehoof", class = "DRUID", online = true, dead = false },
        { guid = "T2", name = "Willowfen", class = "DRUID", online = true, dead = false },
        { guid = "T3", name = "Mossback", class = "DRUID", online = true, dead = false },
        { guid = "T4", name = "Grimtallow", class = "WARLOCK", online = true, dead = false },
        { guid = "T5", name = "Stormcaller", class = "SHAMAN", online = true, dead = false },
        { guid = "T6", name = "Tidewalker", class = "SHAMAN", online = true, dead = true },
        { guid = "T7", name = "Ironwall", class = "WARRIOR", online = true, dead = true, role = "TANK" },
        { guid = "T8", name = "Dawnbringer", class = "PALADIN", online = true, dead = false },
        { guid = "T9", name = "Lightwhisper", class = "PRIEST", online = true, dead = false },
    }
    local book = Cooldowns.NewBook(nil, now)
    for _, m in ipairs(members) do
        if m.guid ~= "T3" then Cooldowns.Take(book, m.guid, m.class, Cooldowns.Pack(book, m.guid, m.class, now) or {}, now) end
    end
    local function Timer(guid, key, left, src)
        book.timers[guid] = book.timers[guid] or {}
        book.timers[guid][key] = { ends = now + left, len = Cooldowns.ByKey[key].cd, src = src, at = now }
    end
    Timer("T2", "rebirth", 1130, "report")
    Timer("T1", "innervate", 95, "report")
    Timer("T3", "innervate", 262, "click")
    Timer("T4", "soulstone", 540, "aura")
    Timer("T5", "ankh", 2210, "report")
    return { members = members, book = book, downed = { T7 = now, T6 = now } }
end

--------------------------------------------------------------------------------
-- Drawing
--------------------------------------------------------------------------------

local function Saved()
    return ns.cdb.cooldowns
end

local sample
-- What is drawn: the sample while testing, else the raid.
local function View()
    if testing then return sample end
    return { members = Watch.Group().members, book = Watch.Book(), downed = Watch.Downed() }
end

local function ClassColour(class)
    local c = type(RAID_CLASS_COLORS) == "table" and class and RAID_CLASS_COLORS[class] or nil
    if type(c) == "table" and c.r then return c.r, c.g, c.b end
    return 0.7, 0.6, 0.4
end

local function Bar(i)
    if bars[i] then return bars[i] end
    local b = W.Panel(window, { role = "field", edge = false, width = WIDTH - PAD * 2, height = ROW_H - 2 })
    b.icon = b:CreateTexture(nil, "ARTWORK")
    b.icon:SetSize(ICON, ICON)
    b.icon:SetPoint("LEFT", b, "LEFT", 0, 0)
    b.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
    b.fill = b:CreateTexture(nil, "BORDER")
    b.fill:SetPoint("TOPLEFT", b, "TOPLEFT", ICON + 1, 0)
    b.fill:SetPoint("BOTTOMLEFT", b, "BOTTOMLEFT", ICON + 1, 0)
    b.time = W.Label(b, "", { font = "small", justify = "RIGHT" })
    b.time:SetPoint("RIGHT", b, "RIGHT", -5, 0)
    b.time:SetWidth(TEXT_W)
    b.time:SetWordWrap(false)
    b.name = W.Label(b, "", { font = "small" })
    b.name:SetPoint("LEFT", b, "LEFT", ICON + 6, 0)
    b.name:SetPoint("RIGHT", b.time, "LEFT", -4, 0)
    b.name:SetWordWrap(false)
    b:EnableMouse(true)
    b:SetScript("OnMouseDown", function(self) pressed = self.icRow end)
    b:SetScript("OnMouseUp", function(self, button)
        local row, view, began = self.icRow, View(), pressed
        pressed = nil
        if not row or not began or not view.book or not self:IsMouseOver() then return end
        if began.guid ~= row.guid or began.key ~= row.key or GetTime() - clickedAt < CLICK_GAP then return end
        -- Yours is read from the game; a click could only make it wrong.
        if row.isMe then return end
        if button == "LeftButton" then
            Cooldowns.Click(view.book, row.guid, row.key, time())
        elseif button == "RightButton" then
            Cooldowns.Clear(view.book, row.guid, row.key)
        end
        clickedAt = GetTime()
        UIC.Refresh()
    end)
    W.Tooltip(b, function(tip, self)
        local row = self.icRow
        if not row then return end
        local spell = Cooldowns.ByKey[row.key]
        tip:AddLine(row.name .. ": " .. spell.name)
        tip:AddLine((Cooldowns.RowText(row)), 1, 1, 1)
        tip:AddLine(Cooldowns.Why(row), 1, 1, 1, true)
        if not row.isMe then
            tip:AddLine("Left-click: they just used it. Right-click: it is ready.", 1, 0.82, 0, true)
        end
    end, "ANCHOR_LEFT")
    bars[i] = b
    return b
end

local function Head(i)
    if heads[i] then return heads[i] end
    local l = W.Label(window, "", { font = "small", color = "heading" })
    l:SetWordWrap(false)
    heads[i] = l
    return l
end

local function DrawBar(b, row)
    b.icRow = row
    b.icon:SetTexture(Cooldowns.ByKey[row.key].icon)
    local text, role = Cooldowns.RowText(row)
    b.time:SetText(text)
    b.time:SetRole(role)
    b.name:SetText(row.name)
    local out = row.dead or row.offline
    b.name:SetRole(out and "textDisabled" or "text")
    b.icon:SetDesaturated(out or row.state == "cooling")
    -- A bar fills as the cooldown comes back: full is ready.
    local room = WIDTH - PAD * 2 - ICON - 1
    local share = row.state == "cooling" and 1 - math.min(1, row.left / math.max(1, row.len)) or 1
    b.fill:SetWidth(math.max(1, room * share))
    local r, g, bl = ClassColour(row.class)
    b.fill:SetColorTexture(r, g, bl, out and 0.12 or row.state == "cooling" and 0.28 or 0.55)
end

function UIC.Refresh()
    if not window or not window:IsShown() then return end
    local view = View()
    if not view.book then return end
    local saved, now = Saved(), time()
    local rows, left = Cooldowns.Fit(Cooldowns.Rows(view.book, view.members, saved, now), MAX_ROWS)

    local text, role = Cooldowns.Callout(view.book, view.members, saved, now, view.downed)
    if not (testing or Watch.InFight()) then text = nil end
    if not text and #rows == 0 then text, role = "Nobody here has a spell you track.", "textDim" end
    if not text and Watch.InFight() then text, role = "Click a bar when someone uses it.", "textDim" end
    window.line:SetText(text or "")
    window.line:SetRole(role or "textDim")
    window.title:SetText((testing and "Raid cooldowns (sample)" or "Raid cooldowns")
        .. (left > 0 and " +" .. left .. " more" or ""))

    local y, b, h = TITLE_H + LINE_H + PAD, 0, 0
    for _, row in ipairs(rows) do
        if row.heading then
            h = h + 1
            local l = Head(h)
            l:SetText(row.heading)
            l:ClearAllPoints()
            l:SetPoint("TOPLEFT", window, "TOPLEFT", PAD, -(y + 2))
            l:Show()
            y = y + HEAD_H
        else
            b = b + 1
            local bar = Bar(b)
            DrawBar(bar, row)
            bar:ClearAllPoints()
            bar:SetPoint("TOPLEFT", window, "TOPLEFT", PAD, -y)
            bar:Show()
            y = y + ROW_H
        end
    end
    for i = b + 1, #bars do
        bars[i].icRow = nil
        bars[i]:Hide()
    end
    for i = h + 1, #heads do heads[i]:Hide() end
    window:SetHeight(UIC.Height(rows))
end

local function Tick()
    Watch.Look()        -- behind a sample too, or it would lose track of who died
    UIC.Refresh()
end

--------------------------------------------------------------------------------
-- The window
--------------------------------------------------------------------------------

local function SavePlace(panel)
    local fx, fy = W.GetPlace(panel)
    if not fx then return end
    Saved().fx, Saved().fy = fx, fy
end

local function TrackMenu(owner)
    local items = { { title = "Track" } }
    for _, spell in ipairs(Cooldowns.SPELLS) do
        items[#items + 1] = {
            text = spell.name,
            checked = function() return Cooldowns.Tracked(Saved(), spell.key) end,
            onClick = function() UIC.SetTracked(spell.key, not Cooldowns.Tracked(Saved(), spell.key)) end,
        }
    end
    items[#items + 1] = { divider = true }
    items[#items + 1] = { text = "Locked in place", checked = function() return Saved().locked == true end,
        onClick = function() UIC.SetLocked(not Saved().locked) end }
    items[#items + 1] = { text = "Hide", onClick = function() UIC.Close() end }
    if not W.Menu(owner, items) then ns.UI.Open("settings") end
end
UIC.Menu = TrackMenu

local function Build()
    if window then return end
    window = W.Panel(UIParent, { name = UIC.NAME, width = WIDTH, height = UIC.Height({}), movable = true,
        onMoved = SavePlace, strata = "MEDIUM" })
    window:Hide()
    local bar = W.Panel(window, { role = "raised", height = TITLE_H })
    bar:SetPoint("TOPLEFT", window, "TOPLEFT", 0, 0)
    bar:SetPoint("TOPRIGHT", window, "TOPRIGHT", 0, 0)
    W.DragHandle(bar, window, { onRightClick = TrackMenu })
    W.Tooltip(bar, function(tip)
        tip:AddLine("Raid cooldowns")
        tip:AddLine("Drag to move. Right-click to pick the spells.", 1, 1, 1, true)
        tip:AddLine(Cooldowns.HINT, 1, 1, 1, true)
        tip:AddLine("\"+3 more\" up here means bars did not fit: track fewer spells.", 1, 1, 1, true)
        tip:AddLine("~ is an estimate. Ready? means nobody could confirm it.", 1, 1, 1, true)
    end, "ANCHOR_TOP")
    window.title = W.Label(bar, "Raid cooldowns", { font = "small", color = "accent" })
    window.title:SetPoint("LEFT", bar, "LEFT", PAD, 0)
    window.title:SetPoint("RIGHT", bar, "RIGHT", -24, 0)
    window.title:SetWordWrap(false)
    local close = W.CloseButton(bar, function() UIC.Close() end)
    close:SetPoint("RIGHT", bar, "RIGHT", -2, 0)
    window.line = W.Label(window, "", { font = "small" })
    window.line:SetPoint("TOPLEFT", window, "TOPLEFT", PAD, -(TITLE_H + 3))
    window.line:SetPoint("RIGHT", window, "RIGHT", -PAD, 0)
    window.line:SetWordWrap(false)
    W.SetPlace(window, Saved().fx or DEFAULT_FX, Saved().fy or DEFAULT_FY)
    window:SetLocked(Saved().locked == true)
end

function UIC.Sync()
    local group = Watch.Group()
    local view = { kind = group.kind, rank = group.me and group.me.rank }
    local up = testing or (ns.db.settings.enabled ~= false and Cooldowns.Shows(Saved(), view))
    if up and not window then Build() end
    if not window then return end
    window:SetShown(up)
    if up and not ticker then
        ticker = C_Timer.NewTicker(TICK, Tick)
    elseif not up and ticker then
        ticker:Cancel()
        ticker = nil
    end
    if up then Tick() end
end

local function SettingsChanged()
    UIC.Sync()
    if ns.UISettings and ns.UISettings.Refresh then ns.UISettings.Refresh() end
end

-- "lead", "group" or "off": a value of Cooldowns.SHOW.
function UIC.SetShow(show)
    if show == "off" and Saved().show ~= "off" then Saved().was = Saved().show end
    Saved().show = show
    if show == "off" then testing = false end
    SettingsChanged()
end

function UIC.SetTracked(key, on)
    if not Cooldowns.ByKey[key] then return end
    Saved().track[key] = on == true
    SettingsChanged()
end

function UIC.SetLocked(on)
    Saved().locked = on == true
    if window then window:SetLocked(on) end
    SettingsChanged()
end

-- The x: ends a test, else hides the window and says how to get it back.
function UIC.Close()
    if testing then
        UIC.Test()
        return
    end
    UIC.SetShow("off")
    ns.Printf("raid cooldowns are hidden. %s cd brings them back.", ns.SLASH)
end

function UIC.Testing() return testing end

function UIC.Test()
    testing = not testing
    sample = testing and UIC.Sample(time()) or nil
    SettingsChanged()
    return testing
end

local function Reset()
    Saved().fx, Saved().fy, Saved().locked = nil, nil, false
    if window then
        window:SetLocked(false)
        W.SetPlace(window, DEFAULT_FX, DEFAULT_FY)
    end
    SettingsChanged()
end

ns.AddCommand("cd", "raid cooldowns on screen: show, hide, lock, unlock, reset, test or status", function(rest)
    if not ns.cdb then
        ns.Print("the saved settings are not in hand yet.")
        return
    end
    local action = Cooldowns.Parse(rest)
    if action == "toggle" then
        action = window and window:IsShown() and "hide" or "show"
        -- Back to what it was before it was hidden, when that shows it here.
        if action == "show" and Saved().show == "off" and Saved().was then
            UIC.SetShow(Saved().was)
            if window and window:IsShown() then
                ns.Print("raid cooldowns are shown.")
                return
            end
        end
    end
    if action == "refuse" then
        ns.Print("|cffff5555say show, hide, lock, unlock, reset, test or status.|r")
    elseif action == "show" then
        UIC.SetShow("group")
        ns.Print(ns.db.settings.enabled == false and ns.TITLE .. " is turned off, so nothing shows. " .. ns.SLASH .. " on turns it on."
            or Watch.Group().kind == "solo" and "raid cooldowns show once you are in a group. " .. ns.SLASH .. " cd test shows a sample now."
            or "raid cooldowns are shown.")
    elseif action == "hide" then
        testing = false
        UIC.SetShow("off")
        ns.Print("raid cooldowns are hidden. Yours are still shared with the group.")
    elseif action == "lock" or action == "unlock" then
        UIC.SetLocked(action == "lock")
        ns.Print("the cooldown window is " .. (action == "lock" and "locked in place." or "free to drag."))
    elseif action == "reset" then
        Reset()
        ns.Print("the cooldown window is back where it started.")
    elseif action == "test" then
        ns.Print(UIC.Test() and "sample cooldowns are up. " .. ns.SLASH .. " cd test again takes them away." or "the sample is gone.")
    elseif action == "status" then
        for _, line in ipairs(Watch.Status()) do ns.Print(line) end
    end
end, "cd [show|hide|lock|unlock|reset|test|status]")

ns.OnReady("ui_cooldowns", function()
    if IC_HEADLESS then return end
    ns.UI.OnChange("ui_cooldowns", function(kind)
        if kind ~= "enabled" then return end
        if ns.db.settings.enabled ~= false then Watch.Resume() end
        UIC.Sync()
    end)
    UIC.Sync()
end)

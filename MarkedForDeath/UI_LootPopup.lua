local addonName, ns = ...

--[[
UI_LootPopup: what every MFD user sees when the master looter asks.

  - The roll popup: the item, a countdown, and BIS (rolls 1-100), MS (1-99), OS (1-98) and
    Pass. Each button is a real /roll, so the raid sees it in chat.
  - The council popup: the session's items, one row each, with BIS / MS / OS / Pass and a
    short note. A pick is sent at once and can be changed until the timer ends; an item
    left alone counts as Pass.

Both follow LootMaster.Listen ("incoming", "council"). Shared item helpers for the looter
window live here too:

    UILootPopup.ItemName(itemId, link)   the name to show, plain text
    UILootPopup.ItemTip(tip, itemId, link, extra)
    UILootPopup.SecondsLeft(closes, now) whole seconds, never below 0 (pure)
]]

ns.UILootPopup = ns.UILootPopup or {}
local UILootPopup = ns.UILootPopup
local LM = ns.LootMaster

UILootPopup.ROLL_NAME = "MarkedForDeathRollPopup"
UILootPopup.COUNCIL_NAME = "MarkedForDeathCouncilPopup"
UILootPopup.KINDS = { "BIS", "MS", "OS", "Pass" }
UILootPopup.KIND_TIP = {
    BIS = "Best in slot: rolls 1-100. Beats every MS and OS roll.",
    MS = "Main spec: rolls 1-99. Beats every OS roll.",
    OS = "Off spec: rolls 1-98.",
    Pass = "Not interested.",
}

--------------------------------------------------------------------------------
-- Pure
--------------------------------------------------------------------------------

function UILootPopup.SecondsLeft(closes, now)
    if type(closes) ~= "number" or type(now) ~= "number" then return 0 end
    local left = math.ceil(closes - now)
    return left > 0 and left or 0
end

function UILootPopup.ItemName(itemId, link)
    local name = LM.LinkName(link)
    if name then return name end
    local item = ns.LootData and ns.LootData.items and ns.LootData.items[itemId]
    if ns.UILoot and ns.UILoot.ItemText then return (ns.UILoot.ItemText(itemId, item)) end
    return "Item " .. tostring(itemId)
end

-- GameTooltip.SetItemByID is confirmed on Forever (MFDProbe report 40); the bundled data's
-- lines are the fallback when the client has nothing to show.
function UILootPopup.ItemTip(tip, itemId, link, extra)
    local ok = itemId and pcall(tip.SetItemByID, tip, itemId)
    if not ok or (tip.NumLines and tip:NumLines() == 0) then
        tip:AddLine(UILootPopup.ItemName(itemId, link))
        local item = ns.LootData and ns.LootData.items and ns.LootData.items[itemId]
        if item and ns.UILoot then tip:AddLine(ns.UILoot.SlotText(item), 1, 1, 1) end
    end
    for _, line in ipairs(extra or {}) do tip:AddLine(line, 0.7, 0.7, 0.7, true) end
end

--------------------------------------------------------------------------------
-- Frames
--------------------------------------------------------------------------------

local W
local rollPopup, councilPopup
local dismissed = {}        -- [council session] = true once Done is pressed

local function Now()
    local ok, t = pcall(GetTime)
    return ok and type(t) == "number" and t or 0
end

local function Place(frame, key, defaultY)
    local cdb = ns.cdb
    local saved = cdb and cdb.windows and cdb.windows[key]
    if type(saved) == "table" and saved.fx then
        W.SetPlace(frame, saved.fx, saved.fy)
    else
        frame:SetPoint("TOP", UIParent, "TOP", 0, defaultY)
    end
end

local function SavePlace(key)
    return function(frame)
        local cdb = ns.cdb
        if not (cdb and cdb.windows) then return end
        local fx, fy = W.GetPlace(frame)
        if fx then cdb.windows[key] = { fx = fx, fy = fy } end
    end
end

-- Calls fn every second while the frame is shown and its token is current.
local function Tick(frame, fn)
    frame.icTick = (frame.icTick or 0) + 1
    local token = frame.icTick
    local function Step()
        if frame.icTick ~= token or not frame:IsShown() then return end
        fn()
        C_Timer.After(1, Step)
    end
    Step()
end

local function Say(ok, why)
    if not ok and why then ns.Print(why .. ".") end
end

local function BuildRoll()
    local p = W.Panel(UIParent, { name = UILootPopup.ROLL_NAME, width = 300, height = 112, strata = "DIALOG",
        movable = true, art = "window", onMoved = SavePlace("rollPopup") })
    Place(p, "rollPopup", -200)
    local title = W.Label(p, "Roll for loot", { font = "title", color = "accent" })
    title:SetPoint("TOPLEFT", p, "TOPLEFT", 10, -10)
    p.title = title
    p.timer = W.Label(p, "", { color = "textDim" })
    p.timer:SetPoint("TOPRIGHT", p, "TOPRIGHT", -10, -12)
    -- The item: a flat button so it can carry the tooltip.
    p.item = W.Button(p, "", 280, 22, { kind = "flat", justify = "LEFT", textRole = "text" })
    p.item:SetPoint("TOPLEFT", title, "BOTTOMLEFT", -4, -6)
    W.Tooltip(p.item, function(tip)
        local inc = LM.Incoming()
        if inc then UILootPopup.ItemTip(tip, inc.itemId, inc.link) end
    end)
    p.buttons = {}
    local x = 10
    for _, kind in ipairs(UILootPopup.KINDS) do
        local b = W.Button(p, kind, 64, 24, {
            kind = kind == "Pass" and "flat" or "normal",
            onClick = function() Say(LM.Roll(kind)) end,
        })
        b:SetPoint("BOTTOMLEFT", p, "BOTTOMLEFT", x, 10)
        W.Tooltip(b, function(tip)
            tip:AddLine(kind)
            tip:AddLine(UILootPopup.KIND_TIP[kind], 1, 1, 1, true)
        end)
        p.buttons[kind] = b
        x = x + 70
    end
    if type(UISpecialFrames) == "table" then table.insert(UISpecialFrames, UILootPopup.ROLL_NAME) end
    p:Hide()
    return p
end

local function ShowRoll()
    local inc = LM.Incoming()
    if not inc then
        if rollPopup then rollPopup:Hide() end
        return
    end
    rollPopup = rollPopup or BuildRoll()
    rollPopup.title:SetText(inc.only and "Reroll: you tied" or "Roll for loot")
    rollPopup.item:SetLabel(UILootPopup.ItemName(inc.itemId, inc.link))
    rollPopup:Show()
    Tick(rollPopup, function()
        local current = LM.Incoming()
        if current ~= inc then return end
        local left = UILootPopup.SecondsLeft(inc.closes, Now())
        rollPopup.timer:SetText(left > 0 and (left .. " s") or "closing")
    end)
end

--------------------------------------------------------------------------------
-- Council popup
--------------------------------------------------------------------------------

local ROW_H, TOP_H, BOTTOM_H = 30, 40, 40

local function CouncilRow(p, i)
    local row = CreateFrame("Frame", nil, p)
    row:SetSize(500, ROW_H)
    row:SetPoint("TOPLEFT", p, "TOPLEFT", 10, -TOP_H - (i - 1) * ROW_H)
    row.item = W.Button(row, "", 170, 22, { kind = "flat", justify = "LEFT", textRole = "text" })
    row.item:SetPoint("LEFT", row, "LEFT", -4, 0)
    W.Tooltip(row.item, function(tip)
        if row.itemId then UILootPopup.ItemTip(tip, row.itemId, row.link) end
    end)
    row.kinds = {}
    local x = 172
    for _, kind in ipairs(UILootPopup.KINDS) do
        local b = W.Button(row, kind, 46, 22, {
            onClick = function()
                local ok, why = LM.Answer(row.itemId, kind, row.note:GetText())
                Say(ok, why)
            end,
        })
        b:SetPoint("LEFT", row, "LEFT", x, 0)
        W.Tooltip(b, function(tip)
            tip:AddLine(kind)
            tip:AddLine(UILootPopup.KIND_TIP[kind] .. " Change it any time before the timer ends.", 1, 1, 1, true)
        end)
        row.kinds[kind] = b
        x = x + 50
    end
    row.note = W.EditBox(row, 120, 22, { maxBytes = LM.MAX_TEXT, placeholder = "note",
        onEnter = function(text, box)
            box:ClearFocus()
            local council = LM.Council()
            local picked = council and council.myAnswers[row.itemId]
            if picked then Say(LM.Answer(row.itemId, picked, text)) end
        end,
    })
    row.note:SetPoint("LEFT", row, "LEFT", x + 4, 0)
    W.Tooltip(row.note, function(tip)
        tip:AddLine("Note")
        tip:AddLine("A few words for the council, sent with your pick. Enter sends a changed note.", 1, 1, 1, true)
    end)
    return row
end

local function BuildCouncil()
    local p = W.Panel(UIParent, { name = UILootPopup.COUNCIL_NAME, width = 520, height = TOP_H + BOTTOM_H + ROW_H,
        strata = "DIALOG", movable = true, art = "window", onMoved = SavePlace("councilPopup") })
    Place(p, "councilPopup", -160)
    local title = W.Label(p, "Loot council: what do you want?", { font = "title", color = "accent" })
    title:SetPoint("TOPLEFT", p, "TOPLEFT", 10, -10)
    p.timer = W.Label(p, "", { color = "textDim" })
    p.timer:SetPoint("TOPRIGHT", p, "TOPRIGHT", -10, -12)
    p.hint = W.Label(p, "Anything you don't pick counts as Pass.", { font = "small", color = "textDim" })
    p.hint:SetPoint("BOTTOMLEFT", p, "BOTTOMLEFT", 10, 16)
    p.done = W.Button(p, "Done", 80, 22, { onClick = function()
        local council = LM.Council()
        if council then dismissed[council.s] = true end
        p:Hide()
    end })
    p.done:SetPoint("BOTTOMRIGHT", p, "BOTTOMRIGHT", -10, 10)
    p.rows = {}
    -- Closed by Done or Escape: stays closed for this session; answers already went. Only
    -- when the popup itself was hidden: hiding the whole interface (Alt+Z) leaves it shown.
    p:SetScript("OnHide", function()
        if p.session and not p:IsShown() then dismissed[p.session] = true end
    end)
    if type(UISpecialFrames) == "table" then table.insert(UISpecialFrames, UILootPopup.COUNCIL_NAME) end
    p:Hide()
    return p
end

local function PaintCouncil()
    local council = LM.Council()
    if not (councilPopup and council) then return end
    for _, row in ipairs(councilPopup.rows) do
        if row:IsShown() and row.itemId then
            local picked = council.myAnswers[row.itemId]
            for kind, b in pairs(row.kinds) do
                b:SetKind((kind == picked) and "accent" or (kind == "Pass" and "flat" or "normal"))
            end
        end
    end
end

local function ShowCouncil()
    local council = LM.Council()
    if not council or dismissed[council.s] or UILootPopup.SecondsLeft(council.closes, Now()) == 0 then
        if councilPopup then councilPopup:Hide() end
        return
    end
    councilPopup = councilPopup or BuildCouncil()
    local p = councilPopup
    if p.session ~= council.s then
        p.session = council.s
        for i, id in ipairs(council.items) do
            p.rows[i] = p.rows[i] or CouncilRow(p, i)
            local row = p.rows[i]
            local ok, _, link = pcall(C_Item.GetItemInfo, id)
            row.itemId, row.link = id, ok and type(link) == "string" and link or nil
            row.item:SetLabel(UILootPopup.ItemName(id, row.link))
            row.note:SetText("")
            row:Show()
        end
        for i = #council.items + 1, #p.rows do p.rows[i]:Hide(); p.rows[i].itemId = nil end
        p:SetHeight(TOP_H + BOTTOM_H + #council.items * ROW_H)
    end
    PaintCouncil()
    p:Show()
    Tick(p, function()
        local current = LM.Council()
        if not current or current.s ~= council.s then return end
        local left = UILootPopup.SecondsLeft(council.closes, Now())
        p.timer:SetText(left > 0 and (left .. " s") or "closed")
        if left == 0 then p:Hide() end
    end)
end

ns.OnReady("lootpopup", function()
    if IC_HEADLESS then return end
    W = LibStub("LibICWidgets-1.0")
    LM.Listen("popup", function(kind)
        if kind == "incoming" then ShowRoll() end
        if kind == "council" then ShowCouncil() end
    end)
end)

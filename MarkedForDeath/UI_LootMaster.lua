local addonName, ns = ...

--[[
UI_LootMaster: the master looter's window, and the council member's view of it.

  Top left    the items: each marked Roll or Council, with where it stands.
  Top right   the item shown, its buttons, and the roll table (best first) or the council's
              answers (council members only).
  Bottom      the trade queue: click a row to open the trade with the item placed (or to
              give it from the loot window while that is open); the looter presses Trade,
              because MFD never accepts a trade.

A council member who is not the looter sees the session's items and the answers, with a
Vote button and no give-out buttons. Card opens the loot card (UI_LootCard): beside Vote
for a council member, after Lockbox on the looter's first button row. Opens when the
looter loots a boss, when a council member's session starts, or with /mfd looter.
Design: goals 3 to 5 of Docs/forever/specs/2026-11-10-mfd-loot-design.md.

    UILootMaster.Show()
    UILootMaster.StateText(item)       pure: the State column for one item
    UILootMaster.RollNote(row)         pure: a roll row's flags as text
]]

ns.UILootMaster = ns.UILootMaster or {}
local UILootMaster = ns.UILootMaster
local LM = ns.LootMaster

UILootMaster.NAME = "MarkedForDeathLooter"
local WIDTH, HEIGHT, PAD, GAP = 700, 480, 10, 8
local LEFT_W, TOP_H, QUEUE_H = 240, 230, 136

--------------------------------------------------------------------------------
-- Pure
--------------------------------------------------------------------------------

function UILootMaster.StateText(it)
    if it.state == "awarded" then return "to " .. tostring(it.awardedTo), "textDim" end
    if it.state == "rolling" then return "rolling", "warn" end
    if it.state == "council" then return "council", "warn" end
    if it.state == "decided" then
        if it.winner then return it.winner.who .. " wins", "text" end
        if it.tied then return "tie", "warn" end
        return "no rolls", "textDim"
    end
    return "waiting", "textDim"
end

function UILootMaster.RollNote(r)
    local parts = {}
    for _, f in ipairs(r.flags or {}) do parts[#parts + 1] = f end
    if r.counts and r.canUse == nil then parts[#parts + 1] = "type unknown" end
    return table.concat(parts, ", ")
end

--------------------------------------------------------------------------------
-- Frames
--------------------------------------------------------------------------------

local W
local frame
local ui = { row = nil, rowItem = nil, memberItem = nil, opened = nil }   -- picked row and its item;
                                                                         -- a member's item; last session opened

local function Say(ok, why)
    if not ok and why then ns.Print(why .. ".") end
end

local function Settings()
    return ns.db and ns.db.settings and ns.db.settings.loot or {}
end

-- The member view: on the council of someone else's session.
local function MemberView()
    local council = LM.Council()
    return council ~= nil and not council.mine and LM.IsCouncil()
end

local function ItemsShown()
    if not MemberView() then return LM.Items() end
    local out = {}
    for _, c in ipairs(LM.CouncilItems()) do
        out[#out + 1] = { key = c.itemId, itemId = c.itemId, link = c.link, mode = "council",
            name = ns.UILootPopup.ItemName(c.itemId, c.link),
            state = c.awarded and "awarded" or "council", awardedTo = c.awarded }
    end
    return out
end

local function Current()
    if MemberView() then
        for _, it in ipairs(ItemsShown()) do
            if it.key == ui.memberItem then return it end
        end
        local first = ItemsShown()[1]
        ui.memberItem = first and first.key
        return first
    end
    return LM.Selected()
end

local function Rows(it)
    if not it then return {}, "roll" end
    if MemberView() then return LM.CouncilRows(it.itemId), "council" end
    return LM.Rows(it.key)
end

local function SettingsMenu(owner)
    local s = Settings()
    local function Set(key, value) return function() s[key] = value end end
    local function Toggle(key) return function() s[key] = not s[key] end end
    local items = { { title = "Rolls" } }
    for _, sec in ipairs({ 10, 15, 20, 30, 45, 60 }) do
        items[#items + 1] = { text = sec .. " seconds", radio = function() return s.rollSeconds == sec end,
            onClick = Set("rollSeconds", sec) }
    end
    items[#items + 1] = { text = "Count down 5 to 1 in raid chat", checked = function() return s.countdown ~= false end,
        onClick = function() s.countdown = s.countdown == false end }
    items[#items + 1] = { text = "Roll line as a raid warning", checked = function() return s.warning == true end,
        onClick = Toggle("warning") }
    items[#items + 1] = { text = "Give to the winner with no Award click", checked = function() return s.autoAward == true end,
        onClick = Toggle("autoAward") }
    items[#items + 1] = { divider = true }
    items[#items + 1] = { title = "Council" }
    for _, sec in ipairs({ 30, 60, 90, 120 }) do
        items[#items + 1] = { text = sec .. " seconds to answer", radio = function() return s.councilSeconds == sec end,
            onClick = Set("councilSeconds", sec) }
    end
    items[#items + 1] = { text = "Council members may vote for themselves", checked = function() return s.voteSelf == true end,
        onClick = Toggle("voteSelf") }
    if W.Menu(owner, items) == false then ns.Print("this client has no menus; settings are in the saved variables.") end
end

local function GiveMenu(owner, it)
    local items = { { title = "Give " .. it.name .. " to" } }
    for _, m in ipairs(LM.Members()) do
        items[#items + 1] = { text = m.name, onClick = function() Say(LM.Award(it.key, m.name, "direct")) end }
    end
    if #items == 1 then items[2] = { text = "Nobody in the group", disabled = true } end
    if W.Menu(owner, items) == false then ns.Print("this client has no menus.") end
end

local function Button(parent, text, w, tip, onClick, kind)
    local b = W.Button(parent, text, w, 22, { kind = kind or "normal", onClick = onClick })
    W.Tooltip(b, function(t)
        t:AddLine(text)
        t:AddLine(tip, 1, 1, 1, true)
    end)
    return b
end

local Refresh

local function BuildButtons(f)
    local function WithItem(fn)
        return function()
            local it = Current()
            if not it then ns.Print("pick an item first.") return end
            fn(it)
        end
    end
    f.start = Button(f, "Start", 70, "Roll: starts the roll on this item. Council: starts one session for every waiting Council item.",
        WithItem(function(it)
            if it.mode == "council" then Say(LM.StartCouncil()) else Say(LM.StartRoll(it.key)) end
        end), "accent")
    f.mode = W.Choice(f, 90, 22, {
        choices = { { "roll", "Roll" }, { "council", "Council" } },
        value = "roll",
        onChange = function(v)
            local it = Current()
            if it then Say(LM.SetMode(it.key, v)) end
            Refresh()
        end,
        disabled = function()
            local it = Current()
            if it and it.state ~= "waiting" then return "it has started" end
            return nil
        end,
    })
    W.Tooltip(f.mode, function(t)
        t:AddLine("Roll or Council")
        t:AddLine("How this item is decided. Tonight's roster sets the default.", 1, 1, 1, true)
    end)
    f.reroll = Button(f, "Reroll ties", 90, "A short roll for the tied players only.",
        WithItem(function(it) Say(LM.RerollTies(it.key)) end))
    f.lockbox = Button(f, "Lockbox", 76, "Rolls 1 to the raid's size in public; the number counts down the raid from group 1. It is given at once.",
        WithItem(function(it) Say(LM.Lockbox(it.key)) end))
    f.award = Button(f, "Award", 70, "Gives the item to the row you picked, or to the winner.",
        WithItem(function(it)
            local name = ui.row and ui.row.who or (it.winner and it.winner.who)
            if not name then ns.Print("pick a row, or use Give to.") return end
            local how = it.mode == "council" and "council" or (it.roll and "roll" or "direct")
            Say(LM.Award(it.key, name, how))
        end), "accent")
    f.enchanter = Button(f, "Enchanter", 84, "Gives it to tonight's enchanter, set on the Roster tab.",
        WithItem(function(it) Say(LM.ToEnchanter(it.key)) end))
    f.give = Button(f, "Give to...", 84, "Gives it to anyone in the group, no roll.",
        WithItem(function(it) GiveMenu(f.give, it) end))
    f.remove = Button(f, "Remove", 70, "Takes it off this list. Nothing is given.",
        WithItem(function(it) Say(LM.Remove(it.key)) end), "flat")
    f.undo = Button(f, "Undo", 70, "Takes back the award on this item (a misclick): the winner is off the prio cross-off, the trade is dropped, and it can be given again. The history row stays, marked undone.",
        WithItem(function(it) Say(LM.Undo(it.key)) end), "flat")
    f.vote = Button(f, "Vote", 70, "Your council vote for the row you picked. Voting again moves it.",
        WithItem(function(it)
            if not ui.row then ns.Print("pick a row to vote for.") return end
            Say(LM.Vote(it.itemId, ui.row.who))
        end), "accent")
    f.card = Button(f, "Card", 60, "The loot card for this item: prio, wishlist, upgrade and the guild's data for each answer.",
        WithItem(function(it) ns.UILootCard.Show(it.itemId) end))

    local x0 = PAD + LEFT_W + GAP
    f.start:SetPoint("TOPLEFT", f, "TOPLEFT", x0, -62)
    f.mode:SetPoint("LEFT", f.start, "RIGHT", 6, 0)
    f.reroll:SetPoint("LEFT", f.mode, "RIGHT", 6, 0)
    f.lockbox:SetPoint("LEFT", f.reroll, "RIGHT", 6, 0)
    f.award:SetPoint("TOPLEFT", f.start, "BOTTOMLEFT", 0, -6)
    f.enchanter:SetPoint("LEFT", f.award, "RIGHT", 6, 0)
    f.give:SetPoint("LEFT", f.enchanter, "RIGHT", 6, 0)
    f.remove:SetPoint("LEFT", f.give, "RIGHT", 6, 0)
    f.vote:SetPoint("LEFT", f.remove, "RIGHT", 6, 0)
    f.card:SetPoint("LEFT", f.lockbox, "RIGHT", 6, 0)
    -- Offsets from the frame's left edge, x0 = 258. Row 1 ends at 602 (Start 70, Mode 90, Reroll 90,
    -- Lockbox 76, gaps 6) and Card at 668, so Undo does not fit there. Row 2 (Award 70, Enchanter 84,
    -- Give 84, Remove 70, gaps 6) ends at 584 and Undo takes Vote's slot, 590 to 660, inside the
    -- 690 content edge. Refresh shows Undo only for an awarded item and Vote (looter view) only
    -- for one that is not, so the two never share the slot.
    -- No third row: row 2 ends at 112 and the lists start at listTop 120.
    f.undo:SetPoint("LEFT", f.remove, "RIGHT", 6, 0)
    f.giveOut = { f.start, f.mode, f.reroll, f.lockbox, f.award, f.enchanter, f.give, f.remove }
end

local function RowTip(tip, r, kind)
    tip:AddLine(r.who)
    if kind == "council" then
        tip:AddLine("Answer: " .. tostring(r.answer), 1, 1, 1)
        if r.note and r.note ~= "" then tip:AddLine("Note: " .. r.note, 1, 1, 1, true) end
        if r.equipped then tip:AddLine("Wearing: " .. ns.UILootPopup.ItemName(r.equipped), 1, 1, 1, true) end
        tip:AddLine(string.format("Votes: %d%s", r.votes or 0,
            (r.voters and #r.voters > 0) and (" (" .. table.concat(r.voters, ", ") .. ")") or ""), 1, 1, 1, true)
        tip:AddLine(string.format("Loot in the last 12 hours: %d", r.tonight or 0), 0.7, 0.7, 0.7)
        if r.attended then tip:AddLine(string.format("Raid nights in 30 days: %d", r.attended), 0.7, 0.7, 0.7) end
    else
        tip:AddLine(string.format("%s %s", tostring(r.type or "?"), tostring(r.roll)), 1, 1, 1)
    end
    if r.canUse == false then tip:AddLine("Can't use this item: it can't win on its own.", 1, 0.6, 0.2, true) end
    if r.canUse == nil then tip:AddLine("The item's type is hidden, so they count as able.", 0.7, 0.7, 0.7, true) end
end

local function BuildLists(f)
    local rightW = WIDTH - PAD * 2 - LEFT_W - GAP
    local listTop = 120
    f.items = W.List(f, LEFT_W, TOP_H, {
        columns = {
            { key = "name", label = "Item", text = function(it) return it.name, "text" end },
            { key = "mode", label = "How", width = 56, text = function(it)
                return it.mode == "council" and "Council" or "Roll", "textDim"
            end },
            { key = "state", label = "State", width = 84, text = UILootMaster.StateText },
        },
        selected = function(it) local c = Current(); return c ~= nil and c.key == it.key end,
        onClick = function(it)
            ui.row = nil
            if MemberView() then ui.memberItem = it.key; Refresh() else LM.Select(it.key) end
        end,
        tooltip = function(tip, it)
            local extra = { (UILootMaster.StateText(it)) }
            if it.boss then extra[#extra + 1] = "From " .. tostring(it.boss.name) end
            ns.UILootPopup.ItemTip(tip, it.itemId, it.link, extra)
        end,
        empty = "No items. Loot a boss as raid leader, or /mfd lootadd [item].",
    })
    f.items:SetPoint("TOPLEFT", f, "TOPLEFT", PAD, -40)

    f.rolls = W.List(f, rightW, TOP_H - (listTop - 40), {
        columns = {
            { key = "who", label = "Name", text = function(r) return r.who, r.counts and "text" or "textDim" end },
            { key = "type", label = "Type", width = 44, text = function(r) return r.type or "-", "text" end },
            { key = "roll", label = "Roll", width = 44, justify = "RIGHT", text = function(r) return tostring(r.roll), "text" end },
            { key = "note", label = "", width = 150, text = function(r) return UILootMaster.RollNote(r), "warn" end },
        },
        selected = function(r) return ui.row == r end,
        onClick = function(r) ui.row = r; ui.rowItem = Current() and Current().key; f.rolls:Refresh() end,
        tooltip = function(tip, r) RowTip(tip, r, "roll") end,
        empty = "No rolls yet.",
    })
    f.rolls:SetPoint("TOPLEFT", f, "TOPLEFT", PAD + LEFT_W + GAP, -listTop)

    f.answers = W.List(f, rightW, TOP_H - (listTop - 40), {
        columns = {
            { key = "who", label = "Name", text = function(r) return r.who, r.canUse == false and "textDim" or "text" end },
            { key = "answer", label = "Wants", width = 50, text = function(r) return r.answer, "text" end },
            { key = "votes", label = "Votes", width = 44, justify = "RIGHT", text = function(r) return tostring(r.votes), "text" end },
            { key = "tonight", label = "Got", width = 34, justify = "RIGHT", tip = "Items received in the last 12 hours.",
                text = function(r) return tostring(r.tonight or 0), "textDim" end },
            { key = "note", label = "Note", width = 120, text = function(r)
                if r.canUse == false then return "can't use", "bad" end
                return r.note or "", "textDim"
            end },
        },
        selected = function(r) return ui.row == r end,
        onClick = function(r) ui.row = r; ui.rowItem = Current() and Current().key; f.answers:Refresh() end,
        tooltip = function(tip, r) RowTip(tip, r, "council") end,
        empty = "No answers yet.",
    })
    f.answers:SetPoint("TOPLEFT", f, "TOPLEFT", PAD + LEFT_W + GAP, -listTop)

    f.queueLabel = W.Label(f, "Trade queue", { font = "title", color = "accent" })
    f.queueLabel:SetPoint("TOPLEFT", f, "TOPLEFT", PAD, -(40 + TOP_H + 14))
    f.queue = W.List(f, WIDTH - 2 * PAD, QUEUE_H, {
        columns = {
            { key = "to", label = "To", width = 130, text = function(e) return e.to, "text" end },
            { key = "item", label = "Item", text = function(e) return ns.UILootPopup.ItemName(e.itemId, e.link), "text" end },
            { key = "note", label = "", width = 300, text = function(e)
                if e.state == "done" then return e.note ~= "" and e.note or "traded", "textDim" end
                if e.note and e.note ~= "" then return e.note, e.state == "placed" and "good" or "warn" end
                return "click to trade", "textDim"
            end },
        },
        onClick = function(e, button)
            if button == "RightButton" then
                W.Menu(f.queue, { { title = e.to },
                    { text = "Open the trade", onClick = function() Say(LM.Trade(e.id)) end },
                    { text = "Take off the queue", onClick = function() Say(LM.Drop(e.id)) end } })
                return
            end
            if e.state == "done" then LM.Drop(e.id) return end
            Say(LM.Trade(e.id))
        end,
        tooltip = function(tip, e)
            tip:AddLine(e.to)
            local extra = {
                "Click: open the trade with everything they are owed put in. You press Trade.",
                "If they open the trade with you, it is put in too.",
                "While the boss's loot is open, a click gives it from there instead.",
                "Right-click: take it off the queue.",
            }
            -- The note's column is one line: the whole of it is here.
            if e.note and e.note ~= "" then table.insert(extra, 1, e.note) end
            ns.UILootPopup.ItemTip(tip, e.itemId, e.link, extra)
        end,
        empty = "Nothing to trade. Items the loot window can't hand over wait here.",
    })
    f.queue:SetPoint("TOPLEFT", f.queueLabel, "BOTTOMLEFT", 0, -6)
end

local function Build()
    W = W or LibStub("LibICWidgets-1.0")
    local f = W.Panel(UIParent, { name = UILootMaster.NAME, width = WIDTH, height = HEIGHT, strata = "HIGH",
        movable = true, art = "window", onMoved = function(self)
            local fx, fy = W.GetPlace(self)
            if fx and ns.cdb and ns.cdb.windows then ns.cdb.windows.looter = { fx = fx, fy = fy } end
        end })
    local saved = ns.cdb and ns.cdb.windows and ns.cdb.windows.looter
    if type(saved) == "table" and saved.fx then W.SetPlace(f, saved.fx, saved.fy)
    else f:SetPoint("CENTER", UIParent, "CENTER", 0, 40) end
    f:SetToplevel(true)
    f.title = W.Label(f, "Master looter", { font = "title", color = "accent" })
    f.title:SetPoint("TOPLEFT", f, "TOPLEFT", PAD, -12)
    f.close = W.Button(f, "Close", 60, 22, { kind = "flat", onClick = function() f:Hide() end })
    f.close:SetPoint("TOPRIGHT", f, "TOPRIGHT", -PAD, -8)
    f.settings = Button(f, "Settings", 80, "Roll and council timers, the countdown, raid warning, and Award with no click.",
        function() SettingsMenu(f.settings) end, "flat")
    f.settings:SetPoint("RIGHT", f.close, "LEFT", -6, 0)
    f.shown = W.Label(f, "", { color = "text" })
    f.shown:SetPoint("TOPLEFT", f, "TOPLEFT", PAD + LEFT_W + GAP, -42)
    f.shown:SetWidth(WIDTH - PAD * 2 - LEFT_W - GAP)
    f.shown:SetJustifyH("LEFT")
    BuildButtons(f)
    BuildLists(f)
    f.hint = W.Label(f, "", { font = "small", color = "textDim" })
    f.hint:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", PAD, 10)
    if type(UISpecialFrames) == "table" then table.insert(UISpecialFrames, UILootMaster.NAME) end
    f:Hide()
    return f
end

Refresh = function()
    if not (frame and frame:IsShown()) then return end
    local member = MemberView()
    frame.title:SetText(member and "Loot council" or "Master looter")
    for _, w in ipairs(frame.giveOut) do w:SetShown(not member) end
    local council = LM.Council()
    frame.items:SetItems(ItemsShown())
    local it = Current()
    local rows, kind = Rows(it)
    if not it or ui.rowItem ~= it.key then ui.row, ui.rowItem = nil, nil end
    local voting = kind == "council" and (member or (council ~= nil and council.mine == true))
    local awarded = it ~= nil and it.state == "awarded"
    frame.vote:SetShown(voting and not (not member and awarded))
    frame.undo:SetShown(not member and awarded)
    frame.card:SetShown(voting)
    frame.vote:ClearAllPoints()
    frame.card:ClearAllPoints()
    -- The looter's second row is full (Award to Vote ends at 660 of 690): Card goes on the first.
    if member then
        frame.vote:SetPoint("TOPLEFT", frame.start, "TOPLEFT", 0, 0)
        frame.card:SetPoint("LEFT", frame.vote, "RIGHT", 6, 0)
    else
        frame.vote:SetPoint("LEFT", frame.remove, "RIGHT", 6, 0)
        frame.card:SetPoint("LEFT", frame.lockbox, "RIGHT", 6, 0)
    end
    if ui.row then
        local still = false
        for _, r in ipairs(rows) do if r == ui.row or r.who == ui.row.who then ui.row = r; still = true end end
        if not still then ui.row = nil end
    end
    -- Dim what can't act on this item now; a press still says why.
    local state = it and it.state or "none"
    local open = state ~= "awarded" and state ~= "rolling" and state ~= "none"
    local function Dim(b, on)
        if on then b:SetTextRole(nil) else b:SetTextRole("textDisabled") end
    end
    Dim(frame.start, state == "waiting")
    Dim(frame.reroll, state == "decided" and it.tied ~= nil)
    Dim(frame.lockbox, open)
    Dim(frame.award, open and (ui.row ~= nil or (it and it.winner ~= nil)))
    Dim(frame.enchanter, open)
    Dim(frame.give, open)
    Dim(frame.remove, state ~= "rolling" and state ~= "none")
    frame.rolls:SetShown(kind == "roll")
    frame.answers:SetShown(kind == "council")
    if kind == "council" then frame.answers:SetItems(rows) else frame.rolls:SetItems(rows) end
    if not member then frame.mode:SetValue(it and it.mode or "roll") end
    frame.shown:SetText(it and (it.name .. (it.boss and ("  (" .. tostring(it.boss.name) .. ")") or "")) or "No item picked.")
    frame.queue:SetItems(LM.Queue())
    local ok, why = LM.IsLooter()
    if member then
        frame.hint:SetText("You are on the loot council. Pick a row and Vote; the master looter decides.")
    elseif not ok then
        frame.hint:SetText("You can see this list, but " .. tostring(why) .. ".")
    else
        frame.hint:SetText("Shift-click items into /mfd lootadd to add them from your bags.")
    end
end

function UILootMaster.Show()
    if IC_HEADLESS then return end
    frame = frame or Build()
    frame:Show()
    Refresh()
end

ns.OnReady("lootwindow", function()
    if IC_HEADLESS then return end
    LM.Listen("window", function(kind)
        local council = LM.Council()
        if kind == "council" and MemberView() and ui.opened ~= council.s then
            ui.opened = council.s
            UILootMaster.Show()
            return
        end
        Refresh()
    end)
end)

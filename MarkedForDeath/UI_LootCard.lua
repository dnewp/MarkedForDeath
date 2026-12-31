local addonName, ns = ...

--[[
UI_LootCard: the loot card, a council member's one-screen view of who wants an item and
what the guild knows about them. One row per council answer, prio first (LootCard.Sort).

  Top       the item (name, slot), the seconds left to answer, and arrows to the session's
            other items when it has several.
  Middle    one list: Prio, Name, Wants, Wish, Upgrade, BiS, Skill, Att, Last, Ench, Flags,
            Act, Votes. A row's tooltip says each cell in words, and why a column is blank.
  Bottom    Vote (for the row picked), and the footer: how old the guild data is, or that
            there is none.

Opens by itself for council members when a new session starts, and closes when every
item of the session is awarded. /mfd card opens it, and so does the looter window's Card
button: beside Vote for a council member, after Lockbox for the looter. Rows come from LootMaster.CardRows; nothing here reads the
inbox directly, and nothing on the card is ever sent anywhere.

    UILootCard.Cells(row, now)        pure: { prio, wish, upg, bis, skill, att, last, ench,
                                      flags, act }, each { text, colourRole }; now (server
                                      time) dates Last
    UILootCard.Footer(doc, now)       pure: the footer line
    UILootCard.TipLines(row, now, facts)  pure: the tooltip's lines, { text, dim } each;
                                      facts is CardRows' footer { doc, guild, team }
    UILootCard.Show(itemId)           opens the card on that item (the first one when nil)
]]

ns.UILootCard = ns.UILootCard or {}
local UILootCard = ns.UILootCard
local LM = ns.LootMaster

UILootCard.NAME = "MarkedForDeathLootCard"
local WIDTH, HEIGHT, PAD = 800, 360, 10
local LIST_TOP, LIST_H = 40, 280          -- the list runs 40 to 320 from the top
-- Across: the list is 780 wide, its rows 768 (the scroll bar takes 12). Columns 40 + 120 + 44
-- + 48 + 80 + 40 + 40 + 40 + 64 + 40 + 44 + 52 + 40 = 692, plus 12 gaps of 6 = 764: 4 to spare.
-- Top strip: item 10..398, "n of m, to <winner>" 406..546, seconds 554..664, < > and Close.
local NO_DATA = "No guild data: prio and officer columns are blank. The companion app fills them."

local floor, format = math.floor, string.format

--------------------------------------------------------------------------------
-- Pure
--------------------------------------------------------------------------------

local DASH = { "-", "textDim" }

local function Num(v) return type(v) == "number" and v == v and v ~= math.huge and v or nil end

local function Age(seconds)
    if ns.UI and ns.UI.Age then return ns.UI.Age(seconds) end
    return tostring(floor(seconds / 86400)) .. "d"
end

local function PrioCell(p)
    if type(p) ~= "table" or not Num(p.place) then return DASH end
    local text = p.place >= 4 and "4+" or tostring(p.place)
    if p.crossed then return { text .. " x", "textDim" } end
    return { text, "text" }
end

local function UpgradeCell(u)
    if type(u) ~= "table" then return DASH end
    if u.unknown then return { "unknown", "warn" } end
    local pct = Num(u.pct)
    if not pct then return { "empty slot", "good" } end
    if pct > 0 then return { "+" .. pct .. "%", "good" } end
    if pct == 0 then return { "0%", "text" } end
    return { pct .. "%", "text" }
end

local function BisCell(b)
    if type(b) ~= "table" then return DASH end
    if b.own and b.general then return { "both", "text" } end
    if b.own then return { "own", "text" } end
    if b.general then return { "list", "text" } end
    return DASH
end

local function AttCell(a)
    if type(a) == "table" and Num(a.present) and Num(a.nights) then
        return { a.present .. "/" .. a.nights, "text" }
    end
    if Num(a) then return { tostring(a), "text" } end
    return DASH
end

local function LastCell(l, now)
    if type(l) ~= "table" or not Num(l.at) or not Num(now) then return DASH end
    return { Age(now - l.at), "text" }
end

local function FlagsCell(f)
    if type(f) ~= "table" then return DASH end
    local n = (Num(f.infractions) or 0) + (Num(f.notes) or 0)
    return { tostring(n), n > 0 and "warn" or "text" }
end

local function ActCell(a)
    if type(a) ~= "table" or (not Num(a.dungeons) and not Num(a.otherRaids)) then return DASH end
    return { tostring(Num(a.dungeons) or "-") .. "/" .. tostring(Num(a.otherRaids) or "-"), "text" }
end

function UILootCard.Cells(row, now)
    row = type(row) == "table" and row or {}
    local wish = Num(row.wish)
    local skill, ench = Num(row.skill), Num(row.ench)
    return {
        prio = PrioCell(row.prio),
        wish = wish and { tostring(wish) .. (row.wishOff and " off" or ""), "text" } or DASH,
        upg = UpgradeCell(row.upgrade),
        bis = BisCell(row.bis),
        skill = skill and { tostring(floor(skill + 0.5)), "text" } or DASH,
        att = AttCell(row.att),
        last = LastCell(row.last, now),
        ench = ench and { tostring(ench), "text" } or DASH,
        flags = FlagsCell(row.flags),
        act = ActCell(row.act),
    }
end

function UILootCard.Footer(doc, now)
    local at = type(doc) == "table" and (Num(doc.generatedAt) or Num(doc.at)) or nil
    if not at then return NO_DATA end
    local age = math.max(60, (Num(now) or at) - at)
    return "Guild data from " .. ns.UIRoster.AgeText(at, at + age)
end

local function ItemName(itemId)
    if not itemId then return "an item" end
    if ns.UILootPopup and ns.UILootPopup.ItemName then return ns.UILootPopup.ItemName(itemId) end
    return "item " .. tostring(itemId)
end

-- Why a guild column is blank for this row, in a few words.
local function GuildWhy(row, facts)
    if not row.guid then return "the game has not named this player's character yet" end
    if not facts.doc then return "no guild data (the companion app fills it)" end
    if not facts.guild then return "your guild is not in the companion's data" end
    return nil
end

local function PrioWhy(row, facts)
    local why = GuildWhy(row, facts)
    if why then return why end
    if not facts.team then return "no team in the guild data matches tonight's raid" end
    if facts.guild.prio == nil then return "the companion sent no prio list" end
    return "not on this item's prio list for the team and phase"
end

local function OfficerWhy(row, facts)
    local why = GuildWhy(row, facts)
    if why then return why end
    if facts.guild.officerOnly == nil then return "officer data is not in the companion's data for you" end
    if not facts.team then return "no team in the guild data matches tonight's raid" end
    return "no officer record for this player on the team"
end

local function UpgradeWords(row)
    local u = row.upgrade
    if type(u) ~= "table" then return "blank, this item is not worn" end
    if u.unknown then
        return "unknown: the server has not shown this item's level, or the level of the one they wear"
    end
    local pct = Num(u.pct)
    if not pct then return "they wear nothing in that slot" end
    local over = u.from and ("over " .. ItemName(u.from) .. ", the item they sent with their answer")
        or "over the lowest item level they wear in that slot (guild data)"
    return format("%+d%% item level, %s", pct, over)
end

function UILootCard.TipLines(row, now, facts)
    row, facts = type(row) == "table" and row or {}, type(facts) == "table" and facts or {}
    local out = {}
    local function Add(text, dim) out[#out + 1] = { text, dim == true } end
    Add(tostring(row.who or "?"))
    Add("Wants: " .. tostring(row.answer or "-"))
    if type(row.note) == "string" and row.note ~= "" then Add("Note: " .. row.note) end

    local p = row.prio
    if type(p) == "table" and Num(p.place) then
        Add(format("Prio: place %s on the team's list%s", p.place >= 4 and "4 or lower" or tostring(p.place),
            p.crossed and ", crossed off" or ""))
    else
        Add("Prio: blank, " .. PrioWhy(row, facts), true)
    end

    if Num(row.wish) then
        Add(format("Wishlist: rank %d%s", row.wish, row.wishOff and ", off spec" or ""))
    else
        Add("Wishlist: " .. (row.guid and "not on their list for this phase" or GuildWhy(row, facts)), true)
    end

    Add("Upgrade: " .. UpgradeWords(row), type(row.upgrade) == "table" and row.upgrade.unknown == true)

    local b = row.bis
    if type(b) == "table" then
        local where = (b.own and b.general and "their own list and the class list") or (b.own and "their own list")
            or (b.general and "the class list") or nil
        Add("BiS: " .. (where and ("on " .. where) or "on no best-in-slot list"), where == nil)
    else
        Add("BiS: blank, " .. (GuildWhy(row, facts) or "no best-in-slot lists in the guild data"), true)
    end

    local officer = OfficerWhy(row, facts)
    if Num(row.skill) then Add(format("Skill: parse percentile %d", floor(row.skill + 0.5)))
    else Add("Skill: blank, " .. officer, true) end

    local a = row.att
    if type(a) == "table" and Num(a.present) and Num(a.nights) then
        Add(format("Attendance: %d of %d nights (guild data)", a.present, a.nights))
    elseif Num(a) then
        Add(format("Attendance: %d raid nights in the last %d days (this addon's record)", a,
            LM.CARD_DAYS or 28))
    else
        Add("Attendance: blank, " .. (row.guid and "no attendance record yet" or GuildWhy(row, facts)), true)
    end

    local l = row.last
    if type(l) == "table" and (Num(l.at) or Num(l.phaseItems)) then
        local parts = {}
        if Num(l.at) and Num(now) then
            local okD, day = pcall(date, "%Y-%m-%d %H:%M", l.at)
            parts[#parts + 1] = format("%s ago%s (%s)", Age(now - l.at),
                (okD and type(day) == "string") and (", " .. day) or "", ItemName(l.itemId))
        end
        if Num(l.phaseItems) then parts[#parts + 1] = format("%d this phase", l.phaseItems) end
        Add("Last loot: " .. table.concat(parts, ", "))
    else
        Add("Last loot: blank, " .. (row.guid and "no loot recorded for them" or GuildWhy(row, facts)), true)
    end

    if Num(row.ench) then Add(format("Enchants: %d missing", row.ench))
    else Add("Enchants: blank, " .. officer, true) end

    local f = row.flags
    if type(f) == "table" then
        Add(format("Flags: %d infraction%s, %d note%s", Num(f.infractions) or 0, f.infractions == 1 and "" or "s",
            Num(f.notes) or 0, f.notes == 1 and "" or "s"))
    else
        Add("Flags: blank, " .. officer, true)
    end

    local act = row.act
    if type(act) == "table" then
        Add(format("Activity: %s dungeons, %s other raids", tostring(Num(act.dungeons) or "?"),
            tostring(Num(act.otherRaids) or "?")))
    else
        Add("Activity: blank, " .. officer, true)
    end

    Add(format("Votes: %d%s", Num(row.votes) or 0,
        (type(row.voters) == "table" and #row.voters > 0) and (" (" .. table.concat(row.voters, ", ") .. ")") or ""))
    return out
end

--------------------------------------------------------------------------------
-- Frames
--------------------------------------------------------------------------------

local W
local frame
local ui = { itemId = nil, row = nil, opened = nil, facts = {} }

local function Say(ok, why)
    if not ok and why then ns.Print(why .. ".") end
end

local function ServerNow()
    local ok, t = pcall(GetServerTime)
    return ok and type(t) == "number" and t or 0
end

local function GameNow()
    local ok, t = pcall(GetTime)
    return ok and type(t) == "number" and t or 0
end

-- Whether an item of the session has gone: a council member hears the award; the looter's
-- own session also marks its item list.
local function Awarded(c, council)
    if c.awarded then return c.awarded end
    if council and council.mine then
        for _, it in ipairs(LM.Items()) do
            if it.s == council.s and it.itemId == c.itemId and it.state == "awarded" then return it.awardedTo end
        end
    end
    return nil
end

local function SessionItems()
    local council = LM.Council()
    local out = {}
    for _, c in ipairs(LM.CouncilItems()) do
        out[#out + 1] = { itemId = c.itemId, link = c.link, awarded = Awarded(c, council) }
    end
    return out
end

local function AllAwarded(list)
    if #list == 0 then return false end
    for _, c in ipairs(list) do
        if not c.awarded then return false end
    end
    return true
end

-- The index of the item shown, picking the first one not yet given when it has gone.
local function Shown(list)
    for i, c in ipairs(list) do
        if c.itemId == ui.itemId then return i end
    end
    for i, c in ipairs(list) do
        if not c.awarded then ui.itemId = c.itemId; return i end
    end
    ui.itemId = list[1] and list[1].itemId
    return list[1] and 1 or nil
end

local function Place(f)
    local saved = ns.cdb and ns.cdb.windows and ns.cdb.windows.card
    if type(saved) == "table" and saved.fx then
        W.SetPlace(f, saved.fx, saved.fy)
    else
        -- Below the looter window (CENTER +40, 480 tall): on a 768-unit screen the two cannot
        -- both fit clear, so the card covers only the looter's trade queue.
        f:SetPoint("BOTTOM", UIParent, "BOTTOM", 0, 10)
    end
end

local function SavePlace(f)
    local windows = ns.cdb and ns.cdb.windows
    if type(windows) ~= "table" then return end
    local fx, fy = W.GetPlace(f)
    if fx then windows.card = { fx = fx, fy = fy } end
end

local function Button(parent, text, w, tip, onClick, kind)
    local b = W.Button(parent, text, w, 22, { kind = kind or "normal", onClick = onClick })
    W.Tooltip(b, function(t)
        t:AddLine(text)
        t:AddLine(tip, 1, 1, 1, true)
    end)
    return b
end

local function Cell(key)
    return function(r)
        local c = r.icCells and r.icCells[key] or DASH
        return c[1], c[2]
    end
end

local Refresh

local function Step(by)
    local list = SessionItems()
    local i = Shown(list)
    if not i or #list < 2 then return end
    i = (i - 1 + by) % #list + 1
    ui.itemId, ui.row = list[i].itemId, nil
    Refresh()
end

local function BuildList(f)
    f.list = W.List(f, WIDTH - 2 * PAD, LIST_H, {
        columns = {
            { key = "prio", label = "Prio", width = 40, tip = "The team's prio list for this item: 1, 2, 3 or 4+. An x is crossed off.",
                text = Cell("prio") },
            { key = "who", label = "Name", width = 120, text = function(r)
                return r.who, r.canUse == false and "textDim" or "text"
            end },
            { key = "answer", label = "Wants", width = 44, text = function(r) return r.answer, "text" end },
            { key = "wish", label = "Wish", width = 48, tip = "Rank on their wishlist for this phase; off is off spec.",
                text = Cell("wish") },
            { key = "upg", label = "Upgrade", width = 80, tip = "Item level over what they wear in that slot.",
                text = Cell("upg") },
            { key = "bis", label = "BiS", width = 40, tip = "On their own best-in-slot list, the class list, or both.",
                text = Cell("bis") },
            { key = "skill", label = "Skill", width = 40, tip = "Parse percentile (officers' guild data).",
                text = Cell("skill") },
            { key = "att", label = "Att", width = 40, tip = "Nights present of nights (guild data), or raid nights in the last 28 days.",
                text = Cell("att") },
            { key = "last", label = "Last", width = 64, tip = "How long since their last item.", text = Cell("last") },
            { key = "ench", label = "Ench", width = 40, tip = "Missing enchants (officers' guild data).",
                text = Cell("ench") },
            { key = "flags", label = "Flags", width = 44, tip = "Infractions and notes (officers' guild data).",
                text = Cell("flags") },
            { key = "act", label = "Act", width = 52, tip = "Dungeons / other raids (officers' guild data).",
                text = Cell("act") },
            { key = "votes", label = "Votes", width = 40, justify = "RIGHT", text = function(r)
                return tostring(r.votes or 0), "text"
            end },
        },
        selected = function(r) return ui.row ~= nil and r.who == ui.row.who end,
        onClick = function(r) ui.row = r; Refresh() end,
        tooltip = function(tip, r)
            for i, line in ipairs(UILootCard.TipLines(r, ServerNow(), ui.facts)) do
                if i == 1 then tip:AddLine(line[1])
                elseif line[2] then tip:AddLine(line[1], 0.7, 0.7, 0.7, true)
                else tip:AddLine(line[1], 1, 1, 1, true) end
            end
        end,
        empty = "No answers yet.",
    })
    f.list:SetPoint("TOPLEFT", f, "TOPLEFT", PAD, -LIST_TOP)
end

local function Build()
    W = W or LibStub("LibICWidgets-1.0")
    local f = W.Panel(UIParent, { name = UILootCard.NAME, width = WIDTH, height = HEIGHT, strata = "HIGH",
        movable = true, art = "window", onMoved = SavePlace })
    Place(f)
    f:SetToplevel(true)
    f.close = W.Button(f, "Close", 60, 22, { kind = "flat", onClick = function() f:Hide() end })
    f.close:SetPoint("TOPRIGHT", f, "TOPRIGHT", -PAD, -8)
    f.next = Button(f, ">", 24, "The session's next item.", function() Step(1) end, "flat")
    f.next:SetPoint("RIGHT", f.close, "LEFT", -6, 0)
    f.prev = Button(f, "<", 24, "The session's previous item.", function() Step(-1) end, "flat")
    f.prev:SetPoint("RIGHT", f.next, "LEFT", -4, 0)
    f.secs = W.Label(f, "", { color = "textDim", justify = "RIGHT" })
    f.secs:SetPoint("RIGHT", f.prev, "LEFT", -8, 0)
    f.secs:SetWidth(110)
    f.item = W.Label(f, "", { font = "title" })
    f.item:SetPoint("TOPLEFT", f, "TOPLEFT", PAD, -12)
    f.item:SetWidth(388)
    f.where = W.Label(f, "", { color = "textDim", justify = "RIGHT" })
    f.where:SetPoint("RIGHT", f.secs, "LEFT", -8, 0)
    f.where:SetWidth(140)
    BuildList(f)
    f.vote = Button(f, "Vote", 70, "Your council vote for the row you picked. Voting again moves it.", function()
        if not ui.itemId then ns.Print("no council item to vote on.") return end
        if not ui.row then ns.Print("pick a row to vote for.") return end
        Say(LM.Vote(ui.itemId, ui.row.who))
    end, "accent")
    f.vote:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", PAD, 10)
    f.footer = W.Label(f, "", { font = "small", color = "textDim" })
    f.footer:SetPoint("LEFT", f.vote, "RIGHT", 8, 0)
    f.footer:SetWidth(WIDTH - 2 * PAD - 70 - 8)
    if type(UISpecialFrames) == "table" then table.insert(UISpecialFrames, UILootCard.NAME) end
    f:Hide()
    return f
end

local function SecondsText()
    local council = LM.Council()
    local left = council and ns.UILootPopup.SecondsLeft(council.closes, GameNow()) or 0
    if left > 0 then return left .. "s to answer", left end
    return "answers closed", 0
end

-- The seconds left, once a second while the card is shown and answers are open; the
-- council's own notification redraws everything when the time is up.
local function Tick()
    frame.icTick = (frame.icTick or 0) + 1
    local token = frame.icTick
    local function Step1()
        if frame.icTick ~= token or not frame:IsShown() then return end
        local text, left = SecondsText()
        frame.secs:SetText(text)
        if left > 0 then C_Timer.After(1, Step1) end
    end
    Step1()
end

Refresh = function()
    if not (frame and frame:IsShown()) then return end
    local list = SessionItems()
    local i = Shown(list)
    local c = i and list[i]
    local rows, facts = {}, {}
    if c then rows, facts = LM.CardRows(c.itemId) end
    ui.facts = facts or {}
    local now = ServerNow()
    for _, r in ipairs(rows) do r.icCells = UILootCard.Cells(r, now) end
    if ui.row then
        local still = nil
        for _, r in ipairs(rows) do if r.who == ui.row.who then still = r end end
        ui.row = still
    end
    if c then
        local item = LM.ItemFor(c.itemId)
        frame.item:SetText(ns.UILootPopup.ItemName(c.itemId, c.link) .. " (" .. ns.UILoot.SlotText(item) .. ")")
        local where = {}
        if #list > 1 then where[#where + 1] = format("%d of %d", i, #list) end
        if c.awarded then where[#where + 1] = "to " .. tostring(c.awarded) end
        frame.where:SetText(table.concat(where, ", "))
    else
        frame.item:SetText("No council session.")
        frame.where:SetText("")
    end
    frame.secs:SetText((SecondsText()))
    frame.prev:SetShown(#list > 1)
    frame.next:SetShown(#list > 1)
    frame.list:SetItems(rows)
    if ui.row and c and not c.awarded then frame.vote:SetTextRole(nil) else frame.vote:SetTextRole("textDisabled") end
    frame.footer:SetText(UILootCard.Footer(ui.facts.doc, now))
end

function UILootCard.Show(itemId)
    if IC_HEADLESS then return end
    if not (LM.Council() and LM.IsCouncil()) then return end
    frame = frame or Build()
    if itemId then ui.itemId, ui.row = itemId, nil end
    frame:Show()
    Refresh()
    Tick()
end

ns.AddCommand("card", "open the loot card (council members, during a council session)", function()
    if not (LM.Council() and LM.IsCouncil()) then
        ns.Print("the loot card is for council members while a council session is open.")
        return
    end
    UILootCard.Show()
end)

ns.OnReady("lootcard", function()
    if IC_HEADLESS then return end
    LM.Listen("card", function(kind)
        if kind ~= "council" and kind ~= "items" then return end
        local council = LM.Council()
        if not (council and LM.IsCouncil()) then
            if frame then frame:Hide() end      -- a new session this client is not on
            return
        end
        local list = SessionItems()
        if AllAwarded(list) then
            if frame then frame:Hide() end
            return
        end
        if kind == "council" and ui.opened ~= council.s then
            ui.opened = council.s
            ui.itemId, ui.row = nil, nil
            UILootCard.Show()
            return
        end
        Refresh()
    end)
end)

local addonName, ns = ...

--[[
UI_Loot: the Loot tab. Two views of the loot tables in Loot.lua:

    Tables   a raid, its bosses (then Trash and Unassigned) on the left with a drop count,
             the chosen boss's drops on the right: quality-coloured name, slot and type, item
             level, drop chance when known and status; the stats are in the hover tooltip.
             "Usable by me" leaves out what this character's class cannot use
    Tier     a slot, then one row per class and role: the set's raid piece, the boss that
             drops it once seen, and its crafted version
    Wishlist this character's ranked wanted items for the current phase: move, remove, mark
             offspec, add a note (Wishlist.lua keeps the list; /mfd wish adds an item)
    History  who got what in raids (LootHistory.lua), newest first, narrowed by a text filter
             that matches the date, the raid, the item or the winner; at the right, the lowest
             item quality saved from now on ("Keep"), the Settings tab's own setting

    UILoot.Build(page)      builds the page into page, once
    UILoot.Refresh()        re-reads the data and redraws the lists
    UILoot.ItemText(id, item)   -> name, colour role: the pure half of a row's label
    UILoot.QualityName(id, item, theme)
                                -> the name in the theme's item-quality colour (uncommon and
                                   up), role; theme defaults to the current one
    UILoot.SlotText(item)       -> "Chest, cloth", the pure half of the slot column
    UILoot.ChanceText(chance)   -> "14.29%", or "" when no chance is known
    UILoot.SourceText(src)      -> the hover tooltip's words for a drop's source tag
    UILoot.DetailLines(item)    -> the hover lines under the name: binding, stats
    UILoot.STATUS               status -> { label, colour role }
    UILoot.HowText(award)       -> "BIS 87", "lockbox 3 of 25", "council (BIS, 2 votes, prio 1)"...
                                   "looted" for a loot line nobody awarded
    UILoot.WishRows(list, items, bossOf)
                                -> { { rank, itemId, item, slot, boss, offspec, note } } in rank
                                   order; boss is "" when no boss is known
    UILoot.WishAdd(itemId)      -> ok, text: adds to this character's current-phase list
    UILoot.HistoryRows(history, items, filter, dateText, ageText, infoOf)
                                -> { { at, when, exact, raid, itemId, item, winner, how } } newest
                                   first, and how many the filter left out; `when` is the age
                                   (ageText), `exact` the date (dateText), both searched.
                                   infoOf(itemId) -> an item for one `items` has no name for
    UILoot.KeepTip(tip)         the "Keep history for" tooltip, here and on the Settings tab

Frames are made only inside Build, never at file scope, and the ready hook returns early
on IC_HEADLESS. Nothing here asks the client for item data except the hover tooltip.

Layout (y offsets from the page's top, in pixels):
    8    toolbar: view, then the raid and "Usable by me" and, at the right, "Wish"
         (Tables), the slot (Tier), Up, Down, Remove, Offspec, Note and the phase name at
         the right (Wishlist), or Find and, at the right, Keep (History)
    40   Tables: boss list (BOSS_W wide) and item list side by side; Tier, Wishlist and
         History: one list, each to the page's bottom
]]

ns.UILoot = ns.UILoot or {}
local UILoot = ns.UILoot

local W = LibStub("LibICWidgets-1.0")
local Theme = LibStub("LibICTheme-1.0")
local Restrict = LibStub("LibICRestrict-1.0")
local Loot = ns.Loot

local PAD = 0           -- px: the window already leaves a margin round every page
local TOP_BAR = 8       -- px, the toolbar row
local TOP_LISTS = 40    -- px, where the lists start
local BOSS_W = 200      -- px, the boss list
local GAP = 8           -- px between the two lists
local WISH_PHASE_W = 90   -- px, the phase name at the toolbar's right
local FALLBACK_W, FALLBACK_H = 704, 454   -- px, a page with no size yet

local QUALITY_TEXT = { [0] = "Poor", [1] = "Common", [2] = "Uncommon", [3] = "Rare", [4] = "Epic", [5] = "Legendary" }
-- The theme's item-quality text roles (LibICTheme MINOR 3), drawn as an inline colour code
-- because a cell has one colour role and the name keeps its own for removed rows. The owner
-- asked for quality-coloured names (2026-12-13), so an uncommon name is green beside the
-- Status column's green "seen"; CODING_STANDARDS.md records that exception. Poor and common
-- items keep the theme's dim and plain text. An older ICKit without the roles: plain names.
local QUALITY_ROLE = { [2] = "qualityUncommon", [3] = "qualityRare", [4] = "qualityEpic", [5] = "qualityLegendary" }

UILoot.STATUS = {
    seen = { "seen", "good" },
    likely = { "likely", "warn" },
    listed = { "listed", "textDim" },
    removed = { "removed", "bad" },
}

local SOURCE_TEXT = {
    ["datamine-70888"] = "the Forever client's data (build 70888)",
    capture = "seen in a loot window in game",
    logs = "Logs Forever's gear check",
    ["datamine-art"] = "the Forever client's data: the item uses this raid's art",
    ["datamine-1209"] = "Wowhead and the Forever client's item cache (2026-12-09)",
    ["wowhead-1211"] = "Wowhead's Forever tooltips: dropped by this boss (2026-12-11)",
    ["wowhead-1213"] = "Wowhead's Forever tooltips: dropped by this boss (2026-12-13)",
    ["wowhead-1220"] = "Wowhead's Forever tooltips: dropped by this boss (2026-12-20)",
    manual = "added by hand on logsforever.com",
}

local SLOT_TEXT = {
    head = "Head", neck = "Neck", shoulder = "Shoulder", back = "Back", chest = "Chest", wrist = "Wrist",
    hands = "Hands", waist = "Waist", legs = "Legs", feet = "Feet", finger = "Finger", trinket = "Trinket",
    ["1h"] = "One-hand", ["2h"] = "Two-hand", mainhand = "Main hand", offhand = "Off hand", shield = "Shield",
    holdable = "Held in off-hand", ranged = "Ranged", thrown = "Thrown", relic = "Relic", bag = "Bag",
    recipe = "Recipe", quest = "Quest item", token = "Tier token", shirt = "Shirt", tabard = "Tabard", other = "Other",
}

local TIER_SLOTS = {
    { "head", "Head" }, { "shoulder", "Shoulder" },
    { "chest", "Chest" }, { "hands", "Hands" },
    { "legs", "Legs" }, { "feet", "Feet" },
}

local CLASS_TEXT = {
    WARRIOR = "Warrior", PALADIN = "Paladin", HUNTER = "Hunter", ROGUE = "Rogue", PRIEST = "Priest",
    SHAMAN = "Shaman", MAGE = "Mage", WARLOCK = "Warlock", DRUID = "Druid",
}

--------------------------------------------------------------------------------
-- Pure halves
--------------------------------------------------------------------------------

function UILoot.ItemText(id, item)
    item = item or {}
    if item.n then
        local text = item.n
        if item.v == "hidden" then text = text .. " (not shown on Forever yet)" end
        return text, item.q == 0 and "textDim" or "text"
    end
    return "Hidden item " .. tostring(id), "textDim"
end

function UILoot.QualityName(id, item, theme)
    local text, role = UILoot.ItemText(id, item)
    theme = theme or Theme.Current()
    local color = item and item.n and theme and theme.colors[QUALITY_ROLE[item.q] or ""]
    if color then return Theme.Hex(color) .. text .. "|r", role end
    return text, role
end

function UILoot.SourceText(src)
    return SOURCE_TEXT[src] or tostring(src)
end

function UILoot.ChanceText(chance)
    if type(chance) ~= "number" then return "" end
    return string.format("%.2f", chance):gsub("%.?0+$", "") .. "%"
end

function UILoot.DetailLines(item)
    item = item or {}
    local out = {}
    if item.bop then out[#out + 1] = "Binds when picked up" end
    for _, line in ipairs(item.stats or {}) do out[#out + 1] = line end
    return out
end

function UILoot.SlotText(item)
    item = item or {}
    local slot = item.s and (SLOT_TEXT[item.s] or item.s) or "Unknown"
    if item.t then return slot .. ", " .. item.t end
    return slot
end

local function PrioText(a)
    local place = a.prio and a.prio.place
    if type(place) ~= "number" then return nil end
    return string.format("prio %d%s", place, place >= 4 and "+" or "")
end

function UILoot.HowText(a)
    local prio = PrioText(a)
    if a.how == "council" and a.council then
        local votes = a.council.votes or 0
        return string.format("council (%s, %d %s%s)", a.council.answer or "?", votes, votes == 1 and "vote" or "votes",
            prio and ", " .. prio or "")
    end
    local text
    if a.how == "roll" and a.roll then text = string.format("%s %d", a.roll.type or "?", a.roll.value or 0)
    elseif a.how == "lockbox" and a.lockbox then
        text = string.format("lockbox %d of %d", a.lockbox.roll or 0, a.lockbox.of or 0)
    elseif a.how == "enchanter" then text = "to the enchanter"
    elseif a.how == "direct" then text = "given"
    else text = a.how or "looted" end
    return prio and (text .. " (" .. prio .. ")") or text
end

function UILoot.WishRows(list, items, bossOf)
    local out = {}
    local extras = (list or {}).extras or {}
    for i, id in ipairs((list or {}).items or {}) do
        local item = (items or {})[id]
        local extra = extras[id] or {}
        out[i] = { rank = i, itemId = id, item = item, slot = UILoot.SlotText(item),
            boss = bossOf and bossOf(id) or "", offspec = extra.offspec == true, note = extra.note or "" }
    end
    return out
end

-- The item to draw a row with: the bundled one when it has a name, else the name and quality
-- the row itself kept, else what infoOf finds.
local function RowItem(items, entry, infoOf)
    local item = (items or {})[entry.itemId]
    if item and item.n then return item end
    if entry.n then
        return { n = entry.n, q = entry.q or (item and item.q), il = item and item.il, s = item and item.s,
            t = item and item.t, stats = item and item.stats, bop = item and item.bop }
    end
    return infoOf and infoOf(entry.itemId) or item
end

function UILoot.HistoryRows(history, items, filter, dateText, ageText, infoOf)
    dateText = dateText or function(at) return tostring(at) end
    ageText = ageText or dateText
    local needle = type(filter) == "string" and filter:lower():match("^%s*(.-)%s*$") or ""
    local out, hidden = {}, 0
    local function Add(night, entry, winner)
        local item = RowItem(items, entry, infoOf)
        local row = { at = entry.at, when = ageText(entry.at), exact = dateText(entry.at),
            raid = night.instanceName or tostring(night.instanceId), itemId = entry.itemId, item = item,
            winner = winner or "?", how = UILoot.HowText(entry), undone = entry.undone ~= nil, order = #out }
        -- An undone award stays in the list (the audit trail), marked.
        if row.undone then row.how = "undone (" .. row.how .. ")" end
        if needle ~= "" then
            local hay = table.concat({ row.when, row.exact, row.raid, (UILoot.ItemText(entry.itemId, item)),
                row.winner }, " "):lower()
            if not hay:find(needle, 1, true) then
                hidden = hidden + 1
                return
            end
        end
        out[#out + 1] = row
    end
    for _, n in ipairs((history or {}).nights or {}) do
        for _, a in ipairs(n.awards or {}) do Add(n, a, a.winner and a.winner.name) end
        for _, r in ipairs(n.received or {}) do
            -- A loot line an award covers is that award's row.
            if not r.passed then Add(n, r, r.name) end
        end
    end
    -- Two rows of the same second keep one order from redraw to redraw.
    table.sort(out, function(x, y)
        if x.at ~= y.at then return x.at > y.at end
        return x.order > y.order
    end)
    return out, hidden
end

--------------------------------------------------------------------------------
-- The page
--------------------------------------------------------------------------------

local page
local controls = {}
-- The picks. view, instance, mine and slot are kept per character (ns.cdb.loot) once the
-- saved tables are in hand; boss is not, since a boss key only means something in its
-- instance.
local state = { view = "tables", instance = nil, boss = 1, mine = true, slot = "chest", find = "" }
-- state.pick is the drop selected on Tables and state.wish the item selected on the
-- Wishlist; neither is saved.
local VIEWS = { tables = true, tier = true, wishlist = true, history = true }
local NO_PHASE = { id = 0, name = "No phase yet" }

local function Load()
    local saved = ns.cdb and ns.cdb.loot
    if type(saved) ~= "table" then return end
    if VIEWS[saved.view] then state.view = saved.view end
    if type(saved.instance) == "number" then state.instance = saved.instance end
    if type(saved.mine) == "boolean" then state.mine = saved.mine end
    for _, c in ipairs(TIER_SLOTS) do
        if c[1] == saved.slot then state.slot = saved.slot end
    end
    if type(saved.find) == "string" then state.find = saved.find end
end

local function Save()
    local saved = ns.cdb and ns.cdb.loot
    if type(saved) ~= "table" then return end
    saved.view, saved.instance, saved.mine, saved.slot = state.view, state.instance, state.mine, state.slot
    saved.find = state.find
end

local function PlayerClass()
    local ok, _, classFile = pcall(UnitClass, "player")
    if ok and type(classFile) == "string" then return classFile end
end

-- The item's own lines from the bundled data. The client's item tooltip is not used: it
-- is not yet confirmed on this client, and an item it has not cached draws empty.
local function ItemTooltip(tip, id, item, extra)
    item = item or {}
    -- The game's tooltip is dark whatever the theme: the dark default's quality colours.
    tip:AddLine((UILoot.QualityName(id, item, Theme.Get(Theme.DEFAULT))))
    local detail = UILoot.SlotText(item)
    if item.q and QUALITY_TEXT[item.q] then detail = QUALITY_TEXT[item.q] .. " " .. detail:lower() end
    if item.il then detail = detail .. ", item level " .. item.il end
    tip:AddLine(detail, 1, 1, 1)
    for _, line in ipairs(UILoot.DetailLines(item)) do
        local isSpell = line:find("^Equip:") or line:find("^Use:") or line:find("^Chance on hit:")
        if isSpell then tip:AddLine(line, 0.12, 1, 0, true) else tip:AddLine(line, 1, 1, 1, true) end
    end
    tip:AddLine("Item " .. tostring(id), 0.6, 0.6, 0.6)
    if item.v == "hidden" then tip:AddLine("The server has not shown this item yet.", 0.6, 0.6, 0.6, true) end
    for _, line in ipairs(extra or {}) do tip:AddLine(line, 0.7, 0.7, 0.7, true) end
    tip:Show()
end

local function InstanceChoices()
    local out = {}
    for _, inst in ipairs(Loot.Instances()) do
        out[#out + 1] = { inst.id, inst.name }
    end
    return out
end

local function RefreshTables()
    local bosses = Loot.Bosses(state.instance)
    if not bosses[state.boss] then state.boss = 1 end
    controls.bosses:SetItems(bosses)
    local rows, hidden = Loot.ForBoss(state.instance, state.boss, state.mine and PlayerClass() or nil)
    controls.items:SetItems(rows)
    controls.wish:SetTextRole((not state.pick) and "textDim" or false)
    controls.mineLabel:SetText(hidden > 0 and string.format("Usable by me (%d hidden)", hidden) or "Usable by me")
end

local function TierItemText(id)
    if not id then return "raid only", "textDim" end
    return UILoot.QualityName(id, ns.LootData.items[id])
end

local function RefreshTier()
    controls.tier:SetItems(Loot.TierGrid(state.slot))
end

local function DateText(at)
    local ok, text = pcall(date, "%b %d %H:%M", at)
    return ok and text or tostring(at)
end

local HISTORY_EMPTY = "No raid loot saved yet. It fills in as your raid loots."

local clientItems = {}      -- [itemId] = what the client said of an item the bundled data has no name for

-- Nil until the client has the item cached; asked again on the next redraw.
local function ClientItem(itemId)
    if clientItems[itemId] then return clientItems[itemId] end
    if not (C_Item and C_Item.GetItemInfo) then return nil end
    local ok, name, _, quality = pcall(C_Item.GetItemInfo, itemId)
    if not ok then return nil end
    name, quality = Restrict.Readable(name), Restrict.Readable(quality)
    if type(name) ~= "string" or name == "" then return nil end
    local item = ns.LootMaster.ItemFor(itemId)      -- a fresh table: slot and type filled in
    item.n, item.q = name, item.q or (type(quality) == "number" and quality or nil)
    item.v = nil        -- it dropped and the client names it: no "not shown on Forever yet"
    clientItems[itemId] = item
    return item
end

local function KeepLevel()
    local loot = ns.db and ns.db.settings and ns.db.settings.loot
    return ns.LootHistory.Level(loot and loot.historyQuality)
end

local function RefreshHistory()
    local history = ns.db and ns.db.lootHistory
    local now = GetServerTime and GetServerTime() or time()
    local age = function(at) return ns.UIRoster.AgeText(at, now) end
    local rows, hidden = UILoot.HistoryRows(history, ns.LootData.items, state.find, DateText, age, ClientItem)
    controls.history:SetItems(rows)
    controls.keep:SetValue(KeepLevel())
    -- An empty list under a filter must read as the filter, not as lost history.
    local empty = HISTORY_EMPTY
    if hidden > 0 then
        empty = string.format('Nothing matches "%s" (%d hidden). Escape in the Find box clears it.', state.find, hidden)
    end
    controls.history.emptyLabel:SetText(empty)
    controls.findLabel:SetText(hidden > 0 and #rows > 0 and string.format("Find (%d hidden):", hidden) or "Find:")
end

-- The phase the lists are kept under: the player's guild phase from GuildData.
local function CurrentPhase()
    local gd = ns.GuildData
    local phase = gd and gd.Phase and gd.Phase()
    if type(phase) == "table" and type(phase.id) == "number" then
        return { id = phase.id, name = type(phase.name) == "string" and phase.name or NO_PHASE.name }
    end
    return NO_PHASE
end

local function PlayerGuid()
    local ok, guid = pcall(UnitGUID, "player")
    if ok and type(guid) == "string" then return guid end
end

local function WishNow()
    return GetServerTime and GetServerTime() or time()
end

-- This character's list for the current phase, after a phase the site has just named takes
-- over a list kept under "no phase yet". list is nil when there is no store or GUID.
local function WishList()
    local phase = CurrentPhase()
    local store, guid = ns.db and ns.db.wishlists, PlayerGuid()
    if not store or not guid then return nil, phase end
    ns.GuildData.SyncWishlist(store, guid, WishNow())
    return ns.Wishlist.Get(store, guid, phase.id), phase, store, guid
end

local WHY = { ["already on it"] = "it is already on your wishlist", full = "your wishlist is full",
    ["not an item"] = "that is not an item", ["not on it"] = "it is not on your wishlist" }

local REMOVED_TEXT = "the server removed that item; it does not drop"

local function IsRemoved(itemId)
    local data = ns.LootData or {}
    local function Scan(rows)
        for _, row in ipairs(rows or {}) do
            for _, it in ipairs(row.items or row) do
                if type(it) == "table" and it[1] == itemId and it.st == "removed" then return true end
            end
        end
    end
    for _, rows in pairs(data.drops or {}) do if Scan(rows) then return true end end
    for _, bucket in ipairs(data.shared or {}) do
        for _, it in ipairs(bucket.items or {}) do
            if it[1] == itemId and it.st == "removed" then return true end
        end
    end
    return false
end

-- A name for messages: the bundled data, else the client's, else "item N".
local function ItemName(itemId)
    local item = ns.LootData and ns.LootData.items and ns.LootData.items[itemId]
    if item and item.n then return item.n end
    if C_Item and C_Item.GetItemInfo then
        local ok, name = pcall(C_Item.GetItemInfo, itemId)
        if ok and type(name) == "string" and name ~= "" then return name end
    end
    return "item " .. tostring(itemId)
end

function UILoot.WishAdd(itemId)
    local _, phase, store, guid = WishList()
    if not store then return false, "your wishlist is not ready yet" end
    if IsRemoved(itemId) then return false, REMOVED_TEXT end
    local ok, why = ns.Wishlist.Add(store, guid, phase.id, itemId, WishNow())
    if not ok then return false, WHY[why] or tostring(why) end
    local rank = ns.Wishlist.Rank(ns.Wishlist.Get(store, guid, phase.id), itemId)
    if state.view == "wishlist" then UILoot.Refresh() end
    return true, string.format("%s added at rank %d (%s)", ItemName(itemId), rank, phase.name)
end

local WISH_EMPTY = "No items yet. Shift-click an item into /mfd wish, or press Wish on the Tables view."

local function RefreshWishlist()
    local list, phase = WishList()
    controls.wishlist.emptyLabel:SetText(list and WISH_EMPTY or "Your wishlist is not ready yet.")
    local rows = UILoot.WishRows(list, ns.LootData.items, Loot.BossOfItem)
    controls.wishlist:SetItems(rows)
    controls.phase:SetText(phase.name)
    local sel
    for _, r in ipairs(rows) do if r.itemId == state.wish then sel = r end end
    if not sel then state.wish = nil end
    local role = (not sel) and "textDim" or false
    for _, key in ipairs({ "wishUp", "wishDown", "wishRemove", "wishOff" }) do controls[key]:SetTextRole(role) end
    controls.wishOff:SetLabel(not sel and "Offspec" or sel.offspec and "Offspec: on" or "Offspec: off")
    -- Typing into the note is not overwritten by a redraw.
    if not controls.wishNote:HasFocus() then controls.wishNote:SetText(sel and sel.note or "") end
end

-- One change to the selected item, then the redraw.
local function WishAct(change)
    local _, phase, store, guid = WishList()
    if not store or not state.wish then return end
    change(store, guid, phase.id, state.wish, WishNow())
    UILoot.Refresh()
end

-- The note goes to the item that was selected when the box took focus, never to a row
-- clicked since.
local function WishSetNote(text)
    local id = controls.noteItem
    local list, phase, store, guid = WishList()
    if not store or not id then return end
    local extra = ns.Wishlist.Extra(list, id) or {}
    -- A note unchanged is not a change: no new updatedAt.
    if (extra.note or "") == (text or "") then return end
    ns.Wishlist.SetItem(store, guid, phase.id, id, { offspec = extra.offspec == true, note = text }, WishNow())
    UILoot.Refresh()
end

local function ShowView()
    local tables, tier, history = state.view == "tables", state.view == "tier", state.view == "history"
    local wishlist = state.view == "wishlist"
    for _, key in ipairs({ "wishUp", "wishDown", "wishRemove", "wishOff", "wishNoteLabel", "wishNote", "phase",
        "wishlist" }) do
        controls[key]:SetShown(wishlist)
    end
    controls.wish:SetShown(tables)
    controls.instance:SetShown(tables)
    controls.mineBox:SetShown(tables)
    controls.mineLabel:SetShown(tables)
    controls.bosses:SetShown(tables)
    controls.items:SetShown(tables)
    controls.slot:SetShown(tier)
    controls.slotLabel:SetShown(tier)
    controls.tier:SetShown(tier)
    controls.findLabel:SetShown(history)
    controls.find:SetShown(history)
    controls.keepLabel:SetShown(history)
    controls.keep:SetShown(history)
    controls.history:SetShown(history)
end

function UILoot.Refresh()
    if not page then return end
    Save()
    ShowView()
    if state.view == "tables" then
        RefreshTables()
    elseif state.view == "tier" then
        RefreshTier()
    elseif state.view == "wishlist" then
        RefreshWishlist()
    else
        RefreshHistory()
    end
end

local function Fit(width, height)
    local listH = math.max(60, height - TOP_LISTS - PAD)
    controls.bosses:Resize(BOSS_W, listH)
    controls.items:Resize(math.max(200, width - 2 * PAD - BOSS_W - GAP), listH)
    controls.tier:Resize(width - 2 * PAD, listH)
    controls.history:Resize(width - 2 * PAD, listH)
    controls.wishlist:Resize(width - 2 * PAD, listH)
end

function UILoot.KeepTip(tip)
    tip:AddLine("Keep history for")
    tip:AddLine("The lowest item quality saved from now on, in raids only. An item whose quality the "
        .. "game does not say is saved too.", 1, 1, 1, true)
    tip:AddLine("Changing it never removes loot already in the history, and hides none of it.", 1, 1, 1, true)
end

-- The setting behind "Keep history for", from this tab or the Settings tab.
function UILoot.SetKeep(level)
    local settings = ns.db and ns.db.settings
    if not settings then return end
    if type(settings.loot) ~= "table" then settings.loot = {} end
    settings.loot.historyQuality = ns.LootHistory.Level(level)
    UILoot.Refresh()
end

local function BuildToolbar()
    controls.view = W.Choice(page, 100, 22, {
        choices = { { "tables", "Tables" }, { "tier", "Tier" },
            { "wishlist", "Wishlist" }, { "history", "History" } },
        value = state.view,
        onChange = function(v) state.view = v; UILoot.Refresh() end,
    })
    controls.view:SetPoint("TOPLEFT", page, "TOPLEFT", PAD, -TOP_BAR)

    local choices = InstanceChoices()
    -- A saved instance the data no longer lists falls back to the first one.
    local known = false
    for _, c in ipairs(choices) do if c[1] == state.instance then known = true end end
    if not known then state.instance = choices[1] and choices[1][1] end
    controls.instance = W.Choice(page, 240, 22, {
        choices = choices, value = state.instance,
        onChange = function(v) state.instance = v; state.boss = 1; state.pick = nil; UILoot.Refresh() end,
    })
    controls.instance:SetPoint("LEFT", controls.view, "RIGHT", GAP, 0)

    controls.mineBox = W.CheckBox(page, { checked = state.mine,
        onClick = function(checked) state.mine = checked; state.pick = nil; UILoot.Refresh() end })
    controls.mineBox:SetPoint("LEFT", controls.instance, "RIGHT", 12, 0)
    controls.mineLabel = W.Label(page, "Usable by me")
    controls.mineLabel:SetPoint("LEFT", controls.mineBox, "RIGHT", 4, 0)
    W.Tooltip(controls.mineBox, function(tip)
        tip:AddLine("Usable by me")
        tip:AddLine("Leaves out what your class can't use. Items whose type the server hides stay in.", 1, 1, 1, true)
    end)

    -- At the page's right edge, so the instance label's "(N hidden)" can never push it.
    controls.wish = W.Button(page, "Wish", 60, 22)
    controls.wish:SetPoint("TOPRIGHT", page, "TOPRIGHT", -PAD, -TOP_BAR)
    controls.wish:SetScript("OnClick", function()
        if not state.pick then ns.Print("pick a drop first.") return end
        local ok, text = UILoot.WishAdd(state.pick)
        ns.Print(ok and text or ("not added: " .. text .. "."))
    end)
    W.Tooltip(controls.wish, function(tip)
        tip:AddLine("Wish")
        tip:AddLine("Adds the selected drop to your wishlist for this phase. The Wishlist view ranks it.", 1, 1, 1, true)
    end)

    -- Wishlist toolbar, widths in px: view 100, Up 40, Down 52, Remove 64, Offspec 96, the
    -- "Note:" label (about 30) and the note box 120, with 8 px gaps: it ends near 550 px from
    -- the left. The phase name is 90 px at the right edge; on the 664 px minimum page it
    -- starts at 566, leaving a gap of about 16.
    controls.wishUp = W.Button(page, "Up", 40, 22)
    controls.wishUp:SetPoint("LEFT", controls.view, "RIGHT", GAP, 0)
    controls.wishUp:SetScript("OnClick", function()
        WishAct(function(store, guid, phaseId, id, now) ns.Wishlist.Move(store, guid, phaseId, id, -1, now) end)
    end)
    controls.wishDown = W.Button(page, "Down", 52, 22)
    controls.wishDown:SetPoint("LEFT", controls.wishUp, "RIGHT", 4, 0)
    controls.wishDown:SetScript("OnClick", function()
        WishAct(function(store, guid, phaseId, id, now) ns.Wishlist.Move(store, guid, phaseId, id, 1, now) end)
    end)
    controls.wishRemove = W.Button(page, "Remove", 64, 22)
    controls.wishRemove:SetPoint("LEFT", controls.wishDown, "RIGHT", 4, 0)
    controls.wishRemove:SetScript("OnClick", function()
        WishAct(function(store, guid, phaseId, id, now) ns.Wishlist.Remove(store, guid, phaseId, id, now) end)
    end)
    controls.wishOff = W.Button(page, "Offspec: off", 96, 22)
    controls.wishOff:SetPoint("LEFT", controls.wishRemove, "RIGHT", 4, 0)
    controls.wishOff:SetScript("OnClick", function()
        local list, phase, store, guid = WishList()
        if not store or not state.wish then return end
        local extra = ns.Wishlist.Extra(list, state.wish) or {}
        ns.Wishlist.SetItem(store, guid, phase.id, state.wish,
            { offspec = not extra.offspec, note = extra.note }, WishNow())
        UILoot.Refresh()
    end)
    W.Tooltip(controls.wishOff, function(tip)
        tip:AddLine("Offspec")
        tip:AddLine("Marks the selected item as wanted for an offspec. The Off column shows it.", 1, 1, 1, true)
    end)
    controls.wishNoteLabel = W.Label(page, "Note:")
    controls.wishNoteLabel:SetPoint("LEFT", controls.wishOff, "RIGHT", 8, 0)
    controls.wishNote = W.EditBox(page, 120, 22, {
        maxBytes = ns.Wishlist.NOTE_MAX * 4,   -- the model cuts at NOTE_MAX characters, not bytes
         placeholder = "note for the selected item",
        onEnter = function(text, box)
            if not state.wish then ns.Print("pick an item first.") end
            box:ClearFocus(); WishSetNote(text)
        end,
        onFocusLost = function(box) WishSetNote(box:GetText() or "") end,
    })
    controls.wishNote:HookScript("OnEditFocusGained", function() controls.noteItem = state.wish end)
    -- The library's Escape clears focus first, which would save; this one cancels first.
    controls.wishNote:SetScript("OnEscapePressed", function(box)
        controls.noteItem = nil
        box:ClearFocus()
        UILoot.Refresh()
    end)
    controls.wishNote:SetPoint("LEFT", controls.wishNoteLabel, "RIGHT", 4, 0)
    controls.phase = W.Label(page, NO_PHASE.name, { justify = "RIGHT", color = "textDim" })
    controls.phase:SetPoint("TOPRIGHT", page, "TOPRIGHT", -PAD, -TOP_BAR - 4)
    controls.phase:SetWidth(WISH_PHASE_W)

    controls.slotLabel = W.Label(page, "Slot:")
    controls.slotLabel:SetPoint("LEFT", controls.view, "RIGHT", 12, 0)
    controls.slot = W.Choice(page, 120, 22, {
        choices = TIER_SLOTS, value = state.slot,
        onChange = function(v) state.slot = v; UILoot.Refresh() end,
    })
    controls.slot:SetPoint("LEFT", controls.slotLabel, "RIGHT", 6, 0)

    controls.findLabel = W.Label(page, "Find:")
    controls.findLabel:SetPoint("LEFT", controls.view, "RIGHT", 12, 0)
    -- History toolbar, widths in px: view 100, the Find label (about 115 with a four-digit
    -- "hidden" count) and its box 200: it ends near 435. Keep is 156 at the right edge and its
    -- label about 34: on the 664 px minimum page they start at about 468.
    controls.find = W.EditBox(page, 200, 22, {
        maxBytes = 60, placeholder = "date, raid, item or player",
        onEnter = function(text, box) state.find = text or ""; box:ClearFocus(); UILoot.Refresh() end,
        onEscape = function(box) box:SetText(""); state.find = ""; UILoot.Refresh() end,
    })
    controls.find:SetPoint("LEFT", controls.findLabel, "RIGHT", 6, 0)
    controls.find:SetText(state.find or "")

    controls.keep = W.Choice(page, 156, 22, {
        choices = ns.LootHistory.LEVELS, value = KeepLevel(), onChange = UILoot.SetKeep,
    })
    controls.keep:SetPoint("TOPRIGHT", page, "TOPRIGHT", -PAD, -TOP_BAR)
    W.Tooltip(controls.keep, UILoot.KeepTip)
    controls.keepLabel = W.Label(page, "Keep:")
    controls.keepLabel:SetPoint("RIGHT", controls.keep, "LEFT", -6, 0)
end

local function BuildLists(width, height)
    local listH = math.max(60, height - TOP_LISTS - PAD)
    controls.bosses = W.List(page, BOSS_W, listH, {
        columns = {
            { key = "name", label = "Boss", text = function(b)
                return b.name, b.kind == "boss" and "text" or "textDim"
            end },
            { key = "count", label = "Drops", width = 46, justify = "RIGHT",
                tip = "How many drops are listed. Unassigned includes the shared raid bucket.",
                text = function(b) return tostring(b.count or 0), "textDim" end },
        },
        selected = function(b) return b.key == state.boss end,
        onClick = function(b) state.boss = b.key; state.pick = nil; RefreshTables() end,
        empty = "No bosses listed.",
    })
    controls.bosses:SetPoint("TOPLEFT", page, "TOPLEFT", PAD, -TOP_LISTS)

    controls.items = W.List(page, math.max(200, width - 2 * PAD - BOSS_W - GAP), listH, {
        columns = {
            { key = "name", label = "Item", text = function(r)
                if r.st == "removed" then return (UILoot.ItemText(r.id, r.item)), "textDisabled" end
                return UILoot.QualityName(r.id, r.item)
            end },
            { key = "slot", label = "Slot", width = 116, text = function(r) return UILoot.SlotText(r.item), "textDim" end },
            { key = "il", label = "iLvl", width = 36, justify = "RIGHT",
                text = function(r) return r.item.il and tostring(r.item.il) or "", "textDim" end },
            { key = "chance", label = "Drop", width = 52, justify = "RIGHT",
                tip = "Wowhead's drop chance for this boss, where it has a sample. Blank: not known.",
                text = function(r) return UILoot.ChanceText(r.chance), "textDim" end },
            { key = "st", label = "Status", width = 62, tip = "seen: dropped on Forever (Wowhead's tooltips, or a loot window). "
                .. "likely: pointed to (Logs Forever's gear check, Wowhead's guide, or the raid's art), not seen. "
                .. "listed: from the data, not seen yet. removed: deleted by the server; never drops.",
                text = function(r)
                    local s = UILoot.STATUS[r.st] or { r.st or "?", "textDim" }
                    return s[1], s[2]
                end },
        },
        selected = function(r) return r.id == state.pick end,
        onClick = function(r)
            state.pick, state.pickStatus = r.id, r.st
            controls.wish:SetTextRole(false)
            controls.items:Refresh()
        end,
        tooltip = function(tip, r)
            local extra = { "Source: " .. UILoot.SourceText(r.src) }
            if r.chance then extra[#extra + 1] = "Drop chance: " .. UILoot.ChanceText(r.chance) end
            if r.usable == nil and state.mine then extra[#extra + 1] = "Type unknown: kept in." end
            if r.cf then extra[#extra + 1] = "Sources disagree: " .. r.cf end
            if r.note then extra[#extra + 1] = r.note end
            if r.st == "removed" then extra[#extra + 1] = "Removed by a server hotfix: it does not drop." end
            ItemTooltip(tip, r.id, r.item, extra)
        end,
        empty = "Nothing listed for this boss yet. Drops fill in as they are seen.",
    })
    controls.items:SetPoint("TOPLEFT", controls.bosses, "TOPRIGHT", GAP, 0)

    controls.tier = W.List(page, width - 2 * PAD, listH, {
        columns = {
            { key = "class", label = "Class", width = 70, text = function(r) return CLASS_TEXT[r.class] or r.class end },
            { key = "role", label = "Role", width = 110, text = function(r) return r.role, "textDim" end },
            { key = "setName", label = "Set" },
            { key = "raidItem", label = "Raid piece", width = 150, text = function(r) return TierItemText(r.raidItem) end },
            { key = "boss", label = "Drops from", width = 120, text = function(r)
                if r.boss then return r.boss end
                return "not seen yet", "textDim"
            end },
            { key = "craftedItem", label = "Crafted", width = 130, text = function(r) return TierItemText(r.craftedItem) end },
        },
        tooltip = function(tip, r)
            if r.raidItem then
                ItemTooltip(tip, r.raidItem, ns.LootData.items[r.raidItem],
                    { r.setName .. ", " .. (CLASS_TEXT[r.class] or r.class) .. " " .. r.role,
                      r.craftedItem and "A crafted version exists." or "Raid only: no crafted version." })
            end
        end,
        empty = "No tier sets in the data.",
    })
    controls.tier:SetPoint("TOPLEFT", page, "TOPLEFT", PAD, -TOP_LISTS)

    controls.wishlist = W.List(page, width - 2 * PAD, listH, {
        columns = {
            { key = "rank", label = "Rank", width = 40, justify = "RIGHT", text = function(r) return tostring(r.rank) end },
            { key = "item", label = "Item", text = function(r) return UILoot.QualityName(r.itemId, r.item) end },
            { key = "off", label = "Off", width = 36, tip = "off: wanted for an offspec.",
                text = function(r) return r.offspec and "off" or "", "warn" end },
            { key = "slot", label = "Slot", width = 110, text = function(r) return r.slot, "textDim" end },
            { key = "boss", label = "Boss", width = 130, text = function(r) return r.boss, "textDim" end },
            { key = "note", label = "Note", width = 120, text = function(r) return r.note, "textDim" end },
        },
        selected = function(r) return r.itemId == state.wish end,
        onClick = function(r)
            controls.wishNote:ClearFocus()   -- saves to the item it was opened on
            state.wish = r.itemId
            UILoot.Refresh()
        end,
        tooltip = function(tip, r)
            local extra = { "Rank " .. r.rank .. (r.offspec and ", offspec" or "") }
            if r.boss ~= "" then extra[#extra + 1] = "Drops from " .. r.boss end
            if r.note ~= "" then extra[#extra + 1] = "Note: " .. r.note end
            ItemTooltip(tip, r.itemId, r.item, extra)
        end,
        empty = WISH_EMPTY,
    })
    controls.wishlist:SetPoint("TOPLEFT", page, "TOPLEFT", PAD, -TOP_LISTS)

    controls.history = W.List(page, width - 2 * PAD, listH, {
        columns = {
            { key = "when", label = "When", width = 100, text = function(r) return r.when, "textDim" end },
            { key = "raid", label = "Raid", width = 120, text = function(r) return r.raid, "textDim" end },
            { key = "item", label = "Item", text = function(r) return UILoot.QualityName(r.itemId, r.item) end },
            { key = "winner", label = "To", width = 130 },
            { key = "how", label = "How", width = 150, text = function(r) return r.how, r.undone and "textDisabled" or "textDim" end },
        },
        tooltip = function(tip, r)
            ItemTooltip(tip, r.itemId, r.item, { "To " .. r.winner .. ": " .. r.how, r.exact .. ", " .. r.raid })
        end,
        empty = HISTORY_EMPTY,
    })
    controls.history:SetPoint("TOPLEFT", page, "TOPLEFT", PAD, -TOP_LISTS)
end

function UILoot.Build(parent)
    if page then return page end
    page = parent
    Load()
    local width = page:GetWidth()
    local height = page:GetHeight()
    if not width or width < 2 then width = FALLBACK_W end
    if not height or height < 2 then height = FALLBACK_H end
    BuildToolbar()
    BuildLists(width, height)
    -- An edit box with focus takes every key, movement included: drop it on hide and in combat.
    local function DropFocus() controls.find:ClearFocus(); controls.wishNote:ClearFocus() end
    page:SetScript("OnHide", DropFocus)
    ns.Events.On("PLAYER_REGEN_DISABLED", "uiloot", DropFocus)
    page:SetScript("OnShow", function(self)
        local w, h = self:GetWidth(), self:GetHeight()
        if w and w > 1 and h and h > 1 then Fit(w, h) end
        UILoot.Refresh()
    end)
    UILoot.Refresh()
    return page
end

ns.OnReady("ui_loot", function()
    if IC_HEADLESS then return end
    if type(ns.UI) == "table" and type(ns.UI.AddTab) == "function" then
        ns.UI.AddTab("loot", "Loot", UILoot.Build, { refresh = UILoot.Refresh,
            spot = function(name)
                -- The tutorial talks about the tables: show them, whatever view was left open.
                if page and state.view ~= "tables" then
                    state.view = "tables"
                    controls.view:SetValue("tables")
                    UILoot.Refresh()
                end
                return controls[name]
            end,
            onResize = function(w, h) if page then Fit(w, h) end end })
        -- New loot shows at once in a History left open.
        ns.UI.OnChange("ui_loot", function(kind)
            if kind == "loot" and page and state.view == "history" and page:IsVisible() then UILoot.Refresh() end
        end)
    end
end)

ns.AddCommand("loot", "open the Loot tab: what each raid boss drops, and the tier pieces by slot", function()
    if ns.UI and ns.UI.Open then ns.UI.Open("loot") end
end)

ns.AddCommand("wish", "add an item to your wishlist for this phase (shift-click it in); the Loot tab ranks it", function(rest)
    local id = ns.LootMaster and ns.LootMaster.ItemId(rest)
    if not id then ns.Print("shift-click an item in after /mfd wish.") return end
    local ok, text = UILoot.WishAdd(id)
    ns.Print(ok and text .. "." or ("not added: " .. text .. "."))
end, "wish [item link]")

local addonName, ns = ...

--[[
UI_Roster: the Roster tab. The three rosters (10, 20, 40) to edit, the switches for roster
apply, the group watcher and auto-invite, and the copy-out texts logsforever.com reads
(rosters, attendance, guild roster, raid snapshot). Every decision is Roster.lua's,
RosterApply.lua's, Invite.lua's or Attendance.lua's; this file draws and saves.

The roster lane. Frames are made only inside Build; the ready hook returns early on
IC_HEADLESS. The pure helpers below have cases in Tests_UI.lua.

    UIRoster.Split(text)            "A B, C D" -> { "A B", "C D" }
    UIRoster.Ranks(text)            "0, 1" -> { 0, 1 }; a word stays a word, for Check to refuse
    UIRoster.FromFields(fields)     the boxes to a checked roster, or nil and why
    UIRoster.Import(db, rosters, confirm)   loaded rosters in, asking before replacing
    UIRoster.DateText(epoch)        "2026-11-10 21:04" for the attendance list

Layout (px from the page's top). The smallest page the window gives is 664 by 414, and
everything ends by 400:
    8     toolbar: roster size, tonight, Save, Revert, Save raid, Apply now, Export
    40    master loot on or off, threshold and the Loot... button (enchanter, loot mode, council: a dialog,
          saved with the roster's Save)
    66    assists and tanks
    92    groups 1 to 4, each a heading and five name boxes of 20 px (116 high)
    214   groups 5 to 8
    338   switches: apply on raid form, watcher, auto-invite and its keyword
    362   who may be invited: guild, friends, anyone; the attendance count
    386   the status line
In Export mode everything under the toolbar is swapped for a kind picker, the attendance
nights (for that kind) and the copy box.
]]

ns.UIRoster = ns.UIRoster or {}
local UIRoster = ns.UIRoster
local Roster = ns.Roster
local Util = LibStub("LibICUtil-1.0")

--------------------------------------------------------------------------------
-- Pure
--------------------------------------------------------------------------------

function UIRoster.Split(text)
    local out = {}
    if type(text) ~= "string" then return out end
    for part in text:gmatch("[^,;\n]+") do
        local name = Util.Trim(part)
        if name ~= "" then out[#out + 1] = name end
    end
    return out
end

function UIRoster.Ranks(text)
    local out = {}
    if type(text) ~= "string" then return out end
    for part in text:gmatch("[^,;%s]+") do out[#out + 1] = tonumber(part) or part end
    return out
end

-- fields: { masterLoot = bool, threshold = "rare", assists = text, tanks = text,
-- groups = { { five texts } x 8 }, enchanter = text, lootMode = "roll" | "council",
-- council = text, ranks = text, teamId, teamName }.
function UIRoster.FromFields(fields)
    fields = fields or {}
    local r = {
        lootMaster = fields.masterLoot and Roster.LEADER or nil,
        lootThreshold = fields.threshold or Roster.DEFAULT_THRESHOLD,
        assists = UIRoster.Split(fields.assists),
        tanks = UIRoster.Split(fields.tanks),
        enchanter = fields.enchanter,
        lootMode = fields.lootMode,
        council = UIRoster.Split(fields.council),
        councilRanks = UIRoster.Ranks(fields.ranks),
        teamId = fields.teamId, teamName = fields.teamName,   -- not on the page: carried from the saved roster
        groups = {},
    }
    if type(r.enchanter) == "string" and Util.Trim(r.enchanter) == "" then r.enchanter = nil end
    for g = 1, Roster.GROUPS do
        local names = {}
        for _, text in ipairs((fields.groups or {})[g] or {}) do
            if type(text) == "string" and Util.Trim(text) ~= "" then names[#names + 1] = text end
        end
        r.groups[g] = names
    end
    return Roster.Check(r)
end

-- The team part of the status line, for a roster.
function UIRoster.TeamText(r)
    if type(r) ~= "table" or r.teamId == nil then return "Team: none" end
    return "Team: " .. tostring(r.teamName or r.teamId)
end

--[[
db: the account table. rosters: Rules.FromJSON's third answer. A size whose roster holds
nothing is replaced at once. The sizes that hold something are asked about together, in
one confirm(sizes, onYes): the game has one confirm dialog, and a second ask would replace
the first. onYes replaces them all. Returns the sizes replaced at once, in size order.
]]
-- An incoming roster with no team of its own keeps the one bound on the roster it replaces.
local function KeepTeam(incoming, old)
    if type(incoming) == "table" and incoming.teamId == nil and type(old) == "table" and old.teamId ~= nil then
        incoming.teamId, incoming.teamName = old.teamId, old.teamName
    end
    return incoming
end

function UIRoster.Import(db, rosters, confirm)
    if type(db.rosters) ~= "table" then db.rosters = {} end
    local now, ask = {}, {}
    for _, size in ipairs(Roster.SIZES) do
        local r = rosters and rosters[size]
        if r then
            if Roster.IsEmpty(db.rosters[size]) then
                db.rosters[size] = KeepTeam(r, db.rosters[size])
                now[#now + 1] = size
            else
                ask[#ask + 1] = size
            end
        end
    end
    if #ask > 0 and confirm then
        confirm(ask, function()
            for _, size in ipairs(ask) do db.rosters[size] = KeepTeam(rosters[size], db.rosters[size]) end
        end)
    end
    return now
end

local function Civil(days)
    -- days since 1970-01-01 to year, month, day (Howard Hinnant's algorithm).
    local z = days + 719468
    local era = math.floor(z / 146097)
    local doe = z - era * 146097
    local yoe = math.floor((doe - math.floor(doe / 1460) + math.floor(doe / 36524) - math.floor(doe / 146096)) / 365)
    local y = yoe + era * 400
    local doy = doe - (365 * yoe + math.floor(yoe / 4) - math.floor(yoe / 100))
    local mp = math.floor((5 * doy + 2) / 153)
    local d = doy - math.floor((153 * mp + 2) / 5) + 1
    local m = mp < 10 and mp + 3 or mp - 9
    if m <= 2 then y = y + 1 end
    return y, m, d
end

-- Local time through the client's date() when there is one, else UTC with a "UTC" tag.
function UIRoster.DateText(epoch)
    if type(epoch) ~= "number" then return "?" end
    if type(date) == "function" then
        local ok, text = pcall(date, "%Y-%m-%d %H:%M", epoch)
        if ok and type(text) == "string" then return text end
    end
    local days = math.floor(epoch / 86400)
    local rest = epoch - days * 86400
    local y, m, d = Civil(days)
    return string.format("%04d-%02d-%02d %02d:%02d UTC", y, m, d, math.floor(rest / 3600), math.floor(rest % 3600 / 60))
end

-- How long ago, in the largest whole unit: "just now", "5 minutes ago", "3 days ago".
function UIRoster.AgeText(epoch, now)
    if type(epoch) ~= "number" or type(now) ~= "number" then return "?" end
    local s = math.max(0, now - epoch)
    local function Ago(n, unit) return n .. " " .. Util.Plural(n, unit) .. " ago" end
    if s < 60 then return "just now" end
    if s < 3600 then return Ago(math.floor(s / 60), "minute") end
    if s < 86400 then return Ago(math.floor(s / 3600), "hour") end
    if s < 86400 * 60 then return Ago(math.floor(s / 86400), "day") end
    return Ago(math.floor(s / (86400 * 30)), "month")
end

--------------------------------------------------------------------------------
-- The page
--------------------------------------------------------------------------------

local W = LibStub("LibICWidgets-1.0")

local PAD = 0     -- px: the window already leaves a margin round every page
local ROW = 20
local TOP_FIELDS = 40
local TOP_PEOPLE = 66
local TOP_BAND1 = 92
local TOP_BAND2 = 214
local TOP_SWITCHES = 338
local TOP_WHO = 362
local TOP_STATUS = 386
local FALLBACK_W, FALLBACK_H = 660, 478

local THRESHOLDS = { { "uncommon", "Uncommon (green)" }, { "rare", "Rare (blue)" }, { "epic", "Epic (purple)" } }
local SIZE_CHOICES = { { "10", "10-player" }, { "20", "20-player" }, { "40", "40-player" } }
local EXPORTS = {
    { "rosters", "Rosters (plan file)" }, { "attendance", "Attendance" },
    { "guild", "Guild roster" }, { "snapshot", "Raid snapshot" }, { "loot", "Loot history" },
}
-- Two lines each, broken by hand, so the line count is fixed (the kind picker row is 30 px).
local EXPORT_HINT = {
    rosters = "Your rosters as a plan file. Load it in MFD's Rules tab,\nor paste it on logsforever.com.",
    attendance = "Every raid night recorded here, for logsforever.com.\nNights already there are skipped.",
    guild = "Your guild's members, for logsforever.com,\nwhich has no other way to know them yet.",
    snapshot = "Tonight's raid with groups and roles.\nLogs Forever files it under tonight's raid.",
    loot = "Who got what each raid night, and drops seen,\nfor logsforever.com. Re-uploads never double up.",
}

local page
local controls = {}
local editing = "20"        -- the roster shown
local mode = "edit"         -- "edit" | "export"
local exportKind = "rosters"
local dirty = false

local function Say(text) ns.Print(text) end

local function Tip(frame, title, ...)
    local lines = { ... }
    W.Tooltip(frame, function(tip)
        tip:AddLine(title)
        for _, line in ipairs(lines) do tip:AddLine(line, 1, 1, 1, true) end
    end)
end

-- The status line: the bound team ("Team: Core A"), then the last message. The team has no
-- widget of its own; /mfd team changes it, so it is read again on every refresh.
local function ShowStatus()
    if not controls.status then return end
    local text = controls.statusText or ""
    -- The team goes first: a long message clips at the right edge, the team must not.
    if controls.teamText then text = controls.teamText .. (text ~= "" and "  /  " or "") .. text end
    controls.status:SetText(text)
    controls.status:SetRole(controls.statusRole or "textDim")
end

local function Status(text, role)
    controls.statusText, controls.statusRole = text or "", role or "textDim"
    ShowStatus()
end

local function Settings() return ns.db and ns.db.settings and ns.db.settings.roster end

local function MarkDirty()
    dirty = true
    Status("Unsaved changes to the " .. editing .. " roster. Save keeps them.", "warn")
end

-- The boxes' text as FromFields wants it.
local function Fields()
    local f = {
        masterLoot = controls.masterLoot:GetChecked(), threshold = controls.threshold:GetValue(),
        assists = controls.assists:GetText(), tanks = controls.tanks:GetText(), groups = {},
        enchanter = controls.loot.enchanter, lootMode = controls.loot.lootMode,
        council = controls.loot.council, ranks = controls.loot.ranks,
    }
    -- The team is bound by /mfd team, not on this page: Save keeps what is bound.
    local saved = ns.db.rosters[editing]
    if type(saved) == "table" then f.teamId, f.teamName = saved.teamId, saved.teamName end
    for g = 1, Roster.GROUPS do
        f.groups[g] = {}
        for i = 1, Roster.GROUP_SIZE do f.groups[g][i] = controls.slots[g][i]:GetText() end
    end
    return f
end

local LootButtonText

local function Fill(r)
    r = r or Roster.Empty()
    controls.teamText = UIRoster.TeamText(r)
    ShowStatus()
    controls.loot = { enchanter = r.enchanter or "", lootMode = r.lootMode or Roster.DEFAULT_LOOT_MODE,
        council = table.concat(r.council or {}, ", "), ranks = table.concat(r.councilRanks or {}, ", ") }
    if controls.lootDialog then controls.lootDialog:Hide() end
    if controls.lootButton then controls.lootButton:SetLabel(LootButtonText()) end
    controls.masterLoot:SetChecked(Roster.NameKey(r.lootMaster) ~= nil)
    controls.threshold:SetValue(r.lootThreshold or Roster.DEFAULT_THRESHOLD)
    controls.assists:SetText(table.concat(r.assists or {}, ", "))
    controls.tanks:SetText(table.concat(r.tanks or {}, ", "))
    for g = 1, Roster.GROUPS do
        for i = 1, Roster.GROUP_SIZE do controls.slots[g][i]:SetText(((r.groups or {})[g] or {})[i] or "") end
    end
    dirty = false
end

local function Save()
    local r, why = UIRoster.FromFields(Fields())
    if not r then
        Status("Not saved: " .. tostring(why) .. ".", "bad")
        return false
    end
    ns.db.rosters[editing] = r
    dirty = false
    Status("Saved the " .. editing .. " roster.", "good")
    if ns.RosterApply and ns.RosterApply.Tonight() == editing then pcall(ns.RosterApply.Run, "saved") end
    return true
end

local function ExportText(kind)
    local A = ns.Attendance
    if kind == "rosters" then
        local text, why = ns.Rules.ToJSON({}, { rosters = ns.db.rosters, note = "Marked For Death rosters" })
        return text or ("could not write the file: " .. tostring(why))
    elseif kind == "attendance" then
        return A.Export(ns.db.attendance.nights)
    elseif kind == "guild" then
        if not (IsInGuild and IsInGuild()) then return "You are not in a guild." end
        if C_GuildInfo and C_GuildInfo.GuildRoster then pcall(C_GuildInfo.GuildRoster) end
        local rows = {}
        local count = GetNumGuildMembers and GetNumGuildMembers() or 0
        for i = 1, count do rows[#rows + 1] = { GetGuildRosterInfo(i) } end
        local guild = GetGuildInfo and GetGuildInfo("player")
        return A.GuildExport({ guild = guild, realm = GetRealmName and GetRealmName() }, rows,
            GetServerTime and GetServerTime() or 0)
    elseif kind == "snapshot" then
        local raid = ns.RosterApply.ReadRaid()
        if not raid.inRaid then return "Join or form a raid first: the snapshot is the raid as it stands." end
        local where = A.Where()
        local plan, isOwn = A.SeatPlanHere(where)
        local doc = A.SnapshotDoc(raid, where, GetServerTime and GetServerTime() or 0, plan, isOwn)
        -- Kept for the companion export (Export.lua) too; KeepSnapshot refuses an undated one.
        A.KeepSnapshot(ns.db.attendance, doc)
        return LibStub("LibICJSON-1.0").Encode(doc)
    elseif kind == "loot" then
        local guid = UnitGUID and UnitGUID("player")
        return ns.LootHistory.Export(ns.db.lootHistory, { name = ns.Comms.Me(), guid = guid })
    end
    return ""
end

local function RefreshNights()
    local nights = ns.db.attendance.nights
    local now = GetServerTime and GetServerTime() or 0
    local rows = {}
    for i = #nights, 1, -1 do
        local n = nights[i]
        rows[#rows + 1] = { when = UIRoster.AgeText(n.night, now), exact = UIRoster.DateText(n.night), raid = tostring(n.instanceName or n.instanceId),
            boss = tostring(n.bossName or ""), present = tostring(ns.Attendance.PresentCount(n)) }
    end
    controls.nights:SetItems(rows)
end

local function SetMode(m)
    mode = m
    local edit = m == "edit"
    for _, f in ipairs(controls.editOnly) do f:SetShown(edit) end
    for _, f in ipairs(controls.exportOnly) do f:SetShown(not edit) end
    controls.export:SetLabel(edit and "Export" or "Back")
    if not edit and controls.lootDialog then controls.lootDialog:Hide() end
    if not edit then
        controls.nights:SetShown(exportKind == "attendance")
        controls.area:ClearAllPoints()
        controls.area:SetPoint("TOPLEFT", page, "TOPLEFT", PAD,
            -(exportKind == "attendance" and (TOP_FIELDS + 30 + 130) or (TOP_FIELDS + 30)))
        controls.area:Resize(controls.areaW, exportKind == "attendance" and controls.areaH - 130 or controls.areaH)
        if exportKind == "attendance" then RefreshNights() end
        controls.area:SetText(ExportText(exportKind))
        controls.area:SelectAll()
        controls.exportHint:SetText(EXPORT_HINT[exportKind] or "")
    end
    UIRoster.Refresh()
end

local function SaveCurrentRaid()
    local raid = ns.RosterApply.ReadRaid()
    if not raid.inRaid then
        Status("Not in a raid: form one first, then save it as a roster.", "bad")
        return
    end
    local function Do()
        local snap = Roster.Snapshot(raid)
        local old = ns.db.rosters[editing]
        if type(old) == "table" then snap.teamId, snap.teamName = old.teamId, old.teamName end
        ns.db.rosters[editing] = snap
        Fill(ns.db.rosters[editing])
        Status("Saved tonight's raid as the " .. editing .. " roster.", "good")
    end
    if Roster.IsEmpty(ns.db.rosters[editing]) then Do() else
        W.Confirm("Replace the " .. editing .. " roster with the raid as it is now?", Do)
    end
end

function UIRoster.Refresh()
    if not page or not ns.db then return end
    local s = Settings()
    local tonight = ns.RosterApply and ns.RosterApply.Tonight()
    controls.tonight:SetText(tonight and ("Tonight: " .. tonight)
        or (tonight == false and "Tonight: none" or "Tonight: not picked"))
    controls.size:SetValue(editing)
    controls.teamText = UIRoster.TeamText(ns.db.rosters[editing])
    ShowStatus()
    controls.apply:SetChecked(s.apply ~= false)
    controls.watcher:SetChecked(s.watcher ~= false)
    controls.invite:SetChecked(s.invite.on == true)
    if not controls.keyword:HasFocus() then controls.keyword:SetText(s.invite.keyword or "") end
    controls.guild:SetChecked(s.invite.guild == true)
    controls.friends:SetChecked(s.invite.friends == true)
    controls.anyone:SetChecked(s.invite.anyone == true)
    local n = #ns.db.attendance.nights
    controls.nightsCount:SetText(string.format("Attendance: %d raid %s recorded.", n, Util.Plural(n, "night")))
    if mode == "export" and exportKind == "attendance" then RefreshNights() end
end

local function Label(text, x, y, opts)
    local l = W.Label(page, text, opts or { font = "small", color = "textDim" })
    l:SetPoint("TOPLEFT", page, "TOPLEFT", x, -y - 4)
    return l
end

local function Box(w, x, y, title, ...)
    local e = W.EditBox(page, w, 20, { maxBytes = 200, onChange = MarkDirty, onEnter = function(_, box) box:ClearFocus() end })
    e:SetPoint("TOPLEFT", page, "TOPLEFT", x, -y)
    if title then Tip(e, title, ...) end
    return e
end

local function Tick(text, x, y, onClick, title, ...)
    local box = W.CheckBox(page, { onClick = onClick })
    box:SetPoint("TOPLEFT", page, "TOPLEFT", x, -y - 3)
    local l = W.Label(page, text)
    l:SetPoint("LEFT", box, "RIGHT", 4, 0)
    Tip(box, title or text, ...)
    return box, l
end

local function Button(text, w, x, y, onClick, title, ...)
    local b = W.Button(page, text, w, 22, { onClick = onClick })
    b:SetPoint("TOPLEFT", page, "TOPLEFT", x, -y)
    Tip(b, title or text, ...)
    return b
end

local function InviteChanged()
    if ns.Invite and ns.Invite.Sync then pcall(ns.Invite.Sync) end
    UIRoster.Refresh()
end

local function BuildToolbar(width)
    Label("Roster:", PAD, 8, {})
    controls.size = W.Choice(page, 90, 22, { choices = SIZE_CHOICES, value = editing, onChange = function(v)
        local function Switch()
            editing = v
            Fill(ns.db.rosters[editing])
            Status("Editing the " .. editing .. " roster.")
        end
        if dirty or (controls.lootDialog and controls.lootDialog:IsShown()) then
            -- The picker goes back until the switch is confirmed; Switch moves it on.
            controls.size:SetValue(editing)
            W.Confirm("Leave the " .. editing .. " roster without saving?", function() Switch(); UIRoster.Refresh() end)
        else
            Switch()
        end
    end })
    controls.size:SetPoint("TOPLEFT", page, "TOPLEFT", PAD + 50, -8)
    Tip(controls.size, "Which roster", "One roster each for 10, 20 and 40-player raids.",
        "Tonight's is picked in the popup when your group becomes a raid.")
    controls.tonight = W.Label(page, "", { font = "small", color = "textDim" })
    controls.tonight:SetPoint("LEFT", controls.size, "RIGHT", 8, 0)

    local x = PAD + 260   -- clears "Tonight: not picked" after the size picker
    controls.save = Button("Save", 56, x, 8, Save, "Save", "Keep the changes to this roster.")
    controls.save:SetKind("accent")
    controls.revert = Button("Revert", 60, x + 60, 8, function()
        Fill(ns.db.rosters[editing]); Status("Back to the saved " .. editing .. " roster.")
    end, "Revert", "Drop the changes since the last save.")
    controls.snap = Button("Save raid", 76, x + 124, 8, SaveCurrentRaid, "Save current raid as roster",
        "The raid as it stands (groups, assistants, Main Tanks, master loot, threshold) becomes this roster.")
    controls.applyNow = Button("Apply now", 76, x + 204, 8, function()
        if ns.RosterApply.Tonight() ~= editing then ns.RosterApply.Choose(editing) else
            pcall(ns.RosterApply.Run, "by hand")
        end
    end, "Apply now", "Use this roster tonight and put it on the raid now. Raid leader only, out of combat.")
    controls.export = Button("Export", 64, x + 284, 8, function()
        SetMode(mode == "edit" and "export" or "edit")
    end, "Export", "Copy-out texts for logsforever.com: rosters, attendance, guild roster, raid snapshot.")
    controls.editOnly = { controls.save, controls.revert, controls.snap, controls.applyNow, controls.size }
end

-- The Loot... dialog: tonight's enchanter, the default loot mode and the council. It edits
-- controls.loot; the roster's Save writes it, like every other field on the page.
LootButtonText = function()
    local l = controls.loot or {}
    return "Loot: " .. (l.lootMode == "council" and "Council" or "Roll")
end

local function BuildLootDialog()
    local d = W.Panel(UIParent, { name = "MarkedForDeathRosterLoot", width = 380, height = 196, strata = "DIALOG",
        movable = true, art = "window" })
    d:SetPoint("CENTER", UIParent, "CENTER", 0, 60)
    d.title = W.Label(d, "", { font = "title", color = "accent" })
    d.title:SetPoint("TOPLEFT", d, "TOPLEFT", 10, -10)
    local function Row(text, y)
        local l = W.Label(d, text, { font = "small", color = "textDim" })
        l:SetPoint("TOPLEFT", d, "TOPLEFT", 10, -y - 4)
        return l
    end
    local function Field(y, title, ...)
        local e = W.EditBox(d, 250, 20, { maxBytes = 300, onEnter = function(_, box) box:ClearFocus() end })
        e:SetPoint("TOPLEFT", d, "TOPLEFT", 118, -y)
        Tip(e, title, ...)
        return e
    end
    Row("Enchanter", 40)
    d.enchanter = Field(40, "Enchanter", "Who Send to enchanter gives to. The full name as the game shows it.")
    Row("Decide items by", 66)
    d.mode = W.Choice(d, 120, 20, { choices = { { "roll", "Roll" }, { "council", "Council" } }, value = "roll" })
    d.mode:SetPoint("TOPLEFT", d, "TOPLEFT", 118, -66)
    Tip(d.mode, "Loot mode", "Each new item starts as this. The master looter can switch one before it starts.")
    Row("Council", 92)
    d.council = Field(92, "Council", "Names, separated by commas. The master looter is always on it.")
    Row("Council ranks", 118)
    d.ranks = Field(118, "Council ranks", "Guild rank numbers whose members sit on the council, separated by commas.",
        "0 is the guild master, 1 the rank below, and so on. Empty: names only.")
    d.ok = W.Button(d, "OK", 70, 22, { kind = "accent", onClick = function()
        controls.loot = { enchanter = d.enchanter:GetText() or "", lootMode = d.mode:GetValue() or "roll",
            council = d.council:GetText() or "", ranks = d.ranks:GetText() or "" }
        controls.lootButton:SetLabel(LootButtonText())
        d:Hide()
        MarkDirty()
    end })
    d.ok:SetPoint("BOTTOMRIGHT", d, "BOTTOMRIGHT", -86, 10)
    d.cancel = W.Button(d, "Cancel", 70, 22, { kind = "flat", onClick = function() d:Hide() end })
    d.cancel:SetPoint("BOTTOMRIGHT", d, "BOTTOMRIGHT", -10, 10)
    d.hint = W.Label(d, "Save on the Roster tab keeps it.", { font = "small", color = "textDim" })
    d.hint:SetPoint("BOTTOMLEFT", d, "BOTTOMLEFT", 10, 16)
    d:SetScript("OnHide", function()
        d.enchanter:ClearFocus(); d.council:ClearFocus(); d.ranks:ClearFocus()
    end)
    if type(UISpecialFrames) == "table" then table.insert(UISpecialFrames, "MarkedForDeathRosterLoot") end
    d:Hide()
    return d
end

local function OpenLootDialog()
    controls.lootDialog = controls.lootDialog or BuildLootDialog()
    local d, l = controls.lootDialog, controls.loot or {}
    d.title:SetText("Loot for the " .. editing .. " roster")
    d.enchanter:SetText(l.enchanter or "")
    d.mode:SetValue(l.lootMode or "roll")
    d.council:SetText(l.council or "")
    d.ranks:SetText(l.ranks or "")
    d:Show()
end

local function BuildFields(width)
    local list = controls.editOnly
    local box, label = Tick("Master loot to the raid leader", PAD, TOP_FIELDS, MarkDirty,
        "Master loot", "Sets master loot when this roster is applied. The game only lets the raid leader be",
        "master looter: to have someone else give out loot, pass them raid lead. Off: the loot method is left alone.")
    controls.masterLoot = box
    list[#list + 1], list[#list + 2] = box, label
    list[#list + 1] = Label("Loot threshold", PAD + 270, TOP_FIELDS)
    controls.threshold = W.Choice(page, 140, 20, { choices = THRESHOLDS, value = "rare", onChange = MarkDirty })
    controls.threshold:SetPoint("TOPLEFT", page, "TOPLEFT", PAD + 360, -TOP_FIELDS)
    list[#list + 1] = controls.threshold
    controls.lootButton = W.Button(page, "Loot: Roll", 120, 20, { onClick = OpenLootDialog })
    controls.lootButton:SetPoint("TOPLEFT", page, "TOPLEFT", PAD + 512, -TOP_FIELDS)
    Tip(controls.lootButton, "Loot", "This roster's enchanter, whether items are rolled or go to the loot council,",
        "and who sits on the council.")
    list[#list + 1] = controls.lootButton

    list[#list + 1] = Label("Assistants", PAD, TOP_PEOPLE)
    controls.assists = Box(230, PAD + 86, TOP_PEOPLE, "Assistants", "Names, separated by commas.")
    list[#list + 1] = controls.assists
    list[#list + 1] = Label("Main Tanks", PAD + 330, TOP_PEOPLE)
    controls.tanks = Box(width - PAD * 2 - 400, PAD + 400, TOP_PEOPLE, "Main Tanks", "Names, separated by commas.")
    list[#list + 1] = controls.tanks

    controls.slots, controls.heads = {}, {}
    for g = 1, Roster.GROUPS do
        controls.heads[g] = Label("Group " .. g, 0, 0, { font = "small", color = "heading" })
        list[#list + 1] = controls.heads[g]
        controls.slots[g] = {}
        for i = 1, Roster.GROUP_SIZE do
            local e = Box(100, 0, 0)
            controls.slots[g][i] = e
            list[#list + 1] = e
        end
    end
end

local function BuildSwitches(width)
    local s = Settings
    local list = controls.editOnly
    local function Add(box, label) list[#list + 1] = box; list[#list + 1] = label end
    local box, l = Tick("Apply on raid form", PAD, TOP_SWITCHES, function(on) s().apply = on; UIRoster.Refresh() end,
        "Apply on raid form", "When your group becomes a raid, ask which roster to use, then set loot, assistants,",
        "Main Tanks and groups from it. Raid leader only.")
    controls.apply = box; Add(box, l)
    box, l = Tick("Keep groups right", PAD + 150, TOP_SWITCHES, function(on) s().watcher = on; UIRoster.Refresh() end,
        "Group watcher", "Move players back to their planned group if someone moves them. Never in combat;",
        "waits 2 seconds so a drag is not fought. Off: players are placed once as they join.")
    controls.watcher = box; Add(box, l)
    box, l = Tick("Auto-invite on", PAD + 300, TOP_SWITCHES, function(on) s().invite.on = on; InviteChanged() end,
        "Auto-invite", "Invite whoever whispers the keyword, when you are alone or the leader.")
    controls.invite = box; Add(box, l)
    controls.keyword = W.EditBox(page, 70, 20, { maxBytes = 30,
        onEnter = function(_, box) box:ClearFocus() end,
        onFocusLost = function(self)
            local word = Util.Trim(self:GetText() or "")
            if word ~= "" then s().invite.keyword = word end
            UIRoster.Refresh()
        end })
    controls.keyword:SetPoint("TOPLEFT", page, "TOPLEFT", PAD + 420, -TOP_SWITCHES)
    Tip(controls.keyword, "Invite keyword", "The whole whisper must be this word, in any case: inv, !inv, ...")
    list[#list + 1] = controls.keyword

    list[#list + 1] = Label("Invite:", PAD, TOP_WHO)
    box, l = Tick("Guild", PAD + 50, TOP_WHO, function(on) s().invite.guild = on; InviteChanged() end,
        "Guild members", "Guild members may whisper the keyword.")
    controls.guild = box; Add(box, l)
    box, l = Tick("Friends", PAD + 120, TOP_WHO, function(on) s().invite.friends = on; InviteChanged() end,
        "Friends", "Friends, Battle.net friends included, may whisper the keyword.")
    controls.friends = box; Add(box, l)
    box, l = Tick("Anyone", PAD + 200, TOP_WHO, function(on) s().invite.anyone = on; InviteChanged() end,
        "Anyone", "Anyone at all may whisper the keyword.")
    controls.anyone = box; Add(box, l)
    controls.nightsCount = Label("", PAD + 290, TOP_WHO)
    list[#list + 1] = controls.nightsCount
end

local function BuildExport(width, height)
    controls.exportOnly = {}
    local list = controls.exportOnly
    list[#list + 1] = Label("Copy out:", PAD, TOP_FIELDS + 2, {})
    controls.kind = W.Choice(page, 170, 22, { choices = EXPORTS, value = exportKind, onChange = function(v)
        exportKind = v
        SetMode("export")
    end })
    controls.kind:SetPoint("TOPLEFT", page, "TOPLEFT", PAD + 70, -TOP_FIELDS)
    list[#list + 1] = controls.kind
    controls.exportHint = W.Label(page, "", { font = "small", color = "textDim" })
    controls.exportHint:SetPoint("TOPLEFT", controls.kind, "TOPRIGHT", 10, 0)
    list[#list + 1] = controls.exportHint

    controls.nights = W.List(page, width - PAD * 2, 124, {
        columns = {
            { key = "when", label = "When", width = 140 }, { key = "raid", label = "Raid", width = 200 },
            { key = "boss", label = "First kill" }, { key = "present", label = "Present", width = 60 },
        },
        empty = "No raid nights yet. One is recorded at each night's first boss kill.",
        tooltip = function(tip, item)
            tip:AddLine(item.raid)
            tip:AddLine(item.exact, 1, 1, 1)
            tip:AddLine("First kill: " .. item.boss .. ", " .. item.present .. " present", 1, 1, 1)
        end,
    })
    controls.nights:SetPoint("TOPLEFT", page, "TOPLEFT", PAD, -(TOP_FIELDS + 30))
    list[#list + 1] = controls.nights

    controls.areaW = width - PAD * 2
    controls.areaH = math.max(120, height - (TOP_FIELDS + 30) - PAD - 24)
    controls.area = W.TextArea(page, controls.areaW, controls.areaH, { maxBytes = 200000 })
    controls.area:SetPoint("TOPLEFT", page, "TOPLEFT", PAD, -(TOP_FIELDS + 30))
    list[#list + 1] = controls.area
end

-- Everything sized from the page: the tanks box, the group columns, the copy box and the
-- nights list. Run at Build and on every window resize.
local function Fit(width, height)
    if not width or width < 1 then width = FALLBACK_W end
    if not height or height < 1 then height = FALLBACK_H end
    controls.tanks:SetWidth(math.max(120, width - PAD * 2 - 400))
    local colW = math.floor((width - PAD * 2 - 3 * 8) / 4)
    for g = 1, Roster.GROUPS do
        local top = g <= 4 and TOP_BAND1 or TOP_BAND2
        local x = PAD + ((g - 1) % 4) * (colW + 8)
        controls.heads[g]:ClearAllPoints()
        controls.heads[g]:SetPoint("TOPLEFT", page, "TOPLEFT", x, -(top - 2) - 4)
        for i, e in ipairs(controls.slots[g]) do
            e:SetWidth(colW)
            e:ClearAllPoints()
            e:SetPoint("TOPLEFT", page, "TOPLEFT", x, -(top + 16 + (i - 1) * ROW))
        end
    end
    controls.exportHint:SetWidth(width - PAD * 2 - 260)
    controls.areaW = width - PAD * 2
    controls.areaH = math.max(120, height - (TOP_FIELDS + 30) - PAD - 24)
    controls.nights:Resize(controls.areaW, 124)
    -- Size only: the text and its selection are left alone, so a drag never re-reads it.
    local nights = mode == "export" and exportKind == "attendance"
    controls.area:Resize(controls.areaW, nights and controls.areaH - 130 or controls.areaH)
    if controls.status then controls.status:SetWidth(width - PAD * 2) end
end

local function DropFocus()
    if not controls.slots then return end
    for _, row in ipairs(controls.slots) do for _, e in ipairs(row) do e:ClearFocus() end end
    controls.assists:ClearFocus(); controls.tanks:ClearFocus()
    controls.keyword:ClearFocus()
    if controls.area and controls.area.edit then controls.area.edit:ClearFocus() end
end

function UIRoster.Build(parent)
    if page then return page end
    page = CreateFrame("Frame", nil, parent)
    page:SetAllPoints(parent)
    local width = parent:GetWidth()
    local height = parent:GetHeight()
    if not width or width < 1 then width = FALLBACK_W end
    if not height or height < 1 then height = FALLBACK_H end

    local tonight = ns.RosterApply and ns.RosterApply.Tonight()
    if tonight then editing = tonight end

    BuildToolbar(width)
    BuildFields(width)
    BuildSwitches(width)
    BuildExport(width, height)
    controls.status = W.Label(page, "", { font = "small", color = "textDim" })
    controls.status:SetPoint("TOPLEFT", page, "TOPLEFT", PAD, -TOP_STATUS - 4)
    table.insert(controls.editOnly, controls.status)

    ns.Events.On("PLAYER_REGEN_DISABLED", "uiroster", DropFocus)
    page:SetScript("OnHide", function()
        DropFocus()
        -- The Loot... dialog belongs to the page: closing the tab or the window drops it.
        if controls.lootDialog then controls.lootDialog:Hide() end
    end)
    Fit(width, height)
    Fill(ns.db.rosters[editing])
    SetMode("edit")
    Status("Names are the full name as the game shows it. Plans made on logsforever.com load in the Rules tab.")
    return page
end

ns.OnReady("ui_roster", function()
    if IC_HEADLESS then return end
    if type(ns.UI) == "table" and type(ns.UI.AddTab) == "function" then
        ns.UI.AddTab("roster", "Roster", UIRoster.Build, {
            refresh = UIRoster.Refresh,
            spot = function(name)
                if page and mode ~= "edit" then SetMode("edit") end   -- the copy-out page hides the rest
                return controls[name]
            end,
            onResize = function(w, h) if page then Fit(w, h) end end,
        })
        ns.UI.OnChange("uiroster", function(kind)
            if kind == "roster" and page and page:IsShown() then UIRoster.Refresh() end
        end)
    end
end)

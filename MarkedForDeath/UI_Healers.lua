local addonName, ns = ...

--[[
UI_Healers: the Healers tab. The healers in the group with the job each has, and one button
that posts it. Every decision is Healers.lua's. Frames are made only inside Build; the ready
hook returns early on IC_HEADLESS.

Layout, px from the page's top: toolbar 0 (22 high), the line that will be posted 30 (two lines,
28 high), the list from 64 to the page's bottom.
]]

ns.UIHealers = ns.UIHealers or {}
local UIHealers = ns.UIHealers
local Healers = ns.Healers

local W = LibStub("LibICWidgets-1.0")

local TOP_LINE, TOP_LIST = 30, 64   -- px

local page
local controls = {}

local function Tip(frame, title, ...)
    local lines = { ... }
    W.Tooltip(frame, function(tip)
        tip:AddLine(title)
        for _, line in ipairs(lines) do tip:AddLine(line, 1, 1, 1, true) end
    end)
end

local function ClassText(class)
    return type(class) == "string" and (class:sub(1, 1) .. class:sub(2):lower()) or ""
end

local function JobMenu(owner, item)
    local items = { { title = item.name } }
    for _, choice in ipairs(Healers.Choices(Healers.Members())) do
        items[#items + 1] = {
            text = choice[2],
            radio = function() return item.job == choice[1] end,
            onClick = function()
                -- Someone added by hand leaves the list; a healer by role stays, marked.
                local job = choice[1]
                if job == "off" and not item.byRole then job = nil end
                Healers.SetJob(Healers.Jobs(), item.name, job)
                UIHealers.Refresh()
            end,
        }
    end
    W.Menu(owner, items)
end

local function AddMenu(owner)
    local listed = {}
    for _, row in ipairs(Healers.Now()) do listed[row.name] = true end
    local names = {}
    for _, m in ipairs(Healers.Members()) do
        if m.name and not listed[m.display or m.name] then names[#names + 1] = m end
    end
    table.sort(names, function(a, b) return (a.display or a.name) < (b.display or b.name) end)
    if #names == 0 then
        ns.Print("everyone in the group is in the list.")
        return
    end
    local items = { { title = "Add as a healer" } }
    for _, m in ipairs(names) do
        items[#items + 1] = { text = (m.display or m.name) .. (m.class and (" (" .. ClassText(m.class) .. ")") or ""), onClick = function()
            Healers.SetJob(Healers.Jobs(), m.display or m.name, "raid")
            UIHealers.Refresh()
        end }
    end
    W.Menu(owner, items)
end

function UIHealers.Refresh()
    if not page or not ns.cdb then return end
    local rows = Healers.Now()
    controls.list:SetItems(rows)
    local lines = Healers.Lines(rows)
    controls.line:SetText(#lines > 0 and table.concat(lines, "\n") or "Nothing to call out yet.")
    controls.line:SetRole(#lines > 0 and "text" or "textDim")
end

local function Fit(w, h)
    controls.list:Resize(w, math.max(60, h - TOP_LIST))
end

function UIHealers.Build(parent)
    if page then return page end
    page = CreateFrame("Frame", nil, parent)
    page:SetAllPoints(parent)
    local width, height = parent:GetWidth(), parent:GetHeight()

    local call = W.Button(page, "Call out healers", 120, 22, { kind = "accent", onClick = function() Healers.Call() end })
    call:SetPoint("TOPLEFT", page, "TOPLEFT", 0, 0)
    Tip(call, "Call out healers", "Posts the line below to the group. Anyone may press it.",
        "Same as Heals on the marking bar and /mfd healers call.")
    local add = W.Button(page, "Add healer", 90, 22, { onClick = AddMenu })
    add:SetPoint("LEFT", call, "RIGHT", 6, 0)
    Tip(add, "Add healer", "For someone who heals but has no healer role in the group.")
    local reset = W.Button(page, "All on raid", 90, 22, { onClick = function()
        for _, row in ipairs(Healers.Now()) do
            if row.job ~= "off" then Healers.SetJob(Healers.Jobs(), row.name, "raid") end
        end
        UIHealers.Refresh()
    end })
    reset:SetPoint("LEFT", add, "RIGHT", 6, 0)
    Tip(reset, "All on raid", "Puts every healer on raid healing, to start over.")

    controls.line = W.Label(page, "", { wrap = true })
    controls.line:SetPoint("TOPLEFT", page, "TOPLEFT", 0, -TOP_LINE)
    controls.line:SetPoint("RIGHT", page, "RIGHT", 0, 0)
    if controls.line.SetMaxLines then controls.line:SetMaxLines(2) end

    controls.list = W.List(page, width, math.max(60, height - TOP_LIST), {
        columns = {
            { key = "name", label = "Healer", text = function(item) return item.name, item.job == "off" and "textDim" or "text" end },
            { key = "class", label = "Class", width = 110, text = function(item) return ClassText(item.class), "textDim" end },
            { key = "job", label = "Heals", width = 240, tip = "Click a healer to change it", text = function(item)
                return Healers.JobText(item.job), item.job == "off" and "textDim" or item.job == "raid" and "text" or "accent"
            end },
        },
        onClick = function(item, _, row) JobMenu(row, item) end,
        tooltip = function(tip, item)
            tip:AddLine(item.name)
            tip:AddLine("Heals: " .. Healers.JobText(item.job), 1, 1, 1)
            tip:AddLine("Click to change it. It is remembered for the next raid.", 0.7, 0.7, 0.7)
        end,
        empty = "No healers in this group. Set roles in the raid window, or press Add healer",
    })
    controls.list:SetPoint("TOPLEFT", page, "TOPLEFT", 0, -TOP_LIST)
    page:SetScript("OnShow", UIHealers.Refresh)
    UIHealers.Refresh()
    return page
end

ns.OnReady("ui_healers", function()
    if IC_HEADLESS then return end
    ns.UI.AddTab("healers", "Healers", UIHealers.Build, { refresh = UIHealers.Refresh, onResize = Fit })
end)

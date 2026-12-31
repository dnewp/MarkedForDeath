local addonName, ns = ...

--[[
RuleAdopt: on entering an instance, moves rules saved under its name ("name:<instance>",
a raid that had no id when the list was made) to the instance's real key ("i:<id>").

The pure half is Rules.AdoptPending (cases in Tests_Model.lua); this file only listens.
It listens to nothing while no pending set is saved, and checks again after any rules
load, so a list loaded mid-session is picked up at the next zone change.

GetInstanceInfo's name and id are plain on this client inside instances (the probe,
Docs/client-reference.md); a secret answer is treated as unreadable and nothing moves.

A pending set whose name has since become a listed instance (Data_Instances gained its id,
as the 2026-12-09 raids did from the client data) does not wait for the zone change: every
Sync, the first at login, moves it under "i:<id>" straight away (RuleAdopt.AdoptKnown).
The same Sync moves rules under a boss name no npc has to the npcs' own (Rules.FixNames).
]]

ns.RuleAdopt = ns.RuleAdopt or {}
local RuleAdopt = ns.RuleAdopt

RuleAdopt.SETTLE_SECONDS = 2   -- the instance is not reliable the instant a loading screen ends
local KEY = "ruleadopt"
local EVENTS = { "PLAYER_ENTERING_WORLD", "ZONE_CHANGED_NEW_AREA" }

local Restrict = LibStub("LibICRestrict-1.0")

-- True while any pending set is saved.
function RuleAdopt.HasPending(byKey)
    for key in pairs(type(byKey) == "table" and byKey or {}) do
        if ns.Rules.IsPending(key) then return true end
    end
    return false
end

-- The Rules tab's saved picker (cdb.windows.main.rulesKey) still names the pending set
-- that just moved: point it at `to` ("Where I am" when nil), so the tab shows the rules
-- where they now are. Returns true when the picker moved.
function RuleAdopt.FollowPicker(cdb, instanceName, to)
    local main = type(cdb) == "table" and type(cdb.windows) == "table" and cdb.windows.main
    if type(main) ~= "table" or type(instanceName) ~= "string" then return false end
    local pending = ns.Rules.PendingName(main.rulesKey)
    if not pending or pending:lower():match("^%s*(.-)%s*$") ~= instanceName:lower():match("^%s*(.-)%s*$") then
        return false
    end
    main.rulesKey = to or "here"
    return true
end

local function Trim(s)
    return (s:match("^%s*(.-)%s*$"))
end

--[[
byKey: db.rules. cdb: the per-character table (its Rules tab picker), or nil. list: the
instances to match against, Instances.list when nil. Every pending set whose name is now a
listed instance (Instances.FindByName, case and spacing aside) moves under "i:<id>" by
Rules.AdoptPending, so rules already there win, and a picker left on it follows to "i:<id>".
Edits byKey and cdb, nothing else. Returns { { name, key, added }, ... } in key order, one
per instance that took rules.
]]
function RuleAdopt.AdoptKnown(byKey, cdb, list)
    local moved = {}
    if type(byKey) ~= "table" then return moved end
    local keys = {}
    for key in pairs(byKey) do
        if ns.Rules.IsPending(key) then keys[#keys + 1] = key end
    end
    table.sort(keys)
    for _, key in ipairs(keys) do
        local name = Trim(ns.Rules.PendingName(key))
        -- An earlier key of the same name (other case or spacing) may have taken this one.
        local id = byKey[key] ~= nil and ns.Instances.FindByName(name, list, {}) or nil
        if id then
            local to = "i:" .. id
            local added, sets = ns.Rules.AdoptPending(byKey, to, name)
            if sets > 0 then
                RuleAdopt.FollowPicker(cdb, name, to)
                moved[#moved + 1] = { name = ns.Instances.Name(id, list) or name, key = to, added = added }
            end
        end
    end
    -- A picker left on a pending name that is now listed follows to its id even when no
    -- set was saved under it (an empty set is not kept), or it would show the raw key.
    local main = type(cdb) == "table" and type(cdb.windows) == "table" and cdb.windows.main
    local left = type(main) == "table" and ns.Rules.PendingName(main.rulesKey)
    if left then
        local id = ns.Instances.FindByName(Trim(left), list, {})
        if id then main.rulesKey = "i:" .. id end
    end
    return moved
end

-- Files the pending sets of instances that now have an id, and says so once per instance.
local function AdoptKnownNow()
    local moved = RuleAdopt.AdoptKnown(ns.db and ns.db.rules, ns.cdb)
    for _, m in ipairs(moved) do
        ns.Printf("rules made for %s before it was listed are now filed under it: %d %s.",
            m.name, m.added, m.added == 1 and "rule" or "rules")
        if ns.UI and ns.UI.Changed then pcall(ns.UI.Changed, "rules", m.key) end
    end
    local fixed = ns.Rules.FixNames(ns.db and ns.db.rules, ns.Mobs.renamed, ns.Mobs.Name)
    if fixed > 0 then
        ns.Printf("%d raid %s had a name the game does not use; renamed so Mark pack can find the mob.",
            fixed, fixed == 1 and "rule" or "rules")
        if ns.UI and ns.UI.Changed then pcall(ns.UI.Changed, "rules") end
    end
    if (#moved > 0 or fixed > 0) and ns.Comms and ns.Comms.RulesChanged then pcall(ns.Comms.RulesChanged) end
end

local function Check()
    local rules = ns.db and ns.db.rules
    if not RuleAdopt.HasPending(rules) then
        RuleAdopt.Sync()
        return
    end
    local ok, name, _, _, _, _, _, _, id = pcall(GetInstanceInfo)
    if not ok then return end
    name, id = Restrict.Readable(name), Restrict.Readable(id)
    if type(id) ~= "number" or id <= 0 or type(name) ~= "string" then return end
    local key = "i:" .. id
    local added, sets = ns.Rules.AdoptPending(rules, key, name)
    if sets > 0 then
        RuleAdopt.FollowPicker(ns.cdb, name)
        ns.Printf("rules made for %s before it opened are now filed under it: %d %s.",
            name, added, added == 1 and "rule" or "rules")
        if ns.UI and ns.UI.Changed then pcall(ns.UI.Changed, "rules", key) end
        if ns.Comms and ns.Comms.RulesChanged then pcall(ns.Comms.RulesChanged) end
    end
    RuleAdopt.Sync()
end

local settling = false
local function Settle()
    if settling then return end
    settling = true
    C_Timer.After(RuleAdopt.SETTLE_SECONDS, function()
        settling = false
        local ok, err = pcall(Check)
        if not ok then ns.Debug("rule adopt failed: " .. tostring(err)) end
    end)
end

local listening = false
-- Files pending sets of instances that now have an id, then listens only while a pending
-- set is still saved. Called at login and after rules load.
function RuleAdopt.Sync()
    if IC_HEADLESS then return end
    AdoptKnownNow()
    local want = RuleAdopt.HasPending(ns.db and ns.db.rules)
    if want and not listening then
        for _, event in ipairs(EVENTS) do ns.Events.On(event, KEY, Settle) end
        listening = true
    elseif not want and listening then
        for _, event in ipairs(EVENTS) do ns.Events.Off(event, KEY) end
        listening = false
    end
end

ns.OnReady("ruleadopt", function()
    if IC_HEADLESS then return end
    RuleAdopt.Sync()
    if listening then Settle() end
end)

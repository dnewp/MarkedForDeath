local addonName, ns = ...

--[[
Rules: a mob rule names a job and a rank, or an icon the mob always gets. Pure: no client call, ever; every
function takes its tables as arguments.

Owned by lane A (model).

Keys (spec 7.1). An instance is "i:<instanceID>", the open world is "open", and a rule set
read from an Anniversary file sits under "legacy:<zone>" until the player moves it. Inside
one instance a rule is filed under "n:<name as shown>", or "id:<npcID>" when only the id is
known. A rule:

    { name = "Scarlet Sorcerer", npcID = 4294, intent = "SHEEP", rank = 20,
      fallback = "KILL", maxCount = 2, from = "me", updated = 1793836800 }

`icon` (1 to 8, optional) is a mark of the mob's own: it gets that icon whatever its job, so
the job then only says what an addon without marks of their own makes of the rule.

Matching works by npc id where the id is readable and by name where the name is readable.
Blind (both secret) matches nothing; the allocator then runs on the rules themselves.

    Rules.InstanceKey(type, id)     "i:33", or "open"
    Rules.IsPending(key)            "name:<instance>": a raid with no id yet
    Rules.PendingKey(name)          "name:Onyxia's Lair", or nil
    Rules.AdoptPending(byKey, key, name)  pending sets of that name moved under key
    Rules.FixNames(byKey, renamed, nameOf)  rules under a name no npc has, moved to the npcs'
    Rules.CheckName(name)           the trimmed name, or nil and why (quotes, ; refused)
    Rules.Key(rule)                 "n:<name>" | "id:<npc>" | nil
    Rules.New(fields)               a checked rule, or nil and why
    Rules.IconNamed(text)           the icon number of "moon", or nil
    Rules.Ranked(set)               the rules by rank, ties by key
    Rules.Renumber(list)            ranks 10, 20, 30 ... in list order
    Rules.Match(set, mob)           rule, key for { npcID, name }: id first, then name
    Rules.Resolve(set, candidates)  { [candidate.key] = rule }
    Rules.Merge(mine, theirs, from) a new set: mine wins, theirs fills gaps
    Rules.ParseBulk(text)           pasted lines to rules, or nil and why
    Rules.ToJSON(byInstance, meta)  share format v2 (v3 with pending sets, v4 with meta.rosters)
    Rules.FromJSON(text)            rules, version, rosters; reads v1 to v4; refuses the rest whole

A v4 file may carry teamId (a whole number from 1) and teamName at the top level and in each
roster; no version change. The top-level pair goes to every roster that has no teamId of its
own; a bad top-level teamId refuses the file.
]]

ns.Rules = ns.Rules or {}
local Rules = ns.Rules
local CC = ns.CC
local Util = LibStub("LibICUtil-1.0")
local JSON = LibStub("LibICJSON-1.0")

Rules.RANK_STEP = 10
Rules.SHARE_VERSION = 2
-- A file holding a "name:<instance>" set is written as version 3, so an older addon says
-- "made by a newer version" instead of refusing it for a key it does not know. Addon chat
-- never carries pending sets and stays on SHARE_VERSION.
Rules.SHARE_VERSION_PENDING = 3
-- A file carrying rosters (the roster lane: { ["10"|"20"|"40"] = roster }) is version 4,
-- for the same reason. Either "rules" or "rosters" may be absent from a v4 file.
Rules.SHARE_VERSION_ROSTERS = 4
Rules.MAX_NAME = 64       -- bytes; longer than any mob name the game shows

local lower = string.lower

function Rules.InstanceKey(instanceType, instanceID)
    if instanceType == nil or instanceType == "none" or type(instanceID) ~= "number" or instanceID <= 0 then
        return "open"
    end
    return "i:" .. instanceID
end

-- True for a key the reader accepts: "open", "i:<n>", "legacy:<zone>", "name:<instance>".
function Rules.IsInstanceKey(key)
    if type(key) ~= "string" then return false end
    return key == "open" or key:match("^i:%d+$") ~= nil or key:match("^legacy:.+") ~= nil
        or key:match("^name:.+") ~= nil
end

function Rules.IsLegacy(key)
    return type(key) == "string" and key:match("^legacy:") ~= nil
end

--[[
Pending keys: a rule set for an instance the client has no id for yet (a raid that has not
opened) is filed under "name:<instance name>". It is built out of game or in the Rules tab,
never marks anything, and moves under "i:<id>" the first time the player enters an instance
of that name, or at once when Data_Instances lists that name with an id (Rules.AdoptPending,
from RuleAdopt.lua).
]]
function Rules.IsPending(key)
    return type(key) == "string" and key:match("^name:.+") ~= nil
end

function Rules.PendingKey(name)
    if type(name) ~= "string" then return nil end
    local trimmed = Util.Trim(name)
    if trimmed == "" then return nil end
    return "name:" .. trimmed
end

function Rules.PendingName(key)
    return type(key) == "string" and key:match("^name:(.+)$") or nil
end

-- A name goes into a macro line as it is, so anything that would change what the line
-- means is refused at entry: a double quote, a semicolon (the macro's "or"), brackets (a
-- conditional), a pipe (an escape), a backslash, a line break. An apostrophe is fine:
-- plenty of mob names hold one.
function Rules.CheckName(name)
    if type(name) ~= "string" then return nil, "a name is text" end
    local trimmed = Util.Trim(name)
    if trimmed == "" then return nil, "the name is empty" end
    if #trimmed > Rules.MAX_NAME then return nil, "the name is longer than " .. Rules.MAX_NAME .. " characters" end
    local bad = trimmed:match("[\";%[%]|\\\r\n]")
    if bad then return nil, "a name cannot hold " .. (bad == "\n" and "a line break" or bad) end
    return trimmed
end

function Rules.Key(rule)
    if type(rule) ~= "table" then return nil end
    if type(rule.name) == "string" and rule.name ~= "" then return "n:" .. rule.name end
    if type(rule.npcID) == "number" then return "id:" .. rule.npcID end
    return nil
end

local function PositiveInt(v)
    return type(v) == "number" and v >= 1 and v % 1 == 0
end

--[[
fields: { name, npcID, intent, rank, fallback, maxCount, icon, from, updated }. Returns a fresh
rule or nil and why. intent defaults to KILL; a job and a fallback must be known; a
fallback must be a job that can be marked (not IGNORE) and differ from the job. An icon is
1 to 8 and never goes with IGNORE.
]]
function Rules.New(fields)
    if type(fields) ~= "table" then return nil, "nothing to make a rule from" end
    local rule = {}
    if fields.name ~= nil then
        local name, why = Rules.CheckName(fields.name)
        if not name then return nil, why end
        rule.name = name
    end
    if fields.npcID ~= nil then
        if not PositiveInt(fields.npcID) then return nil, "an npc id is a whole number" end
        rule.npcID = fields.npcID
    end
    if not rule.name and not rule.npcID then return nil, "a rule names a mob or an npc id" end

    local intent = fields.intent or "KILL"
    if not CC.IsKnown(intent) then return nil, "unknown job '" .. tostring(intent) .. "'" end
    rule.intent = intent

    if fields.fallback ~= nil then
        if not CC.IsKnown(fields.fallback) or fields.fallback == "IGNORE" then
            return nil, "unknown fallback '" .. tostring(fields.fallback) .. "'"
        end
        if fields.fallback ~= intent then rule.fallback = fields.fallback end
    end
    if fields.maxCount ~= nil then
        if not PositiveInt(fields.maxCount) then return nil, "max count is a whole number from 1" end
        rule.maxCount = fields.maxCount
    end
    if fields.icon ~= nil then
        if not PositiveInt(fields.icon) or fields.icon > 8 then return nil, "a mark is a number from 1 to 8" end
        if intent == "IGNORE" then return nil, "a mob that is never marked cannot have a mark" end
        rule.icon = fields.icon
    end
    rule.rank = type(fields.rank) == "number" and fields.rank or Rules.RANK_STEP
    rule.from = fields.from
    rule.updated = fields.updated
    return rule
end

-- "moon" -> 5, in any case; nil for anything that is not a mark's name.
function Rules.IconNamed(text)
    for icon, name in ipairs(ns.Seats.ICON_NAMES) do
        if lower(name) == lower(text) then return icon end
    end
    return nil
end

function Rules.Ranked(set)
    local list = {}
    for _, key in ipairs(Util.SortedKeys(set or {})) do
        local rule = set[key]
        if type(rule) == "table" then list[#list + 1] = { key = key, rule = rule } end
    end
    table.sort(list, function(a, b)
        local ar, br = a.rule.rank or 0, b.rule.rank or 0
        if ar ~= br then return ar < br end
        return a.key < b.key
    end)
    local rules = {}
    for i, entry in ipairs(list) do rules[i] = entry.rule end
    return rules, list
end

-- list: rules in the order wanted. Mutates their ranks; returns list.
function Rules.Renumber(list)
    for i, rule in ipairs(list) do rule.rank = i * Rules.RANK_STEP end
    return list
end

-- An index built once per set: by npc id, and by lower-cased name.
local function Index(set)
    local byID, byName = {}, {}
    for _, entry in ipairs(select(2, Rules.Ranked(set))) do
        local rule = entry.rule
        if rule.npcID and not byID[rule.npcID] then byID[rule.npcID] = entry end
        if type(rule.name) == "string" then
            local k = lower(rule.name)
            if not byName[k] then byName[k] = entry end
        end
    end
    return { byID = byID, byName = byName }
end

local function MatchIn(index, mob)
    if type(mob) ~= "table" then return nil end
    local entry = type(mob.npcID) == "number" and index.byID[mob.npcID]
    if not entry and type(mob.name) == "string" then entry = index.byName[lower(mob.name)] end
    if entry then return entry.rule, entry.key end
    return nil
end

-- mob: { npcID, name }, either nil when unreadable (the caller passes nothing secret).
-- The id is the more specific statement, so it wins over a name rule for the same mob.
-- Returns rule, key or nil.
function Rules.Match(set, mob)
    return MatchIn(Index(set), mob)
end

-- candidates: { { key, npcID, name }, ... }. Returns { [candidate.key] = rule }.
function Rules.Resolve(set, candidates)
    local index, out = Index(set), {}
    for _, candidate in ipairs(candidates or {}) do
        local rule = MatchIn(index, candidate)
        if rule and candidate.key ~= nil then out[candidate.key] = rule end
    end
    return out
end

--[[
mine, theirs: rule sets for one instance. Returns a new set and how many rules came in.
Mine wins: a key I hold, or a rule of theirs naming a mob I already rule (same npc id or
same name), is skipped. What comes in is a copy with from = `from`.
]]
function Rules.Merge(mine, theirs, from)
    local out = Util.DeepCopy(mine or {})
    local index = Index(out)
    local added = 0
    for _, key in ipairs(Util.SortedKeys(theirs or {})) do
        local rule = theirs[key]
        if type(rule) == "table" and out[key] == nil and not MatchIn(index, rule) then
            local copy = Util.DeepCopy(rule)
            copy.from = from or copy.from
            out[key] = copy
            added = added + 1
            index = Index(out)
        end
    end
    return out, added
end

--[[
byKey: db.rules. renamed: Mobs.renamed. nameOf(npcID, instanceID): the npc's own name. A rule
under a retired name becomes one rule per npc that stands for it, in its place in the order
with its job; an npc the set already rules keeps that rule. Edits byKey. Returns how many
rules moved.
]]
function Rules.FixNames(byKey, renamed, nameOf)
    if type(byKey) ~= "table" then return 0 end
    local fixed = 0
    for instanceID, names in pairs(renamed or {}) do
        local set = byKey["i:" .. instanceID]
        if type(set) == "table" then
            local out, order, changed = {}, {}, false
            local retired, others = {}, {}
            for old, ids in pairs(names) do retired[lower(old)] = ids end
            for key, rule in pairs(set) do
                if not (type(rule.name) == "string" and retired[lower(rule.name)]) then others[key] = rule end
            end
            local ruled = Index(others)
            local function Keep(rule)
                local key = Rules.Key(rule)
                if key and not out[key] then
                    out[key] = rule
                    order[#order + 1] = rule
                end
            end
            for _, rule in ipairs((Rules.Ranked(set))) do
                local ids = type(rule.name) == "string" and retired[lower(rule.name)]
                if ids then
                    changed = true
                    fixed = fixed + 1
                    for _, id in ipairs(ids) do
                        local copy = Util.DeepCopy(rule)
                        copy.name, copy.npcID = nameOf(id, instanceID), id
                        if copy.name and not MatchIn(ruled, copy) then Keep(copy) end
                    end
                else
                    Keep(rule)
                end
            end
            if changed then
                Rules.Renumber(order)
                byKey["i:" .. instanceID] = out
            end
        end
    end
    return fixed
end

--[[
byKey: db.rules. instanceKey: "i:<id>" of the instance just entered; instanceName: its name
as the client gave it. Every pending set whose name matches (case and spacing aside) moves
under instanceKey: rules already there win and stay on top, the pending ones follow in their
own order, and the pending key is deleted. Returns how many rules came across and how many
pending sets were folded in (0, 0 when nothing matched).
]]
function Rules.AdoptPending(byKey, instanceKey, instanceName)
    if type(byKey) ~= "table" or type(instanceKey) ~= "string" or not instanceKey:match("^i:%d+$") then
        return 0, 0
    end
    if type(instanceName) ~= "string" then return 0, 0 end
    local want = Util.Trim(instanceName):lower()
    if want == "" then return 0, 0 end
    local added, sets = 0, 0
    for _, key in ipairs(Util.SortedKeys(byKey)) do
        local name = Rules.PendingName(key)
        if name and Util.Trim(name):lower() == want and type(byKey[key]) == "table" then
            local before = Rules.Ranked(byKey[instanceKey] or {})
            local merged, n = Rules.Merge(byKey[instanceKey] or {}, byKey[key], "me")
            -- Order: what was here first, then the newcomers by their own rank.
            local order, seen = {}, {}
            for _, rule in ipairs(before) do
                local k = Rules.Key(rule)
                if k and merged[k] then order[#order + 1] = merged[k]; seen[k] = true end
            end
            for _, rule in ipairs((Rules.Ranked(byKey[key]))) do
                local k = Rules.Key(rule)
                if k and merged[k] and not seen[k] then order[#order + 1] = merged[k]; seen[k] = true end
            end
            Rules.Renumber(order)
            byKey[instanceKey] = merged
            byKey[key] = nil
            added, sets = added + n, sets + 1
        end
    end
    return added, sets
end

--[[
A pasted kill order, highest priority first, one mob per line, an optional job
or mark after "=":

    Scarlet Sorcerer = sheep
    Scarlet Monk
    4294 = banish
    Huntress = moon

Blank lines and lines starting with -- or # are skipped. Returns an array of rules ranked
10, 20 ... or nil and the first bad line. One bad line refuses the whole paste: half a
kill order looks complete and is not.
]]
function Rules.ParseBulk(text)
    if type(text) ~= "string" then return nil, "nothing to read" end
    local rules, seen, n = {}, {}, 0
    for line in (text .. "\n"):gmatch("([^\n]*)\n") do
        n = n + 1
        local trimmed = Util.Trim((line:gsub("\r", "")))
        if trimmed ~= "" and trimmed:sub(1, 2) ~= "--" and trimmed:sub(1, 1) ~= "#" then
            local subject, job = trimmed:match("^(.-)%s*=%s*(.-)$")
            if not subject then subject = trimmed end
            local icon = job and Rules.IconNamed(job)
            local intent = (job and job ~= "" and not icon) and string.upper(job) or "KILL"
            if not CC.IsKnown(intent) then return nil, "line " .. n .. ": unknown job '" .. job .. "'" end
            local id = subject:match("^%d+$") and tonumber(subject)
            local rule, why = Rules.New({
                npcID = id or nil, name = (not id) and subject or nil,
                intent = intent, icon = icon, rank = (#rules + 1) * Rules.RANK_STEP,
            })
            if not rule then return nil, "line " .. n .. ": " .. why end
            local key = lower(Rules.Key(rule))
            if seen[key] then return nil, "line " .. n .. ": '" .. subject .. "' is already in this list" end
            seen[key] = true
            rules[#rules + 1] = rule
        end
    end
    if #rules == 0 then return nil, "no mob names found" end
    return rules
end

--------------------------------------------------------------------------------
-- Share format
--------------------------------------------------------------------------------

--[[
byInstance: { [instanceKey] = rule set }. Returns JSON text (sorted, indented) or nil and
why. Plain words for a person reading it: job, priority, npc, name.
]]
function Rules.ToJSON(byInstance, meta)
    local version = Rules.SHARE_VERSION
    for key in pairs(byInstance or {}) do
        if Rules.IsPending(key) then version = Rules.SHARE_VERSION_PENDING end
    end
    local rosters
    for _, size in ipairs(ns.Roster.SIZES) do
        local r = meta and meta.rosters and meta.rosters[size]
        if r and (not ns.Roster.IsEmpty(r) or r.teamId ~= nil) then
            local checked, why = ns.Roster.Check(r)
            if not checked then return nil, "the " .. size .. " roster: " .. why end
            rosters = rosters or {}
            rosters[size] = checked
        end
    end
    if rosters then version = Rules.SHARE_VERSION_ROSTERS end
    local doc = {
        addon = "MarkedForDeath",
        formatVersion = version,
        note = meta and meta.note or nil,
        rules = {},
        rosters = rosters,
    }
    for _, instanceKey in ipairs(Util.SortedKeys(byInstance or {})) do
        local out = {}
        for _, rule in ipairs((Rules.Ranked(byInstance[instanceKey]))) do
            out[#out + 1] = {
                name = rule.name, npc = rule.npcID, job = rule.intent, priority = rule.rank,
                fallback = rule.fallback, maxCount = rule.maxCount, mark = rule.icon,
            }
        end
        if #out > 0 then doc.rules[instanceKey] = out end
    end
    return JSON.Encode(doc)
end

local function ReadEntry(instanceKey, index, entry)
    if type(entry) ~= "table" then return nil, instanceKey .. ": rule " .. index .. " is not a rule" end
    local job = type(entry.job) == "string" and string.upper(entry.job) or nil
    if not job or not CC.IsKnown(job) then
        return nil, instanceKey .. ": unknown job '" .. tostring(entry.job) .. "'"
    end
    local fallback = type(entry.fallback) == "string" and string.upper(entry.fallback) or nil
    local rule, why = Rules.New({
        name = type(entry.name) == "string" and entry.name ~= "" and entry.name or nil,
        npcID = tonumber(entry.npc),
        intent = job,
        rank = tonumber(entry.priority) or index * Rules.RANK_STEP,
        fallback = fallback,
        maxCount = tonumber(entry.maxCount),
        icon = tonumber(entry.mark),
    })
    if not rule then return nil, instanceKey .. ": rule " .. index .. ": " .. why end
    return rule
end

--[[
Returns { [instanceKey] = rule set }, the format version read, or nil and why. Version 1
(Anniversary) keys were zone names; each becomes "legacy:<zone>". Version 2 keys must be
instance keys. A file that is not ours, a newer version, an unknown job, a bad name or two
rules for one mob refuses the whole file.
]]
function Rules.FromJSON(text)
    local doc, err = JSON.Decode(text)
    if not doc then return nil, err end
    if type(doc) ~= "table" or doc.addon ~= "MarkedForDeath" then
        return nil, "that is not a Marked For Death file"
    end
    local version = doc.formatVersion
    if type(version) ~= "number" or version < 1 then return nil, "that file has no format version" end
    if version > Rules.SHARE_VERSION_ROSTERS then return nil, "that file was made by a newer version of the addon" end
    local fileTeam
    if version >= Rules.SHARE_VERSION_ROSTERS and doc.teamId ~= nil then
        if type(doc.teamId) ~= "number" or doc.teamId % 1 ~= 0 or doc.teamId < 1 then
            return nil, "the team id should be a whole number from 1"
        end
        fileTeam = doc.teamId
    end
    local rosters
    if version >= Rules.SHARE_VERSION_ROSTERS and doc.rosters ~= nil then
        if type(doc.rosters) ~= "table" then return nil, "rosters should be a table" end
        rosters = {}
        for _, size in ipairs(Util.SortedKeys(doc.rosters)) do
            if not ns.Roster.IsSize(size) then
                return nil, "'" .. tostring(size) .. "' is not a roster size (10, 20 or 40)"
            end
            local given = doc.rosters[size]
            if fileTeam and type(given) == "table" and given.teamId == nil then
                given.teamId = fileTeam
                if doc.teamName ~= nil then given.teamName = doc.teamName end
            end
            local r, why = ns.Roster.Check(given)
            if not r then return nil, "the " .. size .. " roster: " .. why end
            rosters[size] = r
        end
    end
    if doc.rules == nil and rosters then doc.rules = {} end
    if type(doc.rules) ~= "table" then return nil, "that file has no rules in it" end

    local out = {}
    for _, fileKey in ipairs(Util.SortedKeys(doc.rules)) do
        local instanceKey = fileKey
        if version == 1 then
            instanceKey = "legacy:" .. tostring(fileKey)
        elseif not Rules.IsInstanceKey(fileKey) then
            return nil, "'" .. tostring(fileKey) .. "' is not an instance key"
        end
        local list = doc.rules[fileKey]
        if type(list) ~= "table" then return nil, instanceKey .. ": rules should be a list" end
        local set = {}
        for index, entry in ipairs(list) do
            local rule, why = ReadEntry(instanceKey, index, entry)
            if not rule then return nil, why end
            local key = Rules.Key(rule)
            if set[key] then return nil, instanceKey .. ": two rules for " .. key:sub(3) end
            set[key] = rule
        end
        out[instanceKey] = set
    end
    return out, version, rosters
end

local addonName, ns = ...

--[[
UI_Rules: the Rules tab. The kill order and crowd control jobs for one instance: add a mob
by name, by npc id, from your target or by finding it in the known mobs (Data_Mobs), paste
a whole list, share and load files, and edit many rules at once. Every rule is checked by lane A's Rules; the pure helpers below edit a
rule set they are handed, each with a case in Tests_UI.lua.

Owned by lane G (window and config). Frames are made only inside Build; the ready hook
returns early on IC_HEADLESS.

What the list shows is ns.Comms.ActiveRules(key): your rules, plus, in a group, rules from
other addon users that fill gaps (amber, "from <name>"; the Raid Lead's win). Edits only
ever touch your own saved set (db.rules[key]); a rule from someone else is kept as your own
with "Keep a copy". Every edit calls ns.Comms.RulesChanged() so the group hears of it.

    UIRules.KeyChoices(db, names)      the instance picker's { value, label } list
    UIRules.Items(merged, mine, sources, marks)  list rows in rank order
    UIRules.Grouped(items, groups, view, current)  those rows under a heading per fight
    UIRules.FoundGroups(rows, sections)  Find's rows under the same headings
    UIRules.AddMany(set, rows, intent) many found mobs at once
    UIRules.Add(set, text, intent)     a rule from a typed name or npc id, last in the order
    UIRules.KnownMobs(key, byInstance, likely)  the mobs Find lists, likely ones last and marked
    UIRules.OnePerName(mobs)           copies of one name in one instance as a single row
    UIRules.Search(mobs, query, set)   those whose name or fight holds the typed text; listed
                                       ones marked
    UIRules.Pick(rows, text)           the row Enter adds: the only one, or the exact name
    UIRules.AddMob(set, mob, intent)   a found mob as a rule by name and npc id, last
    UIRules.Move(set, keys, dir, within)  moves the chosen rules one place up (-1) or down (+1)
    UIRules.Apply(set, keys, field, value)  job, icon, fallback or max count for many rules
    UIRules.Sort(rows, column, ascending, place)  Find's rows by a column, blanks last
    UIRules.FightOf(row)               the fight a found mob belongs to; a boss's own name
    UIRules.Delete(set, keys)
    UIRules.Paste(set, rules)          a pasted list goes on top in its order; the rest follow
    UIRules.Import(byKey, loaded)      a loaded file merged in; matches updated, nothing deleted
    UIRules.MoveLegacy(byKey, from, to) an Anniversary zone's rules moved under an instance
    UIRules.NpcFromGuid(guid)          the npc id in a creature GUID, or nil
    UIRules.Note(view)                 the line above the list

Layout, px from the page top: picker and file buttons 0, add row 30, selection toolbar 60
(all 22 high), note 90, then the list (header row above its scroll) from 110 to the page's
bottom. Paste, Share and Load swap the list for a text area in the same rectangle, with its
own buttons in the note's row, so nothing is ever drawn over the list. Find swaps it the
same way for the known mobs, narrowed as you type in the add box. Typing two letters that
match a known mob opens it by itself, and clearing the box closes it again.
]]

ns.UIRules = ns.UIRules or {}
local UIRules = ns.UIRules
local Rules, CC, Seats = ns.Rules, ns.CC, ns.Seats

local W = LibStub("LibICWidgets-1.0")
local Util = LibStub("LibICUtil-1.0")
local Restrict = LibStub("LibICRestrict-1.0")

local ROW1, ROW2, ROW3, NOTE_TOP, LIST_TOP = 0, 30, 60, 90, 110   -- px from the page top
local HERE = "here"    -- the picker value that follows where the player is

--------------------------------------------------------------------------------
-- Pure
--------------------------------------------------------------------------------

-- Raids only: a dungeon's rules still work there, and show under "Where I am" inside it.
function UIRules.KeyChoices(db, names, pending)
    local out = { { HERE, "Where I am" } }
    local seen, rest = {}, {}
    local function Add(key)
        -- A saved pending set of an instance that now has an id is offered as that id: it
        -- is filed there at the next RuleAdopt.Sync, so the name entry would be stale.
        key = ns.UI.KnownKey(key, names)
        if type(key) ~= "string" or seen[key] or not Rules.IsInstanceKey(key) then return end
        local id = ns.Instances.IdFromKey(key)
        if id and not ns.Instances.IsRaid(id, names or {}) then return end
        seen[key] = true
        rest[#rest + 1] = { key, ns.UI.KeyLabel(key, names) }
    end
    Add("open")
    for key in pairs(db and db.rules or {}) do Add(key) end
    for id in pairs(names or {}) do
        if type(id) == "number" then Add("i:" .. id) end
    end
    -- Instances known by name only (raids not open yet): rules made now move to the real
    -- instance the first time anyone with them walks in.
    pending = pending or (ns.Instances and ns.Instances.pending) or {}
    for _, entry in ipairs(pending) do
        if type(entry) == "table" and entry.kind ~= "party" then Add(Rules.PendingKey(entry.name)) end
    end
    table.sort(rest, function(a, b)
        -- The open world first, then instances by name, then ones not open yet, Anniversary
        -- leftovers last.
        local function Group(key)
            if key == "open" then return 0 end
            if Rules.IsLegacy(key) then return 3 end
            if Rules.IsPending(key) then return 2 end
            return 1
        end
        local ao, bo = Group(a[1]), Group(b[1])
        if ao ~= bo then return ao < bo end
        return a[2] < b[2]
    end)
    for _, choice in ipairs(rest) do out[#out + 1] = choice end
    return out
end

-- merged: the set shown; mine: your saved set (or nil); sources: { [key] = owner }.
-- marks: MarkButtons.Marks' answer, or nil. Returns { { key, rule, pos, mine, from, icon,
-- why }, ... } in rank order. `from` is set only for a rule that is not yours; `why` only for
-- one that gets no icon.
function UIRules.Items(merged, mine, sources, marks)
    local _, ranked = Rules.Ranked(merged or {})
    local out = {}
    for i, entry in ipairs(ranked) do
        local isMine = mine ~= nil and mine[entry.key] ~= nil
        local mark = marks and marks[entry.key] or {}
        out[i] = {
            key = entry.key, rule = entry.rule, pos = i, mine = isMine,
            from = (not isMine) and (sources and sources[entry.key] or entry.rule.from or "someone else") or nil,
            icon = mark.icon, why = mark.why,
        }
    end
    return out
end

local VIEW_KINDS = {
    boss = { boss = true },
    trash = { trash = true, other = true },
}
UIRules.VIEWS = { { "fight", "By fight" }, { "order", "Kill order" }, { "boss", "Bosses" }, { "trash", "Trash" } }

--[[
items: Items' answer. groups: MarkButtons.Groups' answer. view: a value of UIRules.VIEWS;
"order" is one list. current: the id of the section Mark pack holds, or nil. A place without
sections is one list whatever the view. Returns the rows to show: headings { header = true,
section, keys, count, presses, current } each followed by its rules, copied from items with pos counted
inside the section and its own icon, why, press and presses. A rule can be under two headings.
]]
function UIRules.Grouped(items, groups, view, current)
    local byKey, out = {}, {}
    for _, item in ipairs(items) do byKey[item.key] = item end
    local function Row(group, key, pos)
        local item = byKey[key]
        if not item then return nil end
        local mark, row = group.marks[key] or {}, {}
        for k, v in pairs(item) do row[k] = v end
        row.pos, row.icon, row.why, row.press = pos, mark.icon, mark.why, mark.press
        row.presses, row.section = #group.presses.pages, group.section
        return row
    end
    if view == "order" or not (groups[1] and groups[1].section) then
        local seen = {}
        for _, group in ipairs(groups) do
            for _, key in ipairs(group.keys) do
                if not seen[key] then seen[key] = Row(group, key, byKey[key] and byKey[key].pos) end
            end
        end
        for i, item in ipairs(items) do out[i] = seen[item.key] or item end
        return out
    end
    local kinds = VIEW_KINDS[view]
    for _, group in ipairs(groups) do
        if not kinds or kinds[group.section.kind] then
            out[#out + 1] = { header = true, section = group.section, keys = group.keys, count = #group.keys,
                presses = #group.presses.pages,
                current = group.section.id == current }
            for i, key in ipairs(group.keys) do out[#out + 1] = Row(group, key, i) end
        end
    end
    return out
end

local function MaxRank(set)
    local top = 0
    for _, rule in pairs(set) do
        if type(rule) == "table" and type(rule.rank) == "number" and rule.rank > top then top = rule.rank end
    end
    return top
end

-- text: a mob name as the game shows it, or an npc id. Returns the new key, or nil and why.
function UIRules.Add(set, text, intent)
    local trimmed = Util.Trim(tostring(text or ""))
    local id = trimmed:match("^%d+$") and tonumber(trimmed)
    local rule, why = Rules.New({
        name = (not id) and trimmed or nil, npcID = id or nil, intent = intent or "KILL",
        rank = MaxRank(set) + Rules.RANK_STEP, from = "me",
    })
    if not rule then return nil, why end
    local key = Rules.Key(rule)
    if set[key] or Rules.Match(set, rule) then return nil, trimmed .. " is already in this list" end
    set[key] = rule
    return key
end

-- The mobs Find lists for a key: an instance's own (Mobs.ForInstance) and then its likely
-- ones (Mobs.Likely, each with `likely` set), or, for anything else (the open world, a raid
-- not open yet), every instance's, each with `instance` set, by name with the likely ones
-- after the known. byInstance and likely default to Data_Mobs.
function UIRules.KnownMobs(key, byInstance, likely)
    local Mobs = ns.Mobs
    byInstance = byInstance or (Mobs and Mobs.byInstance) or {}
    likely = likely or (Mobs and Mobs.likelyByInstance) or {}
    local id = type(key) == "string" and tonumber(key:match("^i:(%d+)$"))
    if id then
        local out = Mobs.ForInstance(id, byInstance)
        for _, mob in ipairs(Mobs.Likely(id, likely, byInstance)) do out[#out + 1] = mob end
        return UIRules.OnePerName(out)
    end
    local out = {}
    for instance, mobs in pairs(byInstance) do
        for npc, entry in pairs(mobs) do
            out[#out + 1] = { id = npc, name = entry.name, boss = entry.boss == true, instance = instance,
                creature = entry.creature, fight = entry.fight }
        end
    end
    for instance in pairs(likely) do
        for _, mob in ipairs(Mobs.Likely(instance, likely, byInstance)) do
            mob.instance = instance
            out[#out + 1] = mob
        end
    end
    table.sort(out, function(a, b)
        if (a.likely == true) ~= (b.likely == true) then return not a.likely end
        if a.name ~= b.name then return a.name < b.name end
        if a.instance ~= b.instance then return a.instance < b.instance end
        return a.id < b.id
    end)
    return UIRules.OnePerName(out)
end

local function Join(have, more)
    if not more or have == more then return have end
    if not have then return more end
    for part in have:gmatch("[^,]+") do
        if Util.Trim(part) == more then return have end
    end
    return have .. ", " .. more
end

--[[
mobs: a mob list. A raid has several npcs of one name (three Blackthorne Sentinels), and a
rule names a mob, so they are one row: the first of them, a boss if any is, with every
creature type and fight the copies have. add is true when every copy belongs to a fight.
]]
function UIRules.OnePerName(mobs)
    local out, at = {}, {}
    for _, mob in ipairs(mobs) do
        local key = (mob.instance or 0) .. ":" .. tostring(mob.name):lower()
        local row = at[key]
        if not row then
            row = {}
            for k, v in pairs(mob) do row[k] = v end
            row.add = mob.fight ~= nil and mob.boss ~= true or nil
            at[key] = row
            out[#out + 1] = row
        else
            if mob.boss and not row.boss then row.boss, row.id = true, mob.id end
            row.creature = Join(row.creature, mob.creature)
            row.fight = Join(row.fight, mob.fight)
            if not mob.fight or row.boss then row.add = nil end
        end
    end
    return out
end

-- mobs: KnownMobs' list. Returns the ones whose name or fight holds query (any case, plain
-- text, empty matches all), each with `added` when set already has a rule for that mob.
function UIRules.Search(mobs, query, set)
    local want = Util.Trim(tostring(query or "")):lower()
    local out = {}
    for _, mob in ipairs(mobs or {}) do
        if type(mob.name) == "string" and (want == "" or mob.name:lower():find(want, 1, true)
            or (mob.fight and mob.fight:lower():find(want, 1, true))) then
            out[#out + 1] = {
                id = mob.id, name = mob.name, boss = mob.boss == true, instance = mob.instance,
                likely = mob.likely == true, creature = mob.creature, fight = mob.fight, add = mob.add == true,
                added = false,
            }
        end
    end
    if set then
        -- One pass over the set for all rows, not one per row: this runs on every key typed.
        local probes = {}
        for i, row in ipairs(out) do probes[i] = { key = i, npcID = row.id, name = row.name } end
        for i in pairs(Rules.Resolve(set, probes)) do out[i].added = true end
    end
    return out
end

function UIRules.FightOf(row)
    return row.fight or (row.boss and row.name) or nil
end

-- rows: Search's. sections: Mobs.Sections' answer. Returns rows under a heading for each
-- section that has any, in the order they are killed there: { header = true, name, rows,
-- left = how many are not in the list yet }. The "maybe" mobs come last, under their own.
function UIRules.FoundGroups(rows, sections)
    local byName, out, maybe = {}, {}, {}
    for _, row in ipairs(rows) do
        if row.likely then maybe[#maybe + 1] = row else byName[row.name:lower()] = row end
    end
    local function Group(name, list)
        if #list == 0 then return end
        local left = 0
        for _, row in ipairs(list) do if not row.added then left = left + 1 end end
        out[#out + 1] = { header = true, name = name, rows = list, left = left }
        for _, row in ipairs(list) do out[#out + 1] = row end
    end
    for _, section in ipairs(sections) do
        local list = {}
        for _, name in ipairs(section.names) do
            if byName[name] then list[#list + 1] = byName[name] end
        end
        Group(section.name, list)
    end
    Group("Maybe here, not seen yet", maybe)
    return out
end

-- rows: Search's rows (headings are passed over). Adds a rule for each one not in set, last
-- and in this order. Returns how many were added.
function UIRules.AddMany(set, rows, intent)
    local added = 0
    for _, row in ipairs(rows) do
        if not row.header and not row.added and UIRules.AddMob(set, row, intent) then added = added + 1 end
    end
    return added
end

local KIND_ORDER = { boss = "1", add = "2", maybe = "4" }   -- 3 is the rest, plain trash

-- rows: Search's, sorted in place and returned. column: a key of Find's columns; ascending:
-- false for Z to A. A row with nothing in that column goes last either way. Equal rows keep
-- a boss above its adds, then go by name. place(row): the "where" text of a row that has an
-- instance.
function UIRules.Sort(rows, column, ascending, place)
    local function Value(row)
        local v
        if column == "boss" then
            v = row.boss and KIND_ORDER.boss or row.add and KIND_ORDER.add or row.likely and KIND_ORDER.maybe or "3"
        elseif column == "creature" then
            v = row.creature
        elseif column == "where" then
            v = row.instance and place and place(row) or UIRules.FightOf(row)
        elseif column == "state" then
            v = row.added and "in list" or nil
        else
            v = row.name
        end
        return v and v ~= "" and v:lower() or nil
    end
    local at = {}
    for i, row in ipairs(rows) do at[row] = { value = Value(row), index = i } end
    table.sort(rows, function(a, b)
        local av, bv = at[a].value, at[b].value
        if (av == nil) ~= (bv == nil) then return av ~= nil end
        if av ~= bv then
            if ascending == false then return av > bv end
            return av < bv
        end
        if a.boss ~= b.boss then return a.boss == true end
        local an, bn = a.name:lower(), b.name:lower()
        if an ~= bn then return an < bn end
        return at[a].index < at[b].index
    end)
    return rows
end

-- rows: Search's. The one Enter adds: the only match, or the one named exactly text.
function UIRules.Pick(rows, text)
    if #rows == 1 then return rows[1] end
    local want = Util.Trim(tostring(text or "")):lower()
    for _, row in ipairs(rows) do
        if row.name:lower() == want then return row end
    end
    return nil
end

-- mob: one of Search's rows. A rule by name and npc id, last in the order. Returns the
-- new key, or nil and why.
function UIRules.AddMob(set, mob, intent)
    local rule, why = Rules.New({
        name = mob and mob.name, npcID = mob and mob.id, intent = intent or "KILL",
        rank = MaxRank(set) + Rules.RANK_STEP, from = "me",
    })
    if not rule then return nil, why end
    if Rules.Match(set, rule) then return nil, tostring(mob.name) .. " is already in this list" end
    local key = Rules.Key(rule)
    set[key] = rule
    return key
end

local function Ordered(set)
    return (Rules.Ranked(set))
end

-- keys: { [key] = true }. Moves every chosen rule one place, keeping their order among
-- themselves, then renumbers 10, 20, 30 ... within: the keys of one section, to move past the
-- next rule of that fight, not past one of another fight; nil for the whole list. Returns
-- whether anything moved.
function UIRules.Move(set, keys, dir, within)
    local _, ranked = Rules.Ranked(set)
    local inside
    if within then
        inside = {}
        for _, key in ipairs(within) do inside[key] = true end
    end
    local whole, list, places = {}, {}, {}
    for i, entry in ipairs(ranked) do
        whole[i] = entry.key
        if not inside or inside[entry.key] then
            list[#list + 1] = entry.key
            places[#places + 1] = i
        end
    end
    local moved = false
    local from, to, step = 1, #list, 1
    if dir > 0 then from, to, step = #list, 1, -1 end
    for i = from, to, step do
        local j = i + (dir > 0 and 1 or -1)
        if keys[list[i]] and list[j] and not keys[list[j]] then
            list[i], list[j] = list[j], list[i]
            moved = true
        end
    end
    local rules = {}
    for i, key in ipairs(list) do whole[places[i]] = key end
    for i, key in ipairs(whole) do rules[i] = set[key] end
    Rules.Renumber(rules)
    return moved
end

-- field: "intent" (a job, which ends a mark of its own), "icon" (that mark), "fallback" (false or "none" clears it) or "maxCount" (nil clears it).
-- A rule the change would make invalid is left as it was. Returns changed, refused.
function UIRules.Apply(set, keys, field, value)
    local changed, refused = 0, 0
    for _, key in ipairs(Util.SortedKeys(keys)) do
        local rule = set[key]
        if type(rule) == "table" then
            local fields = Util.DeepCopy(rule)
            if field == "fallback" and (value == false or value == "none") then
                fields.fallback = nil
            else
                fields[field] = value
            end
            if field == "intent" then fields.icon = nil end
            if field == "icon" and value and fields.intent == "IGNORE" then fields.intent = "KILL" end
            local fresh = Rules.New(fields)
            if fresh then
                rule.intent, rule.fallback, rule.maxCount = fresh.intent, fresh.fallback, fresh.maxCount
                rule.icon = fresh.icon
                changed = changed + 1
            else
                refused = refused + 1
            end
        end
    end
    return changed, refused
end

function UIRules.Delete(set, keys)
    local n = 0
    for key in pairs(keys) do
        if set[key] ~= nil then
            set[key] = nil
            n = n + 1
        end
    end
    if n > 0 then Rules.Renumber(Ordered(set)) end
    return n
end

-- rules: Rules.ParseBulk's answer, best first. Mobs already listed take the pasted job and
-- place; new ones are added; rules the paste did not name keep their order below it.
-- Returns added, updated.
function UIRules.Paste(set, rules)
    local added, updated = 0, 0
    local pasted, order = {}, {}
    for _, rule in ipairs(rules or {}) do
        local _, key = Rules.Match(set, rule)
        if key then
            set[key].intent, set[key].icon = rule.intent, rule.icon
            updated = updated + 1
        else
            key = Rules.Key(rule)
            rule.from = "me"
            set[key] = rule
            added = added + 1
        end
        if not pasted[key] then
            pasted[key] = true
            order[#order + 1] = set[key]
        end
    end
    for _, rule in ipairs(Ordered(set)) do
        if not pasted[Rules.Key(rule) or ""] then order[#order + 1] = rule end
    end
    Rules.Renumber(order)
    return added, updated
end

-- byKey: db.rules. loaded: Rules.FromJSON's answer. A rule for a mob already listed takes
-- the file's job, mark, priority, fallback and max count; new ones are added; nothing is deleted.
-- Returns instances, added, updated.
function UIRules.Import(byKey, loaded)
    local instances, added, updated = 0, 0, 0
    for _, key in ipairs(Util.SortedKeys(loaded or {})) do
        instances = instances + 1
        if type(byKey[key]) ~= "table" then byKey[key] = {} end
        local set = byKey[key]
        for _, rkey in ipairs(Util.SortedKeys(loaded[key])) do
            local rule = loaded[key][rkey]
            local _, have = Rules.Match(set, rule)
            if have then
                local mine = set[have]
                mine.intent, mine.rank, mine.fallback, mine.maxCount = rule.intent, rule.rank, rule.fallback, rule.maxCount
                mine.icon = rule.icon
                updated = updated + 1
            else
                rule.from = "me"
                set[rkey] = rule
                added = added + 1
            end
        end
        Rules.Renumber(Ordered(set))
    end
    return instances, added, updated
end

-- Moves an Anniversary zone's rules ("legacy:<zone>") under a Forever instance key. Rules
-- already there win. Returns how many came across, or nil and why.
function UIRules.MoveLegacy(byKey, from, to)
    if not Rules.IsLegacy(from) then return nil, "only Anniversary rules move this way" end
    if not Rules.IsInstanceKey(to) or Rules.IsLegacy(to) or to == "open" then
        return nil, "go inside the instance these rules are for first"
    end
    local merged, added = Rules.Merge(byKey[to] or {}, byKey[from] or {}, "me")
    local rules = Ordered(merged)
    -- What was already here stays on top; what came across follows in its own order.
    Rules.Renumber(rules)
    byKey[to] = merged
    byKey[from] = nil
    return added
end

-- "Creature-0-1-2-3-4294-0000ABCD" -> 4294. Players, pets and anything else -> nil.
function UIRules.NpcFromGuid(guid)
    if type(guid) ~= "string" then return nil end
    local kind, id = guid:match("^(%a+)%-%d+%-%d+%-%d+%-%d+%-(%d+)%-")
    if kind ~= "Creature" and kind ~= "Vehicle" then return nil end
    return tonumber(id)
end

-- view = { key, label, items, selected, legacy }. Returns text and its colour role.
function UIRules.Note(view)
    view = view or {}
    if view.legacy then
        return "From an Anniversary file, not a Forever instance. Stand in the instance they are for "
            .. "and press Move here.", "warn"
    end
    if Rules.IsPending(view.key) then
        local n = #(view.items or {})
        if n == 0 then
            return "No rules for " .. tostring(Rules.PendingName(view.key)) .. " yet. Rules made here move to it "
                .. "the first time you go in.", "textDim"
        end
        return n .. " " .. Util.Plural(n, "rule") .. " for an instance that is not open yet. "
            .. "They move to it the first time you go in.", "textDim"
    end
    -- Headings are not rules, and a rule under two fights is still one.
    local total, theirs, unmarked, seen, bare = 0, 0, 0, {}, {}
    for _, item in ipairs(view.items or {}) do
        if not item.header then
            local key = item.key or item
            if not seen[key] then
                seen[key] = true
                total = total + 1
                if not item.mine then theirs = theirs + 1 end
            end
            if item.why and not bare[key] then
                bare[key] = true
                unmarked = unmarked + 1
            end
        end
    end
    if total == 0 then
        if view.hidden then return "None of these rules are in this view. Pick By fight to see them all.", "textDim" end
        return "No rules for " .. tostring(view.label) .. " yet: add a mob above, or press Find.", "textDim"
    end
    local text = total .. " " .. Util.Plural(total, "rule") .. ", top first"
    if theirs > 0 then text = text .. "; " .. theirs .. " from the group in amber (yours win)" end
    if (view.selected or 0) > 0 then text = text .. "; " .. view.selected .. " chosen" end
    if unmarked > 0 then
        return text .. "; " .. unmarked .. (unmarked == 1 and " gets" or " get") .. " no mark (hover to see why).", "warn"
    end
    return text .. ".", "textDim"
end

--------------------------------------------------------------------------------
-- The page
--------------------------------------------------------------------------------

local page
local controls = {}
local foundRows = {}     -- what Find shows, without its headings
local chosen = {}        -- { [key] = section id, or true in one list }: session state, cleared when the instance changes
local shownKey
local mode = "list"      -- "list" | "paste" | "share" | "load" | "find"
local autoFind = false   -- Find was opened by typing, so it closes with the text
local SetMode            -- set below; adding a mob closes a Find that typing opened

local function Saved()
    local cdb = ns.cdb
    if type(cdb.windows) ~= "table" then cdb.windows = {} end
    if type(cdb.windows.main) ~= "table" then cdb.windows.main = {} end
    return cdb.windows.main
end

local function Picked()
    local v = Saved().rulesKey
    if type(v) ~= "string" or v == "" then return HERE end
    -- A dungeon picked before the list was raids only.
    local id = ns.Instances.IdFromKey(v)
    if id and not ns.Instances.IsRaid(id) then return HERE end
    return v
end

local function Key()
    local v = Picked()
    if v == HERE then return (ns.UI.Here()) end
    return v
end

local function Label(key)
    return ns.UI.KeyLabel(key, ns.Instances and ns.Instances.list)
end

-- Your own set for the key, made when `create` and missing.
local function Mine(key, create)
    local rules = ns.db.rules
    if type(rules[key]) ~= "table" then
        if not create then return nil end
        rules[key] = {}
    end
    return rules[key]
end

local function Shown(key)
    if Rules.IsLegacy(key) or not (ns.Comms and ns.Comms.ActiveRules) then
        return Mine(key, false) or {}, {}
    end
    local ok, merged, sources = pcall(ns.Comms.ActiveRules, key)
    if not ok or type(merged) ~= "table" then return Mine(key, false) or {}, {} end
    return merged, sources or {}
end

local function Count(t)
    local n = 0
    for _ in pairs(t) do n = n + 1 end
    return n
end

local function Changed(key)
    local set = ns.db.rules[key]
    if type(set) == "table" and next(set) == nil then ns.db.rules[key] = nil end
    if ns.Comms and ns.Comms.RulesChanged then pcall(ns.Comms.RulesChanged) end
    if ns.RuleAdopt and ns.RuleAdopt.Sync then pcall(ns.RuleAdopt.Sync) end
    ns.UI.Changed("rules", key)
    UIRules.Refresh()
end

local function Say(text)
    ns.Print(text)
end

local function Tip(frame, title, ...)
    local lines = { ... }
    W.Tooltip(frame, function(tip)
        tip:AddLine(title)
        for _, line in ipairs(lines) do tip:AddLine(line, 1, 1, 1, true) end
    end)
end

-- The jobs this instance's plan can carry, plus Never mark. A rule holding any other job
-- would silently fall back mid-pull.
local function JobChoices(key)
    local out = {}
    for _, intent in ipairs(CC.Pickable((Seats.PlanFor(ns.db, key)))) do
        out[#out + 1] = { intent, CC.INTENTS[intent].label }
    end
    return out
end

local function FallbackChoices()
    local out = { { "none", "No fallback" } }
    for _, intent in ipairs(CC.ORDER) do
        local def = CC.INTENTS[intent]
        if intent ~= "IGNORE" and not def.hidden then out[#out + 1] = { intent, "Else " .. def.label } end
    end
    return out
end

local function JobText(rule)
    if rule.icon then return "Mark only" end
    local def = CC.INTENTS[rule.intent]
    return def and def.label or tostring(rule.intent)
end

--------------------------------------------------------------------------------
-- Editing
--------------------------------------------------------------------------------

local function ChosenMine(key)
    local mine = Mine(key, false) or {}
    local keys, n = {}, 0
    for k in pairs(chosen) do
        if mine[k] then
            keys[k] = true
            n = n + 1
        end
    end
    return keys, n
end

local function EditChosen(fn)
    local key = Key()
    local keys, n = ChosenMine(key)
    if n == 0 then
        Say("choose your own rules in the list first (a rule from the group needs Keep a copy).")
        return
    end
    fn(Mine(key, true), keys, n)
    Changed(key)
end

-- Up and Down: inside its own fight for a rule chosen under a heading.
local function MoveChosen(dir)
    EditChosen(function(set, keys)
        local bySection = {}
        for key in pairs(keys) do
            local id = chosen[key]
            bySection[id] = bySection[id] or {}
            bySection[id][key] = true
        end
        for _, item in ipairs(controls.list:GetItems()) do
            local some = item.header and bySection[item.section.id]
            if some then UIRules.Move(set, some, dir, item.keys) end
        end
        if bySection[true] then UIRules.Move(set, bySection[true], dir) end
    end)
end

local function AddTyped()
    local key = Key()
    if Rules.IsLegacy(key) then
        Say("rules cannot be added to an Anniversary leftover; pick an instance first.")
        return
    end
    local text = controls.addBox:GetText()
    local rkey, why = UIRules.Add(Mine(key, true), text, controls.addJob:GetValue() or "KILL")
    if not rkey then
        Say("not added: " .. tostring(why) .. ".")
        if next(ns.db.rules[key]) == nil then ns.db.rules[key] = nil end
        return
    end
    controls.addBox:SetText("")
    Say("added " .. rkey:sub(rkey:find(":") + 1) .. " to " .. Label(key) .. ", last in the order.")
    Changed(key)
    if autoFind then SetMode("list") end
end

-- The target's name and npc id, each only when the client lets us read it.
local function TargetFacts()
    if type(UnitGUID) ~= "function" or type(UnitName) ~= "function" then return nil, "the target is not readable" end
    local okG, guid = pcall(UnitGUID, "target")
    local okN, name = pcall(UnitName, "target")
    guid = okG and Restrict.Readable(guid) or nil
    name = okN and Restrict.Readable(name) or nil
    if guid == nil and name == nil then return nil, "no target, or its name is hidden here" end
    local id = UIRules.NpcFromGuid(guid)
    if not id and type(guid) == "string" then return nil, "that target is not a mob" end
    return { name = type(name) == "string" and name or nil, npcID = id }
end

local function AddTarget()
    local key = Key()
    if Rules.IsLegacy(key) then
        Say("rules cannot be added to an Anniversary leftover; pick an instance first.")
        return
    end
    local facts, why = TargetFacts()
    if not facts then
        Say("not added: " .. why .. ". Type the name instead.")
        return
    end
    local set = Mine(key, true)
    local rule, err = Rules.New({
        name = facts.name, npcID = facts.npcID, intent = controls.addJob:GetValue() or "KILL",
        rank = MaxRank(set) + Rules.RANK_STEP, from = "me",
    })
    if not rule then
        Say("not added: " .. tostring(err) .. ".")
    elseif Rules.Match(set, rule) then
        Say((facts.name or ("npc " .. tostring(facts.npcID))) .. " is already in this list.")
    else
        set[Rules.Key(rule)] = rule
        Say("added " .. (facts.name or ("npc " .. facts.npcID)) .. " to " .. Label(key) .. ", last in the order.")
    end
    Changed(key)
end

local function KeepCopies()
    local key = Key()
    local merged = Shown(key)
    local mine = Mine(key, true)
    local n = 0
    for k in pairs(chosen) do
        if merged[k] and not mine[k] then
            local copy = Util.DeepCopy(merged[k])
            copy.from = "me"
            copy.rank = MaxRank(mine) + Rules.RANK_STEP
            mine[k] = copy
            n = n + 1
        end
    end
    if n == 0 then Say("choose a rule from the group (amber) first.") end
    Changed(key)
end

--------------------------------------------------------------------------------
-- Text modes: paste, share, load
--------------------------------------------------------------------------------

local SHARE_HINT = "Your rules for every instance, as a file. Ctrl+C copies the selection."
local PASTE_HINT = "One mob per line, best first; \"= sheep\" sets a job, \"= moon\" a mark; -- starts a comment."
local LOAD_HINT = "Paste a shared file, then Load. Matches are updated, nothing is deleted."

function SetMode(m)
    mode = m
    autoFind = false
    local text = m == "paste" or m == "share" or m == "load"
    local go = m == "paste" or m == "load"
    controls.list:SetShown(m == "list")
    controls.note:SetShown(m == "list")
    controls.area:SetShown(text)
    controls.found:SetShown(m == "find")
    controls.textBar:SetShown(m ~= "list")
    controls.go:SetShown(go)
    controls.allTrash:SetShown(m == "find" and ns.Mobs.Sections(ns.Instances.IdFromKey(Key())) ~= nil)
    controls.hint:SetPoint("RIGHT", m == "find" and controls.allTrash or controls.textBar, m == "find" and "LEFT" or "RIGHT",
        m == "find" and -8 or 0, 0)
    controls.back:ClearAllPoints()
    if go then
        controls.back:SetPoint("LEFT", controls.go, "RIGHT", 6, 0)
    else
        controls.back:SetPoint("LEFT", controls.textBar, "LEFT", 0, 0)
    end
    controls.findButton:SetLabel(m == "find" and "Close find" or "Find")
    -- The selection toolbar acts on the rules list, so it shows only with it.
    for _, control in ipairs(controls.toolbar) do control:SetShown(m == "list") end
    if m == "find" and not (InCombatLockdown and InCombatLockdown()) then controls.addBox:SetFocus() end
    if m == "paste" then
        controls.go:SetLabel("Add all")
        controls.hint:SetText(PASTE_HINT)
        controls.area:SetText("")
    elseif m == "load" then
        controls.go:SetLabel("Load")
        controls.hint:SetText(LOAD_HINT)
        controls.area:SetText("")
    elseif m == "share" then
        local text2, why = Rules.ToJSON(ns.db.rules, { note = "Marked For Death rules" })
        controls.hint:SetText(SHARE_HINT)
        controls.area:SetText(text2 or ("could not write the file: " .. tostring(why)))
        controls.area:SelectAll()
    end
    if not text then controls.area.edit:ClearFocus() end
    UIRules.Refresh()
end

-- A row of the Find list clicked: that mob, by name and npc id, with the add row's job.
local function AddFound(row)
    local key = Key()
    if Rules.IsLegacy(key) then
        Say("rules cannot be added to an Anniversary leftover; pick an instance first.")
        return
    end
    if row.added then
        Say(row.name .. " is already in this list.")
        return
    end
    local rkey, why = UIRules.AddMob(Mine(key, true), row, controls.addJob:GetValue() or "KILL")
    if not rkey then
        Say("not added: " .. tostring(why) .. ".")
        if next(ns.db.rules[key]) == nil then ns.db.rules[key] = nil end
        return
    end
    -- One creature type only: copies of two types may well include one the job works on.
    local ok, reason = CC.CanApply(controls.addJob:GetValue() or "KILL", row.creature)
    Say("added " .. row.name .. " to " .. Label(key) .. ", last in the order."
        .. (ok and "" or " Note: " .. reason .. "."))
    Changed(key)
    -- The box reports only typing, so emptying it here does not close Find by itself.
    if autoFind then
        controls.addBox:SetText("")
        SetMode("list")
    end
end

-- rows: Find's, several at once. what: "Trash before Bandalar", for the chat line.
local function AddFoundMany(rows, what)
    local key, job = Key(), controls.addJob:GetValue() or "KILL"
    local wrong = 0
    for _, row in ipairs(rows) do
        if not row.header and not row.added and not CC.CanApply(job, row.creature) then wrong = wrong + 1 end
    end
    local added = UIRules.AddMany(Mine(key, true), rows, job)
    if added == 0 then
        Say("nothing to add: " .. what .. " is in this list already.")
    else
        Say(string.format("%s: %d %s added to %s as %s.%s", what, added, Util.Plural(added, "mob"), Label(key),
            CC.INTENTS[job].label, wrong > 0 and (" Note: " .. wrong .. " cannot take that job.") or ""))
    end
    Changed(key)
end

local function AddAllTrash()
    local key = Key()
    local sections = ns.Mobs.Sections(ns.Instances.IdFromKey(key))
    if not sections then return end
    local trash = {}
    for _, section in ipairs(sections) do
        if section.kind == "trash" then trash[#trash + 1] = section end
    end
    local rows = {}
    for _, row in ipairs(UIRules.FoundGroups(UIRules.Search(UIRules.KnownMobs(key), "", (Shown(key))), trash)) do
        if not row.header and not row.likely then rows[#rows + 1] = row end
    end
    AddFoundMany(rows, "all trash")
end

-- The Find list and its line, for the picked key and what the add box holds.
local function RefreshFound(key)
    local merged = Shown(key)
    local known = UIRules.KnownMobs(key)
    local rows = UIRules.Search(known, controls.addBox:GetText(), merged)
    local sort = Saved().foundSort
    if type(sort) == "table" and type(sort.key) == "string" then
        UIRules.Sort(rows, sort.key, sort.up ~= false, function(row) return Label("i:" .. row.instance) end)
        controls.found:SetSortMark(sort.key, sort.up ~= false)
    else
        controls.found:SetSortMark(nil)
    end
    foundRows = rows
    local sections = type(sort) ~= "table" and ns.Mobs.Sections(ns.Instances.IdFromKey(key))
    controls.found:SetItems(sections and UIRules.FoundGroups(rows, sections) or rows)
    local where = (type(key) == "string" and key:match("^i:%d+$")) and Label(key) or "every instance"
    if #known == 0 then
        controls.hint:SetText("No mobs known for " .. where .. " yet. Type the name and press Add.")
    else
        local maybe = 0
        for _, mob in ipairs(known) do if mob.likely then maybe = maybe + 1 end end
        controls.hint:SetText(string.format("%d of %d mobs in %s%s. Click one%s to add it.",
            #rows, #known, where, maybe > 0 and string.format(" (%d maybe)", maybe) or "",
            sections and ", or a heading," or ""))
    end
end

-- A click on one of Find's headers: A to Z, then Z to A, then back to bosses first.
local function SortFound(column)
    local sort = Saved().foundSort
    if type(sort) ~= "table" or sort.key ~= column then
        Saved().foundSort = { key = column, up = true }
    elseif sort.up ~= false then
        sort.up = false
    else
        Saved().foundSort = nil
    end
    controls.found:ScrollTo(0)
    RefreshFound(Key())
end

-- The add box changed. In the list, two letters that match a known mob open Find by itself;
-- Find opened that way closes when the box is emptied or nothing matches, so a name nobody
-- knows is still typed and added as before.
local function AutoFind(text)
    if mode ~= "list" and mode ~= "find" then return end
    if mode == "find" and not autoFind then
        RefreshFound(Key())
        return
    end
    local key = Key()
    local typed = Util.Trim(text or "")
    local open = #typed >= 2 and not typed:match("^%d+$") and not Rules.IsLegacy(key)
        and #UIRules.Search(UIRules.KnownMobs(key), typed) > 0
    if open and mode == "list" then
        SetMode("find")
        autoFind = true
    elseif not open and mode == "find" then
        SetMode("list")
    elseif open then
        RefreshFound(key)
    end
end

local function Go()
    if mode == "paste" then
        local key = Key()
        if Rules.IsLegacy(key) then
            Say("pick an instance first; an Anniversary leftover takes no new rules.")
            return
        end
        local rules, why = Rules.ParseBulk(controls.area:GetText())
        if not rules then
            Say("nothing added: " .. tostring(why) .. ".")
            return
        end
        local added, updated = UIRules.Paste(Mine(key, true), rules)
        Say(string.format("%s: %d added, %d updated.", Label(key), added, updated))
        Changed(key)
        SetMode("list")
    elseif mode == "load" then
        local loaded, why, rosters = Rules.FromJSON(controls.area:GetText())
        if not loaded then
            Say("nothing loaded: " .. tostring(why) .. ".")
            return
        end
        local zones, added, updated = UIRules.Import(ns.db.rules, loaded)
        if zones > 0 or not rosters then
            Say(string.format("loaded %d %s: %d added, %d updated. Roles are set on the Roles tab.",
                zones, Util.Plural(zones, "instance"), added, updated))
        end
        if rosters and ns.UIRoster then
            -- why is the format version here; rosters came in a v4 file.
            local now = ns.UIRoster.Import(ns.db, rosters, function(sizes, replace)
                local which = table.concat(sizes, ", ") .. " " .. Util.Plural(#sizes, "roster")
                W.Confirm("Replace your " .. which .. " with the file's?", function()
                    replace()
                    Say("loaded the " .. which .. ".")
                    ns.UI.Changed("roster")
                end)
            end)
            for _, size in ipairs(now) do Say("loaded the " .. size .. " roster.") end
            ns.UI.Changed("roster")
        end
        for key in pairs(loaded) do ns.UI.Changed("rules", key) end
        if ns.Comms and ns.Comms.RulesChanged then pcall(ns.Comms.RulesChanged) end
        if ns.RuleAdopt and ns.RuleAdopt.Sync then pcall(ns.RuleAdopt.Sync) end
        SetMode("list")
    end
end

--------------------------------------------------------------------------------
-- Building
--------------------------------------------------------------------------------

local function Button(text, w, onClick, title, ...)
    local b = W.Button(page, text, w, 22, { onClick = onClick })
    Tip(b, title or text, ...)
    return b
end

local function BuildTop(width)
    local label = W.Label(page, "Rules for:")
    label:SetPoint("TOPLEFT", page, "TOPLEFT", 0, -(ROW1 + 4))
    controls.picker = W.Choice(page, 230, 22, {
        choices = {},
        onChange = function(value)
            Saved().rulesKey = value
            UIRules.Refresh()
        end,
    })
    controls.picker:SetPoint("LEFT", label, "RIGHT", 8, 0)
    Tip(controls.picker, "Rules for", "Where I am follows you from instance to instance.",
        "Pick a raid to plan it from anywhere. Kept between sessions.")

    controls.legacy = Button("Move here", 90, function()
        local from, to = Key(), (ns.UI.Here())
        local n, why = UIRules.MoveLegacy(ns.db.rules, from, to)
        if not n then
            Say("not moved: " .. why .. ".")
            return
        end
        Say(string.format("%d %s moved to %s.", n, Util.Plural(n, "rule"), Label(to)))
        Saved().rulesKey = HERE
        Changed(to)
    end, "Move here", "Moves these Anniversary rules under the instance you are standing in.",
        "Rules already there win.")
    controls.legacy:SetPoint("LEFT", controls.picker, "RIGHT", 6, 0)

    local load = Button("Load file", 80, function() SetMode(mode == "load" and "list" or "load") end,
        "Load file", "Paste a kill order or roster made on logsforever.com, or a file someone shared.",
        "It is checked whole: one bad rule refuses it.")
    controls.loadButton = load
    load:SetPoint("TOPRIGHT", page, "TOPRIGHT", 0, -ROW1)
    local share = Button("Share", 70, function() SetMode(mode == "share" and "list" or "share") end,
        "Share", "Every rule you have, as a file to copy for someone else.")
    share:SetPoint("RIGHT", load, "LEFT", -6, 0)
    local paste = Button("Paste list", 84, function() SetMode(mode == "paste" and "list" or "paste") end,
        "Paste list", "A whole kill order at once, best first.")
    paste:SetPoint("RIGHT", share, "LEFT", -6, 0)

    -- Add row
    controls.addBox = W.EditBox(page, 220, 22, {
        maxBytes = Rules.MAX_NAME,
        placeholder = "search a mob or boss, or npc id",
        onEnter = function(_, box)
            if mode == "find" then
                -- The box is a filter here, never a name: Enter adds only a single match.
                local rows = foundRows
                local pick = UIRules.Pick(rows, box:GetText())
                if pick then
                    AddFound(pick)
                else
                    Say(#rows == 0 and "no known mob matches; Close find, then Add to type a new name."
                        or "more than one mob matches; click the one you want, or press Add to use the name as typed.")
                end
                return
            end
            AddTyped()
            box:ClearFocus()
        end,
        onChange = function(text)
            AutoFind(text)
        end,
    })
    controls.addBox:SetPoint("TOPLEFT", page, "TOPLEFT", 0, -ROW2)
    Tip(controls.addBox, "Add a mob", "Type part of a mob's or a boss fight's name and the known mobs that match show below.",
        "A mob nobody has listed: its name exactly as the game shows it, or its npc id, then Add.",
        "Quotes, semicolons, brackets and | are refused: a macro could not hold them.")
    controls.addJob = W.Choice(page, 110, 22, { choices = {}, value = "KILL" })
    controls.addJob:SetPoint("LEFT", controls.addBox, "RIGHT", 6, 0)
    Tip(controls.addJob, "Job", "The job a new rule starts with.")
    local add = Button("Add", 50, AddTyped, "Add", "Adds the typed mob last in the order.")
    add:SetPoint("LEFT", controls.addJob, "RIGHT", 6, 0)
    local target = Button("Add target", 90, AddTarget, "Add target",
        "Adds the mob you have targeted, by name and npc id, where the game lets addons read them.",
        "Inside instances names may be hidden: type them instead.")
    target:SetPoint("LEFT", add, "RIGHT", 6, 0)
    controls.findButton = Button("Find", 80, function() SetMode(mode == "find" and "list" or "find") end,
        "Find a mob", "Lists the mobs known for this instance, bosses first, spelled as the game spells them.",
        "Type part of a mob's or a boss fight's name in the box to narrow the list; click a mob to add it with the job beside the box.",
        "Outside an instance it searches every instance.")
    controls.findButton:SetPoint("LEFT", target, "RIGHT", 6, 0)

    controls.view = W.Choice(page, 86, 22, {
        choices = UIRules.VIEWS,
        onChange = function(value)
            Saved().rulesView = value
            chosen = {}
            controls.list:ScrollTo(0)
            UIRules.Refresh()
        end,
    })
    controls.view:SetPoint("LEFT", controls.findButton, "RIGHT", 4, 0)
    Tip(controls.view, "Show", "By fight: each boss and the trash before it, in the order the raid meets them.",
        "Kill order: one list, top first. Bosses or Trash: only those.",
        "Marks start again for every fight, so an icon in one never uses up another's.")

    -- Selection toolbar
    controls.chosen = W.Label(page, "", { color = "textDim" })
    controls.chosen:SetPoint("TOPLEFT", page, "TOPLEFT", 0, -(ROW3 + 4))
    controls.chosen:SetWidth(70)
    controls.chosen:SetWordWrap(false)
    local all = Button("All", 36, function()
        for _, item in ipairs(controls.list:GetItems()) do
            if not item.header and not chosen[item.key] then chosen[item.key] = item.section and item.section.id or true end
        end
        UIRules.Refresh()
    end, "All", "Chooses every rule in the list.")
    all:SetPoint("TOPLEFT", page, "TOPLEFT", 72, -ROW3)
    local none = Button("None", 44, function()
        chosen = {}
        UIRules.Refresh()
    end, "None", "Clears the choice.")
    none:SetPoint("LEFT", all, "RIGHT", 4, 0)

    controls.bulkJob = W.Choice(page, 96, 22, {
        choices = {},
        onChange = function(value, c)
            -- A picker that acts, not one that holds a value: back to its own name at once.
            c.icValue = nil
            c:SetLabel("Set job")
            EditChosen(function(set, keys, n)
                local changed = UIRules.Apply(set, keys, "intent", value)
                Say(string.format("%d of %d set to %s.", changed, n, CC.INTENTS[value].label))
            end)
        end,
    })
    controls.bulkJob:SetPoint("LEFT", none, "RIGHT", 10, 0)
    Tip(controls.bulkJob, "Set job", "Gives every chosen rule of yours this job.")

    controls.bulkFallback = W.Choice(page, 104, 22, {
        choices = FallbackChoices(),
        onChange = function(value, c)
            c.icValue = nil
            c:SetLabel("Set else")
            EditChosen(function(set, keys, n)
                local changed, refused = UIRules.Apply(set, keys, "fallback", value)
                Say(string.format("%d of %d changed%s.", changed, n,
                    refused > 0 and (", " .. refused .. " refused (a fallback cannot be the job itself)") or ""))
            end)
        end,
    })
    controls.bulkFallback:SetPoint("LEFT", controls.bulkJob, "RIGHT", 4, 0)
    Tip(controls.bulkFallback, "Fallback", "The job a chosen rule takes when no seat of its own job is free",
        "(no mage for a Sheep rule: else Kill). No fallback: it goes unmarked.")

    controls.bulkMax = W.EditBox(page, 34, 22, {
        maxBytes = 2,
        placeholder = "max",
        onEnter = function(text, box)
            box:ClearFocus()
            local n = tonumber(text)
            if text ~= "" and not n then
                Say("max count is a whole number from 1, or empty for no limit.")
                return
            end
            EditChosen(function(set, keys, count)
                local changed = UIRules.Apply(set, keys, "maxCount", n)
                Say(string.format("%d of %d now mark %s.", changed, count, n and ("at most " .. n) or "every copy"))
            end)
            box:SetText("")
        end,
    })
    controls.bulkMax:SetPoint("LEFT", controls.bulkFallback, "RIGHT", 4, 0)
    Tip(controls.bulkMax, "Max count", "How many copies of a chosen mob get an icon at once.",
        "Type a number and press Enter; empty and Enter clears the limit.")

    local up = Button("Up", 36, function() MoveChosen(-1) end, "Up", "Moves the chosen rules one place higher in the kill order.")
    up:SetPoint("LEFT", controls.bulkMax, "RIGHT", 8, 0)
    local down = Button("Down", 46, function() MoveChosen(1) end, "Down", "Moves the chosen rules one place lower.")
    down:SetPoint("LEFT", up, "RIGHT", 4, 0)
    local delete = W.Button(page, "Delete", 56, 22, {
        kind = "danger",
        onClick = function()
            local _, n = ChosenMine(Key())
            if n == 0 then
                Say("choose your own rules in the list first.")
                return
            end
            W.Confirm("Delete " .. n .. " " .. Util.Plural(n, "rule") .. "?", function()
                EditChosen(function(set, keys) UIRules.Delete(set, keys) end)
                chosen = {}
                UIRules.Refresh()
            end)
        end,
    })
    delete:SetPoint("LEFT", down, "RIGHT", 4, 0)
    Tip(delete, "Delete", "Deletes the chosen rules of yours. Rules from the group are not yours to delete.")
    local keep = Button("Keep a copy", 90, KeepCopies, "Keep a copy",
        "Saves the chosen rules from the group (amber) as your own, last in the order.")
    keep:SetPoint("LEFT", delete, "RIGHT", 4, 0)
    controls.toolbar = { controls.chosen, all, none, controls.bulkJob, controls.bulkFallback, controls.bulkMax,
        up, down, delete, keep }

    controls.note = W.Label(page, "", { color = "textDim" })
    controls.note:SetPoint("TOPLEFT", page, "TOPLEFT", 0, -(NOTE_TOP + 2))
    controls.note:SetPoint("RIGHT", page, "RIGHT", 0, 0)
    controls.note:SetWordWrap(false)
    if controls.note.SetMaxLines then controls.note:SetMaxLines(1) end

    -- The text modes' own row, in the note's place.
    controls.textBar = CreateFrame("Frame", nil, page)
    controls.textBar:SetPoint("TOPLEFT", page, "TOPLEFT", 0, -(NOTE_TOP - 4))
    controls.textBar:SetSize(width, 20)
    controls.go = W.Button(controls.textBar, "Add all", 70, 20, { kind = "accent", onClick = Go })
    controls.go:SetPoint("LEFT", controls.textBar, "LEFT", 0, 0)
    local back = W.Button(controls.textBar, "Back", 56, 20, { onClick = function() SetMode("list") end })
    back:SetPoint("LEFT", controls.go, "RIGHT", 6, 0)
    controls.back = back
    controls.hint = W.Label(controls.textBar, "", { color = "textDim" })
    controls.hint:SetPoint("LEFT", back, "RIGHT", 10, 0)
    controls.hint:SetWordWrap(false)
    controls.allTrash = W.Button(controls.textBar, "Add all trash", 100, 20, { kind = "accent", onClick = AddAllTrash })
    controls.allTrash:SetPoint("RIGHT", controls.textBar, "RIGHT", 0, 0)
    controls.hint:SetPoint("RIGHT", controls.allTrash, "LEFT", -8, 0)
    Tip(controls.allTrash, "Add all trash", "Adds every known trash mob of this raid with the job beside the box, sorted by the boss it comes before.",
        "To take it out again: show Trash, All, Delete.")
    controls.textBar:Hide()
end

local function BuildList(width, height)
    local list
    list = W.List(page, width, height, {
        columns = {
            { key = "pick", label = "", width = 18, text = function(item)
                if item.header then return "" end
                return chosen[item.key] and "+" or "", "accent"
            end },
            { key = "pos", label = "#", width = 28, justify = "RIGHT", tip = "Place in the kill order, 1 first",
                text = function(item) return item.header and "" or tostring(item.pos) end },
            { key = "mob", label = "Mob", tip = "As the game shows it; an npc id alone cannot be targeted by name",
                text = function(item)
                    if item.header then return item.section.name, "accent" end
                    if item.rule.name then return item.rule.name, item.mine and "text" or "warn" end
                    return "npc " .. tostring(item.rule.npcID) .. " (no name yet)", "textDim"
                end },
            { key = "mark", label = "Mark", width = 52, tip = "The icon Mark pack gives it with this group. A number after it is the press it is on, when a fight takes more than one.",
                text = function(item)
                    if item.header then return "" end
                    if item.icon then
                        return ns.UIAssignments.IconText(item.icon) .. ((item.presses or 1) > 1 and (" " .. item.press) or "")
                    end
                    return item.why and "no mark" or "", "warn"
                end },
            { key = "job", label = "Job", width = 84, text = function(item)
                if item.header then return item.count .. " " .. Util.Plural(item.count, "rule"), "textDim" end
                return JobText(item.rule)
            end },
            { key = "fallback", label = "Else", width = 70, tip = "The job taken when no seat of its own is free",
                text = function(item)
                    if item.header then return "" end
                    local def = not item.rule.icon and item.rule.fallback and CC.INTENTS[item.rule.fallback]
                    return def and def.label or "", "textDim"
                end },
            { key = "max", label = "Max", width = 36, justify = "RIGHT", tip = "Copies marked at once",
                text = function(item) return not item.header and item.rule.maxCount and tostring(item.rule.maxCount) or "", "textDim" end },
            { key = "from", label = "From", width = 110, text = function(item)
                if item.header then return item.current and "on Mark pack" or "", "good" end
                if item.mine then return "you", "textDim" end
                return tostring(item.from), "warn"
            end },
        },
        selected = function(item) return not item.header and chosen[item.key] ~= nil end,
        onClick = function(item, mouseButton, row)
            if item.header then
                local function Choose()
                    local all = true
                    for _, key in ipairs(item.keys) do all = all and chosen[key] ~= nil end
                    for _, key in ipairs(item.keys) do chosen[key] = not all and item.section.id or nil end
                    UIRules.Refresh()
                end
                if mouseButton ~= "RightButton" then
                    Choose()
                    return
                end
                W.Menu(row, {
                    { title = item.section.name },
                    { text = "Put its marks on Mark pack", disabled = item.presses == 0 and "None of its rules gives a mark" or nil,
                        onClick = function()
                        ns.MarkButtons.SetStop(Key(), item.section.id .. ":1")
                        if Key() == (ns.UI.Here()) then
                            ns.MarkButtons.SayStop()
                        else
                            Say("Mark pack starts on " .. item.section.name .. " when you are in " .. Label(Key()) .. ".")
                        end
                        UIRules.Refresh()
                    end },
                    { text = "Choose all its rules", onClick = Choose },
                })
                return
            end
            if mouseButton == "RightButton" then
                if not item.mine then
                    Say("that rule is " .. tostring(item.from) .. "'s. Keep a copy makes it yours to edit.")
                    return
                end
                chosen = { [item.key] = item.section and item.section.id or true }
                local menu = { { title = item.rule.name or ("npc " .. tostring(item.rule.npcID)) } }
                for _, choice in ipairs(JobChoices(Key())) do
                    menu[#menu + 1] = {
                        text = choice[2],
                        radio = function() return not item.rule.icon and item.rule.intent == choice[1] end,
                        onClick = function()
                            EditChosen(function(set, keys) UIRules.Apply(set, keys, "intent", choice[1]) end)
                        end,
                    }
                end
                menu[#menu + 1] = { divider = true }
                menu[#menu + 1] = { title = "Always this mark, no job" }
                for icon = 8, 1, -1 do
                    menu[#menu + 1] = {
                        text = ns.UIAssignments.IconText(icon) .. " " .. Seats.ICON_NAMES[icon],
                        radio = function() return item.rule.icon == icon end,
                        onClick = function()
                            EditChosen(function(set, keys) UIRules.Apply(set, keys, "icon", icon) end)
                        end,
                    }
                end
                W.Menu(row, menu)
                UIRules.Refresh()
                return
            end
            if chosen[item.key] then
                chosen[item.key] = nil
            else
                chosen[item.key] = item.section and item.section.id or true
            end
            UIRules.Refresh()
        end,
        tooltip = function(tip, item)
            if item.header then
                tip:AddLine(item.section.name)
                tip:AddLine(item.current and "Mark pack marks these now." or "Mark pack marks one of these headings at a time.", 1, 1, 1)
                tip:AddLine("It moves on when a boss dies, or with Next fight on the marking bar.", 1, 1, 1)
                tip:AddLine("Click to choose all its rules, right-click to put its marks on Mark pack.", 0.7, 0.7, 0.7)
                return
            end
            local rule = item.rule
            tip:AddLine(rule.name or ("npc " .. tostring(rule.npcID)))
            if rule.icon then
                tip:AddLine("Always marked " .. Seats.ICON_NAMES[rule.icon] .. ", whatever the seats say", 1, 1, 1)
            else
                tip:AddLine("Job: " .. JobText(rule) .. (rule.fallback and (", else " .. CC.INTENTS[rule.fallback].label) or ""),
                    1, 1, 1)
            end
            if item.why then tip:AddLine("No mark: " .. item.why .. ".", 1, 0.67, 0, true) end
            if item.icon and (item.presses or 1) > 1 then
                tip:AddLine("Marked on press " .. item.press .. " of " .. item.presses .. ": one press holds about five mobs", 1, 1, 1)
            end
            if rule.npcID then tip:AddLine("npc id " .. rule.npcID, 1, 1, 1) end
            if rule.maxCount then tip:AddLine("At most " .. rule.maxCount .. " marked at once", 1, 1, 1) end
            tip:AddLine(item.mine and "Yours." or ("From " .. tostring(item.from) .. "; yours win."), 0.7, 0.7, 0.7)
            tip:AddLine("Click to choose, right-click for its job or a mark of its own.", 0.7, 0.7, 0.7)
        end,
        empty = "No rules here yet",
    })
    list:SetPoint("TOPLEFT", page, "TOPLEFT", 0, -LIST_TOP)
    controls.list = list

    controls.area = W.TextArea(page, width, height, { maxBytes = 60000 })
    controls.area:SetPoint("TOPLEFT", page, "TOPLEFT", 0, -LIST_TOP)
    controls.area:Hide()

    -- Find: the known mobs, in the list's rectangle.
    controls.found = W.List(page, width, height, {
        columns = {
            { key = "mob", label = "Mob", tip = "As the game spells it. Click to sort.",
                text = function(row)
                    if row.header then return row.name, "accent" end
                    return row.name, row.added and "textDim" or "text"
                end },
            { key = "boss", label = "Kind", width = 48,
                tip = "Boss, add (only in a boss fight), or maybe: probably here but not yet seen here. Click to sort.",
                text = function(row)
                    if row.boss then return "boss", "text" end
                    if row.add then return "add", "text" end
                    if row.likely then return "maybe", "textDim" end
                    return "", "text"
                end },
            { key = "creature", label = "Type", width = 76, tip = "Creature type, for sheep, banish and the like. Click to sort.",
                text = function(row) return row.creature or "", "textDim" end },
            { key = "where", label = "Fight or place", width = 170,
                tip = "The boss fight it is in; when searching every instance, the instance. Click to sort: each boss with its adds.",
                text = function(row)
                    if row.header then
                        return row.left > 0 and ("click to add " .. row.left) or "all in list", row.left > 0 and "text" or "textDim"
                    end
                    if row.instance then return Label("i:" .. row.instance), "textDim" end
                    return UIRules.FightOf(row) or "", "textDim"
                end },
            { key = "state", label = "", width = 60,
                text = function(row) return row.added and "in list" or "", "textDim" end },
        },
        onHeader = SortFound,
        onClick = function(row)
            if row.header then AddFoundMany(row.rows, row.name) else AddFound(row) end
        end,
        tooltip = function(tip, row)
            if row.header then
                tip:AddLine(row.name)
                tip:AddLine(row.left > 0 and ("Click to add the " .. row.left .. " not in the list yet, with the job beside the box.")
                    or "Every one of these is in the list.", 1, 1, 1)
                return
            end
            tip:AddLine(row.name)
            if row.boss then tip:AddLine("Boss", 1, 1, 1) end
            if row.creature then tip:AddLine(row.creature, 1, 1, 1) end
            if row.fight then tip:AddLine("Fight: " .. row.fight, 1, 1, 1) end
            if row.likely then
                tip:AddLine("Maybe here: not yet seen in this instance. Its npc id sits next to", 0.7, 0.7, 0.7)
                tip:AddLine("mobs that were, so it probably is.", 0.7, 0.7, 0.7)
            end
            if row.id then tip:AddLine("npc id " .. row.id, 1, 1, 1) end
            if row.instance then tip:AddLine(Label("i:" .. row.instance), 1, 1, 1) end
            tip:AddLine(row.added and "Already in this list."
                or "Click to add it, last in the order, with the job beside the box.", 0.7, 0.7, 0.7)
        end,
        empty = "No known mob matches",
    })
    controls.found:SetPoint("TOPLEFT", page, "TOPLEFT", 0, -LIST_TOP)
    controls.found:Hide()
end

function UIRules.Refresh()
    if not page or not ns.db then return end
    local key = Key()
    if key ~= shownKey then
        chosen = {}
        shownKey = key
        -- Another instance's rules are what was asked for, not a search left from the last.
        if autoFind then
            controls.addBox:SetText("")
            SetMode("list")   -- refreshes, with the key now settled
            return
        end
    end
    local names = ns.Instances and ns.Instances.list
    controls.picker.icChoices = UIRules.KeyChoices(ns.db, names)
    controls.picker:SetValue(Picked())
    if Picked() == HERE then controls.picker:SetLabel("Where I am: " .. Label(key)) end
    local legacy = Rules.IsLegacy(key)
    controls.legacy:SetShown(legacy)

    local jobs = JobChoices(key)
    controls.addJob.icChoices = jobs
    controls.bulkJob.icChoices = jobs
    controls.bulkJob:SetLabel("Set job")
    controls.bulkFallback:SetLabel("Set else")

    local merged, sources = Shown(key)
    local groups = not legacy and ns.MarkButtons.GroupsFor(key, merged) or {}
    local stop = ns.MarkButtons.StopIdFor(key, groups)
    local items = UIRules.Items(merged, Mine(key, false), sources)
    local view = Saved().rulesView or "fight"
    local sections = ns.Mobs.Sections(ns.Instances.IdFromKey(key))
    controls.view:SetShown(sections ~= nil and mode ~= "find")
    controls.view:SetValue(view)
    controls.allTrash:SetShown(mode == "find" and sections ~= nil)
    local all = #items
    items = UIRules.Grouped(items, groups, view, stop and stop:match("^(.-):"))
    for k in pairs(chosen) do
        if merged[k] == nil then chosen[k] = nil end
    end
    local n = Count(chosen)
    controls.chosen:SetText(n > 0 and (n .. " chosen") or "Choose:")
    controls.list:SetItems(items)
    local note, noteRole = UIRules.Note({ key = key, label = Label(key), items = items, selected = n, legacy = legacy,
        hidden = all > 0 })
    controls.note:SetText(note)
    controls.note:SetRole(noteRole or "textDim")
    if mode == "find" then RefreshFound(key) end
end

local function Fit(w, h)
    local height = math.max(60, h - LIST_TOP)
    controls.list:Resize(w, height)
    controls.area:Resize(w, height)
    controls.found:Resize(w, height)
    controls.textBar:SetWidth(w)
end

local function DropFocus()
    controls.addBox:ClearFocus()
    controls.bulkMax:ClearFocus()
    controls.area.edit:ClearFocus()
end

function UIRules.Build(parent)
    if page then return page end
    page = CreateFrame("Frame", nil, parent)
    page:SetAllPoints(parent)
    local width, height = parent:GetWidth(), parent:GetHeight()
    BuildTop(width)
    BuildList(width, math.max(60, height - LIST_TOP))
    ns.Events.On("PLAYER_REGEN_DISABLED", "ui_rules", DropFocus)
    page:SetScript("OnShow", UIRules.Refresh)
    page:SetScript("OnHide", DropFocus)
    UIRules.Refresh()
    return page
end

UIRules.Fit = Fit

ns.OnReady("ui_rules", function()
    if IC_HEADLESS then return end
    -- "on Mark pack" follows the bar, the keys and the move after a kill.
    ns.MarkButtons.OnUpdate("ui_rules", function() if page and page:IsVisible() then UIRules.Refresh() end end)
    ns.UI.AddTab("rules", "Rules", UIRules.Build, {
        refresh = UIRules.Refresh,
        spot = function(name) return controls[name] end,
        onResize = function(w, h) if page then Fit(w, h) end end,
    })
end)

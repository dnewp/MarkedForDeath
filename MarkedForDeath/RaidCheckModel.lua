local addonName, ns = ...

--[[
RaidCheckModel: aura answers to the grid, the missing list and callout groups.
Owned by lane C (raid check). Pure: no client call, ever; every function takes its tables
as arguments.

The one rule that matters most: what the client would not let us read is "unknown" (grey),
never "missing" (red). A member out of sight, a secret aura, an aura list that came back
empty: none of these is evidence that someone forgot a flask, and a callout that names the
wrong people teaches a raid to ignore the callout.

    Model.Classify(auras, lookup, data)        one member's auras -> their state
    Model.Providers(members, states, data)     what the group can hand out
    Model.Columns(columns, data)               the grid's columns, in order
    Model.Status(state, column, ctx, extra, class) -> status, text, label, icons for one cell
    Model.Blessings(state, providers, class, data) which blessings a member is short of
    Model.Rows(members, states, ctx)           the whole grid, sorted by name
    Model.Callout(rows, columns), Model.MissingLine(row) chat lines
    Model.Durability(slots)                    percent and broken count
    Model.MayRead(facts)                       whether auras may be read now
    Model.ShouldAutoOpen(roster, settings)     open the grid on a ready check?
    Model.Unlisted(states)                     names of auras no table knows
]]

ns.RaidCheckModel = ns.RaidCheckModel or {}
local Model = ns.RaidCheckModel

-- Cell statuses. One colour each on every surface: ok green, missing red, unknown grey,
-- old amber, none dim (nothing expected: nobody can cast it, or it is never required),
-- eating amber (sitting down to eat, or drinking what may be a buff tea, with no food buff
-- yet: neither has it nor missing).
Model.OK, Model.MISSING, Model.UNKNOWN, Model.OLD, Model.NONE = "ok", "missing", "unknown", "old", "none"
Model.EATING = "eating"

Model.CALLOUT_MAX_LINES = 8      -- lines per callout; DeathWatch's callout sender allows as many
Model.CALLOUT_LINE_BYTES = 230   -- bytes per line: 255 is the chat cap, less "[MFD] " and " (and 9 more)"
Model.CALLOUT_EVERYONE = 5       -- members from which "everyone" replaces the names
Model.DEFAULT_MIN_DURABILITY = 50  -- percent
Model.DRINK_WINDOW = 12          -- seconds: a buff tea gives Well Fed at 10, plus slack for lag

local function Count(t)
    local n = 0
    for _ in pairs(t or {}) do n = n + 1 end
    return n
end

local function SortedKeys(t)
    local keys = {}
    for k in pairs(t or {}) do keys[#keys + 1] = k end
    table.sort(keys)
    return keys
end

--------------------------------------------------------------------------------
-- One member
--------------------------------------------------------------------------------

-- An aura's icon as the cell will draw it, { icon, name }, or nil when the client gave no
-- icon: a fileID number or a texture path, nothing else.
local function IconOf(aura, name)
    local icon = aura and aura.icon
    if type(icon) == "number" or (type(icon) == "string" and icon ~= "") then
        local own = aura.name
        if type(own) ~= "string" or own == "" then own = name end
        return { icon = icon, name = own }
    end
    return nil
end
Model.IconOf = IconOf

local function AddElixir(state, name, icon)
    for _, e in ipairs(state.elixirs) do
        if e.name == name then return end
    end
    state.elixirs[#state.elixirs + 1] = { name = name, icon = icon }
end

local function AddUnlisted(state, name)
    if type(name) == "string" and name ~= "" then state.unlisted[name] = true end
end

-- Drinking. `drinkLeft` is how long the drink may still turn out to be a buff tea: zero or
-- less is water, nil (no times from the client) is not known.
local function AddDrinking(state, aura)
    if state.drinking then return end
    state.drinking = true
    state.icons.drinking = IconOf(aura, aura.name or "Drink")
    if type(aura.elapsed) == "number" then state.drinkLeft = Model.DRINK_WINDOW - aura.elapsed end
end

-- An aura whose id no table lists: the name and icon rules in data.FALLBACK. Only ever
-- adds what the member holds; never takes anything away.
local function Fallback(state, aura, data)
    local name, fb = aura.name, data.FALLBACK or {}
    if type(name) ~= "string" then name = nil end
    if (aura.icon and (data.FOOD_ICONS or {})[aura.icon]) or (name and (data.FOOD_NAMES or {})[name]) then
        if not state.food then state.icons.food = IconOf(aura, name or "food") end
        state.food = state.food or name or "food"
        AddUnlisted(state, name)
    elseif (data.EATING_ICON and aura.icon == data.EATING_ICON) or (name and (data.EATING_NAMES or {})[name]) then
        if not state.eating then state.icons.eating = IconOf(aura, name or "Eating") end
        state.eating = true
    elseif name and (data.DRINKING_NAMES or {})[name] then
        AddDrinking(state, aura)
    elseif name and fb.flaskPrefix and name:sub(1, #fb.flaskPrefix) == fb.flaskPrefix then
        if not state.flask then state.icons.flask = IconOf(aura, name) end
        state.flask = state.flask or name
        AddUnlisted(state, name)
    elseif name and fb.names and fb.names[name] then
        AddElixir(state, name, IconOf(aura, name))
        AddUnlisted(state, name)
    elseif name and fb.elixirWord and name:find(fb.elixirWord, 1, true) then
        AddElixir(state, name, IconOf(aura, name))
        AddUnlisted(state, name)
    end
end

--[[
`auras` is what the client gave for one member, a list of { id, name, icon, elapsed }
(elapsed: seconds since it went on, or nil), with
`secret = true` on an entry whose id could not be read. nil means nothing could be read
at all (offline, out of sight, combat). `lookup` is Auras.Index's id table; `data` the
Auras tables (for the fallbacks).

Returns the state:
    readable    false when there is nothing to go on; then `why` says so
    partial     some aura could not be read, so an absence is not proof
    buffs       { [key] = true }      blessings { [key] = true }
    flask       its name, or nil      elixirs   { { name, icon } }
    food        its name, or nil      unlisted  { [name] = true }, matched by name only
    eating      true while sitting down to eat (Auras.EATING), else nil
    drinking    true while drinking (Auras.DRINKING), else nil; drinkLeft: see AddDrinking
    icons       the icon of the aura that answered each part, { icon, name } (IconOf):
                icons.buffs[key], icons.blessings[key], icons.flask, icons.food,
                icons.eating, icons.drinking; an
                elixir carries its own `icon`. Absent where the client gave no icon.
]]
function Model.Classify(auras, lookup, data)
    data = data or ns.Auras
    lookup = lookup or data.Lookup()
    local state = {
        readable = true, partial = false, secret = 0,
        buffs = {}, blessings = {}, elixirs = {}, unlisted = {},
        icons = { buffs = {}, blessings = {} },
    }
    if type(auras) ~= "table" then
        state.readable, state.why = false, "not readable"
        return state
    end
    -- Nobody in a raid wears nothing at all; an empty answer is a unit the client did
    -- not give us, not a naked raider.
    if #auras == 0 then
        state.readable, state.why = false, "no auras came back"
        return state
    end
    for _, aura in ipairs(auras) do
        local id = aura.id
        if aura.secret or type(id) ~= "number" then
            state.secret = state.secret + 1
        else
            local e = lookup[id]
            if not e then
                Fallback(state, aura, data)
            elseif e.what == "buff" then
                state.buffs[e.key] = true
                state.icons.buffs[e.key] = state.icons.buffs[e.key] or IconOf(aura, e.key)
            elseif e.what == "blessing" then
                state.blessings[e.key] = true
                state.icons.blessings[e.key] = state.icons.blessings[e.key] or IconOf(aura, e.key)
            elseif e.what == "flask" then
                if not state.flask then state.icons.flask = IconOf(aura, e.name) end
                state.flask = state.flask or e.name
            elseif e.what == "elixir" then
                AddElixir(state, e.name, IconOf(aura, e.name))
            elseif e.what == "food" then
                if not state.food then state.icons.food = IconOf(aura, e.name) end
                state.food = state.food or e.name
            elseif e.what == "eating" then
                if not state.eating then state.icons.eating = IconOf(aura, aura.name or "Eating") end
                state.eating = true
            elseif e.what == "drinking" then
                AddDrinking(state, aura)
            end
        end
    end
    state.partial = state.secret > 0
    return state
end

-- Drinking what may still be a buff tea, with nothing better known about their food.
local function MayBeTea(state)
    return state.drinking and not state.food and not state.eating
        and (state.drinkLeft == nil or state.drinkLeft > 0)
end

-- How many of these rows are eating, or drinking what may be a buff tea.
function Model.EatingCount(rows)
    local n = 0
    for _, row in ipairs(rows or {}) do
        for _, cell in pairs(row.cells or {}) do
            if cell.status == Model.EATING then n = n + 1 break end
        end
    end
    return n
end

-- Seconds until the first of these drinkers turns out to be on water, or nil. No buff
-- changes at that moment, so the read has to be asked for.
function Model.DrinkRecheck(states)
    local soonest
    for _, state in pairs(states or {}) do
        local left = MayBeTea(state) and state.drinkLeft
        if left and (not soonest or left < soonest) then soonest = left end
    end
    return soonest
end

--------------------------------------------------------------------------------
-- The group
--------------------------------------------------------------------------------

--[[
`members` are LibICGroup roster members ({ class, ... }), `states` the Classify results
keyed by the same member's guid (or index). Returns { [buffKey] = true } for every buff
somebody present can give, and `blessings`: one per paladin is what a member should carry,
up to the number of blessings there are. A `proven` buff (a talent, such as Divine Spirit) also needs
somebody seen wearing it, because a class alone does not prove anyone has the talent.
]]
function Model.Providers(members, states, data)
    data = data or ns.Auras
    local classes = {}
    for _, m in ipairs(members or {}) do
        -- Somebody offline can give nothing.
        if m.class and m.online ~= false then classes[m.class] = (classes[m.class] or 0) + 1 end
    end
    local providers = { blessings = 0 }
    for _, buff in ipairs(data.BUFFS) do
        local can = false
        for _, class in ipairs(buff.classes) do
            if classes[class] then can = true end
        end
        if can and buff.proven then
            can = false
            for _, s in pairs(states or {}) do
                if s.buffs and s.buffs[buff.key] then can = true end
            end
        end
        providers[buff.key] = can
    end
    for _, class in ipairs(data.BLESSING_CLASSES) do
        providers.blessings = providers.blessings + (classes[class] or 0)
    end
    providers.blessings = math.min(providers.blessings, #(data.BLESSINGS or {}))
    providers.blessingsSeen = {}
    for _, s in pairs(states or {}) do
        for key in pairs(s.blessings or {}) do providers.blessingsSeen[key] = true end
    end
    return providers
end

-- Whether `class` has a use for a buff or blessing. One with no `wants` list is for everybody,
-- and a class nobody told us wants everything.
local function Wants(entry, class)
    if not (entry and entry.wants) or not class then return true end
    return entry.wants[class] == true
end

--[[
The blessings a member is short of, and how many they should carry: one per paladin, no more
than their class has a use for. Returns want, short: short is a list of blessing keys, with
false standing for one nobody can name. Only a blessing seen on somebody is named, because the
paladins choose which ones they give and the client does not say. With too few paladins for
every blessing the member could use, which one they were meant to get is a guess, so none is
named: short is one false.
]]
function Model.Blessings(state, providers, class, data)
    data = data or ns.Auras
    local seen = providers.blessingsSeen or {}
    local useful = 0
    for _, b in ipairs(data.BLESSINGS or {}) do
        if Wants(b, class) then useful = useful + 1 end
    end
    local want = math.min(providers.blessings or 0, useful)
    local open, short = want - Count(state.blessings), {}
    if open <= 0 then return want, short end
    for _, b in ipairs(data.BLESSINGS or {}) do
        if seen[b.key] and not state.blessings[b.key] and Wants(b, class) then
            short[#short + 1] = b.key
        end
    end
    if #short > open then return want, { false } end
    if #short < open then short[#short + 1] = false end
    return want, short
end

--[[
The grid's columns in order, from the saved `check.columns` switches ({ buffs, flask,
food, durability, version }, a missing switch is on). Each is { key, label, kind } with
kind "buff", "blessing", "flask", "food", "durability" or "version".
]]
function Model.Columns(columns, data)
    data = data or ns.Auras
    columns = columns or {}
    local out = {}
    if columns.buffs ~= false then
        for _, buff in ipairs(data.BUFFS) do
            out[#out + 1] = { key = buff.key, label = buff.label, kind = "buff" }
        end
        out[#out + 1] = { key = "BLESS", label = "Bless", kind = "blessing" }
    end
    if columns.flask ~= false then out[#out + 1] = { key = "FLASK", label = "Flask", kind = "flask" } end
    if columns.food ~= false then out[#out + 1] = { key = "FOOD", label = "Food", kind = "food" } end
    if columns.durability ~= false then out[#out + 1] = { key = "DUR", label = "Dur", kind = "durability" } end
    if columns.version ~= false then out[#out + 1] = { key = "VER", label = "Ver", kind = "version" } end
    return out
end

-- Whether version `a` is older than `b`, part by part as numbers. nil when either is not
-- a version.
local function Older(a, b)
    if type(a) ~= "string" or type(b) ~= "string" then return nil end
    local pa, pb = {}, {}
    for n in a:gmatch("%d+") do pa[#pa + 1] = tonumber(n) end
    for n in b:gmatch("%d+") do pb[#pb + 1] = tonumber(n) end
    if #pa == 0 or #pb == 0 then return nil end
    for i = 1, math.max(#pa, #pb) do
        local x, y = pa[i] or 0, pb[i] or 0
        if x ~= y then return x < y end
    end
    return false
end
Model.Older = Older

-- The icons a met cell can draw, in its text's order: a list of { icon, name }, or nil
-- when any part of it has no icon (then the cell keeps its text). `icons` is the state's.
local function MetIcons(state, kind, key)
    local icons = state.icons or {}
    local list = {}
    if kind == "buff" then
        list[1] = (icons.buffs or {})[key]
    elseif kind == "blessing" then
        for _, k in ipairs(SortedKeys(state.blessings)) do
            local one = (icons.blessings or {})[k]
            if not one then return nil end
            list[#list + 1] = one
        end
    elseif kind == "flask" then
        if state.flask then
            list[1] = icons.flask
        else
            for _, e in ipairs(state.elixirs) do
                if not e.icon then return nil end
                list[#list + 1] = e.icon
            end
        end
    elseif kind == "food" then
        list[1] = icons.food
    end
    if #list == 0 then return nil end
    return list
end

--[[
One cell. `column` from Columns; `ctx` = { providers, data, minDurability, myVersion }
and the row's `extra` = { durability, broken, version } (any may be nil). `class` is the
member's: a buff it has no use for is NONE, not missing.
Returns status, text, label, icons: `label` is what a missing cell is called in chat
("Int", "Flask or elixirs"), nil unless the status is missing. A food cell of someone
eating with no food buff yet is EATING, text "eating", its icon the eating aura's (or
nil): not missing, so never called out. A drinker is the same with text "drink" (it fits the column) until
DRINK_WINDOW has passed, then missing. `icons` only on a met
(ok) buff, blessing, flask or food cell: the { icon, name } of each aura that met it, in
order, or nil when the client gave no icon for one of them; the text stays as it was, for
chat and for a grid that cannot draw icons.
]]
function Model.Status(state, column, ctx, extra, class)
    ctx, extra = ctx or {}, extra or {}
    local providers, data = ctx.providers or {}, ctx.data or ns.Auras
    local kind = column.kind

    if kind == "durability" then
        local pct = extra.durability
        if type(pct) ~= "number" then return Model.UNKNOWN, "?" end
        local text = pct .. "%"
        if (extra.broken or 0) > 0 then
            return Model.MISSING, text, "Repair (" .. extra.broken .. " broken)"
        end
        if pct < (ctx.minDurability or Model.DEFAULT_MIN_DURABILITY) then
            return Model.MISSING, text, "Repair"
        end
        return Model.OK, text
    end

    if kind == "version" then
        local v = extra.version
        if type(v) ~= "string" then return Model.UNKNOWN, "?" end
        if Older(v, ctx.myVersion) then return Model.OLD, v end
        return Model.OK, v
    end

    if not state or not state.readable then return Model.UNKNOWN, "?" end

    if kind == "buff" then
        if state.buffs[column.key] then return Model.OK, "+", nil, MetIcons(state, kind, column.key) end
        if not providers[column.key] then return Model.NONE, "-" end
        local buff = data.Buff and data.Buff(column.key)
        if buff and (buff.required == false or not Wants(buff, class)) then return Model.NONE, "-" end
        if state.partial then return Model.UNKNOWN, "?" end
        return Model.MISSING, "-", column.label
    end

    if kind == "blessing" then
        local have, want = Count(state.blessings), (Model.Blessings(state, providers, class, data))
        local text = have > 0 and table.concat(SortedKeys(state.blessings), " ") or "-"
        if want == 0 then
            if have > 0 then return Model.OK, text, nil, MetIcons(state, kind) end
            return Model.NONE, text
        end
        if have >= want then return Model.OK, text, nil, MetIcons(state, kind) end
        if state.partial then return Model.UNKNOWN, text end
        return Model.MISSING, text, "Blessing"
    end

    if kind == "flask" then
        if state.flask then return Model.OK, state.flask, nil, MetIcons(state, kind) end
        local n = #state.elixirs
        if n >= 2 then return Model.OK, n .. " elixirs", nil, MetIcons(state, kind) end
        if state.partial then return Model.UNKNOWN, n == 1 and "1 elixir" or "?" end
        if n == 1 then return Model.MISSING, "1 elixir", "Second elixir" end
        return Model.MISSING, "-", "Flask or elixirs"
    end

    if kind == "food" then
        if state.food then return Model.OK, "+", nil, MetIcons(state, kind) end
        if state.eating then
            local icon = (state.icons or {}).eating
            return Model.EATING, "eating", nil, icon and { icon } or nil
        end
        if MayBeTea(state) then
            local icon = (state.icons or {}).drinking
            return Model.EATING, "drink", nil, icon and { icon } or nil
        end
        if state.partial then return Model.UNKNOWN, "?" end
        return Model.MISSING, "-", "Food"
    end

    return Model.UNKNOWN, "?"
end

-- Adds one missing cell to the row's list, with what the callout needs to group and word it.
local function AddMissing(row, column, label, text, ctx)
    local list = row.missing
    if column.kind == "blessing" then
        local _, short = Model.Blessings(row.state, ctx.providers or {}, row.class, ctx.data)
        for _, key in ipairs(short) do
            list[#list + 1] = { key = column.key, label = key or label, blessing = key or nil }
        end
        return
    end
    local entry = { key = column.key, label = label }
    if column.kind == "buff" then
        local buff = (ctx.data or ns.Auras).Buff(column.key)
        entry.fix = buff and buff.say
    elseif column.kind == "flask" then
        entry.fix = "Flask or elixirs"
        if label ~= entry.fix then entry.note = "1 elixir" end
    elseif column.kind == "durability" then
        entry.fix = "Repair"
        entry.note = label:match("%((.-)%)") or text
    end
    list[#list + 1] = entry
end

--[[
The whole grid. `members` are roster members ({ guid, name, display, class, online }),
`states` and `extras` keyed by guid. `ctx` = { columns (from Columns), providers, data,
minDurability, myVersion }. Returns rows sorted by name:
    { member, name, class, cells = { [colKey] = { status, text, icons } }, missing = { ... },
      unknown = n (cells that could not be read) }
A missing entry is { key, label, fix, note, blessing }: `label` for the member's own line,
`fix` the callout line it belongs on when that differs, `note` what the callout adds after the
name, `blessing` the blessing it names. A member short of two blessings has two entries.
]]
function Model.Rows(members, states, extras, ctx)
    local rows = {}
    for _, m in ipairs(members or {}) do
        local key = m.guid or m.name
        local state, extra = (states or {})[key], (extras or {})[key]
        local row = {
            member = m, name = m.display or m.name or "?", class = m.class,
            cells = {}, missing = {}, unknown = 0, state = state,
        }
        for _, column in ipairs(ctx.columns or {}) do
            local status, text, label, icons = Model.Status(state, column, ctx, extra, m.class)
            row.cells[column.key] = { status = status, text = text, icons = icons }
            if status == Model.MISSING then
                AddMissing(row, column, label or column.label, text, ctx)
            elseif status == Model.UNKNOWN then
                row.unknown = row.unknown + 1
            end
        end
        rows[#rows + 1] = row
    end
    table.sort(rows, function(a, b) return a.name < b.name end)
    return rows
end

-- The worn blessing's key, or the missing entry's own label: what a callout line is about.
local function FixOf(m)
    return m.fix or m.label
end

-- How many in the grid have what a fix is about. A blessing counts by its own name, every
-- other fix by its column.
local function HaveCount(rows, m)
    local n = 0
    for _, row in ipairs(rows) do
        local has
        if m.blessing then
            has = row.state and row.state.blessings and row.state.blessings[m.blessing]
        else
            local cell = (row.cells or {})[m.key]
            has = cell and cell.status == Model.OK
        end
        if has then n = n + 1 end
    end
    return n
end

-- title and names as chat lines: whole names only, the rest carried to a "(more)" line.
local function WrapNames(title, short, names)
    local lines, line = {}, title .. " missing: " .. names[1]
    for i = 2, #names do
        if #line + 2 + #names[i] > Model.CALLOUT_LINE_BYTES then
            lines[#lines + 1] = line
            line = short .. " (more): " .. names[i]
        else
            line = line .. ", " .. names[i]
        end
    end
    lines[#lines + 1] = line
    return lines
end

--[[
Chat lines grouped by the fix, names sorted: "Wisdom [21/35] missing: Ann Bee, Cid Dee".
Grouped by fix because that is what makes it actionable: the mage reads the Intellect line.
The count is who has it out of who should, among the members that could be read: unknown
cells are in neither number and never named. `columns` (from Columns) gives the order; without it the
fixes come as they first appear. When nobody in the whole grid has it, the line says
"everyone". At most CALLOUT_MAX_LINES lines; a fix that does not fit is left out whole, and
the last line says how many were.
]]
function Model.Callout(rows, columns)
    rows = rows or {}
    local byFix, order = {}, {}
    for _, row in ipairs(rows) do
        for _, m in ipairs(row.missing or {}) do
            local fix = FixOf(m)
            if not byFix[fix] then
                byFix[fix] = { m = m, fix = fix, names = {}, seen = #order + 1 }
                order[#order + 1] = byFix[fix]
            end
            table.insert(byFix[fix].names, row.name .. (m.note and (" (" .. m.note .. ")") or ""))
        end
    end
    local rank = {}
    for i, column in ipairs(columns or {}) do rank[column.key] = i end
    table.sort(order, function(a, b)
        local ra, rb = rank[a.m.key] or 0, rank[b.m.key] or 0
        if ra ~= rb then return ra < rb end
        if columns and a.fix ~= b.fix then return a.fix < b.fix end
        return a.seen < b.seen
    end)

    local lines, left = {}, 0
    for _, entry in ipairs(order) do
        table.sort(entry.names)
        local have = HaveCount(rows, entry.m)
        local title = string.format("%s [%d/%d]", entry.fix, have, have + #entry.names)
        local more
        if have == 0 and #entry.names == #rows and #rows >= Model.CALLOUT_EVERYONE then
            more = { title .. " missing: everyone" }
        else
            more = WrapNames(title, entry.fix, entry.names)
        end
        if left == 0 and #lines + #more <= Model.CALLOUT_MAX_LINES then
            for _, line in ipairs(more) do lines[#lines + 1] = line end
        else
            left = left + 1
        end
    end
    if left > 0 and #lines > 0 then lines[#lines] = lines[#lines] .. " (and " .. left .. " more)" end
    return lines
end

-- One row's missing list as words ("Int, Food"), or nil when nothing is missing.
function Model.MissingLine(row)
    if not row or #(row.missing or {}) == 0 then return nil end
    local labels = {}
    for _, m in ipairs(row.missing) do labels[#labels + 1] = m.label end
    return table.concat(labels, ", ")
end

--------------------------------------------------------------------------------
-- Durability, reads, ready check
--------------------------------------------------------------------------------

-- The equipped slots that wear: head, shoulder, chest, waist, legs, feet, wrist, hands,
-- main hand, off hand, ranged.
Model.DURABILITY_SLOTS = { 1, 3, 5, 6, 7, 8, 9, 10, 16, 17, 18 }

--[[
`slots` is a list of { cur, max } (nil entries for empty slots are fine). Returns the
overall percent (floor of the sums) and how many items are at zero, or nil when nothing
that wears is equipped. The broken count is apart because a broken weapon matters more
than a low average.
]]
function Model.Durability(slots)
    local cur, max, broken = 0, 0, 0
    for _, s in pairs(slots or {}) do
        if type(s) == "table" and type(s.cur) == "number" and type(s.max) == "number" and s.max > 0 then
            cur, max = cur + s.cur, max + s.max
            if s.cur == 0 then broken = broken + 1 end
        end
    end
    if max == 0 then return nil end
    return math.floor(cur / max * 100), broken
end

--[[
Whether auras may be read now. `facts` = { lockdown = InCombatLockdown(), combat = the
Combat restriction is on, aurasSecret = C_Secrets.ShouldAurasBeSecret() }. Returns ok, why.

PLAYER_REGEN_DISABLED alone is not a reason to stop: the lock arrives about three seconds
after it, so a read at the event is still good, and that snapshot is the one a pull keeps.
An answer that is not a plain boolean false (nil, secret) counts as secret.
]]
function Model.MayRead(facts)
    facts = facts or {}
    if facts.lockdown == true then return false, "in combat" end
    if facts.combat == true then return false, "in combat" end
    if facts.aurasSecret ~= false then return false, "the client is hiding auras" end
    return true
end

--[[
Whether the grid opens itself on a ready check: only for the group's leader or an
assistant, and only when `settings.autoOpen` is not false. A window on twenty four screens
at every ready check is how an addon gets uninstalled; everyone else's check still runs,
so their buff board is fresh. `roster` is a LibICGroup snapshot.
]]
function Model.ShouldAutoOpen(roster, settings)
    if settings and settings.autoOpen == false then return false end
    if not roster or roster.kind == "solo" or not roster.me then return false end
    local rank = roster.me.rank
    return rank == "leader" or rank == "assist" or roster.everyoneAssist == true
end

-- Every unlisted aura name across `states`, sorted: the ids /mfd auras asks to be added.
function Model.Unlisted(states)
    local set = {}
    for _, s in pairs(states or {}) do
        for name in pairs(s.unlisted or {}) do set[name] = true end
    end
    return SortedKeys(set)
end

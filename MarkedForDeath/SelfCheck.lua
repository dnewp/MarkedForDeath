local addonName, ns = ...

--[[
SelfCheck: the raid check for one person, you: what you are missing before a pull. Pure: no
client call, ever; the reads are OwnRead's and the window is UI_SelfCheck's. Shared with
Marked For Death Helper (scripts/sync-helper.py copies it there).

    SelfCheck.State(auras, data)                RaidCheckModel.Classify, for yourself
    SelfCheck.CanEnchant(slot, item, class)     whether a worn item takes an enchant
    SelfCheck.Enchants(gear, class)             the slots worn with none, by name, and how
                                                many could not be judged
    SelfCheck.Rows(view)                        the window's rows, always the same six
    SelfCheck.Missing(rows)                     what to fix before a pull, as words
    SelfCheck.Has(rows, status)                 whether a row has that status, enchants aside
    SelfCheck.Ready(rows)                       nothing missing, unknown or still being eaten
    SelfCheck.PopUp(view)                       whether a ready check brings the window up

The judging is RaidCheckModel's, so you and your raid leader's grid read the same answer:
what the client would not say is "unknown", never "missing". Missing enchants are listed and
never bring the window up: nobody fixes one during a ready check.
]]

ns.SelfCheck = ns.SelfCheck or {}
local SelfCheck = ns.SelfCheck
local Model = ns.RaidCheckModel

-- The slots an enchant goes on, in the order they are named: the ones Logs Forever's gear
-- check counts. Rings are left out: nobody has seen a ring enchant on Forever.
SelfCheck.ENCHANT_SLOTS = {
    { 1, "Head" }, { 3, "Shoulder" }, { 15, "Back" }, { 5, "Chest" }, { 9, "Wrist" }, { 10, "Hands" },
    { 7, "Legs" }, { 8, "Feet" }, { 16, "Main hand" }, { 17, "Off hand" }, { 18, "Ranged" },
}
local OFF_HAND, RANGED = 17, 18
local WEAPON, ARMOR, SHIELD, WAND = 2, 4, 6, 19     -- item class and subclass numbers

-- auras: OwnRead.Auras("player"). An empty list is unreadable for a raider out of sight, which
-- is how Classify takes it; for yourself, asked when auras may be read, it means you have none.
function SelfCheck.State(auras, data)
    local state = Model.Classify(auras, data.Lookup(), data)
    if type(auras) == "table" and #auras == 0 then state.readable = true end
    return state
end

-- item: { equipLoc, classID, subclassID }. nil when the client did not say what it is.
function SelfCheck.CanEnchant(slot, item, class)
    if slot ~= OFF_HAND and slot ~= RANGED then return true end
    if type(item.classID) ~= "number" then return nil end
    if slot == OFF_HAND then
        return item.classID == WEAPON or (item.classID == ARMOR and item.subclassID == SHIELD)
    end
    -- Only hunters enchant (scope) a ranged weapon; thrown weapons and wands take none.
    return class == "HUNTER" and item.classID == WEAPON and item.subclassID ~= WAND
        and item.equipLoc ~= "INVTYPE_THROWN"
end

-- gear: { [slot] = { link, ... } } for the slots something is worn in. An empty slot is never
-- named. Returns nil for no gear at all: the client had nothing to say.
function SelfCheck.Enchants(gear, class)
    if type(gear) ~= "table" or next(gear) == nil then return nil end
    local missing, unknown = {}, 0
    for _, row in ipairs(SelfCheck.ENCHANT_SLOTS) do
        local item = gear[row[1]]
        if item then
            local takes = SelfCheck.CanEnchant(row[1], item, class)
            local enchant = type(item.link) == "string" and item.link:match("item:%d+:(%-?%d*)") or nil
            if takes == nil or not enchant then
                unknown = unknown + 1
            elseif takes and (enchant == "" or enchant == "0") then
                missing[#missing + 1] = row[2]
            end
        end
    end
    return missing, unknown
end

local function Row(key, label, status, text, fix, tip)
    return { key = key, label = label, status = status, text = text, fix = fix, tip = tip }
end

local function Names(list)
    return table.concat(list, ", ")
end

--[[
view = {
    state       RaidCheckModel.Classify of your auras
    members     the group's members (yourself alone when solo)
    class       yours, nil when not known
    durability, broken      OwnRead.Durability
    enchants, enchantsUnknown   SelfCheck.Enchants
    minDurability, data     as RaidCheckModel.Status takes them
}
Returns six rows: { key, label, status, text, fix, tip }. `fix` is a list of the words
Missing gathers, nil when there is nothing to fix before a pull.
]]
function SelfCheck.Rows(view)
    local data = view.data or ns.Auras
    local state = view.state or { readable = false }
    local ctx = { data = data, minDurability = view.minDurability,
        providers = Model.Providers(view.members, { state }, data) }
    local extra = { durability = view.durability, broken = view.broken }
    local rows = {}

    local have, missing, unknown, given = {}, {}, false, 0
    for _, buff in ipairs(data.BUFFS) do
        local status, _, label = Model.Status(state, { key = buff.key, label = buff.label, kind = "buff" },
            ctx, nil, view.class)
        if status == Model.OK then have[#have + 1] = buff.label end
        if status == Model.MISSING then missing[#missing + 1] = label end
        if status == Model.UNKNOWN then unknown = true end
        if status ~= Model.NONE then given = given + 1 end
    end
    local tip = "The class buffs somebody here can give you. Shadow Protection shows when you have it and is never called missing."
    if #missing > 0 then
        rows[1] = Row("BUFFS", "Raid buffs", Model.MISSING, "Missing " .. Names(missing), missing, tip)
    elseif unknown then
        rows[1] = Row("BUFFS", "Raid buffs", Model.UNKNOWN, "Not known", nil, tip)
    elseif given == 0 then
        rows[1] = Row("BUFFS", "Raid buffs", Model.NONE, "Nobody here gives one", nil, tip)
    else
        rows[1] = Row("BUFFS", "Raid buffs", Model.OK, Names(have), nil, tip)
    end

    local function Judge(kind, label, none, words, what)
        local status, text, fix = Model.Status(state, { key = kind, label = label, kind = kind }, ctx, extra, view.class)
        if status == Model.MISSING then
            text = words and words(text) or "None"
        elseif status == Model.UNKNOWN then
            text = "Not known"
        elseif status == Model.NONE then
            text = none
        end
        rows[#rows + 1] = Row(kind:upper(), label, status, text, status == Model.MISSING and { fix } or nil, what)
    end
    Judge("blessing", "Blessings", "No paladin here", function(text)
        return text == "-" and "None" or "Only " .. text .. " of " .. (Model.Blessings(state, ctx.providers, view.class, data))
    end, "One for each paladin in the group, up to those your class has a use for.")
    Judge("flask", "Flask", nil, function(text) return text == "-" and "None" or text .. ", needs two" end,
        "A flask, or any two elixirs.")
    Judge("food", "Food", nil, nil, "Well Fed. It takes about ten seconds of eating.")
    local food = rows[#rows]
    if food.status == Model.OK then
        food.text = "Well Fed"
    elseif food.status == Model.EATING then
        food.text = food.text == "drink" and "Drinking..." or "Eating..."
    end
    Judge("durability", "Repair", nil, function(text)
        return (view.broken or 0) > 0 and text .. ", " .. view.broken .. " broken" or text
    end, "How worn your gear is. A broken item gives you nothing.")

    local bare = view.enchants
    local what = "Enchants missing on what you wear. Off hand counts for weapons and shields, ranged for hunters."
    if type(bare) ~= "table" then
        rows[6] = Row("ENCHANTS", "Enchants", Model.UNKNOWN, "Not known", nil, what)
    elseif #bare > 0 then
        rows[6] = Row("ENCHANTS", "Enchants", Model.OLD, "None on " .. Names(bare), nil, what)
    elseif (view.enchantsUnknown or 0) > 0 then
        rows[6] = Row("ENCHANTS", "Enchants", Model.UNKNOWN, "Not all known", nil, what)
    else
        rows[6] = Row("ENCHANTS", "Enchants", Model.OK, "All there", nil, what)
    end
    return rows
end

function SelfCheck.Missing(rows)
    local out = {}
    for _, row in ipairs(rows or {}) do
        for _, word in ipairs(row.fix or {}) do out[#out + 1] = word end
    end
    return out
end

function SelfCheck.Has(rows, status)
    for _, row in ipairs(rows or {}) do
        if row.key ~= "ENCHANTS" and row.status == status then return true end
    end
    return false
end

function SelfCheck.Ready(rows)
    return rows ~= nil and #SelfCheck.Missing(rows) == 0
        and not SelfCheck.Has(rows, Model.UNKNOWN) and not SelfCheck.Has(rows, Model.EATING)
end

--[[
view = { on (the setting), enabled (the addon is on), kind (the group's), grid (the raid
leader's grid is opening instead), missing }. Raids only: a flask for a five-man is nobody's
business.
]]
function SelfCheck.PopUp(view)
    return view.on ~= false and view.enabled ~= false and view.kind == "raid"
        and not view.grid and #(view.missing or {}) > 0
end

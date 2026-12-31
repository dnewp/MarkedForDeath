local addonName, ns = ...

--[[
Tests_Marking: the marking lane's cases (MarkButtons' plan-to-macro half, the press record
ns.Ledger, the "unbound" Debug reason). Owned by lane B (marking runtime). Every case builds
its own tables; none touches the saved ones or a frame. Registered on ns.Tests; Tests.lua
runs them all.

A secret value here is a table whose every comparison, index, concatenation and call
throws, marked secret through Env.SetSecretCheck: if the record ever compared, indexed or
joined one, the case would error rather than pass.
]]

local T = ns.Tests
local MB, Ledger, Rules, Debug, MarkPlan = ns.MarkButtons, ns.Ledger, ns.Rules, ns.DebugWhy, ns.MarkPlan
local Env = LibStub("LibICEnv-1.0")
local Secure = LibStub("LibICSecure-1.0")
local Util = LibStub("LibICUtil-1.0")

local SKULL, CROSS, SQUARE, CIRCLE, MOON = 8, 7, 6, 2, 5
local WORDS = { mark = "/tm", exact = "/targetexact", click = "/click" }

local function Step(icon, name, guid)
    return { icon = icon, name = name, guid = guid }
end

-- A value that throws on anything but being passed along and type().
local function Secret()
    local function Boom() error("a secret value was used", 2) end
    return setmetatable({}, {
        __index = Boom, __newindex = Boom, __lt = Boom, __le = Boom, __eq = Boom,
        __concat = Boom, __call = Boom, __add = Boom, __sub = Boom, __len = Boom,
    })
end

-- Runs fn(asked) with `secrets` (a list) marked secret, and puts the check back after.
-- asked[i] counts how often the check was asked about secrets[i]. On the client a secret
-- number still answers type() with "number", so the check must come first: these counts
-- prove it was asked rather than a type test happening to turn the value away.
local function WithSecrets(secrets, fn)
    local asked = {}
    Env.SetSecretCheck(function(v)
        for i, s in ipairs(secrets) do
            if rawequal(v, s) then
                asked[i] = (asked[i] or 0) + 1
                return true
            end
        end
        return false
    end)
    local ok, err = pcall(fn, asked)
    Env.SetSecretCheck(nil)
    if not ok then error(err, 0) end
end

local function Set(list)
    local set = {}
    for i, row in ipairs(list) do
        local rule = assert(Rules.New({ name = row[1], intent = row[2] or "KILL", rank = i * 10 }))
        set[Rules.Key(rule)] = rule
    end
    return set
end

--------------------------------------------------------------------------------
-- Plan to macro
--------------------------------------------------------------------------------

T.Case("MarkButtons.PackText: Skull first, one targetexact and tm pair per step, target put back", function()
    local steps = { Step(SKULL, "Scarlet Sorcerer"), Step(CROSS, "Scarlet Monk") }
    local text, kept, dropped = MB.PackText(steps, WORDS)
    T.Eq(text, "/cleartarget\n/targetexact Scarlet Sorcerer\n/tm ~8\n/cleartarget\n/targetexact Scarlet Monk\n/tm ~7\n/targetlasttarget", "the macro")
    T.Eq(#kept, 2, "both held")
    T.Eq(#dropped, 0, "nothing dropped")
    T.Eq(MB.PackText({}, WORDS), "", "an empty plan is empty text")
end)

T.Case("MarkButtons.PackText: the client's own slash words, English when missing", function()
    local text = MB.PackText({ Step(SKULL, "Ogre") }, { mark = "/zm", exact = "/zx" })
    T.Eq(text, "/cleartarget\n/zx Ogre\n/zm ~8\n/targetlasttarget", "the words handed in")
    T.Eq((MB.PackText({ Step(SKULL, "Ogre") }, nil)), "/cleartarget\n/targetexact Ogre\n/tm ~8\n/targetlasttarget", "English")
    T.Eq(MB.ClearTargetText({ mark = "/zm" }), "/zm 0", "clear target uses the mark word")
    T.Eq(MB.ClearTargetText(), "/tm 0", "and /tm by default")
end)

T.Case("MarkButtons.PackText: cut on a whole pair inside the limit, the rest dropped in order", function()
    local steps = {}
    for i, icon in ipairs({ SKULL, CROSS, SQUARE, CIRCLE, MOON }) do
        steps[i] = Step(icon, "Very Long Mob Name Number " .. i .. " Of The Scarlet Crusade")
    end
    local text, kept, dropped = MB.PackText(steps, WORDS, Secure.MACRO_LIMIT)
    T.True(#text <= Secure.MACRO_LIMIT, "fits in 255 bytes")
    T.True(#kept >= 1 and #kept < 5, "some kept, some cut")
    T.Eq(#kept + #dropped, 5, "every step is either kept or dropped")
    T.Eq(kept[1].icon, SKULL, "Skull is kept first")
    T.Eq(dropped[1].icon, steps[#kept + 1].icon, "the first dropped is the next seat down")
    T.True(text:sub(-#"/targetlasttarget") == "/targetlasttarget", "still ends by putting the target back")
    local lines = {}
    for line in text:gmatch("[^\n]+") do lines[#lines + 1] = line end
    T.Eq(#lines, #kept * 3 + 1, "whole steps only")

    local tiny, k2, d2 = MB.PackText(steps, WORDS, 20)
    T.Eq(tiny, "", "nothing fits: no text")
    T.Eq(#k2, 0, "nothing kept")
    T.Eq(#d2, 5, "all dropped")
end)

T.Case("MarkButtons.RemarkText: clicks Clear all first, then the pack; dropped counted without the click", function()
    local steps = { Step(SKULL, "Ogre"), Step(CROSS, "Gnoll") }
    local text, kept, dropped = MB.RemarkText(steps, WORDS, nil, "MFDClear")
    T.Eq(text, "/click MFDClear\n/cleartarget\n/targetexact Ogre\n/tm ~8\n/cleartarget\n/targetexact Gnoll\n/tm ~7\n/targetlasttarget", "the macro")
    T.Eq(#kept, 2, "both kept")
    T.Eq(#dropped, 0, "none dropped")
    T.Eq((MB.RemarkText({}, WORDS)), "/click MFDClear", "an empty plan is the click alone")
    local long = {}
    for i = 1, 8 do long[i] = Step(9 - i, "A Rather Long Name For Mob " .. i) end
    local t2, k2, d2 = MB.RemarkText(long, WORDS, 255)
    T.True(#t2 <= 255, "fits")
    T.Eq(#k2 + #d2, 8, "every step accounted for")
    T.True(t2:find("^/click MFDClear\n") ~= nil, "the click stays first")
end)

T.Case("MarkButtons.Plan: blind from the rules, Skull to the first kill rule; off writes nothing", function()
    local rules = Set({ { "Scarlet Sorcerer" }, { "Scarlet Monk" }, { "Scarlet Adept", "SHEEP" } })
    local members = { { name = "Ann", class = "MAGE", online = true } }
    local plan = MB.Plan({ rules = rules, plan = Util.DeepCopy(ns.Schema.DEFAULT_PLAN), members = members, words = WORDS })
    T.Eq(plan.steps[1].icon, SKULL, "Skull first")
    T.Eq(plan.steps[1].name, "Scarlet Sorcerer", "on the best kill rule")
    T.Eq(plan.steps[2].icon, CROSS, "Cross next")
    local moon
    for _, step in ipairs(plan.steps) do if step.name == "Scarlet Adept" then moon = step.icon end end
    T.Eq(moon, MOON, "the sheep rule gets Moon with a mage present")
    T.True(plan.pack:find("/cleartarget\n/targetexact Scarlet Sorcerer\n/tm ~8", 1, true) == 1, "the pack text starts with Skull")
    T.Eq(plan.cleartarget, "/tm 0", "clear target")
    T.True(plan.remark:find("^/click MFDClear") ~= nil, "re-mark clicks Clear all")
    T.Eq(plan.fingerprint, MarkPlan.Fingerprint(plan.steps), "the fingerprint is of what the button holds")

    local off = MB.Plan({ enabled = false, rules = rules, words = WORDS })
    T.Eq(off.pack, "", "off: Mark pack is empty")
    T.Eq(off.remark, "", "and Re-mark")
    T.Eq(#off.steps, 0, "no steps")
    T.Eq(#MB.Plan({ rules = {}, words = WORDS }).steps, 0, "no rules, no steps")
end)

T.Case("MarkButtons.Plan: a fifth kill gets a spare icon, before and after the icons are read back", function()
    local rules = Set({ { "A" }, { "B" }, { "C" }, { "D" }, { "E" } })
    local input = { rules = rules, plan = Util.DeepCopy(ns.Schema.DEFAULT_PLAN), words = WORDS,
        members = { { name = "Ann", class = "MAGE", online = true } } }
    local first = MB.Plan(input)
    T.Eq(#first.steps, 5, "all five kills are marked")
    T.Eq(first.steps[5].name .. " " .. first.steps[5].icon, "E " .. MOON, "the fifth is lent Moon")
    input.held = {}
    for _, step in ipairs(first.steps) do input.held[step.key] = step.icon end
    local again = MB.Plan(input)
    T.Eq(again.fingerprint, first.fingerprint, "reading the icons back does not change the plan")
    T.Eq(again.steps[5].borrowed, true, "nor call the loan a sheep")
end)

-- What the client does with a press, from Blizzard's SlashCommands.lua: /targetexact leaves
-- the target alone when nothing has that name, and an icon set here is not read back until
-- the server answers, so ~ sees every unit as it was before the press.
local function Press(text, target, up)
    local marks = {}
    for line in text:gmatch("[^\n]+") do
        local name, icon = line:match("^/targetexact (.+)$"), line:match("^/tm ~(%d)$")
        if line == "/cleartarget" then target = nil end
        if name and up[name] then target = name end
        if icon and target then marks[target] = tonumber(icon) end
    end
    return marks
end

T.Case("MarkButtons.Plan: a press with no mob of the plan up marks nobody, least of all your target", function()
    local names = { "Fire Totem", "Water Totem", "Crushing Waters", "Wind Totem", "Earth Totem" }
    local list = {}
    for i, name in ipairs(names) do list[i] = { name } end
    local pack = MB.Plan({ rules = Set(list), plan = Util.DeepCopy(ns.Schema.DEFAULT_PLAN), words = WORDS }).pack
    T.Eq(next(Press(pack, "A Healed Player", {})), nil, "nothing up: no mark at all")
    local marks = Press(pack, "A Healed Player", { ["Water Totem"] = true, ["Wind Totem"] = true })
    T.Eq(marks["A Healed Player"], nil, "two up: the healed player is still left alone")
    T.Eq(marks["Water Totem"], CROSS, "Water keeps its own icon, not a later one")
    T.Eq(marks["Wind Totem"], CIRCLE, "and Wind")
end)

T.Case("MarkButtons.Plan: a loan is cut before a sheep somebody can hold", function()
    local rules = Set({ { "Blackhand Warlock", "SHEEP" }, { "Blackhand Summoner", "SHEEP" },
        { "Blackhand Elite" }, { "Blackhand Veteran" }, { "Blackhand Assassin" }, { "Blackhand Iron Guard" },
        { "Blackhand Fifth" } })
    local input = { rules = rules, plan = Util.DeepCopy(ns.Schema.DEFAULT_PLAN), words = WORDS, limit = 1023,
        members = { { name = "Ann", class = "MAGE", online = true }, { name = "Bea", class = "MAGE", online = true } } }
    local steps = MB.Plan(input).steps
    T.Eq(#steps, 7, "all seven with room for them")
    T.Eq(steps[5].intent .. steps[6].intent, "SHEEPSHEEP", "both sheep come before the loan")
    T.Eq(steps[7].name, "Blackhand Fifth", "the loan is last, so it is cut first")
end)

T.Case("MarkButtons.Marks: the icon each rule gets, and why one gets none", function()
    local rules = Set({ { "A" }, { "B" }, { "Sheepless", "SHEEP" }, { "Critter", "IGNORE" } })
    local idOnly = assert(Rules.New({ npcID = 1234, intent = "KILL", rank = 900 }))
    rules[Rules.Key(idOnly)] = idOnly
    local seats = Util.DeepCopy(ns.Schema.DEFAULT_PLAN)
    local marks = MB.Marks(MB.Plan({ rules = rules, plan = seats, words = WORDS }), rules)
    T.Eq(marks["n:A"].icon, SKULL, "the first kill")
    T.Eq(marks["n:B"].icon, CROSS, "the second")
    T.True(marks["n:Sheepless"].why:find("nobody", 1, true) ~= nil, "no mage: says so")
    T.Eq(marks["n:Critter"], nil, "never mark is not a problem to report")
    T.True(marks[Rules.Key(idOnly)].why:find("name", 1, true) ~= nil, "an npc id alone cannot be targeted")

    local many = {}
    for i = 1, 9 do many[i] = { "M" .. i } end   -- a longer press than the client is known to take
    rules = Set(many)
    marks = MB.Marks(MB.Plan({ rules = rules, plan = seats, words = WORDS, limit = 1023 }), rules)
    T.True(marks["n:M8"].icon ~= nil, "eight icons, eight mobs")
    T.True(marks["n:M9"].why:find("icon", 1, true) ~= nil, "the ninth: no icon left")

    for i = 1, 6 do many[i] = { "A Rather Long Name For Mob " .. i } end
    rules = Set({ many[1], many[2], many[3], many[4], many[5], many[6] })
    marks = MB.Marks(MB.Plan({ rules = rules, plan = seats, words = WORDS }), rules)
    T.True(marks["n:A Rather Long Name For Mob 6"].why:find("press", 1, true) ~= nil, "too long for one press")
end)

T.Case("MarkButtons.Plan: a rule with only an npc id is nameless, not in the macro", function()
    local rules = Set({ { "Ogre" } })
    local idOnly = assert(Rules.New({ npcID = 1234, intent = "KILL", rank = 5 }))
    rules[Rules.Key(idOnly)] = idOnly
    local plan = MB.Plan({ rules = rules, plan = Util.DeepCopy(ns.Schema.DEFAULT_PLAN), words = WORDS })
    T.Eq(#plan.steps, 1, "only the named rule is pressed")
    T.Eq(#plan.nameless, 1, "the id-only rule is listed as nameless")
end)

--------------------------------------------------------------------------------
-- Keys
--------------------------------------------------------------------------------

T.Case("MarkButtons keys: on, off, one button, a key moved, bad input refused", function()
    T.Eq(MB.ParseKeys("").action, "show", "nothing shows")
    local on = MB.ParseKeys("on")
    T.Eq(on.keys.pack, "CTRL-1", "on binds the probe's keys")
    T.Eq(MB.KeySet(on.keys)["CTRL-1"], "MFDMarkPack", "as an override set")
    T.Eq(MB.ParseKeys("on", { next = "CTRL-5" }).keys.next, "CTRL-5", "a Next fight key stays")
    T.Eq(MB.KeySet(on.keys)["CTRL-4"], "MFDClearTarget", "all four")
    T.Eq(MB.ParseKeys("off").keys, nil, "off drops them")

    local one = MB.ParseKeys("pack alt-q", nil)
    T.Eq(one.action, "set", "one button")
    T.Eq(one.keys.pack, "ALT-Q", "upper-cased")
    local moved = MB.ParseKeys("clear ALT-Q", one.keys)
    T.Eq(moved.keys.clear, "ALT-Q", "a key given to another button")
    T.Eq(moved.keys.pack, nil, "leaves the first")
    T.Eq(MB.ParseKeys("pack none", { pack = "CTRL-1" }).keys, nil, "none drops the last key")
    T.Eq(MB.ParseKeys("sing loud").action, "refuse", "an unknown button")
    T.Eq(MB.ParseKeys("pack CTRL-").action, "refuse", "a broken key")
    T.Eq(MB.ParseKeys("pack ctrl;1").action, "refuse", "a key with odd characters")
    T.Eq(MB.KeyText("CTRL-SHIFT-1"), "Ctrl-Shift-1", "a key as a label")
    T.Eq(MB.KeyText(nil), nil, "no key, no label")
    T.Eq(next(MB.KeySet(nil)), nil, "no keys, an empty set")
end)

--------------------------------------------------------------------------------
-- The press record
--------------------------------------------------------------------------------

T.Case("Ledger: a Mark pack press records each step as planned, never placed", function()
    local led = Ledger.New()
    Ledger.Pressed(led, "pack", { Step(SKULL, "Ogre"), Step(CROSS, "Gnoll") }, 100)
    local view = Ledger.View(led)
    T.Eq(view[SKULL].name, "Ogre", "Skull on the ogre")
    T.Eq(view[SKULL].state, "planned", "as planned")
    T.Eq(view[CROSS].state, "planned", "Cross too")
    T.Eq(led.press.kind, "pack", "the press kept")
    T.Eq(next(Ledger.Held(led)), nil, "planned icons are never held")
end)

T.Case("Ledger: Clear empties the record; Re-mark is clear then pack", function()
    local led = Ledger.New()
    Ledger.Pressed(led, "pack", { Step(SKULL, "Ogre"), Step(CROSS, "Gnoll") }, 100)
    Ledger.Pressed(led, "clear", nil, 110)
    T.Eq(next(Ledger.View(led)), nil, "clear empties it")
    Ledger.Pressed(led, "pack", { Step(SKULL, "Ogre"), Step(CROSS, "Gnoll") }, 120)
    Ledger.Pressed(led, "remark", { Step(SKULL, "Imp") }, 130)
    local view = Ledger.View(led)
    T.Eq(view[SKULL].name, "Imp", "re-mark plans its own steps")
    T.Eq(view[CROSS], nil, "and drops the rest")
    Ledger.Pressed(led, "cleartarget", nil, 140)
    T.Eq(Ledger.View(led)[SKULL].name, "Imp", "clear target cannot know which icon went: the record stays")
end)

T.Case("Ledger: Seen only counts, and starts again at each press", function()
    local led = Ledger.New()
    Ledger.Pressed(led, "pack", { Step(SKULL, "Ogre") }, 100)
    Ledger.Seen(led, 101)
    Ledger.Seen(led, 102)
    Ledger.Seen(led, 103)
    T.Eq(led.seen, 3, "three marks changed")
    T.Eq(Ledger.View(led)[SKULL].state, "planned", "seeing a change confirms nothing")
    T.Eq(Ledger.Summary(led, 112), "Mark pack pressed 12s ago, 3 mark changes seen", "the summary")
    Ledger.Pressed(led, "pack", { Step(SKULL, "Ogre") }, 120)
    T.Eq(led.seen, 0, "a new press starts the count again")
    T.Eq(Ledger.Summary(Ledger.New(), 1), nil, "no press, no summary")
end)

T.Case("Ledger: Settle replaces planned with what was read; unconfirmed stays planned", function()
    local led = Ledger.New()
    Ledger.Pressed(led, "pack", { Step(SKULL, "Ogre"), Step(CROSS, "Gnoll"), Step(SQUARE, "Imp") }, 100)
    Ledger.Settle(led, {
        { guid = "Creature-1", name = "Ogre", icon = SKULL },
        { guid = "Creature-9", name = "Kobold", icon = CROSS },
    }, 200)
    local view = Ledger.View(led)
    T.Eq(view[SKULL].state, "placed", "Skull confirmed")
    T.Eq(view[SKULL].guid, "Creature-1", "on that mob")
    T.Eq(view[CROSS].name, "Kobold", "a read replaces the plan: Cross is on the kobold")
    T.Eq(view[CROSS].state, "placed", "as placed")
    T.Eq(view[SQUARE].state, "planned", "no read for Square: still planned")
    T.Eq(Ledger.RowState(view, Step(SKULL, "Ogre")), "placed", "the Skull row is placed")
    T.Eq(Ledger.RowState(view, Step(CROSS, "Gnoll")), "other", "the Cross row is on another mob")
    T.Eq(Ledger.RowState(view, Step(SQUARE, "Imp")), "planned", "the Square row is planned")
    T.Eq(Ledger.RowState(view, Step(MOON, "Adept")), nil, "the record says nothing of Moon")
    local held = Ledger.Held(led)
    T.Eq(held["n:Ogre"], SKULL, "placed icons are held for the allocator")
    T.Eq(held["n:Imp"], nil, "planned ones are not")

    Ledger.Settle(led, { { guid = "Creature-1", name = "Ogre", icon = MOON } }, 300)
    view = Ledger.View(led)
    T.Eq(view[MOON].guid, "Creature-1", "the ogre now reads Moon")
    T.Eq(view[SKULL], nil, "so its old Skull entry goes")
end)

T.Case("Ledger: a secret icon, name or GUID never reaches a comparison, and the row is dropped", function()
    local icon, name, guid = Secret(), Secret(), Secret()
    WithSecrets({ icon, name, guid }, function(asked)
        local led = Ledger.New()
        Ledger.Pressed(led, "pack", { Step(SKULL, "Ogre") }, 100)
        Ledger.Settle(led, {
            { guid = "Creature-1", name = "Ogre", icon = icon },     -- secret icon: dropped whole
            { guid = guid, name = name, icon = CROSS },              -- nothing readable to name it
            { guid = guid, name = "Gnoll", icon = SQUARE },          -- secret GUID, plain name: kept by name
            { name = "Imp", icon = 9 },                              -- not an icon
            { name = "Imp", icon = 1.5 },
            { name = "Imp", icon = "8" },
            "junk",
        }, 200)
        local view = Ledger.View(led)
        T.Eq(view[SKULL].state, "planned", "the secret read confirmed nothing")
        T.Eq(view[CROSS], nil, "a row with no readable name or GUID is dropped")
        T.Eq(view[SQUARE].name, "Gnoll", "a plain name is enough")
        T.Eq(view[SQUARE].guid, nil, "and the secret GUID is not kept")
        local n = 0
        for _ in pairs(view) do n = n + 1 end
        T.Eq(n, 2, "nothing else got in")
        T.True((asked[1] or 0) >= 1, "the secret icon was asked about")
        T.True((asked[2] or 0) >= 1, "the secret name was asked about")
        T.True((asked[3] or 0) >= 1, "the secret GUID was asked about")
    end)
end)

T.Case("Ledger.Describe: the Mark guide, out of combat and in", function()
    local steps = { Step(SKULL, "Ogre"), Step(CROSS, "Gnoll") }
    local led = Ledger.New()
    T.Eq(select(2, Ledger.Describe(nil, steps, {}, false)), "textDim", "no target")
    local text, role = Ledger.Describe({ name = "Ogre" }, steps, Ledger.View(led), false)
    T.True(text:find("Skull is planned for Ogre", 1, true) ~= nil, "unmarked: what a press gives it")
    T.Eq(role, "good", "in green")

    text = Ledger.Describe({ name = "Ogre" }, steps, Ledger.View(led), true, SKULL)
    T.True(text:find("as planned", 1, true) ~= nil, "out of combat a plain read is compared")
    text, role = Ledger.Describe({ name = "Ogre" }, steps, Ledger.View(led), true, CROSS)
    T.Eq(role, "warn", "the wrong icon warns")

    Ledger.Pressed(led, "pack", steps, 100)
    text = Ledger.Describe({ name = "Ogre" }, steps, Ledger.View(led), true)
    T.True(text:find("Skull planned", 1, true) ~= nil, "in combat: the record's icon, as planned")
    text, role = Ledger.Describe({ name = "Kobold" }, steps, Ledger.View(led), true)
    T.True(text:find("marked by someone", 1, true) ~= nil, "a mark the plan did not press")
    T.Eq(role, "warn", "in amber")
    text = Ledger.Describe({ name = "Murloc" }, steps, Ledger.View(led), false)
    T.True(text:find("No icon for Murloc", 1, true) ~= nil, "no rule for it")
end)

--------------------------------------------------------------------------------
-- Debug: the unbound key
--------------------------------------------------------------------------------

T.Case("DebugWhy: Mark pack with no key bound is a reason, after not built and before conflicts", function()
    local reasons = Debug.WhyNot({ ruleCount = 3, unbound = true })
    T.Eq(#reasons, 1, "one reason")
    T.Eq(reasons[1].code, "unbound", "the unbound key")
    T.Eq(reasons[1].level, "warn", "a press by mouse is unproven, so it warns")
    local order = Debug.WhyNot({ ruleCount = 3, built = false, unbound = true, conflicts = { "X" } })
    T.Eq(order[1].code, "notbuilt", "not built first")
    T.Eq(order[2].code, "unbound", "then unbound")
    T.Eq(order[3].code, "conflict", "then conflicts")
    T.Eq(#Debug.WhyNot({ ruleCount = 3, unbound = false }), 0, "a bound key says nothing")
end)

--------------------------------------------------------------------------------
-- The bar
--------------------------------------------------------------------------------

T.Case("UIBar: shown in a group, alone only with solo on, never when hidden", function()
    local Bar = ns.UIBar
    T.Eq(Bar.Shows({}, "raid"), true, "a raid")
    T.Eq(Bar.Shows({}, "party"), true, "a party")
    T.Eq(Bar.Shows({}, "solo"), false, "alone: hidden by default")
    T.Eq(Bar.Shows({ outsideRaid = true }, "solo"), true, "solo on shows it alone")
    T.Eq(Bar.Shows({ shown = false, outsideRaid = true }, "raid"), false, "hidden wins")
    T.Eq(Bar.Shows(nil, nil), false, "nothing known: hidden")
end)

T.Case("UIBar: colour roles, the /mfd bar words and the status line", function()
    local Bar = ns.UIBar
    T.Eq(Bar.Role({ stale = true }), "warn", "stale is amber")
    T.Eq(Bar.Role({ stale = true, enabled = false }), "bad", "off is red, stale or not")
    T.Eq(Bar.Role({ canMark = false }), "bad", "no right to mark is red")
    T.Eq(Bar.Role({}), nil, "otherwise the button's own colour")

    T.Eq(Bar.Parse("").action, "toggle", "nothing toggles")
    T.Eq(Bar.Parse(" Hide ").action, "hide", "hide, any case")
    T.Eq(Bar.Parse("solo on").arg, true, "solo on")
    T.Eq(Bar.Parse("solo off").arg, false, "solo off")
    T.Eq(Bar.Parse("solo").arg, nil, "solo alone flips")
    T.Eq(Bar.Parse("dance").action, "refuse", "an unknown word")

    local text, role = Bar.Status({ built = true, count = 3, key = "Ctrl-1" })
    T.Eq(text, "Mark pack: 3 names, key Ctrl-1.", "the normal line")
    T.Eq(role, "good", "in green")
    T.Eq(select(2, Bar.Status({ built = true, count = 3 })), "warn", "no key is amber")
    T.True(Bar.Status({ built = true, count = 1, key = "Ctrl-1", stale = true }):find("Stale", 1, true) ~= nil, "stale says so")
    T.True(Bar.Status({ built = true, count = 9, dropped = 2, key = "K" }):find("2 did not fit", 1, true) ~= nil, "dropped")
    T.Eq(select(2, Bar.Status({ built = false })), "warn", "not built yet")
    T.Eq(select(2, Bar.Status({ enabled = false, built = true })), "bad", "off is red")
end)

--------------------------------------------------------------------------------
-- Marks per fight
--------------------------------------------------------------------------------

local function Raid(names)
    local set = {}
    for i, name in ipairs(names) do
        local rule = Rules.New({ name = name, intent = "KILL", rank = i * 10, from = "me" })
        set[Rules.Key(rule)] = rule
    end
    return { rules = set, plan = Util.DeepCopy(ns.Schema.DEFAULT_PLAN), words = WORDS }
end

T.Case("MB.Pages: a list longer than the icons goes on to more presses, each inside the limit", function()
    local names = {}
    for i = 1, 20 do names[i] = "Forest Mob Number " .. i end
    local input = Raid(names)
    local presses = MB.Pages(input)
    T.Eq(#presses.steps, 20, "every rule has a mark")
    T.True(#presses.pages >= 4, "over several presses")
    for i, page in ipairs(presses.pages) do
        T.True(#page.pack <= 255, "press " .. i .. " fits a macro")
        local seen = {}
        for _, step in ipairs(page.steps) do
            T.Eq(seen[step.icon], nil, "no icon twice in a press")
            seen[step.icon] = true
        end
    end
    T.Eq(#MB.Pages({ enabled = false, rules = input.rules }).pages, 0, "off, no press")
end)

T.Case("MB.Groups: each fight starts again at Skull, and a mob in two fights is in both", function()
    local sections = ns.Mobs.Sections(2981)
    local input = Raid({ "Bandalar, Summit Guardian", "Rotting Keeper", "Ancient of Decay", "Blackthorne Ranger", "Somebody New" })
    local groups = MB.Groups(input, sections)
    local shown = {}
    for i, group in ipairs(groups) do shown[i] = group.section.name .. "=" .. group.marks[group.keys[1]].icon end
    T.Eq(shown[1], "Bandalar=8", "the first boss")
    T.Eq(shown[2], "Trash before Ancient of Decay=8", "its trash next")
    T.Eq(shown[3], "Ancient of Decay=8", "then that boss")
    T.Eq(shown[#shown], "Other mobs=8", "an unknown name is last, never lost")
    local ranger = 0
    for _, group in ipairs(groups) do
        for _, key in ipairs(group.keys) do if input.rules[key].name == "Blackthorne Ranger" then ranger = ranger + 1 end end
    end
    T.True(ranger > 1, "trash met before several bosses")
    T.Eq(#MB.Groups(input, nil), 1, "a dungeon is one list")
end)

T.Case("MB.Stops: stepping, a stop whose press is gone, and the move after a kill", function()
    local sections = ns.Mobs.Sections(2981)
    local stops = MB.Stops(MB.Groups(Raid({ "Bandalar, Summit Guardian", "Rotting Keeper", "Ancient of Decay" }), sections))
    T.Eq(#stops, 3, "one press each")
    T.Eq(MB.StopIndex(stops, "b3344:1"), 3, "by id")
    T.Eq(MB.StopIndex(stops, "b3344:4"), 3, "that press is gone: the same fight")
    T.Eq(MB.StopIndex(stops, "gone:1"), 1, "a fight nobody knows: the first")
    T.Eq(MB.StopIndex(stops, "t3339:1", sections), 3, "nothing after it: the last")
    T.Eq(MB.StopIndex(stops, "t3337:1", sections), 1, "no marks there: the next fight with some")
    T.Eq(MB.StopIndex({}, "b3344:1"), nil, "nothing to hold")
    T.Eq(MB.StopAfter(stops, sections, 3337), "t3344:1", "Bandalar down: the trash after")
    T.Eq(MB.StopAfter(stops, sections, 3344), "b3337:1", "none after it: back to one still standing")
    T.Eq(MB.StopAfter(stops, sections, 3344, { [3337] = true }), nil, "that one is dead too: nothing left")
    T.Eq(MB.StopAfter(stops, sections, 3337, { [3344] = true }), nil, "a dead boss's trash is passed over")
    T.Eq(MB.StopAfter(stops, sections, 1), nil, "an unknown fight moves nothing")
end)

T.Case("MB.Groups: a Never mark mob that already carries an icon is no step and no error", function()
    local input = Raid({ "Rotting Keeper", "Steelbark Ancient" })
    input.rules["n:Rotting Keeper"].intent = "IGNORE"
    input.held = { ["n:Rotting Keeper"] = 8 }
    local group = MB.Groups(input, ns.Mobs.Sections(2981))[1]
    T.Eq(group.marks["n:Rotting Keeper"], nil, "never marked")
    T.Eq(group.marks["n:Steelbark Ancient"].icon, 8, "Skull goes to the next")
end)

T.Case("Mobs.Sections: every listed npc is known, and every boss fight has its boss", function()
    for instanceID, fights in pairs(ns.Mobs.fights) do
        for _, fight in ipairs(fights) do
            for _, pack in ipairs(fight.trash) do
                for _, id in ipairs(pack) do
                    T.True(ns.Mobs.Name(id, instanceID) ~= nil, instanceID .. " npc " .. id .. " is known")
                end
            end
        end
        for _, section in ipairs(ns.Mobs.Sections(instanceID)) do
            if section.kind == "boss" then T.True(#section.npcs > 0, section.name .. " has its boss") end
        end
    end
    for instanceID, fights in pairs(ns.Mobs.fights) do
        for _, fight in ipairs(fights) do
            for _, id in ipairs(fight.order or {}) do
                T.Eq((ns.Mobs.Get(id, instanceID) or {}).fight or fight.fight, fight.fight, id .. " is of " .. fight.fight)
            end
        end
    end
    T.Eq(ns.Mobs.Sections(36), nil, "a dungeon has none")
    local where = {}
    for _, section in ipairs(ns.Mobs.Sections(2981)) do
        if section.kind == "boss" and ns.Mobs.InSection(section, nil, "Druid of the Claw") then where[#where + 1] = section.name end
    end
    T.Eq(table.concat(where, ","), "Time-Lost Battalion,Restoring the Polar God (Elder Minderel)", "a druid of both fights is in both")
end)

T.Case("MB.Groups: all of a raid's trash gets marks, and the group can be sent the list", function()
    for instanceID in pairs(ns.Mobs.fights) do
        local set = {}
        local mobs = ns.UIRules.Search(ns.UIRules.KnownMobs("i:" .. instanceID), "", set)
        local known = {}
        for _, mob in ipairs(mobs) do if not mob.likely then known[#known + 1] = mob end end
        ns.UIRules.AddMany(set, known, "KILL")
        local trash = {}
        for key, rule in pairs(set) do if not (ns.Mobs.Get(rule.npcID, instanceID) or {}).boss then trash[key] = rule end end
        T.True(ns.Comms.PackRules("i:" .. instanceID, trash) ~= nil, "the trash of " .. instanceID .. " fits a message")
        local input = Raid({})
        input.rules = set
        for _, group in ipairs(MB.Groups(input, ns.Mobs.Sections(instanceID))) do
            for _, key in ipairs(group.keys) do
                T.True(group.marks[key].icon ~= nil, set[key].name .. " in " .. group.section.name)
            end
        end
    end
end)

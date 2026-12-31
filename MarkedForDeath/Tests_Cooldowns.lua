local addonName, ns = ...

--[[
Tests_Cooldowns: the raid cooldown window's cases: Cooldowns, and the pure halves of
CooldownWatch and UI_Cooldowns. Every case builds its own book; none touches the saved one.
]]

local T = ns.Tests
local Cooldowns = ns.Cooldowns
local Watch = ns.CooldownWatch
local UIC = ns.UICooldowns

local NOW = 1000000

local function Member(guid, class, extra)
    local m = { guid = guid, name = guid, class = class, online = true, dead = false }
    for k, v in pairs(extra or {}) do m[k] = v end
    return m
end

local function Book() return Cooldowns.NewBook(nil, NOW) end

local function Status(book, m, key, now)
    return Cooldowns.Status(book, m, Cooldowns.ByKey[key], now or NOW)
end

T.Case("Cooldowns.SPELLS: keys and ids are each used once, and the four he named are on", function()
    local keys, ids = {}, {}
    for _, spell in ipairs(Cooldowns.SPELLS) do
        T.Eq(keys[spell.key], nil, "one row for " .. spell.key)
        keys[spell.key] = true
        T.True(spell.cd > 0 and type(spell.icon) == "number" and spell.label and spell.name, spell.key .. " is whole")
        for _, id in ipairs(spell.ids) do
            T.Eq(ids[id], nil, "one row for spell " .. id)
            ids[id] = true
        end
        T.Eq(Cooldowns.Tracked({}, spell.key), spell.on == true, spell.key .. " starts as its row says")
    end
    for _, key in ipairs({ "rebirth", "soulstone", "ankh", "innervate" }) do
        T.True(Cooldowns.Tracked(nil, key), key .. " is tracked from the start")
    end
    T.Eq(Cooldowns.Tracked({ track = { rebirth = false } }, "rebirth"), false, "and can be turned off")
    T.True(Cooldowns.Tracked({ track = { shieldwall = true } }, "shieldwall"), "and another turned on")
    T.Eq(Cooldowns.Tracked({}, "nonsense"), false, "a key we do not have")
end)

T.Case("Cooldowns.Cast: any rank starts the timer, the wrong class or spell does not", function()
    local book, kaz = Book(), Member("Kaz", "DRUID")
    T.Eq(Status(book, kaz, "rebirth").state, "assumed", "nothing seen yet")
    T.True(Cooldowns.Cast(book, "Kaz", "DRUID", 20748, NOW), "rank 5")
    local s = Status(book, kaz, "rebirth", NOW + 60)
    T.Eq(s.state, "cooling", "running")
    T.Eq(s.left, 1740, "29 minutes left")
    T.True(s.estimated, "a talent might shorten it")
    T.Eq(Status(book, kaz, "rebirth", NOW + 1800).state, "assumed", "and over")
    T.Eq(Cooldowns.Cast(book, "Kaz", "DRUID", 5185, NOW), nil, "Healing Touch is not ours")
    T.Eq(Cooldowns.Cast(book, "Kaz", "MAGE", 29166, NOW), nil, "a mage has no Innervate")
    Cooldowns.Cast(book, "Kaz", "DRUID", 20748, NOW + 2)
    T.Eq(Status(book, kaz, "rebirth", NOW + 2).left, 1798, "the same cast seen twice counts once")
    Cooldowns.Cast(book, "Tank", "WARRIOR", 871, NOW, 240)
    T.Eq(Status(book, Member("Tank", "WARRIOR"), "shieldwall").left, 240, "a known length is used")
end)

T.Case("Cooldowns.Own: your own client's word, and what it cannot say", function()
    local book, me = Book(), Member("Me", "WARLOCK", { isMe = true })
    Cooldowns.Cast(book, "Me", "WARLOCK", 20765, NOW)
    T.Eq(Cooldowns.Own(book, "Me", "soulstone", { known = true, left = 0 }, NOW), false, "the spell is ready, the stone is not")
    T.Eq(Status(book, me, "soulstone").state, "cooling", "the cast stands")
    local shaman = Member("Sham", "SHAMAN", { isMe = true })
    Cooldowns.Own(book, "Sham", "ankh", { known = true, left = 1200, len = 2400 }, NOW)
    local s = Status(book, shaman, "ankh")
    T.Eq(s.left, 1200, "read from the client")
    T.Eq(s.len, 2400, "with the talented length")
    T.Eq(s.estimated, false, "and no guess")
    Cooldowns.Own(book, "Sham", "ankh", { known = true }, NOW)
    T.Eq(Status(book, shaman, "ankh").state, "cooling", "hidden in a fight: what was known stands")
    Cooldowns.Own(book, "Sham", "ankh", { known = true, left = 0 }, NOW)
    T.Eq(Status(book, shaman, "ankh").state, "ready", "the client says it is back")
    Cooldowns.Own(book, "Sham", "manatide", { known = false }, NOW)
    T.Eq(Status(book, shaman, "manatide"), nil, "a talent not taken has no bar")
end)

T.Case("Cooldowns.Status: a talent is not assumed until seen", function()
    local book, priest = Book(), Member("Pri", "PRIEST")
    T.Eq(Status(book, priest, "infusion"), nil, "no Power Infusion bar for every priest")
    Cooldowns.Cast(book, "Pri", "PRIEST", 10060, NOW)
    T.Eq(Status(book, priest, "infusion").state, "cooling", "until one is cast")
    T.Eq(Status(book, priest, "rebirth"), nil, "never another class's spell")
end)

T.Case("Cooldowns.Pack and Take: a player's cooldowns make the trip, whole and as JSON", function()
    local JSON = LibStub("LibICJSON-1.0")
    local mine, theirs = Book(), Book()
    Cooldowns.Cast(mine, "Kaz", "DRUID", 20748, NOW - 100)
    Cooldowns.Own(mine, "Kaz", "roar", { known = false }, NOW)
    local sent = Cooldowns.Pack(mine, "Kaz", "DRUID", NOW)
    T.Eq(sent.rebirth[1], 1700, "seconds left")
    T.Eq(sent.innervate, 0, "ready")
    T.Eq(sent.roar, nil, "left out: not known")
    T.Eq(Cooldowns.Pack(mine, "Rog", "ROGUE", NOW), nil, "a class with none says nothing")
    local wire = JSON.Decode(JSON.Encode({ t = "cd", s = sent }, { compact = true }))
    T.True(Cooldowns.Take(theirs, "Kaz", "DRUID", wire.s, NOW + 1), "taken")
    local kaz = Member("Kaz", "DRUID")
    T.Eq(Status(theirs, kaz, "rebirth", NOW + 1).left, 1700, "the same time left")
    T.Eq(Status(theirs, kaz, "rebirth", NOW + 1).estimated, false, "known, not guessed")
    T.Eq(Status(theirs, kaz, "innervate", NOW + 1).state, "ready", "said to be ready")
    T.Eq(Status(theirs, kaz, "roar", NOW + 1), nil, "and not theirs")
end)

T.Case("Cooldowns.Take: a bad message changes nothing", function()
    local book, kaz = Book(), Member("Kaz", "DRUID")
    Cooldowns.Cast(book, "Kaz", "DRUID", 29166, NOW)
    for label, bad in pairs({
        ["not a table"] = "x", ["too long"] = { rebirth = { 5, 99999 } }, ["more left than its length"] = { rebirth = { 900, 60 } },
        ["negative"] = { rebirth = { -5, 60 } }, ["a word"] = { rebirth = "soon" }, ["no numbers"] = { rebirth = {} },
        ["not whole"] = { rebirth = { 1.5, 60 } }, ["true"] = { innervate = true },
    }) do
        T.Eq(Cooldowns.Take(book, "Kaz", "DRUID", bad, NOW), false, label .. " is refused")
    end
    T.Eq(Status(book, kaz, "innervate").state, "cooling", "what was known stands")
    T.Eq(Cooldowns.Take(book, "Rog", "ROGUE", {}, NOW), false, "a class with none")
    Cooldowns.Take(book, "Kaz", "DRUID", { rebirth = 0, shieldwall = { 5, 60 } }, NOW)
    T.Eq(book.timers.Kaz.shieldwall, nil, "another class's spell is not kept")
end)

T.Case("Cooldowns.Same: only real news is sent", function()
    local a = { rebirth = { 1700, 1800 }, innervate = 0 }
    T.True(Cooldowns.Same(a, { rebirth = { 1640, 1800 }, innervate = 0 }, 60), "time passing is no news")
    T.Eq(Cooldowns.Same(a, { rebirth = { 1640, 1800 }, innervate = { 360, 360 } }, 60), false, "a new cast is")
    T.Eq(Cooldowns.Same(a, { rebirth = { 1640, 1800 } }, 60), false, "a spell lost is")
    T.True(Cooldowns.Same({ rebirth = { 10, 1800 } }, { rebirth = 0 }, 30), "one that ran out is not")
    T.Eq(Cooldowns.Same(nil, a, 0), false, "the first message is")
end)

T.Case("Cooldowns.Stone: the buff dates the warlock's cooldown", function()
    local book, lock = Book(), Member("Lock", "WARLOCK")
    Cooldowns.Stone(book, "Tank", "Lock", NOW + 600, NOW)
    T.Eq(Status(book, lock, "soulstone").left, 600, "cast 20 minutes ago, back in 10")
    T.Eq(book.stones.Tank, NOW + 600, "and the tank carries it")
    Cooldowns.Stone(book, "Heal", nil, NOW + 900, NOW)
    T.Eq(book.stones.Heal, NOW + 900, "a caster nobody named still leaves the holder")
end)

T.Case("Cooldowns.Revived: stone, Ankh, a seen Rebirth, then a guess", function()
    local book = Book()
    local tank, sham = Member("Tank", "WARRIOR"), Member("Sham", "SHAMAN")
    local one, two = Member("One", "DRUID"), Member("Two", "DRUID")
    book.stones.Tank = NOW + 100
    T.Eq(Cooldowns.Revived(book, "Tank", { tank, one }, NOW), "stone", "the Soulstone")
    T.Eq(book.stones.Tank, nil, "is spent")
    T.Eq(Status(book, one, "rebirth").state, "assumed", "and no druid is blamed")

    T.Eq(Cooldowns.Revived(book, "Sham", { sham, one }, NOW), "ankh", "a shaman's own")
    T.True(Status(book, sham, "ankh").estimated, "marked as a guess")

    T.Eq(Cooldowns.Revived(book, "Tank", { tank, one }, NOW), "rebirth", "one druid it can be")
    local s = Status(book, one, "rebirth")
    T.Eq(s.left, 1800, "started")
    T.True(s.estimated, "as a guess")

    T.Eq(Cooldowns.Revived(book, "Tank", { tank, one, two }, NOW + 10), "rebirth", "the first is spent, so the second")

    book = Book()
    T.Eq(Cooldowns.Revived(book, "Tank", { tank, one, two }, NOW), "maybe", "two it can be")
    T.Eq(Status(book, one, "rebirth").state, "maybe", "both are marked")
    T.Eq(Status(book, two, "rebirth").state, "maybe", "both are marked")
    T.Eq(Status(book, two, "rebirth", NOW + 1800).state, "assumed", "until it could not matter")
    Cooldowns.Click(book, "One", "rebirth", NOW)
    T.Eq(Status(book, one, "rebirth").state, "cooling", "a click settles it")

    book = Book()
    Cooldowns.Click(book, "One", "rebirth", NOW)
    T.Eq(Cooldowns.Revived(book, "Tank", { tank, one, two }, NOW + 20), "seen", "the clicked one explains it")
    T.Eq(Status(book, two, "rebirth", NOW + 20).state, "assumed", "so nobody else is marked")

    book = Book()
    one.dead, two.isMe = true, true
    T.Eq(Cooldowns.Revived(book, "Tank", { tank, one, two }, NOW), nil, "a dead druid and you, who would know")
end)

T.Case("Cooldowns.Revived: what was seen comes before a guess, and only who could is blamed", function()
    local tank, sham = Member("Tank", "WARRIOR"), Member("Sham", "SHAMAN")
    local one, two = Member("One", "DRUID"), Member("Two", "DRUID")

    local book = Book()
    Cooldowns.Cast(book, "Sham", "SHAMAN", 21169, NOW)
    T.Eq(Cooldowns.Revived(book, "Sham", { sham, one }, NOW + 1), "ankh", "an Ankh already on its timer")
    T.Eq(Status(book, one, "rebirth").state, "assumed", "is not the druid's doing")

    book = Book()
    Cooldowns.Click(book, "One", "rebirth", NOW)
    T.Eq(Cooldowns.Revived(book, "Sham", { sham, one }, NOW + 5), "seen", "a Rebirth just seen explains a shaman")
    T.Eq(Status(book, sham, "ankh").state, "assumed", "whose Ankh is still there")

    book = Book()
    one.online = false
    T.Eq(Cooldowns.Revived(book, "Tank", { tank, one }, NOW), nil, "an offline druid casts nothing")
    T.Eq(Cooldowns.Revived(book, "Tank", { tank, one, two }, NOW), "rebirth", "so it was the other")
    one.online = true

    book = Book()
    Cooldowns.Own(book, "One", "rebirth", { known = false }, NOW)
    T.Eq(Cooldowns.Revived(book, "Tank", { tank, one }, NOW), nil, "a druid without the spell")
    T.Eq(book.has.One.rebirth, false, "still has none")
end)

T.Case("Cooldowns.Life: only a death seen in this fight, watched and not released, is worked out", function()
    local function Play(steps, fightAt)
        local lives, back = { downed = {}, ghosts = {} }, nil
        for _, s in ipairs(steps) do
            back = Cooldowns.Life(lives, "Tank", { dead = s[2], ghost = s[3], fightAt = fightAt }, NOW + s[1])
            lives.lookedAt = NOW + s[1]
        end
        return back, lives
    end
    local back, lives = Play({ { 1, true }, { 2, true }, { 3, false } }, NOW)
    T.Eq(back, true, "died and came back")
    T.Eq(lives.downed.Tank, nil, "and is no longer down")
    T.Eq((Play({ { 1, true }, { 3, false } }, nil)), false, "not in a boss fight")
    T.Eq((Play({ { 1, true }, { 3, false } }, NOW + 2)), false, "died before this pull")
    T.Eq((Play({ { 1, true }, { 2, true, true }, { 4, false } }, NOW)), false, "released and ran back")
    T.Eq((Play({ { 1, true }, { 60, false } }, NOW)), false, "nobody was looking in between")
    T.Eq((Play({ { 1, false } }, NOW)), false, "never died")
end)

T.Case("Cooldowns.Click and Clear: started and taken back by hand", function()
    local book, kaz = Book(), Member("Kaz", "DRUID")
    T.True(Cooldowns.Click(book, "Kaz", "innervate", NOW), "started")
    T.Eq(Status(book, kaz, "innervate").left, 360, "six minutes")
    T.Eq(Cooldowns.Click(book, "Kaz", "innervate", NOW + 60), false, "a second click does not restart it")
    T.Eq(Status(book, kaz, "innervate", NOW + 60).left, 300, "it runs on")
    T.True(Cooldowns.Clear(book, "Kaz", "innervate"), "taken back")
    T.Eq(Status(book, kaz, "innervate").state, "assumed", "ready again")
    T.Eq(Cooldowns.Clear(book, "Kaz", "innervate"), false, "nothing left to clear")
end)

T.Case("Cooldowns.Rows and Fit: ready first, then the soonest, the dead last", function()
    local book = Book()
    local members = { Member("Ann", "DRUID"), Member("Bo", "DRUID"), Member("Cy", "DRUID", { dead = true }),
        Member("Di", "DRUID"), Member("Lock", "WARLOCK"), Member("Rog", "ROGUE") }
    Cooldowns.Cast(book, "Ann", "DRUID", 20748, NOW - 100)
    Cooldowns.Cast(book, "Bo", "DRUID", 20748, NOW - 900)
    local saved = { track = { innervate = false } }
    local names = {}
    local rows = Cooldowns.Rows(book, members, saved, NOW)
    for i, row in ipairs(rows) do names[i] = row.heading or row.name end
    T.Eq(table.concat(names, " "), "Battle res Di Bo Ann Cy Soulstone Lock", "in order, no heading with nobody under it")
    local cut, left = Cooldowns.Fit(rows, 6)
    T.Eq(#cut, 5, "a heading is never last")
    T.Eq(left, 1, "and the bar left out is counted")
    T.Eq(#Cooldowns.Fit(rows, 7), 7, "all of them when they fit")
    T.Eq(#Cooldowns.Rows(book, nil, saved, NOW), 0, "nobody")
end)

T.Case("Cooldowns.Callout: who is down and who can res them", function()
    local book = Book()
    local tank = Member("Panzer", "WARRIOR", { role = "TANK", dead = true })
    local mage = Member("Fizz", "MAGE", { dead = true })
    local kaz = Member("Kaz", "DRUID")
    local all = { tank, mage, kaz }
    local downed = { Panzer = NOW - 30, Fizz = NOW }
    T.Eq((Cooldowns.Callout(book, all, {}, NOW, downed)), "Panzer is down (+1): Kaz, battle res!", "the tank first")
    Cooldowns.Click(book, "Kaz", "rebirth", NOW)
    T.Eq((Cooldowns.Callout(book, all, {}, NOW, downed)), "Panzer is down (+1): no res for 30m", "when it is back")
    book.stones.Panzer = NOW + 5
    T.Eq((Cooldowns.Callout(book, all, {}, NOW, downed)), "Panzer is down (+1): has a Soulstone", "their own way up")
    T.Eq(Cooldowns.Callout(book, { kaz }, {}, NOW, downed), nil, "nobody down")
    T.Eq(Cooldowns.Callout(book, all, { track = { rebirth = false } }, NOW, downed), nil, "Rebirth not tracked")
    T.Eq((Cooldowns.Callout(Book(), { mage }, {}, NOW, downed)), "Fizz is down: no battle res", "no druid at all")
end)

T.Case("Cooldowns.Shows: for the leader by default, for all or nobody by choice", function()
    local lead = { kind = "raid", rank = "leader" }
    T.True(Cooldowns.Shows({}, lead), "leading a raid")
    T.True(Cooldowns.Shows({}, { kind = "raid", rank = "assist" }), "assisting one")
    T.Eq(Cooldowns.Shows({}, { kind = "raid", rank = "member" }), false, "a raider")
    T.Eq(Cooldowns.Shows({}, { kind = "party", rank = "leader" }), false, "a party")
    T.True(Cooldowns.Shows({ show = "group" }, { kind = "party", rank = "member" }), "every group")
    T.Eq(Cooldowns.Shows({ show = "group" }, { kind = "solo" }), false, "alone")
    T.Eq(Cooldowns.Shows({ show = "off" }, lead), false, "never")
end)

T.Case("Cooldowns.Clock, RowText and Parse", function()
    T.Eq(Cooldowns.Clock(252), "4:12", "minutes and seconds")
    T.Eq(Cooldowns.Clock(5.2, true), "~0:06", "an estimate, rounded up")
    T.Eq(Cooldowns.Clock(1741), "30m", "minutes past ten")
    T.Eq((Cooldowns.RowText({ state = "ready" })), "Ready", "known")
    T.Eq((Cooldowns.RowText({ state = "assumed" })), "Ready?", "not known")
    T.Eq((Cooldowns.RowText({ state = "ready", dead = true })), "dead", "cannot use it")
    T.Eq((Cooldowns.RowText({ state = "cooling", left = 60, offline = true })), "offline", "nor here")
    T.Eq(Cooldowns.Parse(""), "toggle", "nothing typed")
    T.Eq(Cooldowns.Parse(" LOCK "), "lock", "any case")
    T.Eq(Cooldowns.Parse("dance"), "refuse", "a word we do not have")
end)

T.Case("Cooldowns.NewBook: a saved book comes back without what is over or broken", function()
    local book = Cooldowns.NewBook({
        timers = { Kaz = { rebirth = { ends = NOW + 60, len = 1800, src = "report", at = NOW - 5 },
            innervate = { ends = NOW - 1, len = 360, src = "cast" }, nonsense = { ends = NOW + 5, len = 5, src = "cast" },
            roar = "x", tranquility = { ends = NOW + 999999, len = 300, src = "cast" } }, Old = "x" },
        stones = { Tank = NOW + 5, Gone = NOW - 5, Bad = "x" },
    }, NOW)
    T.Eq(book.timers.Kaz.rebirth.ends, NOW + 60, "one still running")
    T.Eq(book.timers.Kaz.innervate, nil, "one that is over")
    T.Eq(book.timers.Kaz.nonsense, nil, "a spell we do not have")
    T.Eq(book.timers.Kaz.tranquility, nil, "one days ahead")
    T.Eq(book.stones.Tank, NOW + 5, "a Soulstone")
    T.Eq(book.stones.Gone, nil, "one that ran out")
    T.Eq(next(Cooldowns.NewBook("x", NOW).timers), nil, "no table at all")
end)

T.Case("CooldownWatch.UnitKind: group members, not their pets, targets or nameplates", function()
    T.Eq(Watch.UnitKind("player"), "player", "you")
    T.Eq(Watch.UnitKind("raid17"), "raid", "a raider")
    T.Eq(Watch.UnitKind("party3"), "party", "a party member")
    for _, unit in ipairs({ "raidpet4", "raid4target", "party1target", "target", "nameplate3", "pet" }) do
        T.Eq(Watch.UnitKind(unit), nil, unit)
    end
    T.Eq(Watch.UnitKind(nil), nil, "nothing")
end)

T.Case("UICooldowns.Height and Sample: the sample shows every kind of bar", function()
    local sample = UIC.Sample(NOW)
    local rows = Cooldowns.Rows(sample.book, sample.members, {}, NOW)
    local states = {}
    for _, row in ipairs(rows) do states[row.heading and "heading" or row.state] = true end
    T.True(states.heading and states.cooling and states.ready and states.assumed, "each state is there")
    T.True(UIC.Height(rows) > UIC.Height({}), "rows add height")
    T.True((Cooldowns.Callout(sample.book, sample.members, {}, NOW, sample.downed)):find("Ironwall", 1, true), "the tank is called")
end)

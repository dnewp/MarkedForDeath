local addonName, ns = ...

--[[
Tests_LootCard: cases for GuildData (GuildData.lua, the lookups over the companion inbox) and LootCard
(LootCard.lua, the loot card rows and sort).
]]

local T = ns.Tests
local GuildData = ns.GuildData
local LootCard = ns.LootCard

T.Case("GuildData: nil-safe with no inbox; Prio reads only the asked team and phase", function()
    local source = GuildData.Source()
    GuildData.Use(function() return nil end)
    T.Eq(GuildData.Current(), nil, "no inbox")
    T.Eq(GuildData.Prio(nil, 3, 12, 1), nil, "no guild")
    local g = { prio = {
        { teamId = 3, phaseId = 12, items = { { itemId = 1, ranks = { { guid = "A", position = 1 } } } } },
        { teamId = 4, phaseId = 12, items = { { itemId = 1, ranks = { { guid = "B", position = 1 } } } } } } }
    T.Eq(GuildData.Prio(g, 4, 12, 1).B.position, 1, "team 4's list")
    T.Eq(GuildData.Prio(g, 4, 12, 1).A, nil, "not team 3's")
    T.Eq(next(GuildData.Prio(g, 3, 13, 1) or {}), nil, "another phase has nothing")
    GuildData.Use(source)
end)

T.Case("GuildData: wrong types read as empty, never an error", function()
    local g = { prio = { { teamId = 3, phaseId = 12, items = { { itemId = 1, ranks = { { guid = "A", position = "1" } } } } } },
        officerOnly = { infractions = {}, notes = "x" } }
    T.Eq(GuildData.Prio(g, 3, 12, 1).A, nil, "a string position is dropped")
    T.Eq(GuildData.Flags(g, "A").notes, 0, "notes not a list counts 0")
    g.officerOnly.evidence = { { teamId = 3, guid = "A", parse = "high", worn = { { slot = 5, itemLevel = 110 }, { slot = "x" } } },
        { teamId = 4, guid = "A", missingEnchants = 2 } }
    local ev = GuildData.Evidence(g, 3, "A")
    T.Eq(ev.parse, nil, "a string parse dropped"); T.Eq(#ev.worn, 1, "a bad worn entry dropped")
    T.Eq(GuildData.Evidence(g, 3, "B"), nil, "no row for B")
    T.Eq(GuildData.Evidence(g, 4, "A").missingEnchants, 2, "team 4's row, not team 3's")
    T.Eq(GuildData.Flags({}, "A"), nil, "no officerOnly, no flags")
end)

T.Case("GuildData.Team: by id, else most raid members, else nil", function()
    local g = { teams = { { id = 3, members = { "A", "B" } }, { id = 4, members = { "B", "C", "D" } } } }
    T.Eq(GuildData.Team(g, 3, {}).id, 3, "bound team")
    T.Eq(GuildData.Team(g, nil, { "C", "D", "A" }).id, 4, "two of three raiders")
    T.Eq(GuildData.Team(g, nil, { "Z" }), nil, "nobody on a team")
    T.Eq(GuildData.Team(g, nil, { "B" }).id, 3, "a tie goes to the lower id")
end)

T.Case("GuildData.Flags: active infractions only", function()
    local g = { officerOnly = { infractions = { { guid = "A" }, { guid = "A", excused = true }, { guid = "A", revoked = true } },
        notes = { { guid = "A" }, { guid = "B" } } } }
    local f = GuildData.Flags(g, "A")
    T.Eq(f.infractions, 1, "excused and revoked left out"); T.Eq(f.notes, 1, "own notes")
end)

T.Case("GuildData: Current is the source as is; Phase follows the player's guild", function()
    local doc = { guilds = { { name = "Example  Guild", realm = "Realm", phase = { id = 12, name = "Phase 2", startedAt = 50 } } } }
    local source = GuildData.Source()
    GuildData.Use(function() return doc end)
    T.True(GuildData.Current() == doc, "the same table, nothing added")
    local was = GuildData.me
    GuildData.me = nil
    T.Eq(GuildData.Phase().id, 0, "no guild known, no phase")
    GuildData.me = { guild = "example guild", realm = "Realm" }
    T.Eq(GuildData.Phase().name, "Phase 2", "name matches in any case")
    GuildData.me = { guild = "Example Guild", realm = "Classic Beta PvE 2" }
    T.Eq(GuildData.Phase().id, 12, "the realm is not compared: the site's is typed by hand")
    GuildData.me = was
    GuildData.Use(source)
end)

T.Case("GuildData.Wish and Bis: by GUID, by phase", function()
    local g = { wishlists = { { guid = "A", phaseId = 12, updatedAt = 5, items = {} } } }
    T.Eq(GuildData.Wish(g, 12, "A").updatedAt, 5, "found")
    T.Eq(GuildData.Wish(g, 13, "A"), nil, "other phase")
    T.Eq(GuildData.Wish(g, 12, "B"), nil, "other guid")
    local doc = { reference = { bis = {
        { spec = "MAGE:Arcane", phaseId = 12, items = { { slot = 1, itemId = 9, rank = 1 } } },
        { spec = "MAGE:Fire", phaseId = 12, owner = "A", items = { { slot = 1, itemId = 8, rank = 1 } } } } } }
    local b = GuildData.Bis(doc, 12, "A", "MAGE", 9)
    T.True(b.general and not b.own, "general list of the class")
    b = GuildData.Bis(doc, 12, "A", "MAGE", 8)
    T.True(b.own and not b.general, "own list")
    b = GuildData.Bis(doc, 12, "B", "MAGE", 8)
    T.True(not b.own, "someone else's own list is not B's")
    b = GuildData.Bis(doc, 12, "A", "PRIEST", 9)
    T.True(not b.general, "another class")
    T.True(not GuildData.Bis(nil, 12, "A", "MAGE", 9).own, "no doc")
    T.True(GuildData.Bis(doc, 12, "A", "MAGE", 9, "MAGE:Arcane").general, "the player's own spec's list")
    T.True(not GuildData.Bis(doc, 12, "A", "MAGE", 9, "MAGE:Frost").general, "another spec of the class is not")
end)

T.Case("GuildData.SyncWishlist: settles, then adopts the site's newer list", function()
    local doc = { guilds = { { name = "G", realm = "R", phase = { id = 12, name = "P", startedAt = 1 },
        wishlists = { { guid = "P-1", phaseId = 12, updatedAt = 500, items = { { itemId = 7, rank = 1 } } } } } } }
    local source = GuildData.Source()
    GuildData.Use(function() return doc end)
    local was = GuildData.me
    GuildData.me = { guild = "G", realm = "R" }
    local s = {}
    ns.Wishlist.Add(s, "P-1", 0, 3, 100)
    T.True(GuildData.SyncWishlist(s, "P-1", 200), "adopted")
    T.Eq(ns.Wishlist.Get(s, "P-1", 12).items[1], 7, "the site's list")
    T.Eq(GuildData.SyncWishlist(s, "P-1", 300), false, "same age is not newer")
    GuildData.me = nil
    T.Eq(GuildData.SyncWishlist(s, "P-1", 300), false, "no guild, nothing")
    T.Eq(GuildData.SyncWishlist(nil, "P-1", 300), false, "no store")
    GuildData.me = was
    GuildData.Use(source)
end)

-- LootCard fixture ----------------------------------------------------------------------

local ITEM = 30000

local function Guild()
    return {
        name = "G", realm = "R", phase = { id = 12, name = "P", startedAt = 1000 },
        teams = { { id = 3, name = "T3", members = { "G-bo", "G-cy" } }, { id = 4, name = "T4", members = { "G-bo" } } },
        prio = {
            { teamId = 3, phaseId = 12, items = { { itemId = ITEM, ranks = {
                { guid = "G-cy", position = 1 }, { guid = "G-bo", position = 2 } } } } },
            { teamId = 4, phaseId = 12, items = { { itemId = ITEM, ranks = { { guid = "G-bo", position = 1 } } } } },
        },
        wishlists = { { guid = "G-bo", phaseId = 12, updatedAt = 5, items = { { itemId = ITEM, rank = 1 } } } },
        officerOnly = {
            infractions = { { guid = "G-bo" } }, notes = {},
            evidence = { { teamId = 3, guid = "G-bo", spec = "WARRIOR:Protection",
                worn = { { slot = 11, itemLevel = 100 }, { slot = 12, itemLevel = 120 } },
                parse = { percentile = 87, kills = 4 }, attendance = { present = 7, nights = 8 },
                missingEnchants = 1, phaseItems = 2, activity = { dungeons = 5, otherRaids = 1 } } },
        },
    }
end

local MEMBERS = { bo = { guid = "G-bo", class = "WARRIOR" }, cy = { guid = "G-cy", class = "MAGE" },
    dee = { guid = "G-dee", class = "PRIEST" } }

local function Ctx()
    local guild = Guild()
    local history = { nights = {} }
    ns.LootHistory.Award(history, { at = 2000, itemId = 28000, instanceId = 1, instanceName = "X", difficulty = 9,
        winner = { name = "bo", guid = "G-bo", class = "WARRIOR" }, how = "roll" })
    return {
        itemId = ITEM, slots = {}, guild = guild, team = guild.teams[1], phaseId = 12, phaseStart = 1000,
        doc = { guilds = { guild }, reference = { bis = {
            { spec = "WARRIOR:Protection", phaseId = 12, items = { { slot = 1, itemId = ITEM, rank = 1 } } } } } },
        member = function(who) return MEMBERS[who] end,
        ilvl = function(id) if id == ITEM then return 125 elseif id == 29000 then return 115 end return nil end,
        history = history, crossed = {}, attendance = function() return 3 end,
        ownWish = function() return nil end,
    }
end

local function Council(answers, equipped)
    local s = ns.LootCouncil.New({ ITEM }, 60, 1000, {})
    for _, who in ipairs({ "bo", "cy", "dee" }) do
        if answers[who] then
            ns.LootCouncil.Answer(s, who, ITEM, answers[who], "", equipped and equipped[who], 1001)
        end
    end
    return ns.LootCouncil.Rows(s, ITEM)
end

local function Names(rows)
    local out = {}
    for i, r in ipairs(rows) do out[i] = r.who end
    return table.concat(out, ",")
end

local function ByName(rows)
    local out = {}
    for _, r in ipairs(rows) do out[r.who] = r end
    return out
end

T.Case("LootCard.Sort: prio place first, then answer and votes; no place last", function()
    local rows = LootCard.Rows(Council({ bo = "BIS", cy = "OS", dee = "BIS" }), Ctx())
    LootCard.Sort(rows)
    T.Eq(Names(rows), "cy,bo,dee", "place 1, place 2, then no place")
end)

T.Case("LootCard: crossed names drop below the uncrossed", function()
    local ctx = Ctx(); ctx.crossed = { ["G-cy"] = 500 }
    local rows = LootCard.Rows(Council({ bo = "MS", cy = "BIS" }), ctx)
    LootCard.Sort(rows)
    T.Eq(Names(rows), "bo,cy", "cy was crossed off")
    T.Eq(rows[2].prio.crossed, true, "and says so")
end)

T.Case("LootCard: the current team's prio only", function()
    local ctx = Ctx(); ctx.team = ctx.guild.teams[2]   -- team 4
    local rows = LootCard.Rows(Council({ bo = "MS", cy = "MS" }), ctx)
    T.Eq(ByName(rows).bo.prio.place, 1, "team 4's place"); T.Eq(ByName(rows).cy.prio, nil, "not on team 4's list")
end)

T.Case("LootCard.Upgrade: item level, empty slot, unknown never 0", function()
    local u = LootCard.Upgrade(125, 100, true)
    T.Eq(u.pct, 25, "125 over 100"); T.Eq(u.by, "ilvl", "by item level")
    u = LootCard.Upgrade(nil, 100, true)
    T.Eq(u.unknown, true, "not cached or hidden"); T.Eq(u.pct, nil, "never 0")
    u = LootCard.Upgrade(125, nil, false)
    T.Eq(u.unknown, false, "empty slot is known"); T.Eq(u.pct, nil, "with no percent")
    u = LootCard.Upgrade(125, nil, true)
    T.Eq(u.unknown, true, "wearing something we can't read")
end)

T.Case("LootCard: no inbox leaves the guild columns nil and still sorts", function()
    local ctx = Ctx(); ctx.doc, ctx.guild, ctx.team = nil, nil, nil
    local rows = LootCard.Rows(Council({ bo = "OS", cy = "BIS" }), ctx)
    LootCard.Sort(rows)
    T.Eq(Names(rows), "cy,bo", "answer order with no prio")
    T.Eq(rows[2].prio, nil, "no prio"); T.Eq(rows[2].flags, nil, "no flags"); T.Eq(rows[2].bis, nil, "no bis")
    T.Eq(rows[2].last.phaseItems, 1, "loot history is local, still there")
end)

T.Case("LootCard: wish, BiS, flags, last loot, local attendance, upgrade over what they wear", function()
    local ctx = Ctx(); ctx.slots = { 5 }                -- chest: nothing worn there, so the sent item counts
    ctx.guild.officerOnly.evidence[1].phaseItems = nil   -- the site gave no count: local awards are used
    local rows = LootCard.Rows(Council({ bo = "BIS", dee = "MS" }, { bo = 29000 }), ctx)
    local bo, dee = ByName(rows).bo, ByName(rows).dee
    T.Eq(bo.wish, 1, "first on bo's wishlist"); T.Eq(bo.bis.general, true, "a warrior spec's general list")
    T.Eq(dee.bis.general, false, "not on a priest list")
    T.Eq(bo.flags.infractions, 1, "one active"); T.Eq(bo.upgrade.pct, 9, "125 over 115")
    T.Eq(bo.last.phaseItems, 1, "one award since the phase began"); T.Eq(dee.att, 3, "local count")
    T.Eq(dee.skill, nil, "no evidence, no parse")
end)

T.Case("LootCard: evidence fills skill, enchants, activity, attendance; upgrade over the lowest worn slot", function()
    local ctx = Ctx(); ctx.slots = { 11, 12 }
    local bo = ByName(LootCard.Rows(Council({ bo = "BIS" }, { bo = 29000 }), ctx)).bo
    T.Eq(bo.skill, 87, "parse"); T.Eq(bo.ench, 1, "missing enchants"); T.Eq(bo.act.dungeons, 5, "activity")
    T.Eq(bo.att.present, 7, "site attendance"); T.Eq(bo.att.nights, 8, "of 8")
    T.Eq(bo.last.phaseItems, 2, "the site's count wins")
    T.Eq(bo.upgrade.pct, 25, "125 over the lower ring, 100, not the sent item")
    ctx.team = ctx.guild.teams[2]
    T.Eq(ByName(LootCard.Rows(Council({ bo = "BIS" }), ctx)).bo.skill, nil, "team 3's evidence is not used on team 4")
end)

T.Case("LootCard: own wishlist when the inbox has no entry; ties keep the inbox order", function()
    local ctx = Ctx()
    ctx.ownWish = function(guid)
        if guid == "G-dee" then return { items = { 1, ITEM }, extras = { [ITEM] = { offspec = true } } } end
    end
    local dee = ByName(LootCard.Rows(Council({ dee = "MS" }), ctx)).dee
    T.Eq(dee.wish, 2, "own list rank"); T.Eq(dee.wishOff, true, "marked offspec")
    ctx.guild.prio[1].items[1].ranks = { { guid = "G-cy", position = 4 }, { guid = "G-bo", position = 4 } }
    local rows = LootCard.Rows(Council({ bo = "BIS", cy = "OS" }), ctx)
    LootCard.Sort(rows)
    T.Eq(Names(rows), "cy,bo", "both 4+, the inbox lists cy first")
end)

T.Case("LootCard: a member the client cannot resolve leaves every guild column nil", function()
    local ctx = Ctx(); ctx.member = function() return nil end
    local r = LootCard.Rows(Council({ bo = "BIS" }, { bo = 29000 }), ctx)[1]
    T.Eq(r.prio, nil, "no prio"); T.Eq(r.wish, nil, "no wish"); T.Eq(r.bis, nil, "no bis")
    T.Eq(r.flags, nil, "no flags"); T.Eq(r.att, nil, "no attendance"); T.Eq(r.last, nil, "no last loot")
    T.Eq(LootCard.Upgrade(0, 100, true).unknown, true, "an item level of 0 is unknown")
    T.Eq(LootCard.Upgrade(0, 100, true).pct, nil, "and has no percent")
end)

T.Case("UILootCard.Cells: dashes for missing data, unknown upgrade in warn", function()
    local UILootCard = ns.UILootCard
    local c = UILootCard.Cells({ who = "bo", upgrade = { unknown = true } })
    T.Eq(c.prio[1], "-", "no prio"); T.Eq(c.prio[2], "textDim", "dim")
    T.Eq(c.upg[1], "unknown", "hidden item"); T.Eq(c.upg[2], "warn", "flagged")
    c = UILootCard.Cells({ who = "bo", prio = { place = 2, crossed = true }, upgrade = { pct = 12, by = "ilvl" },
        flags = { infractions = 1, notes = 0 } })
    T.Eq(c.prio[1], "2 x", "crossed"); T.Eq(c.upg[1], "+12%", "percent"); T.Eq(c.flags[2], "warn", "an infraction")
    T.Eq(UILootCard.Cells({ who = "x", prio = { place = 4 }, upgrade = { unknown = false } }).prio[1], "4+", "4+")
end)

T.Case("UILootCard.Cells: each column's words", function()
    local UILootCard = ns.UILootCard
    local now = 1000000
    local c = UILootCard.Cells({ who = "bo", wish = 2, wishOff = true, upgrade = { unknown = false },
        bis = { own = true, general = true }, att = { present = 7, nights = 8 }, skill = 87.4,
        last = { at = now - 3 * 86400, phaseItems = 1 }, ench = 0, flags = { infractions = 0, notes = 0 },
        act = { dungeons = 5, otherRaids = 1 } }, now)
    T.Eq(c.wish[1], "2 off", "offspec wish"); T.Eq(c.upg[1], "empty slot", "nothing worn there")
    T.Eq(c.bis[1], "both", "own and list"); T.Eq(c.att[1], "7/8", "site attendance")
    T.Eq(c.skill[1], "87", "a whole percentile"); T.Eq(c.last[1], "3d", "an age")
    T.Eq(c.ench[1], "0", "none missing"); T.Eq(c.flags[1], "0", "no flags"); T.Eq(c.flags[2], "text", "not warn")
    T.Eq(c.act[1], "5/1", "dungeons over other raids")
    c = UILootCard.Cells({ who = "bo", wish = 1, att = 3, upgrade = { pct = -3, by = "ilvl" },
        bis = { own = false, general = true }, last = { phaseItems = 2 } }, now)
    T.Eq(c.wish[1], "1", "main spec wish"); T.Eq(c.att[1], "3", "local nights"); T.Eq(c.upg[1], "-3%", "a downgrade")
    T.Eq(c.bis[1], "list", "the general list"); T.Eq(c.last[1], "-", "no date"); T.Eq(c.last[2], "textDim", "dim")
    T.Eq(UILootCard.Cells({ who = "x", bis = { own = false, general = false } }).bis[1], "-", "on no list")
    T.Eq(UILootCard.Cells({ who = "x", act = { dungeons = 5 } }).act[1], "5/-", "half known")
end)

T.Case("UILootCard.Footer: the guild data's age, or what is blank without it", function()
    local UILootCard = ns.UILootCard
    T.Eq(UILootCard.Footer(nil, 100), "No guild data: prio and officer columns are blank. The companion app fills them.",
        "no inbox")
    T.Eq(UILootCard.Footer({ generatedAt = 1000 }, 1000 + 3 * 3600), "Guild data from 3 hours ago", "hours")
    T.Eq(UILootCard.Footer({ generatedAt = 1000 }, 1000 + 2 * 86400 + 5), "Guild data from 2 days ago", "days")
    T.Eq(UILootCard.Footer({ generatedAt = 1000 }, 1030), "Guild data from 1 minute ago", "never under a minute")
end)

T.Case("UILootCard.TipLines: says why a column is blank; CardRows is empty off the council", function()
    local UILootCard = ns.UILootCard
    local function Has(lines, text)
        for _, l in ipairs(lines) do if l[1]:find(text, 1, true) then return l end end
        return nil
    end
    local lines = UILootCard.TipLines({ who = "bo", answer = "MS", guid = "G-bo", upgrade = { unknown = true } }, 0, {})
    T.True(Has(lines, "Prio: blank, no guild data") ~= nil, "no inbox named as the reason")
    T.Eq(Has(lines, "Upgrade: unknown")[2], true, "unknown upgrade line is dim")
    local guild = { teams = {}, prio = {} }
    lines = UILootCard.TipLines({ who = "bo", guid = "G-bo", upgrade = { pct = 12, by = "ilvl", from = 1 } }, 0,
        { doc = {}, guild = guild, team = { id = 3 } })
    T.True(Has(lines, "not on this item's prio list") ~= nil, "on the team, not on the list")
    T.True(Has(lines, "Skill: blank, officer data is not in") ~= nil, "no officerOnly")
    T.True(Has(lines, "+12% item level, over") ~= nil, "what the upgrade is over")
    T.Eq(#ns.LootMaster.CardRows(1), 0, "no council session, no rows")
end)

T.Case("LootCard: an item nobody wears has no upgrade; a newer own wishlist beats the inbox", function()
    local ctx = Ctx()
    ctx.slots = {}
    local bo = ByName(LootCard.Rows(Council({ bo = "BIS" }), ctx)).bo
    T.Eq(bo.upgrade, nil, "a token: no upgrade")
    T.Eq(ns.UILootCard.Cells(bo).upg[1], "-", "a dash, not empty slot")
    local own = { items = { 1, 2, ITEM }, extras = {}, updatedAt = 100 }
    ctx.ownWish = function(guid) if guid == "G-bo" then return own end end
    T.Eq(ByName(LootCard.Rows(Council({ bo = "BIS" }), ctx)).bo.wish, 3, "own list changed after the site's (5)")
    own.updatedAt = 4
    T.Eq(ByName(LootCard.Rows(Council({ bo = "BIS" }), ctx)).bo.wish, 1, "the site's newer entry")
end)

T.Case("LootCard.Cross: kept per phase, team and item", function()
    local store = {}
    LootCard.Cross(store, 12, 3, 30000, "G-cy", 500)
    T.Eq(LootCard.Crossed(store, 12, 3, 30000)["G-cy"], 500, "kept with when")
    T.Eq(next(LootCard.Crossed(store, 12, 4, 30000)), nil, "other team untouched")
    T.Eq(next(LootCard.Crossed(nil, 12, 3, 30000)), nil, "no store, nothing crossed")
    T.Eq(LootCard.Cross(store, 12, nil, 30000, "G-cy", 500), false, "never without a team")
    LootCard.Cross(store, 12, 3, 30000, "G-cy", 900)
    T.Eq(LootCard.Crossed(store, 12, 3, 30000)["G-cy"], 500, "the first when is kept")
end)

T.Case("LootCard.Why: prio place and the council's votes", function()
    local why = LootCard.Why({ prio = { place = 2 }, answer = "BIS", votes = 3, voters = { "a", "b", "c" } }, 3, 12)
    T.Eq(why.prio.place, 2, "place")
    T.Eq(why.prio.teamId, 3, "team")
    T.Eq(why.prio.phase, 12, "phase")
    T.Eq(#why.council.voters, 3, "who voted")
    T.Eq(LootCard.Why({ answer = "MS", votes = 0, voters = {} }, 3, 12).prio, nil, "no place, no prio")
    T.Eq(LootCard.Why({ prio = { place = 2, crossed = true }, answer = "MS" }, 3, 12).prio, nil,
        "already crossed off before this award: no prio")
end)

local function AwardCtx(teamId, raid)
    local guild = Guild()
    local doc = { guilds = { guild } }
    local ctx, extra = ns.LootMaster.CardBase(doc, "G", teamId, raid, guild.phase, ITEM, {})
    ctx.slots = {}
    ctx.member = function(who) return MEMBERS[who] end
    return ctx, extra
end

T.Case("LootMaster.CardBase: the bound team wins over the raid majority", function()
    -- bo and cy are in the raid: team 3 holds both, team 4 only bo
    local ctx = AwardCtx(4, { "G-bo", "G-cy" })
    T.Eq(ctx.team.id, 4, "the bound team")
    local majority = AwardCtx(nil, { "G-bo", "G-cy" })
    T.Eq(majority.team.id, 3, "no binding: the raid majority")
    T.Eq(ctx.phaseId, 12, "phase")
end)

T.Case("LootMaster.AwardWhy: prio and voters kept, and the winner crossed off", function()
    local ctx, extra = AwardCtx(3, { "G-bo", "G-cy" })
    local store = {}
    local why = ns.LootMaster.AwardWhy(ctx, extra, { name = "cy", guid = "G-cy" },
        { answer = "BIS", votes = 2, voters = { "a", "b" } }, store, 700)
    T.Eq(why.prio.place, 1, "place"); T.Eq(why.prio.teamId, 3, "team"); T.Eq(why.prio.phase, 12, "phase")
    T.Eq(#why.council.voters, 2, "voters")
    T.Eq(LootCard.Crossed(store, 12, 3, ITEM)["G-cy"], 700, "crossed off")
end)

T.Case("LootMaster.AwardWhy: a winner off the list or unknown leaves no prio and no cross", function()
    local ctx, extra = AwardCtx(3, { "G-bo", "G-cy" })
    local store = {}
    local why = ns.LootMaster.AwardWhy(ctx, extra, { name = "dee", guid = "G-dee" }, nil, store, 700)
    T.Eq(why.prio, nil, "not on the list")
    why = ns.LootMaster.AwardWhy(ctx, extra, { name = "nobody" }, nil, store, 700)
    T.Eq(why.prio, nil, "no guid match")
    T.Eq(next(store), nil, "nothing crossed")
end)

T.Case("LootCard.Uncross: takes the winner off the cross-off, nobody else", function()
    local store = {}
    LootCard.Cross(store, 12, 3, 30000, "G-cy", 500)
    LootCard.Cross(store, 12, 3, 30000, "G-bo", 510)
    T.Eq(LootCard.Uncross(store, 12, 3, 30000, "G-cy"), true, "removed")
    T.Eq(LootCard.Crossed(store, 12, 3, 30000)["G-cy"], nil, "cy is back on the prio")
    T.Eq(LootCard.Crossed(store, 12, 3, 30000)["G-bo"], 510, "bo stays crossed")
    T.Eq(LootCard.Uncross(store, 12, 3, 30000, "G-cy"), false, "twice is a no-op")
    T.Eq(LootCard.Uncross(nil, 12, 3, 30000, "G-cy"), false, "no store")
    T.Eq(LootCard.Uncross(store, 99, 3, 30000, "G-bo"), false, "other phase untouched")
end)

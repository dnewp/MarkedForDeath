local addonName, ns = ...

--[[
Tests_Companion: cases for the Logs Forever companion's inbox reader (Inbox.lua), officer
ranks, links and the export block (Export.lua). Every case builds its own tables; none
touches the real global.
]]

local T = ns.Tests
local Inbox = ns.Inbox
local Officers = ns.Officers
local Link = ns.Link
local Schema = ns.Schema
local JSON = LibStub("LibICJSON-1.0")

local NOW = 1764460800

-- The body as the companion writes it: the base document with `fields` laid over it.
local function Body(fields)
    local doc = { format = "mfd-inbox", version = 1, generatedAt = NOW - 60 }
    for k, v in pairs(fields or {}) do doc[k] = v end
    return JSON.Encode(doc)
end

-- The global as the companion's file sets it, with `fields` laid over it (`body` replaces the body).
local function Box(fields, body)
    local box = { v = 1, at = NOW - 60, body = body or Body() }
    for k, v in pairs(fields or {}) do box[k] = v end
    return box
end

T.Case("Inbox.Read: no inbox is not an error", function()
    local doc, why = Inbox.Read(nil, NOW)
    T.Eq(doc, nil, "no doc"); T.Eq(why, nil, "and nothing to say")
end)
T.Case("Inbox.Read: refuses what is not ours, and says why", function()
    local cases = {
        { Body(), "a string, not the table", "not a table" },
        { Box({ v = 2 }), "a newer companion", "newer companion" },
        { Box({ body = 42 }), "a body that is not text", "no text body" },
        { Box({ body = string.rep(" ", Inbox.MAX_BYTES + 1) }), "over 1 MB", "over 1 MB" },
        { Box({ body = Body() .. "\0" }), "a control byte", "control characters" },
        { Box({ body = "{not json" }), "does not read", "does not read as JSON" },
        { Box({ body = JSON.Encode({ format = "mfd-attendance", version = 1 }) }), "another format", "not a Marked For Death inbox" },
        { Box({ body = Body({ version = 2 }) }), "a newer inbox version", "is a newer version" },
        { Box({ at = NOW - Inbox.MAX_AGE - 1 }), "days old", "^the inbox is %d+ days old" },
        { Box({ at = NOW + Inbox.MAX_AHEAD + 1 }), "in the future", "^the inbox is dated in the future" },
        { Box({ at = "soon" }), "no date", "^the inbox has no date" },
        { Box({}, Body({ generatedAt = NOW - Inbox.MAX_AGE - 86400 })), "site date 4 days old, fresh at", "^the inbox data is %d+ days old" },
        { Box({}, Body({ generatedAt = NOW + Inbox.MAX_AHEAD + 1 })), "site date in the future, fresh at", "^the inbox data is dated in the future" },
        { Box({}, Body({ generatedAt = "yesterday" })), "site date not a number", "body has no date" },
        { Box({}, JSON.Encode({ format = "mfd-inbox", version = 1 })), "body with no generatedAt", "body has no date" },
    }
    for _, c in ipairs(cases) do
        local doc, why = Inbox.Read(c[1], NOW)
        T.Eq(doc, nil, c[2] .. ": no doc")
        T.True(type(why) == "string" and why:find(c[3]) ~= nil,
            c[2] .. ": the reason names its own check, got " .. tostring(why))
    end
end)
T.Case("Inbox.Read: the edges of every limit are accepted", function()
    T.True(Inbox.Read(Box({ at = NOW - Inbox.MAX_AGE }), NOW) ~= nil, "at exactly MAX_AGE old")
    T.True(Inbox.Read(Box({ at = NOW + Inbox.MAX_AHEAD }), NOW) ~= nil, "at exactly MAX_AHEAD ahead")
    T.True(Inbox.Read(Box({}, Body({ generatedAt = NOW - Inbox.MAX_AGE })), NOW) ~= nil,
        "generatedAt exactly MAX_AGE old")
    T.True(Inbox.Read(Box({}, Body({ generatedAt = NOW + Inbox.MAX_AHEAD })), NOW) ~= nil,
        "generatedAt exactly MAX_AHEAD ahead")
    local body = Body()
    body = body .. string.rep(" ", Inbox.MAX_BYTES - #body)
    T.Eq(#body, Inbox.MAX_BYTES, "the padded body")
    T.True(Inbox.Read(Box({ body = body }), NOW) ~= nil, "a body of exactly MAX_BYTES")
end)
T.Case("Inbox.Read: an endless date is no date", function()
    for _, at in ipairs({ math.huge, -math.huge }) do
        local doc, why = Inbox.Read(Box({ at = at }), NOW)
        T.Eq(doc, nil, tostring(at) .. ": no doc")
        T.True(why and why:find("has no date"), tostring(at) .. ": no date, got " .. tostring(why))
    end
    for _, made in ipairs({ "1e999", "-1e999" }) do
        local body = '{"format":"mfd-inbox","version":1,"generatedAt":' .. made .. '}'
        local doc, why = Inbox.Read(Box({}, body), NOW)
        T.Eq(doc, nil, made .. ": no doc")
        T.True(why and why:find("body has no date"), made .. ": no date, got " .. tostring(why))
    end
end)
T.Case("Inbox.Read: a fresh inbox reads, UTF-8, tabs and line breaks allowed", function()
    local doc = Inbox.Read(Box({ body = (Body({ user = { id = "1", name = "Zoë" } }):gsub(",", ",\n\t")) }), NOW)
    T.Eq(doc.at, NOW - 60, "the companion's date")
    T.Eq(doc.generatedAt, NOW - 60, "the site's date, for show")
end)
T.Case("Inbox.Read: never raises, whatever the JSON holds", function()
    for _, body in ipairs({ "[]", "null", "\"x\"", Body({ guilds = 5 }), Body({ characters = { 1, "a", {} } }) }) do
        local ok = pcall(Inbox.Read, Box({ body = body }), NOW)
        T.True(ok, "no error for " .. body:sub(1, 20))
    end
end)

-- Two characters, and an officer's guild with every section filled in.
local G1, G2 = "Player-5826-0A1B2C3D", "Player-5826-0F0F0F0F"

local function FullGuild(fields)
    local guild = {
        id = 7, name = "Example Guild", realm = "Forever",
        officer = true, officerRanks = { 0, 1 }, prioVisible = false,
        phase = { id = 12, name = "Phase 1", startedAt = NOW - 86400 },
        teams = { {
            id = 3, name = "Core A", members = { G1, G2 },
            schedule = { { weekday = 2, start = "20:00", timeZone = "America/New_York", graceMinutes = 10 } },
            nextStarts = { NOW + 3600, NOW + 90000 },
        } },
        wishlists = { {
            guid = G1, phaseId = 12, updatedAt = NOW - 600,
            items = {
                { itemId = 19019, rank = 1 },
                { itemId = 19137, rank = 2, offspec = true, note = "for tanking" },
            },
        } },
        prio = { {
            teamId = 3, phaseId = 12, updatedAt = NOW - 600,
            items = { { itemId = 19019, ranks = {
                { guid = G1, position = 1, crossed = false },
                { guid = G2, position = 4, crossed = true, awardedAt = NOW - 300 },
            } } },
        } },
        officerOnly = {
            infractions = { {
                id = 41, guid = G2, kind = "late", at = NOW - 7200, by = "auto",
                excused = false, revoked = false,
            } },
            notes = { { id = 42, guid = G2, text = "Brings flasks", by = "ExampleUser", at = NOW - 7200 } },
        },
    }
    for k, v in pairs(fields or {}) do guild[k] = v end
    return guild
end

-- The whole box: a user, a character, `guild` (FullGuild() by default) and reference data,
-- with `extra` laid over the top-level fields.
local function FullBox(guild, extra)
    local fields = {
        user = { id = "1234", name = "ExampleUser" },
        characters = { { guid = G1, name = "First Surname", linked = true } },
        acknowledged = { snapshotsUpTo = NOW - 900, attendanceUpTo = NOW - 900 },
        guilds = { guild or FullGuild() },
        reference = {
            bis = { { spec = "Protection", phaseId = 12, items = { { slot = 1, itemId = 19019, rank = 1 } } } },
            weights = { { spec = "Protection", weights = { Stamina = 1.5, Armor = 0.1 } } },
        },
    }
    for k, v in pairs(extra or {}) do fields[k] = v end
    return Box({}, Body(fields))
end

-- One loot card evidence row as S2 sends it, with `fields` laid over it.
local function Evidence(fields)
    local row = {
        teamId = 3, guid = G2, spec = "MAGE:Arcane",
        worn = { { slot = 1, itemId = 19019, itemLevel = 71 } }, gearAt = NOW - 3600,
        missingEnchants = 2,
        parse = { percentile = 87, kills = 6 },
        attendance = { present = 7, nights = 8 },
        lastLoot = { at = NOW - 1800, itemId = 18814 }, phaseItems = 2,
        activity = { dungeons = 5, otherRaids = 1 },
        flags = { infractions = 1, notes = 0 },
    }
    for k, v in pairs(fields or {}) do row[k] = v end
    return row
end

-- The evidence rows of the one guild in a box whose guild carries `rows`.
local function EvidenceOf(rows)
    local guild = FullGuild()
    guild.officerOnly.evidence = rows
    local doc = Inbox.Read(FullBox(guild), NOW)
    return doc.guilds[1].officerOnly.evidence, doc
end

-- True when `s` shows as written: every "|" doubled and no control byte.
local function Clean(s)
    return type(s) == "string" and not s:gsub("||", ""):find("|", 1, true)
        and not s:find("[%z\1-\31]")
end

T.Case("Inbox sections: a full guild reads", function()
    local doc, why = Inbox.Read(FullBox(), NOW)
    T.True(doc, "a doc, got " .. tostring(why))
    T.Eq(doc.dropped, 0, "nothing dropped")
    T.Eq(doc.user.id, 1234, "the user id, from text")
    T.Eq(doc.user.name, "ExampleUser", "the user name")
    T.Eq(doc.characters[1].guid, G1, "a character")
    T.Eq(doc.characters[1].linked, true, "linked")
    T.Eq(doc.acknowledged.snapshotsUpTo, NOW - 900, "acknowledged")
    local guild = doc.guilds[1]
    T.Eq(guild.id, 7, "guild id")
    T.Eq(guild.name, "Example Guild", "guild name")
    T.Eq(guild.officer, true, "officer")
    T.Eq(guild.officerRanks[2], 1, "officer ranks")
    T.Eq(guild.phase.id, 12, "phase")
    T.Eq(#guild.teams, 1, "one team")
    local team = guild.teams[1]
    T.Eq(team.members[1], G1, "a member is the GUID")
    T.Eq(team.schedule[1].weekday, 2, "weekday")
    T.Eq(team.schedule[1].start, "20:00", "start")
    T.Eq(team.nextStarts[2], NOW + 90000, "next starts")
    T.Eq(guild.wishlists[1].items[2].rank, 2, "wishlist rank")
    T.Eq(guild.wishlists[1].items[2].offspec, true, "offspec")
    T.Eq(guild.wishlists[1].items[2].note, "for tanking", "wishlist note")
    T.Eq(guild.prio[1].items[1].ranks[2].crossed, true, "crossed")
    T.Eq(guild.prio[1].items[1].ranks[2].awardedAt, NOW - 300, "awarded")
    T.Eq(guild.officerOnly.infractions[1].kind, "late", "infraction kind")
    T.Eq(guild.officerOnly.notes[1].text, "Brings flasks", "note")
    T.Eq(doc.reference.bis[1].items[1].itemId, 19019, "bis")
    T.Eq(doc.reference.weights[1].weights.Stamina, 1.5, "weights")
end)

T.Case("Inbox sections: one bad entry goes, the rest stay", function()
    local guild = FullGuild()
    table.insert(guild.wishlists[1].items, { itemId = "x", rank = 3 })
    table.insert(guild.teams[1].members, "Bob")
    table.insert(guild.officerOnly.infractions, { id = 43, guid = G1, kind = "theft", at = NOW - 60, by = "auto" })
    local doc = Inbox.Read(FullBox(guild), NOW)
    T.True(doc, "a doc")
    T.Eq(doc.dropped, 3, "three dropped")
    local g = doc.guilds[1]
    T.Eq(#g.wishlists[1].items, 2, "the good wishlist items stay")
    T.Eq(#g.teams[1].members, 2, "the good members stay")
    T.Eq(g.teams[1].members[2], G2, "the second member")
    T.Eq(#g.officerOnly.infractions, 1, "the good infraction stays")
    T.Eq(g.officerOnly.infractions[1].id, 41, "and it is the right one")
end)

T.Case("Inbox sections: free text is cleaned, never shown as a link", function()
    local guild = FullGuild()
    guild.officerOnly.notes[1].text = "a|Hitem:1|hX|h\1b" .. string.rep("y", 600)
    guild.officerOnly.infractions[1].note = string.rep("x", 499) .. "|"
    guild.officerOnly.notes[2] = { id = 44, guid = G1, text = string.rep("x", 499) .. "\195\169", at = NOW - 60 }
    guild.wishlists[1].items[1].note = string.rep("x", 499) .. "\195\169"
    guild.wishlists[1].items[2].note = string.rep("\195\169", 130) .. "|"
    local doc = Inbox.Read(FullBox(guild), NOW)
    local g = doc.guilds[1]
    local text = g.officerOnly.notes[1].text
    T.True(Clean(text), "no single | and no control byte: " .. text:sub(1, 30))
    T.True(#text <= 500, "at most 500 bytes, got " .. #text)
    T.Eq(text:sub(1, 14), "a||Hitem:1||hX", "the pipes doubled")
    T.Eq(g.officerOnly.infractions[1].note, string.rep("x", 499), "a doubled pipe is never cut in half")
    T.Eq(g.officerOnly.notes[2].text, string.rep("x", 499), "500 bytes never ends inside a character")
    T.Eq(g.wishlists[1].items[1].note, string.rep("x", 120), "a wishlist note is cut to 120 characters")
    T.Eq(g.wishlists[1].items[2].note, string.rep("\195\169", 120), "on a UTF-8 boundary")
end)

T.Case("Inbox sections: officer data only for officers", function()
    local doc = Inbox.Read(FullBox(FullGuild({ officer = false, prioVisible = false })), NOW)
    T.Eq(doc.guilds[1].prio, nil, "no prio for a member")
    T.Eq(doc.guilds[1].officerOnly, nil, "no officer data for a member")
    doc = Inbox.Read(FullBox(FullGuild({ officer = false, prioVisible = true })), NOW)
    T.True(doc.guilds[1].prio and #doc.guilds[1].prio == 1, "prio kept when visible")
    T.Eq(doc.guilds[1].officerOnly, nil, "officer data still withheld")
    doc = Inbox.Read(FullBox(FullGuild({ officer = "yes", prioVisible = 1 })), NOW)
    T.Eq(doc.guilds[1].officerOnly, nil, "officer must be the boolean true")
    T.Eq(doc.guilds[1].prio, nil, "and so must prioVisible")
    local guild = FullGuild()
    guild.prio, guild.officerOnly = nil, nil
    doc = Inbox.Read(FullBox(guild), NOW)
    T.Eq(doc.guilds[1].prio, nil, "an absent prio is never filled in")
    T.Eq(doc.guilds[1].officerOnly, nil, "nor an absent officerOnly")
end)

T.Case("Inbox sections: caps, wrong types and the step 2 extras", function()
    local guild = FullGuild()
    for i = 3, 51 do guild.wishlists[1].items[i] = { itemId = 20000 + i, rank = i } end
    guild.wishlists[1].items[1].offspec = "yes"
    guild.teams[1].schedule = {
        { weekday = 7, start = "20:00" }, { weekday = 1, start = "8pm" }, { weekday = 3, start = "25:99" },
        { weekday = 4, start = "23:60" }, { weekday = 0, start = "09:30" },
    }
    guild.officerOnly.evidence = { Evidence(), "not a row" }
    local doc = Inbox.Read(FullBox(guild, { characters = { bad = 1 }, reference = { bis = 5 } }), NOW)
    local g = doc.guilds[1]
    T.Eq(#g.wishlists[1].items, 50, "50 items a wishlist")
    T.Eq(g.wishlists[1].items[1].offspec, nil, "offspec that is not a boolean is dropped")
    T.Eq(g.wishlists[1].items[1].itemId, 19019, "and the item stays")
    T.Eq(#g.teams[1].schedule, 1, "bad weekday, start and out-of-range times dropped")
    T.Eq(g.teams[1].schedule[1].start, "09:30", "the good slot stays")
    T.Eq(#g.officerOnly.evidence, 1, "an evidence row that is not an object is dropped")
    T.Eq(#doc.characters, 0, "an object where a list belongs is an empty list")
    T.Eq(#doc.reference.bis, 0, "a section of the wrong type is an empty list")
    T.Eq(#doc.reference.weights, 0, "and a missing one too")
    T.Eq(doc.dropped, 1 + 4 + 1, "the item past the cap, four slots, one evidence entry")
end)

T.Case("Inbox evidence: a full row reads", function()
    local rows, doc = EvidenceOf({ Evidence({ future = "a field S2 adds later" }) })
    T.Eq(doc.dropped, 0, "nothing counted, the unknown field included")
    local e = rows[1]
    T.Eq(e.teamId, 3, "team"); T.Eq(e.guid, G2, "guid"); T.Eq(e.spec, "MAGE:Arcane", "spec")
    T.Eq(e.worn[1].itemLevel, 71, "worn"); T.Eq(e.gearAt, NOW - 3600, "gearAt")
    T.Eq(e.missingEnchants, 2, "missing enchants")
    T.Eq(e.parse.percentile, 87, "percentile"); T.Eq(e.parse.kills, 6, "kills")
    T.Eq(e.attendance.present, 7, "present"); T.Eq(e.attendance.nights, 8, "nights")
    T.Eq(e.lastLoot.itemId, 18814, "last loot"); T.Eq(e.phaseItems, 2, "phase items")
    T.Eq(e.activity.otherRaids, 1, "activity"); T.Eq(e.flags.infractions, 1, "flags")
    T.Eq(e.future, nil, "an unknown field is dropped")
end)

T.Case("Inbox evidence: worn keeps 19", function()
    local worn = {}
    for i = 1, 25 do worn[i] = { slot = i % 20, itemId = 20000 + i, itemLevel = 70 } end
    local rows, doc = EvidenceOf({ Evidence({ worn = worn }) })
    T.Eq(#rows[1].worn, 19, "19 worn a row")
    T.Eq(doc.dropped, 6, "the rest counted")
end)

T.Case("Inbox evidence: a bad optional field leaves the row", function()
    local rows = EvidenceOf({
        Evidence({ parse = { percentile = "87", kills = 6 } }),
        Evidence({ lastLoot = { at = "then", itemId = 1 }, gearAt = -1, missingEnchants = 20,
            attendance = { present = 7, nights = "eight" } }),
    })
    T.Eq(#rows, 2, "both rows stay")
    T.Eq(rows[1].parse, nil, "a text percentile: no parse")
    T.Eq(rows[1].lastLoot.itemId, 18814, "the rest of the row stays")
    T.Eq(rows[2].lastLoot, nil, "no last loot"); T.Eq(rows[2].gearAt, nil, "no gearAt")
    T.Eq(rows[2].missingEnchants, nil, "no missing enchants, never 0")
    T.Eq(rows[2].attendance.present, 7, "the good count stays")
    T.Eq(rows[2].attendance.nights, nil, "the bad count goes")
    local plain = Evidence(); plain.parse, plain.lastLoot = nil, nil
    rows = EvidenceOf({ plain })
    T.Eq(rows[1].parse, nil, "an absent parse stays absent")
end)

T.Case("Inbox evidence: a bad guid or team drops the row", function()
    local rows, doc = EvidenceOf({ Evidence({ guid = "Bob" }), Evidence({ teamId = "three" }), Evidence() })
    T.Eq(#rows, 1, "one row left")
    T.Eq(doc.dropped, 2, "two counted")
end)

T.Case("Inbox reference: the general bis list has no phase and no owner", function()
    local doc = Inbox.Read(FullBox(nil, { reference = { bis = {
        { spec = "MAGE:Arcane", items = { { slot = 1, itemId = 19019, rank = 1 } } },
        { spec = "MAGE:Arcane", phaseId = 12, owner = G1, items = {} },
        { spec = "MAGE:Arcane", owner = "Bob", items = {} },
    } } }), NOW)
    T.Eq(#doc.reference.bis, 2, "a bad owner drops the copy, it is not the general list")
    T.Eq(doc.reference.bis[1].phaseId, nil, "general: no phase")
    T.Eq(doc.reference.bis[1].owner, nil, "general: no owner")
    T.Eq(doc.reference.bis[2].owner, G1, "own copy")
    T.Eq(doc.dropped, 1, "one counted")
end)

T.Case("Inbox reference: a spec is text, never a number", function()
    local doc = Inbox.Read(FullBox(nil, { reference = {
        bis = { { spec = 62, items = {} }, { spec = "62", items = {} } },
        weights = { { spec = 62, weights = {} } },
    } }), NOW)
    T.Eq(#doc.reference.bis, 1, "a numeric spec drops the list")
    T.Eq(doc.reference.bis[1].spec, "62", "a spec in text stays text")
    T.Eq(#doc.reference.weights, 0, "and drops the weights")
    local rows = EvidenceOf({ Evidence({ spec = 62 }) })
    T.Eq(rows[1].spec, nil, "an evidence row keeps no numeric spec")
end)

-- Runs fn with the held inbox set aside, and puts it back however fn ends.
local function KeepingInbox(fn)
    return function()
        local saved = Inbox.Snapshot()
        local ok, err = pcall(fn)
        Inbox.Restore(saved)
        if not ok then error(err, 0) end
    end
end

T.Case("Inbox.Load: the cases leave the held inbox as they found it", function()
    local saved = Inbox.Snapshot()
    Inbox.Load(FullBox(), NOW)
    local mine = Inbox.Snapshot()
    pcall(KeepingInbox(function()
        Inbox.Load(nil, NOW)
        error("a failing assert")
    end))
    local guild = Inbox.Guild("Example Guild")
    Inbox.Restore(saved)
    T.True(guild, "the inbox is back after a failing case")
    T.Eq(Inbox.Snapshot(), saved, "and the first state is back too")
    T.True(mine ~= saved, "two different states")
end)

T.Case("Inbox.Load: a second inbox replaces the first", KeepingInbox(function()
    Inbox.Load(FullBox(FullGuild({ name = "Example  Guild" })), NOW)
    T.Eq(Inbox.Status().state, "ok", "the first reads")
    T.True(Inbox.Guild("example guild").officerOnly, "officer data from the first")
    Inbox.Load(FullBox(FullGuild({ officer = false })), NOW)
    local guild = Inbox.Guild("example  guild")
    T.True(guild, "found with spaces collapsed")
    T.Eq(guild.officerOnly, nil, "nothing left of the first")
    T.Eq(Inbox.Team(guild, 3).name, "Core A", "a team by id")
    T.Eq(Inbox.Team(guild, "3").name, "Core A", "and by id as text")
    T.Eq(Inbox.Team(guild, 4), nil, "no such team")
    T.Eq(Inbox.Guild("Other Guild"), nil, "no such guild")
    local status = Inbox.Status()
    T.Eq(status.at, NOW - 60, "status carries the date")
    T.Eq(status.dropped, 0, "and the count dropped")
    T.Eq(Inbox.Doc().guilds[1].id, 7, "the doc")
end))

T.Case("Inbox.Load: an ignored inbox leaves no data behind", KeepingInbox(function()
    Inbox.Load(FullBox(), NOW)
    T.True(Inbox.Guild("Example Guild"), "loaded")
    Inbox.Load(Box({ at = NOW - 4 * 86400 }), NOW)
    local status = Inbox.Status()
    T.Eq(status.state, "ignored", "ignored")
    T.True(status.reason:find("days old"), "and why")
    T.Eq(Inbox.Guild("Example Guild"), nil, "no guild left")
    T.Eq(Inbox.Doc(), nil, "no doc left")
    Inbox.Load(nil, NOW)
    T.Eq(Inbox.Status().state, "none", "no inbox is none")
end))

T.Case("Inbox.StatusLine: none, ok and ignored each say their piece", function()
    local none = Inbox.StatusLine({ state = "none" }, NOW)
    T.True(none:find("No companion inbox", 1, true), "none says no inbox")
    T.True(none:find("Logs Forever companion", 1, true), "and how to get one")

    local function Ok(age, guilds)
        return Inbox.StatusLine({ state = "ok", at = NOW - age, guilds = guilds }, NOW)
    end
    T.True(Ok(60, 1):find("just now", 1, true), "under an hour")
    T.True(Ok(3599, 1):find("just now", 1, true), "an hour less a second")
    T.True(Ok(3600, 1):find("1 hour ago", 1, true), "an hour")
    T.True(Ok(47 * 3600, 1):find("47 hours ago", 1, true), "under 48 hours")
    T.True(Ok(48 * 3600, 1):find("2 days ago", 1, true), "48 hours")
    T.True(Ok(2.5 * 86400, 1):find("2 days ago", 1, true), "days are whole")
    T.True(Ok(60, 2):find("2 guilds", 1, true), "the guild count")
    T.True(Ok(60, 1):find("1 guild", 1, true), "one guild")
    T.True(Ok(86400 * 2, 1):find("2 days ago", 1, true), "two days")
    T.True(Ok(-500, 1):find("just now", 1, true), "an inbox a little ahead reads as now")

    local ignored = Inbox.StatusLine({ state = "ignored", reason = "it is 4 days old" }, NOW)
    T.Eq(ignored, "Ignored the companion's inbox: it is 4 days old", "ignored starts with why")
    T.True(Inbox.StatusLine({ state = "ignored" }, NOW):find("^Ignored the companion's inbox:"), "no reason")
    T.True(Inbox.StatusLine(nil, NOW):find("No companion inbox", 1, true), "no status reads as none")
end)

--------------------------------------------------------------------------------
-- Officers (Officers.lua)
--------------------------------------------------------------------------------

local function List(t)
    return table.concat(t, ",")
end

T.Case("Officers.GuildKey: lower case, spaces collapsed, nil for nothing", function()
    T.Eq(Officers.GuildKey("  Example   Guild "), "example guild", "collapsed and trimmed")
    T.Eq(Officers.GuildKey(""), nil, "empty")
    T.Eq(Officers.GuildKey("   "), nil, "only spaces")
    T.Eq(Officers.GuildKey(nil), nil, "nil")
    T.Eq(Officers.GuildKey(5), nil, "a number")
end)

T.Case("Officers.Check: sorted, unique, 0 always in", function()
    T.Eq(List(Officers.Check({ 2, 1, 1 })), "0,1,2", "sorted unique with 0")
    T.Eq(List(Officers.Check({ 0 })), "0", "just the master")
    T.Eq(List(Officers.Check({ 9, 3 })), "0,3,9", "the top rank is 9")
    local list, why = Officers.Check({ 10 })
    T.Eq(list, nil, "10 is out"); T.True(why, "with a reason")
    T.Eq((Officers.Check({ 1.5 })), nil, "1.5 is out")
    T.Eq((Officers.Check({ -1 })), nil, "-1 is out")
    T.Eq((Officers.Check({ "1" })), nil, "text is out")
    T.Eq((Officers.Check({})), nil, "empty is out")
    T.Eq((Officers.Check(nil)), nil, "nil is out")
    T.Eq((Officers.Check("0 1")), nil, "a string is out")
end)

T.Case("Officers.Current: default, site and game", function()
    local db = Schema.Boot({})
    local list, source = Officers.Current(db, "Example Guild", nil, nil)
    T.Eq(List(list), "0", "default is the master only"); T.Eq(source, "default", "from the default")
    list[2] = 5
    T.Eq(List((Officers.Current(db, "Example Guild", nil, nil))), "0", "a fresh copy each time")

    local site = { name = "Example Guild", officerRanks = { 0, 1, 3 } }
    list, source = Officers.Current(db, "Example Guild", site, 1000)
    T.Eq(List(list), "0,1,3", "the inbox's ranks"); T.Eq(source, "site", "from the site")
    list[1] = 9
    T.Eq(List(site.officerRanks), "0,1,3", "the inbox list is not handed out")

    T.Eq(Officers.Set(db, "Example  Guild", { 2 }, "Player-1", 2000), true, "set in game")
    list, source = Officers.Current(db, "example guild", site, 1000)
    T.Eq(List(list), "0,2", "newer game setting wins"); T.Eq(source, "game", "from the game")
    list, source = Officers.Current(db, "Example Guild", site, 3000)
    T.Eq(List(list), "0,1,3", "an inbox newer than the setting wins"); T.Eq(source, "site", "from the site again")
    list, source = Officers.Current(db, "Example Guild", { name = "x" }, 3000)
    T.Eq(source, "game", "an inbox guild with no officerRanks does not count")
    list, source = Officers.Current(db, "Example Guild", site, nil)
    T.Eq(source, "game", "no inbox date: the setting wins")
    list, source = Officers.Current(db, "Other Guild", nil, nil)
    T.Eq(source, "default", "another guild has no setting")
    T.Eq(source and List(list), "0", "so the default")
end)

T.Case("Officers.Set: refuses a bad list, stores who and when", function()
    local db = Schema.Boot({})
    local ok, why = Officers.Set(db, "Example Guild", { 10 }, "Player-1", 5)
    T.Eq(ok, nil, "a bad list is refused"); T.True(why, "with a reason")
    T.Eq(next(db.guilds), nil, "and nothing is stored")
    ok = Officers.Set(db, "", { 1 }, "Player-1", 5)
    T.Eq(ok, nil, "no guild name is refused")
    T.Eq(Officers.Set(db, "Example  Guild", { 1, 2 }, "Player-1", 5), true, "a good list")
    local rec = db.guilds["example guild"]
    T.Eq(rec.name, "Example  Guild", "the name is kept for show")
    T.Eq(List(rec.officerRanks.rankIndexes), "0,1,2", "the ranks")
    T.Eq(rec.officerRanks.setBy, "Player-1", "who set it")
    T.Eq(rec.officerRanks.setAt, 5, "when")
end)

T.Case("Officers.IsOfficer: a rank is in the list or not", function()
    T.True(not Officers.IsOfficer(3, { 0, 1 }), "3 is not in 0,1")
    T.True(Officers.IsOfficer(1, { 0, 1 }), "1 is")
    T.True(Officers.IsOfficer(0, nil), "the master is always one")
    T.True(not Officers.IsOfficer(nil, { 0 }), "no rank, no officer")
end)

T.Case("Officers.Current: a site list or a stored list is checked", function()
    local db = Schema.Boot({})
    local list, source = Officers.Current(db, "Example Guild", { officerRanks = { 1, 3 } }, 10)
    T.Eq(List(list), "0,1,3", "0 is forced into a site list"); T.Eq(source, "site", "still the site")
    list, source = Officers.Current(db, "Example Guild", { officerRanks = { 1, 99 } }, 10)
    T.Eq(source, "default", "a refused site list reads as absent")
    db.guilds["example guild"] = { name = "Example Guild",
        officerRanks = { rankIndexes = { 2, 1 }, setBy = "Player-1", setAt = 20 } }
    list, source = Officers.Current(db, "Example Guild", nil, nil)
    T.Eq(List(list), "0,1,2", "a stored list goes through Check"); T.Eq(source, "game", "as game")
    db.guilds["example guild"].officerRanks.rankIndexes = { 50 }
    T.Eq(select(2, Officers.Current(db, "Example Guild", nil, nil)), "default", "a bad stored list is absent")
end)

T.Case("Officers.ParseRanks: spaces and commas, a reason for text", function()
    T.Eq(List(Officers.ParseRanks("0, 1 2")), "0,1,2", "mixed separators")
    local list, why = Officers.ParseRanks("abc")
    T.Eq(list, nil, "text is refused"); T.True(why:find("abc", 1, true), "and named")
    T.Eq(#Officers.ParseRanks(","), 0, "only a comma is an empty list")
end)

-- /mfd link (Link.lua)
local ME = { guid = "Player-1-A", name = "Chehul Costa", class = "WARRIOR", level = 60 }

T.Case("Link.Normalize: spaces and dashes go, letters are upper-cased", function()
    T.Eq(Link.Normalize("k7qx-m2pd"), "K7QXM2PD", "dash and case")
    T.Eq(Link.Normalize(" K7QX M2PD "), "K7QXM2PD", "spaces")
    T.Eq(Link.Normalize("K7QXM2P"), nil, "seven characters")
    T.Eq(Link.Normalize("K7QXM2PDX"), nil, "nine characters")
    local code, why = Link.Normalize("K7QXM2P0")
    T.Eq(code, nil, "a 0 is not in the alphabet"); T.True(type(why) == "string", "with a reason")
    T.Eq(Link.Normalize("K7QX|M2PD"), nil, "a pipe")
    T.Eq(Link.Normalize(nil), nil, "no text")
    T.Eq(Link.Normalize(42), nil, "not text")
end)

T.Case("Link.Set and Pending: the code waits on the character", function()
    local db = Schema.Boot({})
    T.Eq(Link.Pending(db, ME.guid), nil, "nothing waiting")
    Link.Set(db, ME, "K7QXM2PD", 100)
    local link = Link.Pending(db, ME.guid)
    T.Eq(link.code, "K7QXM2PD", "the code"); T.Eq(link.at, 100, "and when")
    local entry = db.companionChars[ME.guid]
    T.Eq(entry.name, "Chehul Costa", "the entry names the character"); T.Eq(entry.class, "WARRIOR", "class")
    T.Eq(entry.level, 60, "level"); T.Eq(entry.seenAt, 100, "seen")
    Link.Set(db, { guid = ME.guid, name = ME.name, class = "WARRIOR", level = 61 }, "23456789", 200)
    T.Eq(Link.Pending(db, ME.guid).code, "23456789", "a second code replaces the first")
    T.Eq(db.companionChars[ME.guid].level, 61, "the entry is updated")
end)

T.Case("Link.Confirm: only a listed linked character loses its code", function()
    local db = Schema.Boot({})
    Link.Set(db, ME, "K7QXM2PD", 100)
    Link.Set(db, { guid = "Player-1-B", name = "Other One", class = "MAGE", level = 60 }, "23456789", 100)
    local names = Link.Confirm(db, { characters = { { guid = "Player-1-A", name = "Chehul Costa", linked = true } } })
    T.Eq(#names, 1, "one confirmed"); T.Eq(names[1], "Chehul Costa", "by name")
    T.Eq(Link.Pending(db, "Player-1-A"), nil, "its code is dropped")
    T.Eq(Link.Pending(db, "Player-1-B").code, "23456789", "the other code stays")
    T.True(db.companionChars["Player-1-A"] ~= nil, "the entry stays")
end)

T.Case("Link.Confirm: linked = false keeps the code", function()
    local db = Schema.Boot({})
    Link.Set(db, ME, "K7QXM2PD", 100)
    local names = Link.Confirm(db, { characters = { { guid = ME.guid, name = ME.name, linked = false } } })
    T.Eq(#names, 0, "none confirmed"); T.Eq(Link.Pending(db, ME.guid).code, "K7QXM2PD", "code kept")
end)

T.Case("Link.Confirm: no doc or a malformed one is {} and never raises", function()
    local db = Schema.Boot({})
    Link.Set(db, ME, "K7QXM2PD", 100)
    T.Eq(#Link.Confirm(db, nil), 0, "no doc")
    T.Eq(#Link.Confirm(db, "text"), 0, "text")
    T.Eq(#Link.Confirm(db, { characters = 5 }), 0, "characters not a list")
    T.Eq(#Link.Confirm(db, { characters = { 7, "x", { linked = true }, { guid = 3, linked = true } } }), 0, "bad rows")
    T.Eq(#Link.Confirm(nil, { characters = {} }), 0, "no db")
    T.Eq(#Link.Confirm({}, { characters = { { guid = ME.guid, linked = true } } }), 0, "db without companionChars")
    T.Eq(Link.Pending(db, ME.guid).code, "K7QXM2PD", "code kept throughout")
end)

T.Case("Link.Set: a guild field and an earlier name survive", function()
    local db = Schema.Boot({})
    Link.Set(db, ME, "K7QXM2PD", 100)
    db.companionChars[ME.guid].guild = { name = "Example Guild" }
    Link.Set(db, { guid = ME.guid, name = nil, class = nil, level = nil }, "23456789", 200)
    local entry = db.companionChars[ME.guid]
    T.Eq(entry.guild.name, "Example Guild", "guild kept")
    T.Eq(entry.name, "Chehul Costa", "name kept when nil"); T.Eq(entry.class, "WARRIOR", "class kept")
    T.Eq(entry.level, 60, "level kept"); T.Eq(entry.link.code, "23456789", "code replaced")
end)

T.Case("Link.Set: a non-string guid writes nothing", function()
    local db = Schema.Boot({})
    T.Eq(Link.Set(db, { guid = 5, name = "X" }, "K7QXM2PD", 1), nil, "refused")
    T.Eq(next(db.companionChars), nil, "nothing written")
end)

T.Case("Link.Normalize: a multi-byte character refuses without quoting it", function()
    local code, why = Link.Normalize("K7QXM2P\195\169")
    T.Eq(code, nil, "refused"); T.True(not why:find("\195", 1, true), "no raw byte in the reason")
end)

--------------------------------------------------------------------------------
-- Export.Build: the mfd-companion v1 block written at logout (Export.lua)
--------------------------------------------------------------------------------

local Export = ns.Export
local Attendance = ns.Attendance
local LootHistory = ns.LootHistory

local GA, GB = "Player-1-A", "Player-1-B"

local function Members(...)
    local out = {}
    for i, name in ipairs({ ... }) do
        out[i] = { guid = "Player-1-M" .. i, name = name, class = "MAGE", rank = "Raider", rankIndex = 2, level = 60 }
    end
    return out
end

-- A logout as GA in "Example Guild", with `fields` laid over it.
local function Ctx(fields)
    local ctx = { now = NOW, version = "0.6.3", realm = "Forever",
        me = { guid = GA, name = "Chehul Costa", class = "WARRIOR", level = 60 },
        guild = { name = "Example Guild", realm = "Forever", rank = "Officer", rankIndex = 1 },
        ranks = { "Guild Master", "Officer", "Raider" },
        roster = Members("Chehul Costa", "Ana Brook") }
    for k, v in pairs(fields or {}) do ctx[k] = v end
    return ctx
end

-- A db with something in every section the export reads.
local function FullDb()
    local db = Schema.Boot({})
    db.attendance.nights[1] = { night = 100, last = 200, instanceId = 409, instanceName = "Molten Core",
        difficulty = 9, encounterId = 663, bossName = "Lucifron",
        players = { { guid = GA, name = "Chehul Costa", class = "WARRIOR", firstSeen = 90, lastSeen = 300 } } }
    LootHistory.Award(db.lootHistory, { at = 150, itemId = 19019, instanceId = 409, instanceName = "Molten Core",
        difficulty = 9, boss = { name = "Lucifron", encounterId = 663 },
        winner = { name = "Chehul Costa", guid = GA, class = "WARRIOR" }, how = "roll", roll = 87,
        lootMaster = { name = "Chehul Costa", guid = GA } })
    db.attendance.snapshots[1] = { format = "mfd-raid-snapshot", version = 1, taken = 120, instanceId = 409,
        players = { { guid = GA, name = "Chehul Costa", class = "WARRIOR", group = 1, roles = { "TANK" } } },
        seats = { ["8"] = { intent = "KILL", ordinal = 1 } }, seatsSource = "default" }
    Officers.Set(db, "Example Guild", { 1 }, GA, 50)
    Link.Set(db, { guid = GA, name = "Chehul Costa", class = "WARRIOR", level = 60 }, "K7QXM2PD", 60)
    return db
end

T.Case("Export.Build: the mfd-companion v1 shape", function()
    local db = Schema.Boot({})
    local out = Export.Build(db, Ctx())
    T.Eq(out.format, "mfd-companion", "format"); T.Eq(out.version, 1, "version")
    T.Eq(out.addonVersion, "0.6.3", "addonVersion"); T.Eq(out.exportedAt, NOW, "exportedAt")
    T.Eq(#out.characters, 1, "one character")
    local c = out.characters[1]
    T.Eq(c.guid, GA, "guid"); T.Eq(c.name, "Chehul Costa", "name"); T.Eq(c.realm, "Forever", "realm")
    T.Eq(c.class, "WARRIOR", "class"); T.Eq(c.level, 60, "level"); T.Eq(c.seenAt, NOW, "seenAt")
    T.Eq(c.guild.name, "Example Guild", "guild name"); T.Eq(c.guild.realm, "Forever", "guild realm")
    T.Eq(c.guild.rank, "Officer", "rank"); T.Eq(c.guild.rankIndex, 1, "rankIndex")
    T.Eq(c.link, nil, "no link")
    T.Eq(#out.guilds, 1, "one guild")
    local g = out.guilds[1]
    T.Eq(g.name, "Example Guild", "guild"); T.Eq(g.realm, "Forever", "its realm")
    T.Eq(g.takenAt, NOW, "takenAt"); T.Eq(g.takenBy, GA, "takenBy")
    T.Eq(g.ranks[1], "Guild Master", "rank 0 at [1]"); T.Eq(#g.ranks, 3, "three ranks")
    T.Eq(#g.roster, 2, "roster"); T.Eq(g.roster[1].name, "Ana Brook", "sorted by name")
    T.Eq(g.roster[1].rankIndex, 2, "member rankIndex"); T.Eq(g.roster[1].guid, "Player-1-M2", "member guid")
    T.Eq(g.officerRanks, nil, "no officerRanks set")
    T.Eq(out.attendance, nil, "no nights, no attendance"); T.Eq(out.lootHistory, nil, "no loot, no lootHistory")
    T.Eq(type(out.snapshots), "table", "snapshots a list"); T.Eq(#out.snapshots, 0, "and empty")
    T.Eq(out.wishlists, nil, "no wishlists given")
    T.Eq(db.companionChars[GA].seenAt, NOW, "db character updated")
    T.Eq(#db.guilds["example guild"].roster, 2, "db guild updated")
end)

T.Case("Export.Build: two guilds on one account both stay", function()
    local db = Schema.Boot({})
    Export.Build(db, Ctx())
    local out = Export.Build(db, Ctx({ now = NOW + 10,
        me = { guid = GB, name = "Bo Alt", class = "MAGE", level = 20 },
        guild = { name = "Another Guild", realm = "Forever", rank = "Member", rankIndex = 1 },
        ranks = { "Boss", "Member" }, roster = Members("Bo Alt") }))
    T.Eq(#out.guilds, 2, "two guilds")
    T.Eq(out.guilds[1].name, "Another Guild", "sorted by name"); T.Eq(out.guilds[2].name, "Example Guild", "then A")
    T.Eq(#out.guilds[2].roster, 2, "A's roster unchanged"); T.Eq(out.guilds[2].takenAt, NOW, "A's takenAt unchanged")
    T.Eq(out.guilds[1].takenBy, GB, "B taken by the alt")
    T.Eq(#out.characters, 2, "both characters")
    T.Eq(out.characters[1].guid, GA, "sorted by guid"); T.Eq(out.characters[2].guid, GB, "then the alt")
    T.Eq(out.characters[1].seenAt, NOW, "the other character kept as it was")
end)

T.Case("Export.Build: an empty roster at logout keeps the last one", function()
    local db = Schema.Boot({})
    Export.Build(db, Ctx())
    local out = Export.Build(db, Ctx({ now = NOW + 10, roster = {}, ranks = { "Changed" } }))
    local g = out.guilds[1]
    T.Eq(#g.roster, 2, "roster kept"); T.Eq(g.ranks[1], "Guild Master", "ranks kept with it")
    T.Eq(g.takenAt, NOW, "takenAt is the roster's"); T.Eq(out.characters[1].seenAt, NOW + 10, "the character is seen")
    local ctx = Ctx({ now = NOW + 20 }); ctx.roster = nil
    out = Export.Build(db, ctx)
    T.Eq(#out.guilds[1].roster, 2, "no roster at all keeps it too")
end)

T.Case("Export.Build: acknowledged snapshots are dropped", function()
    local db = Schema.Boot({})
    db.attendance.snapshots = { { format = "mfd-raid-snapshot", version = 1, taken = 100, players = {} },
        { format = "mfd-raid-snapshot", version = 1, taken = 200, players = {} } }
    local out = Export.Build(db, Ctx())
    T.Eq(#out.snapshots, 2, "no inbox: both sent")
    out = Export.Build(db, Ctx({ inbox = { acknowledged = { snapshotsUpTo = 150 } } }))
    T.Eq(#out.snapshots, 1, "one sent"); T.Eq(out.snapshots[1].taken, 200, "the later one")
    T.Eq(#db.attendance.snapshots, 1, "one kept in db"); T.Eq(db.attendance.snapshots[1].taken, 200, "the same one")
    out = Export.Build(db, Ctx({ inbox = { acknowledged = { snapshotsUpTo = 200 } } }))
    T.Eq(#out.snapshots, 0, "at snapshotsUpTo is acknowledged"); T.Eq(#db.attendance.snapshots, 0, "and dropped")
end)

-- Every table reachable from t, as a set.
local function Tables(t, seen)
    seen = seen or {}
    if type(t) ~= "table" or seen[t] then return seen end
    seen[t] = true
    for k, v in pairs(t) do Tables(k, seen); Tables(v, seen) end
    return seen
end

T.Case("Export.Build: nothing in the result is a table of db", function()
    local db = FullDb()
    local out = Export.Build(db, Ctx())
    local ofDb = Tables(db)
    local shared, count = 0, 0
    for t in pairs(Tables(out)) do
        count = count + 1
        if ofDb[t] then shared = shared + 1 end
    end
    T.True(count > 20, "the result has tables to check (" .. count .. ")")
    T.Eq(shared, 0, "no table shared with db")
    T.Eq(out.attendance.format, "mfd-attendance", "attendance sent"); T.Eq(out.attendance.version, 2, "v2")
    T.Eq(out.lootHistory.format, "mfd-loot-history", "loot sent"); T.Eq(#out.lootHistory.nights, 1, "one night")
    T.Eq(#out.snapshots, 1, "snapshot sent")
    T.Eq(out.guilds[1].officerRanks.setBy, GA, "officerRanks sent with setBy and setAt")
    T.Eq(out.guilds[1].officerRanks.rankIndexes[2], 1, "its ranks")
end)

T.Case("Export.Build: a pending link is in the export, a confirmed one is not", function()
    local db = Schema.Boot({})
    Link.Set(db, { guid = GA, name = "Chehul Costa", class = "WARRIOR", level = 60 }, "K7QXM2PD", 60)
    local out = Export.Build(db, Ctx())
    T.Eq(out.characters[1].link.code, "K7QXM2PD", "pending link sent"); T.Eq(out.characters[1].link.at, 60, "with its time")
    Link.Confirm(db, { characters = { { guid = GA, linked = true } } })
    out = Export.Build(db, Ctx())
    T.Eq(out.characters[1].link, nil, "confirmed link not sent")
end)

T.Case("Export.Build: the result encodes as JSON", function()
    local db = FullDb()
    local out = Export.Build(db, Ctx({ wishlists = { { guid = GA, phaseId = 12, updatedAt = 1,
        items = { { itemId = 19019, rank = 1, offspec = false, note = "" } } } } }))
    local text, why = JSON.Encode(out)
    T.True(type(text) == "string", "encodes: " .. tostring(why))
    local back = JSON.Decode(text or "")
    T.Eq(back and back.format, "mfd-companion", "and reads back")
end)

T.Case("Export.Build: a build with no guild sends the character only, guilds kept", function()
    local db = Schema.Boot({})
    Export.Build(db, Ctx())
    local ctx = Ctx({ now = NOW + 10, guild = false }); ctx.ranks, ctx.roster = nil, nil
    local out = Export.Build(db, ctx)
    T.Eq(#out.characters, 1, "the character"); T.Eq(out.characters[1].guild, nil, "with no guild")
    -- No character is in the earlier guild now: it stays in db but is not sent.
    T.Eq(#out.guilds, 0, "the earlier guild not sent")
    T.Eq(#db.guilds["example guild"].roster, 2, "but kept in db with its roster")
    local alt = Ctx({ now = NOW + 20, me = { guid = GB, name = "Bo Alt", class = "MAGE", level = 20 } })
    alt.roster = nil
    out = Export.Build(db, alt)
    T.Eq(#out.guilds, 1, "an alt still in it sends it"); T.Eq(#out.guilds[1].roster, 2, "with the kept roster")
end)

T.Case("Export.Build: no guild entry until a roster has been read", function()
    -- A logout before the roster loads: the site read a guild with no roster as everyone gone.
    local db = Schema.Boot({})
    local out = Export.Build(db, Ctx({ roster = {} }))
    T.Eq(#out.guilds, 0, "an empty roster exports no guild")
    T.Eq(db.guilds["example guild"], nil, "and creates no entry")
    T.Eq(out.characters[1].guild.name, "Example Guild", "the character still names its guild")
    local ctx = Ctx(); ctx.roster = nil
    out = Export.Build(db, ctx)
    T.Eq(#out.guilds, 0, "no roster at all: still no guild")
    -- The guild master set officer ranks in game, before any roster was read.
    Officers.Set(db, "Example Guild", { 1 }, GA, 50)
    out = Export.Build(db, Ctx({ roster = {} }))
    T.Eq(#out.guilds, 0, "officer ranks alone are not a guild to send")
    T.Eq(db.guilds["example guild"].officerRanks.setAt, 50, "but stay in db")
    T.Eq(db.guilds["example guild"].roster, nil, "with no roster made up")
    out = Export.Build(db, Ctx({ now = NOW + 10 }))
    T.Eq(#out.guilds, 1, "the first real roster sends it")
    T.Eq(#out.guilds[1].roster, 2, "with that roster")
    T.Eq(out.guilds[1].officerRanks.setAt, 50, "and the officer ranks")
end)

T.Case("Export.Build: officerRanks without setAt is left out", function()
    local db = Schema.Boot({})
    db.guilds["example guild"] = { name = "Example Guild", officerRanks = { rankIndexes = { 0, 1 }, setBy = GA } }
    local out = Export.Build(db, Ctx())
    T.Eq(#out.guilds, 1, "one guild"); T.Eq(out.guilds[1].officerRanks, nil, "no setAt, not sent")
    T.Eq(db.guilds["example guild"].officerRanks.setBy, GA, "kept in db")
    T.Eq(#out.guilds[1].roster, 2, "the roster joins the same guild")
end)

T.Case("Export.Build: a broken ctx returns nil and a reason, never raises", function()
    local db = Schema.Boot({})
    local cases = {
        { db, Ctx({ me = false }), "no me" },
        { db, Ctx({ me = { name = "X" } }), "me without a guid" },
        { db, Ctx({ now = "soon" }), "no clock" },
        { db, nil, "no ctx" },
        { nil, Ctx(), "no db" },
    }
    for _, c in ipairs(cases) do
        local ok, out, why = pcall(Export.Build, c[1], c[2])
        T.True(ok, c[3] .. ": does not raise (" .. tostring(out) .. ")")
        T.Eq(out, nil, c[3] .. ": nil"); T.True(type(why) == "string" and why ~= "", c[3] .. ": a reason")
    end
    T.Eq(next(db.companionChars), nil, "nothing written")
end)

T.Case("Export.Build: wishlists are passed through as is", function()
    local lists = { { guid = GA, phaseId = 12, updatedAt = 5,
        items = { { itemId = 18814, rank = 1, offspec = true, note = "for tank set" } } } }
    local out = Export.Build(Schema.Boot({}), Ctx({ wishlists = lists }))
    T.True(rawequal(out.wishlists, lists), "the section as given")
end)

T.Case("Attendance.KeepSnapshot: at most 20 kept, the oldest go", function()
    local att = Schema.Boot({}).attendance
    for i = 1, 22 do Attendance.KeepSnapshot(att, { format = "mfd-raid-snapshot", version = 1, taken = i * 1000 }) end
    T.Eq(#att.snapshots, Attendance.SNAPSHOTS_KEPT, "capped"); T.Eq(Attendance.SNAPSHOTS_KEPT, 20, "at 20")
    T.Eq(att.snapshots[1].taken, 3000, "oldest dropped"); T.Eq(att.snapshots[20].taken, 22000, "newest last")
end)

T.Case("Attendance.SnapshotDoc: SnapshotExport is its JSON", function()
    local raid = { members = { { name = "Chehul Costa", guid = GA, class = "WARRIOR", group = 1, rank = 2 } } }
    local doc = Attendance.SnapshotDoc(raid, { instanceId = 409 }, 123, nil, false)
    T.Eq(doc.format, "mfd-raid-snapshot", "format"); T.Eq(doc.taken, 123, "taken")
    T.Eq(Attendance.SnapshotExport(raid, { instanceId = 409 }, 123, nil, false), JSON.Encode(doc), "same text")
end)

T.Case("LootHistory.ExportDoc: Export is its JSON, and it shares no table", function()
    local db = FullDb()
    local lm = { name = "Chehul Costa", guid = GA }
    local doc = LootHistory.ExportDoc(db.lootHistory, lm)
    T.Eq(doc.format, "mfd-loot-history", "format")
    T.Eq(LootHistory.Export(db.lootHistory, lm), JSON.Encode(doc), "same text")
    local ofDb = Tables(db.lootHistory)
    local shared = 0
    for t in pairs(Tables(doc)) do if ofDb[t] then shared = shared + 1 end end
    T.Eq(shared, 0, "fresh tables")
end)

T.Case("Officers.Set: keeps the roster the export saved", function()
    local db = Schema.Boot({})
    Export.Build(db, Ctx())
    Officers.Set(db, "Example Guild", { 1 }, GA, 50)
    local rec = db.guilds["example guild"]
    T.Eq(#rec.roster, 2, "roster kept"); T.Eq(rec.takenAt, NOW, "takenAt kept"); T.Eq(rec.officerRanks.setAt, 50, "set")
end)

T.Case("Export.Build: an unknown guild (nil) keeps the saved one, false clears it", function()
    local db = Schema.Boot({})
    Export.Build(db, Ctx())
    local ctx = Ctx({ now = NOW + 10 }); ctx.guild, ctx.ranks, ctx.roster = nil, nil, nil
    local out = Export.Build(db, ctx)
    T.Eq(out.characters[1].guild and out.characters[1].guild.name, "Example Guild", "nil: guild kept")
    T.Eq(db.companionChars[GA].guild.rankIndex, 1, "and in db")
    T.Eq(#out.guilds, 1, "its guild still sent")
    out = Export.Build(db, Ctx({ now = NOW + 20, guild = false, ranks = false, roster = false }))
    T.Eq(out.characters[1].guild, nil, "false: guild cleared"); T.Eq(db.companionChars[GA].guild, nil, "and in db")
end)

T.Case("Export.GuildFrom: false only when IsInGuild says no guild", function()
    local g = Export.GuildFrom({ ok = true, name = "Example Guild", rank = "Officer", rankIndex = 1, inGuild = true }, "Forever")
    T.Eq(g.name, "Example Guild", "a name"); T.Eq(g.realm, "Forever", "realm"); T.Eq(g.rankIndex, 1, "rankIndex")
    T.Eq(Export.GuildFrom({ ok = true, name = "Example Guild" }).name, "Example Guild", "a name needs no IsInGuild")
    T.Eq(Export.GuildFrom({ ok = true, inGuild = false }), false, "IsInGuild false: no guild")
    T.Eq(Export.GuildFrom({ ok = true, inGuild = true }), nil, "IsInGuild true with no name: not known")
    T.Eq(Export.GuildFrom({ ok = true }), nil, "IsInGuild unreadable: not known")
    T.Eq(Export.GuildFrom({ ok = true, inGuild = 1 }), nil, "IsInGuild not a boolean: not known")
    T.Eq(Export.GuildFrom({ ok = true, secret = true, inGuild = true }), nil, "secret name: not known")
    T.Eq(Export.GuildFrom({ ok = false, inGuild = false }), nil, "GetGuildInfo failed: not known")
    T.Eq(Export.GuildFrom({ ok = true, name = "", inGuild = true }), nil, "an empty name: not known")
    T.Eq(Export.GuildFrom(nil), nil, "nothing read: not known")
end)

T.Case("Export.Build: a guild no character is in stays in db, unsent", function()
    local db = Schema.Boot({})
    Officers.Set(db, "Old Guild", { 1 }, GA, 50)
    local out = Export.Build(db, Ctx())
    T.Eq(#out.guilds, 1, "only the character's guild"); T.Eq(out.guilds[1].name, "Example Guild", "that one")
    T.Eq(db.guilds["old guild"].officerRanks.setAt, 50, "the other kept in db")
end)

T.Case("Export.Build: a new roster with unread ranks drops the old ranks", function()
    local db = Schema.Boot({})
    Export.Build(db, Ctx())
    local ctx = Ctx({ now = NOW + 10, roster = Members("Ana Brook") }); ctx.ranks = nil
    local out = Export.Build(db, ctx)
    T.Eq(#out.guilds[1].roster, 1, "roster replaced"); T.Eq(out.guilds[1].ranks, nil, "ranks not kept")
    T.Eq(db.guilds["example guild"].ranks, nil, "nor in db")
end)

T.Case("Export.Build: infinite numbers are not taken", function()
    local db = Schema.Boot({})
    T.Eq(Export.Build(db, Ctx({ now = math.huge })), nil, "an infinite clock refused")
    local out = Export.Build(db, Ctx({ me = { guid = GA, name = "Chehul Costa", level = -math.huge } }))
    T.Eq(out.characters[1].level, nil, "an infinite level left out")
end)

T.Case("Attendance.KeepSnapshot: a repeated copy keeps one, a later one appends, undated refused", function()
    local att = Schema.Boot({}).attendance
    local function Snap(taken)
        return { format = "mfd-raid-snapshot", version = 1, taken = taken, instanceId = 409, difficulty = 9 }
    end
    T.Eq(Attendance.KeepSnapshot(att, Snap(1000)), true, "kept")
    for i = 1, 25 do Attendance.KeepSnapshot(att, Snap(1000 + i)) end
    T.Eq(#att.snapshots, 1, "repeated copies: one entry"); T.Eq(att.snapshots[1].taken, 1025, "the newest copy")
    Attendance.KeepSnapshot(att, Snap(1025 + 600))
    T.Eq(#att.snapshots, 2, "10 minutes later appends")
    local other = Snap(1625 + 10); other.instanceId = 531
    Attendance.KeepSnapshot(att, other)
    T.Eq(#att.snapshots, 3, "another instance appends")
    T.Eq(Attendance.KeepSnapshot(att, Snap(nil)), false, "no taken refused")
    T.Eq(Attendance.KeepSnapshot(att, Snap("soon")), false, "text taken refused")
    T.Eq(Attendance.KeepSnapshot(att, Snap(0)), false, "taken 0 refused")
    T.Eq(#att.snapshots, 3, "nothing added")
end)

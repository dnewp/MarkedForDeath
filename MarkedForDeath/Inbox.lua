local addonName, ns = ...

--[[
Inbox: reads what the Logs Forever companion app leaves for Marked For Death, checks every
value in it, and holds the last one read. The companion writes
Interface\AddOns\MarkedForDeath_Inbox\Inbox.lua, which sets one global:

    MarkedForDeathInbox = { v = 1, at = <unix int>, body = "<mfd-inbox v1 JSON>" }

Marked For Death treats all of it as untrusted: any of it can be missing, mistyped, stale
or hostile. This is the pure half: it calls no client API and touches no saved table.
Ignoring the inbox is one plain sentence, never an error and never a Lua error.

    Inbox.MAX_BYTES                 1048576, the longest body read
    Inbox.MAX_AGE                   259200 seconds (3 days) before now, then it is ignored
    Inbox.MAX_AHEAD                 86400 seconds after now, then the clock is suspect
    Inbox.Read(box, now)            doc, or nil and the reason; nil and nil when no inbox
    Inbox.Load(box, now)            reads box and replaces what is held, whole; -> Status()
    Inbox.Status()                  { state = "none" | "ok" | "ignored", reason, at, dropped }
    Inbox.Doc()                     the doc held, or nil
    Inbox.Guild(name)               a guild of the doc held, by name (any case, spaces collapsed)
    Inbox.Team(guild, teamId)       a team of that guild, by id
    Inbox.GuildKey(name)            the form a guild name is matched in (a string in, a string out)
    Inbox.Snapshot(), Restore(s)    the held state, and putting it back (for the test cases)
    Inbox.StatusLine(status, now)   one plain sentence for chat and the Settings tab (pure).
                                    `status` is Status() with `guilds` (the count of guilds in
                                    the doc) added when the state is "ok"; Describe adds it
    Inbox.Describe()                the sentence for the inbox held now (reads GetServerTime)

`box` is the value of the global. `now` is GetServerTime(), passed in by the caller. Freshness
is judged by both dates: box.at, which the companion stamps, and the body's generatedAt (the
site's date). The inbox is refused when either is missing or endless, more than MAX_AGE
before now or more than MAX_AHEAD after it.

The doc keeps the formats doc's field names (wow-logs docs/formats.md, "The inbox"), plus
doc.at (box.at) and doc.dropped, the count of entries removed. Each section has one checker
built from the helpers below. A list that is missing or not a list reads as empty; an entry
its checker refuses, and every entry past the list's cap, is dropped and counted. A bad
optional field is left out of its entry without counting, and an absent one is never filled
in. `prio` is kept only when the guild's `officer` or `prioVisible` is true, and `officerOnly`
only when `officer` is true.
]]

ns.Inbox = ns.Inbox or {}
local Inbox = ns.Inbox
local JSON = LibStub("LibICJSON-1.0")

local type, pairs, ipairs, tonumber = type, pairs, ipairs, tonumber
local floor, huge = math.floor, math.huge
local byte, find, gsub, lower, match, sub = string.byte, string.find, string.gsub, string.lower,
    string.match, string.sub
local sort = table.sort

Inbox.MAX_BYTES = 1048576
Inbox.MAX_AGE = 259200
Inbox.MAX_AHEAD = 86400

local VERSION = 1
local FORMAT = "mfd-inbox"

-- Tab, line feed and carriage return are allowed in the body; every other control byte is not.
local CONTROL = "[%z\1-\8\11\12\14-\31\127]"
-- Inside a value no byte below 32 is kept (JSON's \u escapes can still make them).
local LOW = "[%z\1-\31]"

local TEXT_MAX = 500          -- bytes of free text
local NOTE_MAX = 120          -- characters of a wishlist note (S2's cap)
local MAX_ID = 2 ^ 31
local MAX_TIME = 2 ^ 32
local MAX_COUNT = 2 ^ 31

local CAP = {
    characters = 50, guilds = 8, teams = 20, members = 200, schedule = 14, nextStarts = 32,
    officerRanks = 10, wishlists = 2000, wishItems = 50, prio = 40, prioItems = 1000,
    ranks = 200, infractions = 5000, notes = 5000, evidence = 1000, worn = 19,
    bis = 500, bisItems = 100, weights = 200, stats = 60,
}

local KINDS = { missed = true, late = true, attitude = true, loot = true, other = true }

-- Entries removed while one body is checked. Check resets it; Read runs Check once.
local dropped = 0

--------------------------------------------------------------------------------
-- Helpers: one per kind of value, used by every section
--------------------------------------------------------------------------------

-- A finite number.
local function Num(v)
    if type(v) == "number" and v == v and v ~= huge and v ~= -huge then return v end
end

-- A whole number from lo to hi.
local function Whole(v, lo, hi)
    if type(v) == "number" and v == floor(v) and v >= lo and v <= hi then return v end
end

-- Whole number 1 to 2^31, or a text of digits (site ids may come as text), as a number.
local function Id(v)
    if type(v) == "string" and #v <= 10 and find(v, "^%d+$") then v = tonumber(v) end
    return Whole(v, 1, MAX_ID)
end

local function Time(v) return Whole(v, 0, MAX_TIME) end
local function Count(v) return Whole(v, 0, MAX_COUNT) end
local function Bool(v) if type(v) == "boolean" then return v end end

local function Guid(v)
    if type(v) == "string" and #v <= 40 and find(v, "^Player%-%d+%-%x+$") then return v end
end

-- Text that is shown as it is: 1 to 64 bytes, no control byte, no "|".
local function Name(v)
    if type(v) == "string" and #v >= 1 and #v <= 64 and not find(v, "[%z\1-\31|]") then return v end
end

-- A spec is text such as "MAGE:Arcane", never a number.
local Spec = Name

-- s cut to at most max bytes, never inside a UTF-8 sequence.
local function CutBytes(s, max)
    if #s <= max then return s end
    local n = max
    while n > 0 do
        local b = byte(s, n + 1)
        if b < 0x80 or b >= 0xC0 then break end
        n = n - 1
    end
    return sub(s, 1, n)
end

-- s cut to at most max UTF-8 characters.
local function CutChars(s, max)
    local count = 0
    for i = 1, #s do
        local b = byte(s, i)
        if b < 0x80 or b >= 0xC0 then
            count = count + 1
            if count > max then return sub(s, 1, i - 1) end
        end
    end
    return s
end

-- Free text: control bytes become spaces and every "|" is doubled, so it shows as written
-- and never as a link or a texture. chars, when given, cuts to that many characters first;
-- the result is cut to max bytes, never inside a character or a doubled "|".
local function Text(v, max, chars)
    if type(v) ~= "string" then return nil end
    local s = gsub(v, LOW, " ")
    if chars then s = CutChars(s, chars) end
    s = CutBytes(gsub(s, "|", "||"), max)
    if #match(s, "|*$") % 2 == 1 then s = sub(s, 1, -2) end
    return s
end

-- The length of t when it reads as a list (keys exactly whole numbers from 1), else nil.
-- The empty table is both an empty list and an empty object.
local function Length(t)
    local n = 0
    for k in pairs(t) do
        if type(k) ~= "number" or k < 1 or k ~= floor(k) then return nil end
        if k > n then n = k end
    end
    return n
end

-- A table that is an object, not a list with entries.
local function Object(v)
    if type(v) == "table" and (Length(v) or 0) == 0 then return v end
end

-- The entries of list v that fn accepts, at most max of them. A refused entry, a JSON null
-- and every entry past max are counted as dropped. Anything that is not a list reads as {}.
local function List(v, max, fn)
    local out = {}
    local n = type(v) == "table" and Length(v)
    if not n then return out end
    for i = 1, n do
        if i > max then
            dropped = dropped + n - max
            break
        end
        local entry = v[i] ~= nil and fn(v[i]) or nil
        if entry ~= nil then out[#out + 1] = entry else dropped = dropped + 1 end
    end
    return out
end

--------------------------------------------------------------------------------
-- Sections: one checker each. Each takes the raw value and returns the checked one or nil.
--------------------------------------------------------------------------------

local function Character(v)
    if type(v) ~= "table" or not Guid(v.guid) then return nil end
    return { guid = v.guid, name = Name(v.name), linked = Bool(v.linked) }
end

local function Rank(v) return Whole(v, 0, 9) end

local function Slot(v)
    if type(v) ~= "table" then return nil end
    local weekday = Whole(v.weekday, 0, 6)
    local h, m
    if type(v.start) == "string" then h, m = match(v.start, "^(%d%d):(%d%d)$") end
    if not weekday or not h or tonumber(h) > 23 or tonumber(m) > 59 then return nil end
    local start = v.start
    return { weekday = weekday, start = start, timeZone = Name(v.timeZone),
        graceMinutes = Whole(v.graceMinutes, 0, 1440) }
end

local function Team(v)
    if type(v) ~= "table" or not Id(v.id) then return nil end
    return {
        id = Id(v.id), name = Name(v.name),
        members = List(v.members, CAP.members, Guid),
        schedule = List(v.schedule, CAP.schedule, Slot),
        nextStarts = List(v.nextStarts, CAP.nextStarts, Time),
    }
end

local function Phase(v)
    if type(v) ~= "table" or not Id(v.id) then return nil end
    return { id = Id(v.id), name = Name(v.name), startedAt = Time(v.startedAt) }
end

local function WishItem(v)
    if type(v) ~= "table" or not Id(v.itemId) or not Count(v.rank) then return nil end
    return { itemId = Id(v.itemId), rank = v.rank, offspec = Bool(v.offspec),
        note = Text(v.note, TEXT_MAX, NOTE_MAX) }
end

local function Wishlist(v)
    if type(v) ~= "table" or not Guid(v.guid) then return nil end
    return { guid = v.guid, phaseId = Id(v.phaseId), updatedAt = Time(v.updatedAt),
        items = List(v.items, CAP.wishItems, WishItem) }
end

local function PrioRank(v)
    if type(v) ~= "table" or not Guid(v.guid) or not Whole(v.position, 1, 4) then return nil end
    return { guid = v.guid, position = v.position, crossed = Bool(v.crossed),
        awardedAt = Time(v.awardedAt) }
end

local function PrioItem(v)
    if type(v) ~= "table" or not Id(v.itemId) then return nil end
    return { itemId = Id(v.itemId), ranks = List(v.ranks, CAP.ranks, PrioRank) }
end

local function Prio(v)
    if type(v) ~= "table" or not Id(v.teamId) then return nil end
    return { teamId = Id(v.teamId), phaseId = Id(v.phaseId), updatedAt = Time(v.updatedAt),
        items = List(v.items, CAP.prioItems, PrioItem) }
end

local function Infraction(v)
    if type(v) ~= "table" or not Id(v.id) or not Guid(v.guid) or not Time(v.at) then return nil end
    if type(v.kind) ~= "string" or not KINDS[v.kind] then return nil end
    return { id = Id(v.id), guid = v.guid, kind = v.kind, at = v.at, nightId = Time(v.nightId),
        note = Text(v.note, TEXT_MAX), by = Name(v.by), excused = Bool(v.excused),
        revoked = Bool(v.revoked) }
end

local function Note(v)
    if type(v) ~= "table" or not Id(v.id) or not Guid(v.guid) then return nil end
    local text = Text(v.text, TEXT_MAX)
    if not text then return nil end
    return { id = Id(v.id), guid = v.guid, text = text, by = Name(v.by), at = Time(v.at) }
end

local function Worn(v)
    if type(v) ~= "table" or not Whole(v.slot, 0, 19) or not Id(v.itemId)
        or not Whole(v.itemLevel, 0, 1000) then
        return nil
    end
    return { slot = v.slot, itemId = Id(v.itemId), itemLevel = v.itemLevel }
end

-- An object of counts: each named field kept when it is a count, the object when it is one.
local function Counts(v, a, b)
    if not Object(v) then return nil end
    return { [a] = Count(v[a]), [b] = Count(v[b]) }
end

-- S2's loot card row. A bad teamId or guid drops the row; any other bad field is left out.
local function Evidence(v)
    if not Object(v) or not Id(v.teamId) or not Guid(v.guid) then return nil end
    local parse, lastLoot
    if Object(v.parse) and Whole(v.parse.kills, 0, MAX_COUNT) then
        local p = Num(v.parse.percentile)
        if p and p >= 0 and p <= 100 then parse = { percentile = p, kills = v.parse.kills } end
    end
    if Object(v.lastLoot) and Time(v.lastLoot.at) and Id(v.lastLoot.itemId) then
        lastLoot = { at = v.lastLoot.at, itemId = Id(v.lastLoot.itemId) }
    end
    return {
        teamId = Id(v.teamId), guid = v.guid, spec = Spec(v.spec),
        worn = type(v.worn) == "table" and List(v.worn, CAP.worn, Worn) or nil,
        gearAt = Time(v.gearAt), missingEnchants = Whole(v.missingEnchants, 0, 19),
        parse = parse, attendance = Counts(v.attendance, "present", "nights"),
        lastLoot = lastLoot, phaseItems = Count(v.phaseItems),
        activity = Counts(v.activity, "dungeons", "otherRaids"),
        flags = Counts(v.flags, "infractions", "notes"),
    }
end

local function OfficerOnly(v)
    if not Object(v) then return nil end
    return {
        infractions = List(v.infractions, CAP.infractions, Infraction),
        notes = List(v.notes, CAP.notes, Note),
        evidence = List(v.evidence, CAP.evidence, Evidence),
    }
end

local function Guild(v)
    if type(v) ~= "table" or not Id(v.id) or not Name(v.name) then return nil end
    local officer, prioVisible = Bool(v.officer), Bool(v.prioVisible)
    local guild = {
        id = Id(v.id), name = v.name, realm = Name(v.realm),
        officer = officer, prioVisible = prioVisible,
        officerRanks = List(v.officerRanks, CAP.officerRanks, Rank),
        phase = Phase(v.phase),
        teams = List(v.teams, CAP.teams, Team),
        wishlists = List(v.wishlists, CAP.wishlists, Wishlist),
    }
    if (officer or prioVisible) and type(v.prio) == "table" then
        guild.prio = List(v.prio, CAP.prio, Prio)
    end
    if officer then guild.officerOnly = OfficerOnly(v.officerOnly) end
    return guild
end

local function BisItem(v)
    if type(v) ~= "table" or not Whole(v.slot, 0, 19) or not Id(v.itemId) or not Count(v.rank) then
        return nil
    end
    return { slot = v.slot, itemId = Id(v.itemId), rank = v.rank }
end

-- The general list has neither phaseId nor owner; a player's copy carries both. An owner that
-- is there but not a GUID drops the list, so a player's copy is never read as the general one.
local function Bis(v)
    if type(v) ~= "table" or not Spec(v.spec) then return nil end
    if v.owner ~= nil and not Guid(v.owner) then return nil end
    return { spec = Spec(v.spec), phaseId = Id(v.phaseId), owner = v.owner,
        items = List(v.items, CAP.bisItems, BisItem) }
end

-- Stat weights by stat name, at most CAP.stats of them, in name order.
local function Stats(v)
    local out = {}
    if not Object(v) then return out end
    local names = {}
    for k in pairs(v) do names[#names + 1] = k end
    sort(names)
    local kept = 0
    for _, k in ipairs(names) do
        local w = Num(v[k])
        if kept < CAP.stats and Name(k) and w then
            out[k], kept = w, kept + 1
        else
            dropped = dropped + 1
        end
    end
    return out
end

local function Weights(v)
    if type(v) ~= "table" or not Spec(v.spec) then return nil end
    return { spec = Spec(v.spec), weights = Stats(v.weights) }
end

local function User(v)
    if not Object(v) then return nil end
    return { id = Id(v.id), name = Name(v.name) }
end

local function Acknowledged(v)
    if not Object(v) then return nil end
    return { snapshotsUpTo = Time(v.snapshotsUpTo), attendanceUpTo = Time(v.attendanceUpTo) }
end

local function Reference(v)
    v = Object(v) or {}
    return { bis = List(v.bis, CAP.bis, Bis), weights = List(v.weights, CAP.weights, Weights) }
end

--------------------------------------------------------------------------------
-- Read
--------------------------------------------------------------------------------

local function Check(box, now)
    if box == nil then return nil end
    if type(box) ~= "table" then return nil, "the inbox is not a table" end
    if box.v ~= VERSION then
        return nil, "the inbox was written by a newer companion: update Marked For Death"
    end
    local at = Num(box.at)
    if not at then return nil, "the inbox has no date" end
    if type(now) ~= "number" then return nil, "the inbox could not be dated" end
    if at < now - Inbox.MAX_AGE then
        local days = floor((now - at) / 86400)
        return nil, ("the inbox is %d days old: is the Logs Forever companion running?"):format(days)
    end
    if at > now + Inbox.MAX_AHEAD then
        return nil, "the inbox is dated in the future: check the computer's clock"
    end
    local body = box.body
    if type(body) ~= "string" then return nil, "the inbox has no text body" end
    if #body > Inbox.MAX_BYTES then return nil, "the inbox is over 1 MB" end
    if find(body, CONTROL) then return nil, "the inbox holds control characters" end
    local data = JSON.Decode(body)
    if type(data) ~= "table" then return nil, "the inbox does not read as JSON" end
    if data.format ~= FORMAT then return nil, "the inbox is not a Marked For Death inbox" end
    if data.version ~= VERSION then
        return nil, "the inbox is a newer version: update Marked For Death"
    end
    local made = Num(data.generatedAt)
    if not made then return nil, "the inbox body has no date" end
    if made < now - Inbox.MAX_AGE then
        local days = floor((now - made) / 86400)
        return nil, ("the inbox data is %d days old: is the Logs Forever companion running?"):format(days)
    end
    if made > now + Inbox.MAX_AHEAD then
        return nil, "the inbox data is dated in the future: check the computer's clock"
    end

    dropped = 0
    local doc = {
        at = at, generatedAt = made,
        user = User(data.user),
        characters = List(data.characters, CAP.characters, Character),
        acknowledged = Acknowledged(data.acknowledged),
        guilds = List(data.guilds, CAP.guilds, Guild),
        reference = Reference(data.reference),
    }
    doc.dropped = dropped
    return doc
end

function Inbox.Read(box, now)
    local ok, doc, why = pcall(Check, box, now)
    if not ok then return nil, "the inbox could not be read" end
    return doc, why
end

--------------------------------------------------------------------------------
-- What is held: replaced whole by every Load
--------------------------------------------------------------------------------

local held = { status = { state = "none" } }

-- A guild name as it is matched: lower case, runs of spaces as one, no space at either end.
local function GuildKey(name)
    return (gsub(gsub(lower(name), "%s+", " "), "^ ?(.-) ?$", "%1"))
end

Inbox.GuildKey = GuildKey   -- shared with Officers.lua: one way to match a guild name

function Inbox.Load(box, now)
    local doc, why = Inbox.Read(box, now)
    if doc then
        local byName = {}
        for _, guild in ipairs(doc.guilds) do
            local key = GuildKey(guild.name)
            byName[key] = byName[key] or guild
        end
        held = { doc = doc, byName = byName,
            status = { state = "ok", at = doc.at, dropped = doc.dropped } }
    elseif why then
        held = { status = { state = "ignored", reason = why } }
    else
        held = { status = { state = "none" } }
    end
    return Inbox.Status()
end

-- The held state, whole, and putting it back: so /mfd selftest, whose cases call Load, leaves
-- the real inbox as it found it.
function Inbox.Snapshot()
    return held
end

function Inbox.Restore(state)
    if type(state) == "table" and type(state.status) == "table" then held = state end
end

function Inbox.Status()
    local s = held.status
    return { state = s.state, reason = s.reason, at = s.at, dropped = s.dropped }
end

-- The doc and the guilds it holds are shared, not copied: callers read them and never write.
function Inbox.Doc()
    return held.doc
end

-- The site never sends two guilds of one name; were it to, the first one wins here.
-- The guild returned is read-only for callers, like Doc().
function Inbox.Guild(name)
    if type(name) ~= "string" or not held.byName then return nil end
    return held.byName[GuildKey(name)]
end

function Inbox.Team(guild, teamId)
    local id = Id(teamId)
    if type(guild) ~= "table" or type(guild.teams) ~= "table" or not id then return nil end
    for _, team in ipairs(guild.teams) do
        if team.id == id then return team end
    end
end

--------------------------------------------------------------------------------
-- Words for the status, and the client driver
--------------------------------------------------------------------------------

local function Plural(n, one, many)
    return n .. " " .. (n == 1 and one or many)
end

function Inbox.StatusLine(status, now)
    local state = type(status) == "table" and status.state or "none"
    if state == "ignored" then
        local why = status.reason
        if type(why) ~= "string" or why == "" then why = "it could not be used" end
        return "Ignored the companion's inbox: " .. why
    elseif state == "ok" then
        local age = (tonumber(now) or 0) - (tonumber(status.at) or 0)
        local when
        if age < 3600 then
            when = "just now"
        elseif age < 48 * 3600 then
            when = Plural(floor(age / 3600), "hour", "hours") .. " ago"
        else
            when = Plural(floor(age / 86400), "day", "days") .. " ago"
        end
        return "Companion inbox read: written " .. when .. ", " ..
            Plural(floor(tonumber(status.guilds) or 0), "guild", "guilds") .. "."
    end
    return "No companion inbox. Install the Logs Forever companion to have your guild's data here."
end

local function Call(fn, ...)
    if type(fn) ~= "function" then return nil end
    local ok, a = pcall(fn, ...)
    if not ok then return nil end
    return a
end

local function Now()
    return tonumber(Call(GetServerTime)) or 0
end

-- #doc.guilds is safe: Doc() is the checked document, its guilds always a list.
local function GuildCount()
    local doc = Inbox.Doc()
    return doc and #doc.guilds or 0
end

function Inbox.Describe()
    local status = Inbox.Status()
    status.guilds = GuildCount()
    return Inbox.StatusLine(status, Now())
end

local function Date(t)
    local text = Call(date, "%Y-%m-%d %H:%M", t)
    return type(text) == "string" and text or tostring(t)
end

local function Command()
    ns.Print(Inbox.Describe())
    local doc = Inbox.Doc()
    if doc and #doc.guilds > 0 then
        local names = {}
        for _, guild in ipairs(doc.guilds) do names[#names + 1] = guild.name end
        ns.Print("Guilds in the inbox: " .. table.concat(names, ", "))
    end
    local c = ns.db and ns.db.companion
    if type(c) == "table" and type(c.exportedAt) == "number" then
        ns.Print("Export: last written " .. Date(c.exportedAt))
    else
        ns.Print("Export: not written yet (it is written when you log out or /reload)")
    end
    local e = ns.db and ns.db.companionError
    if type(e) == "table" and e.why ~= nil then
        ns.Print("Export: the last logout could not write it (" .. Date(e.at) .. "): " .. tostring(e.why))
    end
end

ns.AddCommand("companion", "the Logs Forever companion's inbox and export", Command)

ns.OnReady("inbox", function()
    if IC_HEADLESS then return end
    local now = Now()
    if now == 0 then return end   -- no clock: leave the state "none" rather than judge against time 0
    local status = Inbox.Load(_G.MarkedForDeathInbox, now)
    if status.state == "ignored" then ns.Print(Inbox.Describe()) end
    if ns.Link and ns.Link.Confirm and ns.db then
        local doc = Inbox.Doc()
        local ok, names = pcall(ns.Link.Confirm, ns.db, doc)
        local user = doc and doc.user
        if ok and type(names) == "table" then
            for _, name in ipairs(names) do
                ns.Print(tostring(name) .. " is linked to " .. tostring(user and user.name or "your account") .. " on Logs Forever.")
            end
        end
    end
    if ns.GuildData and ns.GuildData.Use then pcall(ns.GuildData.Use, Inbox.Doc) end
    if ns.UI and ns.UI.Changed then pcall(ns.UI.Changed, "companion") end
end)

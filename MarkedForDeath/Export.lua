local addonName, ns = ...

--[[
Export: the block the Logs Forever companion uploads, `MarkedForDeathDB.companion`
("mfd-companion" v1, the formats doc's "The export block"). The companion reads that one table
from the saved-variables file and nothing else, so it is rebuilt whole at PLAYER_LOGOUT (which
also fires on /reload) and at no other time: idle is zero work. The pure half is first; the
driver at the bottom reads the client.

    Export.Build(db, ctx)   the mfd-companion v1 table, or nil and why. Never raises on a bad ctx.
        ctx = { now, version, realm?, me = { guid, name, class, level },
                guild = { name, realm, rank, rankIndex } | false | nil,
                        -- false: read cleanly, no guild; nil: not known (the saved guild stays)
                ranks = { [rankIndex + 1] = name } | nil,
                roster = { { guid, name, class, rank, rankIndex, level }, ... } | nil,
                inbox = Inbox.Doc() | nil, lootMaster = { name, guid } | nil,
                wishlists = Wishlist.Export(...) | nil }
    Export.Members(list)    roster members as the export carries them: fresh, named, sorted by name
    Export.GuildFrom(read, realm)   ctx.guild from what the client said: a table, false or nil.
        read = { ok, name, secret, rank, rankIndex, inGuild }: ok is GetGuildInfo's pcall, secret
        true when its name could not be read, inGuild IsInGuild() when it answered a readable
        boolean. false only when GetGuildInfo worked and IsInGuild() is false; everything else
        without a readable name is nil (GetNumGuildMembers is 0 until the roster loads, so it
        cannot tell "no guild" from "not loaded yet").

Build first brings this character and its guild up to date in db, so other characters and
other guilds are kept from earlier logouts:
  - db.companionChars[me.guid]: name, class, level, realm, seenAt = now and guild (cleared on
    ctx.guild = false, kept on nil); other fields (link among them) stay.
  - db.guilds[key] (Officers.GuildKey): name, realm, roster, ranks, takenAt and takenBy, all
    only when ctx.roster has a member. No entry is made or touched otherwise, so a roster not
    loaded at logout keeps the last one read and a guild never seen with a roster has none.
    Ranks go with that roster: unread ranks are nil, not the old names.
The export sends only the guilds some character of companionChars is in and that hold a
roster; the others stay in db (their officerRanks live there). A guild with no roster would
read on the site as every member gone.
  - db.attendance.snapshots: those the inbox acknowledges (taken at or before
    acknowledged.snapshotsUpTo) are removed.
Every table in the result is new: nothing in it is a table of db, so db.companion can sit
beside the tables it was built from.
]]

ns.Export = ns.Export or {}
local Export = ns.Export

local sort = table.sort
local huge = math.huge
local Restrict = LibStub("LibICRestrict-1.0")
local Name = LibStub("LibICName-1.0")

local function Copy(v)
    if type(v) ~= "table" then return v end
    local out = {}
    for k, x in pairs(v) do out[k] = Copy(x) end
    return out
end

local function Str(v) if type(v) == "string" and v ~= "" then return v end end
local function Num(v) if type(v) == "number" and v == v and v ~= huge and v ~= -huge then return v end end

function Export.Members(list)
    local out = {}
    for _, m in ipairs(type(list) == "table" and list or {}) do
        if type(m) == "table" and Str(m.name) then
            out[#out + 1] = { guid = Str(m.guid), name = m.name, class = Str(m.class), rank = Str(m.rank),
                rankIndex = Num(m.rankIndex), level = Num(m.level) }
        end
    end
    sort(out, function(a, b) return a.name < b.name end)
    return out
end

-- The rank names, [rankIndex + 1] = name, or nil when there are none.
local function Ranks(list)
    if type(list) ~= "table" then return nil end
    local out = {}
    for i, name in ipairs(list) do
        if type(name) ~= "string" then break end
        out[i] = name
    end
    if #out == 0 then return nil end
    return out
end

local function Table(parent, key)
    if type(parent[key]) ~= "table" then parent[key] = {} end
    return parent[key]
end

local function UpdateCharacter(db, ctx)
    local me, g = ctx.me, ctx.guild
    local chars = Table(db, "companionChars")
    local entry = type(chars[me.guid]) == "table" and chars[me.guid] or {}
    chars[me.guid] = entry
    entry.guid = me.guid
    if Str(me.name) then entry.name = me.name end
    if Str(me.class) then entry.class = me.class end
    if Num(me.level) then entry.level = me.level end
    if Str(ctx.realm) then entry.realm = ctx.realm end
    entry.seenAt = ctx.now
    if type(g) == "table" and Str(g.name) then
        entry.guild = { name = g.name, realm = Str(g.realm) or Str(ctx.realm), rank = Str(g.rank),
            rankIndex = Num(g.rankIndex) }
    elseif g == false then
        entry.guild = nil
    end   -- nil: the guild was not readable, so the saved one stays
end

local function UpdateGuild(db, ctx)
    local g = ctx.guild
    if type(g) ~= "table" then return end
    local key = ns.Officers.GuildKey(Str(g.name))
    if not key then return end
    -- No entry is made or touched before a roster with a member is read: a logout before the
    -- roster loads would otherwise send a guild with no roster, which reads as everyone gone.
    local members = Export.Members(ctx.roster)
    if #members == 0 then return end
    local guilds = Table(db, "guilds")
    local rec = type(guilds[key]) == "table" and guilds[key] or {}
    guilds[key] = rec
    rec.name = g.name
    local realm = Str(g.realm) or Str(ctx.realm)
    if realm then rec.realm = realm end
    rec.roster = members
    rec.takenAt = ctx.now
    rec.takenBy = ctx.me.guid
    rec.ranks = Ranks(ctx.ranks)   -- unread ranks are nil: old names may not match this roster
end

-- Drops the acknowledged snapshots from db; returns fresh copies of those left.
local function Snapshots(db, inbox)
    local att = Table(db, "attendance")
    local list = type(att.snapshots) == "table" and att.snapshots or {}
    local ack = type(inbox) == "table" and type(inbox.acknowledged) == "table" and inbox.acknowledged
    local upTo = ack and Num(ack.snapshotsUpTo)
    local kept, out = {}, {}
    for _, doc in ipairs(list) do
        if type(doc) == "table" and not (upTo and Num(doc.taken) and doc.taken <= upTo) then
            kept[#kept + 1] = doc
            out[#out + 1] = Copy(doc)
        end
    end
    att.snapshots = kept
    return out
end

local function Characters(db)
    local out = {}
    for guid, entry in pairs(db.companionChars) do
        if type(guid) == "string" and type(entry) == "table" then
            local c = Copy(entry)
            c.guid = guid
            if type(c.link) ~= "table" then c.link = nil end   -- a link is sent only while pending
            out[#out + 1] = c
        end
    end
    sort(out, function(a, b) return a.guid < b.guid end)
    return out
end

-- The keys of the guilds the account's characters are in.
local function GuildsInUse(db)
    local keys = {}
    for _, entry in pairs(db.companionChars) do
        local g = type(entry) == "table" and entry.guild
        local key = type(g) == "table" and ns.Officers.GuildKey(Str(g.name))
        if key then keys[key] = true end
    end
    return keys
end

local function Guilds(db)
    local out = {}
    local inUse = GuildsInUse(db)
    for key, rec in pairs(type(db.guilds) == "table" and db.guilds or {}) do
        -- Only a guild with a roster read here is sent (officer ranks set in game before any
        -- roster was read stay in db until one is).
        if type(key) == "string" and inUse[key] and type(rec) == "table" and Str(rec.name)
            and type(rec.roster) == "table" and #rec.roster > 0 then
            local o = rec.officerRanks
            local g = { name = rec.name, realm = rec.realm, takenAt = rec.takenAt, takenBy = rec.takenBy,
                ranks = Copy(rec.ranks), roster = Copy(rec.roster) }
            -- The site trusts officerRanks only with who set it and when; without both it is left out.
            if type(o) == "table" and o.setBy ~= nil and o.setAt ~= nil then g.officerRanks = Copy(o) end
            g.key = key
            out[#out + 1] = g
        end
    end
    sort(out, function(a, b)
        if a.name ~= b.name then return a.name < b.name end
        return a.key < b.key
    end)
    for _, g in ipairs(out) do g.key = nil end
    return out
end

function Export.Build(db, ctx)
    if type(db) ~= "table" then return nil, "no saved data" end
    if type(ctx) ~= "table" then return nil, "nothing was read from the client" end
    if not Num(ctx.now) or ctx.now <= 0 then return nil, "the game's clock was not readable" end
    if type(ctx.me) ~= "table" or not Str(ctx.me.guid) then return nil, "the character was not readable" end

    UpdateCharacter(db, ctx)
    UpdateGuild(db, ctx)

    local out = {
        format = "mfd-companion", version = 1,
        addonVersion = ctx.version, exportedAt = ctx.now,
        characters = Characters(db),
        guilds = Guilds(db),
        snapshots = Snapshots(db, ctx.inbox),
        wishlists = ctx.wishlists,   -- already in the format's shape (Wishlist.Export), fresh
    }
    local nights = type(db.attendance) == "table" and db.attendance.nights
    if type(nights) == "table" and #nights > 0 then out.attendance = ns.Attendance.ExportDoc(nights) end
    local loot = db.lootHistory
    if type(loot) == "table" and type(loot.nights) == "table" and #loot.nights > 0 then
        -- Loot lines seen in chat are not in the format: nights of only those make no document.
        local doc = ns.LootHistory.ExportDoc(loot, ctx.lootMaster)
        if #doc.nights > 0 then out.lootHistory = doc end
    end
    return out
end

--------------------------------------------------------------------------------
-- Driver: PLAYER_LOGOUT only. Every client call is guarded; none runs at file scope.
--------------------------------------------------------------------------------

local KEY = "export"

local function Results(ok, ...)
    if not ok then return nil end
    return { n = select("#", ...), ... }
end

-- fn's returns as a list, or nil when fn is missing or fails.
local function Pack(fn, ...)
    if type(fn) ~= "function" then return nil end
    return Results(pcall(fn, ...))
end

local function Read(v)
    local ok, r = pcall(Restrict.Readable, v)
    if ok then return r end
end

function Export.GuildFrom(read, realm)
    if type(read) ~= "table" or not read.ok or read.secret then return nil end
    local name = Str(read.name)
    if name then
        return { name = name, realm = realm, rank = Str(read.rank), rankIndex = Num(read.rankIndex) }
    end
    if read.inGuild == false then return false end
    return nil   -- in a guild with no name read, or IsInGuild unreadable: not known
end

local function One(fn, ...)
    local r = Pack(fn, ...)
    return r and Read(r[1])
end

local function ReadMe()
    local guid = Str(One(UnitGUID, "player"))
    if not guid then return nil end
    local nameParts = Pack(UnitName, "player")
    local name
    if nameParts then
        local okName, joined = pcall(Name.Join, Read(nameParts[1]), Read(nameParts[2]))
        name = okName and Str(joined) or nil
    end
    local class = Pack(UnitClass, "player")
    return { guid = guid, name = name, class = class and Str(Read(class[2])),
        level = Num(One(UnitLevel, "player")) }
end

-- A table, false (read cleanly: no guild) or nil (not known), through Export.GuildFrom.
local function ReadGuild(realm)
    local r = Pack(GetGuildInfo, "player")
    if not r then return nil end
    local okSecret, secret = pcall(Restrict.IsSecret, r[1])
    local inGuild = One(IsInGuild)   -- Read: a secret answer is nil, so unknown
    if type(inGuild) ~= "boolean" then inGuild = nil end
    return Export.GuildFrom({ ok = true, name = Read(r[1]), secret = not okSecret or secret == true,
        rank = Read(r[2]), rankIndex = Read(r[3]), inGuild = inGuild }, realm)
end

-- GuildControlGetRankName(i) for i = 1..n: [i] is rankIndex i - 1, as the format keeps it.
local function ReadRanks()
    local n = Num(One(GuildControlGetNumRanks))
    if not n or n < 1 then return nil end
    local names = {}
    for i = 1, n do
        local name = Str(One(GuildControlGetRankName, i))
        if not name then return nil end
        names[i] = name
    end
    return names
end

-- Mapped as Attendance.GuildExport maps GetGuildRosterInfo: name 1, rank 2, rankIndex 3,
-- level 4, class token 11, GUID 17. A roster not loaded yet reads as no members.
local function ReadRoster()
    local n = Num(One(GetNumGuildMembers))
    if not n or n < 1 then return nil end
    local rows = {}
    for i = 1, n do
        local r = Pack(GetGuildRosterInfo, i)
        if r then
            rows[#rows + 1] = { name = Read(r[1]), rank = Read(r[2]), rankIndex = Read(r[3]), level = Read(r[4]),
                class = Read(r[11]), guid = Read(r[17]) }
        end
    end
    return rows
end

local function Wishlists()
    local W = ns.Wishlist
    if not (W and W.Export) or type(ns.db.wishlists) ~= "table" then return nil end
    local ok, lists = pcall(W.Export, ns.db.wishlists)
    return ok and type(lists) == "table" and lists or nil
end

local function Inbox()
    local I = ns.Inbox
    if not (I and I.Doc) then return nil end
    local ok, doc = pcall(I.Doc)
    return ok and type(doc) == "table" and doc or nil
end

local function OnLogout()
    if type(ns.db) ~= "table" then return end
    local now = Num(One(GetServerTime))
    if not now or now <= 0 then
        ns.db.companionError = { at = 0, why = "the game's clock was not readable at logout" }
        return
    end
    local me = ReadMe()
    if not me then
        ns.db.companionError = { at = now, why = "your character was not readable at logout" }
        return
    end
    local realm = Str(One(GetRealmName))
    local guild = ReadGuild(realm)
    local ctx = { now = now, version = ns.VERSION, realm = realm, me = me, guild = guild,
        ranks = guild and ReadRanks() or nil, roster = guild and ReadRoster() or nil,
        inbox = Inbox(), lootMaster = { name = me.name, guid = me.guid }, wishlists = Wishlists() }
    local ok, result, why = pcall(Export.Build, ns.db, ctx)
    if ok and type(result) == "table" then
        ns.db.companion = result
        ns.db.companionError = nil
    else
        -- The last good block stays for the companion; the reason sits outside it.
        ns.db.companionError = { at = now, why = tostring(ok and why or result) }
    end
end

ns.OnReady("export", function()
    if IC_HEADLESS then return end
    -- Handlers run in key order and "attendance" sorts before "export", so attendance's last
    -- sighting of the night is in db before this block is built from it.
    -- PLAYER_LOGOUT is used live by GuildOS on Forever, not yet probed: registered inside pcall.
    pcall(ns.Events.On, "PLAYER_LOGOUT", KEY, OnLogout)
end)

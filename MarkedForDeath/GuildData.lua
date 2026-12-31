local addonName, ns = ...

--[[
GuildData: lookups over the companion inbox that Inbox.lua holds (the decoded document).
Pure: every function takes the guild or doc it reads, is nil-safe, and type-checks what it
reads (a wrong type reads as empty, never an error). The document's tables are read only: no
function writes into a doc or a guild. Inbox data is keyed by character GUID, never by name.

    GuildData.Use(fn)                         the source of the doc; Inbox registers its reader
    GuildData.Source()                        the source in use (a test saves it and puts it back)
    GuildData.Current()                       what the source returns, as is (default nil)
    GuildData.Guild(doc, name)                the doc's guild for that name, matched as Inbox.GuildKey
                                              does (the site's realm is typed text, so it is not compared)
    GuildData.Phase()                         { id, name, startedAt } of the player's guild
    GuildData.Team(guild, teamId, raidGuids)  by id, else most raid GUIDs among members, else nil
    GuildData.Prio(guild, teamId, phaseId, itemId)   { [guid] = { position, crossed, order } } or nil (order: place in the inbox list)
    GuildData.Wish(guild, phaseId, guid)      the wishlist entry or nil
    GuildData.Bis(doc, phaseId, guid, class, itemId, spec)  { own, general }; general is the list
                                              for that full spec when one is given, else any spec of the class
    GuildData.Flags(guild, guid)              { infractions, notes } or nil without officerOnly
    GuildData.Evidence(guild, teamId, guid)   the checked officerOnly.evidence row or nil
    GuildData.SyncWishlist(store, guid, now)  settles and adopts for this character; true when adopted

GuildData.me = { guild, realm } is set at ready and on PLAYER_GUILD_UPDATE (the one client read).
]]

ns.GuildData = ns.GuildData or {}
local GuildData = ns.GuildData

local type, ipairs, pcall = type, ipairs, pcall
local lower, gsub = string.lower, string.gsub

local NO_PHASE = { id = 0, name = "No phase yet", startedAt = 0 }

local source = function() return nil end
GuildData.me = nil

function GuildData.Use(fn)
    source = type(fn) == "function" and fn or function() return nil end
end

function GuildData.Source()
    return source
end

function GuildData.Current()
    return source()
end

local function List(v) return type(v) == "table" and v or {} end
local function Num(v) return type(v) == "number" and v == v and v ~= math.huge and v or nil end
local function Table(v) return type(v) == "table" and v or nil end
-- By name only, the way Inbox.Guild matches: the player's realm is GetRealmName's text and
-- the site's is typed by hand, so comparing them would lose the guild. The first match wins.
function GuildData.Guild(doc, name)
    if type(doc) ~= "table" or type(name) ~= "string" then return nil end
    local Key = ns.Inbox.GuildKey
    local want = Key(name)
    for _, g in ipairs(List(doc.guilds)) do
        if type(g) == "table" and type(g.name) == "string" and Key(g.name) == want then return g end
    end
    return nil
end

function GuildData.Phase()
    local me = GuildData.me
    if type(me) ~= "table" then return NO_PHASE end
    local g = GuildData.Guild(GuildData.Current(), me.guild)
    local p = g and g.phase
    if type(p) ~= "table" or not Num(p.id) then return NO_PHASE end
    return { id = p.id, name = type(p.name) == "string" and p.name or NO_PHASE.name,
        startedAt = Num(p.startedAt) or 0 }
end

function GuildData.Team(guild, teamId, raidGuids)
    if type(guild) ~= "table" then return nil end
    local teams = List(guild.teams)
    if teamId ~= nil then
        for _, t in ipairs(teams) do
            if type(t) == "table" and t.id == teamId then return t end
        end
    end
    local inRaid, any = {}, false
    for _, guid in ipairs(List(raidGuids)) do
        if type(guid) == "string" then inRaid[guid] = true; any = true end
    end
    if not any then return nil end
    local best, bestN
    for _, t in ipairs(teams) do
        if type(t) == "table" then
            local n = 0
            for _, m in ipairs(List(t.members)) do
                if inRaid[m] then n = n + 1 end
            end
            if n > 0 and (not best or n > bestN
                or (n == bestN and Num(t.id) and Num(best.id) and t.id < best.id)) then
                best, bestN = t, n
            end
        end
    end
    return best
end

function GuildData.Prio(guild, teamId, phaseId, itemId)
    if type(guild) ~= "table" or type(guild.prio) ~= "table" then return nil end
    local out, n = {}, 0
    for _, p in ipairs(guild.prio) do
        if type(p) == "table" and p.teamId == teamId and p.phaseId == phaseId then
            for _, it in ipairs(List(p.items)) do
                if type(it) == "table" and it.itemId == itemId then
                    for _, r in ipairs(List(it.ranks)) do
                        if type(r) == "table" and type(r.guid) == "string" and Num(r.position) then
                            n = n + 1
                            out[r.guid] = { position = r.position, crossed = r.crossed == true, order = n }
                        end
                    end
                end
            end
        end
    end
    return out
end

function GuildData.Wish(guild, phaseId, guid)
    if type(guild) ~= "table" then return nil end
    for _, w in ipairs(List(guild.wishlists)) do
        if type(w) == "table" and w.guid == guid and w.phaseId == phaseId then return w end
    end
    return nil
end

local function Holds(entry, itemId)
    for _, it in ipairs(List(entry.items)) do
        if type(it) == "table" and it.itemId == itemId then return true end
    end
    return false
end

-- A spec reads "CLASS:Spec"; a general list is one with no owner. With the player's spec
-- known (the evidence row), only that spec's general list counts.
function GuildData.Bis(doc, phaseId, guid, class, itemId, spec)
    local out = { own = false, general = false }
    local ref = type(doc) == "table" and type(doc.reference) == "table" and doc.reference or nil
    if not ref then return out end
    local want = type(class) == "string" and lower(class) or nil
    local wantSpec = type(spec) == "string" and spec ~= "" and lower(spec) or nil
    for _, e in ipairs(List(ref.bis)) do
        if type(e) == "table" and (e.phaseId == nil or e.phaseId == phaseId) and Holds(e, itemId) then
            if e.owner ~= nil then
                if e.owner == guid then out.own = true end
            elseif wantSpec then
                if type(e.spec) == "string" and lower(e.spec) == wantSpec then out.general = true end
            elseif want and type(e.spec) == "string" and lower(e.spec:match("^([^:]*)") or "") == want then
                out.general = true
            end
        end
    end
    return out
end

local function Active(row)
    return type(row) == "table" and row.excused ~= true and row.revoked ~= true
end

function GuildData.Flags(guild, guid)
    local o = type(guild) == "table" and guild.officerOnly
    if type(o) ~= "table" then return nil end
    local out = { infractions = 0, notes = 0 }
    for _, r in ipairs(List(o.infractions)) do
        if Active(r) and r.guid == guid then out.infractions = out.infractions + 1 end
    end
    for _, r in ipairs(List(o.notes)) do
        if type(r) == "table" and r.guid == guid then out.notes = out.notes + 1 end
    end
    return out
end

function GuildData.Evidence(guild, teamId, guid)
    local o = type(guild) == "table" and guild.officerOnly
    if type(o) ~= "table" then return nil end
    for _, r in ipairs(List(o.evidence)) do
        if type(r) == "table" and r.teamId == teamId and r.guid == guid then
            local worn = {}
            for _, w in ipairs(List(r.worn)) do
                if type(w) == "table" and Num(w.slot) and Num(w.itemLevel) then
                    worn[#worn + 1] = { slot = w.slot, itemId = Num(w.itemId), itemLevel = w.itemLevel }
                end
            end
            local parse, att = Table(r.parse), Table(r.attendance)
            local last, act = Table(r.lastLoot), Table(r.activity)
            return {
                teamId = r.teamId, guid = r.guid,
                spec = type(r.spec) == "string" and r.spec or nil,
                worn = worn, gearAt = Num(r.gearAt), missingEnchants = Num(r.missingEnchants),
                parse = parse and { percentile = Num(parse.percentile), kills = Num(parse.kills) } or nil,
                attendance = att and { present = Num(att.present), nights = Num(att.nights) } or nil,
                lastLoot = last and { at = Num(last.at), itemId = Num(last.itemId) } or nil,
                phaseItems = Num(r.phaseItems),
                activity = act and { dungeons = Num(act.dungeons), otherRaids = Num(act.otherRaids) } or nil,
            }
        end
    end
    return nil
end

-- For this character: a phase the site has just named takes over a list kept under "no phase
-- yet", then the site's newer list for the phase is adopted. True when one was adopted.
function GuildData.SyncWishlist(store, guid, now)
    if type(store) ~= "table" or type(guid) ~= "string" then return false end
    local phase = GuildData.Phase()
    if phase.id > 0 then ns.Wishlist.Settle(store, guid, phase.id, now) end
    local me = GuildData.me
    if not me then return false end
    local g = GuildData.Guild(GuildData.Current(), me.guild)
    local entry = GuildData.Wish(g, phase.id, guid)
    if not entry then return false end
    return ns.Wishlist.Adopt(store, guid, phase.id, entry) == true
end

-- Runtime half: the player's guild, read by the client's own call.
function GuildData.ReadMe()
    local ok, name, _, _, realm = pcall(GetGuildInfo, "player")
    if not ok or type(name) ~= "string" or name == "" then
        GuildData.me = nil
        return
    end
    if type(realm) ~= "string" or realm == "" then
        local okR, r = pcall(GetRealmName)
        realm = okR and type(r) == "string" and r or nil
    end
    GuildData.me = { guild = name, realm = realm }
end

ns.OnReady("guilddata", function()
    if IC_HEADLESS then return end
    GuildData.ReadMe()
    local ok, err = pcall(ns.Events.On, "PLAYER_GUILD_UPDATE", "guilddata", GuildData.ReadMe)
    if not ok then ns.Debug("guilddata: PLAYER_GUILD_UPDATE not registered: " .. tostring(err)) end
end)

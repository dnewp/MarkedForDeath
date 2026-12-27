local addonName, ns = ...

--[[
Officers: which of a guild's ranks count as officers, kept per guild. The setting comes from
two places: the guild master sets it in game (`/mfd officers 0 1 2`, kept in db.guilds) or the
Logs Forever site sets it (the inbox guild's officerRanks). The newer of the two wins; with
neither, only the guild master (rank index 0) is an officer. Rank indexes are the game's:
0 is the guild master, so rank 1 is not an officer rank in every guild. The pure half is
first; the driver at the bottom reads the client.

    Officers.GuildKey(name)         the key a guild is stored under, or nil for no name
    Officers.Check(indexes)         sorted unique list with 0 in it, or nil and why
                                    (whole numbers 0 to 9, at least one)
    Officers.Set(db, guild, indexes, byGuid, at)    true, or nil and why
    Officers.Current(db, guild, inboxGuild, inboxAt)    a fresh list and its source:
                                    "game" (set here, newer than the inbox or no site list),
                                    "site" (the inbox guild's officerRanks) or "default" ({ 0 })
    Officers.IsOfficer(rankIndex, indexes)   boolean; no list means the guild master only

db.guilds[key] = { name, officerRanks = { rankIndexes, setBy, setAt } }; the export adds realm,
takenAt, takenBy, ranks and roster to the same entry (Export.lua).
]]

ns.Officers = ns.Officers or {}
local Officers = ns.Officers

local floor = math.floor
local sort = table.sort

Officers.MAX_RANK = 9

function Officers.GuildKey(name)
    if type(name) ~= "string" then return nil end
    local key = ns.Inbox.GuildKey(name)
    if key == "" then return nil end
    return key
end

local function Copy(list)
    local out = {}
    for i, v in ipairs(list) do out[i] = v end
    return out
end

function Officers.Check(indexes)
    if type(indexes) ~= "table" or #indexes == 0 then
        return nil, "name at least one rank number"
    end
    local seen, list = { [0] = true }, { 0 }
    for _, v in ipairs(indexes) do
        if type(v) ~= "number" or v ~= floor(v) or v < 0 or v > Officers.MAX_RANK then
            return nil, "rank numbers are whole numbers from 0 to " .. Officers.MAX_RANK
        end
        if not seen[v] then
            seen[v] = true
            list[#list + 1] = v
        end
    end
    sort(list)
    return list
end

function Officers.Set(db, guildName, indexes, byGuid, at)
    local list, why = Officers.Check(indexes)
    if not list then return nil, why end
    local key = Officers.GuildKey(guildName)
    if not key then return nil, "no guild name" end
    if type(db) ~= "table" then return nil, "no saved data" end
    db.guilds = type(db.guilds) == "table" and db.guilds or {}
    -- Updated in place: the export (Export.lua) keeps the guild's roster and ranks here too.
    local rec = type(db.guilds[key]) == "table" and db.guilds[key] or {}
    db.guilds[key] = rec
    rec.name = guildName
    rec.officerRanks = { rankIndexes = list, setBy = byGuid, setAt = at }
    return true
end

-- A list from the site or from the saved setting, through Check: 0 forced in, bad values refused.
local function Checked(list)
    return type(list) == "table" and (Officers.Check(list)) or nil
end

local function SiteList(inboxGuild)
    return type(inboxGuild) == "table" and Checked(inboxGuild.officerRanks) or nil
end

function Officers.Current(db, guildName, inboxGuild, inboxAt)
    local key = Officers.GuildKey(guildName)
    local rec = key and type(db) == "table" and type(db.guilds) == "table" and db.guilds[key]
    local game = type(rec) == "table" and type(rec.officerRanks) == "table" and rec.officerRanks
    local gameList = game and Checked(game.rankIndexes)
    local site = SiteList(inboxGuild)
    -- A missing inboxAt is defensive only: a loaded inbox always has `at`.
    if gameList and (not site or type(inboxAt) ~= "number" or type(game.setAt) ~= "number"
        or game.setAt > inboxAt) then
        return Copy(gameList), "game"
    end
    if site then return Copy(site), "site" end
    return { 0 }, "default"
end

function Officers.IsOfficer(rankIndex, indexes)
    if type(rankIndex) ~= "number" then return false end
    if type(indexes) ~= "table" then return rankIndex == 0 end
    for _, v in ipairs(indexes) do
        if v == rankIndex then return true end
    end
    return false
end

--------------------------------------------------------------------------------
-- The driver: /mfd officers. Client calls live only in functions the command runs.
--------------------------------------------------------------------------------

local UNREADABLE = "the guild's ranks are not readable on this client."

-- { [rankIndex] = name } for the player's guild, or nil when any call is missing or fails.
local function ReadRanks()
    if type(GuildControlGetNumRanks) ~= "function" or type(GuildControlGetRankName) ~= "function" then
        return nil
    end
    local ok, n = pcall(GuildControlGetNumRanks)
    if not ok or type(n) ~= "number" or n < 1 then return nil end
    local names = {}
    for i = 1, n do
        local okName, name = pcall(GuildControlGetRankName, i)
        if not okName or type(name) ~= "string" then return nil end
        names[i - 1] = name
    end
    return names
end

local function ReadGuild()
    if type(GetGuildInfo) ~= "function" then return nil end
    local ok, name = pcall(GetGuildInfo, "player")
    if ok and type(name) == "string" and name ~= "" then return name end
end

local function InboxFor(guildName)
    local inbox = ns.Inbox
    if type(inbox) ~= "table" then return nil, nil end
    local okG, guild = pcall(inbox.Guild, guildName)
    local okD, doc = pcall(inbox.Doc)
    return okG and guild or nil, okD and type(doc) == "table" and doc.at or nil
end

local SOURCE_WORDS = {
    game = "set in game",
    site = "from the site",
    default = "the default: guild master only",
}

-- Rank numbers typed after the command: separated by spaces or commas. A list, or nil and why.
function Officers.ParseRanks(text)
    local list = {}
    for word in tostring(text or ""):gmatch("[^%s,]+") do
        local n = tonumber(word)
        if not n then return nil, word .. " is not a rank number." end
        list[#list + 1] = n
    end
    return list
end

local function NamesOf(list, names)
    local out = {}
    for _, i in ipairs(list) do out[#out + 1] = i .. " " .. (names[i] or "?") end
    return table.concat(out, ", ")
end

local function Command(rest)
    local guild = ReadGuild()
    if not guild then
        ns.Print("You are not in a guild, or the guild roster has not loaded yet. Try again in a moment.")
        return
    end
    local names = ReadRanks()
    if not names then ns.Print(UNREADABLE) return end
    local count = #names + 1
    local inboxGuild, inboxAt = InboxFor(guild)
    local args = (rest or ""):match("^%s*(.-)%s*$")

    if args == "" then
        local list, source = Officers.Current(ns.db, guild, inboxGuild, inboxAt)
        for i = 0, #names do
            ns.Print(i .. " " .. names[i] .. (Officers.IsOfficer(i, list) and "  (officer)" or ""))
        end
        ns.Print("Officer ranks: " .. SOURCE_WORDS[source] .. ".")
        return
    end

    if type(IsGuildLeader) ~= "function" then ns.Print(UNREADABLE) return end
    local okLeader, leader = pcall(IsGuildLeader)
    if not okLeader then ns.Print(UNREADABLE) return end
    if not leader then ns.Print("only the guild master sets the officer ranks.") return end
    local list, why = Officers.ParseRanks(args)
    if list then
        for _, n in ipairs(list) do
            if n == floor(n) and n >= count then
                ns.Print(n .. " is not one of this guild's ranks (0 to " .. (count - 1) .. ").")
                return
            end
        end
        list, why = Officers.Check(list)
    end
    if not list then ns.Print(why) return end
    local guid = type(UnitGUID) == "function" and UnitGUID("player") or nil
    local okClock, now = false, nil
    if type(GetServerTime) == "function" then okClock, now = pcall(GetServerTime) end
    if not okClock or type(now) ~= "number" or now <= 0 then
        ns.Print("the game's clock is not readable, so the setting was not saved.")
        return
    end
    local ok, err = Officers.Set(ns.db, guild, list, guid, now)
    if not ok then ns.Print(err) return end
    ns.Print("Officer ranks set: " .. NamesOf(list, names) .. ".")
end

ns.AddCommand("officers", "which guild ranks are officers (guild master sets)", Command,
    "officers [rank numbers]")

local addonName, ns = ...

--[[
Link: the code that ties a character to a Logs Forever account. On the site a player gets an
8-character code and types `/mfd link <code>` here. The code stays on the character until the
companion's inbox lists that character as linked; the next upload carries it. Codes are kept
until confirmed; the site says "expired" itself. The pure half is first; the command at the
bottom reads the client.

    Link.ALPHABET                      the characters a code is made of
    Link.Normalize(text)               the code, or nil and why (spaces and dashes removed,
                                       upper-cased, exactly 8 characters of ALPHABET)
    Link.Set(db, me, code, at)         me = { guid, name, class, level }; creates or updates the
                                       character's entry and sets its link = { code, at }
    Link.Pending(db, guid)             the link { code, at } waiting for that character, or nil
    Link.Confirm(db, inboxDoc)         drops the link of each character the inbox lists as
                                       linked; returns the names of those that had one

db.companionChars[guid] = { guid, name, class, level, seenAt, realm, guild, link = { code, at } | nil }.
Entries also carry `realm` and `guild`.
Later lanes add guild details to the same entry; the export's character list is built from it.
]]

ns.Link = ns.Link or {}
local Link = ns.Link

Link.ALPHABET = "23456789ABCDEFGHJKMNPQRSTVWXYZ"
local LENGTH = 8

function Link.Normalize(text)
    if type(text) ~= "string" then return nil, "type the code from logsforever.com after /mfd link." end
    local code = text:gsub("[%s%-]", ""):upper()
    if #code ~= LENGTH then
        return nil, "a link code is " .. LENGTH .. " characters; check the code on the site."
    end
    for i = 1, #code do
        if not Link.ALPHABET:find(code:sub(i, i), 1, true) then
            return nil, "that code has a character not used in link codes; check the code on the site."
        end
    end
    return code
end

function Link.Set(db, me, code, at)
    if type(db) ~= "table" or type(me) ~= "table" or type(me.guid) ~= "string" then return nil end
    if type(db.companionChars) ~= "table" then db.companionChars = {} end
    local entry = db.companionChars[me.guid]
    if type(entry) ~= "table" then
        entry = {}
        db.companionChars[me.guid] = entry
    end
    entry.guid = me.guid
    if me.name ~= nil then entry.name = me.name end
    if me.class ~= nil then entry.class = me.class end
    if me.level ~= nil then entry.level = me.level end
    entry.seenAt = at
    entry.link = { code = code, at = at }
    return entry
end

function Link.Pending(db, guid)
    if type(db) ~= "table" or type(db.companionChars) ~= "table" then return nil end
    local entry = db.companionChars[guid]
    if type(entry) ~= "table" or type(entry.link) ~= "table" then return nil end
    return entry.link
end

function Link.Confirm(db, doc)
    local names = {}
    if type(db) ~= "table" or type(doc) ~= "table" or type(doc.characters) ~= "table" then return names end
    for _, row in ipairs(doc.characters) do
        if type(row) == "table" and row.linked == true and type(row.guid) == "string"
            and Link.Pending(db, row.guid) then
            db.companionChars[row.guid].link = nil
            names[#names + 1] = type(row.name) == "string" and row.name or db.companionChars[row.guid].name or row.guid
        end
    end
    return names
end

-- The driver: the command. Every client call is guarded; none runs at file scope.
local function Date(t)
    local ok, text = pcall(date, "%Y-%m-%d %H:%M", t)
    return ok and type(text) == "string" and text or tostring(t)
end

local function Me()
    local Restrict = LibStub("LibICRestrict-1.0")
    local Name = LibStub("LibICName-1.0")
    local okG, guid = pcall(function() return Restrict.Readable(UnitGUID("player")) end)
    if not okG or type(guid) ~= "string" then return nil end
    local okN, name = pcall(function() return Name.Join(UnitName("player")) end)
    local okC, class = pcall(function() return (select(2, UnitClass("player"))) end)
    local okL, level = pcall(UnitLevel, "player")
    return {
        guid = guid,
        name = okN and name or nil,
        class = okC and type(class) == "string" and class or nil,
        level = okL and type(level) == "number" and level or nil,
    }
end

local function Command(rest)
    local text = (rest or ""):match("^%s*(.-)%s*$")
    if text == "" then
        local okG, guid = pcall(function() return LibStub("LibICRestrict-1.0").Readable(UnitGUID("player")) end)
        local link = okG and type(guid) == "string" and Link.Pending(ns.db, guid) or nil
        if link then
            ns.Print("A link code is waiting for this character, set " .. Date(link.at) .. ".")
        else
            ns.Print("No link code is waiting for this character. Get one on logsforever.com, then /mfd link <code>.")
        end
        return
    end
    local code, why = Link.Normalize(text)
    if not code then ns.Print(why) return end
    local me = Me()
    if not me then ns.Print("your character is not readable right now; try again out of combat.") return end
    local okT, now = pcall(GetServerTime)
    if not okT or type(now) ~= "number" or now <= 0 then
        ns.Print("the game's clock is not readable, so the code was not saved.")
        return
    end
    Link.Set(ns.db, me, code, now)
    ns.Print("Linked at your next upload: log out or /reload with the companion running, or paste the export on logsforever.com")
end

ns.AddCommand("link", "link this character to your Logs Forever account", Command, "link [code]")

--[[
LibICName-1.0
Layer 1 of ICKit: one key for every form of a Forever player's name.

A Forever character has a first name and a surname. The same player turns up in three
shapes, and a table keyed on the wrong one finds nobody:

    "Chehul Costa"                roster and UnitName joined: the whole name
    "Chehul-Costa"                a whisper target, or the sender of an addon message
    "Chehul Costa-RealmName"      either of those with a realm on the end

The realm is not the surname. A name that holds a space is cut at its first hyphen; a
hyphenated one has its second word taken as the surname unless that word is a realm.

    local Name = LibStub("LibICName-1.0")
    Name.Whole("Chehul-Costa")        -> "Chehul Costa"     the roster form, case kept
    Name.Key("Chehul-Costa")          -> "chehul costa"     the key to store and look up by
    Name.Whisper("Chehul Costa")      -> "Chehul-Costa"     what SendChatMessage and addon messages want
    Name.First("Chehul-Costa")        -> "chehul"
    Name.Join(UnitName("unit"))       -> "Chehul Costa"     UnitName's two returns as one name
    Name.Same(a, b)                   -> true when both are the same player

Every call takes an optional realms list (default Name.realms) of realm names to ignore as
a surname. Name.ReadRealms() fills that default from the client; call it once at login,
never at file scope.

Pure: everything but ReadRealms.
]]

-- A later copy of the kit (Kit.lua) skips every library file, before LibStub sees it.
local _, kitNS = ...
if kitNS and kitNS.ICKitSkip then return end

local MAJOR, MINOR = "LibICName-1.0", 2
local Name = LibStub:NewLibrary(MAJOR, MINOR)
if not Name then return end

local Restrict = LibStub("LibICRestrict-1.0")

local MAX_BYTES = 48    -- the longest name taken; a player name is far shorter

-- The realms to ignore as a surname when a call is not given its own list.
Name.realms = Name.realms or {}

--------------------------------------------------------------------------------
-- Pure
--------------------------------------------------------------------------------

-- A realm as it is compared: no spaces, lower case.
local function RealmKey(realm)
    return (tostring(realm):gsub("%s+", ""):lower())
end

-- Character names never hold a digit, so a word with one is a realm; and realms are
-- compared by their stem, trailing digits off both sides ("classicbetapve" is "classicbetapve2").
local function Stem(key)
    return (key:gsub("%d+$", ""))
end

local function IsRealm(word, realms)
    if tostring(word):find("%d") then return true end
    local stem = Stem(RealmKey(word))
    for _, realm in ipairs(realms or Name.realms) do
        if type(realm) == "string" and realm ~= "" and Stem(RealmKey(realm)) == stem then return true end
    end
    return false
end

-- The roster form, "First Surname", case kept; nil for what is not a name.
function Name.Whole(name, realms)
    if type(name) ~= "string" then return nil end
    if name:find("|", 1, true) or name:find("%c") then return nil end
    name = name:gsub("%s+", " "):gsub("^ ", ""):gsub(" $", "")
    if name == "" or #name > MAX_BYTES then return nil end

    local head = name:match("^[^-]*"):gsub(" $", "")
    if head:find(" ", 1, true) then
        -- "Chehul Costa-Realm": the realm is everything after the first hyphen.
        name = head
    else
        local first, rest = name:match("^([^-]+)%-(.*)$")
        if first then
            local surname = rest:match("^[^-]+")
            -- A surname is one word: a spaced word after the hyphen is a realm.
            if surname and not surname:find(" ", 1, true) and not IsRealm(surname, realms) then
                name = first .. " " .. surname
            else
                name = first
            end
        end
    end
    if name == "" or name:sub(1, 1) == "-" then return nil end
    return name
end

-- The key a table is stored and looked up by.
function Name.Key(name, realms)
    local whole = Name.Whole(name, realms)
    return whole and whole:lower() or nil
end

-- The target of a whisper, and the sender of an addon message.
function Name.Whisper(name, realms)
    local whole = Name.Whole(name, realms)
    return whole and (whole:gsub(" ", "-")) or nil
end

-- The first name alone, lower case.
function Name.First(name)
    if type(name) ~= "string" then return nil end
    local first = name:match("^%s*([^%s%-]+)")
    return first and first:lower() or nil
end

-- UnitName's two returns as one roster name.
function Name.Join(first, second)
    if type(first) ~= "string" or first == "" then return nil end
    if first:find(" ", 1, true) then return first end
    if type(second) ~= "string" or second == "" then return first end
    return first .. " " .. second
end

function Name.Same(a, b, realms)
    local ka, kb = Name.Key(a, realms), Name.Key(b, realms)
    return ka ~= nil and ka == kb
end

--------------------------------------------------------------------------------
-- Client
--------------------------------------------------------------------------------

-- Fills Name.realms with this realm's two spellings. Call it once from the login handler;
-- the client does not answer before then. The table is refilled in place, so a list taken
-- earlier stays current.
function Name.ReadRealms()
    local realms = Name.realms
    for i = #realms, 1, -1 do realms[i] = nil end
    for _, fn in ipairs({ "GetRealmName", "GetNormalizedRealmName" }) do
        local f = _G[fn]
        if type(f) == "function" then
            local ok, value = pcall(f)
            value = ok and Restrict.Readable(value) or nil
            if type(value) == "string" and value ~= "" then realms[#realms + 1] = value end
        end
    end
    return realms
end

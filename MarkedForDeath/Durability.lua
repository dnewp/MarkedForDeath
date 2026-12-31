local addonName, ns = ...

--[[
Durability: your worn gear's wear, and answering whoever asks the group for it. The wire
format is LibDurability's, so any addon that asks gets an answer. The first half is pure; the
second calls the client only when something calls it. Shared with Marked For Death Helper
(scripts/sync-helper.py copies it there).

    Durability.PREFIXES             the addon message prefixes it is asked on
    Durability.Parse(text)          "<percent>,<broken>" -> percent, broken; or nil
    Durability.Of(rows)             { { current, max } } per slot -> percent, broken; or nil
    Durability.Own()                the same for what you wear
    Durability.Lib()                LibDurability when it is loaded: it answers by itself
    Durability.Send(prefix, text, channel)   one raw message; false when the client refused
    Durability.Register()           takes the prefixes in; once is enough
    Durability.Answer(prefix, text, channel) answers a request; true when it was one
]]

ns.Durability = ns.Durability or {}
local Durability = ns.Durability

local Restrict = LibStub("LibICRestrict-1.0")

-- LibDurability's prefix ("Durability", in the copy installed on the maintainer's machine),
-- then the one the Anniversary addon used. Answers are read on both; requests go on the first.
Durability.PREFIXES = { "Durability", "LibDRBLT" }
Durability.ANSWER_QUIET = 4     -- seconds between our answers, as LibDurability itself

local answeredAt = {}           -- [channel] = when we last answered there

--------------------------------------------------------------------------------
-- Pure
--------------------------------------------------------------------------------

-- LibDurability's answer, "<percent>,<broken>". Returns percent (0 to 100), broken; or nil.
function Durability.Parse(text)
    if type(text) ~= "string" then return nil end
    local percent, broken = text:match("^(%d+),(%d+)$")
    percent, broken = tonumber(percent), tonumber(broken)
    if not percent or not broken then return nil end
    return math.min(percent, 100), broken
end

-- rows: { { current, max }, ... } for each worn slot (nil rows skipped). Returns the
-- whole set's percent and how many items are broken, as LibDurability counts them; nil
-- when nothing worn has durability.
function Durability.Of(rows)
    local cur, max, broken = 0, 0, 0
    for _, row in pairs(rows or {}) do
        local c, m = row[1], row[2]
        if type(c) == "number" and type(m) == "number" and m > 0 then
            cur, max = cur + c, max + m
            if c == 0 then broken = broken + 1 end
        end
    end
    if max == 0 then return nil end
    return cur / max * 100, broken
end

--------------------------------------------------------------------------------
-- The client
--------------------------------------------------------------------------------

function Durability.Own()
    if type(GetInventoryItemDurability) ~= "function" then return nil end
    local rows = {}
    for slot = 1, 18 do
        local ok, current, max = pcall(GetInventoryItemDurability, slot)
        if ok then rows[slot] = { Restrict.Readable(current), Restrict.Readable(max) } end
    end
    return Durability.Of(rows)
end

function Durability.Lib()
    if type(LibStub) ~= "table" or type(LibStub.GetLibrary) ~= "function" then return nil end
    local ok, lib = pcall(LibStub.GetLibrary, LibStub, "LibDurability", true)
    if ok and type(lib) == "table" and type(lib.RequestDurability) == "function" then return lib end
    return nil
end

function Durability.Send(prefix, text, channel)
    local api = type(C_ChatInfo) == "table" and C_ChatInfo.SendAddonMessage
    if type(api) ~= "function" then return false end
    return (pcall(api, prefix, text, channel))
end

function Durability.Register()
    if type(C_ChatInfo) ~= "table" or type(C_ChatInfo.RegisterAddonMessagePrefix) ~= "function" then return end
    for _, p in ipairs(Durability.PREFIXES) do pcall(C_ChatInfo.RegisterAddonMessagePrefix, p) end
end

-- Whether this prefix (already made readable) is one of ours.
function Durability.IsPrefix(prefix)
    for _, p in ipairs(Durability.PREFIXES) do
        if prefix == p then return true end
    end
    return false
end

-- prefix, text and channel as Restrict.Readable gave them.
function Durability.Answer(prefix, text, channel)
    if text ~= "R" or not Durability.IsPrefix(prefix) then return false end
    -- With LibDurability loaded it answers for us; answering too would double every row.
    if type(channel) ~= "string" or Durability.Lib() then return true end
    local ok, now = pcall(GetTime)
    now = ok and Restrict.Readable(now) or nil
    if type(now) ~= "number" then now = 0 end
    local last = answeredAt[channel]
    if last and now - last < Durability.ANSWER_QUIET then return true end
    answeredAt[channel] = now
    local percent, broken = Durability.Own()
    if percent then Durability.Send(prefix, string.format("%d,%d", math.floor(percent), broken), channel) end
    return true
end

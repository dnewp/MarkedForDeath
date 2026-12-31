local addonName, ns = ...

--[[
CooldownWatch: feeds Cooldowns.lua from the client, and swaps cooldowns with the other
Marked For Death and Helper users in the group. The one pure function here has its cases in
Tests_Cooldowns.lua; everything else starts from the ready hook, which returns early on
IC_HEADLESS.

    CooldownWatch.UnitKind(unit)    "player", "raid", "party" or nil: whose cast to read
    CooldownWatch.Book()            the Cooldowns book, or nil before login
    CooldownWatch.Group()           the group's snapshot, `dead` kept current while Look runs
    CooldownWatch.Look()            reads who is dead now; the window calls it on its tick
    CooldownWatch.Downed()          { [guid] = when they died }
    CooldownWatch.InFight()         whether a boss fight is on
    CooldownWatch.Resume()          the addon was turned back on
    CooldownWatch.Helpers()         { [guid] = { version, at } }: who runs only the helper
    CooldownWatch.Status()          lines for /mfd cd status

Only the player's own spell ids are plain in combat, so another player's cast is taken when
its id can be read and otherwise only counted (`seen`), which is what will show from a real
raid where the client hides them. Every value from the client is checked for a secret before
it is compared, and nothing secret is ever kept.

What travels, on its own LibICComm prefix so it never waits behind rules or loot:

    cd  { s = Cooldowns.Pack }   my cooldowns, all of them, tracked here or not
    cq  {}                       "send me yours", on joining a group and on login
    hi  { v }                    from Marked For Death Helper only: its version. The full addon
                                 says hello on Comms' prefix, where a hello is a vote for Raid Lead

Addon messages are shut in a boss fight. Nothing is queued then (the times would be stale):
the state is packed afresh and sent once they open.
]]

ns.CooldownWatch = ns.CooldownWatch or {}
local Watch = ns.CooldownWatch
local Cooldowns = ns.Cooldowns

local Restrict = LibStub("LibICRestrict-1.0")
local Group = LibStub("LibICGroup-1.0")

local KEY = "cooldownwatch"
local PREFIX = "MFDCooldowns"       -- LibICComm prefix, 16 characters at most
local ROSTER_SETTLE = 1             -- seconds a burst of roster events waits before one read
local SEND_SETTLE = 2               -- seconds a burst of changes waits before one message
local SEND_JITTER = 3               -- seconds, at random, so a raid does not answer at once
local ANSWER_QUIET = 20             -- seconds between two answers to "send me yours"
local READ_AFTER = 0.5              -- seconds after a cast the client has its cooldown
local STONE_EVERY = 10              -- seconds between two looks at the group's Soulstones
local REAL_SHARE = 0.15             -- of a spell's cooldown: anything shorter is the global one or a lockout
local MAX_VERSION = 16              -- characters
local MESSAGE_TTL = 10              -- seconds a message may wait: its times age meanwhile

local book, comm
local group = { kind = "solo", members = {}, byGuid = {} }
local lives = { downed = {}, ghosts = {} }      -- Cooldowns.Life keeps it
local fight = false
local fightAt                                   -- when it began, time()
local combat = false                            -- LibICRestrict's answer, kept by OnChange
local wantAsk = false                           -- "send me yours" still has to go out
local rosterSoon, sendSoon = false, false
local lastSent, lastSentAt, answeredAt = nil, 0, 0
local stonesAt = 0
local stoneName
local helpers = {}

-- "raid7" and "party2" are members; "raid7target", "raidpet7" and nameplates are not.
function Watch.UnitKind(unit)
    if type(unit) ~= "string" then return nil end
    if unit == "player" then return "player" end
    if unit:find("^raid%d+$") then return "raid" end
    if unit:find("^party%d$") then return "party" end
    return nil
end

local function Answer(ok, ...)
    if not ok then return nil end
    return ...
end

-- fn(...) under pcall, the first return made plain (nil when secret or missing).
local function Ask(fn, ...)
    if type(fn) ~= "function" then return nil end
    return Restrict.Readable((Answer(pcall(fn, ...))))
end

local function Saved()
    return ns.cdb.cooldowns
end

local function Changed()
    if ns.UICooldowns and ns.UICooldowns.Refresh then ns.UICooldowns.Refresh() end
end

local function Off()
    return ns.db.settings.enabled == false
end

--------------------------------------------------------------------------------
-- Your own
--------------------------------------------------------------------------------

-- true or false, or nil when the client would not say.
local function Knows(spell)
    local answered
    local known = type(C_SpellBook) == "table" and C_SpellBook.IsSpellKnown or nil
    for _, id in ipairs(spell.ids) do
        local yes = Ask(known, id)
        if yes == true then return true, id end
        if yes == false then answered = false end
    end
    -- The stone's spell is the item's, never in a spellbook.
    if spell.item then return true, spell.ids[#spell.ids] end
    return answered, nil
end

-- { known, left, len } for Cooldowns.Own. The client hides the times in combat.
local function ReadOwn(spell)
    local known, id = Knows(spell)
    local reading = { known = known }
    if not id then return reading end
    local info = Ask(type(C_Spell) == "table" and C_Spell.GetSpellCooldown or nil, id)
    if type(info) ~= "table" then return reading end
    local start, length = Restrict.Readable(info.startTime), Restrict.Readable(info.duration)
    local now = Ask(GetTime)
    if type(start) ~= "number" or type(length) ~= "number" or type(now) ~= "number" then return reading end
    reading.left = length >= spell.cd * REAL_SHARE and math.max(0, start + length - now) or 0
    if reading.left > 0 then
        reading.len = length
        Saved().lengths[spell.key] = length
    end
    return reading
end

local function ReadMine()
    local me = group.me
    if not book or not me or not me.guid then return end
    for _, spell in ipairs(Cooldowns.ByClass[me.class or ""] or {}) do
        Cooldowns.Own(book, me.guid, spell.key, ReadOwn(spell), time())
    end
    Changed()
end

--------------------------------------------------------------------------------
-- Messages
--------------------------------------------------------------------------------

local function AskAll()
    if not wantAsk or not comm or Off() or group.kind == "solo" then return end
    -- One that waits and is dropped sets wantAsk again (onDrop).
    if comm:Send({ t = "cq" }).action ~= "refuse" then wantAsk = false end
end

local function Send(force)
    local me = group.me
    if not comm or Off() or group.kind == "solo" or not me then return end
    local now = time()
    local pack = Cooldowns.Pack(book, me.guid, me.class, now)
    if not pack then return end
    if not force and Cooldowns.Same(lastSent, pack, now - lastSentAt) then return end
    if comm:Send({ t = "cd", s = pack }).action ~= "refuse" then
        lastSent, lastSentAt = pack, now
    end
end

-- ns.HELPER is set by the helper's Core.lua, nowhere else.
local oweHi = false
local function SayHi()
    if not ns.HELPER or not oweHi or not comm or Off() or group.kind == "solo" then return end
    -- One that waits and is dropped is owed again (onDrop).
    if comm:Send({ t = "hi", v = ns.VERSION }).action ~= "refuse" then oweHi = false end
end

local forced = false
local function SendSoon(force)
    forced = forced or force == true
    if sendSoon then return end
    sendSoon = true
    C_Timer.After(SEND_SETTLE + math.random() * SEND_JITTER, function()
        sendSoon = false
        ReadMine()
        -- Shut for a boss fight: what is owed stays owed, and OnChange comes back here.
        if Restrict.ChatLocked() then return end
        local all = forced
        forced = false
        AskAll()
        if all then oweHi = true end
        SayHi()
        Send(all)
    end)
end

-- The sender's name has to match the guid the message names: nobody speaks for another.
local function OnState(msg, from, channel)
    local member, ok, why
    member, why = ns.RaidStats.FromGroup(group, from, channel, msg.f)
    if not member then
        ns.Debug("cooldowns refused: " .. tostring(why))
        return
    end
    ok, why = Cooldowns.Take(book, member.guid, member.class, msg.s, time())
    if not ok then
        ns.Debug("cooldowns from " .. tostring(member.name) .. " refused: " .. tostring(why))
        return
    end
    Changed()
end

local function OnHi(msg, from, channel)
    local member = ns.RaidStats.FromGroup(group, from, channel, msg.f)
    if not member or type(msg.v) ~= "string" or #msg.v > MAX_VERSION then return end
    helpers[member.guid] = { version = msg.v, at = time() }
    if ns.Comms and ns.Comms.HelperHeard then ns.Comms.HelperHeard(member.guid) end
end

local function OnAsk(msg)
    if type(msg.f) ~= "string" or not group.byGuid[msg.f] then return end
    -- answeredAt is ahead of now while an answer is already waiting its turn.
    local now = time()
    if answeredAt > now then return end
    local wait = math.max(0, answeredAt + ANSWER_QUIET - now)
    answeredAt = now + wait
    if wait == 0 then SendSoon(true) else C_Timer.After(wait, function() SendSoon(true) end) end
end

--------------------------------------------------------------------------------
-- The group
--------------------------------------------------------------------------------

-- In combat the last roster stands, with each unit token pointed at whoever holds it now.
local function ReadGroup()
    if Restrict.InCombat() and group.kind ~= "solo" then
        local found, any = {}, false
        for _, unit in ipairs(group.units or {}) do
            local m = group.byGuid[Ask(UnitGUID, unit) or ""]
            if m then found[m], any = unit, true end
        end
        -- Somebody who left holds no token: theirs is another player's now.
        if any then
            for _, m in ipairs(group.members) do m.unit = found[m] end
        end
        return
    end
    local ok, snapshot = pcall(Group.Now)
    if not ok or type(snapshot) ~= "table" then return end
    local was = group.kind
    group = snapshot
    group.units = {}
    for i, m in ipairs(group.members) do group.units[i] = m.unit end
    for guid in pairs(lives.downed) do
        if not group.byGuid[guid] then lives.downed[guid], lives.ghosts[guid] = nil, nil end
    end
    for guid in pairs(helpers) do
        if not group.byGuid[guid] then helpers[guid] = nil end
    end
    if was == "solo" and group.kind ~= "solo" then
        wantAsk = true
        SendSoon(true)
    end
end

local function ReadStones()
    local now = Ask(GetTime)
    if type(now) ~= "number" or fight or combat or now - stonesAt < STONE_EVERY then return end
    -- Restricted, the client answers "no buff" for everyone, which is not the same as none.
    if type(C_Secrets) == "table" and Ask(C_Secrets.ShouldAurasBeSecret) == true then return end
    stonesAt = now
    local read = type(C_UnitAuras) == "table" and C_UnitAuras.GetAuraDataBySpellName or nil
    if type(read) ~= "function" then return end
    for _, m in ipairs(group.members) do
        local ok, aura
        if m.unit then ok, aura = pcall(read, m.unit, stoneName, "HELPFUL") end
        if ok and m.guid and not Restrict.IsSecret(aura) then
            local ends = type(aura) == "table" and Restrict.Readable(aura.expirationTime) or nil
            if type(ends) == "number" and ends > now then
                local source = Restrict.Readable(aura.sourceUnit)
                local caster = type(source) == "string" and Ask(UnitGUID, source) or nil
                if caster and not group.byGuid[caster] then caster = nil end
                Cooldowns.Stone(book, m.guid, caster, time() + (ends - now), time())
            elseif aura == nil and not lives.downed[m.guid] and Ask(UnitIsDeadOrGhost, m.unit) == false
                and Ask(UnitIsVisible, m.unit) == true then
                -- Gone from someone alive and in sight; a corpse shows no buff but can still use it.
                book.stones[m.guid] = nil
            end
        end
    end
end

function Watch.Look()
    if not book then return end
    ReadStones()
    local now = time()
    for _, m in ipairs(group.members) do
        local dead = m.unit and Ask(UnitIsDeadOrGhost, m.unit)
        -- A hunter feigning death is not down, and nobody resurrects them when they stand up.
        local feigning
        if m.class == "HUNTER" and m.unit then feigning = Ask(UnitIsFeignDeath, m.unit) end
        if feigning == true then dead = false end
        if type(dead) == "boolean" and m.guid then
            m.dead = dead
            local ghost = dead and Ask(UnitIsGhost, m.unit) == true
            local back = Cooldowns.Life(lives, m.guid, { dead = dead, ghost = ghost, fightAt = fight and fightAt or nil }, now)
            if back and (m.class ~= "HUNTER" or feigning ~= nil) then
                local how = Cooldowns.Revived(book, m.guid, group.members, now)
                if how and ns.Log and ns.Log.Write then
                    ns.Log.Write("cooldown", tostring(m.name) .. " is back up in the fight: " .. how, "cooldowns")
                end
            end
        end
        local online = m.unit and Ask(UnitIsConnected, m.unit)
        if type(online) == "boolean" then m.online = online end
    end
    lives.lookedAt = now
end

--------------------------------------------------------------------------------
-- Casts
--------------------------------------------------------------------------------

-- Whether other players' casts could be read, by where: the answer a raid has to give.
local function Count(readable)
    local where = fight and "boss" or combat and "combat" or "calm"
    local seen = Saved().seen
    local key = where .. (readable and "Plain" or "Hidden")
    seen[key] = (tonumber(seen[key]) or 0) + 1
end

local function OnCast(_, unit, _, spellId)
    unit = Restrict.Readable(unit)
    local kind = Watch.UnitKind(unit)
    -- Your own are kept while the addon is off: a Soulstone used then can be read nowhere later.
    if not kind or (Off() and kind ~= "player") then return end
    -- In a raid your own subgroup is told twice, as raid and as party.
    if kind == "party" and group.kind == "raid" then return end
    spellId = Restrict.Readable(spellId)
    local me = group.me
    local guid = kind == "player" and me and me.guid or Ask(UnitGUID, unit)
    if not guid then return end
    if kind ~= "player" then
        if me and guid == me.guid then return end       -- told once already, as "player"
        Count(type(spellId) == "number")
    end
    if type(spellId) ~= "number" or not Cooldowns.BySpell[spellId] then return end
    local member = group.byGuid[guid]
    if not member then return end
    local spell = Cooldowns.BySpell[spellId]
    local length = kind == "player" and Saved().lengths[spell.key] or nil
    if not Cooldowns.Cast(book, guid, member.class, spellId, time(), length) then return end
    Changed()
    if kind == "player" then
        C_Timer.After(READ_AFTER, ReadMine)
        SendSoon()
    end
end

--------------------------------------------------------------------------------
-- Public, and the ready hook
--------------------------------------------------------------------------------

function Watch.Book() return book end
function Watch.Group() return group end
function Watch.Downed() return lives.downed end
function Watch.InFight() return fight end
function Watch.Helpers() return helpers end

-- The addon was turned back on: take stock, tell the group and ask it.
function Watch.Resume()
    if not book then return end
    ReadGroup()
    ReadMine()
    wantAsk = group.kind ~= "solo"
    SendSoon(true)
end

function Watch.Status()
    local seen = Saved().seen
    local function Line(label, key)
        local plain, hidden = tonumber(seen[key .. "Plain"]) or 0, tonumber(seen[key .. "Hidden"]) or 0
        return string.format("%s: %d read, %d hidden by the game.", label, plain, hidden)
    end
    local users = 0
    for guid in pairs(book and book.has or {}) do
        local m = group.byGuid[guid]
        if m and not m.isMe then users = users + 1 end
    end
    return {
        users .. " other player(s) here share cooldowns with you.",
        "Other players' casts seen so far on this character:",
        Line("  Out of combat", "calm"), Line("  In combat", "combat"), Line("  In boss fights", "boss"),
    }
end

ns.OnReady(KEY, function()
    if IC_HEADLESS then return end
    local saved = Saved()
    book = Cooldowns.NewBook(saved, time())
    saved.timers, saved.stones = book.timers, book.stones       -- kept current by being the same tables
    stoneName = Ask(type(C_Spell) == "table" and C_Spell.GetSpellName or nil, 20707) or "Soulstone Resurrection"
    comm = LibStub("LibICComm-1.0").New(PREFIX, { version = ns.VERSION, ttl = MESSAGE_TTL,
        onDrop = function(entry)
            if entry.msg.t == "cq" then
                wantAsk = true
            elseif entry.msg.t == "hi" then
                oweHi = true
            else
                lastSent = nil
            end
        end })
    comm:On("cd", OnState)
    comm:On("cq", OnAsk)
    comm:On("hi", OnHi)

    local function RosterSoon()
        if rosterSoon then return end
        rosterSoon = true
        C_Timer.After(ROSTER_SETTLE, function()
            rosterSoon = false
            ReadGroup()
            ReadMine()
            if ns.UICooldowns and ns.UICooldowns.Sync then ns.UICooldowns.Sync() end
        end)
    end
    local function FightOver()
        fight, fightAt = false, nil
        RosterSoon()
        SendSoon()
        Changed()
    end
    ns.Events.On("UNIT_SPELLCAST_SUCCEEDED", KEY, OnCast)
    ns.Events.On("GROUP_ROSTER_UPDATE", KEY, RosterSoon)
    ns.Events.On("PLAYER_ENTERING_WORLD", KEY, function()
        fight = Ask(IsEncounterInProgress) == true
        fightAt = fight and time() or nil
        RosterSoon()
    end)
    ns.Events.On("ENCOUNTER_START", KEY, function()
        fight, fightAt = true, time()
        Changed()
    end)
    ns.Events.On("ENCOUNTER_END", KEY, FightOver)
    ns.Events.On("PLAYER_REGEN_ENABLED", KEY, function()
        RosterSoon()
        SendSoon()
    end)
    combat = Restrict.InCombat() == true
    Restrict.OnChange(function(now, was)
        combat = now.combat == true
        if was and was.chat and not now.chat then SendSoon() end
        Changed()
    end)
    ReadGroup()
    ReadMine()
end)

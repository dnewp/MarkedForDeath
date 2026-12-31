local addonName, ns = ...

--[[
Cooldowns: who in the raid has which big cooldown, and when it is back. Pure: no client
call, ever; cases in Tests_Cooldowns.lua. CooldownWatch.lua feeds it from the client and
UI_Cooldowns.lua draws it.

What a client can know on Forever (Docs/client-reference.md, "Raid cooldowns"):
  * your own cooldowns: always;
  * another player's cast: only while its spell id is not hidden, so not in combat;
  * another Marked For Death user's cooldowns: they send them, whenever addon messages are
    open. The client shuts those for a boss fight, so a cooldown used in one arrives after it;
  * that a dead raider is alive again: always.
So a time is either known or estimated, and every row says which.

A book is what is known, keyed by guid. It is saved, so it holds plain values only and wall
clock seconds:

    book.timers[guid][key] = { ends, len, src, at }   src: "self", "report", "cast", "aura",
                                                      "guess" or "click"
    book.has[guid][key] = true or false               told by that player's own client
    book.stones[guid] = ends                          who carries a Soulstone, and until when
    book.maybe[guid][key] = when                      may have been used then, unseen

    Cooldowns.ByKey, Cooldowns.BySpell      the data, by key and by spell id
    Cooldowns.Tracked(saved, key)           whether the player tracks a spell
    Cooldowns.NewBook(saved, now)           a saved book, checked, with what is over dropped
    Cooldowns.Cast(book, guid, class, spellId, now, len)  a cast seen
    Cooldowns.Own(book, guid, key, reading, now)        the player's own client reading
    Cooldowns.Stone(book, holder, caster, ends, now)    a Soulstone buff seen
    Cooldowns.Pack(book, guid, class, now), Cooldowns.Take(book, guid, class, msg, now)
                                            one player's cooldowns as a message, and back
    Cooldowns.Same(a, b, elapsed)           whether a message would say nothing new
    Cooldowns.Revived(book, guid, members, now)         a dead raider alive again in a fight
    Cooldowns.Life(lives, guid, look, now)              whether to ask Revived about somebody
    Cooldowns.Click(book, guid, key, now), Cooldowns.Clear(book, guid, key)
    Cooldowns.Status(book, member, spell, now)
    Cooldowns.Rows(book, members, saved, now)           what the window lists
    Cooldowns.Callout(book, members, saved, now, downed)   the line under its title
    Cooldowns.Shows(saved, view)            whether the window is up
    Cooldowns.Clock(seconds, estimated)     "4:12", "~29m"
    Cooldowns.Parse(rest)                   what /mfd cd asks for
]]

ns.Cooldowns = ns.Cooldowns or {}
local Cooldowns = ns.Cooldowns

local REZ_WAIT = 75         -- seconds from a Rebirth cast to the dead player taking it
local ANKH_WAIT = 60        -- seconds a shaman may take over their own Ankh's button
local LOOK_GAP = 3          -- seconds without a look after which the next one only takes stock
local REPEAT = 5            -- seconds two sightings of one cast may be apart
local DRIFT = 5             -- seconds a sent time may be off before it is sent again
local LONGEST = 1.2         -- a reported length may be this much over ours, no more
local STONE_LEN = 1800      -- seconds the Soulstone buff lasts
local MAX_AGE = 7200        -- seconds a timer may still have to run, at the most, in a saved book

Cooldowns.SHOW = {
    { "lead", "When I lead or assist a raid" },
    { "group", "In every group" },
    { "off", "Never" },
}
Cooldowns.DEFAULT_SHOW = "lead"
Cooldowns.HINT = "In a fight only your own casts show. Click a bar when someone uses it."

Cooldowns.ByKey, Cooldowns.BySpell, Cooldowns.ByClass = {}, {}, {}
for order, spell in ipairs(Cooldowns.SPELLS) do
    spell.order = order
    Cooldowns.ByKey[spell.key] = spell
    for _, id in ipairs(spell.ids) do Cooldowns.BySpell[id] = spell end
    local list = Cooldowns.ByClass[spell.class] or {}
    list[#list + 1] = spell
    Cooldowns.ByClass[spell.class] = list
end

--------------------------------------------------------------------------------
-- The book
--------------------------------------------------------------------------------

-- saved: cdb.cooldowns. Only what the player changed is saved, so a default can move.
function Cooldowns.Tracked(saved, key)
    local spell = Cooldowns.ByKey[key]
    if not spell then return false end
    local track = type(saved) == "table" and saved.track or nil
    if type(track) == "table" and type(track[key]) == "boolean" then return track[key] end
    return spell.on == true
end

function Cooldowns.NewBook(saved, now)
    local book = { timers = {}, has = {}, stones = {}, maybe = {} }
    saved = type(saved) == "table" and saved or {}
    for guid, timers in pairs(type(saved.timers) == "table" and saved.timers or {}) do
        for key, t in pairs(type(timers) == "table" and timers or {}) do
            if Cooldowns.ByKey[key] and type(t) == "table" and type(t.ends) == "number" and type(t.len) == "number"
                and type(t.src) == "string" and t.ends > now and t.ends <= now + MAX_AGE then
                book.timers[guid] = book.timers[guid] or {}
                book.timers[guid][key] = { ends = t.ends, len = t.len, src = t.src, at = tonumber(t.at) or now }
            end
        end
    end
    for guid, ends in pairs(type(saved.stones) == "table" and saved.stones or {}) do
        if type(ends) == "number" and ends > now and ends <= now + MAX_AGE then book.stones[guid] = ends end
    end
    return book
end

local function Timer(book, guid, key)
    return book.timers[guid] and book.timers[guid][key] or nil
end

local function Set(book, guid, key, timer)
    book.timers[guid] = book.timers[guid] or {}
    book.timers[guid][key] = timer
    -- Whoever used it has it, whatever was thought before.
    if timer and book.has[guid] and book.has[guid][key] == false then book.has[guid][key] = true end
    if timer and book.maybe[guid] then book.maybe[guid][key] = nil end
end

local function Running(book, guid, key, now)
    local t = Timer(book, guid, key)
    return t ~= nil and t.ends > now
end

-- A cast by guid (class: its class token), its spell id readable. Returns the spell when it
-- is one of ours. len: how long theirs lasts, when known; else the untalented length, until that
-- player's client says better.
function Cooldowns.Cast(book, guid, class, spellId, now, len)
    local spell = Cooldowns.BySpell[spellId]
    if not spell or not guid or (class and class ~= spell.class) then return nil end
    local known = Timer(book, guid, spell.key)
    if known and now - (known.ends - known.len) < REPEAT and known.src ~= "guess" and known.src ~= "click" then
        return spell
    end
    Set(book, guid, spell.key, { ends = now + (len or spell.cd), len = len or spell.cd, src = "cast", at = now })
    return spell
end

--[[
What the player's own client says. reading: { known = bool or nil, left, len } with left 0
for ready, or left nil when the client hides it (a fight). len: how long theirs lasts, when
it has been read. Returns true when the book changed.
]]
function Cooldowns.Own(book, guid, key, reading, now)
    local spell = Cooldowns.ByKey[key]
    if not spell or not guid then return false end
    if type(reading.known) == "boolean" then
        book.has[guid] = book.has[guid] or {}
        book.has[guid][key] = reading.known
    end
    if type(reading.left) ~= "number" then return false end
    local t = Timer(book, guid, key)
    if reading.left > 0 then
        local ends = now + reading.left
        if t and t.src == "self" and math.abs(t.ends - ends) < 2 then return false end
        Set(book, guid, key, { ends = ends, len = reading.len or spell.cd, src = "self", at = now })
        return true
    end
    -- "Ready" for the Soulstone spell is not "ready" for the stone: the cast seen stands.
    if spell.item or not t then return false end
    Set(book, guid, key, nil)
    return true
end

-- A Soulstone on holder, put there by caster (nil when the client would not say), gone at
-- ends. The buff and the cooldown both run 30 minutes, so the buff dates the cast.
function Cooldowns.Stone(book, holder, caster, ends, now)
    if not holder or type(ends) ~= "number" or ends <= now then return end
    book.stones[holder] = ends
    if not caster then return end
    local spell = Cooldowns.ByKey.soulstone
    local ready = ends - STONE_LEN + spell.cd
    local t = Timer(book, caster, "soulstone")
    if ready > now and (not t or ready > t.ends + REPEAT) then
        Set(book, caster, "soulstone", { ends = ready, len = spell.cd, src = "aura", at = now })
    end
end

--------------------------------------------------------------------------------
-- Messages
--------------------------------------------------------------------------------

-- { [key] = 0 ready, or { seconds left, length } } for every spell of the class this player
-- has; one that is left out is one they do not have. nil for a class with none.
function Cooldowns.Pack(book, guid, class, now)
    local spells = Cooldowns.ByClass[class or ""]
    if not spells or not guid then return nil end
    local out = {}
    local has = book.has[guid] or {}
    for _, spell in ipairs(spells) do
        local owned = has[spell.key]
        if owned == nil then owned = not spell.talent or Running(book, guid, spell.key, now) end
        if owned then
            local t = Timer(book, guid, spell.key)
            if t and t.ends > now then
                out[spell.key] = { math.ceil(t.ends - now), math.ceil(t.len) }
            else
                out[spell.key] = 0
            end
        end
    end
    return out
end

local function Whole(v, lo, hi)
    return type(v) == "number" and v == math.floor(v) and v >= lo and v <= hi
end

-- What another player's client sent about that player. Everything is checked against our own
-- list, so a bad message can only be refused. Returns true, or false and why.
function Cooldowns.Take(book, guid, class, sent, now)
    local spells = Cooldowns.ByClass[class or ""]
    if not guid or not spells then return false, "that player's class has no tracked cooldown" end
    if type(sent) ~= "table" then return false, "no cooldowns in it" end
    for _, spell in ipairs(spells) do
        local v = sent[spell.key]
        if v ~= nil and v ~= 0 then
            local most = math.floor(spell.cd * LONGEST)
            if type(v) ~= "table" or not Whole(v[2], 1, most) or not Whole(v[1], 1, v[2]) then
                return false, "a bad time for " .. spell.name
            end
        end
    end
    book.has[guid] = {}
    book.maybe[guid] = nil
    for _, spell in ipairs(spells) do
        local v = sent[spell.key]
        book.has[guid][spell.key] = v ~= nil
        Set(book, guid, spell.key, type(v) == "table"
            and { ends = now + v[1], len = v[2], src = "report", at = now } or nil)
    end
    return true
end

-- Whether message b says what a, sent `elapsed` seconds before it, already told everyone.
function Cooldowns.Same(a, b, elapsed)
    if not a or not b then return a == b end
    for _, spell in ipairs(Cooldowns.SPELLS) do
        local x, y = a[spell.key], b[spell.key]
        if (x == nil) ~= (y == nil) then return false end
        if x ~= nil then
            local left = type(x) == "table" and math.max(0, x[1] - elapsed) or 0
            local left2 = type(y) == "table" and y[1] or 0
            if math.abs(left - left2) > DRIFT then return false end
        end
    end
    return true
end

--------------------------------------------------------------------------------
-- What a fight still shows
--------------------------------------------------------------------------------

--[[
Follows one member's life. lives = { downed = { [guid] = since }, ghosts = {}, lookedAt };
look = { dead, ghost, fightAt = when this boss fight began, or nil outside one }. Returns true
when they came back in a way worth working out: they died in this fight, were looked at all
along, and never released (a ghost runs back, nobody resurrects it).
]]
function Cooldowns.Life(lives, guid, look, now)
    local since = lives.downed[guid]
    if look.dead then
        if not since then lives.downed[guid] = now end
        if look.ghost then lives.ghosts[guid] = true end
        return false
    end
    if not since then return false end
    local ghost = lives.ghosts[guid]
    lives.downed[guid], lives.ghosts[guid] = nil, nil
    local watched = lives.lookedAt ~= nil and now - lives.lookedAt <= LOOK_GAP
    return look.fightAt ~= nil and since >= look.fightAt and watched and not ghost
end

-- A cast of key by guid, seen or clicked, that no revival has used up yet and that began at
-- most `wait` seconds ago. Uses it up.
local function TakeSeen(book, guid, key, wait, now)
    local t = Timer(book, guid, key)
    if not t or t.ends <= now or t.taken or now - (t.ends - t.len) > wait then return false end
    t.taken = true
    return true
end

-- Whether guid's own client said they do not have it.
local function Lacks(book, guid, key)
    return book.has[guid] ~= nil and book.has[guid][key] == false
end

--[[
guid was dead and is alive, in a boss fight. members: { guid, class, dead, online, isMe }.
What was seen comes before what is guessed: their own Ankh if it just started, a Soulstone
they carried, a Rebirth just seen or clicked, then an Ankh nobody saw, and last a Rebirth
nobody saw: with one druid it can be, that druid's is started as a guess; with several, each
is marked "maybe". Returns what it took it for: "stone", "ankh", "seen", "rebirth", "maybe",
or nil.
]]
function Cooldowns.Revived(book, guid, members, now)
    local class
    for _, m in ipairs(members) do
        if m.guid == guid then class = m.class end
    end
    if class == "SHAMAN" and TakeSeen(book, guid, "ankh", ANKH_WAIT, now) then return "ankh" end
    if book.stones[guid] and book.stones[guid] > now then
        book.stones[guid] = nil
        return "stone"
    end
    local able = {}
    for _, m in ipairs(members) do
        if m.class == "DRUID" and m.guid and m.guid ~= guid then
            if TakeSeen(book, m.guid, "rebirth", REZ_WAIT, now) then return "seen" end
            -- Your own cast would have been seen; a dead or offline druid casts nothing.
            if not Running(book, m.guid, "rebirth", now) and not m.isMe and m.dead ~= true
                and m.online ~= false and not Lacks(book, m.guid, "rebirth") then
                able[#able + 1] = m.guid
            end
        end
    end
    if class == "SHAMAN" and not Running(book, guid, "ankh", now) and not Lacks(book, guid, "ankh") then
        local cd = Cooldowns.ByKey.ankh.cd
        Set(book, guid, "ankh", { ends = now + cd, len = cd, src = "guess", at = now, taken = true })
        return "ankh"
    end
    local cd = Cooldowns.ByKey.rebirth.cd
    if #able == 1 then
        Set(book, able[1], "rebirth", { ends = now + cd, len = cd, src = "guess", at = now, taken = true })
        return "rebirth"
    elseif #able > 1 then
        for _, druid in ipairs(able) do
            book.maybe[druid] = book.maybe[druid] or {}
            book.maybe[druid].rebirth = now
        end
        return "maybe"
    end
    return nil
end

-- The player saw it used and clicked the bar.
function Cooldowns.Click(book, guid, key, now)
    local spell = Cooldowns.ByKey[key]
    if not spell or Running(book, guid, key, now) then return false end
    Set(book, guid, key, { ends = now + spell.cd, len = spell.cd, src = "click", at = now })
    return true
end

-- Back to ready: a wrong click, or a wrong guess.
function Cooldowns.Clear(book, guid, key)
    if book.maybe[guid] then book.maybe[guid][key] = nil end
    if not Timer(book, guid, key) then return false end
    Set(book, guid, key, nil)
    return true
end

--------------------------------------------------------------------------------
-- What the window shows
--------------------------------------------------------------------------------

--[[
Returns nil when this member is not known to have the spell, else
{ left, len, estimated, src, state }: state "cooling", "ready" (their client said so, or it is
you), "assumed" (nothing was seen, so it should be ready) or "maybe" (one of several druids
who could have cast an unseen Rebirth).
]]
function Cooldowns.Status(book, member, spell, now)
    if not member.guid or member.class ~= spell.class then return nil end
    local has = book.has[member.guid]
    local t = Timer(book, member.guid, spell.key)
    if has and has[spell.key] == false then return nil end
    if spell.talent and not t and not (has and has[spell.key]) then return nil end
    if t and t.ends > now then
        return { left = t.ends - now, len = t.len, src = t.src, state = "cooling",
            estimated = t.src == "guess" or t.src == "click" or (t.src == "cast" and not member.isMe) }
    end
    local maybe = book.maybe[member.guid] and book.maybe[member.guid][spell.key]
    if maybe and now - maybe < spell.cd then
        return { left = 0, len = spell.cd, state = "maybe", estimated = true }
    end
    local sure = member.isMe or has ~= nil
    return { left = 0, len = spell.cd, state = sure and "ready" or "assumed", estimated = not sure }
end

-- Whether a member could press anything: alive, and not known to be offline.
local function Up(m)
    return m.dead ~= true and m.online ~= false
end

--[[
The window's rows: a { heading = label } before each spell's bars, then
{ guid, key, name, class, isMe, dead, offline, left, len, estimated, src, state }, those who
can use it now first, then the soonest back. members: a LibICGroup snapshot's, with `dead`
kept current.
]]
function Cooldowns.Rows(book, members, saved, now)
    local rows = {}
    for _, spell in ipairs(Cooldowns.SPELLS) do
        if Cooldowns.Tracked(saved, spell.key) then
            local own = {}
            for _, m in ipairs(members or {}) do
                local s = Cooldowns.Status(book, m, spell, now)
                if s then
                    s.guid, s.key, s.name, s.class, s.isMe = m.guid, spell.key, m.name or "?", m.class, m.isMe
                    s.dead, s.offline = m.dead == true, m.online == false
                    s.rank = not Up(m) and 3 or s.state == "cooling" and 2 or s.state == "maybe" and 1 or 0
                    own[#own + 1] = s
                end
            end
            table.sort(own, function(a, b)
                if a.rank ~= b.rank then return a.rank < b.rank end
                if a.left ~= b.left then return a.left < b.left end
                if a.name ~= b.name then return a.name < b.name end
                return a.guid < b.guid
            end)
            if #own > 0 then rows[#rows + 1] = { heading = spell.label, key = spell.key } end
            for _, s in ipairs(own) do rows[#rows + 1] = s end
        end
    end
    return rows
end

-- Cuts rows to at most `most`, never ending on a heading. Returns the list and how many
-- bars were left out.
function Cooldowns.Fit(rows, most)
    if #rows <= most then return rows, 0 end
    local out, left = {}, 0
    for i, row in ipairs(rows) do
        if i <= most then out[i] = row elseif not row.heading then left = left + 1 end
    end
    if out[#out] and out[#out].heading then out[#out] = nil end
    return out, left
end

local WEIGHT = { TANK = 3, HEALER = 2 }

--[[
downed: { [guid] = when they died }. The one line worth saying in a fight: who is down, and
who can battle res them. Tanks first, then healers, then the latest. Returns text and a
colour role, or nil when nobody is down or Rebirth is not tracked.
]]
function Cooldowns.Callout(book, members, saved, now, downed)
    if not Cooldowns.Tracked(saved, "rebirth") then return nil end
    local worst, worstWeight, others = nil, nil, 0
    for _, m in ipairs(members or {}) do
        if m.dead == true and m.guid and downed[m.guid] then
            others = others + 1
            local weight = m.mainTank and 3 or WEIGHT[m.role] or 1
            if not worst or weight > worstWeight
                or (weight == worstWeight and downed[m.guid] > downed[worst.guid]) then
                worst, worstWeight = m, weight
            end
        end
    end
    if not worst then return nil end
    local who = (worst.name or "Someone") .. " is down" .. (others > 1 and " (+" .. (others - 1) .. ")" or "") .. ": "
    if book.stones[worst.guid] and book.stones[worst.guid] > now then return who .. "has a Soulstone", "good" end
    local best, soonest
    for _, m in ipairs(members) do
        local s = Up(m) and Cooldowns.Status(book, m, Cooldowns.ByKey.rebirth, now) or nil
        if s and s.state == "cooling" then
            if not soonest or s.left < soonest then soonest = s.left end
        elseif s then
            local score = s.state == "ready" and 3 or s.state == "assumed" and 2 or 1
            if not best or score > best.score or (score == best.score and (m.name or "") < best.name) then
                best = { name = m.name or "?", score = score }
            end
        end
    end
    if best then return who .. best.name .. (best.score == 1 and " may have a res" or ", battle res!"), "warn" end
    if soonest then return who .. "no res for " .. Cooldowns.Clock(soonest), "bad" end
    return who .. "no battle res", "bad"
end

-- view = { kind = "solo" | "party" | "raid", rank = "leader" | "assist" | "member" }
function Cooldowns.Shows(saved, view)
    local show = type(saved) == "table" and saved.show or Cooldowns.DEFAULT_SHOW
    if show == "off" then return false end
    if view.kind ~= "raid" and view.kind ~= "party" then return false end
    if show == "group" then return true end
    return view.kind == "raid" and (view.rank == "leader" or view.rank == "assist")
end

function Cooldowns.Clock(seconds, estimated)
    local s = math.max(0, math.ceil(seconds or 0))
    local mark = estimated and "~" or ""
    if s >= 600 then return mark .. math.ceil(s / 60) .. "m" end
    return string.format("%s%d:%02d", mark, math.floor(s / 60), s % 60)
end

-- What a bar says on its right, and its colour role.
function Cooldowns.RowText(row)
    if row.offline then return "offline", "textDisabled" end
    if row.dead then return row.state == "cooling" and Cooldowns.Clock(row.left, row.estimated) or "dead", "bad" end
    if row.state == "cooling" then return Cooldowns.Clock(row.left, row.estimated), "text" end
    if row.state == "maybe" then return "Used?", "warn" end
    return row.state == "ready" and "Ready" or "Ready?", "good"
end

local HOW = {
    self = "Read from your own client.",
    report = "Sent by their Marked For Death.",
    cast = "Their cast was seen. A talent may bring it back sooner.",
    aura = "Worked out from the Soulstone buff.",
    guess = "A guess: someone came back to life in the fight and this fits.",
    click = "Started by your click.",
}

-- Why a bar says what it says, for its tooltip.
function Cooldowns.Why(row)
    if row.state == "cooling" then return HOW[row.src] or "" end
    if row.state == "maybe" then return "Someone was battle resurrected, and this is one of the druids who could have done it." end
    if row.state == "ready" then
        return row.isMe and HOW.self or "Their Marked For Death said so when it could last send, which is never during a boss fight."
    end
    return "No use was seen. They do not run Marked For Death, so a cast in combat would have been missed."
end

local WORDS = { show = "show", on = "show", hide = "hide", off = "hide", lock = "lock", unlock = "unlock",
    reset = "reset", test = "test", status = "status" }

-- { action, }: show, hide, lock, unlock, reset, test, status, toggle (nothing typed), or refuse.
function Cooldowns.Parse(rest)
    local word = (rest or ""):lower():match("^%s*(%S*)")
    if word == "" then return "toggle" end
    return WORDS[word] or "refuse"
end

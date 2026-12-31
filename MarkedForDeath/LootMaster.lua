local addonName, ns = ...

--[[
LootMaster: the master looter, for rolls (the Gargul replacement) and the loot council (the
EllesmereUI replacement), and the raider's side of both. Design:
Docs/forever/specs/2026-11-10-mfd-loot-design.md, goals 3 to 6.

The top half is pure (no client call, ever; Tests_LootMaster.lua runs it headless). The
bottom half is the frame module. It calls the client only from functions started by the
ns.OnReady hook, which returns early on IC_HEADLESS, and every public function answers
safely before that has run.

What travels, on its own LibICComm prefix (Comms.lua's rule traffic never waits behind loot):

    lr  roll start   { s, i, sec, only? }   session id, item id, seconds, tied names on a reroll
    lx  roll end     { s }
    lw  award        { s, i, w, how }       winner's name; "roll" | "council" | "lockbox" | ...
    lu  undo         { s, i }               the looter took an award back (a misclick); looter only
    cs  council      { s, items, sec, c }   item ids, seconds, the council's names
    ca  answer       { s, i, a, n, e }      BIS | MS | OS | Pass, a note, the equipped item id
    cv  vote         { s, i, c }            the candidate's name

What the probe confirmed (MFDProbe 0.4.1, report 40, 2026-11-13, a party out of combat;
Docs/client-reference.md "Loot calls on forever"): the loot window calls, RandomRoll and the
RANDOM_ROLL_RESULT line, InitiateTrade, ClickTradeButton, GetTradePlayerItemLink,
C_Container.PickupContainerItem and GetContainerItemLink, C_Item.GetItemInfo,
GetInventoryItemLink, addon messages in a party, and GetLootMethod's answer (2 is master
loot). Report 41 (the same day, standing together, master loot on the player): GiveMasterLoot
hands an item over (LOOT_SLOT_CLEARED fires, then "<name> receives loot"), and
PickupContainerItem then ClickTradeButton(1) places it in a trade. Both are still checked a
moment later; a failed check sends the item to the trade queue with the client's reason, or
tells the looter to drag it in. The game lets only the raid leader be master looter. NOT yet seen: trading a soulbound raid drop inside its two-hour window, so a bound
item is read from its bag tooltip first (LootMaster.BindState), refused when it can no
longer be traded, and the trade's failure is reported, never assumed. MFD never accepts a
trade.

Public (driver):

    LootMaster.Items()               the looter's item list, in order
    LootMaster.Selected()            the item shown, or nil
    LootMaster.Select(key)
    LootMaster.AddLink(link)         adds an item from a link (bags, chat); true or false, why
    LootMaster.SetMode(key, mode)    "roll" | "council", before the item starts
    LootMaster.StartRoll(key)        true or false, why; waits out an encounter restriction
    LootMaster.RerollTies(key)
    LootMaster.StartCouncil()        every waiting council item in one session
    LootMaster.Award(key, name, how) gives the item (loot window, else the trade queue)
    LootMaster.Lockbox(key)          public RandomRoll(1, N); the result picks the member
    LootMaster.ToEnchanter(key)
    LootMaster.Undo(key)             takes an award back: history row marked undone (never deleted),
                                     prio cross-off and trade queue entry dropped, item open again
    LootMaster.Remove(key)
    LootMaster.Rows(key)             roll rows or council rows for the item
    LootMaster.Members()             { { name, guid, class, group, index, unit } } in raid order
    LootMaster.Queue()               the trade queue
    LootMaster.Trade(id)             opens the trade for a queue entry
    LootMaster.Drop(id)              takes an entry off the queue
    LootMaster.IsLooter()            whether this client may give loot out now, and why not
    LootMaster.Council()             the council session this client sees, or nil
    LootMaster.IsCouncil()           whether this client is on that council
    LootMaster.Answer(itemId, answer, note)
    LootMaster.Vote(itemId, candidate)
    LootMaster.CardRows(itemId)      the loot card's rows, sorted, and its footer facts
    LootMaster.Roll(kind)            the popup's BIS / MS / OS: a real /roll
    LootMaster.Incoming()            the roll this client is asked about: { s, itemId, closes, only }
    LootMaster.Listen(key, fn)       fn(kind): "items", "rolls", "queue", "council", "incoming"
]]

ns.LootMaster = ns.LootMaster or {}
local LootMaster = ns.LootMaster
local Name = LibStub("LibICName-1.0")

LootMaster.PREFIX = "MFDLoot"
LootMaster.ROLL_MIN, LootMaster.ROLL_MAX, LootMaster.ROLL_DEFAULT = 5, 120, 20
LootMaster.COUNCIL_MIN, LootMaster.COUNCIL_MAX, LootMaster.COUNCIL_DEFAULT = 10, 300, 60
LootMaster.MAX_ITEMS = 8           -- items in one council session (the popup shows them all)
LootMaster.MAX_TEXT = 48           -- bytes in a name, a session id or a note
LootMaster.GIVE_CHECK = 2          -- seconds before checking a GiveMasterLoot took
LootMaster.GIVE_RECHECK = 3        -- seconds more when it neither went nor was refused
LootMaster.TRADE_SLOTS = 6         -- items one trade carries
LootMaster.PLACE_GAP = 0.3         -- seconds between two items put into a trade
LootMaster.PLACE_CHECK = 1         -- seconds before checking the trade holds what was put in
LootMaster.CLOSE_CHECK = 0.5       -- seconds after a trade closes before counting the bags
LootMaster.TRADE_WAIT = 10         -- seconds a trade we asked for may take to open
LootMaster.KILL_WINDOW = 300       -- seconds after a kill a loot window counts as that boss's
LootMaster.MIN_QUALITY = 2         -- uncommon and up are recorded as drops
LootMaster.ROLL_MAX_BY_KIND = { BIS = 100, MS = 99, OS = 98 }
LootMaster.HOW = { roll = true, council = true, lockbox = true, enchanter = true, direct = true }
LootMaster.ANSWERS = { BIS = true, MS = true, OS = true, Pass = true }

-- Equipment slots by the loot data's slot names, for the "wearing now" column.
LootMaster.EQUIP_SLOTS = {
    head = { 1 }, neck = { 2 }, shoulder = { 3 }, back = { 15 }, chest = { 5 }, wrist = { 9 },
    hands = { 10 }, waist = { 6 }, legs = { 7 }, feet = { 8 }, finger = { 11, 12 }, trinket = { 13, 14 },
    ["1h"] = { 16, 17 }, mainhand = { 16 }, ["2h"] = { 16 }, offhand = { 17 }, shield = { 17 },
    holdable = { 17 }, ranged = { 18 }, thrown = { 18 }, relic = { 18 },
}

local format = string.format

--------------------------------------------------------------------------------
-- Pure: links, names and numbers
--------------------------------------------------------------------------------

-- The item id in a link, whatever colour prefix it carries (Forever writes "|cnIQ3:").
function LootMaster.ItemId(link)
    if type(link) ~= "string" then return nil end
    return tonumber(link:match("|Hitem:(%d+)"))
end

-- The name between the brackets of a link, or nil.
function LootMaster.LinkName(link)
    if type(link) ~= "string" then return nil end
    local name = link:match("|h%[(.-)%]|h")
    if name and name ~= "" then return name end
    return nil
end

-- A whole number held to lo..hi, else the default.
function LootMaster.Clamp(v, lo, hi, default)
    v = tonumber(v)
    if not v or v ~= v or v == math.huge then return default end
    v = math.floor(v + 0.5)
    if v < lo then return lo end
    if v > hi then return hi end
    return v
end

-- A short text from another client: 1 to MAX_TEXT bytes, no escape (|) and no line break.
function LootMaster.Text(v, allowEmpty)
    if type(v) ~= "string" then return nil end
    if v == "" then return allowEmpty and "" or nil end
    if #v > LootMaster.MAX_TEXT or v:find("[|\r\n]") then return nil end
    return v
end

local function PositiveId(v)
    v = tonumber(v)
    if not v or v < 1 or v ~= math.floor(v) or v > 2147483647 then return nil end
    return v
end

-- One key for every spelling of a player (LibICName): "Sam-Oak", "Sam Oak" and a realm
-- suffix match; two players who share a first name stay apart.
function LootMaster.NameKey(name)
    return Name.Key(name)
end

-- The index of the loot candidate a name means: the same key, else the same first name when
-- one side is a single word and only one candidate has it. list may have holes.
function LootMaster.CandidateIndex(list, name)
    local key = LootMaster.NameKey(name)
    if not key then return nil end
    for i = 1, 40 do
        local c = list[i]
        if type(c) == "string" and LootMaster.NameKey(c) == key then return i end
    end
    local first, found, count = Name.First(name), nil, 0
    for i = 1, 40 do
        local c = list[i]
        local ck = type(c) == "string" and LootMaster.NameKey(c) or nil
        if ck and Name.First(c) == first and (not key:find(" ", 1, true) or not ck:find(" ", 1, true)) then
            count = count + 1
            found = found or i
        end
    end
    if count == 1 then return found end
    return nil
end

-- What to do with a won item given the loot window's candidate list (holes allowed):
-- give it (the winner's index), refuse (the list exists and the winner is not on it, so
-- nothing is recorded), or trade (no list to judge by: loot it and trade later).
function LootMaster.GivePlan(candidates, name)
    local any = false
    for i = 1, 40 do
        if type((candidates or {})[i]) == "string" then any = true; break end
    end
    if not any then return { action = "trade" } end
    local index = LootMaster.CandidateIndex(candidates, name)
    if index then return { action = "give", index = index } end
    return { action = "refuse", why = tostring(name) .. " is not on the loot window's list (offline or out of range)" }
end

-- The slot an item is in now: its remembered slot if the link is still there, else the
-- first slot holding that link, else nil (someone took it). links is slot -> link.
function LootMaster.SlotOf(links, slot, link)
    if type(link) ~= "string" or type(links) ~= "table" then return nil end
    if slot and links[slot] == link then return slot end
    for i = 1, 100 do
        if links[i] == link then return i end
    end
    return nil
end

-- Whether a trade's partner is the player the entry was awarded to: the same LibICName key, or
-- a bare first name that exactly one member holds and that member is the entry's. A first
-- name two members share says nothing, so it never matches.
function LootMaster.TradeMatches(entry, partner, members)
    if type(entry) ~= "table" or type(partner) ~= "string" then return false end
    local want, got = LootMaster.NameKey(entry.to), LootMaster.NameKey(partner)
    if not (want and got) then return false end
    if want == got then return true end
    if got:find(" ", 1, true) then return false end
    local held, mine = 0, false
    for _, m in ipairs(members or {}) do
        local mk = LootMaster.NameKey(m.name)
        if mk and Name.First(m.name) == got then
            held = held + 1
            mine = mk == want
        end
    end
    return held == 1 and mine
end

-- The member a name means: full name first, then the name without a realm.
function LootMaster.FindMember(members, name)
    local key = LootMaster.NameKey(name)
    if not key then return nil end
    for _, m in ipairs(members or {}) do
        if m.name == name then return m end
    end
    for _, m in ipairs(members or {}) do
        if LootMaster.NameKey(m.name) == key then return m end
    end
    -- A bare first name, or a member listed by first name, lands on the one player with it.
    -- A surnamed name can match a surname-less member with the same first name: accepted.
    local first, found, count = Name.First(name), nil, 0
    for _, m in ipairs(members or {}) do
        local mk = LootMaster.NameKey(m.name)
        if mk and Name.First(m.name) == first and (not key:find(" ", 1, true) or not mk:find(" ", 1, true)) then
            count = count + 1
            found = found or m
        end
    end
    if count == 1 then return found end
    return nil
end

--[[
GetLootMethod's three answers: method, party index, raid index. The probe saw (3, nil, nil)
before and (2, 0, nil) after setting master loot on the player in a party: 2 is master
loot, and a party index of 0 is the player. In a raid the third is the looter's raid
index. masterValue is Enum.LootMethod.Masterlooter when the client has it.
Returns { master = bool, isMe = bool | nil, raidIndex }.
]]
function LootMaster.LootMethod(method, partyIndex, raidIndex, masterValue, myRaidIndex)
    local master = method ~= nil and method == (masterValue or 2)
    if not master then return { master = false } end
    local isMe
    if raidIndex ~= nil and myRaidIndex ~= nil then
        isMe = raidIndex == myRaidIndex
    elseif partyIndex ~= nil then
        isMe = partyIndex == 0
    end
    return { master = true, isMe = isMe, raidIndex = raidIndex, partyIndex = partyIndex }
end

--[[
May this client give loot out? state = { grouped, master = LootMethod's answer, leader }.
Master loot on someone else: no. Master loot on me: yes. No master loot: the group leader
may still run rolls and hand over by trade, as EllesmereUI does. Alone: yes, for practice.
]]
function LootMaster.MayLoot(state)
    state = state or {}
    if not state.grouped then return true end
    local m = state.master or {}
    if m.master then
        if m.isMe == false then return false, "someone else is the master looter" end
        return true
    end
    if state.leader then return true end
    return false, "only the master looter or the group leader gives loot out"
end

-- The member a loot method names: by raid index in a raid, by party index in a party.
local function ByMethod(members, method)
    for _, m in ipairs(members or {}) do
        if method.raidIndex ~= nil then
            if m.index == method.raidIndex then return m.name end
        elseif method.partyIndex ~= nil and method.partyIndex > 0 then
            if m.unit == "party" .. method.partyIndex then return m.name end
        end
    end
    return nil
end

local function LeaderOf(members)
    for _, m in ipairs(members or {}) do
        if m.leader then return m.name end
    end
    return nil
end

--[[
Who may start a roll or a council, or award, in this group: the master looter (me when
the method says so), else the group leader. members carry leader = true for the leader.
nil when it cannot be told.
]]
function LootMaster.GroupLooter(members, method, me)
    method = method or {}
    if method.unknown then return nil end
    if method.master then
        if method.isMe then return me end
        return ByMethod(members, method)
    end
    return LeaderOf(members)
end

--[[
May a loot message from `from` be taken? "ok": the sender is the group's looter. "no": the
looter is known and it is not the sender, or the looter cannot be told and the sender is not
in the group. "unknown": the looter cannot be told (an unreadable loot method, no leader
read) and the sender is a group member, or the roster is only the self fallback row.
]]
function LootMaster.Admit(members, method, me, from)
    local looter = LootMaster.GroupLooter(members, method, me)
    if looter then
        return LootMaster.FromLooter(members, from, looter) and "ok" or "no"
    end
    if #(members or {}) <= 1 or LootMaster.FindMember(members, from) then return "unknown" end
    return "no"
end

local GROUP_CHANNEL = { RAID = true, PARTY = true, INSTANCE_CHAT = true }

-- Whether a loot message of this kind on this channel is acted on: the group channels only.
-- A whisper or a guild message with our prefix could be sent by anyone, and to a solo
-- client the looter cannot be told, so it would pass Admit as "unknown".
function LootMaster.Accept(kind, channel)
    return GROUP_CHANNEL[channel] == true
end

-- Is `from` (the sender's name, as LibICComm gives it) the group's looter? The sender is
-- matched to a member as the rest of loot does (FindMember), else by its own name.
function LootMaster.FromLooter(members, from, looter)
    local key = LootMaster.NameKey(looter)
    if not key then return false end
    local m = LootMaster.FindMember(members, from)
    return LootMaster.NameKey(m and m.name or from) == key
end

--------------------------------------------------------------------------------
-- Pure: chat lines (short and plain; links pass through as the client gave them)
--------------------------------------------------------------------------------

function LootMaster.RollLine(link, seconds, only)
    if only and #only > 0 then
        return format("Reroll %s: %s. Same ranges. %d seconds.", link, table.concat(only, ", "), seconds)
    end
    return format("Roll %s: BIS /roll 100, MS /roll 99, OS /roll 98. %d seconds.", link, seconds)
end

-- The countdown: { { after, text } } for 5..1 that fit inside the window.
function LootMaster.Countdown(seconds)
    local out = {}
    for n = 5, 1, -1 do
        if seconds - n > 0 then out[#out + 1] = { after = seconds - n, text = tostring(n) } end
    end
    return out
end

-- detail: { type, value } for a roll; { answer, votes } for council; { roll, of } for a lockbox.
function LootMaster.AwardLine(link, name, how, detail)
    detail = detail or {}
    if how == "roll" and detail.type then
        return format("%s to %s (%s %d)", link, name, detail.type, detail.value or 0)
    end
    if how == "council" then
        return format("%s to %s (council%s)", link, name, detail.votes and format(", %d votes", detail.votes) or "")
    end
    if how == "lockbox" then
        return format("Lockbox %s: rolled %d of %d, goes to %s", link, detail.roll or 0, detail.of or 0, name)
    end
    if how == "enchanter" then return format("%s to %s (enchanter)", link, name) end
    return format("%s to %s", link, name)
end

function LootMaster.TieLine(link, tied)
    local names = {}
    for i, r in ipairs(tied or {}) do names[i] = r.who end
    local top = tied and tied[1] or {}
    return format("Tie on %s: %s (%s %d). Reroll coming.", link, table.concat(names, ", "), tostring(top.type), top.roll or 0)
end

function LootMaster.NoRollLine(link)
    return format("No rolls for %s.", link)
end

--------------------------------------------------------------------------------
-- Pure: message checks. Each returns a clean copy, or nil for a message to ignore.
--------------------------------------------------------------------------------

local function Names(list, max)
    if type(list) ~= "table" then return nil end
    local out = {}
    for i, v in ipairs(list) do
        if i > (max or 40) then return nil end
        local name = LootMaster.Text(v)
        if not name then return nil end
        out[i] = name
    end
    return out
end

function LootMaster.CheckRollStart(m)
    if type(m) ~= "table" then return nil end
    local s, i = LootMaster.Text(m.s), PositiveId(m.i)
    local sec = tonumber(m.sec)
    if not (s and i and sec) or sec < LootMaster.ROLL_MIN or sec > LootMaster.ROLL_MAX then return nil end
    local only
    if m.only ~= nil then
        only = Names(m.only)
        if not only or #only == 0 then return nil end
    end
    return { s = s, i = i, sec = math.floor(sec), only = only }
end

function LootMaster.CheckRollEnd(m)
    if type(m) ~= "table" then return nil end
    local s = LootMaster.Text(m.s)
    return s and { s = s } or nil
end

function LootMaster.CheckAward(m)
    if type(m) ~= "table" then return nil end
    local s, i, w = LootMaster.Text(m.s), PositiveId(m.i), LootMaster.Text(m.w)
    if not (s and i and w) or not LootMaster.HOW[m.how] then return nil end
    return { s = s, i = i, w = w, how = m.how }
end

function LootMaster.CheckCouncilStart(m)
    if type(m) ~= "table" then return nil end
    local s, sec = LootMaster.Text(m.s), tonumber(m.sec)
    if not s or not sec or sec < LootMaster.COUNCIL_MIN or sec > LootMaster.COUNCIL_MAX then return nil end
    if type(m.items) ~= "table" or #m.items == 0 or #m.items > LootMaster.MAX_ITEMS then return nil end
    local items = {}
    for k, v in ipairs(m.items) do
        items[k] = PositiveId(v)
        if not items[k] then return nil end
    end
    local council = Names(m.c)
    if not council or #council == 0 then return nil end
    return { s = s, items = items, sec = math.floor(sec), c = council }
end

function LootMaster.CheckAnswer(m)
    if type(m) ~= "table" then return nil end
    local s, i = LootMaster.Text(m.s), PositiveId(m.i)
    if not (s and i) or not LootMaster.ANSWERS[m.a] then return nil end
    local note = m.n == nil and "" or LootMaster.Text(m.n, true)
    if not note then return nil end
    local e = nil
    if m.e ~= nil then
        e = PositiveId(m.e)
        if not e then return nil end
    end
    return { s = s, i = i, a = m.a, n = note, e = e }
end

function LootMaster.CheckUndo(m)
    if type(m) ~= "table" then return nil end
    local s, i = LootMaster.Text(m.s), PositiveId(m.i)
    if not (s and i) then return nil end
    return { s = s, i = i, w = LootMaster.Text(m.w) }
end

function LootMaster.CheckVote(m)
    if type(m) ~= "table" then return nil end
    local s, i, c = LootMaster.Text(m.s), PositiveId(m.i), LootMaster.Text(m.c)
    if not (s and i and c) then return nil end
    return { s = s, i = i, c = c }
end

--------------------------------------------------------------------------------
-- Pure: the council's names, and the trade queue
--------------------------------------------------------------------------------

--[[
Who sits on the council tonight: the roster's named list, every raid member whose guild
rank is one of councilRanks, and the looter, each once, in that order. ranks: { [nameKey] =
rankIndex } from the guild roster.
]]
function LootMaster.CouncilNames(roster, members, ranks, me)
    roster = roster or {}
    local out, seen = {}, {}
    local function Add(name)
        local key = LootMaster.NameKey(name)
        if key and not seen[key] then
            seen[key] = true
            out[#out + 1] = name
        end
    end
    for _, n in ipairs(roster.council or {}) do Add(n) end
    local wanted = {}
    for _, r in ipairs(roster.councilRanks or {}) do wanted[r] = true end
    for _, m in ipairs(members or {}) do
        local rank = ranks and ranks[LootMaster.NameKey(m.name)]
        if rank ~= nil and wanted[rank] then Add(m.name) end
    end
    Add(me)
    return out
end

function LootMaster.NewQueue()
    return { entries = {}, n = 0 }
end

-- entry = { itemId, link, to, guid, how, at }; at is time() when it was queued. Returns the
-- stored entry, waiting.
function LootMaster.QueueAdd(q, entry)
    q.n = q.n + 1
    local e = { id = q.n, itemId = entry.itemId, link = entry.link, to = entry.to, guid = entry.guid,
        how = entry.how, state = "waiting", note = "", at = entry.at, key = entry.key,
        awardId = entry.awardId }
    q.entries[#q.entries + 1] = e
    return e
end

-- A bound item can be traded for two hours after it drops.
LootMaster.TRADE_WINDOW = 7200

-- The queue as plain saved data: { n, entries }. A copy, so later changes do not leak in.
function LootMaster.SaveQueue(q)
    local out = { n = q.n, entries = {} }
    for i, e in ipairs(q.entries) do
        out.entries[i] = { id = e.id, itemId = e.itemId, link = e.link, to = e.to, guid = e.guid,
            how = e.how, state = e.state, note = e.note, at = e.at,
            awardId = e.awardId }
    end
    return out
end

--[[
The queue back from what SaveQueue wrote (saved may be nil or empty). now: time(). An entry
older than the trade window, or with no time on it, is dropped. A trade that was part way
(opening, open, placed) starts again as waiting, since the window it ran in is gone.
]]
function LootMaster.RestoreQueue(saved, now)
    local q = LootMaster.NewQueue()
    if type(saved) ~= "table" then return q end
    now = now or 0
    if type(saved.n) == "number" then q.n = saved.n end
    for _, s in ipairs(type(saved.entries) == "table" and saved.entries or {}) do
        if type(s) == "table" and type(s.id) == "number" and type(s.at) == "number"
            and now - s.at <= LootMaster.TRADE_WINDOW then
            local e = { id = s.id, itemId = s.itemId, link = s.link, to = s.to, guid = s.guid, how = s.how,
                state = s.state, note = s.note or "", at = s.at, awardId = s.awardId }
            -- A finished one is only a line on the screen: it does not come back.
            if e.state ~= "done" then
                e.state = "waiting"
                q.entries[#q.entries + 1] = e
            end
            if e.id > q.n then q.n = e.id end
        end
    end
    return q
end

function LootMaster.QueueGet(q, id)
    for _, e in ipairs(q.entries) do
        if e.id == id then return e end
    end
    return nil
end

function LootMaster.QueueRemove(q, id)
    for i, e in ipairs(q.entries) do
        if e.id == id then
            table.remove(q.entries, i)
            return e
        end
    end
    return nil
end

-- Takes the queue entries for this item and winner off the queue (not ones already traded);
-- returns their ids. Matches the guid when both sides have one, else the name.
-- key: the item's, so undoing one of two copies leaves the other's debt alone.
function LootMaster.QueueDropFor(q, itemId, guid, name, key)
    local ids = {}
    for _, e in ipairs(q.entries) do
        local same
        if guid and e.guid then
            same = guid == e.guid           -- a guid on both sides decides
        else
            same = LootMaster.NameKey(e.to) == LootMaster.NameKey(name)
        end
        if key and e.key and e.key ~= key then same = false end
        if e.itemId == itemId and same and e.state ~= "done" then ids[#ids + 1] = e.id end
    end
    for _, id in ipairs(ids) do LootMaster.QueueRemove(q, id) end
    return ids
end

-- Why an award cannot be undone now, or nil: a trade for it is under way (it would stay in the
-- trade window for the undone winner), it already went over, or the loot window handed it over.
function LootMaster.UndoBlock(it, q, guid, name)
    if it.giving then return "the loot window is handing it over" end
    if it.given == true then return "the loot window already gave it to " .. tostring(name) end
    for _, e in ipairs(q.entries) do
        local same
        if guid and e.guid then same = guid == e.guid
        else same = LootMaster.NameKey(e.to) == LootMaster.NameKey(name) end
        -- Two copies to one player are two entries: only this item's own counts, when known.
        if e.itemId == it.itemId and same and (e.key == nil or it.key == nil or e.key == it.key) then
            if e.state == "done" then return "it was already traded to " .. tostring(name) end
            if e.state == "opening" or e.state == "open" or e.state == "placed" or e.state == "giving" then
                return "close the trade first"
            end
        end
    end
    return nil
end

-- An awarded item is open again: back to its council session, its roll's decision, or waiting.
-- live: the id of the council session running now, false for none; a session that is over
-- can't take the item back. Nil takes the item's own as running.
function LootMaster.Reopen(it, live)
    if type(it) ~= "table" or it.state ~= "awarded" then return false end
    it.awardedTo, it.how = nil, nil
    if it.mode == "council" and it.s and (live == nil or live == it.s) then it.state = "council"
    elseif it.winner then it.state = "decided"
    else it.state = "waiting" end
    return true
end

--[[
Whether a bag item can be traded, from its tooltip's lines. soulbound: the client's
ITEM_SOULBOUND; window: LootMaster.WindowText of its BIND_TRADE_TIME_REMAINING ("You may trade this item with players that were also eligible to
loot this item for the next"). Returns "free" (not bound), "window" (bound, still tradable:
not yet seen working on Forever) or "bound" (can't be traded).
]]
function LootMaster.BindState(lines, soulbound, window)
    soulbound = soulbound or "Soulbound"
    window = window or "You may trade this item"
    local bound, open = false, false
    for _, text in ipairs(lines or {}) do
        if type(text) == "string" then
            if text == soulbound then bound = true end
            if text:find(window, 1, true) then open = true end
        end
    end
    if open then return "window" end
    if bound then return "bound" end
    return "free"
end

-- The longest plain part of a client string with a "%s" in it: what a line made from it
-- always holds, wherever the language puts the time. Nil when there is none.
function LootMaster.WindowText(format)
    if type(format) ~= "string" then return nil end
    local best
    for part in (format:gsub("%%%d*%$?[sd]", "\0") .. "\0"):gmatch("(.-)%z") do
        part = part:match("^%s*(.-)%s*$")
        if #part > 0 and (not best or #part > #best) then best = part end
    end
    return best
end

--[[
Matches the drops a loot window shows to the items already listed from one, so a corpse
opened again lists nothing twice. items: the looter's list; seen = { { slot, itemId, source } }
in slot order, source the corpse's GUID or nil. An item found again gets its slot back.
Returns the drops that are new. With no source on both sides an awarded item is never taken
for a new drop's: the second would go missing.
]]
function LootMaster.MatchDrops(items, seen)
    local taken, fresh = {}, {}
    for _, d in ipairs(seen) do
        local hit
        for _, it in ipairs(items) do
            if it.dropped and not it.cleared and not taken[it] and it.itemId == d.itemId then
                local same
                if it.source and d.source then same = it.source == d.source
                else same = it.state ~= "awarded" end
                if same then hit = it; break end
            end
        end
        if hit then
            taken[hit] = true
            hit.slot = d.slot
        else
            fresh[#fresh + 1] = d
        end
    end
    return fresh
end

-- The queue entries still owed to a trade's partner, oldest first, at most one trade's worth.
-- first: the entry the trade was asked for, ahead of the rest. have(entry): whether its item
-- can go in now, so what is not in the bags takes no slot; nil takes them all.
function LootMaster.OwedTo(q, partner, members, first, have)
    local out = {}
    local function Take(e)
        if e.state ~= "done" and e.state ~= "giving" and #out < LootMaster.TRADE_SLOTS
            and LootMaster.TradeMatches(e, partner, members) and (not have or have(e)) then
            out[#out + 1] = e
        end
    end
    if first then Take(first) end
    for _, e in ipairs(q.entries) do
        if e ~= first then Take(e) end
    end
    return out
end

-- Which of a trade's entries went over, by what left the bags: { [entry id] = true }.
-- before and after are { [itemId] = count }; two copies of one item need two gone.
function LootMaster.TradeGone(entries, before, after)
    local gone, left = {}, {}
    for id, n in pairs(before) do left[id] = n - (after[id] or 0) end
    for _, e in ipairs(entries) do
        if (left[e.itemId] or 0) > 0 then
            left[e.itemId] = left[e.itemId] - 1
            gone[e.id] = true
        end
    end
    return gone
end

--[[
What a trade window closing means for an entry. stillHeld: whether the item is still in
the looter's bags afterwards. Gone means traded: done. Still held: back to waiting, with
the last error the client gave (out of range, busy) as the note.
]]
function LootMaster.QueueClosed(e, stillHeld, lastError)
    if not e then return nil end
    if stillHeld == false then
        e.state, e.note = "done", "traded"
    else
        e.state = "waiting"
        e.note = lastError and ("trade closed: " .. lastError) or "trade closed without the item going"
    end
    return e
end

--------------------------------------------------------------------------------
-- Pure: an item's slot and type from C_Item.GetItemInfoInstant (confirmed by the probe),
-- in the loot data's words, for items the bundled data has no type for.
--------------------------------------------------------------------------------

local EQUIP_LOC = {
    INVTYPE_HEAD = "head", INVTYPE_NECK = "neck", INVTYPE_SHOULDER = "shoulder", INVTYPE_CLOAK = "back",
    INVTYPE_CHEST = "chest", INVTYPE_ROBE = "chest", INVTYPE_WRIST = "wrist", INVTYPE_HAND = "hands",
    INVTYPE_WAIST = "waist", INVTYPE_LEGS = "legs", INVTYPE_FEET = "feet", INVTYPE_FINGER = "finger",
    INVTYPE_TRINKET = "trinket", INVTYPE_WEAPON = "1h", INVTYPE_WEAPONMAINHAND = "mainhand",
    INVTYPE_WEAPONOFFHAND = "offhand", INVTYPE_2HWEAPON = "2h", INVTYPE_SHIELD = "shield",
    INVTYPE_HOLDABLE = "holdable", INVTYPE_RANGED = "ranged", INVTYPE_RANGEDRIGHT = "ranged",
    INVTYPE_THROWN = "thrown", INVTYPE_RELIC = "relic", INVTYPE_BODY = "shirt", INVTYPE_TABARD = "tabard",
}
local ARMOR_KIND = { [1] = "cloth", [2] = "leather", [3] = "mail", [4] = "plate", [7] = "libram", [8] = "idol",
    [9] = "totem" }
local WEAPON_KIND = { [0] = "axe", [1] = "axe", [2] = "bow", [3] = "gun", [4] = "mace", [5] = "mace",
    [6] = "polearm", [7] = "sword", [8] = "sword", [10] = "staff", [13] = "fist", [15] = "dagger",
    [16] = "thrown", [18] = "crossbow", [19] = "wand", [20] = "fishing" }
local ARMOR_SLOT = { head = true, shoulder = true, chest = true, wrist = true, hands = true, waist = true,
    legs = true, feet = true }

-- Returns { s, t } (either may be nil).
function LootMaster.ItemFromInstant(equipLoc, classID, subclassID)
    local slot = type(equipLoc) == "string" and EQUIP_LOC[equipLoc] or nil
    local kind
    if classID == 4 then
        kind = ARMOR_KIND[subclassID]
        if subclassID == 6 then slot = "shield" end
        if kind == "libram" or kind == "idol" or kind == "totem" then
            slot = "relic"
        elseif not ARMOR_SLOT[slot] then
            kind = nil      -- a cloak or a ring is cloth or "misc" to the client; anyone wears it
        end
    elseif classID == 2 then
        kind = WEAPON_KIND[subclassID]
    end
    return { s = slot, t = kind }
end

--------------------------------------------------------------------------------
-- Frame module: everything below calls the client, and only after ns.OnReady.
--------------------------------------------------------------------------------

local Restrict = LibStub("LibICRestrict-1.0")
local Util = LibStub("LibICUtil-1.0")
local R = Restrict.Readable
local Loot, LootRolls, LootCouncil, LootHistory = ns.Loot, ns.LootRolls, ns.LootCouncil, ns.LootHistory

local AMBER, CLOSE = "|cffff9900", "|r"

local comm, chat                -- the LibICComm and LibICChat senders, once started
local started = false
local items, nextKey, selected = {}, 0, nil
local queue = LootMaster.NewQueue()
local members, byGuid = {}, {}
local me = { name = nil, guid = nil, member = nil }
local lastKill                  -- { at, encounterId, name }: the last boss kill, server time
local lootOpen = false
local rolling                   -- the key of the item rolling now
local lockbox                   -- { key, n, at }: waiting for our own RandomRoll line
local held = {}                 -- starts pressed during an encounter, run when it ends
local incoming                  -- the roll this client is asked about
local council                   -- the council session this client follows
local trading                   -- { id, at }: a trade we asked for, until a trade window opens
local openTrade                 -- { partner, entries, before, at, used }: the trade window open now
local lastTradeDone             -- when the client last said a trade completed
local lastTradeError
local sessionN = 0
local listeners = {}
local rollPattern

local function Answer(ok, ...)
    if not ok then return nil end
    return ...
end

-- fn(...) under pcall: every return, raw. A missing function answers nil.
local function Call(fn, ...)
    if type(fn) ~= "function" then return nil end
    return Answer(pcall(fn, ...))
end

-- This character's whole name: UnitName's two returns as one roster name.
local function JoinSelf()
    local first, second = Call(UnitName, "player")
    return Name.Join(R(first), R(second))
end

local function Now()
    return R(Call(GetTime)) or 0
end

local function ServerNow()
    return R(Call(GetServerTime)) or R(Call(time)) or 0
end

local restored = false

-- The queue is small: written on every change to it, restored once at load.
local function PersistQueue()
    if restored and ns.cdb then ns.cdb.lootQueue = LootMaster.SaveQueue(queue) end
end

local function Notify(kind)
    if kind == "queue" then PersistQueue() end
    for _, key in ipairs(Util.SortedKeys(listeners)) do
        local ok, err = pcall(listeners[key], kind)
        if not ok then ns.Debug("loot listener " .. key .. " failed: " .. tostring(err)) end
    end
end

local function Settings()
    local s = ns.db and ns.db.settings and ns.db.settings.loot
    return type(s) == "table" and s or {}
end

local function Write(kind, text)
    if ns.Log and ns.Log.Write then ns.Log.Write(kind, text, "loot") end
end

local function TonightRoster()
    local size = ns.RosterApply and ns.RosterApply.Tonight and ns.RosterApply.Tonight()
    local r = size and ns.db and ns.db.rosters and ns.db.rosters[size]
    return type(r) == "table" and r or nil
end

local function Grouped()
    return Call(IsInGroup) == true
end

local function InNames(names, name)
    local key = LootMaster.NameKey(name)
    for _, n in ipairs(names or {}) do
        if LootMaster.NameKey(n) == key then return true end
    end
    return false
end

-- Raid order when in a raid (the lockbox counts it), the party's units otherwise.
local function ReadMembers()
    if Restrict.InCombat() then return end
    local out = {}
    local raid = ns.RosterApply and ns.RosterApply.ReadRaid and ns.RosterApply.ReadRaid()
    if raid and raid.inRaid then
        for _, m in ipairs(raid.members) do
            out[#out + 1] = { name = m.name, guid = m.guid, class = m.class, group = m.group or 1,
                index = m.index, unit = "raid" .. m.index, online = m.online, leader = m.rank == 2 }
        end
    else
        local ok, snap = pcall(LibStub("LibICGroup-1.0").Now)
        if ok and type(snap) == "table" then
            for i, m in ipairs(snap.members or {}) do
                local name = m.name
                if name then name = Name.Join(name, m.name2) or name end
                if name then
                    out[#out + 1] = { name = name, guid = m.guid, class = m.class, group = 1, index = i,
                        unit = m.unit, online = m.online, leader = m.rank == "leader" }
                end
            end
        end
    end
    if #out == 0 then
        local _, class = Call(UnitClass, "player")
        out[1] = { name = JoinSelf(), guid = R(Call(UnitGUID, "player")), class = R(class),
            group = 1, index = 1, unit = "player" }
    end
    members, byGuid = out, {}
    me.guid = R(Call(UnitGUID, "player"))
    me.member = nil
    for _, m in ipairs(out) do
        if m.guid then byGuid[m.guid] = m end
        if m.guid and m.guid == me.guid then me.name, me.member = m.name, m end
    end
    me.name = me.name or JoinSelf()
end

local function Leader()
    return Call(UnitIsGroupLeader, "player") == true
end

local function MethodNow()
    -- Grouped with a loot method that cannot be read: the looter is unknown, not "the leader".
    if not (C_PartyInfo and C_PartyInfo.GetLootMethod) then return { master = false, unknown = true } end
    local method, partyIndex, raidIndex = Call(C_PartyInfo.GetLootMethod)
    if R(method) == nil then return { master = false, unknown = true } end
    local masterValue = Enum and Enum.LootMethod and Enum.LootMethod.Masterlooter
    local myIndex = me.member and Call(IsInRaid) == true and me.member.index or nil
    return LootMaster.LootMethod(R(method), R(partyIndex), R(raidIndex), masterValue, myIndex)
end

-- Who may start a roll or a council, or award, in this group now.
local function AdmitNow(from)
    return LootMaster.Admit(members, MethodNow(), me.name, from)
end

-- Refused messages kept through combat, in order: { kind, redo }. Awards and undos are all
-- kept, since each says something; of the rest only the latest of a kind still matters.
local heldMessages = {}
local HELD_MAX = 20

local function HoldMessage(kind, redo)
    if kind ~= "lw" and kind ~= "lu" then
        for i = #heldMessages, 1, -1 do
            if heldMessages[i].kind == kind then table.remove(heldMessages, i) end
        end
    end
    if #heldMessages >= HELD_MAX then table.remove(heldMessages, 1) end
    heldMessages[#heldMessages + 1] = { kind = kind, redo = redo }
end

-- A sender who is not the group's looter is dropped; the group is read once more first,
-- in case a master looter or leader change is not in `members` yet. In combat the roster
-- cannot be read, so the message is held and checked once more after combat (OnRoster).
-- redo re-runs the handler for that.
local function FromGroupLooter(kind, from, redo, again)
    local verdict = AdmitNow(from)
    if verdict == "no" then
        if Restrict.InCombat() and redo and not again then
            HoldMessage(kind, redo)
            ns.Debug("loot: " .. kind .. " from " .. tostring(from) .. " held until combat ends")
            return false
        end
        ReadMembers()
        verdict = AdmitNow(from)
    end
    if verdict == "ok" then return true end
    if verdict == "unknown" then
        ns.Debug("loot: " .. kind .. " from " .. tostring(from) .. " not checked, the group's looter is unknown")
        return true
    end
    ns.Debug("loot: " .. kind .. " from " .. tostring(from) .. " dropped, not the group's looter")
    return false
end

local function ReleaseHeld()
    local list = heldMessages
    heldMessages = {}
    for _, h in ipairs(list) do h.redo() end
end

function LootMaster.IsLooter()
    return LootMaster.MayLoot({ grouped = Grouped(), master = MethodNow(), leader = Leader() })
end

local function Say(text, warning)
    if not chat then
        chat = LibStub("LibICChat-1.0").New({
            onDrop = function(entry, reason)
                Write("held", "loot line dropped (" .. tostring(reason) .. "): " .. tostring(entry.line.text))
            end,
        })
    end
    local plan = chat:Say({ text = text, channels = warning and { "RAID_WARNING", "RAID" } or { "RAID" },
        whenLocked = "queue", pressed = true })
    if plan.action == "refuse" then ns.Print(text) end   -- alone: the looter still sees it
end

local function Send(msg)
    if not comm then return end
    local result = comm:Send(msg)
    if result.action == "refuse" and Grouped() then
        ns.Debug("loot: " .. msg.t .. " not sent: " .. tostring(result.reason))
    end
end

-- Runs fn now, or after the encounter restriction lifts. Returns true, or true and "held".
local function WhenFree(what, fn)
    if Restrict.Active("Encounter") then
        held[#held + 1] = fn
        ns.Print(what .. " waits for the boss fight to end.")
        return true, "held"
    end
    fn()
    return true
end

local function RunHeld()
    if #held == 0 or Restrict.Active("Encounter") then return end
    local run = held
    held = {}
    for _, fn in ipairs(run) do
        local ok, err = pcall(fn)
        if not ok then ns.Debug("loot: a held start failed: " .. tostring(err)) end
    end
end

local function SessionId()
    sessionN = sessionN + 1
    local tail = type(me.guid) == "string" and me.guid:sub(-8) or "solo"
    return string.format("%s-%d-%d", tail, ServerNow() % 100000, sessionN)
end

-- The item as the loot model wants it: bundled data, its gaps filled from the live item.
local function ItemFor(itemId)
    local data = ns.LootData and ns.LootData.items and ns.LootData.items[itemId]
    local out = {}
    if type(data) == "table" then for k, v in pairs(data) do out[k] = v end end
    if not (out.s and out.t) then
        local _, _, _, equipLoc, _, classID, subclassID = Call(C_Item and C_Item.GetItemInfoInstant, itemId)
        local live = LootMaster.ItemFromInstant(R(equipLoc), R(classID), R(subclassID))
        out.s, out.t = out.s or live.s, out.t or live.t
    end
    return out
end
LootMaster.ItemFor = ItemFor

local function Find(key)
    for _, it in ipairs(items) do
        if it.key == key then return it end
    end
    return nil
end

local function BossNow()
    if lastKill and ServerNow() - lastKill.at <= LootMaster.KILL_WINDOW then
        return { encounterId = lastKill.encounterId, name = lastKill.name }
    end
    return nil
end

local function DefaultMode()
    local r = TonightRoster()
    return r and r.lootMode == "council" and "council" or "roll"
end

-- drop: { slot, source } for an item from the loot window.
local function AddItem(itemId, link, drop)
    nextKey = nextKey + 1
    local it = { key = nextKey, itemId = itemId, link = link or ("item " .. itemId),
        name = LootMaster.LinkName(link) or ("item " .. itemId), slot = drop and drop.slot,
        source = drop and drop.source, dropped = drop ~= nil, mode = DefaultMode(),
        state = "waiting", boss = BossNow() }
    items[#items + 1] = it
    selected = selected or it.key
    return it
end

local function OpenWindow()
    if ns.UILootMaster and ns.UILootMaster.Show then pcall(ns.UILootMaster.Show) end
end

--------------------------------------------------------------------------------
-- Bags
--------------------------------------------------------------------------------

local MAX_BAG, MAX_SLOT = 5, 36

local function BagLink(bag, slot)
    return R(Call(C_Container and C_Container.GetContainerItemLink, bag, slot))
end

local SCAN_NAME = "MarkedForDeathScanTooltip"
local scan

-- A bag item's tooltip lines. C_TooltipInfo.GetBagItem is there on Forever but can raise an
-- error, so a hidden tooltip is read when it does. Nil when neither can be read.
local function TooltipLines(bag, slot)
    local data = Call(C_TooltipInfo and C_TooltipInfo.GetBagItem, bag, slot)
    if type(data) == "table" and type(data.lines) == "table" and #data.lines > 0 then
        local lines = {}
        for i, line in ipairs(data.lines) do lines[i] = type(line) == "table" and R(line.leftText) or "" end
        return lines
    end
    return Call(function()
        scan = scan or CreateFrame("GameTooltip", SCAN_NAME, nil, "GameTooltipTemplate")
        scan:SetOwner(WorldFrame, "ANCHOR_NONE")
        scan:ClearLines()
        scan:SetBagItem(bag, slot)
        local lines = {}
        for i = 1, scan:NumLines() or 0 do
            local text = _G[SCAN_NAME .. "TextLeft" .. i]
            lines[i] = text and R(text:GetText()) or ""
        end
        return lines
    end)
end

-- "free", "window" or "bound" (LootMaster.BindState); "free" when the tooltip can't be read.
local function BindAt(bag, slot)
    return LootMaster.BindState(TooltipLines(bag, slot), R(ITEM_SOULBOUND),
        LootMaster.WindowText(R(BIND_TRADE_TIME_REMAINING)))
end

-- A copy of the item that can go into a trade: bag, slot, bind state. Passes over copies in
-- `used` ("bag:slot"), locked ones and bound ones. Nil and "bound" when only bound copies
-- are left, nil and "missing" when there is none.
local function FindTradable(itemId, used)
    local why = "missing"
    for bag = 0, MAX_BAG do
        for slot = 1, MAX_SLOT do
            if not (used and used[bag .. ":" .. slot]) and LootMaster.ItemId(BagLink(bag, slot)) == itemId then
                local info = Call(C_Container.GetContainerItemInfo, bag, slot)
                if not (type(info) == "table" and R(info.isLocked) == true) then
                    local bind = BindAt(bag, slot)
                    if bind ~= "bound" then return bag, slot, bind end
                    why = "bound"
                end
            end
        end
    end
    return nil, why
end

local function CountInBags(itemId)
    local n = 0
    for bag = 0, MAX_BAG do
        for slot = 1, MAX_SLOT do
            if LootMaster.ItemId(BagLink(bag, slot)) == itemId then n = n + 1 end
        end
    end
    return n
end

--------------------------------------------------------------------------------
-- History and give-out
--------------------------------------------------------------------------------

local function Where()
    return ns.Attendance and ns.Attendance.Where and ns.Attendance.Where() or {}
end

local CardCtx   -- defined with the card rows below

-- What this award keeps of the winner's card row; crosses the winner off. Never raises.
local function WinnerWhy(itemId, winner, detail)
    local ok, why = pcall(function()
        local ctx, extra = CardCtx(itemId)
        if ns.db then ns.db.prioCrossed = ns.db.prioCrossed or {} end
        return (LootMaster.AwardWhy(ctx, extra, winner, detail, ns.db and ns.db.prioCrossed, ServerNow()))
    end)
    if not ok then ns.Debug("loot: the winner's card row failed: " .. tostring(why)); return nil end
    return why
end

local function HistoryChanged()
    if ns.UI and ns.UI.Changed then pcall(ns.UI.Changed, "loot") end
end

-- An item's quality: the bundled data's, else its link's colour, else the client's (the third
-- return is the Classic order, as ItemLevel's fourth is). Nil when none of them says.
local function QualityOf(itemId, link)
    local data = ns.LootData and ns.LootData.items and ns.LootData.items[itemId]
    if data and data.q then return data.q end
    local q = LootHistory.LinkQuality(link)
    if q then return q end
    local _, _, quality = Call(C_Item and C_Item.GetItemInfo, itemId)
    quality = R(quality)
    return type(quality) == "number" and quality or nil
end

local function KeepsQuality(quality)
    return LootHistory.Keeps(Settings().historyQuality, quality)
end

--[[
The history and the place a new entry goes in, or nil when it is not kept: raids only, and
only at or over the "Keep history for" level. An item the history already has the looter
holding is raid loot whatever the level says now and wherever it is handed out (often in a
city after the raid), so its award goes in that night; otherwise the looter would stay on
show as its owner. own: this client's own award, a press by the player, which an instance
that cannot be read does not lose. Anything only seen needs a readable raid.
]]
local function HistoryPlace(itemId, link, looter, at, own)
    local history = ns.db and ns.db.lootHistory
    if type(history) ~= "table" then return nil end
    local where = Where()
    local raid = where.kind == "raid" and (own or type(where.instanceId) == "number")
    if (raid or (own and where.kind == nil)) and KeepsQuality(QualityOf(itemId, link)) then return history, where end
    local night = looter and LootHistory.HeldNight(history, itemId, looter, at)
    if night then return history, night end
    return nil
end

-- Nil when the award is not kept (HistoryPlace); the hand-out goes on without a history row.
local function Record(it, winner, how, detail, why)
    local at = ServerNow()
    local history, where = HistoryPlace(it.itemId, it.link, me.name, at, true)
    if not history then return nil end
    local award = {
        at = at, itemId = it.itemId, instanceId = where.instanceId or 0,
        instanceName = where.instanceName, difficulty = where.difficulty or 0, boss = it.boss,
        winner = { name = winner.name, guid = winner.guid, class = winner.class }, how = how,
        lootMaster = { name = me.name, guid = me.guid },
    }
    if how == "roll" and detail and detail.type then award.roll = { type = detail.type, value = detail.value } end
    if how == "council" and detail then award.council = { answer = detail.answer, votes = detail.votes or 0 } end
    if why then
        award.prio = why.prio
        -- Votes are officer data: the voters go into the local history only, never on a channel.
        if why.council and award.council then award.council.voters = why.council.voters end
    end
    if how == "lockbox" and detail then award.lockbox = { roll = detail.roll, of = detail.of } end
    local stored = LootHistory.Award(history, award)
    LootHistory.Settle(history, stored, it.itemId, me.name)
    HistoryChanged()
    return stored
end

-- Puts the winner back on the prio list for this item. Never raises.
local function UncrossWinner(itemId, winner)
    if not (winner and winner.guid and ns.db and ns.db.prioCrossed) then return end
    local ok, err = pcall(function()
        local _, extra = CardCtx(itemId)
        local teamId, phaseId = extra.team and extra.team.id, extra.phase and extra.phase.id
        if teamId and phaseId then
            ns.LootCard.Uncross(ns.db.prioCrossed, phaseId, teamId, itemId, winner.guid)
        end
    end)
    if not ok then ns.Debug("loot: uncross failed: " .. tostring(err)) end
end

local function ToQueue(it, winner, how, why)
    local e = LootMaster.QueueAdd(queue, { itemId = it.itemId, link = it.link, to = winner.name, guid = winner.guid,
        how = how, at = ServerNow(), key = it.key, awardId = it.awardId })
    if why then e.note = why end
    Notify("queue")
    return e
end

-- Whether the loot window is ours to give from now.
local function WindowOpen()
    if not lootOpen then return false end
    local method = MethodNow()
    return method.master == true and method.isMe ~= false
end

-- The loot window as it is now: the item's slot found again by link, and the candidates.
local function WindowPlan(it, name)
    local n = R(Call(GetNumLootItems)) or 0
    local links = {}
    for i = 1, n do links[i] = R(Call(GetLootSlotLink, i)) end
    local slot = LootMaster.SlotOf(links, it.slot, it.link)
    if not slot then return { action = "trade", gone = true } end
    local list = {}
    for i = 1, 40 do
        -- Forever can answer a two-part name as two values, as UnitName does.
        local first, second = Call(GetMasterLootCandidate, slot, i)
        list[i] = Name.Join(R(first), R(second))
    end
    return LootMaster.GivePlan(list, name), slot
end

-- The client's words for a refused hand-out; the same line for anything else is not ours.
local GIVE_ERRORS = { "ERR_LOOT_MASTER_INV_FULL", "ERR_LOOT_MASTER_UNIQUE_ITEM", "ERR_LOOT_MASTER_OTHER",
    "ERR_LOOT_PLAYER_NOT_FOUND", "ERR_LOOT_TOO_FAR", "ERR_ITEM_MAX_COUNT" }

local function GiveError(message)
    if type(message) ~= "string" then return nil end
    for _, key in ipairs(GIVE_ERRORS) do
        if message == R(_G[key]) then return (message:gsub("%.$", "")) end
    end
    return nil
end

local gives = {}          -- hand-outs under way, oldest first: { it, winner, how, entry }
local windowGave = {}     -- items a cleared slot already settled whose loot line is still to come
local LOOT_LINE_WAIT = 10 -- seconds a loot line may trail its hand-out

local function EndGive(it)
    it.giving = nil
    for i = #gives, 1, -1 do
        if gives[i].it == it then table.remove(gives, i) end
    end
end

-- The item is with its winner: nothing is owed for it any more.
local function GiveDone(it)
    EndGive(it)
    it.slot, it.cleared, it.given = nil, true, true
    for _, e in ipairs(queue.entries) do
        if e.key == it.key and e.state ~= "done" then
            e.state, e.note = "done", "given from the loot window"
        end
    end
    Notify("queue")
    Notify("items")
end

-- The hand-out did not happen: the item waits in the trade queue, with why. refused: the
-- game said no, rather than nothing being heard in time.
local function GiveFailed(g, why, refused)
    local it = g.it
    EndGive(it)
    if refused then it.gaveAt = nil end     -- no loot line will come for this one
    if g.entry then
        g.entry.state, g.entry.note = "waiting", why
        Notify("queue")
    else
        ToQueue(it, g.winner, g.how, why)
    end
    ns.Print(AMBER .. it.link .. " did not go to " .. g.winner.name .. ": " .. why .. "." .. CLOSE
        .. " It waits in the trade queue: click it to try again.")
    Notify("items")
end

-- Hands an item over from the open loot window. It has gone when its slot clears or the
-- game's loot line names the winner; an error from the game, or neither, sends it to the
-- queue. entry: the queue entry this settles, when it was already waiting there.
local function GiveFromWindow(it, winner, how, plan, slot, entry)
    local g = { it = it, winner = winner, how = how, entry = entry }
    it.slot, it.giving, it.gaveAt = slot, true, Now()
    gives[#gives + 1] = g
    Call(GiveMasterLoot, slot, plan.index)
    Write("loot", "GiveMasterLoot " .. it.name .. " to " .. winner.name)
    local function Pending()
        for _, other in ipairs(gives) do if other == g then return true end end
        return false
    end
    C_Timer.After(LootMaster.GIVE_CHECK, function()
        if not Pending() then return end
        if not lootOpen then GiveFailed(g, "the loot window closed first") return end
        C_Timer.After(LootMaster.GIVE_RECHECK, function()
            if Pending() then
                GiveFailed(g, lootOpen and "the loot window kept it" or "the loot window closed first")
            end
        end)
    end)
end

local linePatterns

-- Built once, on the first line: the client's own words for a loot line.
local function LinePatterns()
    if linePatterns then return linePatterns end
    local strings = {}
    for _, list in ipairs({ LootHistory.SELF_STRINGS, LootHistory.OTHER_STRINGS }) do
        for _, key in ipairs(list) do strings[key] = R(_G[key]) end
    end
    local built = LootHistory.LinePatterns(strings)
    if #built > 0 then linePatterns = built end
    return built
end

-- What the history keeps of an item the bundled data has no name for, so the row can still be
-- read when the client has forgotten the item.
local function NameToKeep(itemId, link)
    local data = ns.LootData and ns.LootData.items and ns.LootData.items[itemId]
    if data and data.n then return nil end
    return LootMaster.LinkName(link), QualityOf(itemId, link)
end

-- Saves who received what in a raid, on every client. A line the client hides (a secret, in an
-- encounter) is skipped: nothing in it can be known.
local function KeepLootLine(text)
    if type(text) ~= "string" then return end
    local line = LootHistory.ParseLine(text, LinePatterns())
    if not line then return end
    local at = ServerNow()
    local history, where = HistoryPlace(line.itemId, line.link, nil, at, false)
    if not history then return end
    local who = line.self and me or LootMaster.FindMember(members, line.name)
    local name = who and who.name or Name.Whole(line.name)
    if not name then return end
    local n, q = NameToKeep(line.itemId, line.link)
    LootHistory.Received(history, { at = at, itemId = line.itemId, instanceId = where.instanceId,
        instanceName = where.instanceName, difficulty = where.difficulty or 0, name = name,
        guid = who and who.guid, n = n, q = q, me = me.name })
    HistoryChanged()
end

-- "Ana Lima receives loot: [Item]": settles a hand-out whose cleared slot was never seen
-- (the window closed first), also just after it was put in the queue.
local function SettleGive(text, who)
    local itemId, name = LootMaster.ItemId(R(text)), R(who)
    if not itemId or type(name) ~= "string" then return end
    local key, now = LootMaster.NameKey(name), Now()
    for i = #windowGave, 1, -1 do
        if now - windowGave[i].at > LOOT_LINE_WAIT then table.remove(windowGave, i) end
    end
    for i, w in ipairs(windowGave) do
        if w.itemId == itemId and w.to == key then table.remove(windowGave, i) return end
    end
    -- One still being handed over comes before one given up on.
    for _, pending in ipairs({ true, false }) do
        for _, it in ipairs(items) do
            if it.itemId == itemId and it.gaveAt and not it.given and it.state == "awarded"
                and (it.giving == true) == pending
                and now - it.gaveAt <= LOOT_LINE_WAIT and LootMaster.NameKey(it.awardedTo) == key then
                GiveDone(it)
                return
            end
        end
    end
end

local function OnLootLine(_, text, who)
    SettleGive(text, who)
    KeepLootLine(R(text))
end

local function Deliver(it, winner, how, plan, slot)
    if plan and plan.action == "give" and slot then
        GiveFromWindow(it, winner, how, plan, slot)
        return
    end
    if winner.guid and winner.guid == me.guid then return end   -- given to yourself: nothing to trade
    local why
    if it.dropped and not it.cleared then why = "still on the corpse: open its loot, then click here" end
    ToQueue(it, winner, how, why)
end

local function RollDetail(it, name)
    if not it.roll then return nil end
    local key = LootMaster.NameKey(name)
    for _, r in ipairs(LootRolls.Ranking(it.roll)) do
        if r.counts and LootMaster.NameKey(r.who) == key then return { type = r.type, value = r.roll } end
    end
    return nil
end

local function CouncilDetail(it, name)
    if not (council and council.session) then return nil end
    for _, row in ipairs(LootCouncil.Rows(council.session, it.itemId)) do
        if LootMaster.NameKey(row.who) == LootMaster.NameKey(name) then
            return { answer = row.answer, votes = row.votes, voters = row.voters }
        end
    end
    return nil
end

function LootMaster.Award(key, name, how, detail)
    local it = Find(key)
    if not it then return false, "no such item" end
    if it.state == "awarded" then return false, "already given to " .. tostring(it.awardedTo) end
    local ok, why = LootMaster.IsLooter()
    if not ok then return false, why end
    if rolling == key then return false, "the roll is still running" end
    local winner = LootMaster.FindMember(members, name)
    if not winner then return false, tostring(name) .. " is not in the group" end
    how = LootMaster.HOW[how] and how or "direct"
    if how == "roll" then detail = detail or RollDetail(it, winner.name) end
    if how == "council" then detail = detail or CouncilDetail(it, winner.name) end
    if how == "roll" and not detail then how = "direct" end
    -- With the loot window open, judge it first: a winner it cannot give to records nothing.
    local plan, slot
    if it.slot and WindowOpen() then
        plan, slot = WindowPlan(it, winner.name)
        if plan and plan.action == "refuse" then
            ns.Print(AMBER .. it.link .. " not awarded:" .. CLOSE .. " " .. plan.why .. ". Pick someone else.")
            return false, plan.why
        end
    end
    it.state, it.awardedTo, it.how = "awarded", winner.name, how
    Say(LootMaster.AwardLine(it.link, winner.name, how, detail), false)
    Send({ t = "lw", s = it.s or "direct", i = it.itemId, w = winner.name, how = how })
    local why = WinnerWhy(it.itemId, winner, how == "council" and detail or nil)
    local stored = Record(it, winner, how, detail, why)
    it.awardId, it.awardGuid = stored and stored.id, winner.guid
    Deliver(it, winner, how, plan, slot)
    Notify("items")
    return true
end

-- Takes an award back (a misclick): the history row is marked undone and kept, the winner is
-- off the prio cross-off, the trade entry is dropped, the item can be awarded again. Looter
-- only; a press sends the chat line and the lu message.
function LootMaster.Undo(key)
    local it = Find(key)
    if not it then return false, "no such item" end
    if it.state ~= "awarded" then return false, "it has not been given" end
    local ok, why = LootMaster.IsLooter()
    if not ok then return false, why end
    local name = it.awardedTo
    local winner = LootMaster.FindMember(members, name) or { name = name, guid = it.awardGuid }
    local guid = winner.guid or it.awardGuid
    local blocked = LootMaster.UndoBlock(it, queue, guid, name)
    if blocked then return false, blocked end
    local history = ns.db and ns.db.lootHistory
    local award = LootHistory.Find(history, it.awardId)     -- nil when the award was not kept
    if LootHistory.MarkUndone(award, ServerNow()) then LootHistory.Release(history, award, it.itemId) end
    UncrossWinner(it.itemId, { name = name, guid = guid })
    for _, id in ipairs(LootMaster.QueueDropFor(queue, it.itemId, guid, name, it.key)) do
        if trading and trading.id == id then trading = nil end
    end
    Notify("queue")
    Say(format("Award of %s to %s undone.", it.link, tostring(name)), false)
    Send({ t = "lu", s = it.s or "direct", i = it.itemId, w = name })
    LootMaster.Reopen(it, council and council.s or false)
    if council and council.s == it.s and council.awarded then council.awarded[it.itemId] = nil end
    it.awardId, it.awardGuid = nil, nil
    HistoryChanged()
    Notify("items")
    return true
end

function LootMaster.ToEnchanter(key)
    local r = TonightRoster()
    if not (r and r.enchanter) then return false, "no enchanter on tonight's roster (Roster tab)" end
    return LootMaster.Award(key, r.enchanter, "enchanter")
end

--------------------------------------------------------------------------------
-- Rolls
--------------------------------------------------------------------------------

local function EndRoll(it, s)
    if it.s ~= s or it.state ~= "rolling" then return end
    rolling = nil
    Send({ t = "lx", s = s })
    if incoming and incoming.s == s then incoming = nil; Notify("incoming") end
    local w, tied = LootRolls.Winner(it.roll)
    it.state, it.winner, it.tied = "decided", w, tied
    if w then
        ns.Printf("%s: %s wins (%s %d). Award gives it.", it.name, w.who, w.type, w.roll)
        if Settings().autoAward then LootMaster.Award(it.key, w.who, "roll") end
    elseif tied then
        Say(LootMaster.TieLine(it.link, tied), Settings().warning)
    else
        Say(LootMaster.NoRollLine(it.link), false)
    end
    Notify("items")
end

local function BeginRoll(it, only)
    local sec = LootMaster.Clamp(Settings().rollSeconds, LootMaster.ROLL_MIN, LootMaster.ROLL_MAX,
        LootMaster.ROLL_DEFAULT)
    local s = SessionId()
    it.s, it.state, it.winner, it.tied = s, "rolling", nil, nil
    it.roll = LootRolls.New(it.itemId, ItemFor(it.itemId), sec, Now(), only)
    rolling = it.key
    Say(LootMaster.RollLine(it.link, sec, only), Settings().warning)
    Send({ t = "lr", s = s, i = it.itemId, sec = sec, only = only })
    -- Our own client never hears its own message: the looter gets the popup too.
    if not only or InNames(only, me.name) then
        incoming = { s = s, itemId = it.itemId, link = it.link, closes = Now() + sec, only = only, from = me.name }
        Notify("incoming")
    end
    if Settings().countdown ~= false then
        for _, c in ipairs(LootMaster.Countdown(sec)) do
            C_Timer.After(c.after, function()
                if it.s == s and it.state == "rolling" then Say(c.text, false) end
            end)
        end
    end
    -- Past the close, so a roll made just before it has arrived (LootRolls counts it).
    C_Timer.After(sec + LootRolls.GRACE, function() EndRoll(it, s) end)
    Notify("items")
end

-- Why a roll on this item cannot start now, or nil.
local function RollBlock(it, tie)
    if Find(it.key) ~= it then return "it was taken off the list" end
    if it.state == "awarded" then return "already given" end
    if it.state == "council" then return "this item is in a council session" end
    if tie and not it.tied then return "no tie to reroll" end
    local ok, why = LootMaster.IsLooter()
    if not ok then return why end
    if rolling == it.key then return "already rolling" end
    if rolling then return "another roll is running" end
    return nil
end

-- Asked again when a start held through a boss fight runs: things may have moved on.
local function RollWhenFree(what, it, tie, only)
    return WhenFree(what, function()
        local why = RollBlock(it, tie)
        if why then ns.Print(what .. " did not start: " .. why .. ".") return end
        BeginRoll(it, only)
    end)
end

function LootMaster.StartRoll(key)
    local it = Find(key)
    if not it then return false, "no such item" end
    local why = RollBlock(it)
    if why then return false, why end
    return RollWhenFree("The roll on " .. it.name, it, false, nil)
end

function LootMaster.RerollTies(key)
    local it = Find(key)
    if not (it and it.tied) then return false, "no tie to reroll" end
    local why = RollBlock(it, true)
    if why then return false, why end
    local names = {}
    for i, r in ipairs(it.tied) do names[i] = r.who end
    return RollWhenFree("The reroll on " .. it.name, it, true, names)
end

function LootMaster.Lockbox(key)
    local it = Find(key)
    if not it then return false, "no such item" end
    if it.state == "awarded" then return false, "already given" end
    local ok, why = LootMaster.IsLooter()
    if not ok then return false, why end
    if lockbox then return false, "a lockbox roll is already waiting" end
    ReadMembers()
    local n = #members
    return WhenFree("The lockbox roll", function()
        if it.state == "awarded" or lockbox or Find(key) ~= it then ns.Print("the lockbox roll did not start: press Lockbox again.") return end
        local mine = { key = key, n = n, at = Now() }
        lockbox = mine
        Call(RandomRoll, 1, n)
        C_Timer.After(10, function()
            if lockbox == mine then
                lockbox = nil
                ns.Print(AMBER .. "the lockbox roll was not seen in chat; try again." .. CLOSE)
            end
        end)
    end)
end

local function OnLockboxRoll(r)
    local wait = lockbox
    lockbox = nil
    local winner = LootRolls.Lockbox(members, r.roll)
    if not winner then
        ns.Print(AMBER .. "the lockbox roll " .. r.roll .. " is past the raid; try again." .. CLOSE)
        return
    end
    local ok, why = LootMaster.Award(wait.key, winner.name, "lockbox", { roll = r.roll, of = wait.n })
    if not ok then ns.Print(AMBER .. "lockbox: " .. tostring(why) .. "." .. CLOSE) end
end

local function OnSystem(_, text)
    text = R(text)
    if type(text) ~= "string" or not rollPattern then return end
    local r = Loot.ParseRoll(text, rollPattern)
    if not r then return end
    if lockbox and r.min == 1 and r.max == lockbox.n and LootMaster.NameKey(r.who) == LootMaster.NameKey(me.name) then
        OnLockboxRoll(r)
        return
    end
    local it = rolling and Find(rolling)
    if not (it and it.roll) then return end
    local member = LootMaster.FindMember(members, r.who)
    local canUse = nil
    if member then canUse = Loot.CanUse(member.class, it.roll.item) end
    LootRolls.Add(it.roll, r, member and { name = member.name, guid = member.guid, class = member.class },
        canUse, Now())
    Notify("rolls")
end

--------------------------------------------------------------------------------
-- The raider's side of a roll
--------------------------------------------------------------------------------

function LootMaster.Incoming() return incoming end

function LootMaster.Roll(kind)
    if not incoming then return false, "no roll is open" end
    if kind ~= "Pass" then
        local max = LootMaster.ROLL_MAX_BY_KIND[kind]
        if not max then return false, "not a roll" end
        Call(RandomRoll, 1, max)
    end
    incoming = nil
    Notify("incoming")
    return true
end

local function OnRollStart(msg, from, channel, again)
    local m = LootMaster.CheckRollStart(msg)
    if not (m and LootMaster.Accept("lr", channel)) then return end
    if not FromGroupLooter("lr", from, function() OnRollStart(msg, from, channel, true) end, again) then return end
    if m.only and not InNames(m.only, me.name) then return end
    local _, link = Call(C_Item and C_Item.GetItemInfo, m.i)
    incoming = { s = m.s, itemId = m.i, link = R(link), closes = Now() + m.sec, only = m.only, from = from }
    Notify("incoming")
end

local function OnRollEnd(msg, from, channel)
    local m = LootMaster.CheckRollEnd(msg)
    if m and LootMaster.Accept("lx", channel) and incoming and incoming.s == m.s and LootMaster.FromLooter(members, from, incoming.from) then
        incoming = nil
        Notify("incoming")
    end
end

-- An award the group's looter made, for this client's history. A looter that cannot be told
-- for certain ("unknown") is not taken at their word here. at: when the message came.
local function KeepTold(m, from, at)
    if AdmitNow(from) ~= "ok" then return end
    local by = LootMaster.FindMember(members, from)
    by = by and by.name or Name.Whole(from)
    local history, where = HistoryPlace(m.i, nil, by, at, false)
    if not (history and by) then return end
    local winner = LootMaster.FindMember(members, m.w)
    LootHistory.Told(history, { at = at, itemId = m.i, instanceId = where.instanceId,
        instanceName = where.instanceName, difficulty = where.difficulty or 0,
        name = winner and winner.name or m.w, guid = winner and winner.guid, how = m.how, by = by })
    HistoryChanged()
end

-- at: when the message first came, for one held through combat.
local function OnAward(msg, from, channel, again, at)
    local m = LootMaster.CheckAward(msg)
    if not (m and LootMaster.Accept("lw", channel)) then return end
    at = at or ServerNow()
    if not FromGroupLooter("lw", from, function() OnAward(msg, from, channel, true, at) end, again) then return end
    KeepTold(m, from, at)
    if incoming and incoming.s == m.s then incoming = nil; Notify("incoming") end
    if council and council.s == m.s then
        council.awarded[m.i] = m.w
        Notify("council")
    end
    -- A council member's card shows the winner crossed off from now on, when the session's
    -- looter says so (from is the sender name, as council.from is).
    if council and LootMaster.IsCouncil() and council.from and LootMaster.FromLooter(members, from, council.from) then
        local winner = LootMaster.FindMember(members, m.w)
        if winner and winner.guid then WinnerWhy(m.i, winner, nil); Notify("council") end
    end
end

-- Follows the looter's undo: the winner is no longer crossed off on this client's card.
local function OnUndo(msg, from, channel, again)
    local m = LootMaster.CheckUndo(msg)
    if not (m and LootMaster.Accept("lu", channel)) then return end
    if not FromGroupLooter("lu", from, function() OnUndo(msg, from, channel, true) end, again) then return end
    local history = ns.db and ns.db.lootHistory
    if type(history) == "table" and AdmitNow(from) == "ok" then
        local by, winner = LootMaster.FindMember(members, from), LootMaster.FindMember(members, m.w)
        if LootHistory.UndoTold(history, m.i, winner and winner.name or m.w, by and by.name or from, ServerNow()) then
            HistoryChanged()
        end
    end
    if not council then return end
    local name = m.w
    if council.s == m.s and council.awarded[m.i] then
        name = name or council.awarded[m.i]
        council.awarded[m.i] = nil
    end
    -- Same guard as OnAward's cross-off, which also takes awards made outside the session:
    -- only a council member, from the session's looter.
    local winner = name and LootMaster.FindMember(members, name)
    if winner and winner.guid and LootMaster.IsCouncil() and council.from
        and LootMaster.FromLooter(members, from, council.from) then
        UncrossWinner(m.i, winner)
    end
    Notify("council")
end

--------------------------------------------------------------------------------
-- Council
--------------------------------------------------------------------------------

local function GuildRanks()
    local out = {}
    local n = R(Call(GetNumGuildMembers)) or 0
    for i = 1, math.min(n, 1000) do
        local name, _, rankIndex = Call(GetGuildRosterInfo, i)
        local key = LootMaster.NameKey(R(name))
        if key then out[key] = R(rankIndex) end
    end
    return out
end

function LootMaster.Council() return council end

function LootMaster.IsCouncil()
    if not council then return false end
    return council.mine == true or InNames(council.names, me.name)
end

local function NewCouncil(s, ids, sec, names, mine)
    -- One session at a time: what an earlier one left undecided can be started again.
    for _, it in ipairs(items) do
        if it.state == "council" and it.s ~= s then it.state, it.s = "waiting", nil end
    end
    council = { s = s, items = ids, sec = sec, closes = Now() + sec, names = names, mine = mine,
        session = LootCouncil.New(ids, sec, Now(), names), myAnswers = {}, awarded = {},
        from = mine and me.name or nil }
    C_Timer.After(sec + 1, function()
        if council and council.s == s then Notify("council") end
    end)
    Notify("council")
end

function LootMaster.StartCouncil()
    local ok, why = LootMaster.IsLooter()
    if not ok then return false, why end
    local list = {}
    for _, it in ipairs(items) do
        if it.mode == "council" and it.state == "waiting" and #list < LootMaster.MAX_ITEMS then list[#list + 1] = it end
    end
    if #list == 0 then return false, "no waiting items are set to Council" end
    local roster = TonightRoster()
    ReadMembers()
    local ranks = roster and roster.councilRanks and #roster.councilRanks > 0 and GuildRanks() or nil
    local names = LootMaster.CouncilNames(roster, members, ranks, me.name)
    return WhenFree("The council session", function()
        local sec = LootMaster.Clamp(Settings().councilSeconds, LootMaster.COUNCIL_MIN, LootMaster.COUNCIL_MAX,
            LootMaster.COUNCIL_DEFAULT)
        local s = SessionId()
        local ids = {}
        for _, it in ipairs(list) do
            -- Held through a boss fight, an item may have been given out meanwhile.
            if it.state == "waiting" and Find(it.key) == it then
                ids[#ids + 1] = it.itemId
                it.state, it.s = "council", s
            end
        end
        if #ids == 0 then return end
        NewCouncil(s, ids, sec, names, true)
        Send({ t = "cs", s = s, items = ids, sec = sec, c = names })
        Say(string.format("Loot council: %d item%s. Answer in the MFD popup, %d seconds.", #ids,
            #ids == 1 and "" or "s", sec), Settings().warning)
        Notify("items")
    end)
end

local function Equipped(itemId)
    local slots = LootMaster.EQUIP_SLOTS[ItemFor(itemId).s or ""]
    if not slots then return nil end
    return LootMaster.ItemId(R(Call(GetInventoryItemLink, "player", slots[1])))
end

function LootMaster.Answer(itemId, answer, note)
    if not council then return false, "no council session" end
    note = LootMaster.Text(note or "", true) or ""
    local e = Equipped(itemId)
    local ok, why = LootCouncil.Answer(council.session, me.name, itemId, answer, note, e, Now())
    if not ok then return false, why end
    council.myAnswers[itemId] = answer
    Send({ t = "ca", s = council.s, i = itemId, a = answer, n = note, e = e })
    Notify("council")
    return true
end

function LootMaster.Vote(itemId, candidate)
    if not council then return false, "no council session" end
    if not LootMaster.IsCouncil() then return false, "you are not on the council" end
    local ok, why = LootCouncil.Vote(council.session, me.name, itemId, candidate, Settings().voteSelf == true)
    if not ok then return false, why end
    Send({ t = "cv", s = council.s, i = itemId, c = candidate })
    Notify("council")
    return true
end

local function OnCouncilStart(msg, from, channel, again)
    local m = LootMaster.CheckCouncilStart(msg)
    if not (m and LootMaster.Accept("cs", channel)) then return end
    if not FromGroupLooter("cs", from, function() OnCouncilStart(msg, from, channel, true) end, again) then return end
    NewCouncil(m.s, m.items, m.sec, m.c, false)
    council.from = from
end

-- LibICComm hands a handler the sender's NAME, not a GUID. The group member it means, or nil
-- when the sender is not in the group.
function LootMaster.CouncilFrom(members, from)
    local m = LootMaster.FindMember(members, from)
    return m and m.name or nil
end

-- A received answer: counted for the group member who sent it. Returns ok, why.
function LootMaster.TakeAnswer(session, members, from, m, now)
    local who = LootMaster.CouncilFrom(members, from)
    if not who then return false, "sender is not in the group" end
    return LootCouncil.Answer(session, who, m.i, m.a, m.n, m.e, now)
end

-- A received vote: the council's own rule decides, and a vote for yourself is allowed.
function LootMaster.TakeVote(session, members, from, m)
    local who = LootMaster.CouncilFrom(members, from)
    if not who then return false, "sender is not in the group" end
    return LootCouncil.Vote(session, who, m.i, m.c, true)
end

local function OnCouncilAnswer(msg, from, channel)
    local m = LootMaster.CheckAnswer(msg)
    if not (m and LootMaster.Accept("ca", channel) and council and council.s == m.s) then return end
    if not LootMaster.TakeAnswer(council.session, members, from, m, Now()) then return end
    if LootMaster.IsCouncil() then Notify("council") end
end

local function OnCouncilVote(msg, from, channel)
    local m = LootMaster.CheckVote(msg)
    if not (m and LootMaster.Accept("cv", channel) and council and council.s == m.s) then return end
    if not LootMaster.TakeVote(council.session, members, from, m) then return end
    if LootMaster.IsCouncil() then Notify("council") end
end

-- Loot this player had in the last 12 hours.
local function Tonight(guid)
    local history = ns.db and ns.db.lootHistory
    if not (guid and history) then return 0 end
    return LootHistory.Since(history, guid, ServerNow() - ((ns.Attendance and ns.Attendance.NIGHT_GAP) or 43200))
end

-- Pure: the nights in `nights` from `since` on at whose first kill `guid` was present. A
-- player listed with present = false (seen that night, not at the kill) does not count; a
-- v1 player (no `present`) does.
function LootMaster.AttendedCount(nights, guid, since)
    if not (guid and type(nights) == "table") then return nil end
    local n = 0
    for _, night in ipairs(nights) do
        if (night.night or 0) >= (since or 0) then
            for _, p in ipairs(night.players or {}) do
                if p.guid == guid and p.present ~= false then n = n + 1; break end
            end
        end
    end
    return n
end

-- Raid nights this player was at in the last `days` days (30 unless given), from MFD's
-- attendance record.
local function Attended(guid, days)
    local nights = ns.db and ns.db.attendance and ns.db.attendance.nights
    return LootMaster.AttendedCount(nights, guid, ServerNow() - (days or 30) * 86400)
end

--------------------------------------------------------------------------------
-- The looter's list
--------------------------------------------------------------------------------

function LootMaster.Items() return items end
function LootMaster.Selected() return selected and Find(selected) or nil end
function LootMaster.Select(key) selected = key; Notify("items") end
function LootMaster.Members() return members end
function LootMaster.Queue() return queue.entries end
function LootMaster.Me() return me.name end

function LootMaster.SetMode(key, mode)
    local it = Find(key)
    if not it or (mode ~= "roll" and mode ~= "council") then return false, "no such item or mode" end
    if it.state ~= "waiting" then return false, "it has started" end
    it.mode = mode
    Notify("items")
    return true
end

function LootMaster.Remove(key)
    if rolling == key then return false, "the roll is still running" end
    for i, it in ipairs(items) do
        if it.key == key then
            if it.giving then return false, "the loot window is handing it over" end
            table.remove(items, i)
            if selected == key then selected = items[1] and items[1].key or nil end
            Notify("items")
            return true
        end
    end
    return false, "no such item"
end

function LootMaster.AddLink(link)
    link = R(link)
    local itemId = LootMaster.ItemId(link)
    if not itemId then return false, "that is not an item link" end
    local it = AddItem(itemId, link, nil)
    selected = it.key
    Notify("items")
    return true, it
end

--[[
Rows for an item. Rolls: LootRolls.Ranking's rows. Council (council members only):
LootCouncil.Rows joined with class, can-use, loot in the last 12 hours and attendance.
Returns rows and "roll" | "council".
]]
function LootMaster.Rows(key)
    local it = Find(key)
    if not it then return {}, "roll" end
    if council and it.s == council.s and it.mode == "council" then
        if not LootMaster.IsCouncil() then return {}, "council" end
        local rows = LootCouncil.Rows(council.session, it.itemId)
        local item = ItemFor(it.itemId)
        for _, row in ipairs(rows) do
            local m = LootMaster.FindMember(members, row.who)
            row.class = m and m.class
            row.canUse = nil
            if m then row.canUse = Loot.CanUse(m.class, item) end
            row.tonight = m and Tonight(m.guid) or 0
            row.attended = m and Attended(m.guid) or nil
        end
        return rows, "council"
    end
    if it.mode == "council" then return {}, "council" end
    if it.roll then return LootRolls.Ranking(it.roll), "roll" end
    return {}, "roll"
end

-- A council member who is not the looter sees the session's items here.
function LootMaster.CouncilItems()
    if not council then return {} end
    local out = {}
    for _, id in ipairs(council.items) do
        local _, link = Call(C_Item and C_Item.GetItemInfo, id)
        out[#out + 1] = { itemId = id, link = R(link), awarded = council.awarded[id] }
    end
    return out
end

function LootMaster.CouncilRows(itemId)
    if not (council and LootMaster.IsCouncil()) then return {} end
    local rows = LootCouncil.Rows(council.session, itemId)
    local item = ItemFor(itemId)
    for _, row in ipairs(rows) do
        local m = LootMaster.FindMember(members, row.who)
        row.class = m and m.class
        row.canUse = nil
        if m then row.canUse = Loot.CanUse(m.class, item) end
        row.tonight = m and Tonight(m.guid) or 0
        row.attended = m and Attended(m.guid) or nil
    end
    return rows
end

--[[
The loot card's rows for one council item: LootCard.Rows over CouncilRows, with ctx built
from the live client and the companion's inbox, sorted by LootCard.Sort. Council members
only ({} otherwise). The footer is what the card's footer line reads:
{ doc, guild, team, phase }, any of them nil when it is not known.
An item the client has not cached has no item level, so its upgrade reads unknown; nothing
here waits for it (the card is drawn again on the next "council" notification).
]]
LootMaster.CARD_DAYS = 28          -- the card's local attendance window

local function ItemLevel(itemId)
    if not itemId then return nil end
    local _, _, _, level = Call(C_Item and C_Item.GetItemInfo, itemId)
    level = R(level)
    return type(level) == "number" and level or nil
end

-- The team tonight's roster is bound to (Roster.TeamFor, lane A1's team binding), or nil.
local function CurrentTeamId()
    local size = ns.RosterApply and ns.RosterApply.Tonight and ns.RosterApply.Tonight()
    if not size or not ns.Roster or not ns.Roster.TeamFor then return nil end
    return (ns.Roster.TeamFor(ns.db, tonumber(size)))
end

-- Pure: the part of the card's context that comes from the guild document. The team is the
-- bound one (Roster.TeamFor) when the guild has it, else the raid majority (GuildData.Team).
function LootMaster.CardBase(doc, guildName, teamId, raidGuids, phase, itemId, crossedStore)
    local GuildData = ns.GuildData
    local guild = guildName ~= nil and GuildData.Guild(doc, guildName) or nil
    phase = phase or {}
    local team = guild and GuildData.Team(guild, teamId, raidGuids) or nil
    local ctx = { itemId = itemId, doc = doc, guild = guild, team = team, phaseId = phase.id,
        phaseStart = phase.startedAt,
        crossed = ns.LootCard.Crossed(crossedStore, phase.id, team and team.id, itemId) }
    return ctx, { doc = doc, guild = guild, team = team, phase = phase }
end

-- The context LootCard.Rows reads, and the footer facts. No council needed: an award on a
-- non-council item builds the winner's prio entry from it too.
CardCtx = function(itemId)
    local GuildData = ns.GuildData
    local mine = GuildData.me
    local phase = GuildData.Phase()
    local raidGuids = {}
    for _, m in ipairs(members) do
        if type(m.guid) == "string" then raidGuids[#raidGuids + 1] = m.guid end
    end
    local teamId = CurrentTeamId()
    local ctx, extra = LootMaster.CardBase(GuildData.Current(), type(mine) == "table" and mine.guild or nil,
        teamId, raidGuids, phase, itemId, ns.db and ns.db.prioCrossed)
    ctx.slots = LootMaster.EQUIP_SLOTS[ItemFor(itemId).s or ""] or {}
    ctx.member = function(who)
        local m = LootMaster.FindMember(members, who)
        return m and { guid = m.guid, class = m.class } or nil
    end
    ctx.ilvl = ItemLevel
    ctx.history = ns.db and ns.db.lootHistory
    ctx.attendance = function(guid) return Attended(guid, LootMaster.CARD_DAYS) end
    ctx.ownWish = function(guid)
        local store = ns.db and ns.db.wishlists
        if guid == nil or guid ~= me.guid or type(store) ~= "table" then return nil end
        return ns.Wishlist.Get(store, guid, phase.id)
    end
    return ctx, extra
end

-- Pure: what an award keeps and crosses off for a winner, from the card context. Returns
-- why ({ prio?, council? }) and whether the winner was crossed off (written into store).
function LootMaster.AwardWhy(ctx, extra, winner, detail, store, at)
    local cr = { who = winner.name, answer = detail and detail.answer, votes = detail and detail.votes or 0,
        voters = detail and detail.voters or {} }
    local row = ns.LootCard.Rows({ cr }, ctx)[1]
    local teamId, phaseId = extra.team and extra.team.id, extra.phase and extra.phase.id
    local why = ns.LootCard.Why(row, teamId, phaseId)
    if row.prio and teamId and phaseId and winner.guid and store then
        ns.LootCard.Cross(store, phaseId, teamId, ctx.itemId, winner.guid, at)
    end
    return why, row
end

function LootMaster.CardRows(itemId)
    if not (council and LootMaster.IsCouncil()) then return {}, {} end
    local ctx, extra = CardCtx(itemId)
    local rows = ns.LootCard.Sort(ns.LootCard.Rows(LootMaster.CouncilRows(itemId), ctx))
    return rows, extra
end

--------------------------------------------------------------------------------
-- Trades: the looter presses Trade, MFD never does. Any trade with a player who is owed
-- something gets their items put in, whoever opened it and however many they won.
--------------------------------------------------------------------------------

-- Gives a queued item from the loot window when it is still in the one open now. Returns
-- nil when it is not there, else true, or false and why.
local function GiveQueued(e)
    local it = e.key and Find(e.key)
    if not (it and it.slot and not it.giving and WindowOpen()) then return nil end
    local plan, slot = WindowPlan(it, e.to)
    if plan.action == "refuse" then return false, plan.why end
    if plan.action ~= "give" or not slot then return nil end
    e.state, e.note = "giving", "giving it from the loot window"
    GiveFromWindow(it, { name = e.to, guid = e.guid }, e.how, plan, slot, e)
    Notify("queue")
    return true
end

function LootMaster.Trade(id)
    local e = LootMaster.QueueGet(queue, id)
    if not e then return false, "no such entry" end
    if e.state == "giving" then return false, "the loot window is handing it over" end
    local given, whyNot = GiveQueued(e)
    if given ~= nil then return given, whyNot end
    if trading or openTrade then return false, "a trade is already open" end
    ReadMembers()
    local m = LootMaster.FindMember(members, e.to)
    if not (m and m.unit) then return false, e.to .. " is not in the group" end
    local bag, why = FindTradable(e.itemId)
    if not bag then
        local name = LootMaster.LinkName(e.link) or "the item"
        if why == "bound" then
            e.note = "soulbound and past its trade time: it can't be traded"
            Notify("queue")
            return false, name .. " is soulbound and can no longer be traded"
        end
        return false, name .. " is not in your bags"
    end
    local mine = { id = id, at = Now() }
    trading = mine
    lastTradeError = nil
    e.state, e.note = "opening", "asking " .. e.to .. " to trade"
    Call(InitiateTrade, m.unit)
    C_Timer.After(LootMaster.TRADE_WAIT, function()
        if trading == mine then
            trading = nil
            e.state, e.note = "waiting", lastTradeError or "the trade did not open"
            Notify("queue")
        end
    end)
    Notify("queue")
    return true
end

function LootMaster.Drop(id)
    local e = LootMaster.QueueGet(queue, id)
    if not e then return false, "no such entry" end
    if e.state == "giving" then return false, "the loot window is handing it over" end
    if e.state == "opening" or e.state == "open" or e.state == "placed" then
        return false, "close the trade first"
    end
    LootMaster.QueueRemove(queue, id)
    Notify("queue")
    return true
end

-- Who the open trade is with: the "NPC" unit while a trade is up, else the name the trade
-- window shows, whichever has the whole two-part name.
local function TradePartner()
    local first, second = Call(UnitName, "NPC")
    local name = Name.Join(R(first), R(second))
    if name and name:find(" ", 1, true) then return name end
    local shown = R(Call(function() return TradeFrameRecipientNameText:GetText() end))
    if type(shown) == "string" then
        shown = Util.Trim((shown:gsub("[%(%)%*]", "")))
        if shown ~= "" and (not name or shown:find(" ", 1, true)) then return shown end
    end
    return name
end

local function TradeLink(slot)
    return R(Call(GetTradePlayerItemLink, slot))
end

-- The first trade slot of ours that is empty and not spoken for by an item on its way.
local function FreeTradeSlot(t)
    for slot = 1, LootMaster.TRADE_SLOTS do
        local spoken = false
        for _, at in pairs(t.placed) do if at == slot then spoken = true end end
        if not spoken and TradeLink(slot) == nil then return slot end
    end
    return nil
end

local PlaceNext

-- Looks at the trade a moment after the last item went in: what bounced back out is put in
-- once more, then left to the looter's hand.
local function CheckPlaced(t)
    if openTrade ~= t then return end
    local again = {}
    for _, e in ipairs(t.entries) do
        local slot = t.placed[e.id]
        if slot then
            if LootMaster.ItemId(TradeLink(slot)) == e.itemId then
                e.state, e.note = "placed", "in the trade: press Trade"
            elseif not t.retried then
                t.placed[e.id] = nil
                again[#again + 1] = e
            else
                e.note = "drag " .. (LootMaster.LinkName(e.link) or "the item") .. " into the trade yourself"
            end
        end
    end
    t.retried = true
    Notify("queue")
    if #again > 0 then
        t.used = {}
        PlaceNext(t, again, 1)
    end
end

-- Puts list[i] into the trade, then the next a moment later: the client can throw items
-- back out when they go in too fast.
PlaceNext = function(t, list, i)
    if openTrade ~= t then return end
    local e = list[i]
    if not e then
        C_Timer.After(LootMaster.PLACE_CHECK, function() CheckPlaced(t) end)
        return
    end
    local bag, slot, bind = FindTradable(e.itemId, t.used)
    local to = bag and FreeTradeSlot(t)
    if to then
        t.used[bag .. ":" .. slot] = true
        t.placed[e.id], t.bind[e.id] = to, bind
        Call(ClearCursor)
        Call(C_Container.PickupContainerItem, bag, slot)
        Call(ClickTradeButton, to)
        Call(ClearCursor)
    elseif bag then
        e.note = "the trade is full: trade again for this one"
    else
        e.note = slot == "bound" and "soulbound and past its trade time: it can't be traded" or "not in your bags"
    end
    C_Timer.After(LootMaster.PLACE_GAP, function() PlaceNext(t, list, i + 1) end)
end

local function OnTradeShow()
    local asked = trading and LootMaster.QueueGet(queue, trading.id)
    trading, openTrade = nil, nil
    local partner = TradePartner()
    local owed = LootMaster.OwedTo(queue, partner, members, asked, function(e)
        return FindTradable(e.itemId) ~= nil
    end)
    if asked and not LootMaster.TradeMatches(asked, partner, members) then
        -- Only the winner's trade gets the item: it keeps waiting for the right one.
        ns.Print(AMBER .. (partner and ("this trade is with " .. partner .. ", not " .. asked.to)
            or "can't read who this trade is with") .. "; " .. (LootMaster.LinkName(asked.link) or "the item")
            .. " was not put in (drag it in yourself if it is right)." .. CLOSE)
        asked.state, asked.note = "waiting", "the trade was with someone else"
        Notify("queue")
    elseif asked and owed[1] ~= asked then
        asked.state, asked.note = "waiting", "not in your bags, or no longer tradable"
        Notify("queue")
    end
    if #owed == 0 then return end
    lastTradeError = nil
    local t = { partner = partner, entries = owed, before = {}, placed = {}, used = {}, bind = {}, at = Now() }
    openTrade = t
    for _, e in ipairs(owed) do
        t.before[e.itemId] = t.before[e.itemId] or CountInBags(e.itemId)
        e.state, e.note = "open", "putting it in the trade"
    end
    Notify("queue")
    PlaceNext(t, owed, 1)
end

-- What the bags say once the trade has closed. waited: they were already given longer.
local function SettleTrade(t, waited)
    local after = {}
    for id in pairs(t.before) do after[id] = CountInBags(id) end
    local gone = LootMaster.TradeGone(t.entries, t.before, after)
    -- The client said the trade went through but the bags have not caught up yet.
    if next(gone) == nil and next(t.placed) ~= nil and lastTradeDone and lastTradeDone >= t.at and not waited then
        C_Timer.After(1, function() SettleTrade(t, true) end)
        return
    end
    for _, e in ipairs(t.entries) do
        -- Taken off the queue meanwhile, or never put in: its own note already says why.
        if LootMaster.QueueGet(queue, e.id) and (gone[e.id] or t.placed[e.id]) then
            LootMaster.QueueClosed(e, not gone[e.id], lastTradeError)
            if e.state ~= "done" and t.bind[e.id] == "window" then
                e.note = e.note .. " (a soulbound item inside its trade time: not yet seen working on Forever)"
            end
        elseif e.state ~= "done" then
            e.state = "waiting"
        end
    end
    Notify("queue")
end

local function OnTradeClosed()
    local t = openTrade
    if not t then return end
    openTrade = nil
    C_Timer.After(LootMaster.CLOSE_CHECK, function() SettleTrade(t, false) end)
end

local function OnUIInfo(_, _, message)
    local done = R(ERR_TRADE_COMPLETE)
    if done and R(message) == done then lastTradeDone = Now() end
end

local function OnUIError(_, _, message)
    message = R(message)
    if trading or openTrade then lastTradeError = message end
    -- The game answers in the order it was asked, so an error belongs to the oldest.
    local why = gives[1] and GiveError(message)
    if why then GiveFailed(gives[1], why, true) end
end

--------------------------------------------------------------------------------
-- Loot window and kills
--------------------------------------------------------------------------------

local function OnEncounterEnd(_, encounterID, name, _, _, success)
    success = R(success)
    if success == 1 or success == true then
        lastKill = { at = ServerNow(), encounterId = R(encounterID), name = R(name) }
    end
end

local function OnLootOpened()
    lootOpen = true
    local n = R(Call(GetNumLootItems)) or 0
    local seen = {}
    for slot = 1, n do
        local link = R(Call(GetLootSlotLink, slot))
        local itemId = LootMaster.ItemId(link)
        if itemId then
            local _, _, _, _, quality = Call(GetLootSlotInfo, slot)
            local source = R(Call(GetLootSourceInfo, slot))
            seen[#seen + 1] = { slot = slot, itemId = itemId, link = link, quality = R(quality),
                source = type(source) == "string" and source or nil }
        end
    end
    -- Drops after a kill, in any loot mode: the loot table's in-game capture. They feed the
    -- site's loot tables and are not shown in the history, so its raid-only rule and "Keep
    -- history for" level do not apply.
    local boss = BossNow()
    local where = Where()
    local history = ns.db and ns.db.lootHistory
    if boss and type(history) == "table" and (where.kind == "raid" or where.kind == "party") then
        for _, d in ipairs(seen) do
            if (d.quality or 0) >= LootMaster.MIN_QUALITY then
                LootHistory.Drop(history, { at = ServerNow(), itemId = d.itemId, instanceId = where.instanceId or 0,
                    instanceName = where.instanceName, difficulty = where.difficulty or 0, boss = boss, via = "window",
                    lootMaster = { name = me.name, guid = me.guid } })
            end
        end
    end
    -- The master looter's list: what is at or over the loot threshold.
    local method = MethodNow()
    if not (Grouped() and method.master and method.isMe) then return end
    local threshold = R(Call(GetLootThreshold)) or 2
    local listed = {}
    for _, d in ipairs(seen) do
        if (d.quality or 0) >= threshold then listed[#listed + 1] = d end
    end
    local fresh = LootMaster.MatchDrops(items, listed)
    for _, d in ipairs(fresh) do
        local it = AddItem(d.itemId, d.link, d)
        -- After a /reload, or once taken off the list, an owed item still on the corpse is that
        -- debt, not a new item to give out. Debts the bags can pay are not on the corpse.
        local owed = {}
        for _, e in ipairs(queue.entries) do
            if e.state == "waiting" and e.itemId == d.itemId and not (e.key and Find(e.key)) then
                owed[#owed + 1] = e
            end
        end
        if #owed > CountInBags(d.itemId) then
            local e = owed[1]
            e.key = it.key
            it.state, it.awardedTo, it.how = "awarded", e.to, e.how
            it.awardGuid, it.awardId = e.guid, e.awardId
        end
    end
    if #listed > 0 then Notify("items") end
    if #fresh > 0 then OpenWindow() end
end

-- A slot emptied: the item we were handing over went, or the looter took it to trade later.
local function OnLootSlotCleared(_, slot)
    slot = R(slot)
    if slot == nil then return end
    for _, it in ipairs(items) do
        if it.slot == slot then
            it.slot, it.cleared = nil, true
            if it.giving then
                windowGave[#windowGave + 1] = { itemId = it.itemId, to = LootMaster.NameKey(it.awardedTo), at = Now() }
                GiveDone(it)
            end
        end
    end
    Notify("items")
end

local function OnLootClosed()
    lootOpen = false
    for _, it in ipairs(items) do it.slot = nil end
    Notify("items")
end

local function OnRoster()
    ReadMembers()
    if not Restrict.InCombat() then ReleaseHeld() end
    local it = rolling and Find(rolling)
    if it and it.roll then
        for _, r in ipairs(it.roll.rolls) do
            if not LootMaster.FindMember(members, r.who) then LootRolls.Left(it.roll, r.who) end
        end
        Notify("rolls")
    end
end

-- The client's events by name, for the cases that drive a whole hand-out headless.
LootMaster.Handlers = {
    ENCOUNTER_END = OnEncounterEnd,
    LOOT_OPENED = OnLootOpened, LOOT_SLOT_CLEARED = OnLootSlotCleared, LOOT_CLOSED = OnLootClosed,
    TRADE_SHOW = OnTradeShow, TRADE_CLOSED = OnTradeClosed, UI_ERROR_MESSAGE = OnUIError,
    UI_INFO_MESSAGE = OnUIInfo, CHAT_MSG_LOOT = OnLootLine, GROUP_ROSTER_UPDATE = OnRoster,
}
-- And the messages the history learns from: fn(msg, from, channel).
LootMaster.Messages = { lw = OnAward, lu = OnUndo }

function LootMaster.Listen(key, fn) listeners[key] = fn end
function LootMaster.Unlisten(key) listeners[key] = nil end

--------------------------------------------------------------------------------
-- Commands and start
--------------------------------------------------------------------------------

ns.AddCommand("looter", "open the master looter window", function()
    if not started then ns.Print("the master looter has not started.") return end
    OpenWindow()
end)

ns.AddCommand("lootadd", "add an item to the master looter's list (shift-click it in)", function(rest)
    local ok, why = LootMaster.AddLink(rest)
    if not ok then ns.Print(why .. ".") return end
    OpenWindow()
end, "lootadd [item link]")

ns.AddCommand("roll", "start a roll on an item (shift-click it in)", function(rest)
    local ok, it = LootMaster.AddLink(rest)
    if not ok then ns.Print(it .. ".") return end
    local going, why = LootMaster.StartRoll(it.key)
    if not going then ns.Print(why .. ".") end
    OpenWindow()
end, "roll [item link]")

ns.OnReady("lootmaster", function()
    if IC_HEADLESS then return end
    started = true
    rollPattern = Loot.RollPattern(R(RANDOM_ROLL_RESULT))
    comm = LibStub("LibICComm-1.0").New(LootMaster.PREFIX, {
        version = ns.VERSION,
        onDrop = function(entry, reason)
            Write("held", "loot message " .. tostring(entry and entry.msg and entry.msg.t) .. " dropped: "
                .. tostring(reason))
        end,
    })
    comm:On("lr", OnRollStart)
    comm:On("lx", OnRollEnd)
    comm:On("lw", OnAward)
    comm:On("lu", OnUndo)
    comm:On("cs", OnCouncilStart)
    comm:On("ca", OnCouncilAnswer)
    comm:On("cv", OnCouncilVote)
    -- One by one, guarded: an event this client refuses (UNIT_DESTROYED did) costs only itself.
    local function On(event, fn)
        local ok, err = pcall(ns.Events.On, event, "lootmaster", fn)
        if not ok then ns.Debug("loot: " .. event .. " not registered: " .. tostring(err)) end
    end
    On("ENCOUNTER_END", OnEncounterEnd)
    On("LOOT_OPENED", OnLootOpened)
    On("LOOT_SLOT_CLEARED", OnLootSlotCleared)
    On("LOOT_CLOSED", OnLootClosed)
    On("CHAT_MSG_SYSTEM", OnSystem)
    On("GROUP_ROSTER_UPDATE", OnRoster)
    On("PLAYER_REGEN_ENABLED", OnRoster)
    On("TRADE_SHOW", OnTradeShow)
    On("TRADE_CLOSED", OnTradeClosed)
    On("UI_ERROR_MESSAGE", OnUIError)
    On("UI_INFO_MESSAGE", OnUIInfo)
    On("CHAT_MSG_LOOT", OnLootLine)
    On("PARTY_LOOT_METHOD_CHANGED", function() Notify("items") end)
    Restrict.OnChange(function() RunHeld() end)
    queue = LootMaster.RestoreQueue(ns.cdb and ns.cdb.lootQueue, ServerNow())
    restored = true
    PersistQueue()
    ReadMembers()
end)

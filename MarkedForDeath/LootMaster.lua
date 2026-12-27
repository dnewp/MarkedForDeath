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
moment later; a failed check sends the item to the trade queue, or tells the looter to drag
it in. NOT yet seen: trading a soulbound raid drop inside its two-hour window, so a bound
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
LootMaster.PLACE_CHECK = 1         -- seconds before checking ClickTradeButton placed the item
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
    if not v or v ~= v then return default end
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

-- entry = { itemId, link, to, guid, how }; returns the stored entry, waiting.
function LootMaster.QueueAdd(q, entry)
    q.n = q.n + 1
    local e = { id = q.n, itemId = entry.itemId, link = entry.link, to = entry.to, guid = entry.guid,
        how = entry.how, state = "waiting", note = "" }
    q.entries[#q.entries + 1] = e
    return e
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

--[[
Whether a bag item can be traded, from its tooltip's lines (C_TooltipInfo.GetBagItem's
leftText). soulbound: the client's ITEM_SOULBOUND; window: the start of its
BIND_TRADE_TIME_REMAINING ("You may trade this item with players that were also eligible to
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
            if text:sub(1, #window) == window then open = true end
        end
    end
    if open then return "window" end
    if bound then return "bound" end
    return "free"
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
local trading                   -- { id, at, before, shown }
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

local function Notify(kind)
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

local heldMessages = {}   -- kind -> function: the latest refused message of each kind, kept through combat

-- A sender who is not the group's looter is dropped; the group is read once more first,
-- in case a master looter or leader change is not in `members` yet. In combat the roster
-- cannot be read, so the message is held and checked once more after combat (OnRoster).
-- redo re-runs the handler for that.
local function FromGroupLooter(kind, from, redo, again)
    local verdict = AdmitNow(from)
    if verdict == "no" then
        if Restrict.InCombat() and redo and not again then
            heldMessages[kind] = redo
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
    for _, redo in pairs(list) do redo() end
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

local function AddItem(itemId, link, slot)
    nextKey = nextKey + 1
    local it = { key = nextKey, itemId = itemId, link = link or ("item " .. itemId),
        name = LootMaster.LinkName(link) or ("item " .. itemId), slot = slot, mode = DefaultMode(),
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

local FindInBags

-- The bag item's bind state from its tooltip; "free" when the tooltip can't be read.
local function BindStateOf(itemId)
    local bag, slot = FindInBags(itemId)
    if not bag then return "free" end
    local data = Call(C_TooltipInfo and C_TooltipInfo.GetBagItem, bag, slot)
    if type(data) ~= "table" or type(data.lines) ~= "table" then return "free" end
    local lines = {}
    for i, line in ipairs(data.lines) do lines[i] = type(line) == "table" and R(line.leftText) or nil end
    local window = R(BIND_TRADE_TIME_REMAINING)
    window = type(window) == "string" and window:match("^(.-)%%") or nil
    return LootMaster.BindState(lines, R(ITEM_SOULBOUND), window)
end

FindInBags = function(itemId)
    for bag = 0, MAX_BAG do
        for slot = 1, MAX_SLOT do
            if LootMaster.ItemId(BagLink(bag, slot)) == itemId then return bag, slot end
        end
    end
    return nil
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

local function Record(it, winner, how, detail, why)
    local history = ns.db and ns.db.lootHistory
    if type(history) ~= "table" then return end
    local where = Where()
    local award = {
        at = ServerNow(), itemId = it.itemId, instanceId = where.instanceId or 0,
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
    LootHistory.Award(history, award)
    if ns.UI and ns.UI.Changed then pcall(ns.UI.Changed, "loot") end
end

local function ToQueue(it, winner, how, why)
    local e = LootMaster.QueueAdd(queue, { itemId = it.itemId, link = it.link, to = winner.name, guid = winner.guid,
        how = how })
    if why then e.note = why end
    Notify("queue")
    return e
end

local function Candidate(slot, name)
    local list = {}
    for i = 1, 40 do
        local c = R(Call(GetMasterLootCandidate, slot, i))
        if type(c) == "string" then list[i] = c end
    end
    return LootMaster.CandidateIndex(list, name)
end

local function Deliver(it, winner, how)
    local method = MethodNow()
    if lootOpen and it.slot and method.master and method.isMe ~= false then
        local index = Candidate(it.slot, winner.name)
        if not index then
            ToQueue(it, winner, how, "not on the loot window's list: loot it yourself, then trade")
            return
        end
        it.cleared = false
        Call(GiveMasterLoot, it.slot, index)
        Write("loot", "GiveMasterLoot " .. it.name .. " to " .. winner.name)
        -- Seen working (report 41); still checked, so a refusal sends it to the trade queue.
        C_Timer.After(LootMaster.GIVE_CHECK, function()
            if it.cleared then return end
            ToQueue(it, winner, how, "the loot window did not hand it over: loot it yourself, then trade")
            ns.Print(AMBER .. it.link .. " did not go from the loot window." .. CLOSE
                .. " Loot it yourself; it waits in the trade queue for " .. winner.name .. ".")
        end)
        return
    end
    if winner.guid and winner.guid == me.guid then return end   -- given to yourself: nothing to trade
    ToQueue(it, winner, how)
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
    it.state, it.awardedTo, it.how = "awarded", winner.name, how
    Say(LootMaster.AwardLine(it.link, winner.name, how, detail), false)
    Send({ t = "lw", s = it.s or "direct", i = it.itemId, w = winner.name, how = how })
    local why = WinnerWhy(it.itemId, winner, how == "council" and detail or nil)
    Record(it, winner, how, detail, why)
    Deliver(it, winner, how)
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
    -- One second past the close, so a line sent just before it has arrived.
    C_Timer.After(sec + 1, function() EndRoll(it, s) end)
    Notify("items")
end

function LootMaster.StartRoll(key)
    local it = Find(key)
    if not it then return false, "no such item" end
    if it.state == "awarded" then return false, "already given" end
    if it.state == "council" then return false, "this item is in a council session" end
    local ok, why = LootMaster.IsLooter()
    if not ok then return false, why end
    if rolling == key then return false, "already rolling" end
    if rolling then return false, "another roll is running" end
    return WhenFree("The roll on " .. it.name, function() BeginRoll(it, nil) end)
end

function LootMaster.RerollTies(key)
    local it = Find(key)
    if not (it and it.tied) then return false, "no tie to reroll" end
    if rolling then return false, "another roll is running" end
    local names = {}
    for i, r in ipairs(it.tied) do names[i] = r.who end
    return WhenFree("The reroll on " .. it.name, function() BeginRoll(it, names) end)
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
        lockbox = { key = key, n = n, at = Now() }
        Call(RandomRoll, 1, n)
        C_Timer.After(10, function()
            if lockbox and lockbox.key == key then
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
    if not m then return end
    if not FromGroupLooter("lr", from, function() OnRollStart(msg, from, channel, true) end, again) then return end
    if m.only and not InNames(m.only, me.name) then return end
    local _, link = Call(C_Item and C_Item.GetItemInfo, m.i)
    incoming = { s = m.s, itemId = m.i, link = R(link), closes = Now() + m.sec, only = m.only, from = from }
    Notify("incoming")
end

local function OnRollEnd(msg, from)
    local m = LootMaster.CheckRollEnd(msg)
    if m and incoming and incoming.s == m.s and LootMaster.FromLooter(members, from, incoming.from) then
        incoming = nil
        Notify("incoming")
    end
end

local function OnAward(msg, from, channel, again)
    local m = LootMaster.CheckAward(msg)
    if not m then return end
    if not FromGroupLooter("lw", from, function() OnAward(msg, from, channel, true) end, again) then return end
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
        for i, it in ipairs(list) do
            ids[i] = it.itemId
            it.state, it.s = "council", s
        end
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
    if not m then return end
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

local function OnCouncilAnswer(msg, from)
    local m = LootMaster.CheckAnswer(msg)
    if not (m and council and council.s == m.s) then return end
    if not LootMaster.TakeAnswer(council.session, members, from, m, Now()) then return end
    if LootMaster.IsCouncil() then Notify("council") end
end

local function OnCouncilVote(msg, from)
    local m = LootMaster.CheckVote(msg)
    if not (m and council and council.s == m.s) then return end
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
-- Trades: MFD opens the trade and places the item; the looter presses Trade.
--------------------------------------------------------------------------------

function LootMaster.Trade(id)
    local e = LootMaster.QueueGet(queue, id)
    if not e then return false, "no such entry" end
    if trading then return false, "a trade is already opening" end
    ReadMembers()
    local m = LootMaster.FindMember(members, e.to)
    if not (m and m.unit) then return false, e.to .. " is not in the group" end
    local before = CountInBags(e.itemId)
    if before == 0 then return false, "the item is not in your bags" end
    local bind = BindStateOf(e.itemId)
    if bind == "bound" then
        e.note = "soulbound and past its trade time: it can't be traded"
        Notify("queue")
        return false, (LootMaster.LinkName(e.link) or "the item") .. " is soulbound and can no longer be traded"
    end
    trading = { id = id, at = Now(), before = before, bind = bind }
    lastTradeError = nil
    e.state, e.note = "opening", "asking " .. e.to .. " to trade"
    Call(InitiateTrade, m.unit)
    C_Timer.After(LootMaster.TRADE_WAIT, function()
        if trading and trading.id == id and not trading.shown then
            trading = nil
            e.state, e.note = "waiting", lastTradeError or "the trade did not open"
            Notify("queue")
        end
    end)
    Notify("queue")
    return true
end

function LootMaster.Drop(id)
    if trading and trading.id == id then trading = nil end
    local e = LootMaster.QueueRemove(queue, id)
    Notify("queue")
    return e ~= nil
end

local function OnTradeShow()
    if not trading or Now() - trading.at > LootMaster.TRADE_WAIT then return end
    local e = LootMaster.QueueGet(queue, trading.id)
    if not e then trading = nil; return end
    trading.shown = true
    e.state = "open"
    local bag, slot = FindInBags(e.itemId)
    if bag then
        Call(C_Container.PickupContainerItem, bag, slot)
        Call(ClickTradeButton, 1)
    end
    -- Seen working (report 41); still checked, so a refusal says to drag it in.
    C_Timer.After(LootMaster.PLACE_CHECK, function()
        if LootMaster.ItemId(R(Call(GetTradePlayerItemLink, 1))) == e.itemId then
            e.state, e.note = "placed", "in the trade: press Trade"
        else
            Call(ClearCursor)
            e.note = "drag " .. (LootMaster.LinkName(e.link) or "the item") .. " into the trade yourself"
        end
        Notify("queue")
    end)
    Notify("queue")
end

local function OnTradeClosed()
    if not (trading and trading.shown) then return end
    local t = trading
    trading = nil
    C_Timer.After(0.5, function()
        local e = LootMaster.QueueGet(queue, t.id)
        if not e then return end
        LootMaster.QueueClosed(e, CountInBags(e.itemId) >= t.before, lastTradeError)
        if e.state ~= "done" and t.bind == "window" then
            e.note = e.note .. " (a soulbound item inside its trade time: not yet seen working on Forever)"
        end
        Notify("queue")
    end)
end

local function OnUIError(_, _, message)
    if trading then lastTradeError = R(message) end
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
            seen[#seen + 1] = { slot = slot, itemId = itemId, link = link, quality = R(quality) }
        end
    end
    -- Drops after a kill, in any loot mode: the loot table's in-game capture.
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
    local added = false
    for _, d in ipairs(seen) do
        if (d.quality or 0) >= threshold then
            local known = false
            for _, it in ipairs(items) do
                if it.slot == d.slot and it.itemId == d.itemId and it.state ~= "awarded" then known = true end
            end
            if not known then AddItem(d.itemId, d.link, d.slot); added = true end
        end
    end
    if added then
        Notify("items")
        OpenWindow()
    end
end

local function OnLootSlotCleared(_, slot)
    slot = R(slot)
    for _, it in ipairs(items) do
        if it.slot == slot then it.cleared = true end
    end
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
    Restrict.OnChange(function() RunHeld() end)
    ReadMembers()
end)

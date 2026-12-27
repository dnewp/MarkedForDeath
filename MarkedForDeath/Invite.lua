local addonName, ns = ...

--[[
Invite: whisper the keyword, get invited. The roster lane; design in
Docs/forever/specs/2026-11-10-mfd-roster-design.md (goal 1).

    Invite.Matches(text, keyword)   the whole whisper, trimmed, any case, is the keyword
    Invite.Allowed(cfg, who)        true, or false and why: guild / friends / anyone ticks
    Invite.Decide(state)            "invite", "convert", or nil and why

The driver below listens to CHAT_MSG_WHISPER and CHAT_MSG_BN_WHISPER only while auto-invite
is on. The friend and guild checks are the ones EllesmereUI's friends kit uses on this
client: C_BattleNet.GetGameAccountInfoByGUID (a Battle.net friend's character),
C_FriendList.IsFriend and IsGuildMember by GUID, with C_GuildInfo.MemberExistsByName as the
probed fallback. Invites go through C_PartyInfo.InviteUnit; the global InviteUnit is nil
on Forever. A party of five turns into a raid first (C_PartyInfo.ConvertToRaid), and the
invite follows once the client shows the raid, or is given up after 3 seconds with a line.
]]

ns.Invite = ns.Invite or {}
local Invite = ns.Invite
local Util = LibStub("LibICUtil-1.0")
local Restrict = LibStub("LibICRestrict-1.0")

Invite.CONVERT_WAIT = 3     -- seconds to see the raid after converting
Invite.MAX_RAID = 40

--------------------------------------------------------------------------------
-- Pure
--------------------------------------------------------------------------------

function Invite.Matches(text, keyword)
    if type(text) ~= "string" or type(keyword) ~= "string" then return false end
    local want = string.lower(Util.Trim(keyword))
    if want == "" then return false end
    return string.lower(Util.Trim(text)) == want
end

-- cfg: settings.roster.invite. who: { guild = bool, friend = bool }.
function Invite.Allowed(cfg, who)
    cfg, who = cfg or {}, who or {}
    if cfg.anyone == true then return true end
    if cfg.guild == true and who.guild == true then return true end
    if cfg.friends == true and who.friend == true then return true end
    local allowed = {}
    if cfg.guild == true then allowed[#allowed + 1] = "a guild member" end
    if cfg.friends == true then allowed[#allowed + 1] = "a friend" end
    if #allowed == 0 then return false, "no one is allowed: tick guild, friends or anyone" end
    return false, "not " .. table.concat(allowed, " or ")
end

--[[
state: { on, solo, leader, inRaid, size, already }. Returns "invite", "convert" (a party of
five that must become a raid first), or nil and why.
]]
function Invite.Decide(state)
    state = state or {}
    if state.on ~= true then return nil, "auto-invite is off" end
    if not state.solo and not state.leader then return nil, "you are not the group leader" end
    if state.already then return nil, "already in the group" end
    local size = state.size or 0
    if size >= Invite.MAX_RAID then return nil, "the raid is full" end
    if not state.solo and not state.inRaid and size >= 5 then return "convert" end
    return "invite"
end

--------------------------------------------------------------------------------
-- Driver
--------------------------------------------------------------------------------

local KEY = "invite"
local EVENTS = { "CHAT_MSG_WHISPER", "CHAT_MSG_BN_WHISPER" }
local listening = false
local pending = nil         -- { name, until } waiting for the raid after a convert

local function Cfg()
    local s = ns.db and ns.db.settings
    return s and s.enabled ~= false and s.roster and s.roster.invite or nil
end

local function Call(fn, ...)
    if type(fn) ~= "function" then return false end
    local ok, a = pcall(fn, ...)
    return ok, a
end

local function Plain(v) return Restrict.Readable(v) end

local function GroupState()
    local _, inGroup = Call(IsInGroup)
    local _, inRaid = Call(IsInRaid)
    local _, leader = Call(UnitIsGroupLeader, "player")
    local _, size = Call(GetNumGroupMembers)
    return { solo = not inGroup, inRaid = inRaid == true, leader = leader == true, size = Plain(size) or 0 }
end

local function InGroup(name)
    local _, party = Call(UnitInParty, name)
    local _, raid = Call(UnitInRaid, name)
    return Plain(party) == true or Plain(raid) ~= nil
end

-- Guild and friend answers for a character whisper's sender GUID and name.
local function Who(guid, name)
    local who = { guild = false, friend = false }
    if guid then
        if C_BattleNet and C_BattleNet.GetGameAccountInfoByGUID then
            local ok, info = Call(C_BattleNet.GetGameAccountInfoByGUID, guid)
            who.friend = ok and Plain(info) ~= nil
        end
        if not who.friend and C_FriendList and C_FriendList.IsFriend then
            local ok, yes = Call(C_FriendList.IsFriend, guid)
            who.friend = ok and Plain(yes) == true
        end
        if IsGuildMember then
            local ok, yes = Call(IsGuildMember, guid)
            who.guild = ok and Plain(yes) == true
        end
    end
    if not who.guild and name and C_GuildInfo and C_GuildInfo.MemberExistsByName then
        local ok, yes = Call(C_GuildInfo.MemberExistsByName, name)
        who.guild = ok and Plain(yes) == true
    end
    return who
end

local function Send(name)
    local ok = Call(C_PartyInfo and C_PartyInfo.InviteUnit, name)
    if ok then
        ns.Print("invited " .. name .. ".")
    else
        ns.Print("didn't invite " .. name .. ": the client refused the invite.")
    end
end

local function Handle(name, guid, isFriend)
    local cfg = Cfg()
    if not cfg then return end
    local who = Who(guid, name)
    if isFriend then who.friend = true end
    local allowed, why = Invite.Allowed(cfg, who)
    if not allowed then
        ns.Print("didn't invite " .. name .. ": " .. why .. ".")
        return
    end
    local state = GroupState()
    state.on, state.already = cfg.on == true, InGroup(name)
    local action, whyNot = Invite.Decide(state)
    if action == "invite" then
        Send(name)
    elseif action == "convert" then
        if not Call(C_PartyInfo and C_PartyInfo.ConvertToRaid) then
            ns.Print("didn't invite " .. name .. ": the party could not be turned into a raid.")
            return
        end
        ns.Print("the party is full; turning it into a raid to invite " .. name .. ".")
        local now = Plain(GetTime and GetTime()) or 0
        pending = { name = name, deadline = now + Invite.CONVERT_WAIT }
        C_Timer.After(Invite.CONVERT_WAIT, function()
            if pending and pending.name == name then
                pending = nil
                ns.Print("didn't invite " .. name .. ": the party did not become a raid.")
            end
        end)
    elseif whyNot and whyNot ~= "auto-invite is off" and whyNot ~= "you are not the group leader" then
        ns.Print("didn't invite " .. name .. ": " .. whyNot .. ".")
    end
end

local function OnRoster()
    if not pending then return end
    local state = GroupState()
    if state.inRaid then
        local name = pending.name
        pending = nil
        Send(name)
    end
end

local function OnWhisper(event, text, sender, ...)
    local cfg = Cfg()
    if not cfg or cfg.on ~= true then return end
    local plain = Plain(text)
    if not Invite.Matches(plain, cfg.keyword) then return end
    if event == "CHAT_MSG_BN_WHISPER" then
        -- The 13th payload value is the Battle.net account id; its online WoW character is
        -- the one invited, and a Battle.net friend always counts as a friend.
        local bnID = Plain((select(11, ...)))
        if not (C_BattleNet and C_BattleNet.GetAccountInfoByID) or not bnID then return end
        local ok, info = Call(C_BattleNet.GetAccountInfoByID, bnID)
        local game = ok and info and info.gameAccountInfo
        local name = game and Plain(game.characterName)
        if not name or name == "" or game.isOnline == false then
            ns.Print("didn't invite a Battle.net friend: they are not on a character here.")
            return
        end
        Handle(name, Plain(game.playerGuid), true)
        return
    end
    -- CHAT_MSG_WHISPER: the 12th payload value is the sender's GUID.
    local name = Plain(sender)
    if type(name) ~= "string" or name == "" then return end
    Handle(name, Plain((select(10, ...))), false)
end

-- Listens only while auto-invite is on. Call after any change to settings.roster.invite.
function Invite.Sync()
    local cfg = Cfg()
    local want = cfg ~= nil and cfg.on == true
    if want == listening then return end
    listening = want
    for _, event in ipairs(EVENTS) do
        if want then ns.Events.On(event, KEY, OnWhisper) else ns.Events.Off(event, KEY) end
    end
    if want then ns.Events.On("GROUP_ROSTER_UPDATE", KEY, OnRoster) else ns.Events.Off("GROUP_ROSTER_UPDATE", KEY) end
end

ns.AddCommand("invite", "auto-invite on whisper: status, on or off, or the keyword (invite word !inv)",
    function(rest)
        local s = ns.db and ns.db.settings and ns.db.settings.roster
        if not s then ns.Print("the saved settings are not in hand yet.") return end
        local word, arg = (rest or ""):match("^%s*(%S*)%s*(.-)%s*$")
        word = string.lower(word or "")
        if word == "on" or word == "off" then
            s.invite.on = word == "on"
            Invite.Sync()
            if ns.UI and ns.UI.Changed then pcall(ns.UI.Changed, "roster") end
        elseif word == "word" and arg ~= "" then
            s.invite.keyword = arg
            if ns.UI and ns.UI.Changed then pcall(ns.UI.Changed, "roster") end
        elseif word ~= "" then
            ns.Print("use /mfd invite on, off, or word <keyword>.")
            return
        end
        local from = {}
        if s.invite.guild then from[#from + 1] = "guild members" end
        if s.invite.friends then from[#from + 1] = "friends" end
        if s.invite.anyone then from = { "anyone" } end
        ns.Print(string.format("auto-invite is %s: whisper \"%s\" from %s.", s.invite.on and "on" or "off",
            tostring(s.invite.keyword), #from > 0 and table.concat(from, " or ") or "nobody"))
    end, "invite [on|off|word <keyword>]")

ns.OnReady("invite", function()
    if IC_HEADLESS then return end
    Invite.Sync()
end)

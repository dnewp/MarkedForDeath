local addonName, ns = ...

--[[
Tests_LootCouncil: cases for the loot council model (LootCouncil.lua).
]]

local T = ns.Tests
local LootCouncil = ns.LootCouncil

local COUNCIL = { "Aemon Dezeron", "Arlyn Stone" }

local function Session()
    return LootCouncil.New({ 10, 20 }, 60, 1000, COUNCIL)
end

T.Case("LootCouncil.IsMember: named members and council ranks", function()
    T.True(LootCouncil.IsMember("Arlyn Stone", 5, COUNCIL, nil), "named")
    T.True(LootCouncil.IsMember("arlyn stone", 5, COUNCIL, nil), "case aside")
    T.Eq(LootCouncil.IsMember("Bo", 5, COUNCIL, nil), false, "not named, no ranks")
    T.True(LootCouncil.IsMember("Bo", 1, COUNCIL, { [0] = true, [1] = true }), "an officer rank")
    T.Eq(LootCouncil.IsMember("Bo", 2, COUNCIL, { [0] = true, [1] = true }), false, "a lower rank")
end)

T.Case("LootCouncil.Answer: answers until the close, the last one counts", function()
    local s = Session()
    T.True(LootCouncil.Answer(s, "Bo", 10, "MS", "", nil, 1001), "an answer")
    T.True(LootCouncil.Answer(s, "Bo", 10, "BIS", "upgrade", nil, 1002), "a changed answer")
    T.Eq(LootCouncil.Rows(s, 10)[1].answer, "BIS", "the last answer counts")
    T.True(LootCouncil.Answer(s, "Sam-Oak", 10, "OS", "", nil, 1003), "a hyphened sender")
    T.True(LootCouncil.Answer(s, "Sam Oak", 10, "MS", "", nil, 1004), "the same player, spaced")
    T.Eq(#LootCouncil.Rows(s, 10), 2, "one row for Sam, whichever way the name is written")
    local ok, why = LootCouncil.Answer(s, "Bo", 10, "OS", "", nil, 1061)
    T.Eq(why, "closed", "after the timer")
    ok, why = LootCouncil.Answer(s, "Bo", 99, "MS", "", nil, 1003)
    T.Eq(why, "not in this session", "an item not in the session")
    ok, why = LootCouncil.Answer(s, "Bo", 10, "MAYBE", "", nil, 1003)
    T.Eq(why, "not an answer", "only BIS, MS, OS or Pass")
end)

T.Case("LootCouncil.Vote: council only, one vote per item that can move, no self-votes by default", function()
    local s = Session()
    LootCouncil.Answer(s, "Bo", 10, "BIS", "", nil, 1001)
    LootCouncil.Answer(s, "Cy", 10, "MS", "", nil, 1001)
    LootCouncil.Answer(s, "Arlyn Stone", 10, "BIS", "", nil, 1001)
    local ok, why = LootCouncil.Vote(s, "Dee", 10, "Bo", false)
    T.Eq(why, "not on the council", "a raider can't vote")
    T.True(LootCouncil.Vote(s, "Aemon Dezeron", 10, "Bo", false), "a council vote")
    ok, why = LootCouncil.Vote(s, "Arlyn Stone", 10, "Arlyn Stone", false)
    T.Eq(why, "no voting for yourself", "self-vote refused")
    T.True(LootCouncil.Vote(s, "Arlyn Stone", 10, "Arlyn Stone", true), "allowed when the setting says so")
    T.True(LootCouncil.Vote(s, "Aemon Dezeron", 10, "Cy", false), "a vote moved")
    local rows = LootCouncil.Rows(s, 10)
    local votes = {}
    for _, r in ipairs(rows) do votes[r.who] = r.votes end
    T.Eq(votes.Bo, 0, "the moved vote left Bo")
    T.Eq(votes.Cy, 1, "and went to Cy")
    ok, why = LootCouncil.Vote(s, "Aemon Dezeron", 10, "Nobody", false)
    T.Eq(why, "did not answer", "a vote for someone who did not ask")
end)

T.Case("LootCouncil.Rows: BIS before MS before OS, then votes; Pass left out", function()
    local s = Session()
    LootCouncil.Answer(s, "Os", 10, "OS", "", nil, 1001)
    LootCouncil.Answer(s, "Ms", 10, "MS", "", nil, 1001)
    LootCouncil.Answer(s, "Bis1", 10, "BIS", "", { link = "old" }, 1001)
    LootCouncil.Answer(s, "Bis2", 10, "BIS", "", nil, 1001)
    LootCouncil.Answer(s, "Nope", 10, "Pass", "", nil, 1001)
    LootCouncil.Vote(s, "Aemon Dezeron", 10, "Bis2", false)
    local rows = LootCouncil.Rows(s, 10, function(who) return who == "Ms" and 2 or 0 end)
    local order = {}
    for i, r in ipairs(rows) do order[i] = r.who end
    T.Eq(table.concat(order, ","), "Bis2,Bis1,Ms,Os", "answer, then votes; Pass left out")
    T.Eq(rows[2].equipped.link, "old", "what they wear comes along")
    T.Eq(rows[3].tonight, 2, "loot so far from the history lookup")
end)

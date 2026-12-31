local addonName, ns = ...

-- Healers.lua's cases, headless and in game.

local T = ns.Tests
local Healers = ns.Healers

local function Group()
    return {
        { name = "Ann", class = "PRIEST", role = "HEALER", isMe = true },
        { name = "Jam", class = "DRUID", role = "HEALER" },
        { name = "Kim", class = "PALADIN", role = "HEALER" },
        { name = "Lee", class = "SHAMAN", role = "DAMAGER" },
        { name = "Bob", class = "WARRIOR", role = "TANK" },
    }
end

T.Case("Healers.Rows: healers by role heal the raid until told otherwise, others only when added", function()
    local jobs = {}
    local rows = Healers.Rows(Group(), jobs)
    T.Eq(#rows, 3, "three by role")
    T.Eq(rows[1].name .. rows[1].job, "Annraid", "the raid at first")
    Healers.SetJob(jobs, "Ann", "tank")
    Healers.SetJob(jobs, "Lee", "raid")
    rows = Healers.Rows(Group(), jobs)
    T.Eq(#rows, 4, "one added by hand")
    T.Eq(rows[1].job, "tank", "a job kept")
    T.Eq(rows[4].byRole, false, "Lee is not a healer by role")
    T.Eq(#Healers.Rows({}, jobs), 0, "a saved job of someone not here lists nobody")
end)

T.Case("Healers.Lines: one line, tanks first, those not healing left out", function()
    local jobs = {}
    Healers.SetJob(jobs, "Ann", "tank")
    Healers.SetJob(jobs, "Jam", "tank")
    Healers.SetJob(jobs, "Lee", "raid")
    T.Eq(Healers.Lines(Healers.Rows(Group(), jobs))[1], "Healing: Tanks: Ann, Jam / Raid: Kim, Lee", "his example")
    Healers.SetJob(jobs, "Jam", "t:Bob")
    Healers.SetJob(jobs, "Kim", "g2")
    Healers.SetJob(jobs, "Lee", "off")
    T.Eq(Healers.Lines(Healers.Rows(Group(), jobs))[1], "Healing: Tanks: Ann / Bob: Jam / Group 2: Kim", "every kind")
    T.Eq(#Healers.Lines({}), 0, "nobody, no line")
end)

T.Case("Healers.Rows: listed by whole name, called by first name unless two share it", function()
    local rows = Healers.Rows({
        { name = "Ann", display = "Ann Smith", role = "HEALER" },
        { name = "Jam", display = "Jam Jones", role = "HEALER" },
        { name = "Jam", display = "Jam Brown", role = "HEALER" },
    })
    T.Eq(rows[1].name, "Ann Smith", "whole in the list")
    T.Eq(Healers.Lines(rows)[1], "Healing: Raid: Ann, Jam Brown, Jam Jones", "told apart in chat")
end)

T.Case("Healers.Lines: a long list is cut between names, never past what chat takes", function()
    local rows = {}
    for i = 1, 40 do rows[i] = { name = "Longhealername" .. i, job = "raid" } end
    local lines, names = Healers.Lines(rows), 0
    for _, line in ipairs(lines) do
        T.True(#line <= ns.Announce.MAX_BYTES, "short enough")
        T.Eq(line:sub(1, 15), "Healing: Raid: ", "each line says what it is")
        for _ in line:gmatch("Longhealername%d+") do names = names + 1 end
    end
    T.Eq(names, 40, "nobody lost")
end)

T.Case("Healers.Choices: this group's tanks, and groups only when there are two", function()
    local raid, text = Group(), {}
    for i = 6, 10 do raid[i] = { name = "Dps" .. i, role = "DAMAGER" } end
    for i, c in ipairs(Healers.Choices(raid)) do text[i] = c[1] end
    T.Eq(table.concat(text, ","), "tank,raid,dispel,t:Bob,g1,g2,off", "a raid")
    T.Eq(#Healers.Choices({ { name = "Ann", role = "HEALER" } }), 4, "a party without a tank")
end)

T.Case("Announce.Decide: anyone may call out healers, in a group with chat open", function()
    local function Say(state)
        state.kind = "healers"
        return ns.Announce.Decide({ "x" }, state)
    end
    T.Eq(Say({ group = "raid", prepull = false }).action, "send", "not the lead, announce off")
    T.Eq(Say({ group = "solo" }).reason, "not in a group", "alone")
    T.Eq(Say({ group = "raid", chatLocked = true }).reason, "chat is locked here", "in a fight")
end)

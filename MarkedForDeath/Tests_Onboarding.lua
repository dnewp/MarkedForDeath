local addonName, ns = ...

--[[
Tests_Onboarding: lane XA's what's new and tour cases. Cases registered on ns.Tests with T.Case;
Tests.lua runs them all. Every case builds its own tables.
]]

local T = ns.Tests

local NOTES = { { version = "0.7.0", lines = { "a", "b" } }, { version = "0.6.0", lines = { "c" } } }

local function Ctx(extra)
    local ctx = { notes = NOTES }
    for k, v in pairs(extra or {}) do ctx[k] = v end
    return ctx
end

T.Case("Onboarding.ShouldShow: welcome on a first run, what's new on a new minor", function()
    local S = ns.Onboarding.ShouldShow
    T.Eq(S({ seen = "", later = 0, auto = true }, Ctx({ firstRun = true })), "welcome", "first run")
    T.Eq(S({ seen = "", later = 0, auto = true }, Ctx()), "whatsnew", "used MFD before, never saw notes")
    T.Eq(S({ seen = "0.6.4", later = 0, auto = true }, Ctx()), "whatsnew", "0.6 to 0.7")
    T.Eq(S({ seen = "0.7.0", later = 0, auto = true }, Ctx()), nil, "already seen")
end)

T.Case("Onboarding: patch versions never reopen notes", function()
    T.Eq(ns.Onboarding.ShouldShow({ seen = "0.7.0", later = 0, auto = true },
        Ctx({ notes = { { version = "0.7.3", lines = { "x" } } } })), nil, "0.7.0 seen, 0.7.3 notes")
end)

T.Case("Onboarding.ShouldShow: never in combat, an instance, a raid, twice a login, or after three Laters", function()
    local S = ns.Onboarding.ShouldShow
    local state = { seen = "0.6.0", later = 0, auto = true }
    T.Eq(S(state, Ctx({ inCombat = true })), nil, "combat")
    T.Eq(S(state, Ctx({ inInstance = true })), nil, "an instance")
    T.Eq(S(state, Ctx({ inRaid = true })), nil, "a raid group")
    T.Eq(S(state, Ctx({ shownThisLogin = true })), nil, "already shown this login")
    T.Eq(S({ seen = "0.6.0", later = 3, auto = true }, Ctx()), nil, "later three times")
    T.Eq(S({ seen = "0.6.0", later = 0, auto = false }, Ctx()), nil, "switched off")
    T.Eq(S(state, Ctx({ notes = { { version = "unreleased", lines = { "x" } } } })), nil, "notes not given a version yet")
    T.Eq(S(nil, nil), nil, "nothing")
end)

T.Case("Onboarding.Seen and Later", function()
    local state = { seen = "0.6.0", later = 2, welcome = true }
    ns.Onboarding.Later(state)
    T.Eq(state.later, 3, "one more Later")
    ns.Onboarding.Seen(state, "0.7.0")
    T.Eq(state.seen, "0.7.0", "seen")
    T.Eq(state.welcome, nil, "and the welcome is answered")
    T.Eq(state.later, 0, "Later count starts over for the next notes")
end)

T.Case("Onboarding.Notes: the notes newer than what was seen, newest first", function()
    local list = ns.Onboarding.Notes(NOTES, "0.5.2")
    T.Eq(#list, 2, "both")
    T.Eq(list[1].version, "0.7.0", "newest first")
    T.Eq(#ns.Onboarding.Notes(NOTES, "0.6.9"), 1, "only 0.7")
    T.Eq(#ns.Onboarding.Notes(NOTES, ""), 1, "never seen: only the newest")
end)

T.Case("Onboarding.TOURS: every step names a tab and says something", function()
    for track, steps in pairs(ns.Onboarding.TOURS) do
        T.True(#steps >= 2, track .. " has steps")
        for i, s in ipairs(steps) do
            T.True(ns.UI.ORDER[s.tab] ~= nil, track .. " " .. i .. " opens a tab the window has")
            T.True(type(s.title) == "string" and type(s.text) == "string" and #s.text <= ns.Onboarding.MAX_TEXT, track .. " " .. i .. " text")
        end
    end
    T.Eq(ns.Onboarding.Step("raider", 1).tab, ns.Onboarding.TOURS.raider[1].tab, "Step reads a step")
    T.Eq(ns.Onboarding.Step("raider", 99), nil, "past the end")
    T.Eq(ns.Onboarding.Step("nope", 1), nil, "no such tour")
end)

T.Case("Onboarding.Track: a walk by its name, by the words people use, or none", function()
    T.Eq(ns.Onboarding.Track(" Leader please"), "leader", "its name, any case")
    T.Eq(ns.Onboarding.Track("officer"), "leader", "an officer leads")
    T.Eq(ns.Onboarding.Track("loot"), "looter", "a short word")
    T.Eq(ns.Onboarding.Track(""), nil, "nothing typed: the welcome asks")
    T.Eq(ns.Onboarding.Track(nil), nil, "nothing at all")
    for _, t in ipairs(ns.Onboarding.TRACKS) do T.True(ns.Onboarding.TOURS[t.key] ~= nil, t.key .. " has steps") end
    for word, key in pairs(ns.Onboarding.ALIASES) do T.True(ns.Onboarding.TOURS[key] ~= nil, word .. " leads somewhere") end
end)

T.Case("OnboardingUI.Resume: the saved step, or the first when it is gone", function()
    T.Eq(ns.OnboardingUI.Resume("raider", 2), 2, "where it was left")
    T.Eq(ns.OnboardingUI.Resume("raider", 99), 1, "a step a later version dropped")
    T.Eq(ns.OnboardingUI.Resume("raider", nil), 1, "never started")
end)

T.Case("Data_WhatsNew: every entry has a version and lines", function()
    for i, n in ipairs(ns.WhatsNew.NOTES) do
        T.True(type(n.version) == "string" and #n.lines > 0, "entry " .. i)
    end
end)

T.Case("OnboardingUI.Body: welcome text, and notes as version headings with lines", function()
    T.True(ns.OnboardingUI.Body("welcome"):find("Pick one", 1, true) ~= nil, "welcome asks which walk")
    local text = ns.OnboardingUI.Body("whatsnew", { { version = "0.7.0", lines = { "a", "b" } } })
    T.Eq(text, "Version 0.7.0\n- a\n- b\n", "notes")
end)

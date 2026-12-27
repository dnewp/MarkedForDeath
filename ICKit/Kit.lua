local addonName, ns = ...

--[[
Kit.lua: which copy of ICKit's libraries runs, when more than one is installed.

ICKit ships two ways. As its own addon (the ICKit folder), and embedded: the release
script copies ICKit's libraries into an addon's zip (MarkedForDeath\Libs\ICKit) so a
player downloads that one addon and nothing else. A player can end up with both, and so
can a maintainer's PC, so every copy loads this file first, right after LibStub.

The rule is first copy wins, whole kit at once:

  * The first copy to load claims the kit (a LibStub entry, "ICKit-Kit", holding its
    version and the addon that carried it) and its libraries load as usual.
  * Every later copy sets ns.ICKitSkip, and each library file returns at its first line
    when it sees that flag, before it touches LibStub. A later copy never mixes its files
    into the first one's, so no library ever goes through LibStub's in-place upgrade,
    which several libraries here keep file-local state across and would not survive.
  * A later copy that is newer than the winner is still skipped, and said once at login:
    the addon that carried it may need a library call the older copy lacks.

A standalone ICKit is an OptionalDep of an addon that embeds it, so in practice the
standalone copy loads first and wins, with its saved theme and /ickit commands.

Also here, because it is the one file every copy runs: the login-time realm read the name
library needs (LibICName's ReadRealms), so an embedded copy without ICKit's Core.lua still
recognises realm suffixes.
]]

local VERSION = "0.16.1"
local CLAIM = "ICKit-Kit"   -- the LibStub key the winning copy registers

local Kit = {}

-- Pure. "0.16.0" as a number that sorts the way the versions do; nil when it is not
-- one. Each part may run to 999.
function Kit.Rank(version)
    local a, b, c = tostring(version or ""):match("^(%d+)%.(%d+)%.?(%d*)")
    if not a then return nil end
    return tonumber(a) * 1000000 + tonumber(b) * 1000 + (tonumber(c) or 0)
end

-- Pure. What a copy at `version` does, given the claim already made (nil when none):
-- "load", "skip" (same or older) or "newer" (skipped, but newer than the winner).
function Kit.Decide(claim, version)
    if claim == nil then return "load" end
    local mine, theirs = Kit.Rank(version), Kit.Rank(claim.version)
    if mine and theirs and mine > theirs then return "newer" end
    return "skip"
end

-- Claims the kit for this copy through `stub` (LibStub, or a stand-in a case hands in).
-- Returns the verdict and the claim. A skipped copy is recorded on the claim.
function Kit.Claim(stub, version, host)
    local claim = stub:GetLibrary(CLAIM, true)
    local verdict = Kit.Decide(claim, version)
    if verdict == "load" then
        claim = stub:NewLibrary(CLAIM, 1)
        claim.version, claim.host, claim.skipped = version, host, {}
    else
        claim.skipped[#claim.skipped + 1] = { version = version, host = host, newer = verdict == "newer" }
    end
    return verdict, claim
end

-- Pure. The line said at login about a newer copy that was skipped, or nil.
function Kit.NewerLine(claim)
    for _, s in ipairs(claim and claim.skipped or {}) do
        if s.newer then
            return string.format("%s carries ICKit %s, but ICKit %s from %s loaded first, so the older "
                .. "one runs. Update or remove the older one if %s misbehaves.",
                tostring(s.host), tostring(s.version), tostring(claim.version), tostring(claim.host), tostring(s.host))
        end
    end
    return nil
end

if addonName == "ICKit" then ns.Kit = Kit end

local verdict, claim = Kit.Claim(LibStub, VERSION, addonName)
if verdict ~= "load" then
    ns.ICKitSkip = true
    return
end

-- The winner's login handler. The libraries it calls exist by then: they load after this
-- file and before PLAYER_LOGIN.
local frame = CreateFrame("Frame")
frame:RegisterEvent("PLAYER_LOGIN")
frame:SetScript("OnEvent", function(self)
    self:UnregisterEvent("PLAYER_LOGIN")
    LibStub("LibICName-1.0").ReadRealms()
    local line = Kit.NewerLine(claim)
    if line then LibStub("LibICConsole-1.0").New("ICKit").Print("|cffff9900" .. line .. "|r") end
end)

local addonName, ns = ...

--[[
OwnRead: the raid check's reads of the client: whether auras may be read now, one unit's
auras, your own durability and your own enchants. Every call is guarded and nothing runs at
file scope. Shared with Marked For Death Helper (scripts/sync-helper.py copies it there).

    OwnRead.Facts()                 what RaidCheckModel.MayRead needs
    OwnRead.Auras(unit)             { { id, name, icon, elapsed } }, or nil when unreadable
    OwnRead.Elapsed(duration, ends, now)     pure: seconds since an aura went on, or nil
    OwnRead.Durability()            percent, broken (RaidCheckModel.Durability)
    OwnRead.Gear()                  { [slot] = { link, equipLoc, classID, subclassID } },
                                    out of combat only
]]

ns.OwnRead = ns.OwnRead or {}
local OwnRead = ns.OwnRead
local Model = ns.RaidCheckModel

local Restrict = LibStub("LibICRestrict-1.0")
local Readable = Restrict.Readable

local MAX_AURAS = 40            -- helpful aura slots read per member
local LAST_SLOT = 18            -- the ranged slot; 19 is the tabard

local function Answer(ok, ...)
    if not ok then return nil end
    return ...
end

-- A client function, called guarded: nil when it is missing or throws.
local function Ask(fn, ...)
    if type(fn) ~= "function" then return nil end
    return Answer(pcall(fn, ...))
end

function OwnRead.Facts()
    local secrets = C_Secrets
    local aurasSecret = false
    if secrets then aurasSecret = Readable(Ask(secrets.ShouldAurasBeSecret)) end
    return {
        lockdown = Ask(InCombatLockdown) == true,
        combat = Restrict.Active("Combat") == true,
        aurasSecret = aurasSecret,
    }
end

function OwnRead.Elapsed(duration, ends, now)
    if type(duration) ~= "number" or type(ends) ~= "number" or duration <= 0 then return nil end
    return duration - (ends - now)
end

-- One member's helpful auras as { id, name, icon, elapsed } (secret = true when the id is hidden),
-- or nil when nothing could be read.
function OwnRead.Auras(unit)
    local api = C_UnitAuras
    if not api or type(unit) ~= "string" then return nil end
    local list = {}
    for i = 1, MAX_AURAS do
        local ok, data = pcall(api.GetAuraDataByIndex, unit, i, "HELPFUL")
        -- A throw is the client hiding auras: everything so far is not the whole answer.
        if not ok then return nil end
        if type(data) ~= "table" then break end
        local id = Readable(data.spellId)
        if type(id) == "number" then
            list[#list + 1] = {
                id = id, name = Readable(data.name), icon = Readable(data.icon),
                elapsed = OwnRead.Elapsed(Readable(data.duration), Readable(data.expirationTime), GetTime()),
            }
        else
            list[#list + 1] = { secret = true }
        end
    end
    return list
end

function OwnRead.Durability()
    local slots = {}
    for _, slot in ipairs(Model.DURABILITY_SLOTS) do
        local cur, max = Ask(GetInventoryItemDurability, slot)
        slots[#slots + 1] = { cur = Readable(cur), max = Readable(max) }
    end
    return Model.Durability(slots)
end

function OwnRead.Gear()
    local gear = {}
    local instant = type(C_Item) == "table" and C_Item.GetItemInfoInstant or nil
    for slot = 1, LAST_SLOT do
        local link = Readable((Ask(GetInventoryItemLink, "player", slot)))
        local id = type(link) == "string" and tonumber(link:match("item:(%d+)")) or nil
        if id then
            local _, _, _, equipLoc, _, classID, subclassID = Ask(instant, id)
            gear[slot] = { link = link, equipLoc = equipLoc, classID = classID, subclassID = subclassID }
        end
    end
    return gear
end

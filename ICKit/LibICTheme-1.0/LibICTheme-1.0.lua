--[[
LibICTheme-1.0
Layer 1 of ICKit: the theme registry. A theme is a table of named roles, never a widget's
own colours: a widget asks for "ground" or "accent" and draws whatever the selected theme
says that is. Switching theme repaints everything that asked.

    local Theme = LibStub("LibICTheme-1.0")

    Theme.Register(name, def)   -> theme     missing roles are filled from the default
    Theme.Get(name)             -> theme or nil
    Theme.Current()             -> theme, name
    Theme.Select(name)          -> ok        runs every OnChange listener when it changes
    Theme.Find(text)            -> name      what a player typed, matched without case
    Theme.Names()               -> sorted list
    Theme.OnChange(fn)          -> stop()    fn(theme, name)
    Theme.Hex(color)            -> "|cffrrggbb"

theme = { name, label, logo, art, colors = { role = { r, g, b, a } }, fonts = { role = "FontObject" } }

Colour roles: ground (a panel), raised (a title bar), field (somewhere to type or tick),
edge, text, textDim, textDisabled, done (a finished line), accent, accentHover, accentText,
danger, dangerHover, dangerText, button, buttonHover, buttonText, hover, selected, check,
stripe (every other row of a list), heading (a list's column names), and
the status text roles good, warn and bad (green, amber, red, each readable as text on the
theme's ground: danger is a button fill and is not), and the item-quality text roles
qualityUncommon, qualityRare, qualityEpic and qualityLegendary (the game's green, blue,
purple and orange, shaded to read as text on the theme's ground, a selected row included).
Font roles: body, title, small, button.

Art roles: window (a frame round a whole panel), ground (what lies inside it), title (a
title bar), button, accent (the main button), tab, tabSelected, spotlight (a ring round one
thing), emblem (the theme's badge), and the marks a button can carry: close, down and up.
A mark also gives w and h, its size in px, and may give turn, in radians. Each is { atlas = "name", out = px drawn past the widget's edge, margin = px of
corner kept from stretching (nil: the client's own) }. An atlas is a picture the client
already has, asked for by name, so none of the game's art is copied into an addon. A theme
with no art, or a client without the atlas, is drawn in the colours alone.

This library creates no frames and calls nothing in the client, so it is tested headless.
It ships two themes:

    Forever           the default: the game's own look. Bronze window frames, dark leather and
                      gold-lit tabs from the client's Legacy and heavy bronze art
    Paper             dark ink on a yellow sticky note
]]

-- A later copy of the kit (Kit.lua) skips every library file, before LibStub sees it.
local _, kitNS = ...
if kitNS and kitNS.ICKitSkip then return end

local MAJOR, MINOR = "LibICTheme-1.0", 4
local Theme = LibStub:NewLibrary(MAJOR, MINOR)
if not Theme then return end

Theme.DEFAULT = "Forever"
Theme.themes = Theme.themes or {}
Theme.listeners = Theme.listeners or {}

local selected

local function C(r, g, b, a)
    return { r = r, g = g, b = b, a = a or 1 }
end

--[[
The default theme, and every role a widget may ask for. A registered theme overrides what
it wants to and inherits the rest, so a role added here never leaves an older theme
without it.

The colours are modelled on the game's own interface rather than on any guild's: the warm
near-black of its panels, the bronze of its frame edges, and its gold (1, 0.82, 0), which
is the client's NORMAL_FONT_COLOR. They are written out here, not read from the client,
because this library calls nothing in it.
]]
local BASE = {
    label = "Forever",
    logo = false,
    colors = {
        ground = C(0.055, 0.047, 0.039, 0.93),
        raised = C(0.165, 0.122, 0.071, 1),
        field = C(0.020, 0.018, 0.016, 0.80),
        edge = C(0.440, 0.340, 0.195, 0.90),
        text = C(0.960, 0.940, 0.880),
        textDim = C(0.680, 0.640, 0.560),
        textDisabled = C(0.500, 0.500, 0.500),
        done = C(0.520, 0.490, 0.420),
        accent = C(1, 0.82, 0),
        accentHover = C(1, 0.90, 0.36),
        accentText = C(0.100, 0.070, 0.020),
        danger = C(0.600, 0.110, 0.080),
        dangerHover = C(0.760, 0.170, 0.120),
        dangerText = C(1, 0.920, 0.760),
        button = C(0.215, 0.165, 0.105),
        buttonHover = C(0.320, 0.245, 0.150),
        buttonText = C(1, 0.82, 0),
        hover = C(1, 0.82, 0, 0.10),
        stripe = C(1, 0.90, 0.70, 0.035),
        heading = C(0.860, 0.700, 0.360),
        selected = C(1, 0.82, 0, 0.22),
        check = C(1, 0.82, 0),
        good = C(0.400, 0.860, 0.400),
        warn = C(1, 0.600, 0.200),
        bad = C(1, 0.380, 0.320),
        -- The game's item-quality colours; rare and epic lightened from 0070dd and a335ee
        -- so they still read on a dark ground under the selected overlay.
        qualityUncommon = C(0.118, 1, 0),           -- #1EFF00
        qualityRare = C(0.353, 0.682, 1),           -- #5AAEFF
        qualityEpic = C(0.780, 0.490, 1),           -- #C77DFF
        qualityLegendary = C(1, 0.502, 0),          -- #FF8000
    },
    fonts = {
        body = "GameFontHighlightSmall",
        title = "GameFontNormal",
        small = "GameFontDisableSmall",
        button = "GameFontNormalSmall",
    },
}

local function CopyColor(c)
    return { r = c.r, g = c.g, b = c.b, a = c.a or 1 }
end

function Theme.Register(name, def)
    assert(type(name) == "string" and name ~= "", "LibICTheme: a theme needs a name")
    def = def or {}
    local theme = { name = name, label = def.label or name, colors = {}, fonts = {} }
    -- A theme with a mark of its own names its texture; the rest have none.
    theme.logo = def.logo or false
    theme.art = {}
    for role, art in pairs(def.art or {}) do theme.art[role] = art end
    for role, color in pairs(BASE.colors) do
        theme.colors[role] = CopyColor((def.colors and def.colors[role]) or color)
    end
    for role, font in pairs(BASE.fonts) do
        theme.fonts[role] = (def.fonts and def.fonts[role]) or font
    end
    Theme.themes[name] = theme
    return theme
end

function Theme.Get(name)
    return Theme.themes[name]
end

-- The selected theme, or the default when nothing valid is selected.
function Theme.Current()
    local name = (selected and Theme.themes[selected]) and selected or Theme.DEFAULT
    return Theme.themes[name], name
end

-- One listener failing must not leave the rest unpainted.
local function Fire(theme, name)
    for _, fn in ipairs(Theme.listeners) do
        local ok, err = pcall(fn, theme, name)
        if not ok and type(geterrorhandler) == "function" then geterrorhandler()(err) end
    end
end

-- Returns whether the name is a theme. Listeners run only when the theme changed.
function Theme.Select(name)
    if not Theme.themes[name] then return false end
    local _, before = Theme.Current()
    selected = name
    if before ~= name then Fire(Theme.themes[name], name) end
    return true
end

-- A theme name from what a player typed: exact without case, else the one name it starts.
function Theme.Find(text)
    local want = tostring(text or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
    if want == "" then return nil end
    local prefixed
    for _, name in ipairs(Theme.Names()) do
        local lower = name:lower()
        if lower == want then return name end
        if lower:sub(1, #want) == want then
            if prefixed then return nil end     -- two names start this way: say neither
            prefixed = name
        end
    end
    return prefixed
end

function Theme.Names()
    local names = {}
    for name in pairs(Theme.themes) do names[#names + 1] = name end
    table.sort(names)
    return names
end

-- Returns a function that stops the listening.
function Theme.OnChange(fn)
    Theme.listeners[#Theme.listeners + 1] = fn
    return function()
        for i, listener in ipairs(Theme.listeners) do
            if listener == fn then
                table.remove(Theme.listeners, i)
                return
            end
        end
    end
end

-- "|cffffd100" for chat and for text that takes a colour code.
function Theme.Hex(color)
    return string.format("|cff%02x%02x%02x",
        math.floor(color.r * 255 + 0.5), math.floor(color.g * 255 + 0.5),
        math.floor(color.b * 255 + 0.5))
end

--------------------------------------------------------------------------------
-- The themes that ship
--------------------------------------------------------------------------------

-- The atlas names are from the client's own table (uitextureatlaselement, build 1.60.1.71619).
Theme.Register("Forever", {
    art = {
        window = { atlas = "heavybronze-frame-basic", out = 16 },
        ground = { atlas = "heavybronze-frame-background", out = 0 },
        title = { atlas = "Legacy-Challenge-Cards-Ribbon-Brown", out = 0 },
        button = { atlas = "Legacy-Tree-Frame-Points-Bar", out = 3, margin = 10 },
        accent = { atlas = "Legacy-Challenge-Left-Sub-Tab-selected", out = 2 },
        tab = { atlas = "Legacy-Challenge-Left-Sub-Tab", out = 1 },
        tabSelected = { atlas = "Legacy-Challenge-Left-Sub-Tab-selected", out = 1 },
        emblem = { atlas = "Legacy-Tree-Frame-Points-icon", w = 19, h = 28 },
        close = { atlas = "RedButton-Exit", w = 16, h = 16 },
        down = { atlas = "friendslist-categorybutton-arrow-down", w = 10, h = 7, tinted = true },
        up = { atlas = "friendslist-categorybutton-arrow-down", w = 10, h = 7, tinted = true, turn = math.pi },
        spotlight = { atlas = "Legacy-Challenge-Cards-selected", out = 6 },
    },
})

-- A yellow sticky note: dark ink on paper.
Theme.Register("Paper", {
    colors = {
        ground = C(0.98, 0.93, 0.56, 0.97),
        raised = C(0.94, 0.86, 0.40, 1),
        field = C(1, 0.97, 0.76, 1),
        edge = C(0.70, 0.60, 0.22, 1),
        text = C(0.16, 0.14, 0.08),
        textDim = C(0.40, 0.36, 0.22),
        textDisabled = C(0.58, 0.54, 0.40),
        done = C(0.55, 0.50, 0.32),
        accent = C(0.80, 0.45, 0.10),
        accentHover = C(0.90, 0.55, 0.18),
        accentText = C(1, 0.98, 0.90),
        danger = C(0.72, 0.22, 0.16),
        dangerHover = C(0.82, 0.32, 0.24),
        dangerText = C(1, 0.96, 0.90),
        button = C(0.90, 0.82, 0.38),
        buttonHover = C(0.84, 0.74, 0.28),
        buttonText = C(0.16, 0.14, 0.08),
        hover = C(0, 0, 0, 0.07),
        stripe = C(0, 0, 0, 0.035),
        heading = C(0.40, 0.36, 0.22),
        good = C(0.050, 0.330, 0.080),
        warn = C(0.640, 0.300, 0),
        bad = C(0.850, 0.150, 0.100),
        selected = C(0.80, 0.45, 0.10, 0.25),
        check = C(0.45, 0.28, 0.05),
        -- Dark enough to read on yellow paper.
        qualityUncommon = C(0.102, 0.478, 0),       -- #1A7A00
        qualityRare = C(0, 0.314, 0.627),           -- #0050A0
        qualityEpic = C(0.478, 0.122, 0.690),       -- #7A1FB0
        qualityLegendary = C(0.561, 0.271, 0),      -- #8F4500
    },
})

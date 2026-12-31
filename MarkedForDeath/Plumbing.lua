local addonName, ns = ...

--[[
Plumbing: the command set and the event bookkeeping Core.lua stands on. Pure: no client call,
ever. Shared with Marked For Death Helper (scripts/sync-helper.py copies it there).

    ns.NewCommandSet(head, tail)    a help list and command table modules add to
    ns.NewEventSet()                who listens to which event
    ns.ReportOnce(print)            says each handler's error once
]]

--------------------------------------------------------------------------------
-- Pure: the command set
--------------------------------------------------------------------------------

--[[
A help list and a command table that modules add to, so no lane edits a central table.
`head` rows come first, then every added command in load order, then `tail` rows.
Returns set with:
    set.help        the rows LibICConsole prints, kept in that order
    set.commands    name -> fn(rest, name)
    set.Add(name, desc, fn, usage)  -> true, or false and why
`usage` is what help shows in place of the bare name ("capture on|off").
]]
function ns.NewCommandSet(head, tail)
    local set = { help = {}, commands = {} }
    local tailRows = tail or {}
    for _, row in ipairs(head or {}) do set.help[#set.help + 1] = row end
    for _, row in ipairs(tailRows) do set.help[#set.help + 1] = row end

    local function Taken(name)
        if set.commands[name] then return true end
        for _, row in ipairs(set.help) do
            if (row[1]:match("^(%S*)") or "") == name then return true end
        end
        return false
    end

    function set.Add(name, desc, fn, usage)
        if type(name) ~= "string" or not name:match("^[%l%d]+$") then
            return false, "a command name is one lower-case word"
        end
        if type(fn) ~= "function" then
            return false, "command " .. name .. " has no function"
        end
        if Taken(name) then
            return false, "command " .. name .. " is already taken"
        end
        set.commands[name] = fn
        table.insert(set.help, #set.help - #tailRows + 1, { usage or name, tostring(desc or "") })
        return true
    end

    return set
end

--------------------------------------------------------------------------------
-- Pure: who listens to which event
--------------------------------------------------------------------------------

--[[
The bookkeeping half of the shared event frame. Handlers are keyed so a module can drop
its own without knowing anyone else's. Returns set with:
    set.On(event, key, fn)  -> true when this is the event's first listener (register it)
    set.Off(event, key)     -> true when that was its last listener (unregister it)
    set.Each(event)         -> the handlers, in key order, for one delivery
    set.Deliver(event, report, ...)  -> how many failed: runs each handler in key order inside
                               pcall, so one that errors never stops the rest (PLAYER_LOGOUT's
                               export must always run); report(event, key, err) hears each failure
]]
function ns.NewEventSet()
    local set = { listeners = {} }

    function set.On(event, key, fn)
        assert(type(event) == "string" and type(key) == "string" and type(fn) == "function",
            "Events.On needs an event, a key and a function")
        local list = set.listeners[event]
        local first = list == nil
        if first then
            list = {}
            set.listeners[event] = list
        end
        list[key] = fn
        return first
    end

    function set.Off(event, key)
        local list = set.listeners[event]
        if not list or list[key] == nil then return false end
        list[key] = nil
        if next(list) == nil then
            set.listeners[event] = nil
            return true
        end
        return false
    end

    local function Keys(event)
        local list = set.listeners[event]
        local keys = {}
        if not list then return keys, nil end
        for key in pairs(list) do keys[#keys + 1] = key end
        table.sort(keys)
        return keys, list
    end

    function set.Each(event)
        local keys, list = Keys(event)
        local fns = {}
        for i, key in ipairs(keys) do fns[i] = list[key] end
        return fns
    end

    -- Keys are read before the first call, so a handler that drops itself or adds another
    -- changes the next delivery, not this one.
    function set.Deliver(event, report, ...)
        local keys, list = Keys(event)
        local failed = 0
        for _, key in ipairs(keys) do
            local ok, err = pcall(list[key], event, ...)
            if not ok then
                failed = failed + 1
                if report then pcall(report, event, key, err) end
            end
        end
        return failed
    end

    return set
end

-- A reporter for Deliver that prints one red line per handler and error. A handler that
-- fails on every GROUP_ROSTER_UPDATE says so once, not forty times a minute.
function ns.ReportOnce(print)
    local said = {}
    return function(event, key, err)
        local line = string.format("|cffff4444%s failed on %s:|r %s", tostring(key), tostring(event), tostring(err))
        if said[line] then return end
        said[line] = true
        print(line)
    end
end

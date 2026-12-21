-- Keeps lists of game objects by their path name instead of by reference.
-- The game tells us (NotifyOnNewObject) whenever one is created, and each use looks
-- the object up again by name (a cheap hash lookup). Objects the game has deleted
-- simply aren't found any more, so we never touch freed memory, and we never need
-- to scan every object in the game (FindAllOf), which is what causes hitches.

local Tracker = { log = function(_) end }

local lists = {}   -- key -> { names = {path=true}, filter = fn, short = "ClassName", version = n }

local function valid(o) return o ~= nil and o.IsValid ~= nil and o:IsValid() end

local function pathOf(obj)
    local full = obj:GetFullName()            -- "ClassName /Path/To.Object"
    return full and full:match("^%S+%s+(.+)$") or nil
end

local function className(obj)
    local ok, n = pcall(function() return obj:GetClass():GetFName():ToString() end)
    return ok and n or ""
end

local function consider(list, obj)
    local okP, path = pcall(pathOf, obj)
    if not okP or not path or path:find("Default__", 1, true) then return end
    if list.filter and not list.filter(className(obj), path) then return end
    if not list.names[path] then
        list.names[path] = true
        list.version = list.version + 1
        list.changedAt = os.time()
    end
end

-- key: name of the list. classPath: native class to watch, e.g. "/Script/Icarus.BuildingBase".
-- short: class name for the one-off seed scan. filter(className, path): optional.
function Tracker.add(key, classPath, short, filter)
    local list = { names = {}, filter = filter, short = short, version = 0, changedAt = 0 }
    lists[key] = list
    local ok, err = pcall(NotifyOnNewObject, classPath, function(obj) pcall(consider, list, obj) end)
    if not ok then Tracker.log("tracker: cannot watch " .. classPath .. ": " .. tostring(err)) end
end

-- One full scan to pick up objects that existed before we started watching
-- (call once per world, not per frame).
function Tracker.seed(key)
    local list = lists[key]
    if not list then return end
    for _, obj in ipairs(FindAllOf(list.short) or {}) do
        if valid(obj) then consider(list, obj) end
    end
end

-- Calls fn(obj) for every tracked object that still exists, found fresh by name.
-- Names of objects that no longer exist are dropped.
function Tracker.each(key, fn)
    local list = lists[key]
    if not list then return end
    local gone = nil
    for path in pairs(list.names) do
        local obj = StaticFindObject(path)
        if valid(obj) then fn(obj) else gone = gone or {}; gone[#gone + 1] = path end
    end
    if gone then
        for _, p in ipairs(gone) do list.names[p] = nil end
        list.version = list.version + 1
        list.changedAt = os.time()
    end
end

function Tracker.version(key) return lists[key] and lists[key].version or 0 end
function Tracker.changedAt(key) return lists[key] and lists[key].changedAt or 0 end
function Tracker.count(key)
    local n = 0
    for _ in pairs(lists[key] and lists[key].names or {}) do n = n + 1 end
    return n
end
function Tracker.clear(key)
    if lists[key] then lists[key].names = {}; lists[key].version = lists[key].version + 1 end
end

return Tracker

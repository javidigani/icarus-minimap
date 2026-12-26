-- Building outlines: the 2D footprint of every floor, ramp and stair piece near you, merged
-- into one shape per building and turned into straight outline segments. That shows bridges
-- and ramps you built out in the wild too.
-- Rebuilt only when pieces are added or removed, or when you travel far, never per
-- frame. Only plain numbers are kept between frames.

local Tracker = require("tracker")

local Buildings = { log = function(_) end }

local CELL = 100              -- footprint resolution: 1 m cells (world units are cm)
local RADIUS = 90000          -- outline buildings within 900 m (covers the widest zoom)
local MOVE_REBUILD = 20000    -- rebuild after moving 200 m from the last build centre
local SETTLE_SECONDS = 2      -- wait for building to pause before redrawing
local MAX_HALF = 600          -- ignore odd bounds bigger than a 12 m piece
local MAX_LINES = 2000        -- keep the widget count sane on huge or rotated bases

local function valid(o) return o ~= nil and o.IsValid ~= nil and o:IsValid() end

-- Pieces to outline, by the start of their class name. The game uses the same pieces for
-- ramps and for sloped roofs, so a roof counts too; it merges with the floor under it.
local OUTLINED = { "^BP_Building_Floor", "^BP_Building_Ramp", "^BP_Building_Stairs", "^BP_Building_CornerStair" }
local function isOutlined(cls)
    for _, start in ipairs(OUTLINED) do
        if cls:find(start) then return true end
    end
    return false
end
Tracker.add("pieces", "/Script/Icarus.BuildingBase", "BuildingBase", isOutlined)

local current = { version = 0, segs = {}, ox = 0, oy = 0 }
local builtFor = { world = nil, x = nil, y = nil, ver = -1 }
local seededWorld = nil
local loggedSample = 0

-- Half sizes of a rotated rectangle, from its axis-aligned bounds and its yaw.
local function localHalfSizes(ex, ey, yaw)
    local r = math.rad(yaw or 0)
    local c, s = math.abs(math.cos(r)), math.abs(math.sin(r))
    local d = c * c - s * s
    local a, b
    if math.abs(d) > 0.2 then
        a = (ex * c - ey * s) / d
        b = (ey * c - ex * s) / d
    else
        a = ex / (c + s); b = a
    end
    return math.max(25, a), math.max(25, b)
end

local function pieceRect(obj)
    local loc = obj:K2_GetActorLocation()
    local okR, rot = pcall(function() return obj:K2_GetActorRotation() end)
    local yaw = okR and rot.Yaw or 0
    local origin, extent = {}, {}
    local ok = pcall(function() obj:GetActorBounds(true, origin, extent, false) end)
    local ex, ey = extent.X, extent.Y
    if not ok or not ex or ex <= 0 or ex > MAX_HALF or ey > MAX_HALF then
        ex, ey = 200, 200   -- fallback: a 4 m square
    else
        loc = { X = origin.X or loc.X, Y = origin.Y or loc.Y }
    end
    local a, b = localHalfSizes(ex, ey, yaw)
    if loggedSample < 3 then
        loggedSample = loggedSample + 1
        Buildings.log(string.format("building: sample bounds %.0f x %.0f cm, yaw %.0f -> piece %.0f x %.0f cm",
            ex * 2, ey * 2, yaw, a * 2, b * 2))
    end
    return loc.X, loc.Y, yaw, a, b, ex, ey
end

-- Marks every 1 m cell whose centre is inside the piece.
local function rasterize(cells, x, y, yaw, a, b, ex, ey)
    local r = math.rad(yaw)
    local cr, sr = math.cos(r), math.sin(r)
    local i0, i1 = math.floor((x - ex) / CELL), math.floor((x + ex) / CELL)
    local j0, j1 = math.floor((y - ey) / CELL), math.floor((y + ey) / CELL)
    for i = i0, i1 do
        local dx = (i + 0.5) * CELL - x
        for j = j0, j1 do
            local dy = (j + 0.5) * CELL - y
            local u = dx * cr + dy * sr
            local v = -dx * sr + dy * cr
            if math.abs(u) <= a + 1 and math.abs(v) <= b + 1 then
                local col = cells[i]
                if not col then col = {}; cells[i] = col end
                col[j] = true
            end
        end
    end
end

local function has(cells, i, j) local c = cells[i]; return c ~= nil and c[j] == true end

-- Boundary edges between filled and empty cells, merged into long straight runs.
local function outline(cells)
    local rows, cols = {}, {}   -- rows[j] = list of i with a horizontal edge at y=j; cols[i] likewise
    local function push(t, k, v) local l = t[k]; if not l then l = {}; t[k] = l end; l[#l + 1] = v end
    for i, col in pairs(cells) do
        for j in pairs(col) do
            if not has(cells, i, j - 1) then push(rows, j, i) end
            if not has(cells, i, j + 1) then push(rows, j + 1, i) end
            if not has(cells, i - 1, j) then push(cols, i, j) end
            if not has(cells, i + 1, j) then push(cols, i + 1, j) end
        end
    end
    local segs = {}
    local function runs(t, horizontal)
        for k, list in pairs(t) do
            table.sort(list)
            local s, p = list[1], list[1]
            for n = 2, #list + 1 do
                local v = list[n]
                if v ~= p + 1 then
                    if horizontal then segs[#segs + 1] = { s * CELL, k * CELL, (p + 1) * CELL, k * CELL }
                    else segs[#segs + 1] = { k * CELL, s * CELL, k * CELL, (p + 1) * CELL } end
                    s = v
                end
                p = v
            end
        end
    end
    runs(rows, true)
    runs(cols, false)
    return segs
end

local function rebuild(px, py)
    local t0 = os.clock()
    local cells, n = {}, 0
    Tracker.each("pieces", function(obj)
        local okL, loc = pcall(function() return obj:K2_GetActorLocation() end)
        if not okL then return end
        local dx, dy = loc.X - px, loc.Y - py
        if dx * dx + dy * dy > RADIUS * RADIUS then return end
        local ok, x, y, yaw, a, b, ex, ey = pcall(pieceRect, obj)
        if ok then rasterize(cells, x, y, yaw, a, b, ex, ey); n = n + 1 end
    end)
    local segs = outline(cells)
    if #segs > MAX_LINES then
        Buildings.log(string.format("building outlines: %d lines, drawing the first %d", #segs, MAX_LINES))
        for n = #segs, MAX_LINES + 1, -1 do segs[n] = nil end
    end
    current = { version = current.version + 1, segs = segs, ox = px, oy = py }
    Buildings.log(string.format("building outlines: %d pieces -> %d lines in %.0f ms",
        n, #segs, (os.clock() - t0) * 1000))
end

-- Returns the outline data for the current position: { version, segs, ox, oy }.
function Buildings.get(world, px, py)
    if world ~= seededWorld then
        seededWorld = world
        Tracker.clear("pieces")
        local ok, err = pcall(Tracker.seed, "pieces")
        if not ok then Buildings.log("building: seed scan failed: " .. tostring(err)) end
        builtFor.world = nil
    end
    local ver = Tracker.version("pieces")
    local moved = builtFor.x == nil or math.abs(px - builtFor.x) > MOVE_REBUILD or math.abs(py - builtFor.y) > MOVE_REBUILD
    local changed = ver ~= builtFor.ver and os.time() - Tracker.changedAt("pieces") >= SETTLE_SECONDS
    if builtFor.world ~= world or moved or changed then
        builtFor = { world = world, x = px, y = py, ver = ver }
        rebuild(px, py)
        builtFor.ver = Tracker.version("pieces")  -- each() may have dropped deleted pieces
    end
    return current
end

return Buildings

-- Fog of war: which parts of the map you have explored, read from the game's own map data
-- (MapManager's FogData, a grid of tiles). Reads only. Everything unknown counts as
-- unexplored, so a failure covers the map instead of giving it away.
--
-- The grid holds the tiles you have walked on. Like the game's map, the fog clears softly
-- in a circle around each of them. It is drawn as one image of the whole map (png.lua), a
-- little at a time, because doing it all at once would freeze the game. The minimap and the
-- browser viewer lay that image over the terrain. Only plain numbers are kept.

local Png = require("png")
local Tracker = require("tracker")

local Fog = { log = function(_) end, file = nil }

local EXPLORED = 4            -- the flag of a tile you have walked on (EMapTileRadarFlag)
local INTERVAL_S = 0.1        -- time between two goes
local BUDGET_S = 0.003        -- longest time to spend on reading, and on drawing, in one go
local REDRAW_SECONDS = 5      -- redraw a changed fog at most this often
local MAX_SIDE = 1024         -- any grid size up to this is accepted
local PIXELS = 256            -- image size; the game scales it up smoothly

-- How dark the fog is at a distance (in tiles) from the nearest explored tile's centre.
-- Measured from the game's own map.
local CURVE = { { 2.25, 0 }, { 2.75, 0.12 }, { 3.25, 0.5 }, { 3.75, 0.77 }, { 4.25, 0.93 }, { 4.75, 1 } }
local REACH = CURVE[#CURVE][1]

Tracker.add("maps", "/Script/Icarus.MapManagerBase", "MapManagerBase")

local s = nil                 -- state for the current world, see reset()
local logged = {}
local imageId = 0

local function logOnce(key, msg)
    if not logged[key] then logged[key] = true; Fog.log(msg) end
end

local function reset(world, m)
    s = {
        world = world, map = m, data = {}, row = 1, rows = 0, cols = 0, changed = true,
        version = 0, drawn = 0, triedAt = 0, updatedAt = 0,
    }
    logged = {}
    Tracker.clear("maps")
    Tracker.seed("maps")
end

local function darkness(d)
    if d <= CURVE[1][1] then return 0 end
    for i = 2, #CURVE do
        local a, b = CURVE[i - 1], CURVE[i]
        if d < b[1] then return a[2] + (b[2] - a[2]) * (d - a[1]) / (b[1] - a[1]) end
    end
    return 1
end

-- Where tiles are in the world: for each world axis, which tile index runs along it, its
-- step, and the edge of tile 0. Asked from the game, so nothing about its layout is assumed.
local function readGeometry(manager, m)
    local function at(x, y)
        local v = manager:RadarTileToWorldLocation(x, y)
        return v.X, v.Y
    end
    local x0, y0 = at(0, 0)
    local x1, y1 = at(1, 0)
    local x2, y2 = at(0, 1)
    local g
    if math.abs(x1 - x0) > math.abs(y1 - y0) then
        g = { x = { index = "X", step = x1 - x0, edge = x0 }, y = { index = "Y", step = y2 - y0, edge = y0 } }
    else
        g = { x = { index = "Y", step = x2 - x0, edge = x0 }, y = { index = "X", step = y1 - y0, edge = y0 } }
    end
    for axis, min in pairs({ x = m.minX, y = m.minY }) do
        local a = g[axis]
        if math.abs(a.step) < 1 then error("tiles have no size") end
        -- The game may give a tile's corner or its centre. Centres are half a step off the map edge.
        local part = ((a.edge - min) / a.step) % 1
        if part > 0.25 and part < 0.75 then a.edge = a.edge - a.step / 2 end
    end
    return g
end

-- i, j: tile numbers along the world's X and Y axes, from 0. The grid is [X][Y].
local function explored(i, j)
    if s.geometry.x.index ~= "X" then i, j = j, i end
    local row = s.data[i + 1]
    return row ~= nil and row[j + 1] == EXPLORED
end

-- A world position in tiles, so that tile i has its centre at i.
local function toTiles(x, y)
    local gx, gy = s.geometry.x, s.geometry.y
    return (x - gx.edge) / gx.step - 0.5, (y - gy.edge) / gy.step - 0.5
end

local function finishPass()
    if not logged.stats then
        local counts, parts = {}, {}
        for _, row in ipairs(s.data) do
            for _, v in ipairs(row) do counts[v] = (counts[v] or 0) + 1 end
        end
        for v, n in pairs(counts) do parts[#parts + 1] = string.format("flag %s x%d", tostring(v), n) end
        table.sort(parts)
        logOnce("stats", string.format("fog: %d x %d tiles, step %.0f and %.0f, %s",
            s.rows, s.cols, s.geometry.x.step, s.geometry.y.step, table.concat(parts, ", ")))
    end
    if s.changed then
        s.changed = false
        s.version = s.version + 1
    end
end

local function readRows(manager, m)
    local grid = manager.FogData
    local rows = #grid
    if rows < 2 or rows > MAX_SIDE then
        return logOnce("size", "fog: the game has no fog data yet (" .. rows .. " rows). The map stays covered")
    end
    if rows ~= s.rows then
        s.geometry = readGeometry(manager, m)
        s.rows, s.cols, s.data, s.row, s.changed = rows, 0, {}, 1, true
    end
    local start = os.clock()
    repeat
        local tiles = grid[s.row].ColumnTiles
        local cols, old, new = #tiles, s.data[s.row] or {}, {}
        if cols < 2 or cols > MAX_SIDE then error("row of " .. cols .. " tiles") end
        for c = 1, cols do
            local v = tiles[c]
            if type(v) ~= "number" then error("a tile is a " .. type(v)) end
            new[c] = v
            if v ~= old[c] then s.changed = true end
        end
        s.data[s.row], s.cols = new, cols
        s.row = s.row + 1
        if s.row > rows then
            s.row = 1
            return finishPass()
        end
    until os.clock() - start >= BUDGET_S
end

-- Reads a little more of the grid. m: the map's bounds (mapdata.lua).
local function read(m)
    local found = false
    Tracker.each("maps", function(manager)
        if found then return end
        found = true
        local ok, err = pcall(readRows, manager, m)
        if not ok then logOnce("read", "fog: could not read the fog data: " .. tostring(err)) end
    end)
    if not found then logOnce("manager", "fog: the game's map data isn't there yet. The map stays covered") end
end

-- Draws the fog over the whole map as rows of white pixels with the darkness as alpha.
local function drawRows(m, pause)
    local FINE = 32           -- steps per squared tile in the lookup table
    local pixel = {}
    for i = 0, math.ceil(REACH * REACH * FINE) + 1 do
        pixel[i] = "\255\255\255" .. string.char(math.floor(darkness(math.sqrt(i / FINE)) * 255 + 0.5))
    end
    local far, limit = "\255\255\255\255", REACH * REACH
    local wide, high = (m.maxX - m.minX) / PIXELS, (m.maxY - m.minY) / PIXELS

    -- For each pixel column: the tile columns close enough to matter, with their distance squared.
    local near, used = {}, {}
    for px = 1, PIXELS do
        local tx = toTiles(m.minX + (px - 0.5) * wide, 0)
        local list = {}
        for i = math.ceil(tx - REACH), math.floor(tx + REACH) do
            list[#list + 1] = { i, (i - tx) ^ 2 }
            used[i] = true
        end
        near[px] = list
    end
    -- For each tile column: the explored tiles in it.
    local side, columns = math.max(s.rows, s.cols), {}
    for i in pairs(used) do
        pause()
        local list = {}
        for j = 0, side - 1 do
            if explored(i, j) then list[#list + 1] = j end
        end
        if #list > 0 then columns[i] = list end
    end

    local rows = {}
    for py = 1, PIXELS do
        pause()
        local _, ty = toTiles(0, m.minY + (py - 0.5) * high)
        local down = {}       -- tile column -> distance squared to its nearest explored tile in this row
        for i, list in pairs(columns) do
            local best = limit
            for _, j in ipairs(list) do
                local d = (j - ty) * (j - ty)
                if d < best then best = d end
            end
            if best < limit then down[i] = best end
        end
        pause()
        local row = {}
        for px = 1, PIXELS do
            local best = limit
            for _, c in ipairs(near[px]) do
                local d = down[c[1]]
                if d and d + c[2] < best then best = d + c[2] end
            end
            row[px] = best < limit and pixel[math.floor(best * FINE + 0.5)] or far
        end
        rows[py] = table.concat(row)
    end
    return rows
end

-- Starts drawing the fog to the image file. Returns a function to call now and then: it
-- gives true once the file is written, nil until then, and an error if something failed.
-- (A coroutine is safe here because it never touches game objects.)
local function startImage(m)
    local state, start = s, 0
    local function pause()
        if s ~= state then error("the world changed") end
        if os.clock() - start >= BUDGET_S then
            coroutine.yield(nil)
            start = os.clock()
        end
    end
    return coroutine.wrap(function()
        start = os.clock()
        local bytes = Png.encode(PIXELS, PIXELS, drawRows(m, pause), pause)
        local fh = assert(io.open(Fog.file, "wb"))
        fh:write(bytes)
        fh:close()
        return true
    end)
end

-- Draws a little more of the image, if what you have explored has changed.
local function draw(m)
    local job = s.job
    if not job then
        if s.version == s.drawn or os.time() - s.triedAt < REDRAW_SECONDS then return end
        s.job = { version = s.version, step = startImage(m) }
        s.triedAt = os.time()
        return
    end
    local ok, done = pcall(job.step)
    if ok and not done then return end
    s.job, s.triedAt = nil, os.time()
    -- After a failure the last image stays, and this is tried again a little later.
    if not ok then return logOnce("draw", "fog: could not draw the image: " .. tostring(done)) end
    s.drawn = job.version
    imageId = math.max(imageId + 1, os.time())
    s.image = imageId
end

-- Call every frame. world: something that identifies the game world, or nil outside one.
function Fog.update(world, m)
    if not world or not m then s = nil; return end
    if not s or s.world ~= world or s.map ~= m then reset(world, m) end
    local now = os.clock()
    if now - s.updatedAt < INTERVAL_S then return end
    s.updatedAt = now
    read(m)
    draw(m)
end

-- A number that changes whenever a new image is in Fog.file, or nil while there is none for
-- this world. Without an image nothing is known, so the whole map has to stay covered.
function Fog.image(world) return s and s.world == world and s.image or nil end

return Fog

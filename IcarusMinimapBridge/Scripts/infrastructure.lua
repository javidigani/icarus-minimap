-- Infrastructure icons: drills, generators, water/oil pumps and beacons near you.
-- One small icon per machine; machines of the same kind that would overlap on the map
-- share one icon. An icon is faded when every machine it stands for is stopped.
-- The list is re-read every couple of seconds, never per frame, and only plain data is
-- kept between reads. This file holds the whole feature: finding, grouping and drawing.

local Tracker = require("tracker")
local Identity = require("identity")

local Infra = { log = function(_) end, enabled = true }

local RADIUS = 90000          -- only machines within 900 m (covers the widest zoom)
local REFRESH_SECONDS = 2     -- how often positions and on/off states are read again
local ICON_FRAC = 0.065       -- icon size, fraction of the map size
local MIN_ICON = 9            -- smallest icon, in widget units
local MERGE = 0.9             -- merge same-kind icons closer than this many icon widths
local STOPPED_ALPHA = 0.4
local Z_ORDER = 2             -- above building outlines, below players and labels

local ICONS = "/Game/Assets/2DArt/UI/Icons/"
local function icon(name) return ICONS .. name .. "." .. name end
-- Game icon and sRGB colour of each kind.
local KINDS = {
    drill     = { icon = icon("T_ICON_FieldGuide_Drill"),     color = { 255, 159, 64 } },
    generator = { icon = icon("T_ICON_Resource_Electricity"), color = { 255, 225, 77 } },
    pump      = { icon = icon("T_ICON_Resource_Water"),       color = { 92, 190, 255 } },
    beacon    = { icon = icon("Icon_Beacon"),                 color = { 240, 130, 255 } },
}

-- Blueprint class -> { kind, name of its replicated "running" flag (if it has one) }.
-- Exact names, so mission props and wrecks with similar names stay off the map.
local CLASSES = {
    BP_Deep_Mining_Drill_Biofuel_C  = { "drill", "IsActive" },
    BP_Deep_Mining_Drill_Electric_C = { "drill", "IsActive" },
    BP_Deep_Mining_Drill_Oil_C      = { "drill", "IsActive" },
    BP_Deep_Mining_Ice_Borer_C      = { "drill", "IsActive" },
    BP_Extractor_C                  = { "drill", "IsActive" },
    BP_Extractor_Biofuel_C          = { "drill", "IsActive" },
    BP_Extractor_Electric_C         = { "drill", "IsActive" },
    BP_Extractor_Meta_C             = { "drill", "IsActive" },
    BP_Exotic_Harvester_C           = { "drill", "IsActive" },
    BP_Exotic_Uranium_Collector_C   = { "drill", "IsActive" },

    BP_Generator_C                  = { "generator", "bIsDeviceRunning" },
    BP_Portable_Generator_C         = { "generator", "bIsDeviceRunning" },
    BP_Crude_Oil_Power_Generator_C  = { "generator", "bIsDeviceRunning" },
    BP_Uranium_Generator_C          = { "generator", "bIsDeviceRunning" },
    BP_WaterWheel_Generator_C       = { "generator", "bIsDeviceRunning" },
    BP_WindTurbine_C                = { "generator", "Powered" },
    BP_SolarPanel_C                 = { "generator", "CanSeeSun" },
    BP_FlatSolarPanel_C             = { "generator", "CanSeeSun" },

    BP_WaterPump_C                  = { "pump", "bIsDeviceRunning" },
    BP_Biofuel_WaterPump_C          = { "pump", "bIsDeviceRunning" },
    BP_Water_Borer_C                = { "pump", "bIsDeviceRunning" },
    BP_Pump_Jack_C                  = { "pump", "bIsDeviceRunning" },

    BP_Portable_Beacon_C            = { "beacon" },
    BP_Trail_Beacon_C               = { "beacon" },
    BP_Makeshift_Beacon_C           = { "beacon" },
}

Tracker.add("infra", "/Script/Icarus.Deployable", "Deployable", function(cls) return CLASSES[cls] ~= nil end)

local data = { version = 0, items = {} }
local seededWorld, readAt, readVer = nil, 0, -1
local lastSummary = nil
local logged = {}
local function logOnce(msg)
    if not logged[msg] then logged[msg] = true; Infra.log(msg) end
end

function Infra.toggle()
    Infra.enabled = not Infra.enabled
    Infra.log("infrastructure icons " .. (Infra.enabled and "ON" or "OFF"))
end

local function readOne(obj, px, py)
    if obj:IsActorBeingDestroyed() then return nil end
    local cls = obj:GetClass():GetFName():ToString()
    local def = CLASSES[cls]
    if not def then return nil end
    local l = obj:K2_GetActorLocation()
    local dx, dy = l.X - px, l.Y - py
    local d2 = dx * dx + dy * dy
    if d2 > RADIUS * RADIUS then return nil end
    -- A portable beacon can be set so only its owner sees it. Keep it off the map.
    if cls == "BP_Portable_Beacon_C" and obj.BeaconOwnerOnlySee == true then return nil end
    local stopped = false
    if def[2] then
        local ok, on = pcall(function() return obj[def[2]] end)
        stopped = ok and on == false
    end
    return { kind = def[1], x = l.X, y = l.Y, stopped = stopped, dist = math.sqrt(d2) }
end

local function summarize(items)
    local n, stopped, far = {}, 0, 0
    for _, it in ipairs(items) do
        n[it.kind] = (n[it.kind] or 0) + 1
        if it.stopped then stopped = stopped + 1 end
        far = math.max(far, it.dist)
    end
    local s = string.format("infrastructure: %d drills, %d generators, %d pumps, %d beacons nearby, %d stopped",
        n.drill or 0, n.generator or 0, n.pump or 0, n.beacon or 0, stopped)
    if s ~= lastSummary then
        lastSummary = s
        Infra.log(string.format("%s, farthest %.0f m", s, far / 100))
    end
end

-- Returns { version, items } for the current position, or nil while switched off.
function Infra.get(world, px, py)
    if world ~= seededWorld then
        seededWorld = world
        Tracker.clear("infra")
        local ok, err = pcall(Tracker.seed, "infra")
        if not ok then Infra.log("infrastructure: seed scan failed: " .. tostring(err)) end
        data = { version = data.version + 1, items = {} }
        readAt = 0
    end
    if not Infra.enabled then return nil end
    -- At most once a second, even while many machines stream in at once.
    local age = os.time() - readAt
    if age >= REFRESH_SECONDS or (age >= 1 and Tracker.version("infra") ~= readVer) then
        local items = {}
        Tracker.each("infra", function(obj)
            local ok, it = pcall(readOne, obj, px, py)
            if not ok then logOnce("infrastructure: could not read a machine: " .. tostring(it))
            elseif it then items[#items + 1] = it end
        end)
        -- A fixed order, so grouping doesn't change from one read to the next.
        table.sort(items, function(a, b)
            if a.kind ~= b.kind then return a.kind < b.kind end
            if a.x ~= b.x then return a.x < b.x end
            return a.y < b.y
        end)
        data = { version = data.version + 1, items = items }
        readAt, readVer = os.time(), Tracker.version("infra")
        summarize(items)
    end
    return data
end

-- Groups same-kind machines within `reach` (world units) of the first one in a group.
local function group(items, reach)
    local groups = {}
    for _, it in ipairs(items) do
        local home = nil
        for _, g in ipairs(groups) do
            if g.kind == it.kind then
                local dx, dy = it.x - g.x0, it.y - g.y0
                if dx * dx + dy * dy < reach * reach then home = g; break end
            end
        end
        if home then
            home.n = home.n + 1
            home.sx, home.sy = home.sx + it.x, home.sy + it.y
            home.stopped = home.stopped and it.stopped
        else
            groups[#groups + 1] = { kind = it.kind, x0 = it.x, y0 = it.y, sx = it.x, sy = it.y, n = 1, stopped = it.stopped }
        end
    end
    for _, g in ipairs(groups) do g.x, g.y = g.sx / g.n, g.sy / g.n end
    return groups
end

-- ui: the overlay's widgets. h: its helpers { c, addImage, place, loadTexture, zorder }.
-- The icon pool lives in ui.infra, so it goes away with the rest of the widgets.
local function marker(ui, h, i)
    local mk = ui.infra.pool[i]
    if not mk then
        local img, slot = h.addImage(h.c, ui.tree, ui.panel, "Infra")
        h.zorder(slot, Z_ORDER)
        mk = { img = img, slot = slot }
        ui.infra.pool[i] = mk
    end
    return mk
end

local function hide(mk)
    if mk.shown ~= false then mk.shown = false; mk.img:SetVisibility(1) end   -- collapsed
end

local function setLook(mk, h, g)
    if mk.kind ~= g.kind then
        mk.kind = g.kind
        local tex = h.loadTexture(KINDS[g.kind].icon)
        if tex then
            mk.img:SetBrushFromTexture(tex, false)
        else
            -- No texture: clear the reused icon so it shows a plain coloured square.
            pcall(function() mk.img:SetBrushFromTexture(nil, false) end)
            logOnce("infrastructure: could not load icon " .. KINDS[g.kind].icon)
        end
        mk.stopped = nil
    end
    if mk.stopped ~= g.stopped then
        mk.stopped = g.stopped
        local col = KINDS[g.kind].color
        local c = Identity.linear(col[1], col[2], col[3])
        c.A = g.stopped and STOPPED_ALPHA or 1
        mk.img:SetColorAndOpacity(c)
    end
end

-- k: widget units per world unit. size: map size in widget units.
function Infra.draw(ui, h, info, k, size)
    local d = info.infra
    ui.infra = ui.infra or { pool = {} }
    local st = ui.infra
    if not d then
        for _, mk in ipairs(st.pool) do hide(mk) end
        return
    end
    local s = math.max(MIN_ICON, math.floor(size * ICON_FRAC))
    if st.version ~= d.version or st.k ~= k then
        st.version, st.k = d.version, k
        st.groups = group(d.items, s * MERGE / k)
    end
    local half, n = size / 2, 0
    for _, g in ipairs(st.groups) do
        local x, y = (g.x - info.x) * k + half, (g.y - info.y) * k + half
        if x >= 0 and y >= 0 and x <= size and y <= size then
            n = n + 1
            local mk = marker(ui, h, n)
            setLook(mk, h, g)
            h.place(mk.slot, x - s / 2, y - s / 2, s, s)
            if mk.shown ~= true then mk.shown = true; mk.img:SetVisibility(3) end   -- shown, ignores clicks
        end
    end
    for i = n + 1, #st.pool do hide(st.pool[i]) end
end

-- Removes the icons (the overlay calls this when it rebuilds the map).
function Infra.reset(ui)
    for _, mk in ipairs(ui.infra and ui.infra.pool or {}) do pcall(function() mk.img:RemoveFromParent() end) end
    ui.infra = nil
end

return Infra

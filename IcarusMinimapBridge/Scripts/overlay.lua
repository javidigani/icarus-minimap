-- In-game minimap overlay, built at runtime from plain UMG widgets.
-- Uses the game's own map tile textures (listed in mapdata.lua), so no images ship
-- with the mod. Everything is sized from the current viewport, not fixed pixels.

local MapData = require("mapdata")

local Overlay = { log = function(_) end }

-- Layout, as fractions of the screen. The quest tracker starts about a quarter of the
-- way down the left edge, so the map sits above it.
local LEFT_FRAC   = 0.012  -- gap from the left edge, fraction of screen width
local TOP_FRAC    = 0.022  -- gap from the top edge, fraction of screen height
local SIZE_FRAC   = 0.19   -- map size, fraction of screen height
local FRAME_FRAC  = 0.02   -- frame thickness, fraction of the map size
local MARKER_FRAC = 0.10   -- player marker size, fraction of the map size
local LABEL_FRAC  = 0.032  -- name label text size, fraction of the map size

local PLAYER_ICON = "/Game/Assets/2DArt/UI/Icons/Icon_PlayerP.Icon_PlayerP"
local WAYPOINT_ICON = "/Game/Assets/2DArt/UI/Icons/MapIcons/Icon_Map_Waypoint.Icon_Map_Waypoint"
-- The game's player icon is drawn rotated by the facing; this offset makes it
-- point the way you look. Change in steps of 90 if the arrow is off.
local ICON_ANGLE_OFFSET = 90

local VIS_VISIBLE, VIS_COLLAPSED, VIS_HIT_TEST_INVISIBLE = 0, 1, 3

local Identity = require("identity")
local Infra = require("infrastructure")
local Fog = require("fog")

local function valid(o) return o ~= nil and o.IsValid ~= nil and o:IsValid() end

local ui = nil         -- built widgets for the current world
local uiMap = nil      -- map the tiles were built for
local classes = nil
local warned = {}

local function warnOnce(key, msg)
    if not warned[key] then warned[key] = true; Overlay.log(msg) end
end

local function getClasses()
    if classes then return classes end
    classes = {
        UserWidget = StaticFindObject("/Script/UMG.UserWidget"),
        WidgetTree = StaticFindObject("/Script/UMG.WidgetTree"),
        CanvasPanel = StaticFindObject("/Script/UMG.CanvasPanel"),
        Image = StaticFindObject("/Script/UMG.Image"),
        TextBlock = StaticFindObject("/Script/UMG.TextBlock"),
        Layout = StaticFindObject("/Script/UMG.Default__WidgetLayoutLibrary"),
    }
    for k, v in pairs(classes) do
        if not valid(v) then classes = nil; error("missing UMG class " .. k) end
    end
    return classes
end

local nameCounter = 0
local function newName(base)
    nameCounter = nameCounter + 1
    return FName(string.format("IcarusMinimap_%s_%d", base, nameCounter))
end

local function loadTexture(path)
    local tex = StaticFindObject(path)
    if not valid(tex) then
        pcall(LoadAsset, path)
        tex = StaticFindObject(path)
    end
    return valid(tex) and tex or nil
end

local function place(slot, x, y, w, h)
    slot:SetPosition({ X = x, Y = y })
    slot:SetSize({ X = w, Y = h })
end

local function addImage(c, tree, parent, base)
    local img = StaticConstructObject(c.Image, tree, newName(base))
    local slot = parent:AddChildToCanvas(img)
    slot:SetAnchors({ Minimum = { X = 0, Y = 0 }, Maximum = { X = 0, Y = 0 } })
    slot:SetAlignment({ X = 0, Y = 0 })
    return img, slot
end

local function destroy()
    if ui and valid(ui.widget) then pcall(function() ui.widget:RemoveFromParent() end) end
    ui, uiMap = nil, nil
end

local function build(pc)
    local c = getClasses()
    local outer = FindFirstOf("GameInstance")
    if not valid(outer) then outer = pc end

    local widget = StaticConstructObject(c.UserWidget, outer, newName("Widget"))
    local tree = StaticConstructObject(c.WidgetTree, widget, newName("Tree"))
    widget.WidgetTree = tree
    local root = StaticConstructObject(c.CanvasPanel, tree, newName("Root"))
    tree.RootWidget = root

    local u = { widget = widget, tree = tree, root = root, tiles = {}, others = {} }

    -- Dark frame behind the map (an image with no texture draws a flat colour).
    u.frame, u.frameSlot = addImage(c, tree, root, "Frame")
    u.frame:SetColorAndOpacity({ R = 0.02, G = 0.03, B = 0.04, A = 0.75 })

    -- Clipped panel that holds the tiles and markers.
    u.panel = StaticConstructObject(c.CanvasPanel, tree, newName("Panel"))
    u.panelSlot = root:AddChildToCanvas(u.panel)
    u.panelSlot:SetAnchors({ Minimum = { X = 0, Y = 0 }, Maximum = { X = 0, Y = 0 } })
    u.panelSlot:SetAlignment({ X = 0, Y = 0 })
    u.panel:SetClipping(1) -- ClipToBounds

    widget:SetVisibility(VIS_HIT_TEST_INVISIBLE) -- never blocks mouse clicks
    widget:AddToViewport(5)
    return u
end

-- Map tiles: tile x_y covers column x and row (n-1-y) of the map, and its texture
-- is stored a quarter turn anticlockwise, so it is drawn rotated 90 degrees.
local function buildTiles(c, u, mapName)
    for _, t in ipairs(u.tiles) do pcall(function() t.img:RemoveFromParent() end) end
    u.tiles = {}
    if u.marker then pcall(function() u.marker:RemoveFromParent() end); u.marker = nil end
    for _, list in ipairs({ u.others or {}, u.tames or {}, u.waypoints or {} }) do
        for _, o in ipairs(list) do
            pcall(function() o.img:RemoveFromParent() end)
            if o.label then pcall(function() o.label:RemoveFromParent() end) end
        end
    end
    u.others, u.tames, u.waypoints = {}, {}, {}
    u.zSet = nil
    Infra.reset(u)
    if u.fog then pcall(function() u.fog.img:RemoveFromParent() end); u.fog = nil end
    if u.bld then
        for _, l in ipairs(u.bld.lines) do pcall(function() l.img:RemoveFromParent() end) end
        pcall(function() u.bld.layer:RemoveFromParent() end)
        u.bld = nil
    end

    u.tint_me = nil
    local m = MapData[mapName]
    if not m then return false end
    local w = (m.maxX - m.minX) / m.n
    for key, path in pairs(m.tiles) do
        local x, y = key:match("^(%d+),(%d+)$")
        x, y = tonumber(x), tonumber(y)
        local tex = loadTexture(path)
        if tex then
            local img, slot = addImage(c, u.tree, u.panel, "Tile")
            img:SetBrushFromTexture(tex, false)
            img:SetRenderTransformPivot({ X = 0.5, Y = 0.5 })
            img:SetRenderTransformAngle(90)
            img:SetVisibility(VIS_COLLAPSED)
            u.tiles[#u.tiles + 1] = {
                img = img, slot = slot,
                wx = m.minX + x * w, wy = m.minY + (m.n - 1 - y) * w, w = w, shown = false,
            }
        else
            warnOnce("tex" .. path, "could not load map tile " .. path)
        end
    end

    -- Markers go on top of the tiles.
    local pIcon = loadTexture(PLAYER_ICON)
    u.marker, u.markerSlot = addImage(c, u.tree, u.panel, "Player")
    if pIcon then u.marker:SetBrushFromTexture(pIcon, false)
    else u.marker:SetColorAndOpacity({ R = 1, G = 0.35, B = 0.3, A = 1 }) end
    u.marker:SetRenderTransformPivot({ X = 0.5, Y = 0.5 })
    u.playerIcon = pIcon
    return true
end

-- The infrastructure icons are at 2. The fog covers them and the outlines, not the players.
local Z_BUILDINGS, Z_FOG, Z_TAME, Z_WAYPOINT, Z_PLAYER, Z_LABEL, Z_ME = 1, 3, 4, 5, 5, 6, 7
local FOG_COLOR = { R = 0.008, G = 0.009, B = 0.011, A = 1 }
-- Building outlines: the bright green the game uses on its own map (Medevac icon).
local OUTLINE_COLOR = { R = 0, G = 1, B = 0.133, A = 0.95 }   -- sRGB (0, 255, 102)
local OUTLINE_FRAC = 0.004   -- line thickness, fraction of the map size
local TAME_COLOR = { 235, 235, 235 }  -- white, so animals never look like a player

local function zorder(slot, z) pcall(function() slot:SetZOrder(z) end) end

-- The fog of war: one image over the whole map. It is a plain dark cover until the first fog
-- image is ready, and if an image can't be loaded the cover or the last fog stays.
local function updateFog(c, u, m, info, k, half)
    local f = u.fog
    if not f then
        local img, slot = addImage(c, u.tree, u.panel, "Fog")
        img:SetColorAndOpacity(FOG_COLOR)
        img:SetVisibility(VIS_HIT_TEST_INVISIBLE)
        zorder(slot, Z_FOG)
        f = { img = img, slot = slot }
        u.fog = f
    end
    place(f.slot, (m.minX - info.x) * k + half, (m.minY - info.y) * k + half,
        (m.maxX - m.minX) * k, (m.maxY - m.minY) * k)

    local id = Fog.image(info.world)
    if not id or id == f.id then return end
    f.id = id
    local start = os.clock()
    local ok, tex = pcall(function()
        return StaticFindObject("/Script/Engine.Default__KismetRenderingLibrary")
            :ImportFileAsTexture2D(info.pc:GetWorld(), Fog.file)
    end)
    if not ok or not valid(tex) then
        return warnOnce("fog", "fog: could not load " .. Fog.file .. ": " .. tostring(tex))
    end
    f.img:SetBrushFromTexture(tex, false)   -- the widget keeps the texture alive
    warnOnce("fogShown", string.format("fog: shown, loaded in %.0f ms", (os.clock() - start) * 1000))
end

-- Small text label in the map panel, with a dark shadow so it reads on any terrain.
local function makeLabel(c, u, o)
    local ok = pcall(function()
        local tb = StaticConstructObject(c.TextBlock, u.tree, newName("Label"))
        local ts = u.panel:AddChildToCanvas(tb)
        ts:SetAnchors({ Minimum = { X = 0, Y = 0 }, Maximum = { X = 0, Y = 0 } })
        ts:SetAutoSize(true)
        zorder(ts, Z_LABEL)
        tb:SetShadowOffset({ X = 1, Y = 1 })
        tb:SetShadowColorAndOpacity({ R = 0, G = 0, B = 0, A = 0.9 })
        o.label, o.labelSlot = tb, ts
    end)
    if not ok then warnOnce("label", "minimap: could not create name labels") end
end

local function otherMarker(c, u, i)
    local o = u.others[i]
    if o then return o end
    local img, slot = addImage(c, u.tree, u.panel, "Party")
    if u.playerIcon then img:SetBrushFromTexture(u.playerIcon, false) end
    img:SetRenderTransformPivot({ X = 0.5, Y = 0.5 })
    zorder(slot, Z_PLAYER)
    o = { img = img, slot = slot }
    makeLabel(c, u, o)
    u.others[i] = o
    return o
end

-- Waypoints: the game's own waypoint icon, in the colour of whoever placed it.
local function waypointMarker(c, u, i)
    u.waypoints = u.waypoints or {}
    local o = u.waypoints[i]
    if o then return o end
    local img, slot = addImage(c, u.tree, u.panel, "Waypoint")
    if u.waypointIcon == nil then u.waypointIcon = loadTexture(WAYPOINT_ICON) or false end
    if u.waypointIcon then img:SetBrushFromTexture(u.waypointIcon, false) end
    zorder(slot, Z_WAYPOINT)
    o = { img = img, slot = slot }
    makeLabel(c, u, o)
    u.waypoints[i] = o
    return o
end

-- Tamed animals: a small white arrow (the player icon, untinted) facing their way.
local function tameMarker(c, u, i)
    u.tames = u.tames or {}
    local o = u.tames[i]
    if o then return o end
    local img, slot = addImage(c, u.tree, u.panel, "Tame")
    if u.playerIcon then img:SetBrushFromTexture(u.playerIcon, false) end
    img:SetRenderTransformPivot({ X = 0.5, Y = 0.5 })
    img:SetColorAndOpacity({ R = 1, G = 1, B = 1, A = 0.9 })
    zorder(slot, Z_TAME)
    o = { img = img, slot = slot }
    makeLabel(c, u, o)
    u.tames[i] = o
    return o
end

-- One canvas holds every outline line, laid out relative to the build centre, so a
-- frame only moves that one canvas. Lines are re-laid only when the outline or the
-- zoom changes.
local function updateBuildings(c, u, b, k, half, size)
    if not b then return end
    local bl = u.bld
    if not bl then
        local layer = StaticConstructObject(c.CanvasPanel, u.tree, newName("Buildings"))
        local slot = u.panel:AddChildToCanvas(layer)
        slot:SetAnchors({ Minimum = { X = 0, Y = 0 }, Maximum = { X = 0, Y = 0 } })
        slot:SetAlignment({ X = 0, Y = 0 })
        slot:SetSize({ X = 1, Y = 1 })
        zorder(slot, Z_BUILDINGS)
        layer:SetVisibility(VIS_HIT_TEST_INVISIBLE)
        bl = { layer = layer, slot = slot, lines = {}, version = -1, k = -1 }
        u.bld = bl
    end
    if bl.version ~= b.version or bl.k ~= k then
        bl.version, bl.k = b.version, k
        local t = math.max(1, size * OUTLINE_FRAC)
        for n, sg in ipairs(b.segs) do
            local l = bl.lines[n]
            if not l then
                local img = StaticConstructObject(c.Image, u.tree, newName("Line"))
                local slot = bl.layer:AddChildToCanvas(img)
                slot:SetAnchors({ Minimum = { X = 0, Y = 0 }, Maximum = { X = 0, Y = 0 } })
                slot:SetAlignment({ X = 0, Y = 0 })
                img:SetColorAndOpacity(OUTLINE_COLOR)
                l = { img = img, slot = slot }
                bl.lines[n] = l
            end
            local x1, y1 = (sg[1] - b.ox) * k, (sg[2] - b.oy) * k
            local x2, y2 = (sg[3] - b.ox) * k, (sg[4] - b.oy) * k
            if y1 == y2 then place(l.slot, x1, y1 - t / 2, x2 - x1, t)
            else place(l.slot, x1 - t / 2, y1, t, y2 - y1) end
            if not l.shown then l.img:SetVisibility(VIS_HIT_TEST_INVISIBLE); l.shown = true end
        end
        for n = #b.segs + 1, #bl.lines do
            local l = bl.lines[n]
            if l.shown then l.img:SetVisibility(VIS_COLLAPSED); l.shown = false end
        end
    end
    return bl
end

local function viewportSize(c, pc)
    local px = c.Layout:GetViewportSize(pc)
    local scale = c.Layout:GetViewportScale(pc)
    if not px or not scale or scale <= 0 or px.X <= 0 then return nil end
    return px.X / scale, px.Y / scale -- in widget (DPI-scaled) units
end

-- Colours each marker with that player's in-game identity colour (set only on change).
local function tint(img, holder, field, color)
    if not color or not color[1] then return end
    local key = color[1] .. "," .. color[2] .. "," .. color[3]
    if holder["tint_" .. field] ~= key then
        holder["tint_" .. field] = key
        img:SetColorAndOpacity(Identity.linear(color[1], color[2], color[3]))
    end
end

-- Straight-line distance in whole metres (world units are centimetres).
local function distanceM(info, o)
    local dx, dy, dz = o.x - info.x, o.y - info.y, (o.z or 0) - (info.z or 0)
    return math.floor(math.sqrt(dx * dx + dy * dy + dz * dz) / 100 + 0.5)
end

local function updateLabel(mk, text, color, sx, sy, ms, size)
    local tb, ts = mk.label, mk.labelSlot
    local fontSize = math.max(6, math.floor(size * LABEL_FRAC))
    if mk.fontSize ~= fontSize then
        mk.fontSize = fontSize
        pcall(function()
            local f = tb.Font
            tb:SetFont({ FontObject = f.FontObject, TypefaceFontName = FName("Regular"), Size = fontSize,
                OutlineSettings = { OutlineSize = 1, OutlineColor = { R = 0, G = 0, B = 0, A = 1 } } })
        end)
    end
    if mk.text ~= text then
        mk.text = text
        tb:SetText(FText(text))
    end
    if color and color[1] then
        local key = color[1] .. "," .. color[2] .. "," .. color[3]
        if mk.labelColor ~= key then
            mk.labelColor = key
            local c = Identity.linear(color[1], color[2], color[3])
            tb:SetColorAndOpacity({ SpecifiedColor = c, ColorUseRule = 0 })
        end
    end
    -- Text goes right of the marker, or left of it near the right edge.
    local right = sx < size * 0.7
    local ax = right and 0 or 1
    if mk.labelSide ~= ax then
        mk.labelSide = ax
        ts:SetAlignment({ X = ax, Y = 0.5 })
    end
    local lx = right and (sx + ms / 2 + 2) or (sx - ms / 2 - 2)
    ts:SetPosition({ X = lx, Y = sy })
    tb:SetVisibility(VIS_HIT_TEST_INVISIBLE)
end

local function setVisible(u, show)
    if u.visible ~= show then
        u.visible = show
        u.widget:SetVisibility(show and VIS_HIT_TEST_INVISIBLE or VIS_COLLAPSED)
    end
end

-- Publishes where the map is on screen, so other mods can draw on top of it if they
-- want to. "visible;left;top;size;metres": widget units, and metres shown across.
-- This mod doesn't read it back and doesn't depend on any mod that does.
local publishedView = nil
local function publishView(view)
    if view == publishedView then return end
    publishedView = view
    pcall(function() ModRef:SetSharedVariable("IcarusMinimap.view", view) end)
end
local HIDDEN_VIEW = "0;0;0;0;0"

function Overlay.update(info)
    -- No local controller means the world is loading or being torn down, and a new
    -- world frees the old widgets. Forget them without touching them (touching a
    -- freed object crashes the game) and build fresh ones in the next world.
    if not info or (ui and ui.world ~= info.world) then
        ui, uiMap = nil, nil
        publishView(HIDDEN_VIEW)
        if not info then return end
    end
    if ui and (not valid(ui.widget) or not ui.widget:IsInViewport()) then ui, uiMap = nil, nil end

    local m = MapData[info.map]
    local show = info.enabled and not info.popup and not info.noPawn and not info.menuOpen and m ~= nil and info.x ~= nil
    if not show then
        publishView(HIDDEN_VIEW)
        if ui then setVisible(ui, false) end
        if m == nil then warnOnce("map" .. tostring(info.map), "no map data for " .. tostring(info.map)) end
        return
    end

    local c = getClasses()
    if not ui then
        ui = build(info.pc)
        ui.world = info.world
    end
    if uiMap ~= info.map then
        buildTiles(c, ui, info.map)
        uiMap = info.map
        ui.layoutKey = nil
    end

    -- Layout from the current screen size (re-done only when it changes).
    local vw, vh = viewportSize(c, info.pc)
    if not vw then return end
    local size = math.floor(vh * SIZE_FRAC)
    local frame = math.max(2, math.floor(size * FRAME_FRAC))
    local key = vw .. "x" .. vh
    if ui.layoutKey ~= key then
        ui.layoutKey = key
        local left, top = math.floor(vw * LEFT_FRAC), math.floor(vh * TOP_FRAC)
        place(ui.frameSlot, left, top, size + 2 * frame, size + 2 * frame)
        place(ui.panelSlot, left + frame, top + frame, size, size)
        local ms = math.floor(size * MARKER_FRAC)
        place(ui.markerSlot, (size - ms) / 2, (size - ms) / 2, ms, ms)
        ui.markerSize = ms
        ui.viewLeft, ui.viewTop = left + frame, top + frame
    end
    setVisible(ui, true)
    publishView(string.format("1;%d;%d;%d;%d", ui.viewLeft, ui.viewTop, size, info.zoom))

    -- World units (cm) to widget units. North-up: +X right, +Y down, as in the game map.
    local k = size / (info.zoom * 100)
    local half = size / 2
    for _, t in ipairs(ui.tiles) do
        local sx = (t.wx - info.x) * k + half
        local sy = (t.wy - info.y) * k + half
        local sw = t.w * k
        local inView = sx < size and sy < size and sx + sw > 0 and sy + sw > 0
        if inView then
            place(t.slot, sx, sy, sw + 1, sw + 1) -- +1 hides seams between tiles
            if not t.shown then t.img:SetVisibility(VIS_HIT_TEST_INVISIBLE); t.shown = true end
        elseif t.shown then
            t.img:SetVisibility(VIS_COLLAPSED); t.shown = false
        end
    end

    updateFog(c, ui, m, info, k, half)

    ui.marker:SetRenderTransformAngle((info.yaw or 0) + ICON_ANGLE_OFFSET)
    tint(ui.marker, ui, "me", info.color)

    if not ui.zSet then ui.zSet = true; zorder(ui.markerSlot, Z_ME) end

    -- Building outlines: move the whole layer with you.
    local bl = updateBuildings(c, ui, info.buildings, k, half, size)
    if bl then
        bl.slot:SetPosition({ X = (info.buildings.ox - info.x) * k + half, Y = (info.buildings.oy - info.y) * k + half })
    end

    -- Drills, generators, pumps and beacons. A problem there must not stop the rest.
    local okI, errI = pcall(Infra.draw, ui,
        { c = c, addImage = addImage, place = place, loadTexture = loadTexture, zorder = zorder }, info, k, size)
    if not okI then warnOnce("infra", "infrastructure icons failed: " .. tostring(errI)) end

    -- Tamed animals inside the view, with their names.
    local ts = math.max(5, math.floor(ui.markerSize * 0.55))
    local nt = 0
    for _, t in ipairs(info.tames or {}) do
        local sx = (t.x - info.x) * k + half
        local sy = (t.y - info.y) * k + half
        if sx >= 0 and sy >= 0 and sx <= size and sy <= size then
            nt = nt + 1
            local mk = tameMarker(c, ui, nt)
            place(mk.slot, sx - ts / 2, sy - ts / 2, ts, ts)
            mk.img:SetRenderTransformAngle((t.yaw or 0) + ICON_ANGLE_OFFSET)
            mk.img:SetVisibility(VIS_HIT_TEST_INVISIBLE)
            if mk.label then
                if info.tameNames then updateLabel(mk, t.name, TAME_COLOR, sx, sy, ts, size)
                else mk.label:SetVisibility(VIS_COLLAPSED) end
            end
        end
    end
    for i = nt + 1, #(ui.tames or {}) do
        ui.tames[i].img:SetVisibility(VIS_COLLAPSED)
        if ui.tames[i].label then ui.tames[i].label:SetVisibility(VIS_COLLAPSED) end
    end

    -- Other players: their colour and facing, with their name. Players beyond the
    -- edge are pinned to the border and also show how far away they are.
    local ms = math.floor(ui.markerSize * 0.8)
    local count = 0
    for i, o in ipairs(info.others or {}) do
        local rx = (o.x - info.x) * k + half
        local ry = (o.y - info.y) * k + half
        local sx = math.max(ms / 2, math.min(size - ms / 2, rx))
        local sy = math.max(ms / 2, math.min(size - ms / 2, ry))
        local outside = sx ~= rx or sy ~= ry
        local mk = otherMarker(c, ui, i)
        place(mk.slot, sx - ms / 2, sy - ms / 2, ms, ms)
        mk.img:SetRenderTransformAngle((o.yaw or 0) + ICON_ANGLE_OFFSET)
        tint(mk.img, mk, "c", o.color)
        mk.img:SetVisibility(VIS_HIT_TEST_INVISIBLE)
        if mk.label then
            -- Names only in the names modes; distance whenever they're off the map.
            local dist = outside and (distanceM(info, o) .. " m") or nil
            local text = info.playerNames and (o.name or "?") or nil
            if dist then text = text and (text .. "  " .. dist) or dist end
            if text then updateLabel(mk, text, o.color, sx, sy, ms, size)
            else mk.label:SetVisibility(VIS_COLLAPSED) end
        end
        count = i
    end
    for i = count + 1, #ui.others do
        ui.others[i].img:SetVisibility(VIS_COLLAPSED)
        if ui.others[i].label then ui.others[i].label:SetVisibility(VIS_COLLAPSED) end
    end

    -- Waypoints: like teammates, pinned to the border when off the map, with their
    -- distance shown only then. The owner's name shows in the names modes.
    local ws = math.floor(ui.markerSize * 0.9)
    local nw = 0
    for i, w in ipairs(info.waypoints or {}) do
        local rx = (w.x - info.x) * k + half
        local ry = (w.y - info.y) * k + half
        local sx = math.max(ws / 2, math.min(size - ws / 2, rx))
        local sy = math.max(ws / 2, math.min(size - ws / 2, ry))
        local outside = sx ~= rx or sy ~= ry
        local mk = waypointMarker(c, ui, i)
        place(mk.slot, sx - ws / 2, sy - ws / 2, ws, ws)
        tint(mk.img, mk, "c", w.color)
        mk.img:SetVisibility(VIS_HIT_TEST_INVISIBLE)
        if mk.label then
            local dist = outside and (distanceM(info, w) .. " m") or nil
            local text = info.playerNames and w.name or nil
            if dist then text = text and (text .. "  " .. dist) or dist end
            if text then updateLabel(mk, text, w.color, sx, sy, ws, size)
            else mk.label:SetVisibility(VIS_COLLAPSED) end
        end
        nw = i
    end
    for i = nw + 1, #(ui.waypoints or {}) do
        ui.waypoints[i].img:SetVisibility(VIS_COLLAPSED)
        if ui.waypoints[i].label then ui.waypoints[i].label:SetVisibility(VIS_COLLAPSED) end
    end
end

return Overlay

-- IcarusMinimapBridge
-- * Draws a minimap in the top-left corner of the game screen (overlay.lua).
-- * Also writes your position to position.json for the optional browser viewer.
-- It only reads game state. It changes nothing in the game.
-- F8 cycles: map on -> player names -> animal names too -> map off. F7 cycles the zoom.

-- The minimap unlocks once your character reaches this level (vanilla game level,
-- so the server and other players need nothing extra). Set to 0 to disable the gate.
local MIN_LEVEL = 10

-- Set to false to stop writing position.json (only the browser viewer needs it).
local WRITE_VIEWER_FILE = true
local VIEWER_INTERVAL_MS = 200

local Overlay = require("overlay")
local Identity = require("identity")

local function modDir()
    local src = debug.getinfo(1, "S").source:gsub("^@", "")
    return src:match("^(.*)[/\\][Ss]cripts[/\\]") or "."
end

local OUT = modDir() .. "\\position.json"
local TMP = OUT .. ".tmp"
-- F8 view modes: 0 off, 1 map, 2 map + player names, 3 map + player and animal names.
local mode = 1
local MODE_TEXT = { [0] = "OFF", "ON", "ON, player names", "ON, player and animal names" }
local seq = 0
local lastError = nil

local function log(msg) print("[IcarusMinimapBridge] " .. msg .. "\n") end
Overlay.log = log
Identity.log = log

local function esc(s)
    return (tostring(s):gsub('[%c"\\]', function(c) return string.format("\\u%04x", c:byte()) end))
end

local function f1(v) return string.format("%.1f", v or 0) end

local function valid(o) return o ~= nil and o.IsValid ~= nil and o:IsValid() end

-- Prefers the in-game character name (ActiveCharacter.CharacterName on the Icarus
-- player state), then the Steam name.
local function playerName(ps)
    for _, get in ipairs({
        function() return ps.ActiveCharacter.CharacterName:ToString() end,
        function() return ps:GetActiveCharacter().CharacterName:ToString() end,
    }) do
        local okC, n = pcall(get)
        if okC and type(n) == "string" and n ~= "" then return n end
    end
    local ok, name = pcall(function() return ps.PlayerNamePrivate:ToString() end)
    if ok and name and name ~= "" then return name end
    ok, name = pcall(function() return ps:GetPlayerName():ToString() end)
    if ok and name then return name end
    return "?"
end

-- UEHelpers.GetPlayerController() returns the first player controller, which on a
-- hosted game can belong to another player, so find the local one.
-- Never keep UObject references between frames: the game frees actors on map changes,
-- respawns and loads, and touching a freed object crashes the game (IsValid can't
-- catch it). Everything is looked up fresh on each call instead.
-- The engine object lives as long as the game, so it is the one reference that is
-- safe to keep. Walking Engine -> viewport -> local player each frame is cheap,
-- unlike scanning every object with FindAllOf.
local engine = nil
local function localController()
    if not valid(engine) then engine = FindFirstOf("GameEngine") end
    if valid(engine) then
        local ok, pc = pcall(function()
            return engine.GameViewport.GameInstance.LocalPlayers[1].PlayerController
        end)
        if ok and valid(pc) then return pc end
    end
    local all = FindAllOf("PlayerController")
    if all then
        for _, c in ipairs(all) do
            if valid(c) and c:IsLocalPlayerController() then return c end
        end
    end
    return nil
end

-- Icarus keeps the character's level in its actor state object (UActorState.Level,
-- next to TotalExperience). Try the direct property first, then search by owner.
-- Only the level number is remembered between frames, never the object.
local lastLevel, lastLevelPawn = nil, nil
local lastLevelSearch = -100
local function readLevel(st)
    local ok, l = pcall(function() return st.Level end)
    if ok and type(l) == "number" then return math.floor(l) end
    return nil
end
local function playerLevel(pawn)
    local me = pawn:GetAddress()
    if lastLevelPawn ~= me then lastLevel, lastLevelPawn = nil, me end
    local ok, st = pcall(function() return pawn.ActorState end)
    if ok and valid(st) then
        local l = readLevel(st)
        if l then lastLevel = l; return l end
    end
    -- Searching every actor state is slow, so only retry every few seconds.
    if os.time() - lastLevelSearch < 5 then return lastLevel end
    lastLevelSearch = os.time()
    local all = FindAllOf("ActorState")
    for _, st in ipairs(all or {}) do
        if valid(st) then
            local okO, owner = pcall(function() return st:GetOuter() end)
            if not (okO and valid(owner) and owner:GetAddress() == me) then
                okO, owner = pcall(function() return st:GetOwner() end)
            end
            if okO and valid(owner) and owner:GetAddress() == me then
                local l = readLevel(st)
                if l then lastLevel = l; return l end
            end
        end
    end
    return lastLevel
end

local lastLoggedLevel = -1

-- Tamed animals (mounts, pets and livestock are all IcarusMountCharacter actors).
-- Tracked by name (tracker.lua), so there's no per-frame scan of every object and no
-- actor kept between frames.
local Tracker = require("tracker")
local Buildings = require("buildings")
Tracker.log = log
Buildings.log = log
Tracker.add("tames", "/Script/Icarus.IcarusMountCharacter", "IcarusMountCharacter")
-- The achievement (accolade) popup, so the minimap can step aside while it shows.
local POPUP_CLASS = "UMG_AccoladePopup_C"
-- Map waypoints that players place (the game replicates everyone's).
Tracker.add("waypoints", "/Script/Icarus.IcarusWaypointActor", "IcarusWaypointActor")
Tracker.add("popup", "/Script/UMG.UserWidget", POPUP_CLASS, function(cls) return cls == POPUP_CLASS end)

local loggedTame = {}
local function str(v)
    if v == nil then return nil end
    local ok, s = pcall(function() return v:ToString() end)
    if ok and type(s) == "string" and s ~= "" then return s end
    if type(v) == "string" and v ~= "" then return v end
    return nil
end
local function tameName(a, cls)
    for _, get in ipairs({
        function() return a.MountName end,
        function() return a.ActorState.MountName end,
    }) do
        local ok, v = pcall(get)
        local s = ok and str(v)
        if s then return s end
    end
    -- Fall back to the species from the class name, e.g. BP_Mount_Horse_C -> Horse.
    local n = cls:gsub("_C$", ""):gsub("^BP_", ""):gsub("^Mount_", ""):gsub("^Tame_", "")
    return (n:gsub("_", " "))
end
local function readTames()
    local list = {}
    Tracker.each("tames", function(a)
        local okC, cls = pcall(function() return a:GetClass():GetFName():ToString() end)
        cls = okC and cls or "?"
        local l = a:K2_GetActorLocation()
        local name = tameName(a, cls)
        if not loggedTame[cls] then
            loggedTame[cls] = true
            log(string.format("tame found: %s name=%s", cls, name))
        end
        local okR, r = pcall(function() return a:K2_GetActorRotation() end)
        list[#list + 1] = { name = name, x = l.X, y = l.Y, z = l.Z, yaw = okR and r.Yaw or 0 }
    end)
    return list
end

-- True while a widget is actually on screen: it and every parent are visible.
local function widgetShown(w, depth)
    depth = depth or 0
    if depth > 12 or not valid(w) then return false end
    local ok, vis = pcall(function() return w:IsVisible() end)
    if not ok or not vis then return false end
    local okO, op = pcall(function() return w:GetRenderOpacity() end)
    if okO and type(op) == "number" and op < 0.05 then return false end
    local okP, parent = pcall(function() return w:GetParent() end)
    if okP and valid(parent) then return widgetShown(parent, depth + 1) end
    -- Top of this widget's own tree: in the viewport, or inside another user widget.
    local okV, inVp = pcall(function() return w:IsInViewport() end)
    if okV and inVp then return true end
    local okT, tree = pcall(function() return w:GetOuter() end)
    if okT and valid(tree) then
        local okU, owner = pcall(function() return tree:GetOuter() end)
        if okU and valid(owner) then return widgetShown(owner, depth + 1) end
    end
    return false
end

-- A popup lasts a few seconds. If one seems to stay up much longer, it's probably a
-- hidden-but-"visible" container rather than a real popup, so stop hiding for it.
local POPUP_MAX_SECONDS = 20
local popupWasShown, popupSince, popupIgnored = false, 0, false
local function achievementShowing()
    local shown = false
    Tracker.each("popup", function(w) if not shown and widgetShown(w) then shown = true end end)
    if shown ~= popupWasShown then
        popupWasShown, popupSince, popupIgnored = shown, os.time(), false
        log("achievement popup " .. (shown and "shown, hiding minimap" or "gone, minimap back"))
    end
    if shown and not popupIgnored and os.time() - popupSince > POPUP_MAX_SECONDS then
        popupIgnored = true
        log("achievement popup still 'visible' after " .. POPUP_MAX_SECONDS .. " s, showing the minimap anyway")
    end
    return shown and not popupIgnored
end

local seededWorld = nil
local function onWorld(world)
    if world == seededWorld then return end
    seededWorld = world
    for _, key in ipairs({ "tames", "popup", "waypoints" }) do
        Tracker.clear(key)
        local ok, err = pcall(Tracker.seed, key)
        if not ok then log("seed " .. key .. " failed: " .. tostring(err)) end
    end
end

-- Reads everything both outputs need. Returns nil when not in a game world.
local function gather()
    local pc = localController()
    if not valid(pc) then return nil end
    local world = pc:GetWorld()
    local info = { pc = pc, enabled = mode > 0, playerNames = mode >= 2, tameNames = mode >= 3, minLevel = MIN_LEVEL }
    info.world = valid(world) and world:GetAddress() or nil
    info.map = valid(world) and world:GetFName():ToString() or "unknown"
    local pawn = pc.Pawn
    if not valid(pawn) then info.noPawn = true; return info end

    info.level = playerLevel(pawn)
    if info.level ~= lastLoggedLevel then
        lastLoggedLevel = info.level
        log("character level: " .. tostring(info.level))
    end
    info.locked = MIN_LEVEL > 0 and info.level ~= nil and info.level < MIN_LEVEL

    -- Menus, inventory and other windows show the mouse cursor.
    local okM, cursor = pcall(function() return pc.bShowMouseCursor end)
    info.menuOpen = okM and cursor == true

    if info.locked then return info end

    local loc = pawn:K2_GetActorLocation()
    local rot = pc:GetControlRotation()
    info.x, info.y, info.z, info.yaw = loc.X, loc.Y, loc.Z, rot.Yaw
    local myPs = nil
    pcall(function() myPs = pc.PlayerState end)

    if info.world then onWorld(info.world) end
    local okT, list = pcall(readTames)
    info.tames = okT and list or {}
    local okP, popup = pcall(achievementShowing)
    info.popup = okP and popup or false
    if info.world then
        local okB, b = pcall(Buildings.get, info.world, info.x, info.y)
        if okB then info.buildings = b
        elseif not loggedTame["!bld"] then loggedTame["!bld"] = true; log("building outlines failed: " .. tostring(b)) end
    end

    info.others = {}
    local mySlot = 1
    local slotByPs = {}
    local okGs, gs = pcall(function() return world.GameState end)
    if okGs and valid(gs) then
        local me = pawn:GetAddress()
        local myPsAddr = valid(myPs) and myPs:GetAddress() or nil
        local slot = 0
        slotByPs = {}
        gs.PlayerArray:ForEach(function(_, elem)
            slot = slot + 1
            local ps = elem:get()
            if not valid(ps) then return end
            if ps:GetAddress() == myPsAddr then mySlot = slot end
            slotByPs[ps:GetAddress()] = slot
            local p = ps.PawnPrivate
            if valid(p) and p:GetAddress() ~= me then
                local l = p:K2_GetActorLocation()
                local okR, r = pcall(function() return p:K2_GetActorRotation() end)
                info.others[#info.others + 1] = {
                    name = playerName(ps), x = l.X, y = l.Y, z = l.Z,
                    yaw = okR and r.Yaw or 0,
                    color = { Identity.color({ ps = ps, pawn = p, name = playerName(ps) }, slot) },
                }
            end
        end)
    end
    -- Your own colour: the game's identity for you, or your place in the player list.
    info.color = { Identity.color({ ps = myPs, pawn = pawn, pc = pc, name = "you" }, mySlot) }

    -- Waypoints, coloured like the player who placed them.
    info.waypoints = {}
    pcall(Tracker.each, "waypoints", function(wp)
        local l = wp:K2_GetActorLocation()
        local okO, owner = pcall(function() return wp:GetOwningPlayerState() end)
        local w = { x = l.X, y = l.Y, z = l.Z, name = "Waypoint" }
        if okO and valid(owner) then
            w.name = playerName(owner)
            w.color = { Identity.color({ ps = owner, name = w.name }, slotByPs[owner:GetAddress()] or 1) }
        else
            w.color = { 255, 255, 255 }
        end
        info.waypoints[#info.waypoints + 1] = w
    end)
    return info
end

local function hex(c)
    if not c or not c[1] then return "#ff5d5d" end
    return string.format("#%02x%02x%02x", c[1], c[2], c[3])
end

local function toJson(info)
    seq = seq + 1
    if not info.enabled or info.noPawn then
        return string.format('{"seq":%d,"time":%d,"hidden":true}', seq, os.time())
    end
    if info.locked then
        return string.format('{"seq":%d,"time":%d,"map":"%s","locked":true,"level":%d,"minLevel":%d}',
            seq, os.time(), esc(info.map), info.level, MIN_LEVEL)
    end
    local others = {}
    for _, o in ipairs(info.others) do
        others[#others + 1] = string.format('{"name":"%s","x":%s,"y":%s,"z":%s,"yaw":%s,"color":"%s"}',
            esc(o.name), f1(o.x), f1(o.y), f1(o.z), f1(o.yaw), hex(o.color))
    end
    local tl = {}
    for _, t in ipairs(info.tames or {}) do
        tl[#tl + 1] = string.format('{"name":"%s","x":%s,"y":%s,"z":%s}', esc(t.name), f1(t.x), f1(t.y), f1(t.z))
    end
    return string.format('{"seq":%d,"time":%d,"map":"%s","locked":false,"level":%s,"minLevel":%d,"x":%s,"y":%s,"z":%s,"yaw":%s,"color":"%s","others":[%s],"tames":[%s]}',
        seq, os.time(), esc(info.map), info.level and tostring(info.level) or "null", MIN_LEVEL,
        f1(info.x), f1(info.y), f1(info.z), f1(info.yaw), hex(info.color), table.concat(others, ","), table.concat(tl, ","))
end

local function write(json)
    local fh = io.open(TMP, "w")
    if not fh then return end
    fh:write(json)
    fh:close()
    os.remove(OUT)
    os.rename(TMP, OUT)
end

local function reportError(where, err)
    local msg = where .. ": " .. tostring(err)
    if msg ~= lastError then
        lastError = msg
        log(msg)
    end
end

-- Overlay: update every frame when possible, otherwise ~60 times a second.
local function overlayTick()
    local ok, info = pcall(gather)
    if not ok then return reportError("gather failed", info) end
    local ok2, err = pcall(Overlay.update, info)
    if not ok2 then reportError("overlay failed", err) end
end
if EngineTickAvailable then
    LoopInGameThreadAfterFrames(1, overlayTick)
else
    LoopInGameThreadWithDelay(16, overlayTick)
end

-- Browser viewer file, a few times a second.
if WRITE_VIEWER_FILE then
    LoopInGameThreadWithDelay(VIEWER_INTERVAL_MS, function()
        local ok, info = pcall(gather)
        if ok and info then
            local okJ, json = pcall(toJson, info)
            if okJ then write(json) else reportError("viewer file failed", json) end
        end
    end)
end

RegisterKeyBind(Key.F8, function()
    mode = (mode + 1) % 4
    log("minimap " .. MODE_TEXT[mode])
end)

RegisterKeyBind(Key.F7, function()
    ExecuteInGameThread(function() Overlay.cycleZoom() end)
end)

log("loaded (overlay + viewer file at " .. OUT .. ")")

-- Shows how far away your waypoint and teammates are, as small text on their icons on
-- the game's own compass bar. Independent of the minimap: it works with the map off.

local Labels = require("compass_labels")

local Compass = { log = function(_) end }

local DISTANCE_FRAMES = 12  -- frames between distance updates; labels move every frame

local logged = {}
local function logOnce(key, msg)
    if not logged[key] then logged[key] = true; Compass.log("compass: " .. msg) end
end
Labels.logOnce = logOnce

local function valid(o) return o ~= nil and o.IsValid ~= nil and o:IsValid() end

-- Compass icons that get a distance. The game uses other icon classes for beacons,
-- search areas and boss exits; those are left alone.
local LABELLED = {
    UMG_IcarusCompassIcon_Player_C = true,
    UMG_IcarusCompassIcon_PlayerWaypoint_C = true,
}

-- The actor an icon stands for: the owner of its map icon component.
local function iconActor(icon)
    local component = icon.LinkedMapIcon
    if not valid(component) then return nil end
    local actor = component.IconParentActor
    if not valid(actor) then actor = component:GetOwner() end
    if not valid(actor) then return nil end
    -- A player state has no position of its own, so use the character it controls.
    if actor:IsA("/Script/Engine.PlayerState") then actor = actor.PawnPrivate end
    return valid(actor) and actor or nil
end

local function distanceM(a, b)
    local dx, dy, dz = a.X - b.X, a.Y - b.Y, a.Z - b.Z
    return math.sqrt(dx * dx + dy * dy + dz * dz) / 100   -- world units are centimetres
end

local function distanceText(m)
    if m < 999.5 then return string.format("%d m", math.floor(m + 0.5)) end
    return string.format("%.1f km", m / 1000)
end

-- Icon path -> its distance text, or false for none. Reused until the next distance update.
local texts = {}
local frame = 0

local function iconText(icon, me, from)
    local path = icon:GetFullName()
    local cached = texts[path]
    if cached == nil then
        local actor = iconActor(icon)
        cached = actor and actor:GetAddress() ~= me
            and distanceText(distanceM(from, actor:K2_GetActorLocation())) or false
        texts[path] = cached
    end
    return cached
end

local function updateIcon(icon, me, from)
    local class = icon:GetClass():GetFName():ToString()
    if not LABELLED[class] then return end
    local text = iconText(icon, me, from)
    if text and Labels.show(icon, text) then
        logOnce("ok" .. class, "first label on " .. class .. ": " .. text)
    end
end

local function label(pc)
    local pawn = pc.Pawn
    if not valid(pawn) then return end
    -- Only the in-prospect controller has the game HUD (not the main menu's).
    if not pc:IsA("/Script/Icarus.IcarusPlayerControllerSurvival") then return end
    local hud = pc.UserInterface
    if not valid(hud) then return end
    local compass = hud.UMG_IcarusCompassWidget
    if not valid(compass) then return end

    frame = frame + 1
    if frame % DISTANCE_FRAMES == 0 then texts = {} end
    local me, from = pawn:GetAddress(), pawn:K2_GetActorLocation()
    compass.CompassIcons:ForEach(function(_, elem)
        local icon = elem:get()
        if not valid(icon) then return end
        local ok, err = pcall(updateIcon, icon, me, from)
        if not ok then logOnce("icon" .. tostring(err), "icon skipped: " .. tostring(err)) end
    end)
end

-- Call every frame. pc: the local player controller, or nil. Labels that aren't shown
-- again are removed, so passing enabled = false clears the compass.
function Compass.update(pc, enabled)
    if enabled and pc then
        local ok, err = pcall(label, pc)
        if not ok then logOnce("update" .. tostring(err), "update failed: " .. tostring(err)) end
    end
    local ok, err = pcall(Labels.sweep)
    if not ok then logOnce("sweep" .. tostring(err), "clean-up failed: " .. tostring(err)) end
end

return Compass

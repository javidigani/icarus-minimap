-- Player colours: Icarus gives every player in a session an identity (D_PlayerIdentity),
-- each with its own colour, used on the game's map and HUD. This finds the identity
-- of a player and returns that colour, so the minimap matches the game.

local Identity = { log = function(_) end }

-- sRGB colours from the game's D_PlayerIdentity table (Icarus 3.1.1).
local COLORS = {
  ["1"] = { 222, 70, 37 },
  ["2"] = { 0, 132, 253 },
  ["3"] = { 66, 211, 99 },
  ["4"] = { 246, 228, 51 },
  ["5"] = { 250, 103, 207 },
  ["6"] = { 79, 218, 230 },
  ["7"] = { 243, 196, 111 },
  ["8"] = { 222, 222, 222 },
}

local function valid(o) return o ~= nil and o.IsValid ~= nil and o:IsValid() end

local LIBRARY = "/Game/BP/MiscConstructs/IcarusFunctionLibrary.Default__IcarusFunctionLibrary_C"
local ROWS = "/Script/Icarus.Default__PlayerIdentityLibrary"

-- The game keeps each player's identity as a number on their player state. It turns that
-- number into a colour itself, so ask it, first for the colour and else for the table row.
-- Returns { r, g, b } and a text for the log, or nil and the reason.
local function queryColor(ps)
    if not valid(ps) then return nil, "no player state" end
    local ok, index = pcall(function() return ps:GetPlayerVisualIdentity() end)
    if not ok or type(index) ~= "number" then
        ok, index = pcall(function() return ps.PlayerIdentityVisual end)
    end
    if not ok or type(index) ~= "number" then return nil, "no identity number: " .. tostring(index) end
    if index < 0 then return nil, "identity not set yet" end

    local okC, r, g, b = pcall(function()
        local out = {}
        StaticFindObject(LIBRARY):GetPlayerIdentityData(index, ps, out)
        return out.Color.R, out.Color.G, out.Color.B
    end)
    if okC and type(r) == "number" and type(g) == "number" and type(b) == "number" and r + g + b > 0 then
        return { r, g, b }, string.format("%d", index)
    end
    local okR, row = pcall(function()
        return StaticFindObject(ROWS):MakePlayerIdentityFromIndex(index).RowName:ToString()
    end)
    if okR and COLORS[row] then return COLORS[row], string.format("%d (row %s)", index, row) end
    return nil, string.format("no colour for identity %d: %s; %s", index, tostring(r), tostring(row))
end

local cache = {}   -- player state address -> { color=, text=, t=os.time() }
local warned = {}

-- who = { ps = PlayerState, name = for the log }, index = place in the player list, used
-- for a guess when the game doesn't tell. Returns r, g, b in 0..255.
function Identity.color(who, index)
    local key = valid(who.ps) and who.ps:GetAddress() or index
    local c = cache[key]
    if not c or os.time() - c.t > 10 then
        local color, text = queryColor(who.ps)
        if color and (not c or c.text ~= text) then
            Identity.log(string.format("player colours: %s is identity %s, #%02x%02x%02x",
                tostring(who.name or key), text, color[1], color[2], color[3]))
        elseif not color and not warned[text] then
            warned[text] = true
            Identity.log("player colours: " .. text .. ", guessing from the player list")
        end
        c = { color = color, text = text, t = os.time() }
        cache[key] = c
    end
    local col = c.color or COLORS[tostring(((index or 1) - 1) % 8 + 1)]
    return col[1], col[2], col[3]
end

-- Converts an sRGB 0..255 colour to the linear colour UMG expects.
function Identity.linear(r, g, b)
    local function lin(v) v = v / 255; return v <= 0.04045 and v / 12.92 or ((v + 0.055) / 1.055) ^ 2.4 end
    return { R = lin(r), G = lin(g), B = lin(b), A = 1 }
end

return Identity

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

local function rowNameOf(v)
    if v == nil then return nil end
    for _, get in ipairs({
        function() return v.RowName:ToString() end,
        function() return v.Identity.RowName:ToString() end,
        function() return v:ToString() end,
    }) do
        local ok, s = pcall(get)
        if ok and type(s) == "string" and s ~= "" and s ~= "None" then return s end
    end
    return nil
end

-- The game decides each player's identity (and so their map colour) in its player
-- state blueprint: AIcarusPlayerState::GetPlayerVisualIdentity. Ask it directly.
local function queryRow(who)
    if not valid(who.ps) then return nil, "no player state" end
    local ok, ret = pcall(function() return who.ps:GetPlayerVisualIdentity() end)
    if not ok then return nil, ret end
    local row = rowNameOf(ret)
    if not row then return nil, "no row in result" end
    return row
end

local cache = {}   -- player state address -> { row=..., t=os.time() }
local warned = false

-- who = { ps = PlayerState, pawn = Pawn, pc = Controller or nil }, index = fallback slot.
-- Returns r, g, b in 0..255.
function Identity.color(who, index)
    local key = valid(who.ps) and who.ps:GetAddress() or (valid(who.pawn) and who.pawn:GetAddress()) or index
    local c = cache[key]
    if not c or os.time() - c.t > 10 then
        local row, err = queryRow(who)
        if not row and not warned and err then
            warned = true
            Identity.log("player colours: lookup failed (" .. tostring(err) .. "), using fallback colours")
        end
        if row and (not c or c.row ~= row) then
            Identity.log(string.format("player colours: %s is identity %s", tostring(who.name or key), row))
        end
        c = { row = row, t = os.time() }
        cache[key] = c
    end
    local col = COLORS[c.row or ""] or COLORS[(c.row or ""):match("(%d+)$") or ""]
        or COLORS[tostring(((index or 1) - 1) % 8 + 1)]
    return col[1], col[2], col[3], c.row
end

-- Converts an sRGB 0..255 colour to the linear colour UMG expects.
function Identity.linear(r, g, b)
    local function lin(v) v = v / 255; return v <= 0.04045 and v / 12.92 or ((v + 0.055) / 1.055) ^ 2.4 end
    return { R = lin(r), G = lin(g), B = lin(b), A = 1 }
end

return Identity

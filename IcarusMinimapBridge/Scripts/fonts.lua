-- The game's own fonts, borrowed from its text widgets, so no font ships with the mod.
-- They are remembered by path, never by reference, because the game can free them.

local Fonts = { log = function(_) end }

-- Parts of "font name/face" to look for, best first.
local WANTED = {
    title = { "carbonregular", "carbon" },
    body = { "industry_font/book", "font_industry/book", "industry/book", "industry_font/medium", "industry" },
}

local function valid(o) return o ~= nil and o.IsValid ~= nil and o:IsValid() end

local found = nil   -- { title = { path, face }, body = ... }

-- Looks through the game's text widgets once, the first time the fonts are needed.
local function find()
    local list, seen = {}, {}
    for _, tb in ipairs(FindAllOf("TextBlock") or {}) do
        pcall(function()
            local font = tb.Font
            local path = font.FontObject:GetFullName():match("^%S+%s+(.+)$")
            local face = font.TypefaceFontName:ToString()
            if path and not seen[path .. "|" .. face] then
                seen[path .. "|" .. face] = true
                local name = path:match("([^%.]+)$") .. "/" .. face
                list[#list + 1] = { path = path, face = face, name = name:lower() }
            end
        end)
    end
    if #list == 0 then return end   -- the game's UI isn't loaded yet, try again next time
    found = {}
    for use, hints in pairs(WANTED) do
        for _, hint in ipairs(hints) do
            for _, f in ipairs(list) do
                if not found[use] and f.name:find(hint, 1, true) then found[use] = f end
            end
        end
        Fonts.log(use .. " font: " .. (found[use] and found[use].name or "not found, using the default"))
    end
end

-- Sets the font and size of a text block. use: "title" or "body".
function Fonts.apply(tb, use, size)
    if not found then find() end
    local f = found and found[use]
    local obj, face = f and StaticFindObject(f.path), f and f.face
    if not valid(obj) then obj, face = tb.Font.FontObject, "Regular" end
    tb:SetFont({ FontObject = obj, TypefaceFontName = FName(face), Size = size })
end

return Fonts

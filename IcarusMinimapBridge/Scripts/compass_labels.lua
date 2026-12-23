-- Draws a small distance label on a compass icon.
-- The game's icon is a single image, so nothing can be added inside it. Instead the label
-- is a neighbour of the icon, in the same compass panel: an invisible box of the icon's
-- size that copies the icon's place, movement and fading, with the text at its bottom edge.

local Labels = { logOnce = function(_, _) end }

local FONT_SIZE = 9
local TEXT_OFFSET_Y = 0    -- moves the text down (positive) or up (negative)

local VIS_COLLAPSED, VIS_HIT_TEST_INVISIBLE = 1, 3

-- Icon path -> { box = path, text = path, last = {last values set} }. Only names are
-- kept; the widgets are looked up again on every use, so a freed one is never touched.
local known = {}
local count = 0

local function valid(o) return o ~= nil and o.IsValid ~= nil and o:IsValid() end

local function pathOf(obj) return (obj:GetFullName():match("^%S+%s+(.+)$")) end

local function className(obj) return obj:GetClass():GetFName():ToString() end

local function construct(class, outer)
    count = count + 1
    local cls = StaticFindObject("/Script/UMG." .. class)
    return StaticConstructObject(cls, outer, FName("IcarusMinimap_Compass_" .. class .. "_" .. count))
end

-- The compass panel an icon sits in, and what kind of panel it is.
local function panelOf(icon)
    local panel = icon:GetParent()
    if not valid(panel) then return nil, "none" end
    if panel:IsA("/Script/UMG.Overlay") then return panel, "overlay" end
    if panel:IsA("/Script/UMG.CanvasPanel") then return panel, "canvas" end
    return nil, className(panel)
end

local function create(icon)
    local panel, kind = panelOf(icon)
    if not panel then
        Labels.logOnce("panel" .. kind, "can't add a label next to the compass icon, its panel is: " .. kind)
        return nil
    end

    local text = construct("TextBlock", panel:GetOuter())
    text:SetFont({ FontObject = text.Font.FontObject, TypefaceFontName = FName("Bold"), Size = FONT_SIZE,
        OutlineSettings = { OutlineSize = 1, OutlineColor = { R = 0, G = 0, B = 0, A = 1 } } })
    local canvas = construct("CanvasPanel", panel:GetOuter())
    local textSlot = canvas:AddChildToCanvas(text)
    textSlot:SetAnchors({ Minimum = { X = 0.5, Y = 1 }, Maximum = { X = 0.5, Y = 1 } })
    textSlot:SetAlignment({ X = 0.5, Y = 1 })
    textSlot:SetAutoSize(true)
    textSlot:SetPosition({ X = 0, Y = TEXT_OFFSET_Y })
    local box = construct("SizeBox", panel:GetOuter())
    box:AddChild(canvas)
    box:SetVisibility(VIS_COLLAPSED)
    if kind == "overlay" then panel:AddChildToOverlay(box) else panel:AddChildToCanvas(box) end
    return { box = pathOf(box), text = pathOf(text), kind = kind, last = {} }
end

-- The label's widgets, or nil when the game has freed or removed them.
local function find(entry)
    local box, text = StaticFindObject(entry.box), StaticFindObject(entry.text)
    if valid(box) and valid(text) and valid(box:GetParent()) then return box, text end
    return nil
end

-- Calls set() only when the values differ from the last call.
local function apply(entry, field, set, ...)
    local key = table.concat({ ... }, ",")
    if entry.last[field] == key then return end
    if entry.last[field] then
        Labels.logOnce("moves" .. field, "compass icon changes its " .. field .. ": " .. key)
    end
    entry.last[field] = key
    set()
end

local function setVisible(entry, box, visible)
    if entry.visible == visible then return end
    entry.visible = visible
    box:SetVisibility(visible and VIS_HIT_TEST_INVISIBLE or VIS_COLLAPSED)
end

local function copySlot(entry, icon, box)
    local from, to = icon.Slot, box.Slot
    if entry.kind == "overlay" then
        local p = from.Padding
        local l, t, r, b = p.Left, p.Top, p.Right, p.Bottom
        apply(entry, "padding", function()
            to:SetPadding({ Left = l, Top = t, Right = r, Bottom = b })
        end, l, t, r, b)
        local h, v = from.HorizontalAlignment, from.VerticalAlignment
        apply(entry, "alignment", function()
            to:SetHorizontalAlignment(h)
            to:SetVerticalAlignment(v)
        end, h, v)
    else
        local d = from.LayoutData
        local o, lo, hi, al = d.Offsets, d.Anchors.Minimum, d.Anchors.Maximum, d.Alignment
        local layout = {
            Offsets = { Left = o.Left, Top = o.Top, Right = o.Right, Bottom = o.Bottom },
            Anchors = { Minimum = { X = lo.X, Y = lo.Y }, Maximum = { X = hi.X, Y = hi.Y } },
            Alignment = { X = al.X, Y = al.Y },
        }
        local auto = from.bAutoSize
        apply(entry, "layout", function()
            to:SetLayout(layout)
            to:SetAutoSize(auto)
        end, o.Left, o.Top, o.Right, o.Bottom, lo.X, lo.Y, hi.X, hi.Y, al.X, al.Y, tostring(auto))
    end
end

-- Puts the label exactly where the icon is now.
local function follow(entry, icon, box)
    local image = icon.Image_Waypoint
    if not icon:IsVisible() or (valid(image) and not image:IsVisible()) then
        return setVisible(entry, box, false)
    end
    local size = icon:GetDesiredSize()
    local w, h = size.X, size.Y
    if w <= 0 or h <= 0 then return setVisible(entry, box, false) end   -- not laid out yet
    apply(entry, "size", function()
        box:SetWidthOverride(w)
        box:SetHeightOverride(h)
    end, w, h)

    -- One line in the log with the layout, to help when labels look wrong.
    local area = icon:GetParent():GetDesiredSize()
    Labels.logOnce("layout", string.format("compass icon %.0fx%.0f in %s %.0fx%.0f", w, h, entry.kind, area.X, area.Y))

    copySlot(entry, icon, box)

    local rt, pivot = icon.RenderTransform, icon.RenderTransformPivot
    local x, y, sx, sy = rt.Translation.X, rt.Translation.Y, rt.Scale.X, rt.Scale.Y
    local px, py = pivot.X, pivot.Y
    apply(entry, "translation", function() box:SetRenderTranslation({ X = x, Y = y }) end, x, y)
    apply(entry, "scale", function()
        box:SetRenderTransformPivot({ X = px, Y = py })
        box:SetRenderScale({ X = sx, Y = sy })
    end, sx, sy, px, py)

    -- The game may fade the whole icon or only its image.
    local opacity = icon:GetRenderOpacity() * icon.ColorAndOpacity.A
    if valid(image) then opacity = opacity * image:GetRenderOpacity() * image.ColorAndOpacity.A end
    apply(entry, "opacity", function() box:SetRenderOpacity(opacity) end, opacity)
    setVisible(entry, box, true)
end

-- Shows str on an icon. Call it every frame so the label keeps up with the icon.
-- Returns true once the label is in place.
function Labels.show(icon, str)
    local path = pathOf(icon)
    local entry = known[path]
    local box, text
    if entry then box, text = find(entry) end
    if not box then
        entry = create(icon)
        known[path] = entry
        if not entry then return false end
        box, text = find(entry)
        if not box then return false end
    end
    entry.used = true
    if entry.str ~= str then
        entry.str = str
        text:SetText(FText(str))
    end
    follow(entry, icon, box)
    return entry.visible
end

-- Removes every label that Labels.show was not called for since the last sweep, such as
-- those of icons that are gone.
function Labels.sweep()
    for path, entry in pairs(known) do
        if entry.used then
            entry.used = false
        else
            local box = find(entry)
            if box then box:RemoveFromParent() end
            known[path] = nil
        end
    end
end

return Labels

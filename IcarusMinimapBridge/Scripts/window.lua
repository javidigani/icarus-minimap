-- The settings window: a small panel with checkboxes, built at runtime from plain UMG
-- widgets in the style of the game's own panels. While it is open the mouse belongs to the window, through the same calls the
-- game uses for its own menus (PushUIInput and PopUIInput), so clicks don't reach the game.
-- Every option also has a number key, which works while the window is open.

local Settings = require("settings")
local Fonts = require("fonts")
local Identity = require("identity")

local Window = { log = function(_) end }

-- needsMap: part of the minimap, so it is disabled while the minimap is off.
local ROWS = {
    { key = "minimap",        text = "Minimap" },
    { key = "playerNames",    text = "Player names on the minimap",           needsMap = true },
    { key = "animalNames",    text = "Animal names on the minimap",           needsMap = true },
    { key = "infrastructure", text = "Drills, generators, pumps and beacons", needsMap = true },
    { key = "zoom",           text = "Minimap width",                         needsMap = true },
    { key = "compass",        text = "Distances on the compass" },
}
Window.KEY_COUNT = #ROWS   -- number keys in use, one per row

local function enabled(row) return not row.needsMap or Settings.get("minimap") end

local FONT_SIZE, TITLE_SIZE, SMALL_SIZE = 14, 16, 11
local BOX_SIZE = 20             -- the square of a checkbox, in widget units
local Z_IN_VIEWPORT = 50
local LOCK_NONE = 0             -- EMouseLockMode::DoNotLock

local function color(r, g, b, a)
    local c = Identity.linear(r, g, b)
    c.A = a or 1
    return c
end
-- The amber, near-black and cream of the game's own panels.
local AMBER, INK = color(252, 184, 38), color(20, 18, 14)
local BACK, ROW, ROW_HOVER = color(20, 20, 20, 0.94), color(48, 48, 46), color(74, 74, 68)
local CREAM, MUTED, DISABLED = color(222, 224, 190), color(150, 150, 130), color(92, 92, 84)

local VIS_VISIBLE, VIS_HIDDEN, VIS_HIT_TEST_INVISIBLE = 0, 2, 3
local CENTER = 2                -- EVerticalAlignment and EHorizontalAlignment
local FILL = { Value = 1, SizeRule = 1 }

local function valid(o) return o ~= nil and o.IsValid ~= nil and o:IsValid() end

-- The open window's widgets, or nil while closed. The viewport keeps them alive, and they
-- are forgotten without being touched when the world changes.
local ui = nil

-- Set by the key binds, which run outside the game thread, and handled in update().
local wantToggle, wantClose, pressedNumbers = false, false, {}
function Window.requestToggle() wantToggle = true end
-- For Esc. The game can react to the same key press and open its own menu, so the window
-- makes room for that menu instead of staying open behind it.
function Window.requestClose() if ui then wantClose = true end end
function Window.requestNumber(n) if ui then pressedNumbers[#pressedNumbers + 1] = n end end
function Window.isOpen() return ui ~= nil end

local count = 0
local function construct(class, outer)
    count = count + 1
    local cls = StaticFindObject("/Script/UMG." .. class)
    if not valid(cls) then error("missing UMG class " .. class) end
    return StaticConstructObject(cls, outer, FName("IcarusMinimapSettings_" .. class .. "_" .. count))
end

local function pad(l, t, r, b) return { Left = l, Top = t, Right = r, Bottom = b } end

local function setColor(tb, c) tb:SetColorAndOpacity({ SpecifiedColor = c, ColorUseRule = 0 }) end

local function label(tree, str, use, size, c)
    local tb = construct("TextBlock", tree)
    Fonts.apply(tb, use, size)
    setColor(tb, c)
    tb:SetText(FText(str))
    return tb
end

-- A box of one colour around some content.
local function block(tree, c, padding, content)
    local b = construct("Border", tree)
    b:SetBrushColor(c)
    b:SetPadding(padding)
    if content then b:AddChild(content) end
    return b
end

-- Adds a widget to a horizontal box, centred on the line. fill: take the free space.
local function addTo(line, child, padding, fill)
    local slot = line:AddChildToHorizontalBox(child)
    slot:SetVerticalAlignment(CENTER)
    if padding then slot:SetPadding(padding) end
    if fill then slot:SetSize(FILL) end
end

-- Hides the engine's own checkbox pictures and lets the content fill the whole checkbox,
-- so all of it can be clicked.
local STYLE_IMAGES = {
    "UncheckedImage", "UncheckedHoveredImage", "UncheckedPressedImage",
    "CheckedImage", "CheckedHoveredImage", "CheckedPressedImage",
}
local function clearStyle(cb)
    local ok, err = pcall(function()
        cb.WidgetStyle.CheckBoxType = 1                                         -- toggle button
        for _, name in ipairs(STYLE_IMAGES) do cb.WidgetStyle[name].DrawAs = 0 end  -- draw nothing
        if cb.WidgetStyle.CheckBoxType ~= 1 or cb.WidgetStyle.CheckedImage.DrawAs ~= 0 then
            error("the change didn't stick")
        end
    end)
    if not ok then Window.log("could not restyle a checkbox: " .. tostring(err)) end
end

-- A checkbox drawn in the game's style: a dark row with a square that fills with amber.
-- keyHint: the number key, shown at the right end.
local function checkbox(tree, str, keyHint)
    local mark = construct("Image", tree)
    mark:SetColorAndOpacity(AMBER)
    local square = construct("SizeBox", tree)
    square:SetWidthOverride(BOX_SIZE)
    square:SetHeightOverride(BOX_SIZE)
    square:AddChild(block(tree, MUTED, pad(2, 2, 2, 2), block(tree, INK, pad(3, 3, 3, 3), mark)))
    local text = label(tree, str, "body", FONT_SIZE, CREAM)

    local line = construct("HorizontalBox", tree)
    addTo(line, square)
    addTo(line, text, pad(12, 0, 24, 0), true)
    local hints = {}   -- text next to the checkbox that is dimmed along with it
    if keyHint then
        hints[1] = { tb = label(tree, keyHint, "body", FONT_SIZE, MUTED), color = MUTED }
        addTo(line, hints[1].tb)
    end
    local row = block(tree, ROW, pad(12, 7, 14, 7), line)

    local cb = construct("CheckBox", tree)
    cb.IsFocusable = false   -- keeps the keyboard focus on the window
    clearStyle(cb)
    cb:AddChild(row)
    return { cb = cb, mark = mark, text = text, row = row, hints = hints }
end

-- Shows the state of a checkbox: the mark, the colours and the mouse being over it. A
-- disabled one keeps its mark, because the choice comes back with the minimap.
local function paint(b)
    local on = enabled(b.option)
    if b.painted ~= b.shown or b.enabled ~= on then
        b.painted, b.enabled = b.shown, on
        b.cb:SetIsEnabled(on)
        b.mark:SetVisibility(b.shown and VIS_HIT_TEST_INVISIBLE or VIS_HIDDEN)
        b.mark:SetColorAndOpacity(on and AMBER or DISABLED)
        setColor(b.text, not on and DISABLED or b.shown and CREAM or MUTED)
        for _, h in ipairs(b.hints) do setColor(h.tb, on and h.color or DISABLED) end
    end
    local hovered = on and b.cb:IsHovered()
    if b.hovered ~= hovered then
        b.hovered = hovered
        b.row:SetBrushColor(hovered and ROW_HOVER or ROW)
    end
end

local function build(pc)
    local outer = FindFirstOf("GameInstance")
    if not valid(outer) then outer = pc end
    local widget = construct("UserWidget", outer)
    local tree = construct("WidgetTree", widget)
    widget.WidgetTree = tree
    widget.bIsFocusable = true
    local root = construct("CanvasPanel", tree)
    tree.RootWidget = root

    local u = { widget = widget, boxes = {} }
    local function addBox(b, option, wanted, click)
        b.option, b.wanted, b.click, b.shown = option, wanted, click, wanted()
        b.cb:SetIsChecked(b.shown)
        paint(b)
        u.boxes[#u.boxes + 1] = b
        return b.cb
    end

    local function zoomRow(row, number)
        local line = construct("HorizontalBox", tree)
        local name = label(tree, row.text, "body", FONT_SIZE, CREAM)
        local hint = label(tree, number, "body", FONT_SIZE, MUTED)
        addTo(line, name, pad(12, 0, 16, 0), true)
        for i, z in ipairs(Settings.ZOOMS) do
            local b = checkbox(tree, z .. " m")
            if i == 1 then b.hints = { { tb = name, color = CREAM }, { tb = hint, color = MUTED } } end
            addTo(line, addBox(b, row, function() return Settings.get("zoom") == z end,
                function() Settings.set("zoom", z) end), pad(5, 0, 0, 0))
        end
        addTo(line, hint, pad(14, 0, 14, 0))
        return line
    end

    local list = construct("VerticalBox", tree)
    for i, row in ipairs(ROWS) do
        local key, line = row.key, nil
        if key == "zoom" then
            line = zoomRow(row, tostring(i))
        else
            line = addBox(checkbox(tree, row.text, tostring(i)), row,
                function() return Settings.get(key) end, function() Settings.toggle(key) end)
        end
        list:AddChildToVerticalBox(line):SetPadding(pad(0, 0, 0, 5))
    end

    local hint = "Click a row or press its number."
    list:AddChildToVerticalBox(label(tree, hint, "body", SMALL_SIZE, MUTED)):SetPadding(pad(12, 7, 0, 0))

    local title = construct("HorizontalBox", tree)
    addTo(title, label(tree, "MINIMAP SETTINGS", "title", TITLE_SIZE, INK), pad(0, 0, 40, 0), true)
    addTo(title, label(tree, "F8 CLOSES", "title", SMALL_SIZE, INK))

    local window = construct("VerticalBox", tree)
    window:AddChildToVerticalBox(block(tree, AMBER, pad(14, 7, 14, 7), title))
    window:AddChildToVerticalBox(block(tree, BACK, pad(14, 14, 14, 14), list))
    local slot = root:AddChildToCanvas(window)
    slot:SetAnchors({ Minimum = { X = 0.5, Y = 0.5 }, Maximum = { X = 0.5, Y = 0.5 } })
    slot:SetAlignment({ X = 0.5, Y = 0.5 })
    slot:SetAutoSize(true)

    widget:SetVisibility(VIS_VISIBLE)
    widget:AddToViewport(Z_IN_VIEWPORT)
    return u
end

local function takeMouse(pc, u)
    local ok, err = pcall(function() pc:PushUIInput(u.widget, false, true) end)
    if ok then u.pushed = true; return end
    Window.log("PushUIInput failed (" .. tostring(err) .. "), taking the mouse directly")
    StaticFindObject("/Script/UMG.Default__WidgetBlueprintLibrary")
        :SetInputMode_UIOnlyEx(pc, u.widget, LOCK_NONE)
    pc.bShowMouseCursor = true
end

local function giveMouseBack(pc, u)
    if u.pushed then
        pc:PopUIInput()
    else
        StaticFindObject("/Script/UMG.Default__WidgetBlueprintLibrary"):SetInputMode_GameOnly(pc)
        pc.bShowMouseCursor = false
    end
end

local function close(pc, why)
    local u = ui
    ui = nil
    pcall(function() u.widget:RemoveFromParent() end)
    local ok, err = pcall(giveMouseBack, pc, u)
    if not ok then Window.log("could not give the mouse back: " .. tostring(err)) end
    Window.log("settings window closed (" .. why .. "), mouse cursor " .. (pc.bShowMouseCursor and "still showing" or "hidden"))
end

local function open(pc, world)
    -- Not on top of the game's own menus.
    if pc.bShowMouseCursor then return Window.log("settings window not opened: another menu is open") end
    ui = build(pc)
    ui.world, ui.pc = world, pc:GetAddress()
    takeMouse(pc, ui)
    Window.log("settings window open, mouse cursor " .. (pc.bShowMouseCursor and "showing" or "NOT showing"))
end

local function applyInput()
    if not ui.widget:IsInViewport() then error("the game removed it") end
    for _, n in ipairs(pressedNumbers) do
        local row = ROWS[n]
        if row and enabled(row) then
            if row.key == "zoom" then Settings.nextZoom() else Settings.toggle(row.key) end
        end
    end
    for _, b in ipairs(ui.boxes) do
        local now = b.cb:IsChecked()
        if now ~= b.shown then
            b.shown = now
            if not ui.clicked then ui.clicked = true; Window.log("mouse click received") end
            if enabled(b.option) then b.click() end
        end
    end
    -- Show the result of clicks and keys. A click on the current zoom checks it again.
    for _, b in ipairs(ui.boxes) do
        local wanted = b.wanted()
        if b.shown ~= wanted then b.shown = wanted; b.cb:SetIsChecked(wanted) end
        paint(b)
    end
end

-- Call every frame. pc: the local player controller, world: the address of its world,
-- playing: true while the player has a character.
function Window.update(pc, world, playing)
    local toggle, shut = wantToggle, wantClose
    wantToggle, wantClose = false, false
    if ui and (not pc or ui.world ~= world or ui.pc ~= pc:GetAddress()) then ui = nil end
    if pc then
        if ui and (toggle or shut or not playing) then
            close(pc, toggle and "F8" or shut and "Esc" or "no character")
        elseif ui then
            local ok, err = pcall(applyInput)
            if not ok then
                Window.log("settings window failed: " .. tostring(err))
                close(pc, "error")
            end
        elseif toggle and playing then
            local ok, err = pcall(open, pc, world)
            if not ok then
                Window.log("could not open the settings window: " .. tostring(err))
                if ui then close(pc, "error") end
            end
        end
    end
    pressedNumbers = {}
end

return Window

-- The settings window: a small panel with checkboxes, built at runtime from plain UMG
-- widgets. While it is open the mouse belongs to the window, through the same calls the
-- game uses for its own menus (PushUIInput and PopUIInput), so clicks don't reach the game.
-- Every option also has a number key, which works while the window is open.

local Settings = require("settings")

local Window = { log = function(_) end }

local ROWS = {
    { key = "minimap",        text = "Minimap" },
    { key = "playerNames",    text = "Player names on the minimap" },
    { key = "animalNames",    text = "Animal names on the minimap" },
    { key = "infrastructure", text = "Drills, generators, pumps and beacons" },
    { key = "compass",        text = "Distances on the compass" },
}
Window.KEY_COUNT = #ROWS + 1   -- number keys in use; the last one changes the zoom

local FONT_SIZE, TITLE_SIZE, HINT_SIZE = 14, 18, 10
local Z_IN_VIEWPORT = 50
local VIS_VISIBLE = 0
local LOCK_NONE = 0             -- EMouseLockMode::DoNotLock
local WHITE = { R = 1, G = 1, B = 1, A = 1 }
local GREY = { R = 0.55, G = 0.55, B = 0.55, A = 1 }

local function valid(o) return o ~= nil and o.IsValid ~= nil and o:IsValid() end

-- The open window's widgets, or nil while closed. The viewport keeps them alive, and they
-- are forgotten without being touched when the world changes.
local ui = nil

-- Set by the key binds, which run outside the game thread, and handled in update().
local wantToggle, wantClose, pressedNumbers = false, false, {}
function Window.requestToggle() wantToggle = true end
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

local function label(tree, str, size, color)
    local tb = construct("TextBlock", tree)
    tb:SetFont({ FontObject = tb.Font.FontObject, TypefaceFontName = FName("Regular"), Size = size })
    tb:SetColorAndOpacity({ SpecifiedColor = color, ColorUseRule = 0 })
    tb:SetText(FText(str))
    return tb
end

local function pad(l, t, r, b) return { Left = l, Top = t, Right = r, Bottom = b } end

local function checkbox(tree, str, checked)
    local cb = construct("CheckBox", tree)
    cb.IsFocusable = false   -- keeps the keyboard focus on the window
    cb:AddChild(label(tree, "  " .. str, FONT_SIZE, WHITE))
    cb:SetIsChecked(checked)
    return cb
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

    local panel = construct("Border", tree)
    panel:SetBrushColor({ R = 0.02, G = 0.03, B = 0.04, A = 0.92 })
    panel:SetPadding(pad(24, 18, 24, 18))
    local slot = root:AddChildToCanvas(panel)
    slot:SetAnchors({ Minimum = { X = 0.5, Y = 0.5 }, Maximum = { X = 0.5, Y = 0.5 } })
    slot:SetAlignment({ X = 0.5, Y = 0.5 })
    slot:SetAutoSize(true)
    local list = construct("VerticalBox", tree)
    panel:AddChild(list)

    local u = { widget = widget, boxes = {} }
    list:AddChildToVerticalBox(label(tree, "Minimap settings", TITLE_SIZE, WHITE)):SetPadding(pad(0, 0, 0, 10))
    for i, row in ipairs(ROWS) do
        local key = row.key
        local checked = Settings.get(key)
        local cb = checkbox(tree, i .. ".  " .. row.text, checked)
        list:AddChildToVerticalBox(cb):SetPadding(pad(0, 5, 0, 5))
        u.boxes[#u.boxes + 1] = {
            cb = cb, shown = checked,
            wanted = function() return Settings.get(key) end,
            click = function() Settings.toggle(key) end,
        }
    end

    local zooms = construct("HorizontalBox", tree)
    list:AddChildToVerticalBox(zooms):SetPadding(pad(0, 5, 0, 5))
    zooms:AddChildToHorizontalBox(label(tree, Window.KEY_COUNT .. ".  Minimap width:", FONT_SIZE, WHITE))
    for _, z in ipairs(Settings.ZOOMS) do
        local checked = Settings.get("zoom") == z
        local cb = checkbox(tree, z .. " m", checked)
        zooms:AddChildToHorizontalBox(cb):SetPadding(pad(16, 0, 0, 0))
        u.boxes[#u.boxes + 1] = {
            cb = cb, shown = checked,
            wanted = function() return Settings.get("zoom") == z end,
            click = function() Settings.set("zoom", z) end,
        }
    end

    local hint = string.format("Click a box or press 1 to %d. F8 or Esc closes.", Window.KEY_COUNT)
    list:AddChildToVerticalBox(label(tree, hint, HINT_SIZE, GREY)):SetPadding(pad(0, 12, 0, 0))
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

local function close(pc)
    local u = ui
    ui = nil
    pcall(function() u.widget:RemoveFromParent() end)
    local ok, err = pcall(giveMouseBack, pc, u)
    if not ok then Window.log("could not give the mouse back: " .. tostring(err)) end
    Window.log("settings window closed, mouse cursor " .. (pc.bShowMouseCursor and "still showing" or "hidden"))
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
        if ROWS[n] then Settings.toggle(ROWS[n].key) elseif n == Window.KEY_COUNT then Settings.nextZoom() end
    end
    for _, b in ipairs(ui.boxes) do
        local now = b.cb:IsChecked()
        if now ~= b.shown then
            b.shown = now
            if not ui.clicked then ui.clicked = true; Window.log("mouse click received") end
            b.click()
        end
    end
    -- Show the result of clicks and keys. A click on the current zoom checks it again.
    for _, b in ipairs(ui.boxes) do
        local wanted = b.wanted()
        if b.shown ~= wanted then b.shown = wanted; b.cb:SetIsChecked(wanted) end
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
            close(pc)
        elseif ui then
            local ok, err = pcall(applyInput)
            if not ok then
                Window.log("settings window failed: " .. tostring(err))
                close(pc)
            end
        elseif toggle and playing then
            local ok, err = pcall(open, pc, world)
            if not ok then
                Window.log("could not open the settings window: " .. tostring(err))
                if ui then close(pc) end
            end
        end
    end
    pressedNumbers = {}
end

return Window

-- HOST and JOIN in the middle of the main menu, under the logo. The game's own list of buttons is left as it is.
-- Hosting then opens the game's own Load or New Game screen, so saves and character creation work as usual.
local LocalPlayer = require("localplayer")
local Net = require("net")
local Gate = require("gate")
local Coop = require("coop")

local Menu = {}

local MENU = "MenuWidget_C"
local VISIBLE, COLLAPSED, HIDDEN, PASS_THROUGH = 0, 1, 2, 4
local FILL, CENTER = 0, 2   -- the same numbers for left-right and up-down
local BLACK, WHITE = {R = 0.0, G = 0.0, B = 0.0, A = 1.0}, {R = 1.0, G = 1.0, B = 1.0, A = 1.0}
local WIDTH, BUTTON_HEIGHT, FIELD_HEIGHT, SHOW_WIDTH = 460, 64, 48, 110   -- sizes in the menu's own units
local GAP, PADDING, TEXT_SIZE = 12, 24, 24
local NEEDED_HEIGHT = 520   -- the tallest page, so it always fits on the screen

local ui = nil             -- everything we added to the current menu
local page = "main"        -- "main", "host", "join" or "wait"
local pending = nil        -- "Load" or "NewGame", opened once hosting works
local brokenMenu = nil
local pressed = nil
local handlersLogged = false

local function out(text)
    print("[SDMenu] " .. text .. "\n")
end

local lastError = {}
local function guarded(name, body)
    local ok, err = pcall(body)
    local message = not ok and tostring(err) or nil
    if message and message ~= lastError[name] then out(name .. " FAILED: " .. message) end
    lastError[name] = message
    return ok
end

local function class(name)
    return StaticFindObject("/Script/UMG." .. name)
end

local function findMenu()
    for _, widget in ipairs(Coop.topWidgets()) do
        if widget:GetClass():GetFName():ToString() == MENU then return widget end
    end
    return nil
end

-- Finds one of the menu's own widgets by its name in the layout.
local function findWidget(widget, name, depth)
    if not widget or not widget:IsValid() or depth > 12 then return nil end
    if widget:GetFName():ToString() == name then return widget end
    if widget:IsA(class("PanelWidget")) then
        for index = 0, widget:GetChildrenCount() - 1 do
            local found = findWidget(widget:GetChildAt(index), name, depth + 1)
            if found then return found end
        end
    end
    return nil
end

-- ---- Copying the look of the game's own buttons ----
-- Values are copied one by one, because copying a whole style at once could share memory with the original.
local function copyColor(to, from)
    to.R, to.G, to.B, to.A = from.R, from.G, from.B, from.A
end

local function copyBrush(to, from)
    if from.ResourceObject:IsValid() then to.ResourceObject = from.ResourceObject end
    to.DrawAs = from.DrawAs
    to.ImageSize.X, to.ImageSize.Y = from.ImageSize.X, from.ImageSize.Y
    to.Margin.Left, to.Margin.Top, to.Margin.Right, to.Margin.Bottom =
        from.Margin.Left, from.Margin.Top, from.Margin.Right, from.Margin.Bottom
    copyColor(to.TintColor.SpecifiedColor, from.TintColor.SpecifiedColor)
    local a, b = to.OutlineSettings, from.OutlineSettings
    a.CornerRadii.X, a.CornerRadii.Y, a.CornerRadii.Z, a.CornerRadii.W =
        b.CornerRadii.X, b.CornerRadii.Y, b.CornerRadii.Z, b.CornerRadii.W
    copyColor(a.Color.SpecifiedColor, b.Color.SpecifiedColor)
    a.Width, a.RoundingType = b.Width, b.RoundingType
end

local function copyFont(to, from)
    if from.Font.FontObject:IsValid() then to.Font.FontObject = from.Font.FontObject end
    to.Font.TypefaceFontName = from.Font.TypefaceFontName
    to.Font.Size = from.Font.Size
    copyColor(to.ColorAndOpacity.SpecifiedColor, from.ColorAndOpacity.SpecifiedColor)
end

local function newWidget(name)
    return StaticConstructObject(class(name), ui.menu.WidgetTree)
end

local function newText(text, size)
    local widget = newWidget("TextBlock")
    guarded("copy font", function()
        copyFont(widget, ui.sampleText)
        widget.Font.Size = size or TEXT_SIZE
    end)
    widget:SetText(FText(text))
    return widget
end

-- A button never gets smaller than this, and grows if its text needs more room.
local function sized(widget, width, height)
    local box = newWidget("SizeBox")
    box:SetMinDesiredWidth(width)
    box:SetMinDesiredHeight(height)
    local slot = box:SetContent(widget)
    slot:SetHorizontalAlignment(FILL)
    slot:SetVerticalAlignment(FILL)
    return box
end

local function newButton(text, size)
    local button, label = newWidget("Button"), newText(text, size)
    guarded("copy button style", function()
        for _, state in ipairs({"Normal", "Hovered", "Pressed", "Disabled"}) do
            copyBrush(button.WidgetStyle[state], ui.sample.WidgetStyle[state])
        end
        copyColor(button.BackgroundColor, ui.sample.BackgroundColor)
        copyColor(button.ColorAndOpacity, ui.sample.ColorAndOpacity)
    end)
    local slot = button:SetContent(label)
    slot:SetPadding({Left = 16, Top = 8, Right = 16, Bottom = 8})
    slot:SetHorizontalAlignment(CENTER)
    slot:SetVerticalAlignment(CENTER)
    return button, label
end

-- ---- Rows ----
-- pages: which pages show this row.
local function addItem(name, widget, pages, extra)
    local slot = ui.box:AddChildToVerticalBox(widget)
    slot:SetPadding({Left = 0, Top = GAP / 2, Right = 0, Bottom = GAP / 2})
    slot:SetHorizontalAlignment(extra and extra.centered and CENTER or FILL)
    local item = extra or {}
    item.widget, item.pages = widget, pages
    ui.items[name] = item
end

local function addPageButton(name, text, pages, click)
    local button, label = newButton(text)
    addItem(name, sized(button, WIDTH, BUTTON_HEIGHT), pages, {label = label, click = click, button = button})
end

-- Black text on a white box, also while typing.
local function fieldColors(field)
    local style = field.WidgetStyle
    for _, name in ipairs({"ForegroundColor", "FocusedForegroundColor", "ReadOnlyForegroundColor"}) do
        copyColor(style[name].SpecifiedColor, BLACK)
        style[name].ColorUseRule = 0
    end
    copyColor(style.TextStyle.ColorAndOpacity.SpecifiedColor, BLACK)
    style.TextStyle.ColorAndOpacity.ColorUseRule = 0
    copyColor(style.BackgroundColor.SpecifiedColor, WHITE)
    style.BackgroundColor.ColorUseRule = 0
end

local function addField(name, title, pages, value, hidden)
    addItem(name .. "Title", newText(title, 18), pages)
    local field = newWidget("EditableTextBox")
    guarded("field size", function() field.WidgetStyle.TextStyle.Font.Size = 20 end)
    guarded("field colors", function() fieldColors(field) end)
    field:SetText(FText(value))
    guarded("field text color", function() field:SetForegroundColor(BLACK) end)
    if not hidden then
        addItem(name, sized(field, WIDTH, FIELD_HEIGHT), pages, {field = field})
        return
    end
    field:SetIsPassword(true)
    local row, item = newWidget("HorizontalBox"), {field = field, hidden = true}
    local slot = row:AddChildToHorizontalBox(sized(field, WIDTH - SHOW_WIDTH - 8, FIELD_HEIGHT))
    slot:SetSize({Value = 1.0, SizeRule = 1})
    slot:SetPadding({Left = 0, Top = 0, Right = 8, Bottom = 0})
    local button, label = newButton("SHOW", 18)
    row:AddChildToHorizontalBox(sized(button, SHOW_WIDTH, FIELD_HEIGHT))
    item.button, item.label = button, label
    item.click = function()
        item.hidden = not item.hidden
        field:SetIsPassword(item.hidden)
        label:SetText(FText(item.hidden and "SHOW" or "HIDE"))
    end
    addItem(name, row, pages, item)
end

local function fieldText(name)
    return ui.items[name].field:GetText():ToString()
end

local function show(newPage)
    page = newPage
    for _, item in pairs(ui.items) do
        item.widget:SetVisibility(item.pages[page] and VISIBLE or COLLAPSED)
    end
end

local function setStatus(text)
    if ui.status ~= text then
        ui.status = text
        ui.items.status.label:SetText(FText(text))
    end
end

-- ---- What the buttons do ----
local function startHosting(screen)
    Gate.hostPassword = fieldText("hostPassword")
    pending = screen
    if Net.status() ~= "hosting" then Net.host() end
    show("wait")
end

local function connect()
    Gate.joinPassword = fieldText("joinPassword")
    Net.join(fieldText("address"))
end

-- Finds the menu's own click function for a button and runs it, exactly as if it had been clicked.
local function openGameScreen(name)
    local found = nil
    guarded("read button", function()
        local button = findWidget(ui.menu.WidgetTree.RootWidget, name, 0)
        for _, binding in ipairs(button.OnClicked:GetBindings() or {}) do
            local bound = binding.FunctionName
            if type(bound) ~= "string" then bound = bound:ToString() end
            out("the " .. name .. " button runs " .. bound)
            if bound:find("^BndEvt__") then found = bound end
        end
    end)
    ui.menu:GetClass():ForEachFunction(function(func)
        local text = func:GetFName():ToString()
        if text:find("OnButtonClickedEvent", 1, true) then
            if not handlersLogged then out("  menu click function " .. text) end
            if not found and text:match("_" .. name .. "_K2Node_ComponentBoundEvent_%d+_OnButtonClickedEvent") then found = text end
        end
    end)
    handlersLogged = true
    show("main")
    if found then
        out("*** HOSTING IS ON, opening " .. name .. " ***")
        ui.menu[found](ui.menu)
    else
        ui.hint = name == "Load" and "CO-OP IS ON. NOW CLICK LOAD" or "CO-OP IS ON. NOW CLICK NEW GAME"
        out("*** HOSTING IS ON, but no click function was found for " .. name .. ". Click it yourself ***")
    end
end

-- ---- Building ----
-- Where the logo ends and where its middle is, in the menu's own units. Read from the logo itself, and logged.
local function placeUnderLogo(root)
    local world, library = LocalPlayer.world(), StaticFindObject("/Script/UMG.Default__WidgetLayoutLibrary")
    local screen, scale = library:GetViewportSize(world), library:GetViewportScale(world)
    local width, height = screen.X / scale, screen.Y / scale
    local x, bottom = width / 2, height * 0.35
    guarded("find the logo", function()
        local logo = findWidget(root, "GameTitle", 0)
        if not logo then error("GameTitle was not found") end
        local slot = logo.Slot
        local anchors, offsets, alignment = slot:GetAnchors(), slot:GetOffsets(), slot:GetAlignment()
        local logoWidth, logoHeight = offsets.Right, offsets.Bottom
        if slot:GetAutoSize() then
            root:ForceLayoutPrepass()
            local size = logo:GetDesiredSize()
            logoWidth, logoHeight = size.X, size.Y
        end
        local left, top = anchors.Minimum.X * width + offsets.Left, anchors.Minimum.Y * height + offsets.Top
        if anchors.Minimum.X == anchors.Maximum.X then
            x = left + logoWidth * (0.5 - alignment.X)
        else
            x = (left + anchors.Maximum.X * width - offsets.Right) / 2
        end
        if anchors.Minimum.Y == anchors.Maximum.Y then
            bottom = top + logoHeight * (1 - alignment.Y)
        else
            bottom = anchors.Maximum.Y * height - offsets.Bottom
        end
        out(string.format("logo: middle at %.0f, ends at %.0f, screen %.0f x %.0f", x, bottom, width, height))
    end)
    -- Kept on the screen, whatever the logo's size.
    local half = WIDTH / 2 + PADDING
    x = math.max(half, math.min(width - half, x))
    bottom = math.max(height * 0.15, math.min(height - NEEDED_HEIGHT, bottom + 20))
    return x, bottom, width
end

local function build(menu)
    local root = menu.WidgetTree.RootWidget
    local load, loadText = findWidget(root, "Load", 0), findWidget(root, "LoadText", 0)
    if not load or not loadText then error("the menu's Load button was not found") end
    if not root:IsA(class("CanvasPanel")) then error("the menu is not laid out as expected") end
    ui = {menu = menu, name = menu:GetFullName(), sample = load, sampleText = loadText, items = {}}
    ui.list = load:GetParent():GetParent()   -- the game's own page with its list of buttons
    ui.roadmap = findWidget(root, "RoadmapImg", 0)
    ui.pages = ui.list:GetParent()           -- holds that page, the Load screen, the settings and so on
    ui.box = newWidget("VerticalBox")
    ui.panel = newWidget("Border")
    ui.panel:SetBrushColor({R = 0.0, G = 0.0, B = 0.0, A = 0.6})
    ui.panel:SetPadding({Left = PADDING, Top = PADDING / 2, Right = PADDING, Bottom = PADDING / 2})
    ui.panel:SetContent(ui.box)

    addItem("title", newText("CO-OP", 28), {main = true, host = true, join = true, wait = true}, {centered = true})
    addPageButton("toHost", "HOST A GAME", {main = true}, function() show("host") end)
    addPageButton("toJoin", "JOIN A GAME", {main = true}, function() show("join") end)
    addField("hostPassword", "PASSWORD (OPTIONAL)", {host = true}, Gate.hostPassword, true)
    addPageButton("hostLoad", "EXISTING SAVE", {host = true}, function() startHosting("Load") end)
    addPageButton("hostNew", "NEW GAME", {host = true}, function() startHosting("NewGame") end)
    addField("address", "HOST'S ADDRESS", {join = true}, Net.savedAddress())
    addField("joinPassword", "PASSWORD (IF THERE IS ONE)", {join = true}, Gate.joinPassword, true)
    addPageButton("connect", "CONNECT", {join = true}, connect)
    local status = newText("", 18)
    addItem("status", status, {main = true, host = true, join = true, wait = true}, {centered = true, label = status})
    addPageButton("back", "BACK", {host = true, join = true}, function()
        Net.problem = nil
        show("main")
    end)

    local x, y, width = placeUnderLogo(root)
    local slot = root:AddChildToCanvas(ui.panel)
    slot:SetAnchors({Minimum = {X = x / width, Y = 0.0}, Maximum = {X = x / width, Y = 0.0}})
    slot:SetAlignment({X = 0.5, Y = 0.0})
    slot:SetPosition({X = 0.0, Y = y})
    slot:SetAutoSize(true)
    slot:SetZOrder(50)
    show(page)
    out("*** CO-OP MENU ADDED ***")
end

-- The Load screen, the settings and the other pages of the menu cover the middle, so the panel steps aside for them.
local function isShown(widget)
    local state = widget:GetVisibility()
    return state ~= COLLAPSED and state ~= HIDDEN
end

local function followMenuPages()
    local free = isShown(ui.list)
    for index = 0, ui.pages:GetChildrenCount() - 1 do
        local other = ui.pages:GetChildAt(index)
        if other:GetAddress() ~= ui.list:GetAddress() and isShown(other) then free = false end
    end
    if ui.roadmap and isShown(ui.roadmap) then free = false end
    if ui.free ~= free then
        ui.free = free
        ui.panel:SetVisibility(free and PASS_THROUGH or COLLAPSED)
    end
end

local function updateStatus()
    local state = Net.status()
    if state == "hosting" and not pending and (page == "host" or page == "main") then
        setStatus(ui.hint or "CO-OP IS ON")
    elseif page == "wait" then
        setStatus("STARTING CO-OP...")
    elseif state == "joining" then
        setStatus(Net.isConnectedToHost() and "CONNECTED, WAITING FOR YOUR CHARACTER..." or "CONNECTING...")
    else
        setStatus(Net.problem or "")
    end
    ui.items.connect.button:SetIsEnabled(state ~= "joining")
end

-- Once a second: adds our part when the main menu appears and keeps it up to date.
function Menu.tick()
    guarded("co-op menu", function()
        if not LocalPlayer.world():IsValid() or LocalPlayer.pawn():IsValid() then return end
        local menu = findMenu()
        if not menu then return end
        local name = menu:GetFullName()
        if name == brokenMenu then return end
        if not ui or ui.name ~= name or not ui.box or not ui.box:IsValid() then
            brokenMenu = name
            pressed = nil
            build(menu)
            brokenMenu = nil
            return
        end
        local state = Net.status()
        if pending and state == "hosting" then
            local screen = pending
            pending = nil
            openGameScreen(screen)
        elseif pending and state ~= "hostWait" then
            pending = nil
            show("host")
        end
        updateStatus()
    end)
end

local function clickables()
    if not ui.free then return {} end
    local list = {}
    for _, item in pairs(ui.items) do
        if item.click and item.pages[page] then list[#list + 1] = item end
    end
    return list
end

-- Every frame: a click is a press that is let go while the mouse is still over the button.
LoopInGameThreadWithDelay(1, function()
    guarded("menu click", function()
        if not ui or brokenMenu or not ui.box:IsValid() or LocalPlayer.pawn():IsValid() then
            pressed = nil
            return
        end
        followMenuPages()
        if pressed then
            if pressed.button:IsPressed() then return end
            local item = pressed
            pressed = nil
            if item.button:IsHovered() then
                out("clicked " .. item.label:GetText():ToString())
                item.click()
                updateStatus()
            end
            return
        end
        for _, item in ipairs(clickables()) do
            if item.button:IsPressed() then
                pressed = item
                return
            end
        end
    end)
end)

return Menu

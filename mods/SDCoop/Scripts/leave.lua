-- Leaving. The joiner's copy must not save while connected, and the game's own "main menu" button may do that. So in the joiner's pause
-- menu that button is replaced by LEAVE CO-OP, which only closes the connection.
-- On the host this looks for player bodies that belong to nobody, in case a save kept the joiner's.
local Wire = require("wire")
local LocalPlayer = require("localplayer")
local Creatures = require("creatures")
local Net = require("net")
local out, guarded = Wire.logger("SDLeave")

local Leave = {}
local PAUSE, CHARACTER = "PauseScreen_C", "BP_PlayerCharacter_C"
local COLLAPSED = 1
local CENTER = 2
local added, addedTo, wasPressed = nil, nil, false
local ticks, ownerless = 0, {}

local function widgetClass(name) return StaticFindObject("/Script/UMG." .. name) end

local function addButton(screen)
    local original = screen.MainMenu
    if not original:IsValid() then return end
    local parent = original:GetParent()
    if not parent:IsValid() then error("the pause menu is not laid out as expected") end
    local button = StaticConstructObject(widgetClass("Button"), screen.WidgetTree)
    local label = StaticConstructObject(widgetClass("TextBlock"), screen.WidgetTree)
    label.Font.Size = 24
    label:SetText(FText("LEAVE CO-OP"))
    local color = button.WidgetStyle.Normal.TintColor.SpecifiedColor
    color.R, color.G, color.B, color.A = 0.02, 0.02, 0.02, 0.9
    local slot = button:SetContent(label)
    slot:SetPadding({Left = 16, Top = 10, Right = 16, Bottom = 10})
    slot:SetHorizontalAlignment(CENTER)
    slot:SetVerticalAlignment(CENTER)
    local box = StaticConstructObject(widgetClass("SizeBox"), screen.WidgetTree)
    box:SetMinDesiredWidth(260)
    box:SetMinDesiredHeight(56)
    box:SetContent(button)
    parent:AddChild(box)
    original:SetVisibility(COLLAPSED)
    added, addedTo = button, screen:GetFullName()
    out("the pause menu now has LEAVE CO-OP instead of the game's main menu button")
end

LoopInGameThreadWithDelay(30, function()
    if not added then return end
    guarded("leave button", function()
        if not added:IsValid() then
            added = nil
            return
        end
        if added:IsPressed() then
            wasPressed = true
        elseif wasPressed then
            wasPressed = false
            if added:IsHovered() and Net.isConnectedToHost() then
                added = nil
                Net.leave("YOU LEFT THE GAME")
            end
        end
    end)
end)

-- Only reported, never removed: a body here could also be a dead character with items.
local function findOwnerless()
    for _, body in ipairs(Creatures.all(CHARACTER)) do
        local name = body:GetFullName()
        if not body.Controller:IsValid() and not body["PlayerDead?"] and body:GetLocalRole() == 3 then
            ownerless[name] = (ownerless[name] or 0) + 1
            if ownerless[name] == 3 then
                local at = body:K2_GetActorLocation()
                out(string.format("*** A PLAYER BODY BELONGS TO NOBODY *** X=%.0f Y=%.0f Z=%.0f %s", at.X, at.Y, at.Z, body:GetFName():ToString()))
            end
        end
    end
end

function Leave.tick()
    ticks = ticks + 1
    if Net.isClientCopy() then
        if not Net.isConnectedToHost() then
            added, addedTo, wasPressed = nil, nil, false
            return
        end
        guarded("pause menu", function()
            for _, screen in ipairs(FindAllOf(PAUSE) or {}) do
                if screen:IsValid() and not screen:GetFullName():find("Default__", 1, true) and screen:IsInViewport()
                    and screen:GetFullName() ~= addedTo then addButton(screen) end
            end
        end)
    elseif Net.status() == "hosting" and ticks % 10 == 0 and LocalPlayer.pawn():IsValid() then
        guarded("ownerless bodies", findOwnerless)
    end
end

return Leave

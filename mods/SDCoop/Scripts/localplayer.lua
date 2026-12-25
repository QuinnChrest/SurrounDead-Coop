-- Finds the player sitting at THIS computer.
-- UEHelpers.GetPlayer can return the other person once two players are connected.
local UEHelpers = require("UEHelpers")

local LocalPlayer = {}
local CHARACTER = "BP_PlayerCharacter_C"
local people = {}   -- the last character of each controller

function LocalPlayer.controller()
    for _, controller in ipairs(FindAllOf("PlayerController") or {}) do
        if controller:IsValid() and controller:IsLocalPlayerController() then return controller end
    end
    return CreateInvalidObject()
end

-- The character a controller plays. While they drive, the game gives them the vehicle instead, but this still returns the person.
function LocalPlayer.characterOf(controller)
    local pawn, name = controller.Pawn, controller:GetFullName()
    if not pawn:IsValid() then return pawn end
    if pawn:GetClass():GetFName():ToString() == CHARACTER then
        people[name] = pawn
        return pawn
    end
    local person = people[name]
    if person and person:IsValid() and not person:IsActorBeingDestroyed() then return person end
    return pawn
end

function LocalPlayer.pawn()
    local controller = LocalPlayer.controller()
    if controller:IsValid() then return LocalPlayer.characterOf(controller) end
    return CreateInvalidObject()
end

function LocalPlayer.world()
    local controller = LocalPlayer.controller()
    if controller:IsValid() then return controller:GetWorld() end
    local instance = UEHelpers.GetGameInstance()
    if instance:IsValid() then return instance:GetWorld() end
    return CreateInvalidObject()
end

return LocalPlayer

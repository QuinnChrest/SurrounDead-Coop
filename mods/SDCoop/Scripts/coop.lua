-- Milestone 4: gives the joiner a character and reports what each copy sees.
-- The game's own spawn functions always act on the first player (the host), so they are not used.
local UEHelpers = require("UEHelpers")
local LocalPlayer = require("localplayer")
local Net = require("net")
local Gate = require("gate")

local Coop = {}

local CHARACTER = "BP_PlayerCharacter_C"
local ROLES = {[0] = "none", [1] = "sent from host", [2] = "mine", [3] = "in charge"}
local COLLAPSED = 1
local WATCH_TICKS = 5

local tried = {}
local hadCharacter = {} -- joiners who already played here, by controller
local waitingFor, waitedTicks = nil, 0
local AUTO_TICKS, AGAIN_TICKS = 10, 3
local watch = nil
local MENU = "MenuWidget_C"
local screenDone = false
local logWidgetsIn = nil

local function out(text)
    print("[SDPlay] " .. text .. "\n")
end

local lastError = {}
local function guarded(name, body)
    local ok, err = pcall(body)
    local message = not ok and tostring(err) or nil
    if message and message ~= lastError[name] then out(name .. " FAILED: " .. message) end
    lastError[name] = message
end

local function nameOf(object)
    return object:IsValid() and object:GetFName():ToString() or "none"
end

-- Both logs share the PC's clock, so positions can be compared by time.
local function logCharacters()
    for _, character in ipairs(FindAllOf(CHARACTER) or {}) do
        if character:IsValid() then
            local pos = character:K2_GetActorLocation()
            local rot = character:K2_GetActorRotation()
            local speed = character:GetVelocity()
            local role = character:GetLocalRole()
            out(string.format("char %s role=%s(%s) remote=%s controller=%s X=%.0f Y=%.0f Z=%.0f yaw=%.0f speed=%.0f",
                nameOf(character), tostring(role), ROLES[role] or "?", tostring(character:GetRemoteRole()),
                nameOf(character.Controller), pos.X, pos.Y, pos.Z, rot.Yaw,
                math.sqrt(speed.X ^ 2 + speed.Y ^ 2)))
        end
    end
end

-- Screens drawn directly on the display, such as the main menu.
function Coop.topWidgets()
    local library = StaticFindObject("/Script/UMG.Default__WidgetBlueprintLibrary")
    local class = StaticFindObject("/Script/UMG.UserWidget")
    local found, widgets = {}, {}
    library:GetAllWidgetsOfClass(LocalPlayer.world(), found, class, true)
    for _, item in ipairs(found) do
        local widget = item
        if item:type() == "RemoteUnrealParam" then widget = item:get() end
        if widget:IsValid() then widgets[#widgets + 1] = widget end
    end
    return widgets
end

local function logWidgets(title)
    out(title)
    for _, widget in ipairs(Coop.topWidgets()) do
        out("  screen " .. widget:GetFullName() .. " visibility=" .. tostring(widget:GetVisibility()))
    end
end

-- True once the joiner has a character and its screen is ready.
function Coop.joinerReady()
    return screenDone
end

-- On the joiner: hides the leftover menu once the host has given it a character.
local function updateJoinerScreen()
    if not Net.isConnectedToHost() then screenDone = false end
    if not Net.isConnectedToHost() then return end
    local controller = LocalPlayer.controller()
    if not controller:IsValid() then return end
    local pawn = controller.AcknowledgedPawn
    if not pawn:IsValid() then
        screenDone = false
        return
    end
    if screenDone then return end

    screenDone = true
    logWidgetsIn = 3
    out("*** THIS COPY NOW HAS ITS OWN CHARACTER: " .. nameOf(pawn) .. " ***")
    out("camera is on: " .. nameOf(controller:GetViewTarget()))
    guarded("hide menu", function()
        for _, widget in ipairs(Coop.topWidgets()) do
            if nameOf(widget:GetClass()) == MENU then
                widget:SetVisibility(COLLAPSED)
                out("hid the leftover main menu")
            end
        end
    end)
    guarded("game input", function()
        StaticFindObject("/Script/UMG.Default__WidgetBlueprintLibrary"):SetInputMode_GameOnly(controller, true)
        controller.bShowMouseCursor = false
    end)
end

local function logScreenLater()
    if not logWidgetsIn then return end
    logWidgetsIn = logWidgetsIn - 1
    if logWidgetsIn > 0 then return end
    logWidgetsIn = nil
    out("camera is on: " .. nameOf(LocalPlayer.controller():GetViewTarget()))
    logWidgets("screens after getting a character:")
end

-- On the host: makes sure the host still controls their own character.
local function checkHostKept(stage)
    local now = LocalPlayer.pawn()
    if now:IsValid() and now:GetFullName() == watch.hostName then return true end
    out("*** PROBLEM " .. stage .. ": the host lost their character, now " .. nameOf(now) .. ", giving it back ***")
    if watch.hostPawn:IsValid() and not watch.hostPawn["PlayerDead?"] then watch.hostController:Possess(watch.hostPawn) end
    return false
end

-- After a player leaves, the game keeps their controller for about 25 seconds. Only one with a live connection is really here.
local function isConnected(controller)
    local world = LocalPlayer.world()
    if not world:IsValid() or not world.NetDriver:IsValid() then return false end
    local connections = world.NetDriver.ClientConnections
    for i = 1, #connections do
        local connection = connections[i]
        if connection:IsValid() and connection.PlayerController:IsValid()
            and connection.PlayerController:GetAddress() == controller:GetAddress() then return true end
    end
    return false
end

local function watchSpawn()
    if not watch then return end
    watch.ticks = watch.ticks + 1
    if not checkHostKept("after " .. watch.ticks .. " s") then watch.failed = true end
    if watch.ticks < WATCH_TICKS then return end
    local pawn = watch.joiner:IsValid() and watch.joiner.Pawn or nil
    if watch.failed then
        out("*** JOINER CHARACTER TEST FAILED: it disturbed the host ***")
    elseif pawn and pawn:IsValid() and pawn:GetFullName() == watch.joinerPawnName then
        out("*** JOINER HAS A CHARACTER and the host kept theirs ***")
    else
        out("*** JOINER CHARACTER TEST FAILED: the joiner did not keep the character ***")
        -- They left while it was being made. Without this the body would stay behind with nobody in it.
        if watch.body:IsValid() and not watch.body:IsActorBeingDestroyed() and not watch.body.Controller:IsValid()
            and not (watch.joiner:IsValid() and isConnected(watch.joiner)) then
            watch.body:K2_DestroyActor()
            out("removed the body of a player who left")
        end
    end
    watch = nil
end

-- Joined players who have no character yet.
local function joinersWaiting()
    local waiting = {}
    for _, controller in ipairs(FindAllOf("PlayerController") or {}) do
        if controller:IsValid() and not controller:IsLocalPlayerController() and not controller.Pawn:IsValid()
            and isConnected(controller) and Gate.allowed(controller) then
            waiting[#waiting + 1] = controller
        end
    end
    return waiting
end

-- On the host: creates a character beside the host and hands it to the joiner.
function Coop.spawnJoiner()
    if Net.isClientCopy() then
        out("this is the joiner copy, use the host window for CTRL+F8")
        return
    end
    if not Net.savesAreSeparate() then
        out("*** STOPPED: this copy is using your real saves, start it with Start-NoSteam.cmd ***")
        return
    end
    local hostController, hostPawn = LocalPlayer.controller(), LocalPlayer.pawn()
    if not hostPawn:IsValid() or nameOf(hostPawn:GetClass()) ~= CHARACTER then
        out("load a world first")
        return
    end
    local waiting = joinersWaiting()
    if #waiting ~= 1 then
        out("need exactly 1 joiner without a character, found " .. #waiting)
        return
    end
    local autoPossess = hostPawn.AutoPossessPlayer
    out("AutoPossessPlayer: " .. tostring(autoPossess))
    if autoPossess ~= 0 then
        out("*** STOPPED: a new character would take over the host's controls ***")
        return
    end

    local joinerName = waiting[1]:GetFullName()
    if tried[joinerName] then
        out("already gave this player a character once, restart both copies to try again")
        return
    end
    tried[joinerName] = true
    local pos, rot = hostPawn:K2_GetActorLocation(), hostPawn:K2_GetActorRotation()
    local angle = math.rad(rot.Yaw + 90)
    local target = {X = pos.X + 200 * math.cos(angle), Y = pos.Y + 200 * math.sin(angle), Z = pos.Z + 50}
    watch = {ticks = 0, hostController = hostController, hostPawn = hostPawn,
        hostName = hostPawn:GetFullName(), joiner = waiting[1]}
    out(string.format("creating a character at X=%.0f Y=%.0f Z=%.0f", target.X, target.Y, target.Z))
    local pawn = LocalPlayer.world():SpawnActor(hostPawn:GetClass(), target, {Pitch = 0, Yaw = rot.Yaw, Roll = 0})
    if not pawn or not pawn:IsValid() then
        watch = nil
        out("*** JOINER CHARACTER TEST FAILED: the game did not create it ***")
        return
    end
    watch.joinerPawnName, watch.body = pawn:GetFullName(), pawn
    -- Otherwise the host also sends the body position back to the joiner, slightly out of date (jitter fix).
    guarded("jitter fix", function()
        local capsule = pawn.CapsuleComponent
        local before = tostring(capsule.bReplicates)
        capsule:SetIsReplicated(false)
        out("body sends its own position: before=" .. before .. " now=" .. tostring(capsule.bReplicates))
    end)
    local real = pawn:K2_GetActorLocation()
    out(string.format("created %s at X=%.0f Y=%.0f Z=%.0f", nameOf(pawn), real.X, real.Y, real.Z))
    if not checkHostKept("after creating") then watch.failed = true end
    watch.joiner:Possess(pawn)
    out("handed to " .. nameOf(watch.joiner) .. ", which now has " .. nameOf(watch.joiner.Pawn))
    if not checkHostKept("after handing over") then watch.failed = true end
end

-- When the host respawns, the game removes every player character, the joiner's too. So a joiner who had one may get another.
local function noteCharacters()
    if Net.isClientCopy() then return end
    for _, controller in ipairs(FindAllOf("PlayerController") or {}) do
        if controller:IsValid() and not controller:IsLocalPlayerController() and controller.Pawn:IsValid()
            and nameOf(controller.Pawn:GetClass()) == CHARACTER then
            local name = controller:GetFullName()
            tried[name], hadCharacter[name] = nil, true
        end
    end
end

-- On the host: gives a new player a character about 10 seconds after they connect, and a replacement after 3.
local function autoSpawn()
    noteCharacters()
    if Net.isClientCopy() or watch or not Net.savesAreSeparate() then return end
    local hostPawn = LocalPlayer.pawn()
    local waiting = joinersWaiting()
    if #waiting ~= 1 or not hostPawn:IsValid() or nameOf(hostPawn:GetClass()) ~= CHARACTER
        or hostPawn["PlayerDead?"] then
        waitingFor = nil
        return
    end
    local name = waiting[1]:GetFullName()
    if tried[name] then return end
    if name ~= waitingFor then
        waitingFor, waitedTicks = name, 0
        out(hadCharacter[name] and "*** THE JOINER LOST THEIR CHARACTER, making a new one next to the host ***"
            or "a player joined, creating their character in " .. AUTO_TICKS .. " seconds")
    end
    waitedTicks = waitedTicks + 1
    if waitedTicks >= (hadCharacter[name] and AGAIN_TICKS or AUTO_TICKS) then Coop.spawnJoiner() end
end

-- The joiner must not save while connected: a quick save (F5) there crashes the game.
-- The game's own AllowSaving? switch did not stop it, so quick save loses its key and the pause menu loses its save buttons.
-- This only changes the running joiner copy. Its quick-save key works again after a restart.
local IMC, QUICK_SAVE = "/Game/Input/IMC_General.IMC_General", "/Game/Input/Other/IA_QuickSave.IA_QuickSave"
local quickSaveOff = false

local function countKeys(context, action)
    local count = -1 -- stays -1 if the list cannot be read, so a failed check never skips the fix
    guarded("read keys", function()
        local found = 0
        for index = 1, #context.Mappings do
            local mapped = context.Mappings[index].Action
            if mapped:IsValid() and mapped:GetAddress() == action:GetAddress() then found = found + 1 end
        end
        count = found
    end)
    return count
end

local function blockJoinerSaves()
    if not Net.isClientCopy() or not Net.isConnectedToHost() then return end
    if not quickSaveOff then
        local context, action = StaticFindObject(IMC), StaticFindObject(QUICK_SAVE)
        if context:IsValid() and action:IsValid() then
            local before = countKeys(context, action)
            context:UnmapAllKeysFromAction(action)
            StaticFindObject("/Script/EnhancedInput.Default__EnhancedInputLibrary"):RequestRebuildControlMappingsUsingContext(context, true)
            local after = countKeys(context, action)
            quickSaveOff = after <= 0
            out(string.format("*** QUICK SAVE %s: keys before=%d now=%d ***", after == 0 and "KEY IS OFF" or (after > 0 and "KEY IS STILL ON" or "KEY REMOVED, NOT CHECKED"), before, after))
        end
    end
    for _, screen in ipairs(FindAllOf("PauseScreen_C") or {}) do
        if screen:IsValid() then
            for _, name in ipairs({"QuickSave", "Save"}) do
                local button = screen[name]
                if button:IsValid() and button:GetVisibility() ~= COLLAPSED then
                    button:SetVisibility(COLLAPSED)
                    out("hid the pause menu's " .. name .. " button")
                end
            end
        end
    end
end

function Coop.tick()
    guarded("block joiner saves", blockJoinerSaves)
    guarded("automatic character", autoSpawn)
    guarded("spawn check", watchSpawn)
    guarded("joiner screen", updateJoinerScreen)
    guarded("screen list", logScreenLater)
    local world = LocalPlayer.world()
    if world:IsValid() and world.NetDriver:IsValid() then guarded("characters", logCharacters) end
end

return Coop

-- Milestone 4: shows each player's own look in both copies. The host keeps the joiner's character.
-- The game's look functions read the save of the copy they run in, so everyone could end up looking like the local save.
-- Instead, each look is read from the visible body parts, sent over, and applied to the right character.
-- A joiner the host does not know gets the game's barber screen, on their own character, and the host saves the result.
-- The game's own save files are never written by this file.
local UEHelpers = require("UEHelpers")
local LocalPlayer = require("localplayer")
local Net = require("net")
local Coop = require("coop")
local Gate = require("gate")

local Look = {}

local CHARACTER = "BP_PlayerCharacter_C"
local ID_FILE = "SDCoopPlayerId.txt"
local HOST, JOINER = "H", "J"
-- true = the character has nothing here when the part is empty. For body parts, empty may only mean "covered by clothes".
local PARTS = {
    {"HairMesh", true}, {"BeardMesh", true}, {"EyebrowsMesh", true}, {"Mouth", true},
    {"Accessory1", true}, {"Accessory2", true}, {"Accessory3", true},
    {"Head"}, {"Torso"}, {"Arms"}, {"Biceps"}, {"Hands"}, {"Legs"}, {"LowerThighs"}, {"LowerLegs"}, {"Feet"},
}
-- The host's clothes, sent to the joiner. The joiner's own clothes are put on by the game itself.
local CLOTHES = {{"Clothing_Torso", true}, {"Clothing_Legs", true}, {"Clothing_Feet", true}, {"Clothing_Gloves", true}, {"Clothing_Armor", true}}
local WORN = "C"
local clothesCandidate = nil

local KNOWN = {}
for _, part in ipairs(CLOTHES) do KNOWN[part[1]] = true end
for _, part in ipairs(PARTS) do KNOWN[part[1]] = true end

-- Messages: SDHELLO <player id>, SDNEW, SDLOOK <H or J> <checksum> <number> <count> <text>, SDOK <H or J> <checksum>.
local PIECE = 90
local PIECES_PER_TICK = 10
local RESEND_TICKS = 10
local TO_HOST = "/Script/Engine.PlayerController:ServerExecRPC"
local TO_JOINER = "/Script/Engine.PlayerController:ClientMessage"

local looks = {}          -- the host's (H) and the joiner's (J) look, as text
local candidate = nil     -- a new look must be seen twice in a row before it counts
local receiving, sending, acked, acksToSend = {}, {}, {}, {}
local hooked = false
local playerId = nil      -- on the joiner: their own id. On the host: the id of the joiner
local isNew = false       -- the host has no character for this joiner
local creator = nil       -- the open creation screen
local helloWait = 0
local hiddenByUs = {}
local lastReport = {}
local failedAssets = {}

local function out(text)
    print("[SDLook] " .. text .. "\n")
end

local lastError = {}
local function guarded(name, body)
    local ok, err = pcall(body)
    local message = not ok and tostring(err) or nil
    if message and message ~= lastError[name] then out(name .. " FAILED: " .. message) end
    lastError[name] = message
end

local function report(key, text)
    if lastReport[key] ~= text then
        lastReport[key] = text
        out(text)
    end
end

local function checksum(text)
    local sum = 7
    for i = 1, #text do sum = (sum * 31 + text:byte(i)) % 2147483647 end
    return string.format("%x", sum)
end

-- The game file behind an object, or "" for none. Materials made while playing are replaced by the file they come from.
local function pathOf(object)
    local dynamic = false
    for _ = 1, 5 do
        if not object or not object:IsValid() then return "", dynamic end
        if object:GetClass():GetFName():ToString() ~= "MaterialInstanceDynamic" then break end
        dynamic = true
        object = object.Parent
    end
    return object:GetFullName():match("^%S+ (.*)$") or "", dynamic
end

local function isStatic(component)
    return component:GetClass():GetFName():ToString() == "StaticMeshComponent"
end

local function meshOf(component)
    if isStatic(component) then return component.StaticMesh end
    return component:GetSkeletalMeshAsset()
end

-- One line per body part: name;mesh;material;material...
local function readPart(pawn, name)
    local component = pawn[name]
    if not component or not component:IsValid() then return nil end
    local mesh = pathOf(meshOf(component))
    local fields, dynamics = {name, mesh}, 0
    if mesh ~= "" then
        for index = 0, component:GetNumMaterials() - 1 do
            local path, dynamic = pathOf(component:GetMaterial(index))
            fields[#fields + 1] = path
            if dynamic then dynamics = dynamics + 1 end
        end
    end
    return table.concat(fields, ";"), dynamics, component:IsVisible()
end

local function readLook(pawn, parts)
    local lines = {}
    for _, part in ipairs(parts or PARTS) do
        local line = readPart(pawn, part[1])
        if line then lines[#lines + 1] = line end
    end
    return table.concat(lines, "~")
end

local function logLook(title, pawn)
    out(title)
    for _, part in ipairs(PARTS) do
        local line, dynamics, visible = readPart(pawn, part[1])
        out(string.format("  %s visible=%s changedWhilePlaying=%s", line or part[1] .. " MISSING", tostring(visible), tostring(dynamics)))
    end
end

local function parse(text)
    local look = {}
    for line in (text .. "~"):gmatch("([^~]*)~") do
        local fields = {}
        for field in (line .. ";"):gmatch("([^;]*);") do fields[#fields + 1] = field end
        local name = table.remove(fields, 1)
        if KNOWN[name] then
            local valid = true
            for _, path in ipairs(fields) do
                if path ~= "" and not path:match("^/Game/") and not path:match("^/Engine/") then valid = false end
            end
            if valid then look[name] = fields else out("ignored an unexpected file for " .. name) end
        end
    end
    return look
end

local function asset(path)
    local object = StaticFindObject(path)
    if not object:IsValid() and not failedAssets[path] then
        LoadAsset(path)
        object = StaticFindObject(path)
        if not object:IsValid() then
            failedAssets[path] = true
            out("could not load " .. path)
        end
    end
    return object:IsValid() and object or nil
end

local function isWearing(pawn)
    for _, part in ipairs(CLOTHES) do
        local component = pawn[part[1]]
        if component and component:IsValid() and component:IsVisible() and pathOf(meshOf(component)) ~= "" then return true end
    end
    return false
end

-- What this part should look like. A part covered by clothes was sent empty, so it gets the right sex and skin instead.
local function wantedFor(pawn, part, look)
    local name, canBeEmpty = part[1], part[2]
    local wanted = look[name]
    if not wanted then return nil end
    if canBeEmpty or (wanted[1] or "") ~= "" then return wanted, false end
    local current = pathOf(meshOf(pawn[name]))
    local head = look.Head
    if current == "" or not head then return nil, true end
    local sex = (head[1] or ""):match("/BodyParts/(%a+)/")
    if sex and name ~= "Hands" then
        current = string.format("/Game/PlayerModel/BodyParts/%s/SK_Chr_%s_%s.SK_Chr_%s_%s", sex, sex, name, sex, name)
    end
    return {current, head[2]}, true
end

-- Returns how many things had to be changed on this body part.
-- Hair and such may be hidden with everything on it. A body part is hidden alone, because the clothes hang on it.
local function applyPart(pawn, part, wanted)
    local component = pawn[part[1]]
    local key = component:GetFullName()
    local mesh = wanted[1] or ""
    if mesh == "" then
        if not component:IsVisible() or pathOf(meshOf(component)) == "" then return 0 end
        component:SetVisibility(false, part[2] == true)
        hiddenByUs[key] = true
        return 1
    end
    local changes = 0
    if hiddenByUs[key] then
        component:SetVisibility(true, part[2] == true)
        hiddenByUs[key] = nil
        changes = changes + 1
    end
    if pathOf(meshOf(component)) ~= mesh then
        local object = asset(mesh)
        if not object then return changes end
        if isStatic(component) then component:SetStaticMesh(object) else component:SetSkeletalMeshAsset(object) end
        changes = changes + 1
    end
    for index = 0, component:GetNumMaterials() - 1 do
        local path = wanted[index + 2]
        if path and path ~= "" and pathOf(component:GetMaterial(index)) ~= path then
            local object = asset(path)
            if object then
                component:SetMaterial(index, object)
                changes = changes + 1
            end
        end
    end
    return changes
end

local function matches(pawn, part, wanted)
    local component = pawn[part[1]]
    local mesh = pathOf(meshOf(component))
    if (wanted[1] or "") == "" then return mesh == "" or not component:IsVisible() end
    if mesh ~= wanted[1] then return false end
    for index = 0, component:GetNumMaterials() - 1 do
        local path = wanted[index + 2]
        if path and path ~= "" and pathOf(component:GetMaterial(index)) ~= path then return false end
    end
    return true
end

local applied = {}
local function applyLook(who, pawn, text, parts, clothed)
    if not text or not pawn or not pawn:IsValid() then return end
    local key = pawn:GetFullName() .. checksum(text)
    local state = applied[key]
    if not state then
        state = {times = 0, look = parse(text)}
        applied[key] = state
        logLook(who .. " before our change:", pawn)
    end
    local changes, good, filled, skipped, wrong = 0, 0, 0, 0, {}
    local wearing = not parts and (clothed or isWearing(pawn))
    for _, part in ipairs(parts or PARTS) do
        local wanted, covered = wantedFor(pawn, part, state.look)
        if wearing and not part[2] then
            if clothed then
                -- The host sent an empty part because clothes cover it, and those clothes are shown here too.
                wanted, covered = state.look[part[1]], false
            elseif pathOf(meshOf(pawn[part[1]])) == "" then
                wanted = nil
            end
        end
        if not wanted then
            skipped = skipped + 1
        else
            changes = changes + applyPart(pawn, part, wanted)
            if not matches(pawn, part, wanted) then
                wrong[#wrong + 1] = part[1]
            elseif covered then
                filled = filled + 1
            else
                good = good + 1
            end
        end
    end
    if changes > 0 then
        state.times = state.times + 1
        if state.times == 1 then logLook(who .. " after our change:", pawn) end
    end
    report(who, string.format("*** LOOK %s: %d parts match, %d filled in because clothes covered them, %d left alone, %d wrong%s, applied %d time(s) ***",
        who, good, filled, skipped, #wrong, #wrong > 0 and " (" .. table.concat(wrong, " ") .. ")" or "", state.times))
end

local function isCharacter(pawn)
    return pawn and pawn:IsValid() and pawn:GetClass():GetFName():ToString() == CHARACTER
end

-- The other player's character, and the connection used to talk to them.
local function otherPlayer()
    if Net.isClientCopy() then
        local own = LocalPlayer.pawn()
        for _, character in ipairs(FindAllOf(CHARACTER) or {}) do
            -- Role 1 is "sent from the host". It skips the unused local character the joiner's copy also has.
            if character:IsValid() and character:GetLocalRole() == 1
                and (not own:IsValid() or character:GetAddress() ~= own:GetAddress()) then
                return character, LocalPlayer.controller()
            end
        end
        return nil, LocalPlayer.controller()
    end
    for _, controller in ipairs(FindAllOf("PlayerController") or {}) do
        if controller:IsValid() and not controller:IsLocalPlayerController() and isCharacter(controller.Pawn) then
            return controller.Pawn, controller
        end
    end
    return nil, nil
end

local function readFile(name)
    local file = io.open(Net.savedDir() .. name, "r")
    if not file then return nil end
    local text = file:read("a")
    file:close()
    return text ~= "" and text or nil
end

local function writeFile(name, text)
    local file = assert(io.open(Net.savedDir() .. name, "w"))
    file:write(text)
    file:close()
end

local function characterFile()
    return "SDCoopChar_" .. playerId .. ".txt"
end

-- Accepts a look only when two readings in a row are the same, because the game changes a character in steps.
local function settled(pawn)
    local text = readLook(pawn)
    if text == candidate then
        candidate = nil
        return text
    end
    candidate = text
    return nil
end

-- A random id, kept in the joiner's own folder, so the host can recognise them next time.
local function ownId()
    if playerId then return playerId end
    local saved = readFile(ID_FILE)
    playerId = saved and saved:match("^%x+$")
    if not playerId then
        playerId = string.format("%08x%08x", math.random(0, 0xffffffff), math.random(0, 0xffffffff))
        writeFile(ID_FILE, playerId)
    end
    return playerId
end

-- ---- Creation screen (joiner only) ----
local BARBER = "/Game/UI/Widgets/Player/CharacterBarberMenu.CharacterBarberMenu"
local BARBER_CLASS = "CharacterBarberMenu_C"
local DROPDOWNS = {"DropDownSex", "DropDownSkinColor_2", "DropDownHairType", "DropDownHairColor", "DropDownBeard",
    "DropDownBeardColor", "DropDownEyebrows", "DropDownMouth", "DropDownAccessory1", "DropDownAccessory2", "DropDownAccessory3"}
local exitHooked = false

local function widgetLibrary()
    return StaticFindObject("/Script/UMG.Default__WidgetBlueprintLibrary")
end

local function creatorOnScreen()
    for _, widget in ipairs(Coop.topWidgets()) do
        if widget:GetClass():GetFName():ToString() == BARBER_CLASS then return true end
    end
    return false
end

-- A camera in front of the joiner's own character, placed so they stand right of the screen's panel.
-- The host's character is hidden in this copy meanwhile, so it cannot be mistaken for the one being edited.
local CAMERA_DISTANCE, CAMERA_SHIFT, CAMERA_FOV = 320, 111, 60
local camera, hiddenHost = nil, nil

local function updateCamera()
    local controller, pawn = LocalPlayer.controller(), LocalPlayer.pawn()
    local pos, facing = pawn:K2_GetActorLocation(), pawn:K2_GetActorRotation().Yaw
    local yaw = math.rad(facing + 180)
    local forwardX, forwardY = math.cos(yaw), math.sin(yaw)
    -- Back away from the character, then to the camera's left, which puts the character on the right.
    local place = {
        X = pos.X - forwardX * CAMERA_DISTANCE + forwardY * CAMERA_SHIFT,
        Y = pos.Y - forwardY * CAMERA_DISTANCE - forwardX * CAMERA_SHIFT,
        Z = pos.Z,
    }
    local turn = {Pitch = 0, Yaw = facing + 180, Roll = 0}
    if not camera or not camera:IsValid() then
        camera = LocalPlayer.world():SpawnActor(StaticFindObject("/Script/Engine.CameraActor"), place, turn)
        if not camera or not camera:IsValid() then error("no camera was made") end
        camera.CameraComponent:SetFieldOfView(CAMERA_FOV)
        camera.CameraComponent:SetConstraintAspectRatio(false)
        out("camera placed in front of " .. pawn:GetFName():ToString())
    else
        camera:K2_SetActorLocationAndRotation(place, turn, false, {}, true)
    end
    if controller:GetViewTarget():GetAddress() ~= camera:GetAddress() then
        controller:SetViewTargetWithBlend(camera, 0.0, 0, 0.0, false)
    end
    local host = otherPlayer()
    if host and not hiddenHost then
        host:SetActorHiddenInGame(true)
        hiddenHost = host
    end
end

local function removeCamera()
    if hiddenHost and hiddenHost:IsValid() then hiddenHost:SetActorHiddenInGame(false) end
    hiddenHost = nil
    LocalPlayer.controller():SetViewTargetWithBlend(LocalPlayer.pawn(), 0.0, 0, 0.0, false)
    if camera and camera:IsValid() then camera:K2_DestroyActor() end
    camera = nil
    out("camera is back on " .. LocalPlayer.controller():GetViewTarget():GetFName():ToString())
end

local function openCreator()
    local controller, pawn = LocalPlayer.controller(), LocalPlayer.pawn()
    creator = {failed = true}
    local class = StaticFindObject(BARBER .. "_C")
    if not class:IsValid() then
        LoadAsset(BARBER)
        class = StaticFindObject(BARBER .. "_C")
    end
    if not class:IsValid() then error("the creation screen could not be loaded") end
    out("this copy has a player save in memory: " .. tostring(FindFirstOf("Save_Player_C"):IsValid()))
    logLook("before creating:", pawn)
    local widget = widgetLibrary():Create(LocalPlayer.world(), class, controller)
    if not widget:IsValid() then error("the creation screen was not made") end
    creator = {widget = widget, ticks = 0, exitTicks = 0}
    widget.Chr = pawn
    widget.Controller = controller
    widget:AddToViewport(100)
    for _, name in ipairs(DROPDOWNS) do
        guarded("dropdown " .. name, function()
            local box = widget[name]
            out(string.format("  %s visibility=%s options=%d chosen=%s", name, tostring(box:GetVisibility()),
                box:GetOptionCount(), box:GetSelectedOption():ToString()))
        end)
    end
    if widget.DropDownSex:GetVisibility() ~= 0 then widget.DropDownSex:SetVisibility(0) end
    if not exitHooked then
        exitHooked = true
        guarded("watch exit", function()
            RegisterHook(BARBER .. "_C:Exit", function() if creator then creator.exit = true end end)
        end)
        guarded("watch exit button", function()
            RegisterHook(BARBER .. "_C:BndEvt__BackButton_K2Node_ComponentBoundEvent_13_OnButtonClickedEvent__DelegateSignature",
                function() if creator then creator.exit = true end end)
        end)
    end
    widgetLibrary():SetInputMode_UIOnlyEx(controller, widget, 0, true)
    controller.bShowMouseCursor = true
    guarded("creation camera", updateCamera)
    out("*** CREATE YOUR CHARACTER, then use the screen's own exit button. F6 also closes it ***")
end

local function closeCreator()
    if creator.widget and creator.widget:IsValid() and creatorOnScreen() then creator.widget:RemoveFromParent() end
    local controller = LocalPlayer.controller()
    widgetLibrary():SetInputMode_GameOnly(controller, true)
    controller.bShowMouseCursor = false
    guarded("camera back", removeCamera)
    creator = {finishing = true}
    candidate = nil
    out("creation screen closed, reading the new character")
end

local function runCreator()
    if not creator then
        if isNew and not looks[JOINER] and Coop.joinerReady() and isCharacter(LocalPlayer.pawn()) then openCreator() end
        return
    end
    if creator.widget then
        creator.ticks = creator.ticks + 1
        guarded("creation camera", updateCamera)
        if creator.exit then creator.exitTicks = creator.exitTicks + 1 end
        if creator.ticks > 1 and (creator.exitTicks >= 2 or not creatorOnScreen()) then closeCreator() end
    elseif creator.finishing then
        local text = settled(LocalPlayer.pawn())
        if text then
            looks[JOINER], creator, isNew = text, nil, false
            logLook("the new character " .. checksum(text) .. ":", LocalPlayer.pawn())
        end
    end
end

-- F6 in the joiner copy: closes the creation screen, or opens it again to change the character.
function Look.creatorKey()
    if not Net.isClientCopy() or not Net.isConnectedToHost() or not isCharacter(LocalPlayer.pawn()) then return end
    if creator and creator.widget then
        closeCreator()
    elseif not creator or creator.failed then
        openCreator()
    end
end

-- ---- Messages ----
local function receiveHello(id)
    if #id ~= 16 or id == playerId then return end
    playerId = id
    looks[JOINER] = readFile(characterFile())
    isNew = looks[JOINER] == nil
    out("joiner " .. id .. (isNew and " is new, asking them to create a character" or " has a saved character here"))
end

local function receive(text)
    if not Net.isClientCopy() then
        local id = text:match("^SDHELLO (%x+)$")
        if id then
            receiveHello(id)
            return
        end
    elseif text == "SDNEW" then
        if not looks[JOINER] and not isNew then
            isNew = true
            out("the host has no character for this player")
        end
        return
    end
    local ackOwner, ack = text:match("^SDOK ([HJC]) (%x+)$")
    if ack then
        if acked[ackOwner] ~= ack then out("the other copy has look " .. ackOwner .. " " .. ack) end
        acked[ackOwner] = ack
        return
    end
    local owner, id, number, count, data = text:match("^SDLOOK ([HJC]) (%x+) (%d+) (%d+) (.*)$")
    if not owner then return end
    -- Only the host may send the host's look, and the host needs to know who the joiner is.
    if not Net.isClientCopy() and (owner ~= JOINER or not playerId) then return end
    number, count = tonumber(number), tonumber(count)
    if count < 1 or count > 200 or number < 1 or number > count then return end
    local got = receiving[owner]
    if not got or got.id ~= id then
        got = {id = id, pieces = {}}
        receiving[owner] = got
    end
    got.pieces[number] = data
    for i = 1, count do if not got.pieces[i] then return end end
    receiving[owner] = nil
    local whole = table.concat(got.pieces, "", 1, count):gsub("%%20", " ")
    if checksum(whole) ~= id then
        out("a look arrived damaged, waiting for it again")
        return
    end
    if not Net.isClientCopy() then
        writeFile(characterFile(), whole)
        isNew = false
        out("*** CHARACTER SAVED ON THE HOST " .. id .. " in " .. characterFile() .. " ***")
    elseif owner == JOINER and looks[JOINER] ~= whole then
        out("*** THE HOST SENT YOUR SAVED CHARACTER " .. id .. " ***")
    end
    looks[owner], acked[owner] = whole, id
    acksToSend[owner] = id
end

-- Host messages arrive one way and joiner messages the other. The game also reports our own outgoing ones, so skip those.
-- The host only listens to a joiner who gave the password. An early SDHELLO is repeated by the joiner, so nothing is lost.
local function listen()
    hooked = true
    for path, forJoiner in pairs({[TO_JOINER] = true, [TO_HOST] = false}) do
        RegisterHook(path, function(context, message)
            guarded("receive", function()
                if Net.isClientCopy() ~= forJoiner then return end
                if not forJoiner and not Gate.allowed(context:get()) then return end
                receive(message:get():ToString())
            end)
        end)
    end
    out("listening for the other player")
end

local function sendText(controller, text)
    if Net.isClientCopy() then
        controller:ServerExecRPC(text)
    else
        controller:ClientMessage(text, UEHelpers.FindFName("None"), 0.0)
    end
end

local function sendLook(controller, owner)
    local text = looks[owner]
    if not text or acked[owner] == checksum(text) then return end
    local job = sending[owner]
    if not job or job.text ~= text then
        local encoded = text:gsub(" ", "%%20")
        job = {text = text, encoded = encoded, id = checksum(text), count = math.ceil(#encoded / PIECE), nextPiece = 1, wait = 0}
        sending[owner] = job
        out(string.format("sending look %s %s in %d pieces", owner, job.id, job.count))
    end
    if job.nextPiece > job.count then
        job.wait = job.wait + 1
        if job.wait >= RESEND_TICKS then job.nextPiece, job.wait = 1, 0 end
        return
    end
    for _ = 1, PIECES_PER_TICK do
        local i = job.nextPiece
        if i > job.count then return end
        sendText(controller, string.format("SDLOOK %s %s %d %d %s", owner, job.id, i, job.count,
            job.encoded:sub((i - 1) * PIECE + 1, i * PIECE)))
        job.nextPiece = i + 1
    end
end

local function exchange(pawn, controller)
    for owner, id in pairs(acksToSend) do sendText(controller, "SDOK " .. owner .. " " .. id) end
    acksToSend = {}
    if Net.isClientCopy() then
        -- Repeated, because the host may not be listening yet and forgets the id if the character is recreated.
        helloWait = (helloWait + 1) % 3
        if helloWait == 1 then sendText(controller, "SDHELLO " .. ownId()) end
        runCreator()
        sendLook(controller, JOINER)
        applyLook("of the host's clothes", pawn, looks[WORN], CLOTHES)
        applyLook("of the host", pawn, looks[HOST], nil, looks[WORN] ~= nil and looks[WORN]:find(";/Game/", 1, true) ~= nil)
        if not creator and isCharacter(LocalPlayer.pawn()) then
            applyLook("of this player", LocalPlayer.pawn(), looks[JOINER])
        end
    else
        if isCharacter(LocalPlayer.pawn()) then
            local text = settled(LocalPlayer.pawn())
            if text and text ~= looks[HOST] then
                looks[HOST] = text
                logLook("host's look " .. checksum(text) .. ":", LocalPlayer.pawn())
            end
        end
        if isCharacter(LocalPlayer.pawn()) then
            local worn = readLook(LocalPlayer.pawn(), CLOTHES)
            if worn == clothesCandidate then looks[WORN] = worn end
            clothesCandidate = worn
        end
        if isNew then sendText(controller, "SDNEW") end
        sendLook(controller, HOST)
        sendLook(controller, WORN)
        sendLook(controller, JOINER)
        applyLook("of the joiner", pawn, looks[JOINER])
    end
end

local function reset()
    looks, receiving, sending, acked, acksToSend = {}, {}, {}, {}, {}
    candidate, clothesCandidate, playerId, isNew, creator = nil, nil, nil, false, nil
    camera, hiddenHost = nil, nil
end

-- On the host: which joiner is playing.
function Look.playerId()
    return playerId
end

function Look.tick()
    guarded("exchange", function()
        if Net.isClientCopy() and not Net.isConnectedToHost() then return reset() end
        local pawn, controller = otherPlayer()
        if not Net.isClientCopy() and not pawn then return reset() end
        if not hooked then listen() end
        if pawn and controller:IsValid() then exchange(pawn, controller) end
    end)
end

return Look

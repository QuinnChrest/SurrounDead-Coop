-- Milestone 4: measures jitter in the joiner's character, frame by frame.
-- mode=1 means the jitter fix is on, which it always is now. ratio should be close to 1: distance moved compared with speed.
local UEHelpers = require("UEHelpers")
local LocalPlayer = require("localplayer")
local Net = require("net")

local Jitter = {}

local MARKED = {
    ["/Script/Engine.Actor:OnRep_ReplicatedMovement"] = "R",
    ["/Script/Engine.Actor:K2_SetActorLocation"] = "L",
    ["/Script/Engine.Actor:K2_SetActorLocationAndRotation"] = "B",
    ["/Script/Engine.Actor:K2_SetActorRotation"] = "A",
    ["/Script/Engine.Actor:K2_TeleportTo"] = "T",
    ["/Script/Engine.Character:ClientMoveResponsePacked"] = "M",
    ["/Script/Engine.Character:ClientAdjustPosition"] = "C",
    ["/Script/Engine.Character:OnRep_ReplicatedBasedMovement"] = "G",
    ["/Script/Engine.Character:OnRep_RootMotion"] = "O",
    ["/Script/Engine.Actor:K2_SetActorTransform"] = "X",
    ["/Script/Engine.Actor:K2_AddActorWorldOffset"] = "W",
    ["/Script/Engine.Actor:K2_AddActorLocalOffset"] = "Y",
    ["/Script/Engine.SceneComponent:OnRep_Transform"] = "E",
}
local MAX_TRACES = 4

local target, targetName = nil, nil
local previous = nil
local lastFrame = nil
local stats = nil
local calls = {}
local hooked = false
local mode = 1
local frameMarks = ""
local slipMarks = {}
local traces = {}
local lastError = nil

local function out(text)
    print("[SDJit] " .. text .. "\n")
end

local function guarded(name, body)
    local ok, err = pcall(body)
    if not ok and tostring(err) ~= lastError then
        lastError = tostring(err)
        out(name .. " FAILED: " .. lastError)
    end
end

local function angleDiff(a, b)
    return (a - b + 540) % 360 - 180
end

local function newStats()
    return {frames = 0, moving = 0, time = 0, path = 0, expectedPath = 0, camShifts = 0, maxCam = 0, back = 0, jumps = 0, maxOff = 0, stuck = 0,
        flips = 0, maxYaw = 0, meshShifts = 0, maxMesh = 0, rows = {}}
end

-- The joiner's character: our own in the joiner copy, the other player's in the host copy.
local function findTarget()
    if Net.isClientCopy() then
        if not Net.isConnectedToHost() then return nil end
        local pawn = LocalPlayer.pawn()
        return pawn:IsValid() and pawn or nil
    end
    for _, controller in ipairs(FindAllOf("PlayerController") or {}) do
        if controller:IsValid() and not controller:IsLocalPlayerController() and controller.Pawn:IsValid() then
            return controller.Pawn
        end
    end
    return nil
end

local function logSettings(pawn)
    local move = pawn.CharacterMovement
    out(string.format("settings: ignoreErrors=%s acceptClient=%s smoothing=%s turnToMovement=%s turnToController=%s pawnUsesControllerYaw=%s maxWalk=%.0f",
        tostring(move.bIgnoreClientMovementErrorChecksAndCorrection), tostring(move.bServerAcceptClientAuthoritativePosition),
        tostring(move.NetworkSmoothingMode), tostring(move.bOrientRotationToMovement),
        tostring(move.bUseControllerDesiredRotation), tostring(pawn.bUseControllerRotationYaw), move.MaxWalkSpeed))
    out(string.format("copying position=%s updates per second=%.0f, minimum %.0f", tostring(pawn.bReplicateMovement),
        pawn.NetUpdateFrequency, pawn.MinNetUpdateFrequency))
    local driver = LocalPlayer.world().NetDriver
    if driver:IsValid() then
        out(string.format("network: serverTick=%s maxTick=%s maxClientRate=%s", tostring(driver.NetServerMaxTickRate),
            tostring(driver.MaxNetTickRate), tostring(driver.MaxClientRate)))
    end
end

-- The real current values, so a setting that did not change cannot be mistaken for "no effect".
local function readBack()
    return "bodySendsPosition=" .. tostring(target.CapsuleComponent.bReplicates)
end

-- Marks every engine call that could move the joiner's character, so a slip can be matched to its cause.
local function hookCalls()
    hooked = true
    for path, letter in pairs(MARKED) do
        calls[letter] = 0
        guarded("watch " .. path, function()
            RegisterHook(path, function(context)
                local object = context:get()
                if not target then return end
                local wanted = letter == "E" and target.CapsuleComponent or target
                if object:GetAddress() == wanted:GetAddress() then
                    calls[letter] = calls[letter] + 1
                    frameMarks = frameMarks .. letter
                end
            end)
        end)
    end
end

local function sample()
    if not target or not target:IsValid() then return end
    local frame = UEHelpers.GetKismetSystemLibrary():GetFrameCount()
    if frame == lastFrame then return end
    lastFrame = frame
    local marks = frameMarks
    frameMarks = ""

    local dt = UEHelpers.GetGameplayStatics():GetWorldDeltaSeconds(LocalPlayer.world())
    local pos, rot, vel = target:K2_GetActorLocation(), target:K2_GetActorRotation(), target:GetVelocity()
    local mesh = target.Mesh:K2_GetComponentLocation()
    local now = {x = pos.X, y = pos.Y, yaw = rot.Yaw, mx = mesh.X - pos.X, my = mesh.Y - pos.Y, turn = 0}
    if Net.isClientCopy() then
        local cam = LocalPlayer.controller().PlayerCameraManager:GetCameraLocation()
        now.cam = math.sqrt((cam.X - pos.X) ^ 2 + (cam.Y - pos.Y) ^ 2)
    end
    local speed = math.sqrt(vel.X ^ 2 + vel.Y ^ 2)
    local last = previous
    previous = now
    if not last then return end

    local s = stats
    s.frames = s.frames + 1
    s.time = s.time + dt
    now.turn = angleDiff(now.yaw, last.yaw)
    if last.turn * now.turn < 0 and math.abs(last.turn) > 0.5 and math.abs(now.turn) > 0.5 then s.flips = s.flips + 1 end
    s.maxYaw = math.max(s.maxYaw, math.abs(now.turn))
    -- The body mesh is expected to stay at a fixed offset, apart from turning.
    local shift = math.abs(math.sqrt(now.mx ^ 2 + now.my ^ 2) - math.sqrt(last.mx ^ 2 + last.my ^ 2))
    if shift > 1 then s.meshShifts = s.meshShifts + 1 end
    s.maxMesh = math.max(s.maxMesh, shift)

    -- How far the camera is from the body. Shaking here is visible even if the body moves well.
    if now.cam and last.cam then
        local camShift = math.abs(now.cam - last.cam)
        if camShift > 1 then s.camShifts = s.camShifts + 1 end
        s.maxCam = math.max(s.maxCam, camShift)
    end

    local along = 0
    if speed > 50 then
        s.moving = s.moving + 1
        local dx, dy = now.x - last.x, now.y - last.y
        along = (dx * vel.X + dy * vel.Y) / speed
        local expected = speed * dt
        s.path = s.path + along
        s.expectedPath = s.expectedPath + expected
        local off = math.abs(along - expected)
        if along < -0.5 then s.back = s.back + 1 end
        if math.abs(along) < 0.05 then s.stuck = s.stuck + 1 end
        if off > math.max(3, expected) then s.jumps = s.jumps + 1 end
        local kind = along < expected * 0.5 and "slip" or (along > expected * 1.7 and "ahead" or nil)
        if kind then
            local key = kind .. "[" .. (marks ~= "" and marks or "-") .. "]"
            slipMarks[key] = (slipMarks[key] or 0) + 1
        end
        s.maxOff = math.max(s.maxOff, off)
    end
    s.rows[#s.rows + 1] = string.format("%.0f s%.0f d%.1f y%.1f %s", dt * 1000, speed, along, now.yaw, marks)
end

LoopInGameThreadWithDelay(1, function() guarded("sample", sample) end)

-- Once a second: reports the last second and refreshes the target.
function Jitter.tick()
    guarded("report", function()
        local s = stats
        if s and s.moving > 5 then
            local counts = {}
            for letter, count in pairs(calls) do if count > 0 then counts[#counts + 1] = letter .. "=" .. count end end
            for key, count in pairs(slipMarks) do counts[#counts + 1] = key .. "=" .. count end
            table.sort(counts)
            out(string.format("%s mode=%d fps=%.0f moving=%d back=%d stuck=%d jumps=%d maxOff=%.1f turnFlips=%d maxTurn=%.1f meshShifts=%d maxMesh=%.1f camShifts=%d maxCam=%.1f ratio=%.2f {%s} %s",
                Net.isClientCopy() and "OWN VIEW" or "HOST VIEW", mode, s.time > 0 and s.frames / s.time or 0,
                s.moving, s.back, s.stuck, s.jumps, s.maxOff, s.flips, s.maxYaw, s.meshShifts, s.maxMesh, s.camShifts, s.maxCam,
                s.expectedPath > 0 and s.path / s.expectedPath or 0, readBack(),
                table.concat(counts, " ")))
            local key = tostring(mode)
            if s.moving > 15 and s.back + s.jumps + s.flips + s.meshShifts >= 5 and (traces[key] or 0) < MAX_TRACES then
                traces[key] = (traces[key] or 0) + 1
                out("trace: " .. table.concat(s.rows, " | "))
            end
        end
        stats = newStats()
        for letter in pairs(calls) do calls[letter] = 0 end
        slipMarks = {}
    end)
    guarded("target", function()
        local found = findTarget()
        local name = found and found:GetFullName() or nil
        if name ~= targetName then
            target, targetName, previous = found, name, nil
            if found then
                out("measuring " .. found:GetFName():ToString())
                if not hooked then hookCalls() end
                logSettings(found)
            end
        end
    end)
end

return Jitter

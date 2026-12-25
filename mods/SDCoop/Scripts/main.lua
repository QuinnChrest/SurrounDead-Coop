-- SDCoop. Logs the local player's position once a second (milestone 1).
-- CTRL+F9 writes a snapshot of live objects and a full class dump (milestone 2).
-- CTRL+F10 at the main menu reloads it as a network host (milestone 3).
-- CTRL+F7 at the main menu of the joiner copy connects to the host (milestone 3).
-- The joiner gets a character automatically. CTRL+F8 in the host copy does it by hand (milestone 4).
-- The main menu gets a CO-OP button for both, with a save choice, an address box and an optional password.
-- Each player's look is copied to the other game. New joiners create a character, F6 in the joiner copy closes or reopens that screen.
-- Do not use F5: it is the game's quick save, and saving in the joiner copy crashed the game.
local UEHelpers = require("UEHelpers")
local LocalPlayer = require("localplayer")
local Snapshot = require("snapshot")
local Net = require("net")
local Gate = require("gate")
local Coop = require("coop")
local Jitter = require("jitter")
local Look = require("look")
local Menu = require("menu")

-- What the two copies share. Each part runs on its own, so a problem in one does not stop the others.
local SHARED = {
    {"wire", require("wire")}, {"world", require("world")}, {"zombies", require("zombies")},
    {"combat", require("combat")}, {"doors", require("doors")}, {"items", require("items")},
    {"death", require("death")}, {"stamina", require("stamina")},
    {"personal", require("personal")},
    {"camps", require("camps")}, {"swings", require("swings")},
    {"share", require("share")}, {"sounds", require("sounds")}, {"hud", require("hud")}, {"leave", require("leave")},
}
local sharedErrors = {}

local INTERVAL_MS = 1000
local lastPawnName = nil
local lastStatus = nil

local function log(message)
    print("[SDCoop] " .. message .. "\n")
end

-- Logs a status only when it changes, so the log is not flooded.
local function logStatus(status)
    if status ~= lastStatus then
        lastStatus = status
        log(status)
    end
end

local function logPosition()
    local pawn = LocalPlayer.pawn()
    if not pawn:IsValid() then
        lastPawnName = nil
        logStatus("waiting: no player character yet")
        return
    end

    local pawnName = pawn:GetFullName()
    if pawnName ~= lastPawnName then
        lastPawnName = pawnName
        log("player object: " .. pawnName)
        log("player class: " .. pawn:GetClass():GetFullName())
    end

    local pos = pawn:K2_GetActorLocation()
    local rot = pawn:K2_GetActorRotation()
    logStatus("tracking player")
    local look = LocalPlayer.controller():GetControlRotation()
    log(string.format("pos X=%.1f Y=%.1f Z=%.1f yaw=%.1f look yaw=%.1f pitch=%.1f",
        pos.X, pos.Y, pos.Z, rot.Yaw, look.Yaw, look.Pitch))
end

LoopInGameThreadWithDelay(INTERVAL_MS, function()
    local ok, err = pcall(logPosition)
    if not ok then
        logStatus("ERROR: " .. tostring(err))
    end
    Net.tick()
    local coopOk, coopErr = pcall(Coop.tick)
    Jitter.tick()
    Look.tick()
    Gate.tick()
    Menu.tick()
    for _, part in ipairs(SHARED) do
        local partOk, partErr = pcall(part[2].tick)
        local message = not partOk and tostring(partErr) or nil
        if message and message ~= sharedErrors[part[1]] then log("ERROR in " .. part[1] .. ": " .. message) end
        sharedErrors[part[1]] = message
    end
    if not coopOk then
        logStatus("ERROR in co-op: " .. tostring(coopErr))
    end
end)

local dumpStarted = false

RegisterKeyBind(Key.F9, {ModifierKey.CONTROL}, function()
    ExecuteInGameThread(function()
        if dumpStarted then
            log("dump already ran this session")
            return
        end
        if not LocalPlayer.pawn():IsValid() then
            log("load a world first, then press CTRL+F9")
            return
        end
        dumpStarted = true
        log("snapshot starting")
        local ok, err = pcall(Snapshot.run)
        if not ok then
            log("ERROR in snapshot: " .. tostring(err))
        end
        log("full dump starts in 2 seconds, the game will freeze")
        ExecuteInGameThreadWithDelay(2000, function()
            DumpAllObjects()
            log("DUMP FINISHED")
        end)
    end)
end)

RegisterKeyBind(Key.F10, {ModifierKey.CONTROL}, function()
    ExecuteInGameThread(function()
        local ok, err = pcall(Net.host)
        if not ok then
            log("ERROR in host: " .. tostring(err))
        end
    end)
end)

RegisterKeyBind(Key.F7, {ModifierKey.CONTROL}, function()
    ExecuteInGameThread(function()
        local ok, err = pcall(Net.join)
        if not ok then
            log("ERROR in join: " .. tostring(err))
        end
    end)
end)

RegisterKeyBind(Key.F8, {ModifierKey.CONTROL}, function()
    ExecuteInGameThread(function()
        local ok, err = pcall(Coop.spawnJoiner)
        if not ok then
            log("ERROR in spawn: " .. tostring(err))
        end
    end)
end)

RegisterKeyBind(Key.F6, function()
    ExecuteInGameThread(function()
        local ok, err = pcall(Look.creatorKey)
        if not ok then
            log("ERROR in creation screen: " .. tostring(err))
        end
    end)
end)

log("loaded. Use the co-op button on the main menu, or CTRL+F10 to host and CTRL+F7 to join")

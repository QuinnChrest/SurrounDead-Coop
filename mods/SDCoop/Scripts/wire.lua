-- Short text messages between the two copies, shared by the world, zombie, combat, door and item code.
local UEHelpers = require("UEHelpers")
local LocalPlayer = require("localplayer")
local Net = require("net")
local Gate = require("gate")

local Wire = {}
local CHARACTER = "BP_PlayerCharacter_C"
local handlers = {}
local hooked = false

-- The only messages the host accepts. All others are sent by the host and would act on the host's own player or world.
-- A new message that the joiner sends must be added here. SDHELLO, SDLOOK, SDOK (look.lua) and SDPASS (gate.lua) have their own hooks.
local FROM_JOINER = {SDHIT = true, SDDOOR = true, SDSUBWAY = true, SDSNDA = true, SDSND = true, SDSNDX = true}

-- Each file gets its own log name and its own error reporting, which writes each new problem once.
function Wire.logger(tag)
    local lastError = {}
    local function out(text) print("[" .. tag .. "] " .. text .. "\n") end
    local function guarded(name, body)
        local ok, err = pcall(body)
        local message = not ok and tostring(err) or nil
        if message and message ~= lastError[name] then out(name .. " FAILED: " .. message) end
        lastError[name] = message
        return ok
    end
    return out, guarded
end
local out, guarded = Wire.logger("SDWire")

function Wire.isCharacter(pawn)
    return pawn and pawn:IsValid() and pawn:GetClass():GetFName():ToString() == CHARACTER
end

-- On the host: the joiner's controller and character, once they have one.
function Wire.joiner()
    for _, controller in ipairs(FindAllOf("PlayerController") or {}) do
        if controller:IsValid() and not controller:IsLocalPlayerController() then
            local character = LocalPlayer.characterOf(controller)
            if Wire.isCharacter(character) then return controller, character end
        end
    end
    return nil, nil
end

-- "host" while a joiner is playing, "join" while this copy is playing on a host, otherwise nil.
function Wire.role()
    if Net.isClientCopy() then
        return Net.isConnectedToHost() and Wire.isCharacter(LocalPlayer.pawn()) and "join" or nil
    end
    return Net.status() == "hosting" and Wire.joiner() and "host" or nil
end

-- The other player's character, as this copy sees it.
function Wire.otherPawn()
    if Wire.role() == "host" then
        local _, pawn = Wire.joiner()
        return pawn
    end
    local mine = LocalPlayer.pawn()
    for _, pawn in ipairs(FindAllOf(CHARACTER) or {}) do
        if pawn:IsValid() and pawn:GetLocalRole() == 1 and not (mine:IsValid() and pawn:GetAddress() == mine:GetAddress()) then return pawn end
    end
    return nil
end

-- The game's function also hands back results. How many it expects is found by asking, before anything is run.
function Wire.callWithResults(object, name, ...)
    local arguments = table.pack(...)
    local err = nil
    for extra = 0, 14 do
        local list = {table.unpack(arguments, 1, arguments.n)}
        for i = 1, extra do list[arguments.n + i] = {} end
        local ok, message = pcall(function() object[name](object, table.unpack(list, 1, arguments.n + extra)) end)
        if ok then return end
        err = tostring(message)
        if not err:lower():find("param", 1, true) then break end
    end
    error(name .. ": " .. err)
end

function Wire.on(word, handler)
    handlers[word] = handler
end

function Wire.send(text)
    if Net.isClientCopy() then
        LocalPlayer.controller():ServerExecRPC(text)
    else
        local controller = Wire.joiner()
        if controller then controller:ClientMessage(text, UEHelpers.FindFName("None"), 0.0) end
    end
end

-- Written once for each known message, so nobody can fill the log.
local ignored = {}
local function ignore(word, reason)
    if ignored[word .. reason] then return end
    ignored[word .. reason] = true
    out("ignored " .. word .. " " .. reason)
end

function Wire.tick()
    if hooked then return end
    hooked = true
    for path, forJoiner in pairs({["/Script/Engine.PlayerController:ClientMessage"] = true,
        ["/Script/Engine.PlayerController:ServerExecRPC"] = false}) do
        RegisterHook(path, function(context, message)
            guarded("receive", function()
                if Net.isClientCopy() ~= forJoiner then return end
                local word, rest = message:get():ToString():match("^(SD%u+) ?(.*)$")
                if not word or not handlers[word] then return end
                -- On the host the hook's context is the controller of the player who sent this.
                if not forJoiner and not Gate.allowed(context:get()) then return ignore(word, "from a player who has not given the password") end
                if not forJoiner and not FROM_JOINER[word] then return ignore(word, "from a joiner, only the host sends it") end
                handlers[word](rest)
            end)
        end)
    end
end

return Wire

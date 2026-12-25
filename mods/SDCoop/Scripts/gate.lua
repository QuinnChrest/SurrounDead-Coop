-- Optional password for a hosted game. Until a joiner has answered correctly they get no character, and wire.lua and look.lua
-- ignore their messages.
-- The password itself is never sent, logged or saved. The host sends a random number, and the joiner answers with a
-- checksum of that number and the password. This is a simple lock, not strong security: a stranger can still connect to the game's own
-- network code, which this mod does not control, and nothing here limits how often they may guess.
local UEHelpers = require("UEHelpers")
local LocalPlayer = require("localplayer")
local Net = require("net")

local Gate = {hostPassword = "", joinPassword = ""}

local guests = {}          -- on the host: controller name -> {nonce, ok}
local question = nil       -- on the joiner: the number to answer
local answered = nil
local rejected = false
local hooked = false

local function out(text)
    print("[SDGate] " .. text .. "\n")
end

local lastError = {}
local function guarded(name, body)
    local ok, err = pcall(body)
    local message = not ok and tostring(err) or nil
    if message and message ~= lastError[name] then out(name .. " FAILED: " .. message) end
    lastError[name] = message
end

local function answerFor(nonce, password)
    local text, a, b = nonce .. ":" .. password, 7, 11
    for _ = 1, 50 do
        for i = 1, #text do
            a = (a * 31 + text:byte(i) + b) % 2147483647
            b = (b * 131 + text:byte(i) + a) % 2147483629
        end
    end
    return string.format("%08x%08x", a, b)
end

local function guestOf(controller)
    local name = controller:GetFullName()
    if not guests[name] then
        guests[name] = {nonce = string.format("%08x%08x", math.random(0, 0xffffffff), math.random(0, 0xffffffff)), ok = false}
    end
    return guests[name]
end

-- On the host: may this joiner have a character and send messages?
function Gate.allowed(controller)
    return Gate.hostPassword == "" or guestOf(controller).ok
end

local function listen()
    hooked = true
    RegisterHook("/Script/Engine.PlayerController:ServerExecRPC", function(context, message)
        guarded("answer", function()
            if Net.isClientCopy() then return end
            local answer = message:get():ToString():match("^SDPASS (%x+)$")
            if not answer or Gate.hostPassword == "" then return end
            local guest = guestOf(context:get())
            if guest.ok then return end
            guest.ok = answer == answerFor(guest.nonce, Gate.hostPassword)
            guest.wrong = not guest.ok
            out(guest.ok and "a joiner gave the right password" or "a joiner gave a wrong password")
        end)
    end)
    RegisterHook("/Script/Engine.PlayerController:ClientMessage", function(_, message)
        guarded("question", function()
            if not Net.isClientCopy() then return end
            local text = message:get():ToString()
            question = text:match("^SDASK (%x+)$") or question
            if text == "SDWRONG" then rejected = true end
        end)
    end)
end

local function hostTick()
    if Gate.hostPassword == "" then return end
    for _, controller in ipairs(FindAllOf("PlayerController") or {}) do
        if controller:IsValid() and not controller:IsLocalPlayerController() then
            local guest = guestOf(controller)
            if guest.wrong then
                controller:ClientMessage("SDWRONG", UEHelpers.FindFName("None"), 0.0)
            elseif not guest.ok then
                controller:ClientMessage("SDASK " .. guest.nonce, UEHelpers.FindFName("None"), 0.0)
            end
        end
    end
end

local function joinerTick()
    if not Net.isConnectedToHost() then
        question, answered, rejected = nil, nil, false
        return
    end
    if rejected then
        rejected = false
        Net.leave("WRONG PASSWORD")
    elseif question and question ~= answered then
        LocalPlayer.controller():ServerExecRPC("SDPASS " .. answerFor(question, Gate.joinPassword))
        answered = question
        out("the host asked for a password, answered")
    end
end

function Gate.tick()
    if not hooked then guarded("listen", listen) end
    guarded("password", function()
        if Net.isClientCopy() then joinerTick() elseif Net.status() == "hosting" then hostTick() end
    end)
end

return Gate

-- The host counts the joiner's real stamina. The joiner's own copy stays at full and also writes to the bar, which made it flicker.
-- So the host sends the real number whenever it changes, and the joiner's bar always shows that.
local Wire = require("wire")
local LocalPlayer = require("localplayer")
local out, guarded = Wire.logger("SDStamina")

local Stamina = {}
local UPDATE = "/Game/Inventory/BP_Ingame.BP_Ingame_C:UpdateStamina"
local SAME, SEND_MS = 0.5, 100
local hooked, writing = false, false
local fromHost, lastSent, lastLogged = nil, nil, nil

local function write(widget)
    writing = true
    local ok, err = pcall(function() widget:UpdateStamina(fromHost) end)
    writing = false
    if not ok then error(err) end
end

Wire.on("SDSTAM", function(text)
    guarded("show stamina", function()
        fromHost = tonumber(text)
        if not fromHost then return end
        for _, widget in ipairs(FindAllOf("BP_Ingame_C") or {}) do
            if widget:IsValid() and widget:IsInViewport() then write(widget) end
        end
    end)
end)

-- After going down. Runs in both copies.
function Stamina.refill(pawn)
    guarded("refill", function()
        local component = pawn.StaminaComponent
        out(string.format("stamina refilled, it was %.0f of %.0f", component.CurrentStamina, component.MaxStamina))
        component.CurrentStamina = component.MaxStamina
        lastSent = nil
    end)
end

local function send()
    local _, pawn = Wire.joiner()
    local text = string.format("%.0f", pawn.StaminaComponent.CurrentStamina)
    if text == lastSent then return end
    lastSent = text
    Wire.send("SDSTAM " .. text)
end

function Stamina.tick()
    local role = Wire.role()
    if not role then
        fromHost, lastSent, lastLogged = nil, nil, nil
        return
    end
    guarded("stamina", function()
        if role == "join" and not hooked and StaticFindObject(UPDATE):IsValid() then
            hooked = true
            RegisterHook(UPDATE, function(context, stamina)
                guarded("steady bar", function()
                    if writing or not fromHost or Wire.role() ~= "join" or math.abs(stamina:get() - fromHost) <= SAME then return end
                    write(context:get())
                end)
            end)
        end
        local text = role == "join" and "bar shows " .. tostring(fromHost) or "the joiner's stamina is " .. tostring(lastSent)
        if text ~= lastLogged then out(text) end
        lastLogged = text
    end)
end

LoopInGameThreadWithDelay(SEND_MS, function()
    if Wire.role() == "host" then guarded("send stamina", send) end
end)

return Stamina

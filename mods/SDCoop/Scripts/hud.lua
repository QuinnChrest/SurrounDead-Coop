-- When the joiner gets a new character, the game adds a new HUD but leaves the old one on the screen. This removes the old one.
local Wire = require("wire")
local LocalPlayer = require("localplayer")
local Net = require("net")
local Coop = require("coop")
local out, guarded = Wire.logger("SDHud")

local Hud = {}
local HUD = "BP_Ingame_C"
local character, old, current = nil, {}, {}

function Hud.tick()
    if not Net.isClientCopy() then return end
    if not Net.isConnectedToHost() then
        character, old, current = nil, {}, {}
        return
    end
    local pawn = LocalPlayer.pawn()
    if not Wire.isCharacter(pawn) then return end
    guarded("old HUD", function()
        if pawn:GetFullName() ~= character then
            -- What was on the screen until now belongs to the character that is gone.
            if character then old = current end
            character = pawn:GetFullName()
        end
        local huds, isNew = {}, false
        for _, widget in ipairs(Coop.topWidgets()) do
            if widget:GetClass():GetFName():ToString() == HUD then
                huds[#huds + 1] = widget
                if not old[widget:GetFullName()] then isNew = true end
            end
        end
        current = {}
        for _, widget in ipairs(huds) do
            local name = widget:GetFullName()
            if isNew and old[name] then
                widget:RemoveFromParent()
                out("removed the old HUD, " .. (#huds - 1) .. " left")
            else
                current[name] = true
            end
        end
    end)
end

return Hud

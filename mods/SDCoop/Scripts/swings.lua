-- The game never tells a joiner that a zombie attacks, they only lose health. The host sends each attack animation as it starts.
local Wire = require("wire")
local out, guarded = Wire.logger("SDSwing")

local Swings = {}
local ZOMBIE, FROM_HOST = "BP_MasterZombie_C", 1
local WATCH_MS, RANGE, MATCH_RANGE = 30, 2500, 250
local UPDATES_PER_SECOND = 60
local near, playing, count, faster = {}, {}, 0, {}

local function watch()
    for _, zombie in ipairs(near) do
        if zombie:IsValid() then
            local key, anim = zombie:GetFullName(), zombie.Mesh:GetAnimInstance()
            local montage = anim:IsValid() and anim:GetCurrentActiveMontage()
            if montage and montage:IsValid() then
                local name, position = montage:GetFullName():match("^%S+ (.+)$"), anim:Montage_GetPosition(montage)
                local before = playing[key]
                if name and name:find("^/Game/") and (not before or before.name ~= name or position < before.position) then
                    local at = zombie:K2_GetActorLocation()
                    Wire.send(string.format("SDSWING %.0f %.0f %.0f %.2f %s", at.X, at.Y, at.Z, position, name))
                    count = count + 1
                end
                playing[key] = {name = name, position = position}
            else
                playing[key] = nil
            end
        end
    end
end

Wire.on("SDSWING", function(text)
    guarded("play swing", function()
        local x, y, z, position, path = text:match("^(%-?%d+) (%-?%d+) (%-?%d+) (%d+%.%d+) (/Game/.+)$")
        if not x then return end
        x, y, z = tonumber(x), tonumber(y), tonumber(z)
        local best, bestDistance = nil, MATCH_RANGE
        for _, zombie in ipairs(FindAllOf(ZOMBIE) or {}) do
            if zombie:IsValid() and zombie:GetLocalRole() == FROM_HOST and not zombie["IsDead?"] then
                local at = zombie:K2_GetActorLocation()
                local distance = math.sqrt((at.X - x) ^ 2 + (at.Y - y) ^ 2 + (at.Z - z) ^ 2)
                if distance < bestDistance then best, bestDistance = zombie, distance end
            end
        end
        if not best then return end
        local montage = StaticFindObject(path)
        if not montage:IsValid() then
            LoadAsset(path)
            montage = StaticFindObject(path)
        end
        if not montage:IsValid() then error("cannot load " .. path) end
        best:PlayAnimMontage(montage, 1.0, FName("None"))
        best.Mesh:GetAnimInstance():Montage_SetPosition(montage, tonumber(position))
        count = count + 1
    end)
end)

local ticks = 0
function Swings.tick()
    local role = Wire.role()
    near = {}
    if not role then
        playing, count, ticks, faster = {}, 0, 0, {}
        return
    end
    ticks = ticks + 1
    if ticks % 15 == 0 then out((role == "host" and "sent " or "played ") .. count .. " zombie animations so far") end
    if role ~= "host" then return end
    guarded("find near", function()
        local _, joiner = Wire.joiner()
        local here = joiner:K2_GetActorLocation()
        for _, zombie in ipairs(FindAllOf(ZOMBIE) or {}) do
            if zombie:IsValid() and not zombie["IsDead?"] and not zombie:GetFullName():find("Default__", 1, true) then
                local at = zombie:K2_GetActorLocation()
                if math.abs(at.X - here.X) + math.abs(at.Y - here.Y) < RANGE then
                    near[#near + 1] = zombie
                    -- Their position is sent more often, so they stand where the host has them when they hit.
                    local key = zombie:GetFullName()
                    if not faster[key] then
                        if next(faster) == nil then out("zombie updates per second were " .. tostring(zombie.NetUpdateFrequency)) end
                        faster[key] = true
                        if zombie.NetUpdateFrequency < UPDATES_PER_SECOND then zombie:SetNetUpdateFrequency(UPDATES_PER_SECOND) end
                    end
                end
            end
        end
    end)
end

LoopInGameThreadWithDelay(WATCH_MS, function() if #near > 0 then guarded("watch swings", watch) end end)

return Swings

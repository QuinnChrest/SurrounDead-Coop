-- The joiner's hits count on the host. The joiner's copy may not hurt the host's zombies itself, so it reports each hit
-- and the host applies the damage to the same zombie. Zombies hitting the joiner already happens on the host.
local Wire = require("wire")
local LocalPlayer = require("localplayer")
local out, guarded = Wire.logger("SDCombat")

local Combat = {}
local Creatures = require("creatures")
local STATICS = "/Script/Engine.GameplayStatics"
local DAMAGE = {
    H = "/Game/Blueprints/Other/Damage/Damage_Headshot.Damage_Headshot_C",
    B = "/Game/Blueprints/Other/Damage/Damage_Body.Damage_Body_C",
    S = "/Game/Blueprints/Other/Damage/SD_DamageType.SD_DamageType_C",
}
local FROM_HOST = 1
local MATCH_DISTANCE = 300   -- the zombie may have moved a little on the way
local MAX_DAMAGE = 2000
local hooked, applying = false, false
local lastSent, lastNative = {}, {}
local lastHealth, ticks = {}, 0

local nativeHits, reports = 0, 0

local function isTarget(actor)
    return actor and actor:IsValid() and Creatures.isCreature(actor)
end

-- True when the hit came from this pawn or something it holds.
local function cameFrom(pawn, controller, instigator, causer)
    if instigator and instigator:IsValid() then
        return instigator:GetAddress() == controller:GetAddress() or instigator:GetAddress() == pawn:GetAddress()
    end
    if not causer or not causer:IsValid() then return false end
    if causer:GetAddress() == pawn:GetAddress() then return true end
    local owner = causer:GetOwner()
    return owner:IsValid() and (owner:GetAddress() == pawn:GetAddress() or owner:GetAddress() == controller:GetAddress())
end

local function kindOf(class)
    local name = class and class:IsValid() and class:GetFName():ToString() or ""
    return name:find("Headshot", 1, true) and "H" or name:find("Body", 1, true) and "B" or "S"
end

local function hit(actor, damage, instigator, causer, class)
    if applying or damage <= 0 or not isTarget(actor) then return end
    local role = Wire.role()
    local key, now = actor:GetFullName(), os.clock()
    if role == "host" then
        -- If the game already handled the joiner's hit here, their report of the same hit is skipped below.
        local controller, pawn = Wire.joiner()
        if cameFrom(pawn, controller, instigator, causer) then
            lastNative[key] = now
            nativeHits = nativeHits + 1
            if nativeHits == 1 or nativeHits % 20 == 0 then
                out(string.format("*** THE JOINER'S HITS REACH THE HOST through the game itself *** %d so far, last one %.1f", nativeHits, damage))
            end
        end
    elseif role == "join" and actor:GetLocalRole() == FROM_HOST then
        if not cameFrom(LocalPlayer.pawn(), LocalPlayer.controller(), instigator, causer) then return end
        local last = lastSent[key]
        if last and last.damage == damage and now - last.time < 0.1 then return end
        lastSent[key] = {damage = damage, time = now}
        local at = actor:K2_GetActorLocation()
        Wire.send(string.format("SDHIT %.0f %.0f %.0f %.1f %s", at.X, at.Y, at.Z, damage, kindOf(class)))
        out(string.format("reported a hit of %.1f to the host", damage))
    end
end

Wire.on("SDHIT", function(text)
    guarded("apply hit", function()
        local x, y, z, damage, kind = text:match("^(%-?%d+) (%-?%d+) (%-?%d+) (%d+%.?%d*) ([HBS])$")
        local controller, pawn = Wire.joiner()
        if not x or not pawn then return end
        x, y, z, damage = tonumber(x), tonumber(y), tonumber(z), math.min(tonumber(damage), MAX_DAMAGE)
        local best, bestDistance = nil, MATCH_DISTANCE
        best, bestDistance = Creatures.nearest(x, y, z, bestDistance, function(creature) return not Creatures.isDead(creature) end)
        if not best then
            out("the joiner hit something, but nothing is there on the host")
            return
        end
        local native = lastNative[best:GetFullName()]
        if native and os.clock() - native < 0.3 then
            out("the game already counted the joiner's hit itself")
            return
        end
        local class = StaticFindObject(DAMAGE[kind])
        if not class:IsValid() then class = StaticFindObject("/Script/Engine.DamageType") end
        local before = Creatures.health(best)
        applying = true
        local ok, err = pcall(function()
            StaticFindObject("/Script/Engine.Default__GameplayStatics"):ApplyDamage(best, damage, controller, pawn, class)
        end)
        applying = false
        if not ok then error(err) end
        out(string.format("joiner's hit of %.1f (%s) on %s: health %s to %s, dead=%s", damage, kind,
            best:GetClass():GetFName():ToString(), tostring(before), tostring(Creatures.health(best)), tostring(Creatures.isDead(best))))
    end)
end)

local function value(param)
    return param and param:get() or nil
end

local function listen()
    hooked = true
    RegisterHook(STATICS .. ":ApplyDamage", function(_, actor, damage, instigator, causer, class)
        guarded("hit", function() hit(value(actor), value(damage), value(instigator), value(causer), value(class)) end)
    end)
    RegisterHook(STATICS .. ":ApplyPointDamage", function(_, actor, damage, _, _, instigator, causer, class)
        guarded("point hit", function() hit(value(actor), value(damage), value(instigator), value(causer), value(class)) end)
    end)
    RegisterHook("/Game/AI/Zombies/BP_MasterZombie.BP_MasterZombie_C:Damage_Object", function(context, damage, causer, instigator)
        guarded("melee hit", function() hit(value(context), value(damage), value(instigator), value(causer), nil) end)
    end)
    -- The game's own guns tell the host about each shot and hit. Only counted here, to see that they arrive.
    for _, name in ipairs({"SERVER_DamageEvent", "Svr_WeaponShot"}) do
        local path = "/Game/Inventory/Items/Pickups/Weapons/Firearms/BP_FirearmPickup.BP_FirearmPickup_C:" .. name
        if StaticFindObject(path):IsValid() then
            RegisterHook(path, function()
                reports = reports + 1
                if reports <= 3 or reports % 50 == 0 then out("gun call " .. name .. ", " .. reports .. " so far") end
            end)
        end
    end
    out("watching hits")
end

local function logHealth(name, pawn)
    if not Wire.isCharacter(pawn) then return end
    local health = pawn.MedicalComponent.Health
    if lastHealth[name] ~= health then
        out(string.format("health of %s: %.1f, dead=%s", name, health, tostring(pawn["PlayerDead?"])))
        lastHealth[name] = health
    end
end

function Combat.tick()
    local role = Wire.role()
    if not role then
        lastSent, lastNative, lastHealth, ticks = {}, {}, {}, 0
        return
    end
    ticks = ticks + 1
    if not hooked and StaticFindObject("/Game/AI/Zombies/BP_MasterZombie.BP_MasterZombie_C"):IsValid() then
        guarded("watch hits", listen)
    end
    if ticks % 3 == 0 then
        guarded("health", function()
            logHealth("this player", LocalPlayer.pawn())
            if role == "host" then
                local _, pawn = Wire.joiner()
                logHealth("the joiner", pawn)
            end
        end)
    end
end

return Combat

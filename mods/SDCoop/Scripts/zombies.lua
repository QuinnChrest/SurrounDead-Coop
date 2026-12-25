-- The host runs all zombies. The joiner's copy stops making its own and removes any it already made, so only the host's are left.
local Wire = require("wire")
local LocalPlayer = require("localplayer")
local out, guarded = Wire.logger("SDZombie")

local Zombies = {}
local ZOMBIE = "BP_MasterZombie_C"
local FROM_HOST, IN_CHARGE = 1, 3
local stopped, ticks, removed = {}, 0, 0

local function isZombieSpawner(spawner)
    return spawner:GetClass():GetFName():ToString():find("Zombie", 1, true) ~= nil
end

local function stopSpawners()
    local count = 0
    for _, spawner in ipairs(FindAllOf("BP_AISpawner_Master_C") or {}) do
        if spawner:IsValid() and isZombieSpawner(spawner) then
            local name = spawner:GetFullName()
            if not stopped[name] or not spawner.IsSpawningStopped then
                spawner:SetIsSpawningStopped(true)
                stopped[name] = true
                count = count + 1
            end
        end
    end
    if count > 0 then out("stopped " .. count .. " of this copy's own zombie spawners") end
end

local function removeOwnZombies()
    for _, zombie in ipairs(FindAllOf(ZOMBIE) or {}) do
        if zombie:IsValid() and zombie:GetLocalRole() == IN_CHARGE and not zombie["IsDead?"] and not zombie:GetFullName():find("Default__", 1, true) then
            zombie:K2_DestroyActor()
            removed = removed + 1
        end
    end
end

-- ---- Bodies ----
-- Each copy dresses a zombie at random, so the host sends which body and colour each nearby one has.
local BODY_RANGE, MATCH_RANGE, BODY_EVERY = 8000, 200, 5
local failedAssets, dressed = {}, 0

local function basePath(object)
    for _ = 1, 5 do
        if not object or not object:IsValid() then return "" end
        if object:GetClass():GetFName():ToString() ~= "MaterialInstanceDynamic" then
            return object:GetFullName():match("^%S+ (.+)$") or ""
        end
        object = object.Parent
    end
    return ""
end

local function asset(path)
    if failedAssets[path] then return nil end
    local object = StaticFindObject(path)
    if not object:IsValid() then
        LoadAsset(path)
        object = StaticFindObject(path)
    end
    if object:IsValid() then return object end
    failedAssets[path] = true
    out("could not load " .. path)
    return nil
end

local function sendBodies()
    local _, joiner = Wire.joiner()
    local here = joiner:K2_GetActorLocation()
    for _, zombie in ipairs(FindAllOf(ZOMBIE) or {}) do
        if zombie:IsValid() and not zombie["IsDead?"] and not zombie:GetFullName():find("Default__", 1, true) then
            local at = zombie:K2_GetActorLocation()
            local mesh = basePath(zombie.Mesh:GetSkeletalMeshAsset())
            if mesh ~= "" and math.abs(at.X - here.X) + math.abs(at.Y - here.Y) < BODY_RANGE then
                local place = string.format("%.0f %.0f %.0f ", at.X, at.Y, at.Z)
                Wire.send("SDBODY " .. place .. mesh)
                local skin = basePath(zombie.Mesh:GetMaterial(0))
                if skin ~= "" then Wire.send("SDSKIN " .. place .. skin) end
            end
        end
    end
end

local function dress(text, change)
    local x, y, z, path = text:match("^(%-?%d+) (%-?%d+) (%-?%d+) (/Game/.+)$")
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
    if best then change(best.Mesh, path) end
end

Wire.on("SDBODY", function(text)
    guarded("body", function()
        dress(text, function(mesh, path)
            if basePath(mesh:GetSkeletalMeshAsset()) == path then return end
            local object = asset(path)
            if object then
                mesh:SetSkeletalMeshAsset(object)
                dressed = dressed + 1
            end
        end)
    end)
end)

Wire.on("SDSKIN", function(text)
    guarded("skin", function()
        dress(text, function(mesh, path)
            if basePath(mesh:GetMaterial(0)) == path then return end
            local object = asset(path)
            if object then mesh:SetMaterial(0, object) end
        end)
    end)
end)

local function summary(role)
    local own, theirs, dead, nearest = 0, 0, 0, nil
    if not LocalPlayer.pawn():IsValid() then return end
    local here = LocalPlayer.pawn():K2_GetActorLocation()
    for _, zombie in ipairs(FindAllOf(ZOMBIE) or {}) do
        if zombie:IsValid() and not zombie:GetFullName():find("Default__", 1, true) then
            if zombie:GetLocalRole() == FROM_HOST then theirs = theirs + 1 else own = own + 1 end
            if zombie["IsDead?"] then dead = dead + 1 end
            local at = zombie:K2_GetActorLocation()
            local distance = math.sqrt((at.X - here.X) ^ 2 + (at.Y - here.Y) ^ 2)
            if not nearest or distance < nearest.distance then
                nearest = {distance = distance, at = at, mesh = zombie.Mesh:GetSkeletalMeshAsset()}
            end
        end
    end
    out(string.format("%s copy: %d run here, %d sent by the host, %d dead, %d removed and %d given the host's body so far", role, own, theirs, dead, removed, dressed))
    if nearest then
        out(string.format("  nearest at X=%.0f Y=%.0f Z=%.0f, body %s", nearest.at.X, nearest.at.Y, nearest.at.Z,
            nearest.mesh:IsValid() and nearest.mesh:GetFName():ToString() or "none"))
    end
end

function Zombies.tick()
    local role = Wire.role()
    if not role then
        stopped, ticks, removed, dressed = {}, 0, 0, 0
        return
    end
    ticks = ticks + 1
    if role == "join" then
        if ticks % 5 == 1 then guarded("stop spawners", stopSpawners) end
        if ticks % 2 == 0 then guarded("remove own zombies", removeOwnZombies) end
    end
    if role == "host" and ticks % BODY_EVERY == 0 then guarded("send bodies", sendBodies) end
    if ticks % 10 == 5 then guarded("summary", function() summary(role) end) end
end

return Zombies

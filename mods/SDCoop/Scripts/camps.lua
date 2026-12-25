-- Camps, crashed helicopters, convoys and outposts are placed at random by each copy. The joiner's copy then lacks the host's, and
-- the joiner runs into things they cannot see. So the joiner's copy removes its own and builds the host's.
local Wire = require("wire")
local LocalPlayer = require("localplayer")
local out, guarded = Wire.logger("SDCamps")

local Camps = {}
local CAMP = "PrefabMaster_C"
local ROOT = "/Game/Prefabs/"
local FROM_HOST = 1
local SEND_EVERY, SAME_PLACE = 10, 300
local finished = false
local ticks, round, incoming, wanted, tried, reported = 0, 0, nil, nil, {}, nil

local function all(class)
    local found = {}
    for _, actor in ipairs(FindAllOf(class) or {}) do
        if actor:IsValid() and not actor:IsActorBeingDestroyed() and not actor:GetFullName():find("Default__", 1, true) then found[#found + 1] = actor end
    end
    return found
end

-- "Camps/Bandits/Prefab_SmallBanditCamp" for its class
local function kindOf(actor)
    local path = actor:GetClass():GetFullName():match("^%S+ (.+)$") or ""
    return path:match("^" .. ROOT .. "(.+)%.[^.]+$")
end

local function sendCamps()
    round = round + 1
    local lines = {}
    for _, camp in ipairs(all(CAMP)) do
        local kind = kindOf(camp)
        if kind then
            local at, rot = camp:K2_GetActorLocation(), camp:K2_GetActorRotation()
            lines[#lines + 1] = string.format("%.0f %.0f %.0f %.1f %s", at.X, at.Y, at.Z, rot.Yaw, kind)
        end
    end
    for _, line in ipairs(lines) do Wire.send("SDCAMP " .. round .. " " .. #lines .. " " .. line) end
end

Wire.on("SDCAMP", function(text)
    local number, total, x, y, z, yaw, kind = text:match("^(%d+) (%d+) (%-?%d+) (%-?%d+) (%-?%d+) (%-?[%d.]+) ([%w_/]+)$")
    if not number then return end
    if not incoming or incoming.number ~= number then incoming = {number = number, list = {}} end
    incoming.list[#incoming.list + 1] = {x = tonumber(x), y = tonumber(y), z = tonumber(z), yaw = tonumber(yaw), kind = kind}
    if #incoming.list == tonumber(total) then wanted, incoming = incoming.list, nil end
end)

local function matches(camp, kind, target)
    if kind ~= target.kind then return false end
    local at = camp:K2_GetActorLocation()
    return math.abs(at.X - target.x) < SAME_PLACE and math.abs(at.Y - target.y) < SAME_PLACE
end

local function build(target)
    local name = target.kind:match("[^/]+$")
    local path = ROOT .. target.kind .. "." .. name .. "_C"
    local class = StaticFindObject(path)
    if not class:IsValid() then
        LoadAsset(ROOT .. target.kind .. "." .. name)
        class = StaticFindObject(path)
    end
    if not class:IsValid() then error("cannot load " .. path) end
    local camp = LocalPlayer.world():SpawnActor(class, {X = target.x, Y = target.y, Z = target.z}, {Pitch = 0, Yaw = target.yaw, Roll = 0})
    if not camp or not camp:IsValid() then error("the game did not build " .. name) end
    out(string.format("built the host's %s at X=%.0f Y=%.0f", name, target.x, target.y))
end

-- One change a second, so the game does not stutter.
local function follow()
    if not wanted then return end
    local camps = all(CAMP)
    if not reported then
        reported = true
        local fromHost, same = 0, 0
        for _, camp in ipairs(camps) do
            if camp:GetLocalRole() == FROM_HOST then fromHost = fromHost + 1 end
            for _, target in ipairs(wanted) do if matches(camp, kindOf(camp), target) then same = same + 1 break end end
        end
        out(string.format("*** CAMPS: the host has %d, this copy had %d, of which %d the same and %d sent by the host ***",
            #wanted, #camps, same, fromHost))
    end
    local present = {}
    for _, camp in ipairs(camps) do
        local kind, known = kindOf(camp), false
        for i, target in ipairs(wanted) do
            if not present[i] and matches(camp, kind, target) then
                present[i], known = true, true
                break
            end
        end
        if not known and kind and camp:GetLocalRole() ~= FROM_HOST then
            out("removed this copy's own " .. kind)
            camp:K2_DestroyActor()
            return
        end
    end
    for i, target in ipairs(wanted) do
        local key = target.kind .. " " .. target.x .. " " .. target.y
        if not present[i] and not tried[key] then
            tried[key] = true
            build(target)
            return
        end
    end
    if not finished then
        finished = true
        out("*** THE CAMPS NOW MATCH THE HOST'S *** " .. #camps .. " here")
    end
end

function Camps.tick()
    local role = Wire.role()
    if not role then
        ticks, incoming, wanted, tried, reported = 0, nil, nil, {}, nil
        finished = false
        return
    end
    ticks = ticks + 1
    if role == "host" then
        if ticks % SEND_EVERY == 3 then guarded("send camps", sendCamps) end
    else
        guarded("follow camps", follow)
    end
end

return Camps

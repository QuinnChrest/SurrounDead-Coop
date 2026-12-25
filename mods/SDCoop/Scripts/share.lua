-- People, animals, vehicles, loose items and built things. The host owns them all.
-- Host: makes sure the game sends each of them to the joiner. Joiner: stops making its own and removes those it already made.
local Wire = require("wire")
local LocalPlayer = require("localplayer")
local Creatures = require("creatures")
local out, guarded = Wire.logger("SDShare")

local Share = {}
local FROM_HOST, IN_CHARGE = 1, 3
local EVERY = 2
-- own: what the joiner does with those made by its own copy. "remove" at once, "loose" only when nobody holds it, nil leaves it.
local KINDS = {
    {class = "BP_MasterAICharacter_C", label = "people", moves = true, own = "remove"},
    {class = "BP_RandomCivilian_C", label = "civilians", moves = true, own = "remove"},
    {class = "BP_Animal_C", label = "animals", moves = true, own = "remove"},
    {class = "BP_VehicleMaster_C", label = "vehicles", moves = true, own = "remove", seenFrom = 40000},
    {class = "BP_StaticMeshPickup_C", label = "items", moves = true, own = "loose"},
    {class = "BP_SkeletalMeshPickup_C", label = "weapons", moves = true, own = "loose"},
    {class = "Buildable_MASTER_C", label = "built things"},
    {class = "Container_DeadPlayerLoot_C", label = "death boxes"},
}
local AREAS = {"BP_AISpawningVolume_C", "BP_AISpawningVolume_Prefab_C", "BP_AISpawningVolume_RandomChanceToSpawn_C", "BP_AISpawnPoint_C"}
local SPAWNER = "BP_AISpawner_Master_C"
local LOOSE_TICKS = 3
local ENABLED = "Enable Spawn AI"

local ticks, switched, removed, loose, stopped, lastText = 0, {}, {}, {}, {}, nil

local function isHeld(actor)
    if actor:GetAttachParentActor():IsValid() then return true end
    return actor:GetOwner():IsValid()
end

-- ---- Host ----
local function send(kind)
    for _, actor in ipairs(Creatures.all(kind.class)) do
        if actor:GetLocalRole() == IN_CHARGE and not isHeld(actor) then
            if not actor.bReplicates then
                actor:SetReplicates(true)
                if not switched[kind.label] then
                    out("the game did not send " .. kind.label .. " to the joiner, now it does: " .. actor:GetClass():GetFName():ToString())
                end
                switched[kind.label] = (switched[kind.label] or 0) + 1
            end
            if kind.moves and not actor.bReplicateMovement then actor:SetReplicateMovement(true) end
            if kind.seenFrom and actor.NetCullDistanceSquared < kind.seenFrom ^ 2 then
                if not switched.distance then
                    out(string.format("%s were sent up to %.0f m away, now %.0f m", kind.label, math.sqrt(actor.NetCullDistanceSquared) / 100, kind.seenFrom / 100))
                end
                switched.distance = true
                actor:SetNetCullDistanceSquared(kind.seenFrom ^ 2)
            end
        end
    end
end

-- ---- Joiner ----
local function stopSpawning()
    local count = 0
    for _, class in ipairs(AREAS) do
        for _, area in ipairs(Creatures.all(class)) do
            if area[ENABLED] == true then
                area[ENABLED] = false
                count = count + 1
            end
        end
    end
    -- The zombie spawners are handled in zombies.lua, these are the animals and survivors.
    for _, spawner in ipairs(Creatures.all(SPAWNER)) do
        local name = spawner:GetFullName()
        if not stopped[name] or not spawner.IsSpawningStopped then
            stopped[name] = true
            if not spawner.IsSpawningStopped then
                spawner:SetIsSpawningStopped(true)
                count = count + 1
            end
        end
    end
    if count > 0 then out("stopped " .. count .. " of this copy's own places for people and animals") end
end

local function removeOwn(kind)
    for _, actor in ipairs(Creatures.all(kind.class)) do
        if actor:GetLocalRole() == IN_CHARGE and Creatures.madeWhilePlaying(actor) then
            local gone = kind.own == "remove"
            if kind.own == "loose" then
                -- Something this copy is just putting into a hand may be loose for a moment.
                local name = actor:GetFullName()
                loose[name] = not isHeld(actor) and not actor.bHidden and (loose[name] or 0) + 1 or nil
                gone = loose[name] ~= nil and loose[name] >= LOOSE_TICKS
                if gone then loose[name] = nil end
            end
            if gone then
                if not removed[kind.label] then out("removing this copy's own " .. kind.label .. ", first " .. actor:GetClass():GetFName():ToString()) end
                removed[kind.label] = (removed[kind.label] or 0) + 1
                actor:K2_DestroyActor()
            end
        end
    end
end

-- Both logs show the same line, so the numbers can be compared.
local function report()
    local here, words = LocalPlayer.pawn():K2_GetActorLocation(), {}
    for _, kind in ipairs(KINDS) do
        local all, close, sent = Creatures.all(kind.class), 0, 0
        for _, actor in ipairs(all) do
            local at = actor:K2_GetActorLocation()
            if math.abs(at.X - here.X) + math.abs(at.Y - here.Y) < 10000 then close = close + 1 end
            if actor:GetLocalRole() == FROM_HOST then sent = sent + 1 end
        end
        words[#words + 1] = string.format("%s %d (%d near, %d from the host, %d removed)", kind.label, #all, close, sent, removed[kind.label] or 0)
    end
    local text = table.concat(words, ", ")
    if text ~= lastText then out(text) end
    lastText = text
end

function Share.tick()
    local role = Wire.role()
    if not role then
        ticks, switched, removed, loose, stopped, lastText = 0, {}, {}, {}, {}, nil
        return
    end
    ticks = ticks + 1
    if ticks % EVERY == 1 then
        if role == "join" then guarded("stop spawning", stopSpawning) end
        for _, kind in ipairs(KINDS) do
            if role == "host" then
                guarded("send " .. kind.label, function() send(kind) end)
            elseif kind.own then
                guarded("remove own " .. kind.label, function() removeOwn(kind) end)
            end
        end
    end
    if ticks % 20 == 10 then guarded("report", report) end
end

return Share

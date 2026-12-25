-- Zombies, animals and people have different base classes and different names for "dead" and "health". This hides that.
local Creatures = {}

Creatures.ZOMBIE = "BP_MasterZombie_C"
Creatures.PEOPLE = {"BP_MasterAICharacter_C", "BP_RandomCivilian_C"}
Creatures.ANIMAL = "BP_Animal_C"
local FAMILIES = {
    {name = "BP_MasterZombie_C", path = "/Game/AI/Zombies/BP_MasterZombie.BP_MasterZombie_C",
        dead = function(a) return a["IsDead?"] end, health = function(a) return a.DamageComponent.CurrentHealth end},
    {name = "BP_MasterAICharacter_C", path = "/Game/SmartAI/Blueprints/AI/AICharacters/BP_MasterAICharacter.BP_MasterAICharacter_C",
        dead = function(a) return a.BP_AIComponent.Dead end, health = function(a) return a.BP_AIComponent.Health end},
    {name = "BP_Animal_C", path = "/Game/AI/Animals/BP_Animal.BP_Animal_C",
        dead = function(a) return a["IsDead?"] end, health = function(a) return a.Health end},
}

local function familyOf(actor)
    for _, family in ipairs(FAMILIES) do
        local class = StaticFindObject(family.path)
        if class:IsValid() and actor:IsA(class) then return family end
    end
    return nil
end

function Creatures.isCreature(actor)
    return familyOf(actor) ~= nil
end

-- Reading a name an actor lacks gives an object, not true, so only a real "true" counts as dead.
function Creatures.isDead(actor)
    local family = familyOf(actor)
    local ok, dead = pcall(function() return family.dead(actor) end)
    return ok and dead == true
end

function Creatures.health(actor)
    local family = familyOf(actor)
    local ok, health = pcall(function() return family.health(actor) end)
    return ok and type(health) == "number" and health or nil
end

-- Every living or dead actor of a class that is really in the world.
function Creatures.all(class)
    local found = {}
    for _, actor in ipairs(FindAllOf(class) or {}) do
        if actor:IsValid() and not actor:IsActorBeingDestroyed() and not actor:GetFullName():find("Default__", 1, true) then
            found[#found + 1] = actor
        end
    end
    return found
end

function Creatures.nearest(x, y, z, range, accept)
    local best, bestDistance = nil, range
    for _, family in ipairs(FAMILIES) do
        for _, actor in ipairs(Creatures.all(family.name)) do
            if accept(actor) then
                local at = actor:K2_GetActorLocation()
                local distance = math.sqrt((at.X - x) ^ 2 + (at.Y - y) ^ 2 + (at.Z - z) ^ 2)
                if distance < bestDistance then best, bestDistance = actor, distance end
            end
        end
    end
    return best, bestDistance
end

-- Actors made while playing get a very high number at the end of their name. Those placed in the map by the makers do not.
function Creatures.madeWhilePlaying(actor)
    local number = tonumber(actor:GetFName():ToString():match("_(%d+)$") or "")
    return number ~= nil and number > 2140000000
end

return Creatures

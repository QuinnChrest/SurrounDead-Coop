-- Milestone 2: describes the live objects around the player in the UE4SS log. Read-only.
local UEHelpers = require("UEHelpers")

local Snapshot = {}

local function out(text)
    print("[SDSnap] " .. text .. "\n")
end

local function className(object)
    return object:GetClass():GetFName():ToString()
end

-- Example: BP_Something_C < Character < Pawn < Actor < Object
local function classChain(object)
    local names = {}
    local class = object:GetClass()
    while class:IsValid() and #names < 30 do
        names[#names + 1] = class:GetFName():ToString()
        class = class:GetSuperStruct()
    end
    return table.concat(names, " < ")
end

local function describe(label, object)
    if not object or not object:IsValid() then
        out(label .. ": none")
        return
    end
    out(label .. ": " .. object:GetFullName())
    out("  class path: " .. object:GetClass():GetFullName())
    out("  class chain: " .. classChain(object))
end

-- A failing section is reported and does not stop the others.
local function section(name, body)
    out("== " .. name)
    local ok, err = pcall(body)
    if not ok then
        out("SECTION FAILED: " .. tostring(err))
    end
end

local function listCounts(baseClass)
    local counts, names = {}, {}
    for _, object in ipairs(FindAllOf(baseClass) or {}) do
        if object:IsValid() then
            local name = className(object)
            if not counts[name] then
                counts[name] = 0
                names[#names + 1] = name
            end
            counts[name] = counts[name] + 1
        end
    end
    table.sort(names)
    for _, name in ipairs(names) do
        out(string.format("%5d x %s", counts[name], name))
    end
end

function Snapshot.run()
    local player = UEHelpers.GetPlayer()

    section("framework", function()
        describe("world", UEHelpers.GetWorld())
        describe("game instance", UEHelpers.GetGameInstance())
        describe("game mode", UEHelpers.GetGameModeBase())
        describe("game state", UEHelpers.GetGameStateBase())
        describe("player controller", UEHelpers.GetPlayerController())
        describe("player", player)
        describe("player state", player.PlayerState)
    end)

    section("player replication flags", function()
        out("bReplicates=" .. tostring(player.bReplicates))
        out("bReplicateMovement=" .. tostring(player.bReplicateMovement))
    end)

    section("player components", function()
        for _, component in ipairs(FindAllOf("ActorComponent") or {}) do
            if component:IsValid() and component:GetOuter() == player then
                out(component:GetFName():ToString() .. " : " .. classChain(component))
            end
        end
    end)

    section("pawns", function()
        for _, pawn in ipairs(FindAllOf("Pawn") or {}) do
            if pawn:IsValid() then
                out(string.format("dist=%.0f replicates=%s %s : %s", player:GetDistanceTo(pawn),
                    tostring(pawn.bReplicates), pawn:GetFName():ToString(), classChain(pawn)))
            end
        end
    end)

    section("save objects", function()
        for _, save in ipairs(FindAllOf("SaveGame") or {}) do
            if save:IsValid() then
                describe("save", save)
            end
        end
    end)

    section("subsystems", function() listCounts("Subsystem") end)
    section("actor counts", function() listCounts("Actor") end)
    out("== snapshot done")
end

return Snapshot

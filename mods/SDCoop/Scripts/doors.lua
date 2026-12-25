-- Doors open and close in both copies. Each copy watches its doors and tells the other when one changes.
-- A door is recognised by its kind and its place, because its name can differ between the copies.
local Wire = require("wire")
local LocalPlayer = require("localplayer")
local out, guarded = Wire.logger("SDDoor")

local Doors = {}
local TOGGLE, SEPARATE = "toggle", "separate"
-- state: the door's own open or closed value. opened: what that value is when the door is open.
local KINDS = {
    BP_ContainerDoors_C = {state = "Open?", opened = true, how = TOGGLE, call = "Event_Door"},
    BP_WarehouseDoors_C = {state = "IsClosed", opened = false, how = TOGGLE, call = "Event_Door"},
    BP_LockedDoor_C = {state = "Closed?", opened = false, how = TOGGLE, call = "Event_Door"},
    BP_HangarDoor_C = {state = "Open?", opened = true, how = SEPARATE},
    BP_KeycardDoor_C = {state = "Open?", opened = true, how = SEPARATE},
    BP_KeypadDoor_C = {state = "Open?", opened = true, how = SEPARATE},
    BP_BarrierGate_C = {state = "Open?", opened = true, how = TOGGLE, call = "Event_Door"},
    BP_DoubleBunkerDoor_C = {state = "Open?", opened = true, how = TOGGLE, call = "CallInteractOnObject"},
    BP_BunkerGarageDoors_C = {state = "Open?", opened = true, how = TOGGLE, call = "CallInteractOnObject"},
    BP_PoliceStationGarageDoor_C = {state = "Open?", opened = true, how = TOGGLE, call = "Event_OpenDoor"},
    BP_LaboratoryEntranceDoors_C = {state = "IsClosed", opened = false, how = TOGGLE, call = "Event_Door"},
    -- These two want to know who opens them, and have a lock of their own.
    BP_LaboratorySecureDoors_C = {state = "IsClosed", opened = false, how = TOGGLE, call = "Event_Door", who = true, lock = "Unlocked"},
    BP_LaboratorySlidingDoor_C = {state = "IsClosed", opened = false, how = TOGGLE, call = "Event_Door", who = true, lock = "Unlocked"},
    Buildable_WoodenDoor_C = {state = "IsClosed", opened = false, how = TOGGLE, call = "Event_OpenDoor"},
    Buildable_WoodenDoor2_C = {state = "IsClosed", opened = false, how = TOGGLE, call = "Event_OpenDoor"},
    Buildable_BarricadedMetalDoor_C = {state = "IsClosed", opened = false, how = TOGGLE, call = "Event_OpenDoor"},
    Buildable_BunkerDoor_C = {state = "IsClosed", opened = false, how = TOGGLE, call = "Event_OpenDoor"},
    -- The game may move these in both copies by itself. "busy" is true while one moves, then it is left alone.
    Buildable_GarageDoor_C = {state = "Opened?", opened = true, how = TOGGLE, call = "OnInteractBuildable", who = true, busy = "DoorOpening?", wait = 8},
    Buildable_GarageDoor2_C = {state = "Opened?", opened = true, how = TOGGLE, call = "OnInteractBuildable", who = true, busy = "DoorOpening?", wait = 8},
    Buildable_WoodenGate_C = {state = "IsClosed", opened = false, how = TOGGLE, call = "Event_OpenDoor"},
}
local REPEAT = 30 -- open doors are repeated, for places the joiner had not loaded yet
local known, ticks, checks = {}, 0, {}

local function isOpen(door, kind)
    return door[kind.state] == kind.opened
end

local function eachDoor(visit)
    for class, kind in pairs(KINDS) do
        -- No early stop: the joiner may have the same map, and so the same door, twice.
        for _, door in ipairs(FindAllOf(class) or {}) do
            if door:IsValid() and not door:GetFullName():find("Default__", 1, true) then visit(door, kind, class) end
        end
    end
end

local function tell(door, class, open)
    local at = door:K2_GetActorLocation()
    Wire.send(string.format("SDDOOR %s %.0f %.0f %.0f %d", class, at.X, at.Y, at.Z, open and 1 or 0))
end

Wire.on("SDDOOR", function(text)
    guarded("move door", function()
        local class, x, y, z, open = text:match("^([%w_]+) (%-?%d+) (%-?%d+) (%-?%d+) ([01])$")
        local kind = class and KINDS[class]
        if not kind then return end
        x, y, z, open = tonumber(x), tonumber(y), tonumber(z), open == "1"
        for _, door in ipairs(FindAllOf(class) or {}) do
            if door:IsValid() then
                local at = door:K2_GetActorLocation()
                if math.abs(at.X - x) + math.abs(at.Y - y) + math.abs(at.Z - z) < 50 then
                    local name = door:GetFullName()
                    known[name] = open
                    if isOpen(door, kind) ~= open then
                        local call = kind.call or (open and "Event_OpenDoor" or "Event_CloseDoor")
                        if kind.lock and open and not door[kind.lock] then door[kind.lock] = true end
                        if kind.busy and door[kind.busy] == true then
                            out(class .. " is already moving here")
                        elseif kind.how == TOGGLE and not kind.who then door[call](door) else door[call](door, LocalPlayer.pawn()) end
                        checks[#checks + 1] = {door = door, kind = kind, class = class, open = open, wait = kind.wait or 3}
                    end
                end
            end
        end
    end)
end)

-- ---- Subway doors ----
-- These have no "open" value to look at. So each copy tells the other when the game opens or closes one.
local SUBWAY = "BP_SubwayTravelDoor_C"
local SUBWAY_PATH = "/Game/Blueprints/Other/Doors/BP_SubwayTravelDoor.BP_SubwayTravelDoor_C:"
local subwayHooked, following, lastSubway = false, false, {}

local function placeKey(at) return string.format("%.0f %.0f %.0f", at.X, at.Y, at.Z) end

local function watchSubway()
    if subwayHooked or not StaticFindObject(SUBWAY_PATH .. "Event_Door"):IsValid() then return end
    subwayHooked = true
    RegisterHook(SUBWAY_PATH .. "Event_Door", function(context, opening)
        if following or not Wire.role() then return end
        guarded("subway door", function()
            local place, open = placeKey(context:get():K2_GetActorLocation()), opening:get() == true
            lastSubway[place] = {open = open, time = os.clock()}
            Wire.send("SDSUBWAY " .. place .. " " .. (open and 1 or 0))
            out("a subway door " .. (open and "opened" or "closed") .. " here, told the other copy")
        end)
    end)
    -- Only logged: shows in a test whether the right player travels.
    RegisterHook(SUBWAY_PATH .. "Event_Teleport", function(_, traveller)
        guarded("subway travel", function()
            local actor, mine = traveller:get(), LocalPlayer.pawn()
            if not actor:IsValid() then return end
            out("subway travel of " .. (mine:IsValid() and actor:GetAddress() == mine:GetAddress() and "this player" or "the other player"))
        end)
    end)
end

Wire.on("SDSUBWAY", function(text)
    guarded("move subway door", function()
        local place, open = text:match("^(%-?%d+ %-?%d+ %-?%d+) ([01])$")
        if not place then return end
        open = open == "1"
        -- This copy may have moved it by itself a moment ago.
        local last = lastSubway[place]
        if last and last.open == open and os.clock() - last.time < 2 then return end
        for _, door in ipairs(FindAllOf(SUBWAY) or {}) do
            if door:IsValid() and placeKey(door:K2_GetActorLocation()) == place then
                lastSubway[place] = {open = open, time = os.clock()}
                following = true
                local ok, err = pcall(function() door:Event_Door(open) end)
                following = false
                if not ok then error(err) end
                out("a subway door followed the other copy")
            end
        end
    end)
end)

function Doors.tick()
    local role = Wire.role()
    if not role then
        known, ticks, checks = {}, 0, {}
        return
    end
    ticks = ticks + 1
    guarded("watch subway doors", watchSubway)
    guarded("doors", function()
        eachDoor(function(door, kind, class)
            local name, open = door:GetFullName(), isOpen(door, kind)
            -- The host's doors are the starting point, so it also reports the ones that are already open.
            if known[name] == nil then
                if role == "host" and open then tell(door, class, open) end
            elseif role == "host" and open and known[name] == open and ticks % REPEAT == 0 then
                tell(door, class, open)
            elseif known[name] ~= open and #checks == 0 then
                tell(door, class, open)
                out(class .. (open and " opened" or " closed") .. " here, told the other copy")
            end
            if #checks == 0 or known[name] == nil then known[name] = open end
        end)
        for index = #checks, 1, -1 do
            local check = checks[index]
            check.wait = check.wait - 1
            if check.wait <= 0 then
                table.remove(checks, index)
                local valid = check.door:IsValid()
                local worked = valid and isOpen(check.door, check.kind) == check.open
                -- Accept it as it is, so the change is not sent back.
                if valid then known[check.door:GetFullName()] = isOpen(check.door, check.kind) end
                out(check.class .. (worked and " followed the other copy" or " DID NOT follow the other copy"))
            end
        end
    end)
end

return Doors

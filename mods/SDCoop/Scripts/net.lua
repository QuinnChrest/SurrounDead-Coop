-- Milestone 3: start hosting, join a host, and report the network state in the UE4SS log.
local UEHelpers = require("UEHelpers")
local LocalPlayer = require("localplayer")

local Net = {}

local HOST_LEVEL = "/Game/Levels/PersistentLevel"
local lastState = nil
local driversLogged = false
local flagsLogged = false
local ticksSinceHost = nil
local HOST_WAIT_TICKS = 20

-- The game is configured for Steam's driver, and hosting with it gave no driver at all.
-- Unreal's standard IP driver is the game's own fallback and works by IP address.
local IP_DRIVER = "/Script/OnlineSubsystemUtils.IpNetDriver"

local function out(text)
    print("[SDNet] " .. text .. "\n")
end

local lastError = nil
local function guarded(name, body)
    local ok, err = pcall(body)
    if not ok then
        local message = name .. " FAILED: " .. tostring(err)
        if message ~= lastError then
            lastError = message
            out(message)
        end
    end
end
-- Unreal's function flag values.
local FUNC_NET = 0x40
local FUNC_RELIABLE = 0x80
local FUNC_MULTICAST = 0x4000
local FUNC_SERVER = 0x200000
local FUNC_CLIENT = 0x1000000

-- Shows which network driver the game is configured to use.
local function logDrivers()
    local engine = UEHelpers.GetEngine()
    if not engine:IsValid() then return end
    driversLogged = true
    guarded("launch details", function()
        out("command line: " .. UEHelpers.GetKismetSystemLibrary():GetCommandLine():ToString())
        local ip = StaticFindObject("/Script/OnlineSubsystemUtils.Default__IpNetDriver")
        out("IP driver connection class: " .. ip.NetConnectionClassName:ToString())
    end)
    local definitions = engine.NetDriverDefinitions
    out("configured net drivers: " .. #definitions)
    for i = 1, #definitions do
        local d = definitions[i]
        out(string.format("  %s: %s, fallback %s", d.DefName:ToString(),
            d.DriverClassName:ToString(), d.DriverClassNameFallback:ToString()))
    end
end

-- Lists the functions of a class that really are sent over the network.
local function logNetFunctions(class)
    out("network functions in " .. class:GetFName():ToString())
    local total = 0
    class:ForEachFunction(function(func)
        local flags = func:GetFunctionFlags()
        if flags & FUNC_NET ~= 0 then
            total = total + 1
            local kind = "other"
            if flags & FUNC_MULTICAST ~= 0 then kind = "multicast"
            elseif flags & FUNC_SERVER ~= 0 then kind = "to server"
            elseif flags & FUNC_CLIENT ~= 0 then kind = "to client" end
            out(string.format("  %s%s: %s", kind, flags & FUNC_RELIABLE ~= 0 and " reliable" or "",
                func:GetFName():ToString()))
        end
    end)
    out("  total " .. total)
end

local FLAG_CLASSES = {
    "/Game/Blueprints/BP_PlayerCharacter.BP_PlayerCharacter_C",
    "/Game/Blueprints/BP_PlayerController.BP_PlayerController_C",
    "/Game/Blueprints/Components/MedicalComponent.MedicalComponent_C",
    "/Game/Blueprints/Components/StaminaComponent.StaminaComponent_C",
    "/Game/AI/Zombies/BP_MasterZombie.BP_MasterZombie_C",
    "/Game/JigSInventory/Jigsaw/Components/BP_JigComponent.BP_JigComponent_C",
}

local function logState()
    local world = LocalPlayer.world()
    if not world:IsValid() then return end

    local driver = world.NetDriver
    local text = "world=" .. world:GetFName():ToString()
    if driver and driver:IsValid() then
        text = text .. string.format(" driver=%s clients=%d connectedToServer=%s",
            driver:GetClass():GetFName():ToString(), #driver.ClientConnections,
            tostring(driver.ServerConnection:IsValid()))
    else
        text = text .. " driver=none"
    end
    local system = UEHelpers.GetKismetSystemLibrary()
    text = text .. string.format(" isServer=%s isStandalone=%s",
        tostring(system:IsServer(world)), tostring(system:IsStandalone(world)))

    if text ~= lastState then
        lastState = text
        out(text)
    end
end


-- Changes the setting in memory only. It resets when the game closes.
local function useIpDriver()
    local definitions = UEHelpers.GetEngine().NetDriverDefinitions
    for i = 1, #definitions do
        if definitions[i].DefName:ToString() == "GameNetDriver" then
            definitions[i].DriverClassName = FName(IP_DRIVER)
            out("game net driver is now " .. definitions[i].DriverClassName:ToString())
            return
        end
    end
    error("GameNetDriver definition not found")
end

-- Each way of asking the engine to reload the menu level as a host.
local HOST_METHODS = {
    {
        name = "OpenLevel",
        run = function(world)
            UEHelpers.GetGameplayStatics():OpenLevel(world, FName(HOST_LEVEL), true, "listen")
        end,
    },

}
local method = 0
local reloads = 0

-- Runs whenever a level starts. OptionsString shows the options that reached the new level.
RegisterInitGameStatePostHook(function(gameState)
    local ok, err = pcall(function()
        reloads = reloads + 1
        local world = gameState:Get():GetWorld()
        local mode = world.AuthorityGameMode
        local driver = world.NetDriver
        out(string.format("LEVEL STARTED world=%s mode=%s options='%s' driver=%s",
            world:GetFName():ToString(), mode:GetFName():ToString(), mode.OptionsString:ToString(),
            driver:IsValid() and driver:GetClass():GetFName():ToString() or "none"))
        if mode.OptionsString:ToString():find("closed", 1, true) then
            out("the engine closed the network connection and went back to the menu level")
        end
        for _, found in ipairs(FindAllOf("NetDriver") or {}) do
            out("  driver object: " .. found:GetFullName())
        end
    end)
    if not ok then out("level start check FAILED: " .. tostring(err)) end
end)

local function startMethod(index)
    method = index
    reloads = 0
    ticksSinceHost = 0
    lastState = nil
    out("trying method " .. index .. ": " .. HOST_METHODS[index].name .. ", result within 20 seconds")
    HOST_METHODS[index].run(LocalPlayer.world())
end

-- Says clearly whether hosting worked. If not, tries the next method.
local function reportHostResult()
    if not ticksSinceHost then return end
    ticksSinceHost = ticksSinceHost + 1
    local world = LocalPlayer.world()
    local driver = world:IsValid() and world.NetDriver or nil
    if driver and driver:IsValid() then
        ticksSinceHost = nil
        out(string.format("*** HOSTING WORKS with method %d, driver %s ***", method,
            driver:GetClass():GetFName():ToString()))
    elseif ticksSinceHost >= HOST_WAIT_TICKS then
        ticksSinceHost = nil
        out(string.format("method %d failed, level reloads seen: %d", method, reloads))
        if method < #HOST_METHODS then
            startMethod(method + 1)
        else
            Net.problem = "HOSTING FAILED"
            out("*** HOSTING FAILED with every method ***")
        end
    end
end

local DEFAULT_ADDRESS, DEFAULT_PORT = "127.0.0.1", "7777"
local ADDRESS_FILE = "SDCoopAddress.txt"
local joinAddress = nil
-- Both launchers use a save folder with this in its name, so the real saves in "Saved" are never used.
local SAFE_MARK = "Saved_SDCoop"
local role = nil          -- "host" or "join", decided when the player chooses in the menu
Net.problem = nil         -- shown in the co-op menu
-- Start-Client.cmd passes this name with -saveddirsuffix, which gives that copy its own saves.
local CLIENT_MARK = "SDCoopClient"
local JOIN_WAIT_TICKS = 90
local HOLD_TICKS = 30
local ticksSinceJoin = nil
local heldTicks = 0
local lastPlayers = nil
local savedDirLogged = false

-- True when this copy is the joiner. Before anything is chosen, the test launcher's name decides.
function Net.isClientCopy()
    if role then return role == "join" end
    local commandLine = UEHelpers.GetKismetSystemLibrary():GetCommandLine():ToString()
    return commandLine:find(CLIENT_MARK, 1, true) ~= nil
end

function Net.savedDir()
    return UEHelpers.GetKismetSystemLibrary():GetProjectSavedDirectory():ToString()
end

function Net.savesAreSeparate()
    return Net.savedDir():find(SAFE_MARK, 1, true) ~= nil
end

function Net.savedAddress()
    local file = io.open(Net.savedDir() .. ADDRESS_FILE, "r")
    local text = file and file:read("l")
    if file then file:close() end
    return text and text ~= "" and text or DEFAULT_ADDRESS
end

local function logSavedDir()
    out("this copy is the " .. (Net.isClientCopy() and "JOINER" or "HOST"))
    out("save folder: " .. Net.savedDir())
    savedDirLogged = true
end

-- Lists every player this copy knows about, whenever that changes.
local function logPlayers()
    local lines = {}
    for _, controller in ipairs(FindAllOf("PlayerController") or {}) do
        if controller:IsValid() then
            local pawn = controller.Pawn
            lines[#lines + 1] = string.format("  controller %s local=%s character=%s",
                controller:GetFName():ToString(), tostring(controller:IsLocalPlayerController()),
                pawn:IsValid() and pawn:GetFName():ToString() or "none")
        end
    end
    for _, state in ipairs(FindAllOf("PlayerState") or {}) do
        if state:IsValid() then
            local pawn = state.PawnPrivate
            lines[#lines + 1] = string.format("  player state %s character=%s",
                state:GetFName():ToString(), pawn:IsValid() and pawn:GetFName():ToString() or "none")
        end
    end
    for _, character in ipairs(FindAllOf("BP_PlayerCharacter_C") or {}) do
        if character:IsValid() then
            lines[#lines + 1] = "  player character " .. character:GetFName():ToString()
        end
    end
    table.sort(lines)
    local text = table.concat(lines, "\n")
    if text ~= lastPlayers then
        lastPlayers = text
        out("players known to this copy:")
        for _, line in ipairs(lines) do out(line) end
    end
end

function Net.isConnectedToHost()
    local world = LocalPlayer.world()
    if not world:IsValid() then return false end
    local driver = world.NetDriver
    return driver:IsValid() and driver.ServerConnection:IsValid()
        and not UEHelpers.GetKismetSystemLibrary():IsServer(world)
end

local function reportJoinResult()
    if not ticksSinceJoin then return end
    ticksSinceJoin = ticksSinceJoin + 1
    if Net.isConnectedToHost() then
        heldTicks = heldTicks + 1
        if heldTicks == 1 then out("connected to the host, checking that it lasts 30 seconds") end
        if heldTicks >= HOLD_TICKS then
            ticksSinceJoin = nil
            out("*** JOINING WORKS, connection held for 30 seconds ***")
            out("joiner has a character: " .. (LocalPlayer.pawn():IsValid() and "yes" or "no"))
        end
    else
        if heldTicks > 0 then
            out("the connection dropped after " .. heldTicks .. " seconds")
            heldTicks = 0
        end
        if ticksSinceJoin % 10 == 0 then
            out(string.format("still trying to join, %d seconds, pending connections: %d",
                ticksSinceJoin, #(FindAllOf("PendingNetGame") or {})))
        end
        if ticksSinceJoin >= JOIN_WAIT_TICKS then
            ticksSinceJoin = nil
            Net.problem = "COULD NOT CONNECT. CHECK THE ADDRESS"
            out("*** JOINING FAILED, no lasting connection after 90 seconds ***")
        end
    end
end

-- Accepts only a plain name or number address, with an optional port, because it becomes part of a console command.
local function cleanAddress(text)
    local host, port = text:gsub("%s", ""):match("^([%w%.%-]+):?(%d*)$")
    if not host or (port ~= "" and (tonumber(port) < 1 or tonumber(port) > 65535)) then return nil end
    return host, port ~= "" and port or DEFAULT_PORT
end

-- Connects to a host. Without an address it uses the last one.
function Net.join(address)
    Net.problem = nil
    if not Net.savesAreSeparate() then
        Net.problem = "START THE GAME WITH PLAY CO-OP"
        out("*** NOT JOINING: this copy is using your real save folder ***")
        return
    end
    local host, port = cleanAddress(address or Net.savedAddress())
    if not host then
        Net.problem = "THAT ADDRESS IS NOT VALID"
        return
    end
    if ticksSinceJoin or Net.isConnectedToHost() then
        out("already joining or joined, please wait")
        return
    end
    if LocalPlayer.pawn():IsValid() then
        out("go back to the main menu before joining")
        return
    end
    if Net.status() == "hosting" then
        Net.problem = "YOU ARE HOSTING. RESTART THE GAME TO JOIN"
        return
    end
    role = "join"
    joinAddress = host .. ":" .. port
    local file = io.open(Net.savedDir() .. ADDRESS_FILE, "w")
    if file then
        file:write(port == DEFAULT_PORT and host or joinAddress)
        file:close()
    end
    useIpDriver()
    heldTicks = 0
    ticksSinceJoin = 0
    lastState = nil
    out("joining the host" .. ", result within 2 minutes")
    UEHelpers.GetKismetSystemLibrary():ExecuteConsoleCommand(LocalPlayer.world(),
        "open " .. joinAddress, LocalPlayer.controller())
end

function Net.tick()
    if not savedDirLogged then guarded("save folder", logSavedDir) end
    guarded("join result", reportJoinResult)
    guarded("players", logPlayers)
    guarded("host result", reportHostResult)
    if not driversLogged then guarded("driver list", logDrivers) end
    guarded("state", logState)
    if not flagsLogged and LocalPlayer.pawn():IsValid() then
        flagsLogged = true
        for _, path in ipairs(FLAG_CLASSES) do
            guarded("flags " .. path, function()
                local class = StaticFindObject(path)
                if class:IsValid() then logNetFunctions(class) else out("not loaded: " .. path) end
            end)
        end
    end
end

-- Reloads the menu level with Unreal's "listen" option, which asks it to accept players.
function Net.host()
    Net.problem = nil
    if not Net.savesAreSeparate() then
        Net.problem = "START THE GAME WITH PLAY CO-OP"
        out("*** NOT HOSTING: this copy is using your real save folder ***")
        return
    end
    if ticksSinceJoin or Net.isConnectedToHost() then
        out("already joining or joined, not hosting")
        return
    end
    if LocalPlayer.pawn():IsValid() then
        out("go back to the main menu before hosting")
        return
    end
    if ticksSinceHost then
        out("already trying to host, please wait")
        return
    end
    role = "host"
    useIpDriver()
    out("IP driver class loaded: " .. tostring(StaticFindObject(IP_DRIVER):IsValid()))
    startMethod(1)
end

-- Leaves the host and goes back to the main menu.
function Net.leave(reason)
    out("leaving the host: " .. reason)
    Net.problem = reason
    ticksSinceJoin, heldTicks = nil, 0
    UEHelpers.GetKismetSystemLibrary():ExecuteConsoleCommand(LocalPlayer.world(), "disconnect", LocalPlayer.controller())
end

-- "host" and "join" mean nothing has started yet.
function Net.status()
    if Net.isClientCopy() then
        return (ticksSinceJoin or Net.isConnectedToHost()) and "joining" or "join"
    end
    if ticksSinceHost then return "hostWait" end
    local world = LocalPlayer.world()
    return world:IsValid() and world.NetDriver:IsValid() and "hosting" or "host"
end

return Net

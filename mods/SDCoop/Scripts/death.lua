-- The joiner's death. The game's own death code was written for one player and takes the HOST's player away when the joiner dies.
-- So the host keeps the joiner's real health here. The game's own number is only used to measure each hit: it rests at 90, and what a hit
-- takes off is subtracted from the real health, then it goes back to 90. (The game limits it to 100 on every hit, so it cannot be higher.)
-- When the real health is used up, the joiner leaves their items in the game's own death box and comes back next to the host.
local Wire = require("wire")
local LocalPlayer = require("localplayer")
local Items = require("items")
local Personal = require("personal")
local Stamina = require("stamina")
local out, guarded = Wire.logger("SDDeath")

local Death = {}
local BOX = "Container_DeadPlayerLoot_C"
local REST_AT = 0.9         -- part of the maximum, leaves room to measure healing as well
local HEALTH_BAR = "/Game/Inventory/BP_Ingame.BP_Ingame_C:UpdateHealth"
local HEALING = "/Game/Blueprints/Components/MedicalComponent.MedicalComponent_C:IncreaseHealth"
local WATCH_MS = 30
local SAFE_SECONDS = 4      -- no damage for this long after coming back
local BOX_SECONDS = 6       -- how long to wait for the box to be filled
local joiner, armed, down = nil, false, nil
local hostPawn, hostController, rescued = nil, nil, false
local real, lastSent, healingHooked, hits = nil, nil, false, 0
local shownHealth, hooked, writing, firstShown = nil, false, false, false

local function boxes()
    local found = {}
    for _, box in ipairs(FindAllOf(BOX) or {}) do
        if box:IsValid() and not box:GetFullName():find("Default__", 1, true) then found[box:GetFullName()] = box end
    end
    return found
end

local function protect(pawn, on)
    pawn.bCanBeDamaged = not on
    pawn.MedicalComponent["CanTakeDamage?"] = not on
end

local function restingHealth(medical) return medical.MaxHealth * REST_AT end

-- Injuries: the switch on the health component, and the message with which the game ends it on the joiner's screen.
local INJURIES = {{"Bleed?", "Event_TimeToStopBleed"}, {"HeavyBleed?", "Event_TimeToStopHeavyBleed"},
    {"BrokenBone?", "Event_TimeToStopBrokenBone"}, {"Infection?"}, {"RadiationSickness?"}}
local INJURY_TIMERS = {"Bleed", "HeavyBleed", "Infection", "InfectionDamage", "Time_Bleed", "Time_HeavyBleed", "Time_BrokenBone"}

local function injuriesOf(pawn)
    local list = {}
    for _, injury in ipairs(INJURIES) do if pawn.MedicalComponent[injury[1]] then list[#list + 1] = injury[1] end end
    return #list > 0 and table.concat(list, " ") or "none"
end

local function cure(pawn)
    local medical = pawn.MedicalComponent
    out("injuries before coming back: " .. injuriesOf(pawn))
    for _, injury in ipairs(INJURIES) do
        if medical[injury[1]] then
            guarded("cure " .. injury[1], function()
                if injury[1] == "Infection?" then medical:InfectionState(true) end
                medical[injury[1]] = false
                if injury[2] then medical[injury[2]](medical) end
            end)
        end
    end
    guarded("injury timers", function()
        local system = StaticFindObject("/Script/Engine.Default__KismetSystemLibrary")
        for _, name in ipairs(INJURY_TIMERS) do system:K2_ClearTimer(medical, name) end
    end)
    guarded("infection and radiation", function()
        medical.InfectionAmount = 0
        local radiation = pawn.RadiationComponent
        radiation:StopRadiation()
        radiation.CurrentRadiation = 0
    end)
    Wire.send("SDCURED")
end

Wire.on("SDCURED", function()
    guarded("cured", function()
        local pawn = LocalPlayer.pawn()
        local medical = pawn.MedicalComponent
        out("injuries on this screen before: " .. injuriesOf(pawn))
        for _, injury in ipairs(INJURIES) do
            if medical[injury[1]] then
                medical[injury[1]] = false
                medical["OnRep_" .. injury[1]](medical)
            end
        end
        Stamina.refill(pawn)
        Personal.clearIcons()
    end)
end)

local function sendHealth()
    local text = string.format("%.0f", math.max(0, real))
    if text == lastSent then return end
    lastSent = text
    Wire.send("SDHEALTH " .. text)
end

-- Takes over from the game's own number, once for each character.
local function takeOver(pawn)
    local medical = pawn.MedicalComponent
    if medical.Health <= 0 then return end
    real, hits = medical.Health, 0
    medical.Health = restingHealth(medical)
    out(string.format("keeping the joiner's health here, starting at %.1f of %.0f", real, medical.MaxHealth))
end

-- The joiner's copy never changes its own number, so the host sends the real one and the bar always shows that.
local showHealth
Wire.on("SDHEALTH", function(text)
    shownHealth = tonumber(text)
    guarded("show health", showHealth)
end)

local function steadyBar(widget, shown)
    if not firstShown then
        firstShown = true
        out(string.format("the game first wrote %.2f to the health bar", shown))
    end
    if writing or not shownHealth or Wire.role() ~= "join" or math.abs(shown - shownHealth) < 0.5 then return end
    writing = true
    local ok, err = pcall(function() widget:UpdateHealth(shownHealth) end)
    writing = false
    if not ok then error(err) end
end

function showHealth()
    if not hooked and StaticFindObject(HEALTH_BAR):IsValid() then
        hooked = true
        RegisterHook(HEALTH_BAR, function(context, health)
            guarded("health bar", function() steadyBar(context:get(), health:get()) end)
        end)
    end
    if not shownHealth or shownHealth == lastSent then return end
    lastSent = shownHealth
    out(string.format("own health bar set to %.0f", shownHealth))
    for _, widget in ipairs(FindAllOf("BP_Ingame_C") or {}) do
        if widget:IsValid() and widget:IsInViewport() then widget:UpdateHealth(shownHealth) end
    end
end

local function moveTo(pawn, x, y, z)
    pawn:K2_SetActorLocation({X = x, Y = y, Z = z}, false, {}, true)
end

-- The items stay with the joiner until the box is seen to hold them, so a failed drop never loses anything.
local function emptyInto(box, pawn)
    local inBox = Items.read(box)
    local component, moved, kept = pawn.BP_JigMultiplayer, 0, 0
    for _, item in ipairs(Items.list(pawn)) do
        if (inBox[item.path] or 0) >= item.count then
            inBox[item.path] = inBox[item.path] - item.count
            component:SERVER_RequestRemoveItem(component, item.uid, item.count, true)
            moved = moved + 1
        else
            kept = kept + 1
        end
    end
    out(string.format("*** THE JOINER DROPPED THEIR ITEMS *** %d dropped, %d not in the box and kept, %d still carried",
        moved, kept, #Items.list(pawn)))
end

-- The host's character, or nil while the host is dead.
local function livingHost()
    local host = LocalPlayer.pawn()
    if Wire.isCharacter(host) and not host["PlayerDead?"] then return host end
    return nil
end

local function bringBack(pawn, host)
    local pos, angle = host:K2_GetActorLocation(), math.rad(host:K2_GetActorRotation().Yaw + 90)
    down.x, down.y, down.z = pos.X + 200 * math.cos(angle), pos.Y + 200 * math.sin(angle), pos.Z + 50
    down.waiting, down.seconds = false, 0
    moveTo(pawn, down.x, down.y, down.z)
    Wire.send(string.format("SDBACK %.0f %.0f %.0f", down.x, down.y, down.z))
end

local function goDown(pawn)
    local health = real
    protect(pawn, true)
    guarded("cure", function() cure(pawn) end)
    real = pawn.MedicalComponent.MaxHealth
    pawn.MedicalComponent.Health = restingHealth(pawn.MedicalComponent)
    sendHealth()
    Stamina.refill(pawn)
    armed = false
    local at = pawn:K2_GetActorLocation()
    down = {seconds = 0, boxes = boxes(), dropped = #Items.list(pawn) == 0}
    out(string.format("*** THE JOINER WENT DOWN *** at %.1f health, X=%.0f Y=%.0f Z=%.0f, carrying %d items", health, at.X, at.Y, at.Z,
        #Items.list(pawn)))
    if not down.dropped then guarded("drop items", function() pawn:SpawnDeadPlayerLoot() end) end
    guarded("bring back", function()
        local host = livingHost()
        if host then return bringBack(pawn, host) end
        -- Nothing can hurt the joiner meanwhile. The game removes their character when the host respawns, then coop.lua makes a new one.
        down.waiting = true
        out("*** THE HOST IS DEAD TOO, the joiner waits here, unhurt, until the host is back ***")
    end)
end

-- The joiner's copy moves its own character too, because it normally decides where that character stands.
Wire.on("SDBACK", function(text)
    guarded("come back", function()
        local x, y, z = text:match("^(%-?%d+) (%-?%d+) (%-?%d+)$")
        if not x then return end
        moveTo(LocalPlayer.pawn(), tonumber(x), tonumber(y), tonumber(z))
        out("*** YOU WENT DOWN *** back next to the host")
    end)
end)

local function afterDown(pawn)
    down.seconds = down.seconds + 1
    if not down.dropped then
        for name, box in pairs(boxes()) do
            if not down.boxes[name] and #Items.list(box) > 0 then
                down.dropped = true
                guarded("empty inventory", function()
                    emptyInto(box, pawn)
                    Items.saveNow(pawn)
                end)
                break
            end
        end
        if not down.dropped and down.seconds >= BOX_SECONDS then
            down.dropped = true
            out("*** NO BOX WITH ITEMS APPEARED, the joiner keeps their items ***")
        end
    end
    if down.waiting then
        local host = livingHost()
        if host then guarded("bring back", function() bringBack(pawn, host) end) end
        return
    end
    if down.seconds == 2 and down.x then
        local at = pawn:K2_GetActorLocation()
        out(string.format("the joiner is %.0f away from where they should come back",
            math.sqrt((at.X - down.x) ^ 2 + (at.Y - down.y) ^ 2)))
    end
    if down.seconds == SAFE_SECONDS then
        protect(pawn, false)
        out("the joiner can be hurt again, health " .. tostring(real))
    end
    if down.seconds == SAFE_SECONDS then out("injuries after coming back: " .. injuriesOf(pawn)) end
    if down.dropped and down.seconds >= SAFE_SECONDS then down = nil end
end

-- If one big hit killed the joiner anyway, the host gets their own character back.
local function rescueHost()
    local pawn = LocalPlayer.pawn()
    if pawn:IsValid() then
        if Wire.isCharacter(pawn) then hostPawn, hostController = pawn, LocalPlayer.controller() end
        return
    end
    if rescued or not hostPawn or not hostPawn:IsValid() or hostPawn["PlayerDead?"] then return end
    if not joiner or not joiner:IsValid() or not (joiner["PlayerDead?"] or joiner.MedicalComponent.Health <= 0) then return end
    rescued = true
    out("*** THE JOINER'S DEATH TOOK THE HOST'S PLAYER, giving it back ***")
    hostController:Possess(hostPawn)
end

local function watch()
    if not joiner or not armed or down then return end
    if not joiner:IsValid() then
        joiner = nil
        return
    end
    local medical = joiner.MedicalComponent
    local health = medical.Health
    if not real or health <= 0 or joiner["PlayerDead?"] then return end
    local rest = restingHealth(medical)
    local change = health - rest
    if math.abs(change) > 0.0001 then
        medical.Health = rest
        real = math.min(medical.MaxHealth, real + change)
        if change < -0.5 then
            hits = hits + 1
            if hits <= 60 then out(string.format("the joiner lost %.1f, %.1f left", -change, real)) end
        end
    end
    sendHealth()
    if real <= 0 then goDown(joiner) end
end

-- A big heal does not fit between the resting number and the maximum. The part that did not fit is added here.
local function watchHealing()
    if healingHooked or not StaticFindObject(HEALING):IsValid() then return end
    healingHooked = true
    RegisterHook(HEALING, function(context, amount)
        guarded("healing", function()
            if not real or down or not joiner or not joiner:IsValid() then return end
            local medical = joiner.MedicalComponent
            if context:get():GetAddress() ~= medical:GetAddress() then return end
            if medical.Health < medical.MaxHealth - 0.01 then return end
            local missed = amount:get() - (medical.MaxHealth - restingHealth(medical))
            if missed > 0 then real = math.min(medical.MaxHealth, real + missed) end
        end)
    end)
end

function Death.tick()
    local role = Wire.role()
    if role ~= "host" then
        real = nil
        if role == "join" then guarded("show health", showHealth) else shownHealth, lastSent = nil, nil end
        joiner, armed, down, hostPawn, hostController, rescued = nil, false, nil, nil, nil, false
        return
    end
    guarded("watch healing", watchHealing)
    local _, pawn = Wire.joiner()
    if joiner and joiner:IsValid() and joiner:GetFullName() ~= pawn:GetFullName() then real, lastSent, armed, down = nil, nil, false, nil end
    joiner = pawn
    if not armed and not down then
        if not real then guarded("take over health", function() takeOver(pawn) end) end
        armed = real ~= nil
    end
    guarded("rescue host", rescueHost)
    if down then guarded("after going down", function() afterDown(pawn) end) end
end

LoopInGameThreadWithDelay(WATCH_MS, function() guarded("watch health", watch) end)

return Death

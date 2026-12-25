-- Status icons, pop-up messages, the red infection edge and the Geiger counter belong to one player only. The game was written for one
-- player and shows them on the screen of whoever sits at the computer that runs the code. So each copy removes what belongs to the
-- other player, and the host passes the joiner's on to the joiner.
local Wire = require("wire")
local LocalPlayer = require("localplayer")
local out, guarded = Wire.logger("SDPersonal")

local Personal = {}
local MEDICAL = "/Game/Blueprints/Components/MedicalComponent.MedicalComponent_C:"
local RADIATION = "/Game/Blueprints/Components/RadiationComponent.RadiationComponent_C:"
local SKILLS = "/Game/Blueprints/Components/PassiveSkillsComponent.PassiveSkillsComponent_C:"
local CHARACTER = "/Game/Blueprints/BP_PlayerCharacter.BP_PlayerCharacter_C:"
local LIBRARY = "/Game/Blueprints/GameFunctionLibrary."
local HUD = "/Game/Inventory/BP_Ingame.BP_Ingame_C:"
local POPUPS = "/Game/UI/Widgets/Notification/NotificationParentWidget.NotificationParentWidget_C:Notification"
local MESSAGE, ICON = "Message_6_EED8ECA340EFC5752E4CA6B7B32FABBE", "Icon_10_3D6D915A4220ED87F516EA92332632BD"
local COLOUR, DELAY = "IconColour_13_F2E791E94998CDA8212B52A98C4B91AA", "Delay_16_92B008734D6D9C153C318E97E966427A"
-- Functions of one player's components in which a pop-up can be made.
local SOURCES = {
    {MEDICAL, {"InfectionState", "OnRep_Bleed?", "OnRep_HeavyBleed?", "OnRep_BrokenBone?", "OnRep_Infection?", "OnRep_RadiationSickness?",
        "Event_TimeToStopBleed", "Event_TimeToStopHeavyBleed", "Event_TimeToStopBrokenBone", "Client_CreateMedUI",
        "CLIENT_RemoveMedicalEffect", "CreateNotificationUI"}},
    {RADIATION, {"IncreaseRadiation", "DecreaseRadiation", "CheckStats", "UseFilter", "UpdateFilter"}},
    {SKILLS, {"LevelUpNotification"}},
    {CHARACTER, {"CreateNotificationUI"}},
}
local SAME_MOMENT = 0.005   -- seconds, a pop-up this young was made by the function that just ended
local GEIGER_GAP = 0.4

local hooked = {}
local fresh, lastPopup = nil, nil
local effects, shown = {}, {}   -- the game's effect names seen so far, and which icons are on this screen
local ownGeigerAt, sentGeigerAt, geigerMoved = 0, 0, 0
local pawnName, lastRadiation = nil, nil

local function same(a, b) return a:GetAddress() == b:GetAddress() end

-- "mine", "other", or nil when it belongs to no player
local function whose(object)
    for _ = 1, 4 do
        if not object or not object:IsValid() then return nil end
        if Wire.isCharacter(object) then
            local mine = LocalPlayer.pawn()
            return mine:IsValid() and same(object, mine) and "mine" or "other"
        end
        local ok, owner = pcall(function() return object:GetOwner() end)
        if not ok then return nil end
        object = owner
    end
    return nil
end

local otherPawn = Wire.otherPawn

local function screens()
    local list = {}
    for _, widget in ipairs(FindAllOf("BP_Ingame_C") or {}) do
        if widget:IsValid() and widget:IsInViewport() then list[#list + 1] = widget end
    end
    return list
end

-- ---- Status icons ----
local function flagFor(effect)
    local name = effect:lower()
    if name:find("heavy", 1, true) then return "HeavyBleed?" end
    if name:find("bleed", 1, true) then return "Bleed?" end
    if name:find("bone", 1, true) then return "BrokenBone?" end
    if name:find("infect", 1, true) then return "Infection?" end
    if name:find("radiat", 1, true) then return "RadiationSickness?" end
    return nil
end

local function has(pawn, flag)
    return pawn ~= nil and pawn:IsValid() and pawn.MedicalComponent[flag] == true
end

local function setIcon(effect, on, why)
    for _, widget in ipairs(screens()) do widget:CreateMedicalUI(FName(effect), on) end
    shown[effect] = on
    out((on and "added" or "removed") .. " the " .. effect .. " icon, " .. why)
end

local function checkIcons()
    if not Wire.role() then return end
    local mine, other = LocalPlayer.pawn(), otherPawn()
    if not mine:IsValid() then return end
    for effect in pairs(effects) do
        local flag = flagFor(effect)
        if flag then
            if shown[effect] and not has(mine, flag) and has(other, flag) then
                setIcon(effect, false, "it belongs to the other player")
            elseif not shown[effect] and has(mine, flag) then
                setIcon(effect, true, "it was missing")
            end
        end
    end
end

-- After injuries were ended, or for a new character on the same screen.
function Personal.clearIcons()
    guarded("clear icons", function()
        local mine = LocalPlayer.pawn()
        for effect, on in pairs(shown) do
            local flag = flagFor(effect)
            if on and flag and not has(mine, flag) then setIcon(effect, false, "it is over") end
        end
    end)
end

local function learn(effect)
    if effects[effect] then return end
    effects[effect] = true
    out("effect name " .. effect .. " goes with " .. tostring(flagFor(effect)))
    if Wire.role() == "host" then Wire.send("SDEFFECT " .. effect) end
end
Wire.on("SDEFFECT", function(effect) learn(effect) end)

-- ---- Pop-up messages ----
local function popupMade(parent)
    fresh = nil
    local count = parent.VerticalBox_31:GetChildrenCount()
    if count == 0 then return end
    local child = parent.VerticalBox_31:GetChildAt(count - 1)
    if not child:IsValid() or child:GetFullName() == lastPopup then return end
    lastPopup = child:GetFullName()
    fresh = {widget = child, at = os.clock()}
end

local function claim(source)
    local popup = fresh
    if not popup then return end
    if os.clock() - popup.at > SAME_MOMENT or not popup.widget:IsValid() then
        fresh = nil
        return
    end
    local owner = whose(source)
    if not owner then return end
    fresh = nil
    if owner == "mine" then return end
    local details = popup.widget.NotificationDetailsStruct
    local text, colour, icon = details[MESSAGE]:ToString(), details[COLOUR], details[ICON]
    popup.widget:RemoveFromParent()
    out("took the other player's message off this screen: " .. text)
    if Wire.role() ~= "host" then return end
    local path = icon:IsValid() and icon:GetFullName():match("^%S+ (.+)$") or "none"
    Wire.send(string.format("SDNOTE %.1f %.2f %.2f %.2f %.2f %s %s", details[DELAY], colour.R, colour.G, colour.B, colour.A, path, text))
end

-- The game itself drops a message that is already on the screen, so this never shows one twice.
Wire.on("SDNOTE", function(message)
    guarded("show message", function()
        local delay, r, g, b, a, path, text = message:match("^(%-?[%d.]+) (%-?[%d.]+) (%-?[%d.]+) (%-?[%d.]+) (%-?[%d.]+) (%S+) (.+)$")
        if not text then return end
        local icon = path ~= "none" and StaticFindObject(path) or CreateInvalidObject()
        if path ~= "none" and not icon:IsValid() then
            LoadAsset(path)
            icon = StaticFindObject(path)
        end
        StaticFindObject(LIBRARY .. "Default__GameFunctionLibrary_C"):CreateNotificationUI(FText(text), icon,
            {R = tonumber(r), G = tonumber(g), B = tonumber(b), A = tonumber(a)}, tonumber(delay), false, LocalPlayer.pawn())
        out("showed the message from the host: " .. text)
    end)
end)

-- ---- Geiger counter ----
local function silence(component)
    local sound = component.Geiger
    if sound:IsValid() and sound:IsPlaying() then
        sound:Stop()
        return true
    end
    return false
end

local function geiger(component)
    local owner = whose(component)
    if owner == "mine" then
        ownGeigerAt = os.clock()
    elseif owner == "other" then
        silence(component)
        if Wire.role() == "host" and os.clock() - sentGeigerAt > GEIGER_GAP then
            sentGeigerAt = os.clock()
            geigerMoved = geigerMoved + 1
            if geigerMoved == 1 then out("*** THE JOINER'S GEIGER COUNTER now plays on the joiner's side ***") end
            Wire.send("SDGEIGER")
        end
    end
end

Wire.on("SDGEIGER", function()
    guarded("geiger", function()
        -- This copy already plays it by itself.
        if os.clock() - ownGeigerAt < 1.5 and geigerMoved == 0 then return end
        geigerMoved = geigerMoved + 1
        local component = LocalPlayer.pawn().RadiationComponent
        component:UpdateGeiger()
        if geigerMoved == 1 then
            out("*** GEIGER COUNTER from the host, playing here: " .. tostring(component.Geiger:IsValid() and component.Geiger:IsPlaying()) .. " ***")
        end
    end)
end)

-- ---- Watching the game ----
local function hook(path, body)
    if hooked[path] or not StaticFindObject(path):IsValid() then return end
    hooked[path] = true
    RegisterHook(path, function(...)
        local arguments = table.pack(...)
        guarded(path:match("[^:]+$"), function()
            if Wire.role() then body(table.unpack(arguments, 1, arguments.n)) end
        end)
    end)
end

local function watch()
    hook(HUD .. "CreateMedicalUI", function(_, effect, adding)
        local name = effect:get():ToString()
        shown[name] = adding:get()
        learn(name)
        ExecuteInGameThreadWithDelay(50, function() guarded("check icons", checkIcons) end)
    end)
    hook(POPUPS, function(context) popupMade(context:get()) end)
    hook(LIBRARY .. "GameFunctionLibrary_C:CreateNotificationUI", function(_, _, _, _, _, _, source) claim(source:get()) end)
    for _, group in ipairs(SOURCES) do
        for _, name in ipairs(group[2]) do
            hook(group[1] .. name, function(context)
                local component = context:get()
                claim(component)
                -- The red edge of the screen, started by the other player's infection.
                if name == "OnRep_Infection?" and whose(component) == "other" and not has(LocalPlayer.pawn(), "Infection?") then
                    for _, widget in ipairs(screens()) do widget:PlayAnimationReverse(widget.InfectionAnim, 100.0, false) end
                end
            end)
        end
    end
    hook(RADIATION .. "UpdateGeiger", function(context) geiger(context:get()) end)
end

local function logRadiation(mine, other)
    local function text(pawn)
        if not pawn or not pawn:IsValid() then return "none" end
        local radiation = pawn.RadiationComponent
        return string.format("%.0f%s%s", radiation.CurrentRadiation, radiation.InRadArea and " in a zone" or "",
            radiation.Geiger:IsValid() and radiation.Geiger:IsPlaying() and " ticking" or "")
    end
    local now = "radiation of this player " .. text(mine) .. ", of the other " .. text(other)
    if now ~= lastRadiation then out(now) end
    lastRadiation = now
end

function Personal.tick()
    if not Wire.role() then
        effects, fresh, geigerMoved, lastRadiation = {}, nil, 0, nil
        return
    end
    guarded("watch", watch)
    local mine, other = LocalPlayer.pawn(), otherPawn()
    if not mine:IsValid() then return end
    if pawnName ~= mine:GetFullName() then
        pawnName = mine:GetFullName()
        Personal.clearIcons()
    end
    guarded("icons", checkIcons)
    guarded("radiation", function() logRadiation(mine, other) end)
    -- In case the sound was started some other way.
    if other and other:IsValid() then guarded("geiger", function()
        if silence(other.RadiationComponent) and Wire.role() == "host" then Wire.send("SDGEIGER") end
    end) end
end

return Personal

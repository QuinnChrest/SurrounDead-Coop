-- The joiner's season, weather, date and time follow the host.
-- The host sends the weather it really has. The joiner sets it through the weather system's own manual overrides.
local Wire = require("wire")
local LocalPlayer = require("localplayer")
local Coop = require("coop")
local SkyReport = require("skyreport")
local out, guarded = Wire.logger("SDWorld")

local World = {}
local SKY, WEATHER = "Ultra_Dynamic_Sky_C", "Ultra_Dynamic_Weather_C"
-- Every value that has a "- Manual Override" switch, in the order they are sent.
local VALUES = {"Cloud Coverage", "Rain", "Snow", "Wind Intensity", "Thunder/Lightning", "Fog", "Dust",
    "Material Wetness", "Material Snow Coverage", "Material Dust Coverage"}
local TIME = "Time of Day"
local MAX_CLOCK_DRIFT = 10 -- the game's day is 2400 long
local ticks = 0

-- The snow and wetness that are really drawn come from this table of numbers, not from the weather state.
local TABLE = "/Game/UltraDynamicSky/Materials/Weather/UltraDynamicWeather_Parameters.UltraDynamicWeather_Parameters"
local names = nil
local sentValues, wantedValues = {}, {}
local written, fights = {}, {}
local lastMaps, describedBefore = nil, false

-- The joiner's copy can have two weather systems at once, so everything here works on all of them.
local function findAll(class)
    local found = {}
    for _, actor in ipairs(FindAllOf(class) or {}) do
        if actor:IsValid() and not actor:GetFullName():find("Default__", 1, true) then found[#found + 1] = actor end
    end
    return found
end

local function find(class)
    return findAll(class)[1]
end

local function describe(sky, weather)
    local state = weather["Local Weather State"]
    return string.format("time=%.0f date=%d-%d-%d season=%.2f mode=%s snowing=%.1f snow on ground=%.2f rain=%.1f clouds=%.1f",
        sky[TIME], sky.Year, sky.Month, sky.Day, weather.Season, tostring(weather["Season Mode"]),
        state.Snow, state["Material Snow Coverage"], state.Rain, state["Cloud Coverage"])
end

local function materials()
    return StaticFindObject("/Script/Engine.Default__KismetMaterialLibrary"), StaticFindObject(TABLE)
end

local function tableNames(collection)
    if not names then
        local found = {}
        for i = 1, #collection.ScalarParameters do found[i] = collection.ScalarParameters[i].ParameterName:ToString() end
        names = found
        out("the drawn weather table has " .. #names .. " numbers")
    end
    return names
end

-- On the host: sends the numbers that changed, and everything again now and then.
local function sendTable(everything)
    local library, collection = materials()
    if not collection:IsValid() then return end
    local world, line = LocalPlayer.world(), ""
    for i, name in ipairs(tableNames(collection)) do
        local value = library:GetScalarParameterValue(world, collection, FName(name))
        if everything or not sentValues[i] or math.abs(sentValues[i] - value) > 0.005 then
            sentValues[i] = value
            local entry = string.format(" %d:%.4f", i, value)
            if #line + #entry > 90 then
                Wire.send("SDTABLE" .. line)
                line = ""
            end
            line = line .. entry
        end
    end
    if line ~= "" then Wire.send("SDTABLE" .. line) end
end

-- On the joiner: keeps the table equal to the host's. The menu scene leaves its snow behind in it, and the joiner's own weather
-- does not refresh it. A number that something else keeps changing back is left alone, because fighting over it makes the picture flicker.
local MAX_FIGHTS = 3
local function applyTable()
    local library, collection = materials()
    if not collection:IsValid() then return end
    local world, corrected = LocalPlayer.world(), {}
    for i, name in ipairs(tableNames(collection)) do
        local wanted = wantedValues[i]
        if wanted and not name:find("Time", 1, true) and (fights[i] or 0) < MAX_FIGHTS then
            local value = library:GetScalarParameterValue(world, collection, FName(name))
            if written[i] and math.abs(value - written[i]) > 0.005 then
                fights[i] = (fights[i] or 0) + 1
                if fights[i] == MAX_FIGHTS then out("  something else controls " .. name .. ", leaving it alone") end
            end
            if math.abs(value - wanted) > 0.005 and (fights[i] or 0) < MAX_FIGHTS then
                library:SetScalarParameterValue(world, collection, FName(name), wanted)
                if not written[i] then corrected[#corrected + 1] = string.format("%s %.2f to %.2f", name, value, wanted) end
                written[i] = library:GetScalarParameterValue(world, collection, FName(name))
            end
        end
    end
    if #corrected > 0 then out("drawn weather corrected: " .. table.concat(corrected, ", ")) end
end

-- Written to the log, to show what still differs.
local function compareTable()
    local library, collection = materials()
    if not collection:IsValid() or next(wantedValues) == nil then return end
    local world, different = LocalPlayer.world(), {}
    for i, name in ipairs(tableNames(collection)) do
        local wanted = wantedValues[i]
        if wanted and not name:find("Time", 1, true) then
            local value = library:GetScalarParameterValue(world, collection, FName(name))
            if math.abs(value - wanted) > 0.05 then
                different[#different + 1] = string.format("%s %.2f (host %.2f)", name, value, wanted)
            end
        end
    end
    out("  drawn weather that differs from the host: " .. (#different > 0 and table.concat(different, ", ") or "none"))
end

-- Which maps this copy has loaded, written when it changes.
local function logMaps()
    local lines = {}
    for _, level in ipairs(FindAllOf("LevelStreaming") or {}) do
        if level:IsValid() and not level:GetFullName():find("Default__", 1, true) then
            lines[#lines + 1] = string.format("  map %s in %s loaded=%s visible=%s", level:GetWorldAssetPackageFName():ToString(),
                level:GetFName():ToString(), tostring(level:IsLevelLoaded()), tostring(level:IsLevelVisible()))
        end
    end
    local text = table.concat(lines, "\n")
    if text == lastMaps then return end
    lastMaps = text
    out(#lines .. " streamed maps:")
    for _, line in ipairs(lines) do out(line) end
end

Wire.on("SDTABLE", function(text)
    for index, value in text:gmatch("(%d+):(%-?%d+%.%d+)") do wantedValues[tonumber(index)] = tonumber(value) end
end)

local function sendWorld(sky, weather)
    local state, parts = weather["Local Weather State"], {}
    for _, name in ipairs(VALUES) do parts[#parts + 1] = string.format("%.2f", state[name]) end
    Wire.send(string.format("SDTIME %.1f %d %d %d %.3f", sky[TIME], sky.Year, sky.Month, sky.Day, weather.Season))
    Wire.send("SDWEATHER " .. table.concat(parts, " "))
end

Wire.on("SDTIME", function(text)
    guarded("set time", function()
        local time, year, month, day, season = text:match("^(%S+) (%d+) (%d+) (%d+) (%S+)$")
        time, season = tonumber(time), tonumber(season)
        if not time or not season then return end
        for _, sky in ipairs(findAll(SKY)) do
            for name, value in pairs({Year = tonumber(year), Month = tonumber(month), Day = tonumber(day)}) do
                if sky[name] ~= value then sky[name] = value end
            end
            if math.abs(sky[TIME] - time) > MAX_CLOCK_DRIFT then sky[TIME] = time end
        end
        for _, weather in ipairs(findAll(WEATHER)) do
            if math.abs(weather.Season - season) > 0.01 then weather.Season = season end
        end
    end)
end)

Wire.on("SDWEATHER", function(text)
    guarded("set weather", function()
        local values = {}
        for value in text:gmatch("%S+") do values[#values + 1] = tonumber(value) end
        if #values ~= #VALUES then return end
        local all = findAll(WEATHER)
        if not describedBefore then
            describedBefore = true
            local sky = find(SKY)
            for _, weather in ipairs(all) do out("before following the host: " .. describe(sky, weather)) end
        end
        for number, weather in ipairs(all) do
            guarded("set weather " .. number, function()
                local manual = weather["Manual Weather State"]
                if not manual:IsValid() then error("this weather has no manual state") end
                for i, name in ipairs(VALUES) do
                    manual[name] = values[i]
                    if not weather[name .. " - Manual Override"] then weather[name .. " - Manual Override"] = true end
                end
            end)
        end
    end)
end)

-- The game removes the main menu's map when you load a save, but not when you join someone. The menu has its own snowy
-- weather and sky, which then cover the real ones. So the joiner removes it, once the real map is showing.
local MENU_MAP = "/Game/Levels/MainMenu"
local menuMapWait, menuMapGone = 0, false

-- Removing that map while the game is still building the health bars and hotbar stops them from appearing, so wait for them.
local HUD = "BP_Ingame_C"
local HUD_SETTLE, HUD_LIMIT, HUD_RECHECK = 2, 15, 5
local hudSeen, hudWait, hudCheck = 0, 0, nil

local function hasHud()
    for _, widget in ipairs(Coop.topWidgets()) do
        if widget:GetClass():GetFName():ToString() == HUD then return true end
    end
    return false
end

local function hudIsReady()
    hudWait = hudWait + 1
    if hasHud() then hudSeen = hudSeen + 1 end
    if hudWait == HUD_LIMIT and hudSeen == 0 then out("the HUD never appeared, going on without it") end
    return hudSeen >= HUD_SETTLE or hudWait >= HUD_LIMIT
end

-- A few seconds after the map is gone: is the HUD still there? If not, asks the game to add it, once.
local function checkHud()
    if not hudCheck then return end
    hudCheck = hudCheck - 1
    if hudCheck == 0 then
        if hasHud() then
            local count = 0
            for _, widget in ipairs(Coop.topWidgets()) do
                if widget:GetClass():GetFName():ToString() == HUD then count = count + 1 end
            end
            out("the HUD is there, " .. count .. " on screen")
        else
            out("*** THE HUD IS MISSING, asking the game to add it ***")
            LocalPlayer.pawn():Client_AddUI()
            hudCheck = -HUD_RECHECK
        end
    elseif hudCheck == -2 * HUD_RECHECK then
        out("the HUD is there after asking: " .. tostring(hasHud()))
        hudCheck = nil
    end
    if hudCheck == 0 then hudCheck = nil end
end

local function removeMenuMap()
    local menuMap, realMapShown = nil, false
    for _, level in ipairs(FindAllOf("LevelStreaming") or {}) do
        if level:IsValid() and not level:GetFullName():find("Default__", 1, true) then
            if level:GetWorldAssetPackageFName():ToString() == MENU_MAP then
                if level:IsLevelLoaded() then menuMap = level end
            elseif level:IsLevelLoaded() and level:IsLevelVisible() then
                realMapShown = true
            end
        end
    end
    menuMapGone = menuMap == nil
    if not menuMap then
        if menuMapWait > 0 then
            out("*** THE MENU MAP IS GONE after " .. menuMapWait .. " seconds ***")
            hudCheck = HUD_RECHECK
        end
        menuMapWait = 0
        return
    end
    if not realMapShown or (menuMapWait == 0 and not hudIsReady()) then return end
    menuMapWait = menuMapWait + 1
    if menuMapWait % 10 == 1 then
        out("the main menu's map is still loaded, removing it")
        menuMap:SetShouldBeVisible(false)
        menuMap:SetShouldBeLoaded(false)
    end
end

-- The sky and the weather are linked to each other, and the sky reads its fog and clouds through that link. When both maps were
-- loaded the real ones could be linked to the menu's, which leaves the menu's fog behind. So link the real ones to each other.
local SKY_TO_WEATHER, WEATHER_TO_SKY = "Ultra Dynamic Weather", "UltraDynamicSky"
local MAX_LINKS = 3
local links, rebuildIn = 0, nil

local function real(class)
    for _, actor in ipairs(findAll(class)) do
        if not actor:GetFullName():find(MENU_MAP, 1, true) then return actor end
    end
end

local function linkName(object)
    return object:IsValid() and object:GetFullName() or "nothing"
end

local function linkSky()
    local sky, weather = real(SKY), real(WEATHER)
    if not sky or not weather or links >= MAX_LINKS then return end
    local toWeather, toSky = linkName(sky[SKY_TO_WEATHER]), linkName(weather[WEATHER_TO_SKY])
    if toWeather == weather:GetFullName() and toSky == sky:GetFullName() then return end
    links = links + 1
    out("*** RECONNECTING THE SKY AND THE WEATHER *** the sky used " .. toWeather .. ", the weather used " .. toSky)
    sky[SKY_TO_WEATHER] = weather
    weather[WEATHER_TO_SKY] = sky
    weather["Initialize Weather"](weather, sky)
    sky["Hard Reset Cache"](sky)
    rebuildIn = 3
end

-- Lets the sky set itself up again from its corrected numbers, once.
local function rebuildSky()
    if not rebuildIn then return end
    rebuildIn = rebuildIn - 1
    if rebuildIn > 0 then return end
    rebuildIn = nil
    local sky = real(SKY)
    if not sky then return end
    sky["Full Reconstruction at Runtime"](sky)
    out("*** THE SKY WAS SET UP AGAIN ***")
end

-- The sky's own numbers, sent by the host in this order, in case the link alone does not correct them.
local SKY_VALUES = {"Fog", "Weather Fog", "Cloud Coverage", "Weather Cloud Coverage", "Dust Amount", "Weather Dust Amount"}
local skyWrites = {}

local function describeSky(sky)
    local parts = {}
    for _, name in ipairs(SKY_VALUES) do parts[#parts + 1] = string.format("%s=%.2f", name, sky[name]) end
    local fog = sky.HeightFog
    if fog:IsValid() then parts[#parts + 1] = string.format("fog density=%.5f falloff=%.4f", fog.FogDensity, fog.FogHeightFalloff) end
    return table.concat(parts, " ") .. " linked to " .. linkName(sky[SKY_TO_WEATHER])
end

local function sendSky(sky)
    local parts = {}
    for _, name in ipairs(SKY_VALUES) do parts[#parts + 1] = string.format("%.2f", sky[name]) end
    Wire.send("SDSKY " .. table.concat(parts, " "))
end

-- Where on Earth the sky pretends to be, which decides how the sun moves.
Wire.on("SDSUN", function(text)
    guarded("set sun", function()
        local latitude, longitude = text:match("^(%-?[%d.]+) (%-?[%d.]+)$")
        local sky = real(SKY)
        if not latitude or not sky then return end
        latitude, longitude = tonumber(latitude), tonumber(longitude)
        if math.abs(sky.Latitude - latitude) < 0.001 and math.abs(sky.Longitude - longitude) < 0.001 then return end
        out(string.format("sun place %.2f %.2f to %.2f %.2f", sky.Latitude, sky.Longitude, latitude, longitude))
        sky.Latitude, sky.Longitude = latitude, longitude
    end)
end)

Wire.on("SDSKY", function(text)
    guarded("set sky", function()
        local sky, values = real(SKY), {}
        for value in text:gmatch("%S+") do values[#values + 1] = tonumber(value) end
        if not menuMapGone or not sky or #values ~= #SKY_VALUES then return end
        local corrected = {}
        for i, name in ipairs(SKY_VALUES) do
            if math.abs(sky[name] - values[i]) > 0.05 and (skyWrites[i] or 0) < MAX_FIGHTS then
                skyWrites[i] = (skyWrites[i] or 0) + 1
                corrected[#corrected + 1] = string.format("%s %.2f to %.2f", name, sky[name], values[i])
                sky[name] = values[i]
            elseif math.abs(sky[name] - values[i]) <= 0.05 then
                skyWrites[i] = 0
            end
        end
        if #corrected > 0 then
            out("sky corrected: " .. table.concat(corrected, ", "))
            sky["Hard Reset Cache"](sky)
        end
    end)
end)

function World.tick()
    local role = Wire.role()
    if not role then
        ticks = 0
        menuMapWait, menuMapGone = 0, false
        hudSeen, hudWait, hudCheck = 0, 0, nil
        written, fights = {}, {}
        links, skyWrites, rebuildIn = 0, {}, nil
        sentValues, wantedValues, lastMaps, describedBefore = {}, {}, nil, false
        return
    end
    ticks = ticks + 1
    if role == "join" then guarded("remove menu map", removeMenuMap) end
    -- A replacement character has no menu map to remove, but its HUD needs the same check.
    if role == "join" and ticks == HUD_RECHECK and menuMapGone and not hudCheck then hudCheck = 1 end
    if role == "join" then guarded("check HUD", checkHud) end
    if role == "join" and menuMapGone then guarded("link sky", linkSky) end
    if role == "join" then guarded("rebuild sky", rebuildSky) end
    if ticks == 30 then guarded("sky report", SkyReport.write) end
    guarded("drawn weather", function()
        if role == "host" then
            if ticks % 2 == 1 then sendTable(ticks % 10 == 1) end
        elseif menuMapGone then
            applyTable()
        end
    end)
    guarded("world", function()
        if role == "host" and ticks % 2 == 0 then
            local sky, weather = find(SKY), find(WEATHER)
            if sky and weather then
                sendWorld(sky, weather)
                sendSky(sky)
                Wire.send(string.format("SDSUN %.4f %.4f", sky.Latitude, sky.Longitude))
            end
        end
        if ticks % 15 == 5 then
            local skies = findAll(SKY)
            logMaps()
            for _, sky in ipairs(skies) do out("sky " .. sky:GetFullName() .. " role=" .. sky:GetLocalRole() .. " " .. describeSky(sky)) end
            for _, weather in ipairs(findAll(WEATHER)) do
                out("weather " .. weather:GetFullName() .. " role=" .. weather:GetLocalRole())
                if skies[1] then out("  " .. describe(skies[1], weather)) end
            end
            if role == "join" then compareTable() end
        end
    end)
end

return World

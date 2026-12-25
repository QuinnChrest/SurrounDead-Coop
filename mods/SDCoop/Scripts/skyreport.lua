-- Writes every number of the sky, fog and weather to a file, 30 seconds after joining, so the two copies can be compared.
local Net = require("net")

local SkyReport = {}
local ACTORS = {"Ultra_Dynamic_Sky_C", "Ultra_Dynamic_Weather_C"}
local COMPONENTS = {"ExponentialHeightFogComponent", "SkyAtmosphereComponent", "VolumetricCloudComponent", "SkyLightComponent",
    "DirectionalLightComponent", "PostProcessComponent", "LocalFogVolumeComponent"}
local VOLUMES = {"PostProcessVolume"}
local COLLECTIONS = {"/Game/UltraDynamicSky/Materials/Material_Functions/UDS_VolumetricClouds_MPC.UDS_VolumetricClouds_MPC",
    "/Game/UltraDynamicSky/Particles/UDW_WeatherParticle_Parameters.UDW_WeatherParticle_Parameters"}
local SETTINGS = {"r.Fog", "r.VolumetricFog", "r.VolumetricCloud", "r.SkyAtmosphere", "r.VolumetricFog.GridPixelSize", "r.PostProcessAAQuality",
    "sg.ShadowQuality", "sg.PostProcessQuality", "sg.EffectsQuality", "sg.GlobalIlluminationQuality", "sg.ViewDistanceQuality"}
local SIMPLE = {DoubleProperty = true, FloatProperty = true, IntProperty = true, BoolProperty = true, ByteProperty = true, EnumProperty = true}

local function describe(file, object)
    local label = object:GetFullName():gsub("_%d%d%d%d%d%d%d%d%d%d", "")
    file:write("== " .. label .. "\n")
    local class, rows = object:GetClass(), {}
    while class and class:IsValid() do
        class:ForEachProperty(function(property)
            pcall(function()
                local name, kind = property:GetFName():ToString(), property:GetClass():GetFName():ToString()
                if SIMPLE[kind] then
                    local value = object[name]
                    if type(value) == "number" then value = string.format("%.4f", value) end
                    rows[#rows + 1] = label .. " | " .. name .. " = " .. tostring(value)
                end
            end)
        end)
        local parent = class:GetSuperStruct()
        if not parent or not parent:IsValid() or parent:GetFullName() == class:GetFullName() then break end
        class = parent
    end
    table.sort(rows)
    for _, row in ipairs(rows) do file:write(row .. "\n") end
end

function SkyReport.write()
    local path = Net.savedDir() .. "SDCoopSky.txt"
    local file = assert(io.open(path, "w"))
    local ok, err = pcall(function()
        for _, group in ipairs({ACTORS, COMPONENTS, VOLUMES}) do
            for _, class in ipairs(group) do
                for _, object in ipairs(FindAllOf(class) or {}) do
                    local name = object:IsValid() and object:GetFullName() or "Default__"
                    if not name:find("Default__", 1, true) and not name:find("_GEN_VARIABLE", 1, true) then describe(file, object) end
                end
            end
        end
        local system = StaticFindObject("/Script/Engine.Default__KismetSystemLibrary")
        for _, name in ipairs(SETTINGS) do file:write("setting " .. name .. " = " .. tostring(system:GetConsoleVariableFloatValue(name)) .. "\n") end
        local library, world = StaticFindObject("/Script/Engine.Default__KismetMaterialLibrary"), require("localplayer").world()
        for _, path2 in ipairs(COLLECTIONS) do
            local collection = StaticFindObject(path2)
            for i = 1, collection:IsValid() and #collection.ScalarParameters or 0 do
                local name = collection.ScalarParameters[i].ParameterName:ToString()
                file:write(path2:match("[^.]+$") .. " | " .. name .. " = "
                    .. string.format("%.4f", library:GetScalarParameterValue(world, collection, FName(name))) .. "\n")
            end
        end
    end)
    file:close()
    if not ok then error(err) end
    print("[SDWorld] sky report written to " .. path .. "\n")
end

return SkyReport

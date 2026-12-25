-- Sounds. The game plays most of them only in the copy that runs the code, so the joiner misses what the host's zombies and world do.
-- Each copy reports the sounds it starts near the other player. The other copy plays a sound only if it did not already play it itself.
-- Also stops the main menu's music, which otherwise goes on in the joiner's game.
local Wire = require("wire")
local LocalPlayer = require("localplayer")
local Creatures = require("creatures")
local Net = require("net")
local out, guarded = Wire.logger("SDSound")

local Sounds = {}
local STATICS = "/Script/Engine.GameplayStatics:"
local FROM_HOST = 1
local HEARD, SAME_PLACE = 7000, 600       -- how far away sounds are shared, and how close two reports are the same sound
local WAIT_MS, SAME_TIME = 200, 1.2       -- time for a copy to play the sound by itself first
local MIN_GAP, PER_SECOND = 0.08, 20
local LONGEST_MS = 12000                  -- a shared sound that repeats forever is stopped after this
local USELESS = 10                        -- a sound the other copy always plays itself is no longer sent
local CUE_MS, CUE_AGAIN, CUE_MATCH = 200, 4.0, 400

local hooked, applying, broken = false, false, false
local otherAt = nil                       -- where the other player is, refreshed once a second
local ids, nextId, known, parts = {}, 1, {}, {}
local recent, lastSent, muted, repeats = {}, {}, {}, {}
local sentThisSecond, sent, played, skipped = 0, 0, 0, 0
local near, cues, cuesSent, cuesPlayed = {}, {}, 0, 0

local function fly(a, b) return math.sqrt((a.X - b.X) ^ 2 + (a.Y - b.Y) ^ 2 + (a.Z - b.Z) ^ 2) end

-- The sky's own weather and grass sounds run in each copy by themselves.
local SKY = "^/Game/UltraDynamicSky/"

local function pathOf(object)
    if not object or not object:IsValid() then return nil end
    return object:GetFullName():match("^%S+ (/Game/.+)$")
end

-- ---- Names ----
-- A message holds about 90 characters and sound names can be longer. So a name is sent once in parts, and then only its number.
local PART = 55
local function idFor(path)
    if ids[path] then return ids[path] end
    local id = nextId
    ids[path], nextId = id, nextId + 1
    local total = math.ceil(#path / PART)
    for i = 1, total do Wire.send(string.format("SDSNDA %d %d %d %s", id, i, total, path:sub((i - 1) * PART + 1, i * PART))) end
    return id
end

Wire.on("SDSNDA", function(text)
    local id, index, total, part = text:match("^(%d+) (%d+) (%d+) (.+)$")
    if not id then return end
    id, index, total = tonumber(id), tonumber(index), tonumber(total)
    if index == 1 then parts[id] = {} end
    if not parts[id] then return end
    parts[id][index] = part
    if #parts[id] == total then known[id], parts[id] = table.concat(parts[id]), nil end
end)

local function load(id)
    local path = known[id]
    if not path then return nil end
    local object = StaticFindObject(path)
    if not object:IsValid() then
        LoadAsset(path)
        object = StaticFindObject(path)
    end
    return object:IsValid() and object or nil
end

-- ---- Single sounds ----
local function heard(sound, at, volume, pitch, attenuation)
    if applying or not otherAt then return end
    local path = pathOf(sound)
    if not path or path:find(SKY) then return end
    local now = os.clock()
    recent[path] = recent[path] or {}
    table.insert(recent[path], {time = now, at = at})
    if muted[path] or fly(at, otherAt) > HEARD or sentThisSecond >= PER_SECOND then return end
    if lastSent[path] and now - lastSent[path] < MIN_GAP then return end
    lastSent[path] = now
    sentThisSecond = sentThisSecond + 1
    sent = sent + 1
    local shape = pathOf(attenuation)
    Wire.send(string.format("SDSND %d %.0f %.0f %.0f %.2f %.2f %d", idFor(path), at.X, at.Y, at.Z, volume, pitch, shape and idFor(shape) or 0))
end

local function playedHere(path, at)
    for _, entry in ipairs(recent[path] or {}) do
        if os.clock() - entry.time < SAME_TIME and fly(entry.at, at) < SAME_PLACE then return true end
    end
    return false
end

Wire.on("SDSND", function(text)
    local id, x, y, z, volume, pitch, shape = text:match("^(%d+) (%-?%d+) (%-?%d+) (%-?%d+) ([%d.]+) ([%d.]+) (%d+)$")
    if not id then return end
    id, shape = tonumber(id), tonumber(shape)
    local at = {X = tonumber(x), Y = tonumber(y), Z = tonumber(z)}
    ExecuteInGameThreadWithDelay(WAIT_MS, function()
        guarded("play sound", function()
            local path = known[id]
            if not path or not LocalPlayer.pawn():IsValid() then return end
            if playedHere(path, at) then
                skipped = skipped + 1
                repeats[id] = (repeats[id] or 0) + 1
                if repeats[id] == USELESS then Wire.send("SDSNDX " .. id) end
                return
            end
            repeats[id] = 0
            local sound = load(id)
            if not sound then return end
            applying = true
            local ok, result = pcall(function()
                return StaticFindObject("/Script/Engine.Default__GameplayStatics"):SpawnSoundAtLocation(LocalPlayer.world(), sound, at,
                    {Pitch = 0, Yaw = 0, Roll = 0}, tonumber(volume), tonumber(pitch), 0.0,
                    shape > 0 and load(shape) or CreateInvalidObject(), CreateInvalidObject(), true)
            end)
            applying = false
            if not ok then error(result) end
            played = played + 1
            if played == 1 then out("*** FIRST SOUND FROM THE OTHER COPY PLAYED *** " .. path) end
            ExecuteInGameThreadWithDelay(LONGEST_MS, function()
                pcall(function() if result:IsValid() and result:IsPlaying() then result:Stop() end end)
            end)
        end)
    end)
end)

Wire.on("SDSNDX", function(text)
    for path, id in pairs(ids) do
        if id == tonumber(text) then muted[path] = true end
    end
end)

local function value(param) return param and param:get() or nil end
local function place(param)
    local at = value(param)
    return {X = at.X, Y = at.Y, Z = at.Z}
end

local function listen()
    hooked = true
    -- The background music and nature sounds are chosen by each copy for its own player.
    local function isBackground(world)
        local source = value(world)
        return source and source:IsValid() and source:GetClass():GetFName():ToString():find("Audio", 1, true) ~= nil
    end
    local function atPlace(_, world, sound, at, _, volume, pitch, _, shape)
        if not otherAt or applying then return end
        guarded("sound", function()
            if not isBackground(world) then heard(value(sound), place(at), value(volume), value(pitch), value(shape)) end
        end)
    end
    RegisterHook(STATICS .. "PlaySoundAtLocation", atPlace)
    RegisterHook(STATICS .. "SpawnSoundAtLocation", atPlace)
    RegisterHook(STATICS .. "SpawnSoundAttached", function(_, sound, parent, _, _, _, _, _, volume, pitch, _, shape)
        if not otherAt or applying then return end
        guarded("attached sound", function()
            local at = value(parent):K2_GetComponentLocation()
            heard(value(sound), {X = at.X, Y = at.Y, Z = at.Z}, value(volume), value(pitch), value(shape))
        end)
    end)
    out("listening for sounds")
end

-- ---- Zombie voices ----
-- A zombie's growl is a sound source on its own body, so the joiner's copy of the same zombie plays it and it moves along.
local function watchCues()
    for key, zombie in pairs(near) do
        if zombie:IsValid() then
            local cue, state = zombie.Zombie_Cue, cues[key]
            local path = cue:IsValid() and cue:IsPlaying() and pathOf(cue.Sound) or nil
            local at = zombie:K2_GetActorLocation()
            if path and (not state or state.path ~= path or os.clock() - state.time > CUE_AGAIN) then
                Wire.send(string.format("SDCUE %d %.0f %.0f %.0f", idFor(path), at.X, at.Y, at.Z))
                cues[key] = {path = path, time = os.clock()}
                cuesSent = cuesSent + 1
            elseif not path and state then
                Wire.send(string.format("SDCUEX %.0f %.0f %.0f", at.X, at.Y, at.Z))
                cues[key] = nil
            end
        end
    end
end

local function sentZombie(x, y, z)
    return Creatures.nearest(tonumber(x), tonumber(y), tonumber(z), CUE_MATCH, function(creature)
        return creature:GetLocalRole() == FROM_HOST and creature.Zombie_Cue ~= nil and creature.Zombie_Cue:IsValid()
    end)
end

Wire.on("SDCUE", function(text)
    guarded("zombie voice", function()
        local id, x, y, z = text:match("^(%d+) (%-?%d+) (%-?%d+) (%-?%d+)$")
        if not id then return end
        local zombie, sound = sentZombie(x, y, z), load(tonumber(id))
        if not zombie or not sound then return end
        local cue = zombie.Zombie_Cue
        if cue:IsPlaying() then return end
        if pathOf(cue.Sound) ~= known[tonumber(id)] then cue:SetSound(sound) end
        cue:Play(0.0)
        cuesPlayed = cuesPlayed + 1
        if cuesPlayed == 1 then out("*** FIRST ZOMBIE VOICE PLAYED *** playing=" .. tostring(cue:IsPlaying()) .. " " .. known[tonumber(id)]) end
    end)
end)

Wire.on("SDCUEX", function(text)
    guarded("end zombie voice", function()
        local x, y, z = text:match("^(%-?%d+) (%-?%d+) (%-?%d+)$")
        local zombie = x and sentZombie(x, y, z)
        if zombie and zombie.Zombie_Cue:IsPlaying() then zombie.Zombie_Cue:Stop() end
    end)
end)

local function findNear()
    near = {}
    for _, zombie in ipairs(Creatures.all(Creatures.ZOMBIE)) do
        if not Creatures.isDead(zombie) and fly(zombie:K2_GetActorLocation(), otherAt) < HEARD then near[zombie:GetFullName()] = zombie end
    end
    for key in pairs(cues) do if not near[key] then cues[key] = nil end end
end

-- ---- Menu music ----
-- Music that plays at the main menu is remembered. Whatever of it still plays once the joiner is in the world is stopped.
local menuSounds, menuCount, joinedFor = {}, 0, 0

local function playing()
    local list = {}
    for _, component in ipairs(FindAllOf("AudioComponent") or {}) do
        if component:IsValid() and component:IsPlaying() and not component:GetFullName():find("LongdownValley", 1, true) then
            local path = pathOf(component.Sound)
            if path then list[#list + 1] = {component = component, path = path} end
        end
    end
    return list
end

local function rememberMenu()
    for _, item in ipairs(playing()) do
        if item.path:find("/Music/", 1, true) and not menuSounds[item.path] then
            menuSounds[item.path], menuCount = true, menuCount + 1
            out("plays at the main menu: " .. item.path)
        end
    end
end

local function stopMenuMusic()
    joinedFor = joinedFor + 1
    if joinedFor > 15 and joinedFor % 10 ~= 0 then return end
    local others = {}
    for _, item in ipairs(playing()) do
        if menuSounds[item.path] then
            item.component:Stop()
            out("*** STOPPED THE MENU'S MUSIC *** " .. item.path .. ", still playing: " .. tostring(item.component:IsPlaying()))
        elseif #others < 12 then
            others[#others + 1] = item.path:match("[^.]+$")
        end
    end
    if joinedFor == 15 then
        out(menuCount .. " sounds were known from the menu. Playing now: " .. (#others > 0 and table.concat(others, ", ") or "none"))
    end
end

local ticks = 0
function Sounds.tick()
    local role = Wire.role()
    if not role then
        otherAt, near, cues = nil, {}, {}
        ids, nextId, known, parts, recent, lastSent, muted, repeats = {}, 1, {}, {}, {}, {}, {}, {}
        ticks = 0
        if not LocalPlayer.pawn():IsValid() and not Net.isConnectedToHost() then
            joinedFor = 0
            guarded("menu sounds", rememberMenu)
        end
        return
    end
    ticks = ticks + 1
    if role == "join" then guarded("menu music", stopMenuMusic) end
    if not hooked then guarded("listen", listen) end
    sentThisSecond = 0
    guarded("other player", function()
        local other = Wire.otherPawn()
        local at = other and other:IsValid() and other:K2_GetActorLocation()
        otherAt = at and {X = at.X, Y = at.Y, Z = at.Z} or nil
    end)
    for path, list in pairs(recent) do
        for i = #list, 1, -1 do if os.clock() - list[i].time > SAME_TIME * 2 then table.remove(list, i) end end
        if #list == 0 then recent[path] = nil end
    end
    if role == "host" and otherAt then guarded("find zombies", findNear) end
    if ticks % 20 == 0 then
        out(string.format("sounds sent %d, played %d, already played here %d. Zombie voices sent %d, played %d", sent, played, skipped, cuesSent, cuesPlayed))
    end
end

LoopInGameThreadWithDelay(CUE_MS, function()
    if next(near) ~= nil and otherAt then guarded("watch zombie voices", watchCues) end
end)

return Sounds

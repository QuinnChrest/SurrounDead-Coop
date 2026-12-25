-- Keeps the joiner's items on the host exactly as they are: wear, attachments, loaded magazines and slots.
-- The inventory can save one container, with everything nested in it, to a file with a name of our choice, and load it again. Those two are
-- used here. Its plain "save everything" is NOT used: that one writes into the host's own player save.
-- Every save is read back and counted before it is trusted. items.lua keeps a simple list as well, in case this does not work.
local Wire = require("wire")
local LocalPlayer = require("localplayer")
local Net = require("net")
local out, guarded = Wire.logger("SDKeep")

local Keep = {}
local ITEMS = "ContainerItems_16_16E3D87B4C0AC5D6C9C861B96B5ABA8B"
local INFO = "ItemInfo_25_937A083B4BD3D9B590E0A69C76A4F6F7"
local ID = "ItemID_28_01CA27D84AF7D1014D9E2E83894C1848"
local COUNT = "Count_8_DD79AF2A46126A338C8DCCB4616D91CD"
local CONTAINER_UID = "ReplicationUID_23_EB27D09649B6E02591DCA98708B06332"
local PICKUP = "PickupRef_20_A3E97763428AC84AF4DBB8A56CFAC657"
local USER = 0
local broken = false      -- set for the rest of the session when a check fails, so the simple list is used instead

local function statics() return StaticFindObject("/Script/Engine.Default__GameplayStatics") end
local function key(uid) return uid.A .. "." .. uid.B .. "." .. uid.C .. "." .. uid.D end
local function manifestName(id) return Net.savedDir() .. "SDCoopKept_" .. id .. ".txt" end
local function slotName(id, set, position) return string.format("SDCoop_%s_%s_%d", id, set, position) end

-- How many different items, and how many pieces, a list of containers holds.
local function tally(containers)
    local entries, pieces = 0, 0
    for c = 1, #containers do
        local items = containers[c][ITEMS]
        for i = 1, #items do
            if items[i][INFO][ID]:IsValid() then
                entries = entries + 1
                pieces = pieces + math.max(1, items[i][INFO][COUNT])
            end
        end
    end
    return entries, pieces
end

-- The places of the main containers (pockets, weapon slots, clothes and so on) that hold something. The game counts them from 0.
local function filledPositions(component)
    local filled, byUid = {}, {}
    local containers, main = component.MainJigContainers, component.MainContainersIDs
    for c = 1, #containers do
        local items, has = containers[c][ITEMS], false
        for i = 1, #items do has = has or items[i][INFO][ID]:IsValid() end
        byUid[key(containers[c][CONTAINER_UID])] = has
    end
    for p = 1, #main do
        if byUid[key(main[p])] then filled[#filled + 1] = p - 1 end
    end
    return filled
end

local function readManifest(id)
    local file = io.open(manifestName(id), "r")
    if not file then return nil end
    local set, entries, pieces = (file:read("l") or ""):match("^kept ([ab]) (%d+) (%d+)$")
    local positions = {}
    for line in file:lines() do positions[#positions + 1] = tonumber(line) end
    file:close()
    if not set then return nil end
    return {set = set, entries = tonumber(entries), pieces = tonumber(pieces), positions = positions}
end

-- Returns true when everything the joiner carries is safely in the files.
function Keep.save(pawn, id)
    if broken then return false end
    local done = false
    guarded("save", function()
        local component = pawn.BP_JigMultiplayer
        local entries, pieces = tally(component.MainJigContainers)
        local old = readManifest(id)
        local set = old and old.set == "a" and "b" or "a"
        local positions, savedEntries, savedPieces = filledPositions(component), 0, 0
        for _, position in ipairs(positions) do
            local name = slotName(id, set, position)
            Wire.callWithResults(component, "Save One Jig ContainerByIndex", name, USER, position)
            local kept = statics():LoadGameFromSlot(name, USER)
            if not kept:IsValid() then error("nothing was saved for place " .. position) end
            local e, p = tally(kept.JigContainers)
            savedEntries, savedPieces = savedEntries + e, savedPieces + p
        end
        local after = tally(component.MainJigContainers)
        if after ~= entries or savedEntries ~= entries or savedPieces ~= pieces then
            broken = true
            out(string.format("*** EXACT SAVING DOES NOT WORK *** carried %d (%d pieces), saved %d (%d pieces), carried after saving %d. Using the simple list",
                entries, pieces, savedEntries, savedPieces, after))
            return
        end
        local file = assert(io.open(manifestName(id), "w"))
        file:write(string.format("kept %s %d %d\n", set, entries, pieces))
        for _, position in ipairs(positions) do file:write(position .. "\n") end
        file:close()
        done = true
    end)
    return done
end

-- Loading may put the container's number at the end of the list. The list's order decides which slot is which, so it is put back.
local function replace(component, name, position)
    local main, before = component.MainContainersIDs, {}
    for p = 1, #main do
        local uid = main[p]
        before[p] = {A = uid.A, B = uid.B, C = uid.C, D = uid.D}
    end
    local kept = statics():LoadGameFromSlot(name, USER)
    if not kept:IsValid() then error("the file for place " .. position .. " is missing") end
    Wire.callWithResults(component, "ReplaceLoadJigComponentByIndex", name, USER, position)
    main = component.MainContainersIDs
    if #main ~= #before then error("place " .. position .. " changed the number of containers from " .. #before .. " to " .. #main) end
    local known, fresh, moved = {}, nil, false
    for p = 1, #before do known[key(before[p])] = true end
    for p = 1, #main do
        local uid = main[p]
        if not known[key(uid)] then fresh = {A = uid.A, B = uid.B, C = uid.C, D = uid.D} end
    end
    if fresh then before[position + 1] = fresh end
    for p = 1, #main do
        local uid, wanted = main[p], before[p]
        if key(uid) ~= key(wanted) then
            uid.A, uid.B, uid.C, uid.D = wanted.A, wanted.B, wanted.C, wanted.D
            moved = true
        end
    end
    return moved
end

function Keep.forget(id)
    if readManifest(id) then
        os.remove(manifestName(id))
        out("removed the exact save, the simple list is used")
    end
end

function Keep.has(id)
    local manifest = readManifest(id)
    return not broken and manifest ~= nil and #manifest.positions > 0
end

-- Puts the kept containers back. items.lua then compares with its list and adds whatever is missing.
function Keep.load(pawn, id)
    local manifest = readManifest(id)
    if broken or not manifest or #manifest.positions == 0 then return false end
    local ok = guarded("load", function()
        local component, reordered = pawn.BP_JigMultiplayer, 0
        for _, position in ipairs(manifest.positions) do
            if replace(component, slotName(id, manifest.set, position), position) then reordered = reordered + 1 end
        end
        local entries, pieces = tally(component.MainJigContainers)
        out(string.format("*** ITEMS PUT BACK AS THEY WERE *** %d of %d (%d of %d pieces) in %d places, order corrected %d times",
            entries, manifest.entries, pieces, manifest.pieces, #manifest.positions, reordered))
        -- The joiner's own copy asks for its inventory again, the same request it makes when it gets a character.
        Wire.send("SDITEMS")
        ExecuteInGameThreadWithDelay(4000, function()
            guarded("check worn items", function()
                if not pawn:IsValid() or pawn:IsActorBeingDestroyed() then return end
                local with, without = 0, 0
                local containers = pawn.BP_JigMultiplayer.MainJigContainers
                for c = 1, #containers do
                    local items = containers[c][ITEMS]
                    for i = 1, #items do
                        if items[i][PICKUP]:IsValid() then with = with + 1 else without = without + 1 end
                    end
                end
                out(string.format("items that exist in the world, as worn or held: %d, only in the inventory: %d. Weapon in hand slots: first=%s second=%s sidearm=%s melee=%s",
                    with, without, tostring(pawn["PrimaryWeaponEquipped?"]), tostring(pawn["SecondaryWeaponEquipped?"]),
                    tostring(pawn["SidearmWeaponEquipped?"]), tostring(pawn["MeleeWeaponEquipped?"])))
            end)
        end)
    end)
    if not ok then
        broken = true
        Keep.forget(id)
    end
    return ok
end

Wire.on("SDITEMS", function()
    guarded("ask for items", function()
        local component = LocalPlayer.pawn().BP_JigMultiplayer
        component:SERVER_RequestData(component)
        out("asked the host for the inventory that was put back")
    end)
end)

return Keep

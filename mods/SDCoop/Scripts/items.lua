-- Keeps the joiner's items on the host, next to their character, and gives them back when they return.
-- keep.lua saves them exactly as they are. The list made here holds only which items and how many, and fills in whatever is missing.
local Wire = require("wire")
local Look = require("look")
local Net = require("net")
local Keep = require("keep")
local out, guarded = Wire.logger("SDItems")

local Items = {}
local ITEMS = "ContainerItems_16_16E3D87B4C0AC5D6C9C861B96B5ABA8B"
local ID = "ItemID_28_01CA27D84AF7D1014D9E2E83894C1848"
local INFO = "ItemInfo_25_937A083B4BD3D9B590E0A69C76A4F6F7"
local COUNT = "Count_8_DD79AF2A46126A338C8DCCB4616D91CD"
local UID = "UniqueServerID_37_C49AE0DA449ACAE3BE4633A263303B68"
local JIG = "/Game/JigSInventory/Jigsaw/Components/BP_JigComponent.BP_JigComponent_C:"
local WAIT, SAVE_EVERY, KEEP_EVERY = 8, 10, 30   -- wear changes without the list changing, so the exact state is also saved by time
local SLOT = "SlotIndex_6_8ED1F34A4AF1D565616883B80192E3DD"
local ticks, restored, lastText, lootHooked = 0, false, nil, false
local lastPlaces, sinceKept = nil, 0

local function fileName(id)
    return Net.savedDir() .. "SDCoopItems_" .. id .. ".txt"
end

-- Every item an actor carries or holds: its path, how many, and its own id.
function Items.list(pawn)
    local list = {}
    local containers = pawn.BP_JigMultiplayer.MainJigContainers
    for c = 1, #containers do
        local items = containers[c][ITEMS]
        for i = 1, #items do
            local info = items[i][INFO]
            local item = info[ID]
            if item:IsValid() then
                local uid = items[i][UID]
                list[#list + 1] = {path = item:GetFullName():match("^%S+ (.+)$"), count = math.max(1, info[COUNT]),
                    uid = {A = uid.A, B = uid.B, C = uid.C, D = uid.D}}
            end
        end
    end
    return list
end

-- item path -> how many, and the order they were found in
local function readItems(pawn)
    local counts, order = {}, {}
    for _, item in ipairs(Items.list(pawn)) do
        if not counts[item.path] then
            counts[item.path] = 0
            order[#order + 1] = item.path
        end
        counts[item.path] = counts[item.path] + item.count
    end
    return counts, order
end
Items.read = readItems

-- A new character starts with a few items. Those that are in the kept inventory too would come double, so they go first.
local function removeStartingItems(pawn, id)
    local file = io.open(fileName(id), "r")
    if not file then return end
    local kept, component = {}, pawn.BP_JigMultiplayer
    for line in file:lines() do
        local path = line:match("^%d+ (/.+)$")
        if path then kept[path] = true end
    end
    file:close()
    for _, item in ipairs(Items.list(pawn)) do
        if kept[item.path] then component:SERVER_RequestRemoveItem(component, item.uid, item.count, true) end
    end
end

local function restore(pawn, id)
    local file = io.open(fileName(id), "r")
    if not file then
        out("no saved items for this joiner")
        return
    end
    local have = readItems(pawn)
    local given, failed = 0, 0
    for line in file:lines() do
        local count, path = line:match("^(%d+) (/.+)$")
        -- Items they already have, such as starting items, are not given twice.
        local missing = count and tonumber(count) - (have[path] or 0) or 0
        if missing > 0 then
            local item = StaticFindObject(path)
            if not item:IsValid() then
                LoadAsset(path)
                item = StaticFindObject(path)
            end
            local ok = item:IsValid() and guarded("give item", function()
                -- "true" drops the item at their feet if there is no room.
                Wire.callWithResults(pawn.BP_JigMultiplayer, "AddNewItemSomewhere", item, missing, CreateInvalidObject(), 0, true, FName("None"))
            end)
            if ok then given = given + 1 else failed = failed + 1 end
        end
    end
    file:close()
    if failed > 0 then error(failed .. " kinds of items could not be given back, so the saved list is left alone") end
    out("*** GAVE BACK " .. given .. " KINDS OF ITEMS ***")
end

-- Which item is in which place, to notice when something was only moved.
local function places(pawn)
    local parts = {}
    local containers = pawn.BP_JigMultiplayer.MainJigContainers
    for c = 1, #containers do
        local items = containers[c][ITEMS]
        for i = 1, #items do
            local uid = items[i][UID]
            parts[#parts + 1] = c .. ":" .. items[i][SLOT] .. ":" .. uid.A .. uid.D .. ":" .. items[i][INFO][COUNT]
        end
    end
    return table.concat(parts, " ")
end

local function keepExact(pawn, id)
    sinceKept = sinceKept + SAVE_EVERY
    local now = places(pawn)
    if now == lastPlaces and sinceKept < KEEP_EVERY then return end
    if Keep.save(pawn, id) then
        if now ~= lastPlaces then out("saved the joiner's items exactly as they are") end
        lastPlaces, sinceKept = now, 0
    else
        -- An old exact save would not match the simple list any more.
        Keep.forget(id)
    end
end

local function save(pawn, id)
    local counts, order = readItems(pawn)
    local lines = {}
    for _, path in ipairs(order) do lines[#lines + 1] = counts[path] .. " " .. path end
    local text = table.concat(lines, "\n")
    if text == lastText then return end
    local file = assert(io.open(fileName(id), "w"))
    file:write(text .. "\n")
    file:close()
    lastText = text
    out("saved the joiner's items on the host: " .. #order .. " kinds")
end

-- Right after items were dropped, so a replacement character does not get them back as well.
function Items.saveNow(pawn)
    local id = Look.playerId()
    if id and restored then
        guarded("save items", function() save(pawn, id) end)
        guarded("save exact items", function() keepExact(pawn, id) end)
    end
end

-- Loot goes through the game's own network calls. These lines show in each copy's log whether they arrive.
local function watchLoot()
    if lootHooked or not StaticFindObject(JIG .. "SERVER_RequestData"):IsValid() then return end
    lootHooked = true
    for _, name in ipairs({"SERVER_RequestData", "CLIENT_ContainerDataResponse", "SERVER_ForwardInteract",
        "SERVER_RequestMoveItemToAnotherComp", "SERVER_RequestEquipActorToContainer", "SERVER_RequestAddActorToContainer",
        "CLIENT_RequestAddActorToContainerFAILED", "SERVER_RequestDropItem"}) do
        RegisterHook(JIG .. name, function() out("loot call " .. name) end)
    end
end

local blocked = false
function Items.tick()
    local role = Wire.role()
    if not role then
        ticks, restored, lastText, blocked = 0, false, nil, false
        lastPlaces, sinceKept = nil, 0
        return
    end
    guarded("watch loot", watchLoot)
    if role ~= "host" then return end
    ticks = ticks + 1
    local id = Look.playerId()
    local _, pawn = Wire.joiner()
    if not id or ticks < WAIT then return end
    if not restored then
        restored = true
        guarded("put back items", function()
            if Keep.has(id) then
                removeStartingItems(pawn, id)
                Keep.load(pawn, id)
            end
        end)
        -- Adds what is still missing, which is everything if the exact way did not work.
        blocked = not guarded("give back items", function() restore(pawn, id) end)
    elseif not blocked and not pawn["PlayerDead?"] and ticks % SAVE_EVERY == 0 then
        guarded("save items", function() save(pawn, id) end)
        guarded("save exact items", function() keepExact(pawn, id) end)
    end
end

return Items

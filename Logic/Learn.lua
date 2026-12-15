-- Supplyline - records where you loot tracked reagents (fills gaps in public data, e.g. new Forever items).
local _, ns = ...
local D = ns.Data

local MAX_SPOTS = 60   -- per item per map

local function isSecret(v) return issecretvalue and issecretvalue(v) end

local function guidSource(guid)
    if not guid or isSecret(guid) or type(guid) ~= "string" then return nil end
    local kind, _, _, _, _, id = strsplit("-", guid)
    id = tonumber(id)
    if not id then return nil end
    if kind == "Creature" or kind == "Vehicle" then return "npc", id end
    if kind == "GameObject" then return "obj", id end
    return nil
end

local function playerSpot()
    local map = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player")
    if not map or isSecret(map) then return nil end
    local pos = C_Map.GetPlayerMapPosition and C_Map.GetPlayerMapPosition(map, "player")
    if not pos then return map end
    local x, y = pos:GetXY()
    if not x or isSecret(x) then return map end
    return map, x, y
end

local function record(itemID, kind, id, map, x, y)
    local db = SupplylineDB.learned
    local e = db[itemID]; if not e then e = {}; db[itemID] = e end
    if kind then
        e[kind] = e[kind] or {}
        e[kind][id] = (e[kind][id] or 0) + 1
    end
    if map and x and y then
        e.pos = e.pos or {}
        local packed = e.pos[map] or ""
        if #packed / 6 < MAX_SPOTS then
            local token = string.format("%03d%03d", math.min(999, math.floor(x * 1000 + 0.5)), math.min(999, math.floor(y * 1000 + 0.5)))
            -- skip spots within ~1% of a recorded one
            local near = false
            for _, p in ipairs(ns.DecodePoints(packed)) do
                if math.abs(p[1] - x) < 0.01 and math.abs(p[2] - y) < 0.01 then near = true break end
            end
            if not near then e.pos[map] = packed .. token end
        end
    end
end

local function onLoot()
    if not SupplylineDB or not SupplylineDB.learn then return end
    local n = GetNumLootItems and GetNumLootItems() or 0
    if n == 0 then return end
    local fishing = IsFishingLoot and IsFishingLoot()
    local map, x, y = playerSpot()
    for slot = 1, n do
        local link = GetLootSlotLink(slot)
        local itemID = link and not isSecret(link) and tonumber(link:match("item:(%d+)"))
        if itemID and D.items[itemID] then
            if fishing then
                record(itemID, "fish", map or 0, map, x, y)
            else
                local kind, id = guidSource((GetLootSourceInfo(slot)))
                record(itemID, kind, id, map, x, y)
            end
        end
    end
end

local ev = CreateFrame("Frame")
ev:RegisterEvent("LOOT_OPENED")
ev:SetScript("OnEvent", function()
    local ok, err = pcall(onLoot)
    if not ok and ns.debug then geterrorhandler()(err) end
end)


function ns.ExportLearned()
    local L = SupplylineDB and SupplylineDB.learned
    if not L or not next(L) then
        ns.Print("No learned spots saved yet.")
        return
    end
    local lines = { "-- Supplyline Learned Spots Export", "SupplylineLearnedExport = {" }
    for itemID, rec in pairs(L) do
        local name = (ns.ItemName and ns.ItemName(itemID)) or tostring(itemID)
        lines[#lines + 1] = string.format("  [%d] = { -- %s", itemID, name)
        if rec.pos then
            for mapID, pts in pairs(rec.pos) do
                if type(pts) == "string" and #pts > 0 then
                    lines[#lines + 1] = string.format("    [%d] = %q, -- %s", mapID, pts, ns.ZoneName(mapID))
                end
            end
        end
        lines[#lines + 1] = "  },"
    end
    lines[#lines + 1] = "}"
    ns.ShowCopyBox("Export Learned Spots (Ctrl+C to copy)", table.concat(lines, "\n"))
end

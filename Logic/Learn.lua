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


----------------------------------------------------------------------------------------------------
-- Personal Run History: your last 50 finished farming runs (3+ minutes or 3+ items), newest first
----------------------------------------------------------------------------------------------------
local RUN_CAP = 50
function ns.RecordRun(run)
    if not (run and run.mapID and run.durationSec) then return end
    local h = SupplylineDB.runHistory
    if type(h) ~= "table" then h = {}; SupplylineDB.runHistory = h end
    table.insert(h, 1, run)
    for i = #h, RUN_CAP + 1, -1 do h[i] = nil end
    ns.Fire("RUNS_CHANGED")
end
function ns.RunHistory() return SupplylineDB.runHistory or {} end

----------------------------------------------------------------------------------------------------
-- Contested Zone Memory: on your routes, how often a node spot had a node versus stood empty, per zone,
-- in hourly buckets over the last 48 hours. Lots of empty spots usually means other gatherers are there.
-- Kept small: 48 buckets a zone at most, and only the 30 most recently visited zones.
----------------------------------------------------------------------------------------------------
local TRAFFIC_HOURS, TRAFFIC_ZONES = 48, 30
local prunedHour
local function hourNow() return math.floor(((time and time()) or 0) / 3600) end
local function pruneTraffic()
    local t, cutoff = SupplylineDB.zoneTraffic, hourNow() - TRAFFIC_HOURS
    local zones = {}
    for map, buckets in pairs(t) do
        if type(buckets) ~= "table" then t[map] = nil; buckets = {} end
        local newest
        for hr in pairs(buckets) do
            if hr <= cutoff then buckets[hr] = nil elseif not newest or hr > newest then newest = hr end
        end
        if newest then zones[#zones + 1] = { map = map, hr = newest } else t[map] = nil end
    end
    if #zones > TRAFFIC_ZONES then
        table.sort(zones, function(a, b) return a.hr > b.hr end)
        for i = TRAFFIC_ZONES + 1, #zones do t[zones[i].map] = nil end
    end
end
-- found: true when a node was there (you gathered it), false when the spot was empty
function ns.RecordTraffic(mapID, found)
    if not mapID then return end
    local t = SupplylineDB.zoneTraffic
    if type(t) ~= "table" then t = {}; SupplylineDB.zoneTraffic = t end
    local hr = hourNow()
    t[mapID] = t[mapID] or {}
    local b = t[mapID][hr] or { 0, 0 }
    if found then b[1] = b[1] + 1 else b[2] = b[2] + 1 end
    t[mapID][hr] = b
    if prunedHour ~= hr then prunedHour = hr; pruneTraffic() end   -- at most once an hour
end
-- nodes found and empty spots in this zone over the last 48 hours, and "high" when it looks contested:
-- at least 8 empty spots, and half or more of the spots you reached were empty
function ns.ZoneTraffic(mapID)
    local b = mapID and SupplylineDB.zoneTraffic and SupplylineDB.zoneTraffic[mapID]
    if type(b) ~= "table" then return 0, 0, nil end
    local cutoff, found, empty = hourNow() - TRAFFIC_HOURS, 0, 0
    for hr, v in pairs(b) do
        if type(hr) == "number" and hr > cutoff and type(v) == "table" then found, empty = found + (v[1] or 0), empty + (v[2] or 0) end
    end
    local high = empty >= 8 and empty / math.max(1, found + empty) >= 0.5
    return found, empty, high and "high" or nil
end

-- Supplyline - live integration with GatherMate2 and ForeverGather.
-- Their saved herb / ore / fishing spots are read in-game (never copied into Supplyline' own files)
-- and shown as extra pins for the reagents you track.
local _, ns = ...
local D = ns.Data

ns.ext = {}   -- [source] = { name, enabled }

-- node name -> reagent item IDs (handles Forever variants like "Poor Copper Vein")
local PREFIXES = { "Poor ", "Wilted ", "Stunted ", "Rich ", "Ooze Covered ", "Small ", "Lesser " }
local nameCache = {}
local function resolveName(name)
    local list = D.nodeItems[name]
    if list then return list end
    for _, p in ipairs(PREFIXES) do
        if name:sub(1, #p) == p then
            list = D.nodeItems[name:sub(#p + 1)]
            if list then return list end
        end
    end
    -- a fish caught in open water is saved under the fish's own name
    for id, it in pairs(D.items) do
        if it[1] == name then return { id } end
    end
    return false
end
local function itemsForNodeName(name)
    if type(name) ~= "string" then return nil end
    local v = nameCache[name]
    if v == nil then v = resolveName(name) or false; nameCache[name] = v end
    return v or nil
end
ns.ItemsForNodeName = itemsForNodeName

-- "ore" or "herb" for a node name, so pins from other addons get the right icon
local nodeKind
local function kindForNodeName(name)
    if type(name) ~= "string" then return nil end
    if not nodeKind then
        nodeKind = {}
        for _, obj in pairs((ns.Data and ns.Data.objs) or {}) do
            if obj[2] == "ore" or obj[2] == "herb" then nodeKind[obj[1]] = obj[2] end
        end
    end
    return nodeKind[name]
end

local function has(list, itemID)
    if not list then return false end
    for _, v in ipairs(list) do if v == itemID then return true end end
    return false
end

----------------------------------------------------------------------------------------------------
-- GatherMate2
----------------------------------------------------------------------------------------------------
local GM_TYPES = { { "Herb Gathering", "nodes", "herb" }, { "Mining", "nodes", "ore" }, { "Fishing", "fish" } }

local function gatherMate()
    if not LibStub then return nil end
    local ace = LibStub("AceAddon-3.0", true)
    local gm = ace and ace:GetAddon("GatherMate2", true)
    if gm and gm.GetNodesForZone then return gm end
end

local function gmName(gm, typ, nodeID)
    local name = D.gm2[typ] and D.gm2[typ][nodeID]       -- English name by stable node ID
    if not name and gm.GetNameForNode then
        local ok, n = pcall(gm.GetNameForNode, gm, typ, nodeID)
        if ok then name = n end
    end
    return name
end

local function gmPoints(itemID, mapID, out, filter)
    local gm = gatherMate()
    if not gm then return end
    for _, t in ipairs(GM_TYPES) do
        if filter[t[2]] then
            local ok, iter, state, init = pcall(gm.GetNodesForZone, gm, mapID, t[1], true)
            if ok and iter then
                for coord, nodeID in iter, state, init do
                    local name = gmName(gm, t[1], nodeID)
                    if has(itemsForNodeName(name), itemID) then
                        local x, y = gm:DecodeLoc(coord)
                        out[#out + 1] = { x = x, y = y, kind = t[2], sym = t[3], label = name, itemID = itemID, extra = "GatherMate2 saved spot" }
                    end
                end
            end
        end
    end
end

-- zones where GatherMate2 has spots for an item: { [mapID] = count }
local function gmZones(itemID)
    local gm = gatherMate()
    local res = {}
    if not gm or not gm.gmdbs then return res end
    for _, t in ipairs(GM_TYPES) do
        local db = gm.gmdbs[t[1]]
        if db then
            local ok = pcall(function()
                for mapID, nodes in pairs(db) do
                    if type(mapID) == "number" and type(nodes) == "table" then
                        for _, nodeID in pairs(nodes) do
                            if type(nodeID) == "number" and has(itemsForNodeName(gmName(gm, t[1], nodeID)), itemID) then
                                res[mapID] = (res[mapID] or 0) + 1
                            end
                        end
                    end
                end
            end)
        end
    end
    return res
end

----------------------------------------------------------------------------------------------------
-- ForeverGather
----------------------------------------------------------------------------------------------------
local function fgDB()
    local db = _G.ForeverGatherDB
    if type(db) == "table" then return db end
end

local function fgPoints(itemID, mapID, out, filter)
    local db = fgDB()
    if not db then return end
    if filter.nodes and type(db.nodes) == "table" and type(db.nodes[mapID]) == "table" then
        for _, n in ipairs(db.nodes[mapID]) do
            if type(n) == "table" and type(n.x) == "number" and has(itemsForNodeName(n.name), itemID) then
                out[#out + 1] = { x = n.x, y = n.y, kind = "nodes", sym = kindForNodeName(n.name), label = n.name, itemID = itemID, extra = "ForeverGather saved spot" }
            end
        end
    end
    if filter.fish and type(db.fishing) == "table" and type(db.fishing[mapID]) == "table" then
        for _, n in ipairs(db.fishing[mapID]) do
            if type(n) == "table" and type(n.x) == "number" and has(itemsForNodeName(n.name), itemID) then
                out[#out + 1] = { x = n.x, y = n.y, kind = "fish", label = n.name, itemID = itemID, extra = "ForeverGather fishing spot" }
            end
        end
    end
    -- community data package (ForeverGather_Data), when installed
    if _G.ForeverGather and _G.ForeverGather.CommunityNodes then
        local ok, list = pcall(_G.ForeverGather.CommunityNodes, mapID)
        if ok and type(list) == "table" then
            for _, n in ipairs(list) do
                local kind = n.kind == "fish" and "fish" or "nodes"
                if filter[kind] and has(itemsForNodeName(n.name), itemID) then
                    out[#out + 1] = { x = n.x, y = n.y, kind = kind, sym = kind == "nodes" and kindForNodeName(n.name) or nil, label = n.name, itemID = itemID, extra = "ForeverGather community spot" }
                end
            end
        end
    end
end

local function fgZones(itemID)
    local res = {}
    local db = fgDB()
    if not db then return res end
    for _, key in ipairs({ "nodes", "fishing" }) do
        if type(db[key]) == "table" then
            for mapID, list in pairs(db[key]) do
                if type(list) == "table" then
                    for _, n in ipairs(list) do
                        if type(n) == "table" and has(itemsForNodeName(n.name), itemID) then
                            local m = tonumber(mapID)
                            if m then res[m] = (res[m] or 0) + 1 end
                        end
                    end
                end
            end
        end
    end
    return res
end

----------------------------------------------------------------------------------------------------
-- hooks used by Sources.lua / MapPins.lua / Browser.lua
----------------------------------------------------------------------------------------------------
function ns.ExternalPins(itemID, mapID, filter, out)
    if SupplylineDB and SupplylineDB.external == false then return out end
    gmPoints(itemID, mapID, out, filter)
    fgPoints(itemID, mapID, out, filter)
    return out
end

-- { {source, {[mapID]=count}} } for the detail pane
function ns.ExternalSummary(itemID)
    local res = {}
    if SupplylineDB and SupplylineDB.external == false then return res end
    if gatherMate() then
        local z = gmZones(itemID)
        if next(z) then res[#res + 1] = { "GatherMate2", z } end
    end
    if fgDB() then
        local z = fgZones(itemID)
        if next(z) then res[#res + 1] = { "ForeverGather", z } end
    end
    return res
end

function ns.ExternalStatus()
    local parts = {}
    parts[#parts + 1] = "GatherMate2: " .. (gatherMate() and "found" or "not loaded")
    parts[#parts + 1] = "ForeverGather: " .. (fgDB() and "found" or "not loaded")
    return table.concat(parts, "   ")
end

-- refresh our pins when the other addons record a new node
ns.On("LOGIN", function()
    local gm = gatherMate()
    local AceEvent = gm and LibStub("AceEvent-3.0", true)
    if AceEvent then
        local listener = {}
        AceEvent:Embed(listener)
        listener:RegisterMessage("GatherMate2NodeAdded", function() ns.RefreshPins() end)
    end
end)

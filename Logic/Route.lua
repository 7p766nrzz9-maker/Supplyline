-- Supplyline - farming routes for gathered reagents (ore, herbs, fishing pools).
-- Builds a loop through every known node in one zone (nearest-neighbour tour improved with 2-opt), ranks zones by
-- travel, gold per hour or skill-ups, and guides you round it: an on-screen route window, minimap lines and dots,
-- the loop on the world map, and a waypoint that moves to the next node that is likely to be up.
-- Also: both gathering professions on one loop, your own gathering history, session gold per hour (TSM,
-- Auctionator, Auctioneer, Naowh or your own scans), shopping-list goals, zone level / faction warnings.
local _, ns = ...
local D = ns.Data

local Route = {}
ns.Route = Route

local MERGE_YD = 12        -- nodes closer than this are one spot
local ARRIVE_YD = 30       -- reaching a node this close counts as visiting it
local MAX_POINTS = 350     -- route size cap (denser sets are thinned)
local RANK_POINTS = 200    -- cap used while ranking zones
local VIEW_YD = 700        -- width of the "near me" route window view
local MOUNT_YPS = 11.2     -- 60% ground mount, yards per second (lap time estimate)
local GATHER_S = 5         -- seconds spent at each node (cast + loot), for estimates
local HIT_WINDOW = 25      -- seconds after reaching a node in which loot counts as "the node was there"
local YIELD = { ore = 1.8, herb = 1.6, pool = 3 }   -- items per node, for estimates
Route.YIELD = YIELD
-- share of a zone's spawn points that hold a live node or mob at any moment (other players, shared spawn pools)
local LIVE_POOL = { ore = 0.25, herb = 0.25, pool = 0.35, mob = 0.45 }
-- the auction house keeps 5% of a sale, so estimated gold an hour is what you'd actually receive
local AH_CUT = 0.95
Route.LIVE_POOL, Route.AH_CUT = LIVE_POOL, AH_CUT
local MASK = "Interface\\CHARACTERFRAME\\TempPortraitAlphaMask"
local ARROW = "Interface\\Minimap\\MinimapArrow"
-- route nodes in the source colours: gathering green, fishing blue, mobs red
local KIND_COLOR = { ore = { 0.133, 0.773, 0.369 }, herb = { 0.133, 0.773, 0.369 }, pool = { 0.231, 0.510, 0.965 }, mob = { 0.937, 0.267, 0.267 } }
local ROUTE_SOURCE = { ore = "ore", herb = "herb", pool = "fish", mob = "mobs" }   -- which source marker a route shows
-- a combo route (ore and herbs on one loop) tells them apart: ore cyan, herbs emerald
local COMBO_COLOR = { ore = { 0, 0.812, 1 }, herb = { 0.18, 0.8, 0.443 } }
Route.COMBO_COLOR = COMBO_COLOR
local function nodeColor(A, kind, fallback)
    if A and A.combo and COMBO_COLOR[kind] then return COMBO_COLOR[kind] end
    return KIND_COLOR[kind] or fallback or (ns.PIN_COLOR and ns.PIN_COLOR.nodes) or KIND_COLOR.ore
end
Route.NodeColor = nodeColor
Route.KIND_COLOR = KIND_COLOR
-- route node colours follow the map pin palette (standard or colorblind-safe)
local NODE_PIN = { ore = "nodes", herb = "nodes", pool = "fish", mob = "mobs" }
function Route.SyncPalette()
    for k, pk in pairs(NODE_PIN) do
        local c = ns.PIN_COLOR and ns.PIN_COLOR[pk]
        if c then KIND_COLOR[k] = { c[1], c[2], c[3] } end
    end
end

local function db() return SupplylineDB.route end
local function num(v)
    if v == nil then return nil end
    if issecretvalue and issecretvalue(v) then return nil end
    if type(v) ~= "number" then return nil end
    return v
end
local function now() return GetTime and GetTime() or 0 end
local function wall() return (time and time()) or (os and os.time and os.time()) or 0 end
-- remember when a node was gathered (wall clock), so respawn timers survive /reload and relog
local function remember(mapID, nd)
    local dbr = SupplylineDB and SupplylineDB.route
    if not (dbr and mapID and nd and nd.key) then return end
    dbr.seen = dbr.seen or {}
    local m = dbr.seen[mapID]; if not m then m = {}; dbr.seen[mapID] = m end
    m[nd.key] = wall() - (now() - (nd.visited or now()))
    if ns.Fire then ns.Fire("ROUTE_COOLDOWN") end
end

----------------------------------------------------------------------------------------------------
-- geometry
----------------------------------------------------------------------------------------------------
function Route.WorldSize(mapID)
    if C_Map and C_Map.GetMapWorldSize then
        local ok, w, h = pcall(C_Map.GetMapWorldSize, mapID)
        w, h = ok and num(w), ok and num(h)
        if w and h and w > 0 and h > 0 then return w, h end
    end
    return 3000, 2000
end

local function dist(a, b)
    local dx, dy = a.X - b.X, a.Y - b.Y
    return math.sqrt(dx * dx + dy * dy)
end

local function playerPos(mapID)
    if not (mapID and C_Map and C_Map.GetPlayerMapPosition) then return nil end
    local ok, pos = pcall(C_Map.GetPlayerMapPosition, mapID, "player")
    if not ok or not pos then return nil end
    local x, y = pos:GetXY()
    x, y = num(x), num(y)
    if not x or not y or (x == 0 and y == 0) then return nil end
    return x, y
end
Route.PlayerPos = playerPos

local function facing()
    if not GetPlayerFacing then return nil end
    local ok, f = pcall(GetPlayerFacing)
    return ok and num(f) or nil
end

local function keyOf(x, y) return string.format("%03d%03d", math.floor(x * 1000 + 0.5), math.floor(y * 1000 + 0.5)) end

----------------------------------------------------------------------------------------------------
-- which nodes count
----------------------------------------------------------------------------------------------------
local KIND_LINE = { ore = "ore", herb = "herb", pool = "fish" }
local function lineOf(kind) return ns.SKILL[KIND_LINE[kind] or ""] end

-- 4 orange, 3 yellow, 2 green, 1 gray (no skill-ups), 0 too high; nil = profession not known
function Route.SkillBand(kind, req)
    local line = lineOf(kind)
    local have = line and ns.PlayerSkill(line)
    if not have or not req then return nil end
    if have < req then return 0 end
    if have < req + 25 then return 4 elseif have < req + 50 then return 3 elseif have < req + 100 then return 2 end
    return 1
end
local skillBand = Route.SkillBand

local function wanted(kind, req)
    if not KIND_LINE[kind] then return false end
    local band = skillBand(kind, req)
    if band == nil then return true end
    if band == 0 and not db().includeAbove then return false end
    if db().rank == "skill" and band == 1 then return false end
    return true
end

local allNodeObjs
local function nodeObjects(itemID)
    local src = D.src[itemID]
    local out, seen, primary = {}, {}, nil
    for _, n in ipairs(src and src.nodes or {}) do
        if not seen[n[1]] and wanted(n[2], n[3]) then
            seen[n[1]] = true
            out[#out + 1] = { n[1], n[2], n[3], (n[4] and n[4] > 0) and n[4] or nil }
            primary = primary or n[2]
        end
    end
    -- both gathering professions on one loop
    if db().combine and primary and primary ~= "pool" then
        if not allNodeObjs then
            allNodeObjs = {}
            for oid, o in pairs(D.objs) do if o[2] == "ore" or o[2] == "herb" then allNodeObjs[#allNodeObjs + 1] = oid end end
        end
        for _, oid in ipairs(allNodeObjs) do
            local o = D.objs[oid]
            if not seen[oid] and o[2] ~= primary and ns.PlayerSkill(lineOf(o[2])) and wanted(o[2], o[3]) then
                seen[oid] = true
                out[#out + 1] = { oid, o[2], o[3] }
            end
        end
    end
    return out, primary
end

local objItems
local function itemsOfObject(oid)
    if not objItems then
        objItems = {}
        for id, src in pairs(D.src) do
            for _, n in ipairs(src.nodes or {}) do
                objItems[n[1]] = objItems[n[1]] or {}
                table.insert(objItems[n[1]], id)
            end
        end
    end
    return objItems[oid] or {}
end

function Route.HasNodes(itemID)
    local src = D.src[itemID]
    if not (src and src.nodes) then return false end
    for _, n in ipairs(src.nodes) do if KIND_LINE[n[2]] then return true end end
    return false
end

local function thin(pts, cap)
    local cell = MERGE_YD
    while #pts > cap do
        cell = cell * 1.4
        local g, keep = {}, {}
        for _, p in ipairs(pts) do
            local k = math.floor(p.X / cell) * 100000 + math.floor(p.Y / cell)
            if not g[k] then g[k] = true; keep[#keep + 1] = p
            elseif p.mine then g[k] = true end
        end
        pts = keep
    end
    return pts
end

local function stats(mapID)
    local s = SupplylineDB.nodeStats
    s[mapID] = s[mapID] or {}
    return s[mapID]
end

-- mobs (drops, skinning, recommended farm spots) for items that aren't gathered from nodes
local function spawnNpcs(itemID)
    local ids, seen = {}, {}
    local function add(id)
        local npc = id and D.npcs[id]
        if not npc or seen[id] then return end
        seen[id] = true
        -- never guards or town NPCs, of either faction
        if ns.IsFactionNPC(npc) then return end
        ids[#ids + 1] = id
    end
    local src = D.src[itemID]
    if src then
        for _, m in ipairs(src.mobs or {}) do add(m[1]) end
        for _, m in ipairs(src.skin or {}) do add(m[1]) end
        for _, f in ipairs(src.farm or {}) do for _, id in ipairs(f[3] or {}) do add(id) end end
    end
    local ri = D.ritems and D.ritems[itemID]
    local parts = ri and ri[10]
    if parts then for _, m in ipairs(parts.mobs or {}) do add(m[1]) end end
    return ids
end

-- can a route be farmed for this item on this map? (cheap: raw spawn count)
function Route.CanFarm(itemID, mapID)
    if not (itemID and mapID) then return false end
    local n = 0
    if Route.HasNodes(itemID) then
        for _, o in ipairs((nodeObjects(itemID))) do
            local obj = D.objs[o[1]]
            local p = obj and obj[4] and obj[4][mapID]
            if p then n = n + #p / 6 end
        end
    else
        for _, id in ipairs(spawnNpcs(itemID)) do
            local p = D.npcs[id][9] and D.npcs[id][9][mapID]
            if p then n = n + #p / 6 end
        end
    end
    return n >= 3
end

function Route.Points(itemID, mapID, cap)
    local W, H = Route.WorldSize(mapID)
    local pts, grid = {}, {}
    if not Route.HasNodes(itemID) then
        -- a mob route: every spawn point of the mobs that drop (or are skinned for) it
        local chanceOf = {}
        local src = D.src[itemID]
        for _, m in ipairs(src and src.mobs or {}) do if m[2] then chanceOf[m[1]] = math.max(chanceOf[m[1]] or 0, m[2] / 10000) end end
        for _, m in ipairs(src and src.skin or {}) do if m[2] then chanceOf[m[1]] = math.max(chanceOf[m[1]] or 0, m[2] / 10000) end end
        for _, id in ipairs(spawnNpcs(itemID)) do
            local npc = D.npcs[id]
            local packed = npc[9] and npc[9][mapID]
            if packed then
                for _, p in ipairs(ns.DecodePoints(packed)) do
                    local X, Y = p[1] * W, p[2] * H
                    local k = math.floor(X / MERGE_YD) * 100000 + math.floor(Y / MERGE_YD)
                    if not grid[k] then
                        grid[k] = true
                        pts[#pts + 1] = { x = p[1], y = p[2], X = X, Y = Y, name = npc[1], kind = "mob", key = keyOf(p[1], p[2]), chance = chanceOf[id] }
                    end
                end
            end
        end
        return thin(pts, cap or MAX_POINTS), W, H, "mob"
    end
    local function add(x, y, name, kind, skill, mine, chance, oid)
        local X, Y = x * W, y * H
        local k = math.floor(X / MERGE_YD) * 100000 + math.floor(Y / MERGE_YD)
        local g = grid[k]
        if g then if mine then g.mine = true end return end
        local p = { x = x, y = y, X = X, Y = Y, name = name, kind = kind, skill = skill, mine = mine, key = keyOf(x, y), chance = chance, oid = oid }
        grid[k] = p
        pts[#pts + 1] = p
    end
    local objs, primary = nodeObjects(itemID)
    for _, o in ipairs(objs) do
        local obj = D.objs[o[1]]
        local packed = obj and obj[4] and obj[4][mapID]
        if packed then
            local chance = o[4] and o[4] / 10000                      -- how often this node gives the item
            for _, p in ipairs(ns.DecodePoints(packed)) do add(p[1], p[2], obj[1], o[2], o[3], nil, chance, o[1]) end
        end
    end
    if db().history and #pts > 0 then
        -- your own loot spots and GatherMate2 / ForeverGather saves
        local e = SupplylineDB.learned[itemID]
        local packed = e and e.pos and e.pos[mapID]
        if packed then for _, p in ipairs(ns.DecodePoints(packed)) do add(p[1], p[2], ns.ItemName(itemID), primary, nil, true) end end
        if ns.ExternalPins then
            local ok, ext = pcall(ns.ExternalPins, itemID, mapID, { nodes = true, mobs = true, skin = true, vend = true, fish = true, learned = true }, {})
            if ok and ext then for _, p in ipairs(ext) do if p.x and p.y then add(p.x, p.y, ns.ItemName(itemID), primary, nil, true) end end end
        end
        -- drop spots you've reached many times without ever finding a node
        if db().prune then
            local st, keep = stats(mapID), {}
            for _, p in ipairs(pts) do
                local s = st[p.key]
                if p.mine or not (s and (s[1] or 0) == 0 and (s[2] or 0) >= 5) then keep[#keep + 1] = p end
            end
            if #keep >= 3 then pts = keep end
        end
    end
    pts = thin(pts, cap or MAX_POINTS)
    if db().skipIsolated and #pts >= 8 then
        local nn = {}
        for i, a in ipairs(pts) do
            local best
            for j, b in ipairs(pts) do
                if i ~= j then local d = dist(a, b); if not best or d < best then best = d end end
            end
            nn[i] = best
        end
        local sorted = {}
        for i, v in ipairs(nn) do sorted[i] = v end
        table.sort(sorted)
        local limit = math.max(350, 4 * sorted[math.floor(#sorted / 2) + 1])
        local keep = {}
        for i, p in ipairs(pts) do if p.mine or nn[i] <= limit then keep[#keep + 1] = p end end
        if #keep >= 3 then pts = keep end
    end
    return pts, W, H, primary
end

----------------------------------------------------------------------------------------------------
-- tour: nearest neighbour + 2-opt
----------------------------------------------------------------------------------------------------
local function nnTour(pts)
    local n = #pts
    local used, tour, cur = { [1] = true }, { 1 }, 1
    for _ = 2, n do
        local best, bd
        local a = pts[cur]
        for j = 1, n do
            if not used[j] then
                local d = dist(a, pts[j])
                if not bd or d < bd then best, bd = j, d end
            end
        end
        tour[#tour + 1] = best; used[best] = true; cur = best
    end
    return tour
end

local function tourLength(pts, t)
    local L = 0
    for i = 1, #t do L = L + dist(pts[t[i]], pts[t[i % #t + 1]]) end
    return L
end

local function twoOpt(pts, t, maxPass)
    local n = #t
    if n < 5 then return t end
    for _ = 1, maxPass or 25 do
        local improved = false
        for i = 1, n - 2 do
            local a = pts[t[i]]
            local b = pts[t[i + 1]]
            local dab = dist(a, b)
            for j = i + 2, n do
                if not (i == 1 and j == n) then
                    local c, e = pts[t[j]], pts[t[j % n + 1]]
                    if dist(a, c) + dist(b, e) < dab + dist(c, e) - 0.01 then
                        local lo, hi = i + 1, j
                        while lo < hi do t[lo], t[hi] = t[hi], t[lo]; lo = lo + 1; hi = hi - 1 end
                        b = pts[t[i + 1]]; dab = dist(a, b); improved = true
                    end
                end
            end
        end
        if not improved then break end
    end
    return t
end

----------------------------------------------------------------------------------------------------
-- gold per hour, zone warnings and ranking
----------------------------------------------------------------------------------------------------
local function histKey(itemID, mapID) return itemID .. ":" .. mapID .. (db().combine and ":c" or "") end

-- estimated items an hour on a zone's route, from spacing, fight or gather time, respawns and drop chance or
-- node yield. No prices involved: gold an hour is always this times a price.
function Route.EstItemsPerHour(z)
    if not (z and z.per and z.n) then return nil end
    -- only part of the spawn points are live at once: live ones sit further apart (spacing / sqrt(live)),
    -- and fewer of them come back each respawn period
    local live = LIVE_POOL[z.kind] or 1
    local spacing = z.per / math.sqrt(live)
    local cap = z.n * live * 3600 / (db().respawn or 300)
    if z.kind == "mob" then
        -- a mob route: kills an hour (travel plus about 25s a fight, capped by respawns) times the drop chance
        if not z.chance or z.chance <= 0 then return nil end
        local killsPerHour = math.min(3600 / (spacing * 1.8 / MOUNT_YPS + 25), cap)
        z.iph = killsPerHour * z.chance
    else
        -- real paths run ~1.8x the straight line, and a node can't be gathered faster than it respawns
        local nodesPerHour = math.min(3600 / (spacing * 1.8 / MOUNT_YPS + GATHER_S), cap)
        -- the ore or herb itself: a few per node. A rare find (gems, Arcane Crystal): its chance per node
        local perNode = (z.chance and z.chance < 0.5) and z.chance or (YIELD[z.kind] or 1.5)
        z.iph = nodesPerHour * (z.share or 1) * perNode
    end
    return z.iph
end

-- gold per hour for a zone: measured from your own sessions (10+ min) or estimated items an hour times a price
function Route.GoldPerHour(itemID, z)
    local h = SupplylineDB.routeHistory[histKey(itemID, z.map)]
    if h and h.secs >= 600 and h.value > 0 then return h.value * 3600 / h.secs, true end
    -- estimates use a careful price, never the cheapest-listing outlier or a vendor sell value
    local price = ns.Prices and (ns.Prices.Estimate and ns.Prices.Estimate(itemID) or ns.Prices.Market(itemID))
    local iph = Route.EstItemsPerHour(z)
    if not (price and iph) then return nil end
    return iph * price * AH_CUT, false
end

-- items of one kind per hour on this route, measured from your own runs (10+ min); nil without history
function Route.ItemsPerHour(itemID, mapID)
    local h = SupplylineDB.routeHistory[histKey(itemID, mapID)]
    if h and h.secs >= 600 and h.items and (h.items[itemID] or 0) > 0 then return h.items[itemID] * 3600 / h.secs end
    return nil
end

function Route.ZoneWarn(mapID)
    local z = D.zoneInfo and D.zoneInfo[mapID]
    if not z then return nil end
    local parts = {}
    local lvl = UnitLevel and UnitLevel("player") or 60
    if z[1] and z[2] then
        -- same level colours as the rest of the addon (red, orange, yellow, green, grey)
        local t = ns.Gray("Mobs ") .. ns.Color(ns.LevelHex(z[2]), z[1] .. "-" .. z[2])
        if z[1] > lvl + 2 then t = t .. "  " .. ns.Red("(dangerous)") end
        parts[#parts + 1] = t
    end
    local me = ns.PlayerFaction()
    if me == "H" and z[3] > 3 * z[4] + 20 then parts[#parts + 1] = ns.Red("Alliance territory")
    elseif me == "A" and z[4] > 3 * z[3] + 20 then parts[#parts + 1] = ns.Red("Horde territory") end
    return #parts > 0 and table.concat(parts, "  ") or nil
end

-- the main item a gathering node gives (the ore or herb itself, not a rare find)
local mainOf = {}
local function mainItemOf(oid)
    if mainOf[oid] ~= nil then return mainOf[oid] or nil end
    local best
    for _, id in ipairs(itemsOfObject(oid)) do
        for _, n in ipairs(D.src[id] and D.src[id].nodes or {}) do
            if n[1] == oid and not (n[4] and n[4] > 0 and n[4] < 5000) then best = best or id end
        end
    end
    mainOf[oid] = best or false
    return best
end
-- a combo route's estimated gold an hour: nodes an hour times the average worth of a node on the loop,
-- ore and herbs priced separately (careful prices, 5% AH cut)
local function comboGph(z, full)
    local live = LIVE_POOL[z.kind] or 0.25
    local spacing = z.per / math.sqrt(live)
    local cap = z.n * live * 3600 / (db().respawn or 300)
    local nodesPerHour = math.min(3600 / (spacing * 1.8 / MOUNT_YPS + GATHER_S), cap)
    local sum, priced = 0, 0
    for _, p in ipairs(full) do
        local id = p.oid and mainItemOf(p.oid)
        local price = id and ns.Prices and (ns.Prices.Estimate and ns.Prices.Estimate(id) or ns.Prices.Market(id))
        if price then sum, priced = sum + price * (YIELD[p.kind] or 1.5), priced + 1 end
    end
    if priced == 0 then return nil end
    return nodesPerHour * (sum / priced) * AH_CUT
end

local zoneCache = {}
local function optKey(itemID)
    local d = db()
    local parts = { itemID, d.includeAbove and 1 or 0, d.skipIsolated and 1 or 0, d.combine and 1 or 0, d.history and 1 or 0, d.prune and 1 or 0, d.rank or "travel" }
    for _, line in pairs(ns.SKILL) do parts[#parts + 1] = ns.PlayerSkill(line) or "-" end
    return table.concat(parts, ":")
end
function Route.ClearCache() zoneCache = {} end

function Route.Zones(itemID)
    local key = optKey(itemID)
    if zoneCache[key] then return zoneCache[key] end
    local maps = {}
    if not Route.HasNodes(itemID) then
        for _, id in ipairs(spawnNpcs(itemID)) do for m in pairs(D.npcs[id][9] or {}) do maps[m] = true end end
    end
    for _, o in ipairs((nodeObjects(itemID))) do
        local obj = D.objs[o[1]]
        if obj and o[1] and D.src[itemID] then
            -- only maps where the item's own nodes are
            for _, n in ipairs(D.src[itemID].nodes or {}) do
                if n[1] == o[1] then for m in pairs(obj[4] or {}) do maps[m] = true end end
            end
        end
    end
    for m in pairs(maps) do if not ns.OpenWorldMap(m) then maps[m] = nil end end   -- no dungeons or raids
    local out = {}
    for m in pairs(maps) do
        local full, _, _, primary = Route.Points(itemID, m)
        if #full >= 3 then
            local pts = thin(full, RANK_POINTS)
            local per = tourLength(pts, nnTour(pts)) * 0.88 / #pts      -- 2-opt usually trims ~10-15%
            local prim, sk, csum, cn = 0, 0, 0, 0
            local hasOre, hasHerb = false, false
            for _, p in ipairs(full) do
                if p.kind == "ore" then hasOre = true elseif p.kind == "herb" then hasHerb = true end
                if p.kind == primary then prim = prim + 1 end
                if p.chance then csum, cn = csum + p.chance, cn + 1 end
                local b = skillBand(p.kind, p.skill)
                if b and b >= 3 then sk = sk + 1 end
            end
            local z = { map = m, n = #full, len = per * #full, per = per, kind = primary, share = prim / #full, skillN = sk,
                chance = cn > 0 and (csum / cn) or nil }
            z.gph, z.measured = Route.GoldPerHour(itemID, z)
            -- Mining + Herb on one loop: the estimate counts both, not just this reagent
            z.combo = db().combine and hasOre and hasHerb or nil
            if z.combo and not z.measured then z.gph = comboGph(z, full) or z.gph end
            out[#out + 1] = z
        end
    end
    local rank = db().rank or "travel"
    local lvl = UnitLevel and UnitLevel("player") or 60
    for _, z in ipairs(out) do
        local zi = D.zoneInfo and D.zoneInfo[z.map]
        z.danger = zi and zi[1] and zi[1] > lvl + 2 or false
    end
    table.sort(out, function(a, b)
        if a.danger ~= b.danger then return not a.danger end     -- zones above your level go last
        local A, B = a.n >= 15, b.n >= 15
        if A ~= B then return A end
        if rank == "gold" and (a.gph or b.gph) then return (a.gph or 0) > (b.gph or 0) end
        if rank == "skill" then
            local sa, sb = a.skillN / math.max(1, a.len), b.skillN / math.max(1, b.len)
            if (a.skillN >= 5) ~= (b.skillN >= 5) then return a.skillN >= 5 end
            if sa ~= sb then return sa > sb end
        end
        if A then return a.per < b.per end
        return a.n > b.n
    end)
    zoneCache[key] = out
    return out
end


-- rank zones where multiple incomplete shopping-list items overlap across any source type
local farmable = {}   -- "item:map" -> whether a route can run there (data barely changes, so kept for the session)
local function canFarm(itemID, mapID)
    local k = itemID .. ":" .. mapID
    local v = farmable[k]
    if v == nil then v = Route.HasNodes(itemID) and #Route.Points(itemID, mapID) >= 2 or false; farmable[k] = v end
    return v
end

function Route.BestOverlapZones(limit)
    local list = SupplylineDB and SupplylineDB.list
    if not list or not next(list) then return {} end
    local needItems = {}
    for id, need in pairs(list) do
        local have = ns.ItemCount(id)
        if have < need then needItems[#needItems + 1] = { id = id, need = need, have = have } end
    end
    if #needItems < 2 then return {} end
    -- cheap pass: which zones have two or more items still needed
    local byMap = {}
    for mapID, itemsInMap in pairs(ns.ZoneIndex()) do
        local matched
        if not ns.OpenWorldMap(mapID) then itemsInMap = {} end
        for _, it in ipairs(needItems) do
            local kinds = itemsInMap[it.id]
            if kinds then
                matched = matched or {}
                matched[#matched + 1] = { id = it.id, need = it.need, have = it.have, kind = next(kinds) }
            end
        end
        if matched and #matched >= 2 then byMap[#byMap + 1] = { map = mapID, items = matched, count = #matched } end
    end
    table.sort(byMap, function(a, b) if a.count ~= b.count then return a.count > b.count end return a.map < b.map end)
    -- costly pass (route points) only for the leading zones
    local want = (limit or #byMap)
    local check = math.min(#byMap, want * 3)
    for i = 1, check do
        local z = byMap[i]
        for _, it in ipairs(z.items) do
            if canFarm(it.id, z.map) then
                it.canFarm = true; z.farmableID = z.farmableID or it.id
            end
        end
    end
    local top = {}
    for i = 1, check do top[i] = byMap[i] end
    table.sort(top, function(a, b)
        if a.count ~= b.count then return a.count > b.count end
        if (a.farmableID ~= nil) ~= (b.farmableID ~= nil) then return a.farmableID ~= nil end
        return a.map < b.map
    end)
    local out = {}
    for i = 1, math.min(want, #top) do out[i] = top[i] end
    return out
end

-- Contested Zone Memory: the best-ranked other zone for this item that hasn't looked busy lately
function Route.QuietBackup(itemID, mapID)
    if not (itemID and ns.ZoneTraffic) then return nil end
    for _, z in ipairs(Route.Zones(itemID)) do
        if z.map ~= mapID and not z.danger and z.n >= 8 then
            local _, _, st = ns.ZoneTraffic(z.map)
            if st ~= "high" then return z.map end
        end
    end
    return nil
end

function Route.LapText(len)
    local mins = len / MOUNT_YPS / 60
    return mins < 1 and "under 1 min" or string.format("~%d min", math.floor(mins + 0.5))
end

----------------------------------------------------------------------------------------------------
-- waypoints, tracking
----------------------------------------------------------------------------------------------------
local wpHandle
local function clearWaypoint()
    if wpHandle and wpHandle ~= "user" and TomTom and TomTom.RemoveWaypoint then pcall(TomTom.RemoveWaypoint, TomTom, wpHandle) end
    if wpHandle == "user" and C_Map and C_Map.ClearUserWaypoint then pcall(C_Map.ClearUserWaypoint) end
    wpHandle = nil
end

local function waypointTo(A, node)
    if not db().autoWaypoint then return end
    clearWaypoint()
    if TomTom and TomTom.AddWaypoint then
        local ok, uid = pcall(TomTom.AddWaypoint, TomTom, A.map, node.x, node.y, { title = node.name, persistent = false, silent = true })
        wpHandle = ok and uid or nil
        return
    end
    if C_Map and C_Map.CanSetUserWaypointOnMap and C_Map.CanSetUserWaypointOnMap(A.map) and UiMapPoint then
        C_Map.SetUserWaypoint(UiMapPoint.CreateFromCoordinates(A.map, node.x, node.y))
        if C_SuperTrack and C_SuperTrack.SetSuperTrackedUserWaypoint then C_SuperTrack.SetSuperTrackedUserWaypoint(true) end
        wpHandle = "user"
    end
end

local TRACK = { ore = { "mineral", 2580 }, herb = { "herb", 2383 } }
local function enableTracking(kind)
    local want = TRACK[kind]
    if not (want and db().autoTrack and C_Minimap and C_Minimap.GetNumTrackingTypes and C_Minimap.SetTracking) then return end
    local ok, count = pcall(C_Minimap.GetNumTrackingTypes)
    if not ok or not count then return end
    for i = 1, count do
        local ok2, a, _, c = pcall(C_Minimap.GetTrackingInfo, i)
        if ok2 and a then
            local name, active, spell
            if type(a) == "table" then name, active, spell = a.name, a.active, a.spellID else name, active = a, c end
            if spell == want[2] or (type(name) == "string" and name:lower():find(want[1], 1, true)) then
                if not active then pcall(C_Minimap.SetTracking, i, true) end
                return
            end
        end
    end
end

----------------------------------------------------------------------------------------------------
-- active route
----------------------------------------------------------------------------------------------------
local function wrap(A, i) local n = #A.nodes; return (i - 1) % n + 1 end

-- a gathered node near (x, y) on mapID that is still respawning: seconds left and the full respawn time
local COOLDOWN_YD = 12
function Route.Cooldown(mapID, x, y)
    local seen = db() and db().seen and db().seen[mapID]
    if not (seen and x and y) then return nil end
    local total = math.max(1, db().respawn or 300)
    local W, H = Route.WorldSize(mapID)
    local w = wall()
    local best
    for k, at in pairs(seen) do
        local left = total - (w - at)
        if left > 0 then
            local kx, ky = tonumber(k:sub(1, 3)), tonumber(k:sub(4, 6))
            if kx and ky then
                local dx, dy = (kx / 1000 - x) * W, (ky / 1000 - y) * H
                if dx * dx + dy * dy <= COOLDOWN_YD * COOLDOWN_YD and (not best or left > best) then best = left end
            end
        end
    end
    if best then return best, total end
end

function Route.IsUp(nd)
    if not db().skipRecent or not nd.visited then return true end
    return now() - nd.visited > (db().respawn or 300)
end
local isUp = Route.IsUp

function Route.SetTarget(i, quiet)
    local A = Route.active
    if not A then return end
    i = wrap(A, i)
    local found = false
    for _ = 1, #A.nodes do                       -- skip nodes gathered recently
        if isUp(A.nodes[i]) then found = true; break end
        i = wrap(A, i + A.dir)
    end
    if not found then                            -- everything was just gathered: wait at the one that respawns first
        local oldest
        for k, nd in ipairs(A.nodes) do if not oldest or (nd.visited or 0) < (A.nodes[oldest].visited or 0) then oldest = k end end
        i = oldest or i
    end
    A.waiting = not found
    if i == A.idx then return end
    if A.idx then
        if (A.dir == 1 and i < A.idx) or (A.dir == -1 and i > A.idx) then
            A.laps = A.laps + 1
            local t = now()
            if A.lapAt then A.lastLap = t - A.lapAt end      -- how long the lap you just finished took
            A.lapAt = t
            if Route.Toast then
                local ls = A.lastLap and math.floor(A.lastLap + 0.5)
                Route.Toast("Lap " .. A.laps .. " complete" .. (ls and ns.Gray(string.format("  ·  %d:%02d", math.floor(ls / 60), ls % 60)) or ""), "lap")
            end
        end
        if not quiet then ns.PlayUISound("step") end
    end
    A.idx = i
    if not quiet then waypointTo(A, A.nodes[i]) end
    ns.Fire("ROUTE_TARGET")
end

function Route.Advance() local A = Route.active; if A then Route.SetTarget(A.idx + A.dir) end end
function Route.Reverse() local A = Route.active; if A then A.dir = -A.dir; Route.SetTarget(A.idx + A.dir) end end

-- where the player is, in the route's yard space; when you're in another zone of the same continent the
-- position is projected through world coordinates, so the route still begins on your side of the zone
local function playerOnRoute(A)
    local px, py = playerPos(A.map)
    if px then return { X = px * A.W, Y = py * A.H }, true end
    if not (C_Map and C_Map.GetWorldPosFromMapPos and C_Map.GetBestMapForUnit and CreateVector2D) then return nil end
    local pmap = C_Map.GetBestMapForUnit("player")
    local qx, qy = playerPos(pmap)
    if not qx then return nil end
    local ok1, c1, w1 = pcall(C_Map.GetWorldPosFromMapPos, pmap, CreateVector2D(qx, qy))
    local ok2, c2, o = pcall(C_Map.GetWorldPosFromMapPos, A.map, CreateVector2D(0, 0))
    local ok3, c3, e = pcall(C_Map.GetWorldPosFromMapPos, A.map, CreateVector2D(1, 1))
    if not (ok1 and ok2 and ok3 and w1 and o and e) or c1 ~= c2 or c2 ~= c3 then return nil end
    local wx, wy = w1:GetXY()
    local ox, oy = o:GetXY()
    local ex, ey = e:GetXY()
    if not (num(wx) and num(ox) and num(ex)) or ex == ox or ey == oy then return nil end
    -- world X runs north and world Y runs west, so map x follows world Y and map y follows world X
    local mx, my = (wy - oy) / (ey - oy), (wx - ox) / (ex - ox)
    return { X = mx * A.W, Y = my * A.H }, false
end

-- start the loop where you are: the first target is the closest node to you, and the loop runs in the direction
-- that leaves from your side, so the lap begins at your position with no doubling back
function Route.FromNearest()
    local A = Route.active
    if not A then return end
    local me, onMap = playerOnRoute(A)
    local best, dir = 1, 1
    local n = #A.nodes
    if me and n >= 2 then
        -- the closest node that is likely up
        local bd
        for k, nd in ipairs(A.nodes) do
            local d = dist(me, nd)
            if isUp(nd) and (not bd or d < bd) then best, bd = k, d end
        end
        if not bd then for k, nd in ipairs(A.nodes) do local d = dist(me, nd); if not bd or d < bd then best, bd = k, d end end end
        -- go round the loop in the direction that doesn't double back past you
        local nd, prv, nxt = A.nodes[best], A.nodes[wrap(A, best - 1)], A.nodes[wrap(A, best + 1)]
        local viaPrev = dist(me, prv) - dist(nd, prv)     -- cost of joining the loop on the prev side
        local viaNext = dist(me, nxt) - dist(nd, nxt)
        dir = viaPrev <= viaNext and 1 or -1
    end
    A.dir = dir
    A.anchored = onMap
    A.idx = nil
    Route.SetTarget(best)
end

-- session: what you gathered while the route ran, and its worth
local function snapshot(A)
    local c = {}
    for id in pairs(A.loot) do c[id] = ns.ItemCount(id) end
    return c
end

function Route.SessionValue(S)
    local v, priced = 0, true
    for id, n in pairs(S.gained) do
        local p = ns.Prices and ns.Prices.Get(id)
        if p then v = v + p * n else priced = false end
    end
    return v, priced
end

-- a finished run goes to Personal Run History when it lasted 3+ minutes or brought in 3+ items
local function recordRun(S)
    if not (S and S.map and ns.RecordRun) or S.recorded then return end
    local items, top, topN = 0, nil, 0
    for id, n in pairs(S.gained or {}) do
        items = items + n
        if n > topN then top, topN = id, n end
    end
    if (S.secs or 0) < 180 and items < 3 then return end
    S.recorded = true
    local val = Route.SessionValue(S)
    local label = ns.ItemName(top or S.item)
    if S.combo then label = label .. " + herbs" end
    ns.RecordRun({ mapID = S.map, zone = ns.ZoneName(S.map), itemsLabel = label, item = S.item,
        durationSec = math.floor(S.secs + 0.5), earnedCopper = math.floor(val + 0.5),
        gphCopper = (S.secs >= 60 and val > 0) and math.floor(val * 3600 / S.secs + 0.5) or 0,
        items = items, ts = wall() })
end
Route.RecordRun = recordRun

local function saveSession()
    local S = Route.session
    if not (S and S.secs >= 60) then return end
    local key = histKey(S.item, S.map)
    local h = SupplylineDB.routeHistory[key] or { secs = 0, value = 0, nodes = 0 }
    local v = Route.SessionValue(S)
    h.secs, h.value, h.nodes = h.secs + S.secs - (S.savedSecs or 0), h.value + v - (S.savedValue or 0), h.nodes + S.nodes - (S.savedNodes or 0)
    -- items looted, per item, so "how long to farm 20" never depends on the value of the other loot
    h.items = h.items or {}
    S.savedItems = S.savedItems or {}
    for id, n in pairs(S.gained) do
        h.items[id] = (h.items[id] or 0) + n - (S.savedItems[id] or 0)
        S.savedItems[id] = n
    end
    S.savedSecs, S.savedValue, S.savedNodes = S.secs, v, S.nodes
    SupplylineDB.routeHistory[key] = h
end
Route.SaveSession = saveSession

function Route.ResetSession()
    local A = Route.active
    saveSession(); recordRun(Route.session)
    Route.session = A and { item = A.item, map = A.map, secs = 0, gained = {}, nodes = 0, counts = snapshot(A) } or nil
    ns.Fire("ROUTE_TARGET")
end

function Route.Start(itemID, mapID, quiet)
    if not itemID then ns.Print("Pick a reagent first."); return end
    if mapID then
        local pts = Route.Points(itemID, mapID)
        if #pts < 2 then mapID = nil end
    end
    if not mapID then
        -- your current zone first, if the reagent is there in useful numbers; otherwise the best-ranked zone
        local pmap = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player")
        local zones = Route.Zones(itemID)
        for _, z in ipairs(zones) do
            if z.map == pmap and z.n >= 8 and not z.danger then mapID = pmap; break end
        end
        if not mapID and pmap and C_Map.GetMapInfo then
            local info = C_Map.GetMapInfo(pmap)                     -- a cave or sub-zone: use its parent zone
            local parent = info and info.parentMapID
            for _, z in ipairs(zones) do if parent and z.map == parent and z.n >= 8 then mapID = parent; break end end
        end
        mapID = mapID or (zones[1] and zones[1].map)
    end
    if not mapID then
        if not quiet then ns.Print("No node positions you can gather are known for " .. ns.ItemName(itemID) .. ".") end
        return
    end
    if not quiet and ns.RecordRecent then ns.RecordRecent("item", itemID) end
    local old = Route.active
    local pts, W, H, primary = Route.Points(itemID, mapID)
    local t = twoOpt(pts, nnTour(pts))
    local nodes = {}
    for i, k in ipairs(t) do nodes[i] = pts[k] end
    -- keep "recently visited" marks when rebuilding the same route
    if old and old.map == mapID then
        local was = {}
        for _, nd in ipairs(old.nodes) do if nd.visited then was[nd.key] = nd.visited end end
        for _, nd in ipairs(nodes) do nd.visited = was[nd.key] end
    end
    do  -- timers saved from earlier sessions (and drop ones older than an hour)
        local seen = db().seen and db().seen[mapID]
        if seen then
            local w, t0 = wall(), now()
            for k, at in pairs(seen) do if w - at > 3600 then seen[k] = nil end end
            for _, nd in ipairs(nodes) do
                local at = seen[nd.key]
                if at and not nd.visited then nd.visited = t0 - (w - at) end
            end
        end
    end
    local loot, kinds = { [itemID] = true }, {}
    for _, o in ipairs((nodeObjects(itemID))) do
        kinds[o[2]] = true
        for _, id in ipairs(itemsOfObject(o[1])) do loot[id] = true end
    end
    Route.active = { item = itemID, map = mapID, nodes = nodes, len = tourLength(pts, t), W = W, H = H, kind = primary,
        kinds = kinds, loot = loot, dir = 1, laps = 0, goalDone = {} }
    db().active = { itemID, mapID }
    db().last = { itemID, mapID }       -- for "Resume route" on the Home page
    db().hud = true
    if not (Route.session and Route.session.item == itemID and Route.session.map == mapID) then
        saveSession(); recordRun(Route.session)
        Route.session = { item = itemID, map = mapID, secs = 0, gained = {}, nodes = 0 }
    end
    Route.active.combo = kinds.ore and kinds.herb or nil
    Route.session.combo = Route.active.combo
    Route.active.lapAt = now()
    Route.chain = nil
    Route.session.counts = snapshot(Route.active)
    for k in pairs(kinds) do if k == primary then enableTracking(k) end end
    Route.FromNearest()
    if not quiet then
        local warn = Route.ZoneWarn(mapID)
        ns.Print(string.format("Farming route: %s in %s - %d nodes, loop %d yd (%s per lap on a 60%% mount).%s",
            ns.ItemName(itemID), ns.ZoneName(mapID), #nodes, Route.active.len, Route.LapText(Route.active.len),
            warn and ("  " .. warn) or ""))
    end
    ns.Fire("ROUTE_CHANGED")
end

function Route.Stop()
    local S = Route.session
    if S and (S.secs >= 30 or (S.nodes or 0) > 0) then
        local items = 0
        for _, n in pairs(S.gained or {}) do items = items + n end
        local val = Route.SessionValue(S)
        local gph = (S.secs >= 60 and val > 0) and (ns.Money(val * 3600 / S.secs) .. "/hr") or nil
        local msg = string.format("Run finished: %s  ·  %d nodes  ·  %d items%s",
            ns.Duration(S.secs), S.nodes or 0, items, gph and ("  ·  " .. gph) or "")
        ns.Print(msg)
        if ns.ShowToast then ns.ShowToast(msg, nil, 5) end
    end
    saveSession(); recordRun(S)
    Route.active = nil
    Route.session = nil
    Route.chain = nil
    db().active = nil
    clearWaypoint()
    ns.Fire("ROUTE_CHANGED")
end

function Route.Rebuild()
    zoneCache = {}
    local A = Route.active
    if A then Route.Start(A.item, A.map, true) else ns.Fire("ROUTE_CHANGED") end
end

-- loot: only what you actually loot counts toward the run (mail, trades, crafting or the bank don't),
-- and looting a route item confirms the node you just reached
local function lootPattern(fmt)
    if type(fmt) ~= "string" then return nil end
    local p = fmt:gsub("([%(%)%.%+%-%*%?%[%]%^%$])", "%%%1")
    p = p:gsub("%%s", "(.+)"):gsub("%%d", "(%%d+)")
    return "^" .. p .. "$"
end
local LOOT_MULTI = lootPattern(LOOT_ITEM_SELF_MULTIPLE or "You receive loot: %sx%d.")
local LOOT_ONE = lootPattern(LOOT_ITEM_SELF or "You receive loot: %s.")
local PUSH_MULTI = lootPattern(LOOT_ITEM_PUSHED_SELF_MULTIPLE or "You receive item: %sx%d.")
local PUSH_ONE = lootPattern(LOOT_ITEM_PUSHED_SELF or "You receive item: %s.")
function Route.ParseLoot(msg)
    if type(msg) ~= "string" or (issecretvalue and issecretvalue(msg)) then return nil end
    local pushed = false
    local link, n = msg:match(LOOT_MULTI)
    if not link then link = msg:match(LOOT_ONE); n = 1 end
    if not link then link, n = msg:match(PUSH_MULTI); pushed = link ~= nil end
    if not link then link = msg:match(PUSH_ONE); n = 1; pushed = link ~= nil end
    local id = link and tonumber(link:match("item:(%d+)"))
    return id, tonumber(n) or 1, pushed
end
-- "You receive item" also means a vendor purchase or a quest reward, so it only counts as farmed
-- right after you opened loot or finished gathering or fishing
local lastGather = -math.huge
function Route.MarkGather() lastGather = now() end
local function onLoot(msg)
    local A, S = Route.active, Route.session
    if not (A and S) then return end
    local id, n, pushed = Route.ParseLoot(msg)
    if not (id and A.loot[id]) then return end
    if pushed and now() - lastGather > 3 then return end
    S.gained[id] = (S.gained[id] or 0) + n
    do
        local p = ns.Prices.Get(id)
        Route.Toast(ns.Accent("+" .. n) .. " " .. ns.ItemName(id) .. (p and p > 0 and ns.Gray("  ·  " .. ns.Prices.Money(p * n)) or ""), "gather")
    end
    if A.pending then
        local st = stats(A.map)
        local s = st[A.pending.key] or { 0, 0 }
        s[1] = (s[1] or 0) + 1
        st[A.pending.key] = s
        S.nodes = S.nodes + 1
        if ns.RecordTraffic then ns.RecordTraffic(A.map, true) end
        for _, nd in ipairs(A.nodes) do
            if nd.key == A.pending.key then nd.visited = now(); remember(A.map, nd); break end
        end
        A.pending = nil
    end
    ns.Fire("ROUTE_TARGET")
end
Route.OnLoot = onLoot

-- bags: shopping-list goals use what you hold (bags and bank), not what you looted
local function onBags()
    local A, S = Route.active, Route.session
    if not (A and S) then return end
    local c = snapshot(A)
    -- shopping-list goals
    local allDone, anyGoal = true, false
    for id in pairs(A.loot) do
        local need = SupplylineDB.list[id]
        if need then
            anyGoal = true
            local have = c[id] or ns.ItemCount(id)
            if have >= need then
                if not A.goalDone[id] then
                    A.goalDone[id] = true
                    Route.Toast(ns.Color("ff2ecc71", math.min(have, need) .. "/" .. need) .. " " .. ns.ItemName(id) .. " Complete", "goal")
                    if id == A.item then Route.OfferNextGoal(id, have, need) end
                    local msg = string.format("Goal reached: %s %d/%d", ns.ItemName(id), have, need)
                    ns.Print(msg)
                    if UIErrorsFrame then UIErrorsFrame:AddMessage(msg, 0.3, 1, 0.3) end
                    if PlaySound then pcall(PlaySound, SOUNDKIT and SOUNDKIT.READY_CHECK or 8960) end
                end
            else
                allDone = false
            end
        end
    end
    if anyGoal and allDone and db().stopAtGoal then
        ns.Print("Every shopping-list goal on this route is done - route stopped.")
        Route.Stop()
        return
    end
    ns.Fire("ROUTE_TARGET")
end

-- the next shopping-list item still to get that has a farming route (nodes you can gather)
function Route.NextGoal(exceptID)
    local best
    for id, need in pairs(SupplylineDB.list or {}) do
        if id ~= exceptID and Route.HasNodes(id) and ns.ItemCount(id) < need and #Route.Zones(id) > 0 then
            local name = ns.ItemName(id) or ""
            if not best or name < best.name then best = { id = id, name = name } end
        end
    end
    return best and best.id
end
-- a goal on the route was just reached: offer the next item on the list in the route window
function Route.OfferNextGoal(doneID, have, need)
    local nextID = Route.NextGoal(doneID)
    if not nextID then return end
    Route.chain = { done = doneID, have = have, need = need, nextID = nextID }
    if Route.ShowChain then Route.ShowChain() end
end

function Route.Goals()
    local A = Route.active
    local out = {}
    if not A then return out end
    for id in pairs(A.loot) do
        local need = SupplylineDB.list[id]
        if need then out[#out + 1] = { id = id, need = need, have = ns.ItemCount(id) } end
    end
    table.sort(out, function(a, b) return a.id < b.id end)
    return out
end

----------------------------------------------------------------------------------------------------
-- route window: small transparent route map
----------------------------------------------------------------------------------------------------
local DEFAULT_HUD_W, DEFAULT_MAP_H = 280, 260   -- the map takes ~78% of the compact window
local MIN_HUD_W, MAX_HUD_W = 220, 680
local MIN_MAP_H, MAX_MAP_H = 100, 520
local hud

local DOCK_MIN_W = 320
local DOCK_W, DOCK_MAP_H = 400, 210          -- the dock's default size: about the mockup's proportions
local function hudW()
    local lo = (db().dock and DOCK_MIN_W) or MIN_HUD_W
    return math.max(lo, math.min(MAX_HUD_W, db().w or DEFAULT_HUD_W))
end
local function hudMapH() return math.max(MIN_MAP_H, math.min(MAX_MAP_H, db().mapH or DEFAULT_MAP_H)) end
-- the unified farming dock: a taller header, an inset map, then live yield and shopping-list progress
local function dockOn() return db().dock and true or false end
-- POV: the heading-up GPS view (the route turns under a fixed arrow); off = the north-up map
local function povOn() return db().povMode and true or false end
local POV_ZOOM = 2.6          -- POV shows the zone ~2.6x closer than a whole-zone view
local POV_PIVOT_Y = 0.68      -- the POV arrow sits at the map's centre line, 68% of the way down
-- route markers keep one size on screen at every zoom, in both views
local DOT_UP, DOT_DOWN, DOT_TARGET = 7, 5, 9      -- a node that's likely up, one respawning (estimate), the next node
local LINE_W, LINE_BACK = 2, 4                    -- the cyan route line and its dark backing
local CHEVRON = "Interface\\AddOns\\Supplyline\\Media\\UI\\Chevron"
local DOCK_HEAD, DOCK_PAD = 46, 12
local function canvasW() return hudW() - (dockOn() and DOCK_PAD * 2 or 8) end
-- everything in the window except the map, so the window is exactly map + this tall
local function hudExtraH()
    if not hud then return 0 end
    if dockOn() then return DOCK_HEAD + (hud.dockBodyH or 200) end
    return 22 + (hud.infoH or 6) + (hud.money and hud.money:IsShown() and (hud.money:GetHeight() + 4) or 12)
end
local function fitHeight()
    if hud and not (hud.grip and hud.grip.sizing) then hud:SetHeight(hudMapH() + hudExtraH()) end
end

local function hudArt(mapID)
    for _, t in ipairs(hud.tiles) do t:Hide() end
    for _, t in ipairs(hud.overlays or {}) do t:Hide() end
    if not db().art then return end
    local layers = C_Map and C_Map.GetMapArtLayers and C_Map.GetMapArtLayers(mapID)
    local L = layers and layers[1]
    local tex = L and C_Map.GetMapArtLayerTextures and C_Map.GetMapArtLayerTextures(mapID, 1)
    if not (L and tex and #tex > 0) then return end
    local cols = math.max(1, math.ceil(L.layerWidth / L.tileWidth))
    local sx, sy = hud.IW / L.layerWidth, hud.IH / L.layerHeight
    for i, fileID in ipairs(tex) do
        local t = hud.tiles[i]
        if not t then t = hud.inner:CreateTexture(nil, "BACKGROUND"); hud.tiles[i] = t end
        t:ClearAllPoints()
        t:SetTexture(fileID)
        t:SetSize(L.tileWidth * sx, L.tileHeight * sy)
        t:SetPoint("TOPLEFT", hud.inner, "TOPLEFT", ((i - 1) % cols) * L.tileWidth * sx, -math.floor((i - 1) / cols) * L.tileHeight * sy)
        t:SetAlpha(0.55)
        if t.SetRotation then t:SetRotation(0) end
        t:Show()
    end
    hud.overlays = hud.overlays or {}
    ns.DrawMapOverlays(hud.inner, hud.overlays, mapID, hud.IW, hud.IH, L.layerWidth, L.layerHeight, 0.55, 1)
    for _, t in ipairs(hud.overlays) do if t.SetRotation then t:SetRotation(0) end end
end

-- POV: note where each map-art piece sits (its centre, in the map's own pixels), then free it to be turned
local function povPrepArt()
    hud.povArt = {}
    local function take(t, grow)
        if not t:IsShown() then return end
        local _, _, _, x, y = t:GetPoint(1)
        local w, h = t:GetWidth() or 0, t:GetHeight() or 0
        if not (x and y) then return end
        hud.povArt[#hud.povArt + 1] = t
        t._cx, t._cy = x + w / 2, -y + h / 2
        -- 1px larger so turned tiles meet without hairline gaps
        if grow then t:SetSize(w + 1, h + 1) end
        t:ClearAllPoints()
    end
    for _, t in ipairs(hud.tiles) do take(t, true) end
    for _, t in ipairs(hud.overlays or {}) do take(t, false) end
end

-- the route's area on its map: the box around every node, with a margin (0..1 map units)
local function routeBox(A)
    local x0, x1, y0, y1 = 1, 0, 1, 0
    for _, nd in ipairs(A.nodes) do
        x0, x1 = math.min(x0, nd.x), math.max(x1, nd.x)
        y0, y1 = math.min(y0, nd.y), math.max(y1, nd.y)
    end
    local px, py = math.max(0.03, (x1 - x0) * 0.12), math.max(0.03, (y1 - y0) * 0.12)
    return math.max(0, x0 - px), math.min(1, x1 + px), math.max(0, y0 - py), math.min(1, y1 + py)
end
-- "Fit the route" (the default view): zoom to the route while you're in its area; the whole zone otherwise
local function fitView() local z = db().zoom; return z ~= "near" and z ~= "zone" end
local function inRouteArea(A, px, py)
    if not (px and py) then return false end
    local x0, x1, y0, y1 = routeBox(A)
    local mx, my = (x1 - x0) * 0.5 + 0.04, (y1 - y0) * 0.5 + 0.04     -- a generous margin before it zooms out
    return px >= x0 - mx and px <= x1 + mx and py >= y0 - my and py <= y1 + my
end

local povDraw, syncPov    -- defined after hudUpdate

local function hudLayout()
    if not hud then return end
    local CW, MH = canvasW(), hudMapH()
    if hud.canvas then hud.canvas:SetSize(CW, MH) end
    local A = Route.active
    for _, l in ipairs(hud.lines) do l:Hide() end
    for _, lb in ipairs(hud.lineBgs or {}) do lb:Hide() end
    for _, d in ipairs(hud.dots) do d:Hide() end
    for _, dr in ipairs(hud.dotRings or {}) do dr:Hide() end
    for _, rm in ipairs(hud.dotRims or {}) do rm:Hide() end
    if hud.povToggle then hud.povToggle:SetShown(A ~= nil); hud.povToggle:Paint() end
    if not A then hud.povArt = nil; if syncPov then syncPov() end; return end
    local pov = povOn()
    hud._box = nil
    if pov then
        -- one scale for east-west and north-south (yards stay square when the map turns)
        local ppy = math.min(CW / A.W, MH / A.H) * POV_ZOOM
        hud.IW, hud.IH = A.W * ppy, A.H * ppy
    else
        local s = 1
        if db().zoom == "near" then
            s = math.max(1, A.W / VIEW_YD)
        elseif fitView() and hud._fit then
            local x0, x1, y0, y1 = routeBox(A)
            s = math.max(1, math.min(8, 1 / math.max(0.01, x1 - x0), 1 / math.max(0.01, y1 - y0)))
            hud._box = { (x0 + x1) / 2, (y0 + y1) / 2 }
        end
        hud.IW, hud.IH = CW * s, MH * s
    end
    hud.inner:SetSize(hud.IW, hud.IH)
    hudArt(A.map)
    if pov then povPrepArt() else hud.povArt = nil end
    -- fixed on-screen sizes, whatever the zoom
    if hud.target then hud.target:SetSize(DOT_TARGET, DOT_TARGET) end
    if hud.targetRim then hud.targetRim:SetSize(DOT_TARGET + 2, DOT_TARGET + 2) end
    if hud.pulse then hud.pulse:SetSize(DOT_TARGET + 8, DOT_TARGET + 8) end
    if hud.player then
        hud.player:SetTexture(pov and CHEVRON or ARROW)
        hud.player:SetSize(pov and 20 or 18, pov and 20 or 18)
        if pov then hud.player:SetRotation(0) end
    end
    if hud.guide then hud.guide:SetThickness(1.5) end
    local n = #A.nodes
    hud.lineBgs = hud.lineBgs or {}
    hud.dotRings = hud.dotRings or {}
    hud.dotRims = hud.dotRims or {}
    for i, nd in ipairs(A.nodes) do
        local nx = A.nodes[i % n + 1]
        local lb = hud.lineBgs[i]
        if not lb then
            lb = hud.inner:CreateLine(nil, "ARTWORK", nil, -1)
            hud.lineBgs[i] = lb
        end
        lb:SetThickness(LINE_BACK)
        lb:SetColorTexture(0, 0, 0, 0.6)
        local l = hud.lines[i]
        if not l then
            l = hud.inner:CreateLine(nil, "ARTWORK", nil, 1)
            hud.lines[i] = l
        end
        l:SetThickness(LINE_W)
        l:SetColorTexture(ns.T.accent[1], ns.T.accent[2], ns.T.accent[3], 0.9)
        local d = hud.dots[i]
        if not d then
            d = hud.inner:CreateTexture(nil, "OVERLAY")
            d:SetTexture(MASK)
            hud.dots[i] = d
        end
        -- a thin dark rim behind each dot keeps it crisp on bright map art
        local rm = hud.dotRims[i]
        if not rm then
            rm = hud.inner:CreateTexture(nil, "OVERLAY", nil, -1)
            rm:SetTexture(MASK)
            rm:SetVertexColor(0.02, 0.03, 0.04, 0.9)
            hud.dotRims[i] = rm
        end
        -- a ring round a gathered node that brightens as it respawns (an estimate)
        local dr = hud.dotRings[i]
        if not dr then
            dr = hud.inner:CreateTexture(nil, "OVERLAY", nil, 1)
            dr:SetTexture("Interface\\AddOns\\Supplyline\\Media\\UI\\PulseRing")
            hud.dotRings[i] = dr
        end
        local c = nodeColor(A, nd.kind)
        d:SetVertexColor(c[1], c[2], c[3], 1)
        d:SetSize(DOT_UP, DOT_UP); rm:SetSize(DOT_UP + 2, DOT_UP + 2)
        d:ClearAllPoints(); rm:ClearAllPoints(); dr:ClearAllPoints()
        if not pov then
            lb:SetStartPoint("TOPLEFT", hud.inner, nd.x * hud.IW, -nd.y * hud.IH)
            lb:SetEndPoint("TOPLEFT", hud.inner, nx.x * hud.IW, -nx.y * hud.IH)
            l:SetStartPoint("TOPLEFT", hud.inner, nd.x * hud.IW, -nd.y * hud.IH)
            l:SetEndPoint("TOPLEFT", hud.inner, nx.x * hud.IW, -nx.y * hud.IH)
            d:SetPoint("CENTER", hud.inner, "TOPLEFT", nd.x * hud.IW, -nd.y * hud.IH)
        end
        lb:Show(); l:Show(); d:Show(); rm:Show()
        rm:SetPoint("CENTER", d, "CENTER")
        dr:SetPoint("CENTER", d, "CENTER"); dr:SetSize(DOT_DOWN + 8, DOT_DOWN + 8); dr:Hide()
    end
    hud._povLast = nil
    if syncPov then syncPov() end
end

local function clock(secs)
    secs = math.floor(secs)
    if secs >= 3600 then return string.format("%d:%02d:%02d", secs / 3600, (secs % 3600) / 60, secs % 60) end
    return string.format("%d:%02d", secs / 60, secs % 60)
end

local function hudUpdate()
    if not (hud and hud:IsShown()) then return end
    local CW, MH = canvasW(), hudMapH()
    local A = Route.active
    if not A then
        hud.title:SetText("Farming Route")
        hud.info:SetShown(not dockOn())
        hud.info:SetText(ns.Gray("No route. Open a reagent in /sl and tick Farm here on a zone, or Ctrl+Alt-click an ore or herb in your bags."))
        hud.infoH = math.max(36, math.ceil((hud.info:GetStringHeight() or 28) + 10))
        if hud.money then hud.money:Hide() end
        if hud.nextPill then hud.nextPill:Hide() end
        if hud.povToggle then hud.povToggle:Hide() end
        if dockOn() and Route.UpdateDock then Route.UpdateDock() end
        fitHeight()
        hud.player:Hide(); hud.target:Hide(); hud.dir:Hide(); hud.guide:Hide()
        if hud.targetRim then hud.targetRim:Hide() end
        if hud.pulse then hud.pulse:Hide() end
        if hud.pulseAnims then for _, ag in ipairs(hud.pulseAnims) do ag:Stop() end end
        return
    end
    if hud.money then hud.money:Show() end
    -- the "Next" row is gone: distance, nodes up and the lap live in the pill on the map
    hud.info:SetText(""); hud.info:Hide(); hud.dir:Hide()
    if hud.infoH ~= 6 then
        hud.infoH = 6
        if hud.money and not dockOn() then
            hud.money:ClearAllPoints()
            hud.money:SetPoint("TOPLEFT", hud.canvas, "BOTTOMLEFT", 0, -hud.infoH)
            hud.money:SetPoint("RIGHT", hud, "RIGHT", -4, 0)
        end
    end
    local pov = povOn()
    local px, py = playerPos(A.map)
    -- fit view: zoom in when you reach the route's area, back out to the zone when you leave it
    if not pov and fitView() then
        local want = inRouteArea(A, px, py)
        if want ~= hud._fit then hud._fit = want; hudLayout() end
    end
    if not pov then
        hud.inner:ClearAllPoints()
        if db().zoom == "near" and px then
            hud.inner:SetPoint("TOPLEFT", hud.canvas, "TOPLEFT", CW / 2 - px * hud.IW, -(MH / 2 - py * hud.IH))
        elseif hud._box then
            -- the route's centre in the middle of the map, never showing past the zone's edges
            local xoff = math.min(0, math.max(CW - hud.IW, CW / 2 - hud._box[1] * hud.IW))
            local yoff = math.max(0, math.min(hud.IH - MH, hud._box[2] * hud.IH - MH / 2))
            hud.inner:SetPoint("TOPLEFT", hud.canvas, "TOPLEFT", xoff, yoff)
        else
            hud.inner:SetPoint("TOPLEFT", hud.canvas, "TOPLEFT", 0, 0)
        end
    end
    -- nodes likely up: full size; recently gathered: smaller and muted, with a ring that brightens as
    -- they respawn (an estimate)
    local up = 0
    local curT = now()
    local resp = math.max(1, db().respawn or 300)
    for i, nd in ipairs(A.nodes) do
        local d = hud.dots[i]
        local dr = hud.dotRings and hud.dotRings[i]
        local rm = hud.dotRims and hud.dotRims[i]
        local isup = isUp(nd)
        if isup then up = up + 1 end
        if d then
            local sz = isup and DOT_UP or DOT_DOWN
            d:SetSize(sz, sz); d:SetAlpha(isup and 1 or 0.45)
            if rm then rm:SetSize(sz + 2, sz + 2); rm:SetAlpha(isup and 1 or 0.45) end
        end
        if dr then
            if not isup and nd.visited then
                local rem = math.max(0, resp - (curT - nd.visited))
                local prog = 1 - (rem / resp)
                dr:SetVertexColor(ns.T.accent[1], ns.T.accent[2], ns.T.accent[3], 0.2 + 0.5 * prog)
                dr:Show()
            else
                dr:Hide()
            end
        end
    end
    local f = facing()
    local tg = A.nodes[A.idx]
    local tc = nodeColor(A, tg.kind)
    hud.target:SetVertexColor(tc[1], tc[2], tc[3], 1)
    if pov then
        povDraw(true)
    else
        if px then
            hud.player:ClearAllPoints()
            hud.player:SetPoint("CENTER", hud.inner, "TOPLEFT", px * hud.IW, -py * hud.IH)
            hud.player:SetRotation(f or 0)
            hud.player:Show()
            hud.guide:SetStartPoint("TOPLEFT", hud.inner, px * hud.IW, -py * hud.IH)
            hud.guide:SetEndPoint("TOPLEFT", hud.inner, tg.x * hud.IW, -tg.y * hud.IH)
            hud.guide:Show()
        else
            hud.player:Hide(); hud.guide:Hide()
        end
        hud.target:ClearAllPoints()
        hud.target:SetPoint("CENTER", hud.inner, "TOPLEFT", tg.x * hud.IW, -tg.y * hud.IH)
    end
    hud.target:Show()
    if hud.targetRim then
        hud.targetRim:ClearAllPoints(); hud.targetRim:SetPoint("CENTER", hud.target, "CENTER"); hud.targetRim:Show()
    end
    if hud.pulse then
        hud.pulse:ClearAllPoints()
        hud.pulse:SetPoint("CENTER", hud.target, "CENTER")
        hud.pulse:Show()
        if hud.pulseAnims then for _, ag in ipairs(hud.pulseAnims) do if not ag:IsPlaying() then ag:Play() end end end
    end
    hud.title:SetText(ns.KeyIcon(ROUTE_SOURCE[A.kind] or "nodes", 13) .. ns.ItemName(A.item) .. (db().combine and " +" or "") .. ns.Gray("  " .. ns.ZoneName(A.map)))
    -- the status pill, bottom-left of the map
    local SEP = ns.Gray("  ·  ")
    if px then
        local E, N = (tg.x - px) * A.W, -(tg.y - py) * A.H
        local yd = math.floor(math.sqrt(E * E + N * N) + 0.5)
        if dockOn() then
            -- compass direction of the next node (north up on the map)
            local deg = (math.deg(math.atan2 and math.atan2(E, N) or 0) + 360) % 360
            local names = { "North", "Northeast", "East", "Southeast", "South", "Southwest", "West", "Northwest" }
            local dirName = names[math.floor((deg + 22.5) / 45) % 8 + 1]
            hud.nextPill.text:SetText(ns.Accent("→  Next node: " .. yd .. " yd") .. ns.Gray("  (" .. dirName .. ")"))
        else
            hud.nextPill.text:SetText(ns.Accent(yd .. " yd") .. SEP .. up .. "/" .. #A.nodes .. " up" .. SEP .. "Lap " .. (A.laps + 1)
                .. (A.waiting and (SEP .. ns.Gray("Waiting on respawns")) or ""))
        end
    else
        hud.nextPill.text:SetText(ns.Gold("Route is in " .. ns.ZoneName(A.map)))
    end
    hud.nextPill:Show()
    hud.nextPill:SetWidth(math.ceil(hud.nextPill.text:GetStringWidth() or 120) + 24)
    if hud.povToggle and not hud.povToggle:IsShown() then hud.povToggle:Show(); hud.povToggle:Paint() end
    local t = now()
    if t - (hud.lastMoney or 0) >= 1 then
        hud.lastMoney = t
        Route.UpdateMoney()
    end
end

-- POV (heading-up GPS): the route and map turn about you, so straight ahead is always up. You stay at
-- a fixed arrow low in the map. Runs every frame only while the window shows, POV is on and a route runs.
function povDraw(force)
    local A = hud and Route.active
    if not (A and hud.povArt and hud:IsShown()) then return end
    local CW, MH = canvasW(), hudMapH()
    local px, py = playerPos(A.map)
    local tg = A.nodes[A.idx]
    local f = facing()
    if not px then
        -- not in the route's zone: centre on the route, north up
        local x0, x1, y0, y1 = routeBox(A)
        px, py, f = (x0 + x1) / 2, (y0 + y1) / 2, 0
    elseif not f then
        -- no facing (some instances): turn so the next node is straight ahead
        local E, N = (tg.x - px) * A.W, -(tg.y - py) * A.H
        f = (math.atan2 and math.atan2(-E, N)) or 0
    end
    local L = hud._povLast
    if not force and L and L[4] == CW and L[5] == MH and math.abs(L[1] - f) < 0.002
        and math.abs(L[2] - px) < 0.00002 and math.abs(L[3] - py) < 0.00002 then return end
    hud._povLast = { f, px, py, CW, MH }
    local c, sn = math.cos(f), math.sin(f)
    local ox, oy = CW / 2, MH * POV_PIVOT_Y
    local IW, IH, cv = hud.IW, hud.IH, hud.canvas
    local pX, pY = px * IW, py * IH
    -- map pixels (y down) to the turned view: what's ahead of you ends up above the arrow
    local function S(x, y)
        local dx, dy = x - pX, y - pY
        return ox + dx * c - dy * sn, oy + dx * sn + dy * c
    end
    for _, t in ipairs(hud.povArt) do
        local x, y = S(t._cx, t._cy)
        t:SetPoint("CENTER", cv, "TOPLEFT", x, -y)
        t:SetRotation(-f)
    end
    local n = #A.nodes
    local sx, sy = {}, {}
    for i, nd in ipairs(A.nodes) do sx[i], sy[i] = S(nd.x * IW, nd.y * IH) end
    for i = 1, n do
        local j = i % n + 1
        local l, lb, d = hud.lines[i], hud.lineBgs[i], hud.dots[i]
        if lb then lb:SetStartPoint("TOPLEFT", cv, sx[i], -sy[i]); lb:SetEndPoint("TOPLEFT", cv, sx[j], -sy[j]) end
        if l then l:SetStartPoint("TOPLEFT", cv, sx[i], -sy[i]); l:SetEndPoint("TOPLEFT", cv, sx[j], -sy[j]) end
        if d then d:SetPoint("CENTER", cv, "TOPLEFT", sx[i], -sy[i]) end
    end
    local ti = A.idx
    hud.target:ClearAllPoints()
    hud.target:SetPoint("CENTER", cv, "TOPLEFT", sx[ti], -sy[ti])
    hud.player:ClearAllPoints()
    hud.player:SetPoint("CENTER", cv, "TOPLEFT", ox, -oy)
    hud.player:SetRotation(0)
    hud.player:Show()
    hud.guide:SetStartPoint("TOPLEFT", cv, ox, -oy)
    hud.guide:SetEndPoint("TOPLEFT", cv, sx[ti], -sy[ti])
    hud.guide:Show()
end

-- the per-frame POV driver: on only while it has something to turn; never left running idle
function syncPov()
    if not (hud and hud.povDrv) then return end
    local on = hud:IsShown() and povOn() and Route.active ~= nil
    hud.povDrv:SetScript("OnUpdate", on and function() povDraw(false) end or nil)
    if not on then hud._povLast = nil end
end

local function routeEstGph(A)
    if not (A and A.item and A.map) then return nil end
    for _, z in ipairs(Route.Zones(A.item)) do
        if z.map == A.map then return z.gph, z.measured end
    end
    return nil
end

-- fill a one-line FontString from parts, most important first, dropping parts from the end until it
-- fits: a line is never cut off with "..."
local function fitLine(fs, parts, room, sep)
    local n = #parts
    while n >= 1 do
        fs:SetText(table.concat(parts, sep, 1, n))
        if n == 1 or (fs:GetStringWidth() or 0) <= room then return end
        n = n - 1
    end
end

-- respawn-aware pacing: how a lap compares with the respawn estimate. Laps much shorter than the
-- respawn time mean you're arriving before the nodes are back.
-- returns state ("ahead", "pace", "ready"), the lap seconds used, whether that's an estimate
function Route.Pace(A)
    A = A or Route.active
    if not A then return nil end
    local resp = math.max(1, db().respawn or 300)
    local lap, est = A.lastLap, false
    if not lap then lap, est = (A.len or 0) / MOUNT_YPS + #A.nodes * GATHER_S * 0.5, true end
    local r = lap / resp
    local state = (A.waiting or r < 0.75) and "ahead" or (r < 1 and "pace" or "ready")
    return state, lap, est, resp
end
local PACE_COLOR = { ready = { 0.18, 0.8, 0.443 }, pace = { 0, 0.812, 1 }, ahead = { 1, 0.69, 0.13 } }
local PACE_ORDER = { "ready", "pace", "ahead" }
local function paintPace(m, state)
    if not m.pace then
        m.pace = {}
        for i = 1, 3 do
            local t = m:CreateTexture(nil, "ARTWORK", nil, 2)
            t:SetHeight(2)
            m.pace[i] = t
        end
        local function place()
            local w = math.max(30, (m:GetWidth() or 120) - 8)
            local seg = (w - 4) / 3
            for i, t in ipairs(m.pace) do
                t:ClearAllPoints(); t:SetPoint("TOPLEFT", m, "TOPLEFT", 4 + (i - 1) * (seg + 2), -2); t:SetWidth(seg)
            end
        end
        m:HookScript("OnSizeChanged", place); place()
    end
    for i, key in ipairs(PACE_ORDER) do
        local c = PACE_COLOR[key]
        m.pace[i]:SetColorTexture(c[1], c[2], c[3], key == state and 1 or 0.18)
        m.pace[i]:SetShown(state ~= nil)
    end
end

-- rolling numbers: the footer's gold an hour and earned value roll to each new value over 0.30s
-- (eased out) instead of jumping. A short driver re-draws the footer while it rolls, then stops.
-- They snap when the window has just opened, is hidden, or the value hasn't changed.
local function rolled(m, key, target)
    m.roll = m.roll or {}
    local R = m.roll[key]
    if target == nil then m.roll[key] = nil; return nil end
    if not R or m.rollSnap or not m:IsVisible() then
        m.roll[key] = { cur = target, from = target, to = target, k = 1 }
        return target
    end
    if R.to ~= target then
        R.from, R.to, R.k = R.cur, target, 0
        if math.abs(R.to - R.from) < 1 then R.cur, R.k = target, 1; return target end
        m.rollDrv = m.rollDrv or CreateFrame("Frame", nil, m)
        if not m.rollDrv:GetScript("OnUpdate") then
            m.rollDrv:SetScript("OnHide", function(self) self:SetScript("OnUpdate", nil) end)
            m.rollDrv:SetScript("OnUpdate", function(self, el)
                local busy = false
                for _, r in pairs(m.roll) do
                    if r.k < 1 then
                        r.k = math.min(1, r.k + (el or 0.016) / 0.30)
                        r.cur = r.from + (r.to - r.from) * (1 - (1 - r.k) ^ 3)
                        if r.k < 1 then busy = true else r.cur = r.to end
                    end
                end
                m.rolling = true; Route.UpdateMoney(); m.rolling = nil
                if not busy then self:SetScript("OnUpdate", nil) end
            end)
        end
    end
    return R.cur
end

-- the gold panel: a 2-line footer under the map; hover it for the full breakdown
function Route.UpdateMoney()
    if not (hud and hud:IsShown() and hud.money) then return end
    if dockOn() then return Route.UpdateDock() end
    local m = hud.money
    local A, S, Money = Route.active, Route.session, ns.Prices.Money
    local secs, value, priced, items, rows = 0, 0, true, 0, {}
    if S then
        secs = S.secs
        value, priced = Route.SessionValue(S)
        if secs >= 30 and value > 0 and (not S.lastSpark or secs - S.lastSpark >= 30) then
            S.lastSpark = secs
            S.gphHist = S.gphHist or {}
            S.gphHist[#S.gphHist + 1] = value * 3600 / secs
            if #S.gphHist > 24 then table.remove(S.gphHist, 1) end
        end
        for id, n in pairs(S.gained) do
            items = items + n
            local p = ns.Prices.Get(id)
            rows[#rows + 1] = { id = id, n = n, v = p and p * n or 0 }
        end
        table.sort(rows, function(a, b) return a.v > b.v end)
    end
    local estGph = routeEstGph(A)
    local estTxt = (estGph and estGph > 0) and ("Est. " .. Money(estGph)) or nil
    local SEP = ns.Gray("  ·  ")
    -- line 1: gold per hour, then how settled it is, then the estimate
    local l1 = {}
    local showGph = rolled(m, "gph", (secs >= 60 and value > 0) and math.floor(value * 3600 / secs) or nil)
    local showVal = rolled(m, "val", value > 0 and math.floor(value) or nil)
    m.rollSnap = nil
    if secs >= 60 and value > 0 then
        l1[1] = ns.Accent(Money(math.floor(showGph or 0)) .. "/hr")
        if secs < 600 then l1[#l1 + 1] = ns.Gray("Settling") end
        if estTxt then l1[#l1 + 1] = ns.Gray(estTxt) end
    elseif estTxt then
        l1[1] = ns.Accent("~" .. Money(estGph) .. "/hr")
        l1[2] = ns.Gray("Estimate")
        l1[3] = ns.Gray(secs < 60 and "Live in 1m" or "No loot yet")
    else
        l1[1] = ns.Gray("--/hr")
        l1[2] = ns.Gray(secs < 60 and "After 1 min" or "No AH price")
    end
    -- line 2: this run's time, the best item so far, what it's all worth
    local top = rows[1]
    local l2 = { clock(secs) }
    l2[#l2 + 1] = top and (top.n .. "x " .. ns.ItemName(top.id)) or ns.Gray("No loot yet")
    l2[#l2 + 1] = value > 0 and Money(math.floor(showVal or value)) or ns.Gray("0")
    local pace, lapSecs, lapEst, resp = Route.Pace(A)
    if m.rolling then   -- mid-roll: only the two lines change; skip the rest
        local room = math.max(60, (m:GetWidth() or hudW()) - 22)
        if pace == "ahead" then l2[#l2 + 1] = ns.Color("ffffb020", "Ahead of spawns") end
        fitLine(m.line1, l1, room, SEP); fitLine(m.line2, l2, room, SEP)
        return
    end
    paintPace(m, pace)
    if pace == "ahead" then l2[#l2 + 1] = ns.Color("ffffb020", "Ahead of spawns") end
    local room = math.max(60, (m:GetWidth() or hudW()) - 22)     -- clear of the resize grip
    fitLine(m.line1, l1, room, SEP)
    fitLine(m.line2, l2, room, SEP)
    m:SetHeight(44)
    -- everything else waits in the hover tooltip
    local tip = {}
    tip[#tip + 1] = { ns.Gray("This run ") .. clock(secs) .. ns.Gray("   Items ") .. items .. ns.Gray("   Earned ") .. (value > 0 and Money(value) or "0") }
    if pace then
        local word = pace == "ahead" and ns.Color("ffffb020", "Ahead of spawns · Widen loop")
            or (pace == "pace" and ns.Accent("On pace") or ns.Color("ff2ecc71", "On pace · nodes back each lap"))
        tip[#tip + 1] = { ns.Gray("Pace ") .. word, ns.Gray(string.format("Lap %s%s vs respawn ~%s", clock(lapSecs), lapEst and " (est.)" or "", clock(resp))) }
    end
    if A and A.combo then tip[#tip + 1] = { ns.Gray("Combo route: ") .. ns.Color("ff00cfff", "ore") .. ns.Gray(" and ") .. ns.Color("ff2ecc71", "herbs") .. ns.Gray(" on one loop") } end
    if estTxt then
        local live = (Route.LIVE_POOL and Route.LIVE_POOL[A.kind]) or 0.25
        tip[#tip + 1] = { ns.Gray(string.format("Estimate assumes ~%d%% of spots are up, solo farming, and a 5%% AH cut.", math.floor(live * 100 + 0.5))) }
    end
    for i = 1, math.min(5, #rows) do
        local r = rows[i]
        tip[#tip + 1] = { string.format("|T%s:14:14|t %d x %s", ns.ItemIcon(r.id), r.n, ns.ItemName(r.id)), r.v > 0 and Money(r.v) or ns.Gray("No price") }
    end
    if #rows > 5 then tip[#tip + 1] = { ns.Gray(string.format("+ %d more item%s", #rows - 5, #rows - 5 == 1 and "" or "s")) } end
    local _, from = ns.Prices.Get(A and A.item)
    local age = from == "your scan" and ns.Prices.AgeText(A.item)
    tip[#tip + 1] = { ns.Gray("Prices: ") .. (from and ns.Accent(from) or ns.Gray("None yet - visit the auction house")) ..
        (age and ns.Gray("  " .. age) or "") .. (priced and "" or ns.Gray("  (some items unpriced)")) }
    local goals = Route.Goals()
    if #goals > 0 then
        tip[#tip + 1] = { ns.Gray("Shopping list") }
        for i = 1, math.min(5, #goals) do
            local g = goals[i]
            local t = string.format("%s  %d / %d", ns.ItemName(g.id), math.min(g.have, g.need), g.need)
            tip[#tip + 1] = { g.have >= g.need and ns.Green(t .. "  Done") or t }
        end
    end
    m.tip = tip
    if m.tipOpen then m:ShowTip() end
    fitHeight()
end

-- toast pills: small notes stacked above the route footer (node gathered, goal reached, lap done).
-- At most 3 at once, the oldest leaves first. Each one rises and fades in (0.18s), stays 2.4s, fades
-- out (0.25s); the rest slide down into its place. All native animations plus a short slide driver.
local TOAST_H, TOAST_GAP, TOAST_MAX = 20, 4, 3
local toasts, toastPool = {}, {}
local toastSlide
local function toastBase()
    local chain = hud.chainCard and hud.chainCard:IsShown()
    return chain and (32 + hud.chainCard:GetHeight() + 6) or 32
end
local function layoutToasts(instant)
    local base = toastBase()
    for i, t in ipairs(toasts) do
        t.ty = base + (#toasts - i) * (TOAST_H + TOAST_GAP)    -- newest lowest, nearest the footer
        if instant or not t.y then t.y = t.ty; t:ClearAllPoints(); t:SetPoint("BOTTOMRIGHT", hud.canvas, "BOTTOMRIGHT", -6, t.y) end
    end
    toastSlide = toastSlide or CreateFrame("Frame", nil, hud)
    toastSlide:SetScript("OnUpdate", function(self, el)
        local busy = false
        for _, t in ipairs(toasts) do
            if t.y ~= t.ty then
                local step = (t.ty - t.y) * math.min(1, (el or 0.016) * 14)
                if math.abs(t.ty - t.y) < 0.5 then t.y = t.ty else t.y = t.y + step; busy = true end
                t:ClearAllPoints(); t:SetPoint("BOTTOMRIGHT", hud.canvas, "BOTTOMRIGHT", -6, math.floor(t.y + 0.5))
            end
        end
        if not busy then self:SetScript("OnUpdate", nil) end
    end)
end
local function removeToast(t)
    for i, x in ipairs(toasts) do if x == t then table.remove(toasts, i) break end end
    t:Hide(); t.y = nil
    toastPool[#toastPool + 1] = t
    if hud and hud:IsShown() then layoutToasts() end
end
local function newToast()
    local t = table.remove(toastPool)
    if t then return t end
    t = CreateFrame("Frame", nil, hud.canvas)
    t:SetFrameLevel(hud.canvas:GetFrameLevel() + 32)
    t:SetHeight(TOAST_H)
    t.bg = ns.BorderPill(t, "BACKGROUND", 0):Follow(t)
    t.icon = t:CreateTexture(nil, "OVERLAY"); t.icon:SetSize(12, 12); t.icon:SetPoint("LEFT", 8, 0)
    t.text = t:CreateFontString(nil, "OVERLAY"); t.text:SetFontObject(ns.fontMicro or ns.font)
    t.text:SetPoint("LEFT", t.icon, "RIGHT", 5, 0); t.text:SetJustifyH("LEFT"); t.text:SetWordWrap(false)
    local ag = t:CreateAnimationGroup()
    local d = ag:CreateAnimation("Translation"); d:SetOrder(1); d:SetDuration(0); d:SetOffset(0, -8)
    local a = ag:CreateAnimation("Alpha"); a:SetOrder(2); a:SetFromAlpha(0); a:SetToAlpha(1); a:SetDuration(0.18); a:SetSmoothing("OUT")
    local u = ag:CreateAnimation("Translation"); u:SetOrder(2); u:SetOffset(0, 8); u:SetDuration(0.18); u:SetSmoothing("OUT")
    local hold = ag:CreateAnimation("Alpha"); hold:SetOrder(3); hold:SetFromAlpha(1); hold:SetToAlpha(1); hold:SetDuration(2.4)
    local out = ag:CreateAnimation("Alpha"); out:SetOrder(4); out:SetFromAlpha(1); out:SetToAlpha(0); out:SetDuration(0.25)
    ag:SetScript("OnFinished", function() removeToast(t) end)
    t.anim = ag
    return t
end
function Route.Toast(text, kind)
    if not (hud and hud:IsShown() and hud.canvas and hud.canvas:IsVisible()) then return end
    while #toasts >= TOAST_MAX do local old = toasts[1]; old.anim:Stop(); removeToast(old) end
    local t = newToast()
    local goal = kind == "goal"
    local c = goal and { 0.18, 0.8, 0.443 } or ns.T.accent
    t.bg:SetFill(0.02, 0.025, 0.03, 0.94); t.bg:SetEdge(c[1], c[2], c[3], 0.9)
    if goal then
        t.icon:SetTexture("Interface\\AddOns\\Supplyline\\Media\\UI\\CheckCircle"); t.icon:SetSize(12, 12); t.icon:SetVertexColor(1, 1, 1, 1)
    else
        t.icon:SetTexture("Interface\\AddOns\\Supplyline\\Media\\UI\\PillDisc"); t.icon:SetSize(6, 6); t.icon:SetVertexColor(c[1], c[2], c[3], 1)
    end
    t.text:SetFontObject(ns.fontMicro or ns.font)
    t.text:SetText(text)
    local maxW = math.max(80, (hud.canvas:GetWidth() or 200) - 12)
    t:SetWidth(math.min(maxW, math.ceil(t.text:GetStringWidth() or 60) + 30))
    toasts[#toasts + 1] = t
    t:Show()
    layoutToasts()
    t.y = t.ty; t:ClearAllPoints(); t:SetPoint("BOTTOMRIGHT", hud.canvas, "BOTTOMRIGHT", -6, t.y)
    t.anim:Stop(); t.anim:Play()
end
function Route.ClearToasts()
    for i = #toasts, 1, -1 do local t = toasts[i]; t.anim:Stop(); removeToast(t) end
end

-- auto-chain: when the route's reagent reaches its shopping-list goal, a small card on the map offers the
-- next item still to get. Built the first time it's needed; never blocks the map's buttons.
function Route.ShowChain()
    local C = Route.chain
    if not (hud and hud.canvas) then return end
    local card = hud.chainCard
    if not C then if card then card:Hide() end return end
    if not card then
        card = CreateFrame("Frame", nil, hud.canvas)
        card:SetFrameLevel(hud.canvas:GetFrameLevel() + 30)
        card:SetPoint("BOTTOMLEFT", hud.canvas, "BOTTOMLEFT", 6, 32)
        card:SetPoint("BOTTOMRIGHT", hud.canvas, "BOTTOMRIGHT", -6, 32)
        card:SetHeight(56)
        card.bg = ns.BorderPill(card, "BACKGROUND", 0):Follow(card)
        card.bg:SetFill(0.03, 0.06, 0.05, 0.94); card.bg:SetEdge(0.18, 0.8, 0.443, 0.55)
        card.check = card:CreateTexture(nil, "OVERLAY")
        card.check:SetTexture("Interface\\AddOns\\Supplyline\\Media\\UI\\CheckCircle")
        card.check:SetSize(14, 14); card.check:SetPoint("TOPLEFT", 12, -8)
        card.text = card:CreateFontString(nil, "OVERLAY"); card.text:SetFontObject(ns.font)
        card.text:SetPoint("LEFT", card.check, "RIGHT", 6, 0); card.text:SetJustifyH("LEFT"); card.text:SetWordWrap(false)
        card.close = ns.CloseButton(card, function() Route.chain = nil; card:Hide() end)
        card.close:SetPoint("TOPRIGHT", -6, -4)
        card.go = ns.FlatButton(card, "", 120, 22, function()
            local nxt = Route.chain and Route.chain.nextID
            Route.chain = nil; card:Hide()
            if nxt then Route.Start(nxt) end
        end, "solid")
        card.go:SetPoint("BOTTOMLEFT", 10, 6); card.go:SetPoint("BOTTOMRIGHT", -10, 6)
        hud.chainCard = card
    end
    card.text:SetText(ns.Green(math.min(C.have, C.need) .. "/" .. C.need) .. "  " .. ns.ItemName(C.done))
    card.go:SetText("Switch \226\134\146 " .. ns.ItemName(C.nextID))
    card.go:ClearAllPoints(); card.go:SetPoint("BOTTOMLEFT", 10, 6); card.go:SetPoint("BOTTOMRIGHT", -10, 6)
    card:Show()
    if ns.SpringPop then ns.SpringPop(card.check, 0.5, 1.18, 0.22) end
    if #toasts > 0 then layoutToasts() end
end

-- the session's numbers, and one point on the gold-per-hour chart every 30 seconds
local function sessionNumbers()
    local S = Route.session
    if not S then return 0, 0, true end
    local secs = S.secs
    local value, priced = Route.SessionValue(S)
    if secs >= 30 and value > 0 and (not S.lastSpark or secs - S.lastSpark >= 30) then
        S.lastSpark = secs
        S.gphHist = S.gphHist or {}
        S.gphHist[#S.gphHist + 1] = value * 3600 / secs
        if #S.gphHist > 24 then table.remove(S.gphHist, 1) end
    end
    return secs, value, priced
end

local ROUTE_WORD = { ore = "Mining Route", herb = "Herbalism Route", pool = "Fishing Route", mob = "Farming Route" }

-- the dock: header, live yield, shopping-list rows, footer chips; then the window's height
function Route.UpdateDock()
    if not (hud and hud.dock) then return end
    local d, A, S = hud.dock, Route.active, Route.session
    local secs, value = sessionNumbers()
    -- header
    if A then
        d.title:SetText(ns.KeyIcon(ROUTE_SOURCE[A.kind] or "nodes", 16) .. ns.Accent(ns.ItemName(A.item) .. (db().combine and " +" or "")))
        d.sub:SetText(ns.Gray(ns.ZoneName(A.map) .. " " .. (ROUTE_WORD[A.kind] or "Route")))
    else
        d.title:SetText(ns.Accent("Supplyline Dock"))
        d.sub:SetText(ns.Gray("No route running"))
    end
    local s = math.floor(secs)
    d.timer:SetText(string.format("%02d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60))
    -- live yield: the number, how it compares with your average on this route, and the chart
    local live = (secs >= 60 and value > 0) and (value * 3600 / secs) or nil
    local est = routeEstGph(A)
    local h = A and SupplylineDB.routeHistory[histKey(A.item, A.map)]
    local avg, avgWord = nil, "avg"
    if h and h.secs and h.secs >= 600 and (h.value or 0) > 0 then avg = h.value * 3600 / h.secs
    elseif est and est > 0 then avg, avgWord = est, "est." end
    local shown = live or est
    if shown and shown >= 10000 then
        d.gph:SetText(math.floor(shown / 10000 + 0.5) .. ns.Gray(" g/hr"))
    elseif shown then
        d.gph:SetText(ns.Money(shown) .. ns.Gray(" /hr"))
    else
        d.gph:SetText(ns.Gray("--") .. ns.Gray(" g/hr"))
    end
    d.gphNote:SetText(live and "" or ns.Gray(shown and "estimate" or ""))
    local G = { 0.25, 0.85, 0.45 }
    if live and secs >= 600 and avg and avg > 0 then
        local pct = math.floor((live - avg) / avg * 100 + 0.5)
        d.delta.text:SetText(string.format("%+d%% vs %s", pct, avgWord))
        if pct >= 0 then
            d.delta.text:SetTextColor(G[1], G[2], G[3]); d.delta.fill:SetColor(0.06, 0.16, 0.09, 1)
        else
            d.delta.text:SetTextColor(0.62, 0.64, 0.68); d.delta.fill:SetColor(0.10, 0.10, 0.12, 1)
        end
    else
        d.delta.text:SetText(A and (secs < 60 and "Starting" or "Settling") or "Idle")
        d.delta.text:SetTextColor(0.62, 0.64, 0.68); d.delta.fill:SetColor(0.10, 0.10, 0.12, 1)
    end
    d.delta:SetWidth(math.ceil(d.delta.text:GetStringWidth() or 60) + 18)
    -- goals: one row each
    local goals = Route.Goals()
    local ROW = 30
    for i, goal in ipairs(goals) do
        local r = d.rows[i] or Route._DockRow(i)
        r.goal = goal
        local done = goal.have >= goal.need
        r.name:SetText(ns.ItemName(goal.id))
        r.count:SetText((done and ns.Green or ns.Gray)(math.min(goal.have, goal.need) .. " / " .. goal.need))
        local frac = math.min(1, goal.have / math.max(1, goal.need))
        local c = done and G or ns.T.accent
        r.fill:SetVertexColor(c[1], c[2], c[3], 1)
        r.frac = frac
        r:Show()
    end
    for i = #goals + 1, #d.rows do d.rows[i]:Hide() end
    d.goalHead:SetShown(#goals > 0)
    -- footer chips
    d.lockChip:SetText(db().locked and "HUD Locked" or "HUD Unlocked")
    d.trackChip:SetText(db().autoTrack and "Auto-tracking On" or "Auto-tracking Off")
    Route._DockLayout(#goals, ROW)
    if d.spark then d.spark:SetValues(S and S.gphHist) end
    fitHeight()
end

local function applyHudLook()
    if not hud then return end
    hud:SetScale(db().scale or 1)
    local baseAlpha = db().alpha or 0.85
    if db().combatFade ~= false and Route.inCombat then
        hud:SetAlpha(math.max(0.20, baseAlpha * 0.38))
    else
        hud:SetAlpha(baseAlpha)
    end
    local glass = db().glass and true or false
    if glass then
        hud:SetBackdropColor(0, 0, 0, 0.28)
        hud:SetBackdropBorderColor(0, 0, 0, 0)
        if hud._shadow then hud._shadow:Hide() end
        if hud._topHi then hud._topHi:Hide() end
    elseif dockOn() then
        hud:SetBackdropColor(0.035, 0.048, 0.058, 0.95)
        hud:SetBackdropBorderColor(0.17, 0.30, 0.36, 1)
        if hud._shadow then hud._shadow:Show() end
        if hud._topHi then hud._topHi:Show() end
    else
        hud:SetBackdropColor(0.02, 0.02, 0.025, 0.82)
        hud:SetBackdropBorderColor(ns.T.border[1], ns.T.border[2], ns.T.border[3], 1)
        if hud._shadow then hud._shadow:Show() end
        if hud._topHi then hud._topHi:Show() end
    end
    local locked = db().locked and true or false
    hud:EnableMouse(not locked)
    if hud.money then hud.money:EnableMouse(not locked) end
    if hud.grip then hud.grip:SetShown(not locked) end
    if hud.lock then
        hud.lock.t:SetTexture(locked and "Interface\\AddOns\\Supplyline\\Media\\UI\\LockClosed" or "Interface\\AddOns\\Supplyline\\Media\\UI\\LockOpen")
        if locked then
            hud.lock.t:SetVertexColor(ns.T.accent[1], ns.T.accent[2], ns.T.accent[3], 1)
        else
            hud.lock.t:SetVertexColor(ns.T.dim[1], ns.T.dim[2], ns.T.dim[3], 1)
        end
    end
end

----------------------------------------------------------------------------------------------------
-- route options: a Supplyline panel (not the game's dropdown) where every switch reads at a glance:
-- a cyan filled circle and "On", or an empty ring and "Off"
----------------------------------------------------------------------------------------------------
local opt
local OPT_W, ROW_H, OPT_PAD = 340, 24, 12

local function optionPages()
    local function flag(key, rebuild)
        return function() return db()[key] and true or false end,
            function() db()[key] = not db()[key]; if rebuild then Route.Rebuild() else ns.Fire("ROUTE_CHANGED") end end
    end
    local function T(label, key, rebuild, note)
        local get, set = flag(key, rebuild)
        return { kind = "toggle", label = label, get = get, set = set, note = note }
    end
    local P = ns.Prices
    local sources = { { "auto", "Best available" } }
    for _, src in ipairs(P.SOURCES) do sources[#sources + 1] = { src.key, src.name .. (src.ok() and "" or "  (not loaded)") } end
    return {
        { key = "show", label = "Show", rows = {
            T("Route lines on the minimap", "minimapLines"),
            T("Line from you to the next node", "guideLine"),
            T("Node dots on the minimap", "minimap"),
            T("Loop on the world map", "worldmap"),
            T("Map art in this window", "art"),
            { kind = "toggle", label = "Colorblind-safe pin colors", get = function() return SupplylineDB.pins.colorblind and true or false end,
              set = function() SupplylineDB.pins.colorblind = not SupplylineDB.pins.colorblind; ns.ApplyPinPalette() end },
            { kind = "seg", label = "View", options = { { "route", "Fit the route" }, { "near", "Around me" }, { "zone", "Whole zone" } },
              get = function() local z = db().zoom; return (z == "near" or z == "zone") and z or "route" end,
              set = function(v) db().zoom = v; ns.Fire("ROUTE_CHANGED") end },
        } },
        { key = "nodes", label = "Nodes", rows = {
            T("Both gathering professions on one loop", "combine", true),
            T("Skip nodes gathered recently", "skipRecent"),
            T("Use my gathering history", "history", true),
            T("Drop spots that never had a node", "prune", true),
            T("Include nodes above my skill", "includeAbove", true),
            T("Skip far-off single nodes", "skipIsolated", true),
            { kind = "seg", label = "Respawn time (an estimate)", options = { { 180, "3 min" }, { 300, "5 min" }, { 480, "8 min" }, { 720, "12 min" }, { 1200, "20 min" } },
              get = function() return db().respawn or 300 end, set = function(v) db().respawn = v end },
            { kind = "note", text = "WoW doesn't publish respawn times. This is a guess used to skip and fade nodes you just gathered. A node often comes back at a different spot in the zone, so a timer can finish and the spot still be empty." },
            { kind = "seg", label = "Rank zones by", options = { { "travel", "Least travel" }, { "gold", "Gold per hour" }, { "skill", "Skill-ups" } },
              get = function() return db().rank or "travel" end,
              set = function(v) db().rank = v; Route.Rebuild(); if ns.ListChanged then ns.ListChanged() end end },
        } },
        { key = "prices", label = "Prices", rows = {
            { kind = "radio", label = "Prices from", options = sources,
              get = function() return SupplylineDB.price.source or "auto" end,
              set = function(v) SupplylineDB.price.source = v; Route.ClearCache(); ns.Fire("PRICES_CHANGED") end },
            { kind = "seg", label = "TSM price to use", options = { { "DBMinBuyout", "Lowest buyout" }, { "DBMarket", "Market value" }, { "DBRegionMarketAvg", "Region average" } },
              get = function() return SupplylineDB.price.tsm or "DBMinBuyout" end,
              set = function(v) SupplylineDB.price.tsm = v; ns.Fire("PRICES_CHANGED") end },
            { kind = "toggle", label = "Update prices when I open the auction house",
              get = function() return SupplylineDB.price.autoScan ~= false end,
              set = function() SupplylineDB.price.autoScan = SupplylineDB.price.autoScan == false end },
            { kind = "button", label = "Refresh Prices Now", fn = function() ns.Fire("PRICES_CHANGED"); ns.Print("Prices refreshed from " .. P.SourceLabel() .. ".") end },
        } },
        { key = "window", label = "Window", rows = {
            T("Waypoint to the next node", "autoWaypoint"),
            T("Turn on Find Minerals / Find Herbs", "autoTrack"),
            T("Stop when shopping-list goals are done", "stopAtGoal"),
            T("Dim route window in combat", "combatFade"),
            { kind = "toggle", label = "Lock this window", get = function() return db().locked and true or false end,
              set = function() db().locked = not db().locked; applyHudLook(); if Route.UpdateDock then Route.UpdateDock() end end },
            { kind = "toggle", label = "Glass mode (borderless)", get = function() return db().glass and true or false end,
              set = function() db().glass = not db().glass; applyHudLook() end },
            { kind = "toggle", label = "Unified farming dock", get = function() return db().dock and true or false end,
              set = function()
                  db().dock = not db().dock
                  if db().dock then
                      if (db().w or DEFAULT_HUD_W) < DOCK_W then db().w = DOCK_W end
                      if (db().mapH or DEFAULT_MAP_H) < DOCK_MAP_H then db().mapH = DOCK_MAP_H end
                  end
                  applyHudLook(); Route.ApplyDock()
              end },
            { kind = "seg", label = "Opacity", options = { { 0.4, "40%" }, { 0.6, "60%" }, { 0.85, "85%" }, { 1, "100%" } },
              get = function() return db().alpha or 0.85 end, set = function(v) db().alpha = v; applyHudLook() end },
            { kind = "seg", label = "Size", options = { { 0.8, "80%" }, { 1, "100%" }, { 1.25, "125%" }, { 1.5, "150%" } },
              get = function() return db().scale or 1 end, set = function(v) db().scale = v; applyHudLook() end },
        } },
    }
end

local function buildOptions()
    local A = ns.T.accent
    opt = CreateFrame("Frame", "SupplylineRouteOptions", UIParent, "BackdropTemplate")
    opt:SetFrameStrata("DIALOG"); opt:SetWidth(OPT_W)
    ns.SkinFrame(opt, { 0.03, 0.035, 0.045, 0.97 }, ns.T.border)
    ns.AddShadow(opt, 10)
    opt:EnableMouse(true); opt:SetClampedToScreen(true)
    tinsert(UISpecialFrames, "SupplylineRouteOptions")          -- Escape closes it
    opt.title = opt:CreateFontString(nil, "OVERLAY"); opt.title:SetFontObject(ns.fontBig)
    opt.title:SetPoint("TOPLEFT", OPT_PAD, -10); opt.title:SetText(ns.Accent("Route Options"))
    local close = ns.FlatButton(opt, "X", 22, 22, function() opt:Hide() end)
    close:SetPoint("TOPRIGHT", -8, -8)
    -- a click anywhere else closes it
    local catcher = CreateFrame("Button", nil, UIParent)
    catcher:SetAllPoints(UIParent); catcher:SetFrameStrata("DIALOG"); catcher:SetFrameLevel(math.max(0, opt:GetFrameLevel() - 1))
    catcher:SetScript("OnClick", function() opt:Hide() end); catcher:Hide()
    opt:SetScript("OnShow", function() catcher:Show() end)
    opt:SetScript("OnHide", function() catcher:Hide() end)

    opt.pages = optionPages()
    opt.tabs, opt.rows = {}, {}
    local prev
    for i, pg in ipairs(opt.pages) do
        local t = ns.FlatButton(opt, pg.label, 60, 24, function() opt.OpenPage(pg.key) end)
        if prev then t:SetPoint("LEFT", prev, "RIGHT", 6, 0) else t:SetPoint("TOPLEFT", OPT_PAD, -40) end
        t.key = pg.key
        opt.tabs[i] = t; prev = t
    end
    opt.body = CreateFrame("Frame", nil, opt)
    opt.body:SetPoint("TOPLEFT", OPT_PAD, -74); opt.body:SetWidth(OPT_W - OPT_PAD * 2)

    -- the route's actions, always at the bottom
    opt.actions = {}
    for _, a in ipairs({ { "Skip Node", function() Route.Advance() end }, { "Reverse", function() Route.Reverse() end },
        { "From Nearest", function() Route.FromNearest() end }, { "Reset Session", function() Route.ResetSession() end },
        { "Stop Route", function() Route.Stop(); opt:Hide() end } }) do
        opt.actions[#opt.actions + 1] = ns.FlatButton(opt, a[1], 60, 24, a[2])
    end
    opt.div = opt:CreateTexture(nil, "ARTWORK"); opt.div:SetColorTexture(ns.T.border[1], ns.T.border[2], ns.T.border[3], 1); opt.div:SetHeight(1)

    local pool = {}
    local function label(parent, micro)
        local f = parent:CreateFontString(nil, "OVERLAY"); f:SetFontObject(micro and (ns.fontWorldMicro or ns.font) or (ns.fontWorld or ns.font))
        f:SetJustifyH("LEFT"); f:SetWordWrap(false)
        return f
    end
    -- one on/off row: the whole row is the switch
    local function toggleRow(i)
        local r = CreateFrame("Button", nil, opt.body)
        r:SetHeight(ROW_H)
        r.dot = ns.RoundCheck(r, 14); r.dot:SetPoint("LEFT", 2, 0); r.dot:EnableMouse(false)
        r.text = label(r); r.text:SetPoint("LEFT", r.dot, "RIGHT", 8, 0)
        r.state = label(r, true); r.state:SetPoint("RIGHT", -4, 0)
        r.text:SetPoint("RIGHT", r.state, "LEFT", -8, 0)
        local hl = r:CreateTexture(nil, "HIGHLIGHT"); hl:SetAllPoints(); hl:SetColorTexture(A[1], A[2], A[3], 0.07)
        r:SetScript("OnClick", function(self) if self.spec then self.spec.set(); ns.PlayUISound("tab"); opt.Refresh() end end)
        r:SetScript("OnEnter", function() ns.HoverSound() end)
        return r
    end
    local function paintToggle(r, on, labelText)
        r.dot:SetChecked(on)
        r.text:SetText(labelText)
        r.text:SetTextColor(on and 1 or 0.62, on and 1 or 0.63, on and 1 or 0.67)
        r.state:SetText(on and ns.Accent("On") or ns.Gray("Off"))
    end

    function opt.Refresh()
        for _, t in ipairs(opt.tabs) do if t.key == opt.page then t:LockHighlight() else t:UnlockHighlight() end end
        -- one pool per kind of row, reused every time
        for _, list in pairs(pool) do for _, w in ipairs(list) do w:Hide() end end
        local used = {}
        local function take(kind)
            pool[kind] = pool[kind] or {}
            used[kind] = (used[kind] or 0) + 1
            local w = pool[kind][used[kind]]
            if not w then
                if kind == "toggle" then w = toggleRow()
                elseif kind == "head" then
                    w = CreateFrame("Frame", nil, opt.body); w:SetHeight(20)
                    w.text = label(w, true); w.text:SetPoint("BOTTOMLEFT", 2, 3)
                elseif kind == "seg" then
                    w = CreateFrame("Frame", nil, opt.body); w.btns = {}
                elseif kind == "note" then
                    w = CreateFrame("Frame", nil, opt.body)
                    w.text = w:CreateFontString(nil, "OVERLAY"); w.text:SetFontObject(ns.fontMicro or ns.font)
                    w.text:SetPoint("TOPLEFT", 2, 0); w.text:SetJustifyH("LEFT"); w.text:SetWordWrap(true)
                    w.text:SetTextColor(0.62, 0.64, 0.68)
                elseif kind == "button" then
                    w = CreateFrame("Frame", nil, opt.body); w:SetHeight(30)
                    w.b = ns.FlatButton(w, "", 100, 24, function(self) if self.fn then self.fn() end end)
                    w.b:SetPoint("LEFT", 0, 0)
                end
                w.kind = kind
                pool[kind][used[kind]] = w
            end
            w:Show()
            return w
        end
        local y = 0
        local width = OPT_W - OPT_PAD * 2
        local page
        for _, pg in ipairs(opt.pages) do if pg.key == opt.page then page = pg end end
        for _, spec in ipairs(page.rows) do
            if spec.kind == "toggle" then
                local r = take("toggle"); r.spec = spec
                r:ClearAllPoints(); r:SetPoint("TOPLEFT", 0, -y); r:SetWidth(width)
                paintToggle(r, spec.get(), spec.label)
                y = y + ROW_H
            elseif spec.kind == "radio" then
                if y > 0 then y = y + 6 end
                local h = take("head"); h.text:SetText(ns.Gray(spec.label))
                h:ClearAllPoints(); h:SetPoint("TOPLEFT", 0, -y); h:SetWidth(width); y = y + 22
                local cur = spec.get()
                for _, o in ipairs(spec.options) do
                    local r = take("toggle")
                    r.spec = { set = function() spec.set(o[1]) end }
                    r:ClearAllPoints(); r:SetPoint("TOPLEFT", 0, -y); r:SetWidth(width)
                    paintToggle(r, cur == o[1], o[2])
                    r.state:SetText(cur == o[1] and ns.Accent("In use") or "")
                    y = y + ROW_H
                end
            elseif spec.kind == "seg" then
                if y > 0 then y = y + 6 end
                local h = take("head"); h.text:SetText(ns.Gray(spec.label))
                h:ClearAllPoints(); h:SetPoint("TOPLEFT", 0, -y); h:SetWidth(width); y = y + 22
                local w = take("seg")
                for _, b in ipairs(w.btns) do b:Hide() end
                local cur = spec.get()
                local x, rowY = 0, 0
                for k, o in ipairs(spec.options) do
                    local b = w.btns[k]
                    if not b then
                        b = ns.FlatButton(w, "", 40, 24, function(self) if self.pick then self.pick() ; ns.PlayUISound("tab"); opt.Refresh() end end)
                        w.btns[k] = b
                    end
                    b:SetText(o[2]); b.pick = function() spec.set(o[1]) end
                    if x > 0 and x + b:GetWidth() > width then x, rowY = 0, rowY + 28 end
                    b:ClearAllPoints(); b:SetPoint("TOPLEFT", x, -rowY)
                    if cur == o[1] then b:LockHighlight() else b:UnlockHighlight() end
                    b:Show()
                    x = x + b:GetWidth() + 6
                end
                w:ClearAllPoints(); w:SetPoint("TOPLEFT", 0, -y); w:SetSize(width, rowY + 24)
                y = y + rowY + 24 + 6
            elseif spec.kind == "note" then
                local w = take("note")
                w.text:SetWidth(width - 4); w.text:SetText(spec.text)
                local th = math.ceil(w.text:GetStringHeight() or 24)
                w:ClearAllPoints(); w:SetPoint("TOPLEFT", 0, -y); w:SetSize(width, th)
                y = y + th + 8
            elseif spec.kind == "button" then
                local w = take("button"); w.b:SetText(spec.label); w.b.fn = spec.fn
                w:ClearAllPoints(); w:SetPoint("TOPLEFT", 0, -(y + 6)); w:SetWidth(width)
                y = y + 36
            end
        end
        opt.body:SetHeight(math.max(1, y))
        -- actions under a divider, wrapping onto a second line when needed
        local ay = 74 + y + 12
        opt.div:ClearAllPoints(); opt.div:SetPoint("TOPLEFT", OPT_PAD, -ay); opt.div:SetPoint("TOPRIGHT", -OPT_PAD, -ay)
        ay = ay + 10
        local x, rowY = 0, 0
        for _, b in ipairs(opt.actions) do
            if x > 0 and x + b:GetWidth() > width then x, rowY = 0, rowY + 30 end
            b:ClearAllPoints(); b:SetPoint("TOPLEFT", OPT_PAD + x, -(ay + rowY))
            b:SetShown(Route.active ~= nil)
            x = x + b:GetWidth() + 6
        end
        local h = ay + (Route.active and (rowY + 24) or 0) + OPT_PAD
        opt:SetHeight(h)
    end
    function opt.OpenPage(key)
        opt.page = key
        opt.Refresh()
    end
    opt:Hide()
end

-- open (or close) the options next to whatever was clicked
function Route.ToggleOptions(owner)
    if not opt then buildOptions() end
    if opt:IsShown() then opt:Hide(); return end
    opt:ClearAllPoints()
    if owner then opt:SetPoint("TOPLEFT", owner, "BOTTOMLEFT", 0, -6) else opt:SetPoint("CENTER") end
    opt.OpenPage(opt.page or "show")
    opt:Show()
    ns.PlayUISound("open")
end

local function hudMenu(owner)
    Route.ToggleOptions(owner)
end

local function buildHUD()
    local w0, mh0 = hudW(), hudMapH()
    hud = CreateFrame("Frame", "SupplylineRouteHUD", UIParent, "BackdropTemplate")
    hud:SetSize(w0, mh0 + 104)
    ns.SkinFrame(hud, { 0.02, 0.02, 0.025, 0.82 })
    ns.AddShadow(hud, 10)
    hud:SetFrameStrata("MEDIUM")
    hud:SetMovable(true); hud:SetResizable(true); hud:SetClampedToScreen(true)
    hud:RegisterForDrag("LeftButton")
    hud:SetScript("OnDragStart", function(self) if not db().locked then self:StartMoving() end end)
    hud:SetScript("OnDragStop", function(self) self:StopMovingOrSizing(); ns.SavePoint(self, "route") end)
    ns.RestorePoint(hud, "route", { "TOPRIGHT", UIParent, "TOPRIGHT", -220, -230 })

    local logo = hud:CreateTexture(nil, "ARTWORK")
    logo:SetTexture(ns.MICRO_ICON); logo:SetSize(14, 14); logo:SetPoint("TOPLEFT", 5, -4)
    hud.logo = logo

    local close = CreateFrame("Button", nil, hud)
    close:SetSize(16, 16); close:SetPoint("TOPRIGHT", -3, -3)
    hud.closeBtn = close
    close.t = close:CreateFontString(nil, "OVERLAY"); close.t:SetFontObject(ns.font); close.t:SetPoint("CENTER"); close.t:SetText("X")
    close:SetScript("OnClick", function()
        if Route.active then Route.Stop() else hud:Hide() end
    end)
    close.t:SetTextColor(ns.T.dim[1], ns.T.dim[2], ns.T.dim[3])
    close:SetScript("OnEnter", function(self) self.t:SetTextColor(ns.T.accent[1], ns.T.accent[2], ns.T.accent[3]); GameTooltip:SetOwner(self, "ANCHOR_LEFT"); GameTooltip:AddLine("Close the route"); GameTooltip:AddLine("Stops the route and closes this window. It comes back when you start a route.", 1, 1, 1, true); GameTooltip:Show() end)
    close:SetScript("OnLeave", function(self) self.t:SetTextColor(ns.T.dim[1], ns.T.dim[2], ns.T.dim[3]); GameTooltip:Hide() end)

    local lock = CreateFrame("Button", nil, hud)
    lock:SetSize(14, 14); lock:SetPoint("RIGHT", close, "LEFT", -4, 0)
    lock.t = lock:CreateTexture(nil, "ARTWORK"); lock.t:SetAllPoints()
    hud.lock = lock
    -- the padlock morphs: a quick 1.0 -> 1.22 -> 1.0 bounce, and its tint blends to cyan (locked) or grey
    local morph = { k = 0, from = nil, to = nil }
    lock.morphDrv = CreateFrame("Frame", nil, lock)
    local function morphStep(self, el)
        morph.k = math.min(1, morph.k + (el or 0.016) / 0.16)
        local e = morph.k * (2 - morph.k)
        local a, b = morph.from, morph.to
        lock.t:SetVertexColor(a[1] + (b[1] - a[1]) * e, a[2] + (b[2] - a[2]) * e, a[3] + (b[3] - a[3]) * e, 1)
        if morph.k >= 1 then self:SetScript("OnUpdate", nil) end
    end
    lock:SetScript("OnClick", function()
        db().locked = not db().locked
        local was = db().locked and ns.T.dim or ns.T.accent
        applyHudLook()
        morph.from, morph.to, morph.k = was, db().locked and ns.T.accent or ns.T.dim, 0
        lock.t:SetVertexColor(was[1], was[2], was[3], 1)
        lock.morphDrv:SetScript("OnUpdate", morphStep)
        ns.SpringPop(lock.t, 1, 1.22, 0.16)
    end)
    lock:SetScript("OnEnter", function(self)
        self.t:SetVertexColor(1, 1, 1, 1)
        GameTooltip:SetOwner(self, "ANCHOR_LEFT")
        GameTooltip:AddLine(db().locked and "Unlock route window" or "Lock route window")
        GameTooltip:AddLine(db().locked and "Click to unlock so you can move or resize this window." or "Locks the window's position and size so clicks pass through.", 1, 1, 1, true)
        GameTooltip:Show()
    end)
    lock:SetScript("OnLeave", function() applyHudLook(); GameTooltip:Hide() end)

    local gear = CreateFrame("Button", nil, hud)
    gear:SetSize(14, 14); gear:SetPoint("RIGHT", lock, "LEFT", -5, 0)
    hud.gearBtn = gear
    gear.t = gear:CreateTexture(nil, "ARTWORK"); gear.t:SetAllPoints()
    gear.t:SetTexture("Interface\\AddOns\\Supplyline\\Media\\UI\\Gear")
    gear.t:SetVertexColor(ns.T.dim[1], ns.T.dim[2], ns.T.dim[3], 1)
    gear:SetScript("OnClick", function(self) hudMenu(self) end)
    gear:SetScript("OnEnter", function(self) self.t:SetVertexColor(ns.T.accent[1], ns.T.accent[2], ns.T.accent[3], 1); GameTooltip:SetOwner(self, "ANCHOR_LEFT"); GameTooltip:AddLine("Route options"); GameTooltip:Show() end)
    gear:SetScript("OnLeave", function(self) self.t:SetVertexColor(ns.T.dim[1], ns.T.dim[2], ns.T.dim[3], 1); GameTooltip:Hide() end)

    hud.title = hud:CreateFontString(nil, "OVERLAY"); hud.title:SetFontObject(ns.fontWorld or ns.font)
    hud.title:SetPoint("TOPLEFT", 23, -5); hud.title:SetPoint("RIGHT", gear, "LEFT", -4, 0); hud.title:SetJustifyH("LEFT"); hud.title:SetWordWrap(false)

    local canvas = CreateFrame("Frame", nil, hud)
    canvas:SetPoint("TOPLEFT", 4, -22)
    canvas:SetSize(w0 - 8, mh0)
    canvas:SetClipsChildren(true)
    hud.canvas = canvas
    hud.inner = CreateFrame("Frame", nil, canvas)
    hud.inner:SetPoint("TOPLEFT")
    hud.inner:SetSize(w0 - 8, mh0)
    hud.IW, hud.IH = w0 - 8, mh0
    hud.tiles, hud.lines, hud.dots = {}, {}, {}

    local top = CreateFrame("Frame", nil, hud.inner)
    top:SetAllPoints(hud.inner); top:SetFrameLevel(hud.inner:GetFrameLevel() + 5)
    hud.guide = top:CreateLine(nil, "ARTWORK")
    hud.guide:SetThickness(1.5); hud.guide:SetColorTexture(1, 1, 1, 0.85); hud.guide:Hide()
    -- the next node: a dashed cyan ring that turns slowly and breathes (no scaling, so it stays sharp).
    -- Both loops are native AnimationGroups, played only while a route runs and the window shows.
    hud.pulse = top:CreateTexture(nil, "OVERLAY", nil, 1)
    hud.pulse:SetTexture("Interface\\AddOns\\Supplyline\\Media\\UI\\DashRing")
    hud.pulse:SetVertexColor(1, 1, 1, 1)
    hud.pulse:SetSize(DOT_TARGET + 8, DOT_TARGET + 8); hud.pulse:Hide()
    if hud.pulse.CreateAnimationGroup then
        local spin = hud.pulse:CreateAnimationGroup()
        local r = spin:CreateAnimation("Rotation"); r:SetDegrees(-360); r:SetDuration(6)
        if r.SetOrigin then r:SetOrigin("CENTER", 0, 0) end
        spin:SetLooping("REPEAT")
        local breathe = hud.pulse:CreateAnimationGroup()
        local a = breathe:CreateAnimation("Alpha"); a:SetFromAlpha(0.65); a:SetToAlpha(1); a:SetDuration(0.7); a:SetSmoothing("IN_OUT")
        breathe:SetLooping("BOUNCE")
        hud.pulseAnims = { spin, breathe }
    end
    hud.ripple = ns.MakeRipple(top, "OVERLAY", 0)
    hud.targetRim = top:CreateTexture(nil, "OVERLAY", nil, 2)
    hud.targetRim:SetTexture(MASK); hud.targetRim:SetVertexColor(0.02, 0.03, 0.04, 0.9)
    hud.targetRim:SetSize(DOT_TARGET + 2, DOT_TARGET + 2); hud.targetRim:Hide()
    hud.target = top:CreateTexture(nil, "OVERLAY", nil, 3)
    hud.target:SetTexture(MASK); hud.target:SetVertexColor(1, 1, 1, 1); hud.target:SetSize(DOT_TARGET, DOT_TARGET)
    hud.player = top:CreateTexture(nil, "OVERLAY", nil, 7)
    hud.player:SetTexture(ARROW); hud.player:SetSize(18, 18)

    local act = CreateFrame("Frame", nil, canvas, "BackdropTemplate")
    act:SetSize(150, 24); act:SetPoint("TOPRIGHT", canvas, "TOPRIGHT", -6, -30)
    act:SetFrameLevel(top:GetFrameLevel() + 10)
    ns.SkinFrame(act, { 0.03, 0.03, 0.04, 0.9 }, ns.T.border)
    local bSkip = ns.FlatButton(act, "Skip", 38, 16, function() Route.Advance() end)
    bSkip:SetPoint("LEFT", 2, 0)
    local bRev = ns.FlatButton(act, "Reverse", 56, 16, function() Route.Reverse() end)
    bRev:SetPoint("LEFT", bSkip, "RIGHT", 2, 0)
    local bStop = ns.FlatButton(act, "Stop", 38, 16, function() Route.Stop() end)
    bStop:SetPoint("LEFT", bRev, "RIGHT", 2, 0)
    -- buttons size to their words, so make the strip fit whatever they came to
    act:SetWidth(4 + bSkip:GetWidth() + bRev:GetWidth() + bStop:GetWidth() + 6)
    act:SetAlpha(0); act:Hide()
    hud.actions = act

    -- POV | Map: a two-part pill, top-right of the map. The active part is solid cyan with dark text.
    local A0 = ns.T.accent
    local tg = CreateFrame("Frame", nil, canvas)
    tg:SetHeight(18); tg:SetPoint("TOPRIGHT", canvas, "TOPRIGHT", -6, -6)
    tg:SetFrameLevel(top:GetFrameLevel() + 10)
    tg.bg = ns.Pill(tg, "fill", "BACKGROUND"):Follow(tg, 0, 0)
    tg.bg:SetColor(0.02, 0.03, 0.04, 0.88)
    tg.segs = {}
    local function seg(key, label, tipHead, tipBody)
        local b = CreateFrame("Button", nil, tg)
        b.key = key
        b.t = b:CreateFontString(nil, "OVERLAY"); b.t:SetFontObject(ns.fontMicro or ns.font); b.t:SetPoint("CENTER", 0, 0)
        b.t:SetText(label)
        b:SetSize(math.ceil(b.t:GetStringWidth() or 24) + 14, 14)
        b:SetFrameLevel(tg:GetFrameLevel() + 2)
        b:SetScript("OnClick", function()
            local want = key == "pov"
            if povOn() ~= want then
                db().povMode = want
                ns.PlayUISound("tab")
                hud._fit = nil
                hudLayout(); hudUpdate()
            end
        end)
        b:SetScript("OnEnter", function(self)
            ns.HoverSound()
            self.hover = true; tg:Paint()
            GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
            GameTooltip:AddLine(tipHead)
            GameTooltip:AddLine(tipBody, 1, 1, 1, true)
            GameTooltip:Show()
        end)
        b:SetScript("OnLeave", function(self) self.hover = nil; tg:Paint(); GameTooltip:Hide() end)
        tg.segs[#tg.segs + 1] = b
        return b
    end
    local sPov = seg("pov", "POV", "POV (GPS view)", "Heading-up: the map turns as you turn, so the route straight ahead always points up from your arrow. Steer by the map without watching your character.")
    local sMap = seg("map", "Map", "Map view", "North up: the whole route on the zone map. Gear > View picks how close it shows.")
    sPov:SetPoint("LEFT", tg, "LEFT", 2, 0)
    sMap:SetPoint("LEFT", sPov, "RIGHT", 0, 0)
    tg:SetWidth(2 + sPov:GetWidth() + sMap:GetWidth() + 2)
    -- one cyan pill under the active part; switching slides it across (0.18s, eased out) and the text
    -- flips to dark-on-cyan as the pill passes the middle
    tg.knob = CreateFrame("Frame", nil, tg)
    tg.knob:SetFrameLevel(tg:GetFrameLevel() + 1)
    tg.knob:SetHeight(14)
    tg.knob.fill = ns.Pill(tg.knob, "fill", "BACKGROUND", 1):Follow(tg.knob, 0, 0)
    tg.knob.fill:SetColor(A0[1], A0[2], A0[3], 1)
    local function segBox(b) return (b == sPov) and 2 or (2 + sPov:GetWidth()), b:GetWidth() end
    local glide = { k = 1, x0 = 0, w0 = 0, x1 = 0, w1 = 0 }
    local function placeKnob(x, w)
        tg.knob:ClearAllPoints(); tg.knob:SetPoint("LEFT", tg, "LEFT", math.floor(x + 0.5), 0)
        tg.knob:SetWidth(math.max(14, math.floor(w + 0.5)))
    end
    local glideDrv = CreateFrame("Frame", nil, tg)
    tg.glideDrv = glideDrv
    local function glideStep(self, el)
        glide.k = math.min(1, glide.k + (el or 0.016) / 0.18)
        local e = 1 - (1 - glide.k) ^ 3
        placeKnob(glide.x0 + (glide.x1 - glide.x0) * e, glide.w0 + (glide.w1 - glide.w0) * e)
        if glide.k >= 0.5 and not glide.flipped then glide.flipped = true; tg:PaintText() end
        if glide.k >= 1 then self:SetScript("OnUpdate", nil) end
    end
    function tg:PaintText()
        local pov = povOn()
        local halfway = glide.k >= 0.5
        for _, b in ipairs(self.segs) do
            local on = (b.key == (self.knobKey or "map"))
            if not halfway then on = not on end   -- still over the old part for the first half of the slide
            if on then b.t:SetTextColor(0.02, 0.05, 0.07, 1)
            elseif b.hover then b.t:SetTextColor(0.90, 0.95, 0.99, 1)
            else b.t:SetTextColor(0.60, 0.64, 0.70, 1) end
        end
    end
    function tg:Paint()
        local key = povOn() and "pov" or "map"
        local b = key == "pov" and sPov or sMap
        local x1, w1 = segBox(b)
        if self.knobKey ~= key and self.knobKey and self:IsVisible() then
            local cur = self.knobKey == "pov" and sPov or sMap
            glide.x0, glide.w0 = segBox(cur)
            if glide.k < 1 then   -- switched again mid-slide: start from where the pill is now
                local e = 1 - (1 - glide.k) ^ 3
                glide.x0 = glide.x0 + (glide.x1 - glide.x0) * e
            end
            glide.x1, glide.w1, glide.k, glide.flipped = x1, w1, 0, false
            self.knobKey = key
            glideDrv:SetScript("OnUpdate", glideStep)
        elseif glide.k >= 1 or self.knobKey ~= key then
            self.knobKey = key; glide.k = 1; glideDrv:SetScript("OnUpdate", nil)
            placeKnob(x1, w1)
        end
        self:PaintText()
    end
    tg:Paint(); tg:Hide()
    hud.povToggle = tg
    -- runs only while POV is on, the window shows and a route runs (see syncPov)
    hud.povDrv = CreateFrame("Frame", nil, hud)
    hud:HookScript("OnShow", function() hud._povLast = nil; syncPov() end)
    hud:HookScript("OnHide", function() syncPov() end)
    hud:HookScript("OnEnter", function() if Route.active and not db().locked then act:Show(); act:SetAlpha(1) end end)
    hud:HookScript("OnLeave", function()
        C_Timer.After(0.15, function()
            if hud and not hud:IsMouseOver() and not act:IsMouseOver() then act:Hide() end
        end)
    end)

    hud.dir = hud:CreateTexture(nil, "OVERLAY")
    hud.dir:SetTexture(ARROW); hud.dir:SetSize(26, 26)
    hud.dir:SetPoint("TOPLEFT", canvas, "BOTTOMLEFT", 2, -4)
    hud.info = hud:CreateFontString(nil, "OVERLAY"); hud.info:SetFontObject(ns.fontWorld or ns.font)
    hud.info:SetPoint("TOPLEFT", canvas, "BOTTOMLEFT", 32, -4); hud.info:SetPoint("RIGHT", -6, 0)
    hud.info:SetJustifyH("LEFT"); hud.info:SetJustifyV("TOP")
    hud.info:SetSpacing(2)

    local m = CreateFrame("Frame", nil, hud)
    m:SetPoint("TOPLEFT", canvas, "BOTTOMLEFT", 0, -6)
    m:SetPoint("RIGHT", hud, "RIGHT", -4, 0)
    m:SetHeight(80)
    hud.money = m
    hud:HookScript("OnShow", function() m.rollSnap = true end)   -- just opened: show the numbers, don't roll
    local div = m:CreateTexture(nil, "ARTWORK"); div:SetColorTexture(ns.T.border[1], ns.T.border[2], ns.T.border[3], 1)
    m.div = div
    div:SetHeight(1); div:SetPoint("TOPLEFT", 0, 0); div:SetPoint("TOPRIGHT", 0, 0)
    local function fs(big)
        local f = m:CreateFontString(nil, "OVERLAY"); f:SetFontObject(big and ns.fontBig or ns.font)
        f:SetJustifyH("LEFT"); f:SetWordWrap(true); f:SetSpacing(2)
        return f
    end
    m.note = fs();     m.note:SetPoint("TOPRIGHT", -4, -8); m.note:SetJustifyH("RIGHT")
    m.spark = ns.Sparkline(m, 64, 14)
    m.spark:SetPoint("TOPRIGHT", m.note, "BOTTOMRIGHT", 0, -3)
    m.gph = fs(true);  m.gph:SetPoint("TOPLEFT", 4, -6); m.gph:SetPoint("RIGHT", m.note, "LEFT", -6, 0)
    m.session = fs();  m.session:SetPoint("TOPLEFT", m.gph, "BOTTOMLEFT", 0, -5); m.session:SetPoint("RIGHT", m, "RIGHT", -4, 0)
    m.items = fs();    m.items:SetPoint("TOPLEFT", m.session, "BOTTOMLEFT", 0, -5); m.items:SetPoint("RIGHT", m, "RIGHT", -4, 0)
    m.src = fs();      m.src:SetPoint("TOPLEFT", m.items, "BOTTOMLEFT", 0, -5); m.src:SetPoint("RIGHT", m, "RIGHT", -4, 0)
    m.goals = fs();    m.goals:SetPoint("TOPLEFT", m.src, "BOTTOMLEFT", 0, -5); m.goals:SetPoint("RIGHT", m, "RIGHT", -4, 0)
    -- the compact footer shows just two tight lines; the older panel parts stay hidden
    for _, p in ipairs({ m.note, m.spark, m.gph, m.session, m.items, m.src, m.goals }) do p:Hide() end
    local function line()
        local f = m:CreateFontString(nil, "OVERLAY"); f:SetFontObject(ns.font)
        f:SetJustifyH("LEFT"); f:SetWordWrap(false)      -- no width, so it is never cut off with "..."
        return f
    end
    m.line1 = line(); m.line1:SetPoint("TOPLEFT", 4, -8)
    m.line2 = line(); m.line2:SetPoint("TOPLEFT", m.line1, "BOTTOMLEFT", 0, -5)
    m:SetHeight(44)
    -- hover: the full breakdown (this run, items, price source, shopping list)
    function m:ShowTip()
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:ClearLines()
        GameTooltip:AddLine("This Route's Gold")
        for _, r in ipairs(self.tip or {}) do
            if r[2] then GameTooltip:AddDoubleLine(r[1], r[2], 1, 1, 1, 1, 1, 1) else GameTooltip:AddLine(r[1], 1, 1, 1, true) end
        end
        GameTooltip:Show()
    end
    m:EnableMouse(true)
    m:SetScript("OnEnter", function(self) self.tipOpen = true; if not dockOn() then self:ShowTip() end end)
    m:SetScript("OnLeave", function(self) self.tipOpen = nil; GameTooltip:Hide() end)
    -- the footer still moves the window when dragged
    m:RegisterForDrag("LeftButton")
    m:SetScript("OnDragStart", function() if not db().locked then hud:StartMoving() end end)
    m:SetScript("OnDragStop", function() hud:StopMovingOrSizing(); ns.SavePoint(hud, "route") end)

    local function updateResizeBounds()
        local extraH = hudExtraH()
        local minH, maxH = MIN_MAP_H + extraH, MAX_MAP_H + extraH
        local minW = dockOn() and DOCK_MIN_W or MIN_HUD_W
        if hud.SetResizeBounds then hud:SetResizeBounds(minW, minH, MAX_HUD_W, maxH)
        elseif hud.SetMinResize then
            hud:SetMinResize(minW, minH)
            if hud.SetMaxResize then hud:SetMaxResize(MAX_HUD_W, maxH) end
        end
    end

    local grip = CreateFrame("Button", nil, hud)
    grip:SetSize(14, 14); grip:SetPoint("BOTTOMRIGHT", -1, 1)
    grip:SetFrameLevel(hud:GetFrameLevel() + 20)
    local gt = grip:CreateTexture(nil, "OVERLAY"); gt:SetAllPoints()
    gt:SetTexture("Interface\\AddOns\\Supplyline\\Media\\UI\\Grip")
    gt:SetVertexColor(0.6, 0.6, 0.65, 0.8)
    hud.grip = grip
    grip:SetScript("OnEnter", function(self)
        gt:SetVertexColor(ns.T.accent[1], ns.T.accent[2], ns.T.accent[3], 1)
        GameTooltip:SetOwner(self, "ANCHOR_TOPLEFT")
        GameTooltip:AddLine("Resize")
        GameTooltip:AddLine("Drag to resize the route map width and height.", 1, 1, 1, true)
        GameTooltip:Show()
    end)
    grip:SetScript("OnLeave", function(self)
        if not self.sizing then gt:SetVertexColor(0.6, 0.6, 0.65, 0.8) end
        GameTooltip:Hide()
    end)
    grip:SetScript("OnMouseDown", function(self, btn)
        if btn ~= "LeftButton" or db().locked then return end
        GameTooltip:Hide()
        updateResizeBounds()
        self.sizing = true
        hud:StartSizing("BOTTOMRIGHT")
    end)
    grip:SetScript("OnMouseUp", function(self)
        if not self.sizing then return end
        self.sizing = nil
        hud:StopMovingOrSizing()
        if not self:IsMouseOver() then gt:SetVertexColor(0.6, 0.6, 0.65, 0.8) end
        local extraH = hudExtraH()
        db().w = math.max(dockOn() and DOCK_MIN_W or MIN_HUD_W, math.min(MAX_HUD_W, math.floor(hud:GetWidth() + 0.5)))
        db().mapH = math.max(MIN_MAP_H, math.min(MAX_MAP_H, math.floor(hud:GetHeight() - extraH + 0.5)))
        ns.SavePoint(hud, "route")
        hudLayout(); hudUpdate(); Route.UpdateMoney()
    end)

    hud:SetScript("OnSizeChanged", function(self, w, h)
        if not (self.grip and self.grip.sizing) then return end
        local extraH = hudExtraH()
        local newW = math.max(dockOn() and DOCK_MIN_W or MIN_HUD_W, math.min(MAX_HUD_W, math.floor((w or self:GetWidth()) + 0.5)))
        local newMapH = math.max(MIN_MAP_H, math.min(MAX_MAP_H, math.floor((h or self:GetHeight()) - extraH + 0.5)))
        if newW ~= db().w or newMapH ~= db().mapH then
            db().w, db().mapH = newW, newMapH
            hudLayout(); hudUpdate()
        end
    end)

    ------------------------------------------------------------------------------------------------
    -- the unified farming dock (shown instead of the compact layout when "Unified farming dock" is on)
    ------------------------------------------------------------------------------------------------
    local A = ns.T.accent
    local d = CreateFrame("Frame", nil, hud)
    d:SetPoint("TOPLEFT"); d:SetPoint("TOPRIGHT"); d:SetHeight(10)
    d:Hide()
    hud.dock = d
    local function micro(parent)
        local f = parent:CreateFontString(nil, "OVERLAY"); f:SetFontObject(ns.fontMicro or ns.font)
        f:SetJustifyH("LEFT"); f:SetWordWrap(false)
        return f
    end
    -- header: title and zone on the left, the session timer and the buttons on the right
    d.title = hud:CreateFontString(nil, "OVERLAY"); d.title:SetFontObject(ns.fontBig)
    d.title:SetPoint("TOPLEFT", DOCK_PAD, -9); d.title:SetJustifyH("LEFT"); d.title:SetWordWrap(false)
    d.sub = micro(hud); d.sub:SetPoint("TOPLEFT", d.title, "BOTTOMLEFT", 0, -3)
    d.timer = hud:CreateFontString(nil, "OVERLAY"); d.timer:SetFontObject(ns.fontBig)
    d.timer:SetJustifyH("RIGHT"); d.timer:SetTextColor(1, 1, 1)
    d.headParts = { d.title, d.sub, d.timer }
    -- the map's frame (the map itself is the shared canvas, moved into it)
    d.mapFrame = CreateFrame("Frame", nil, hud, "BackdropTemplate")
    ns.SkinFrame(d.mapFrame, { 0.015, 0.02, 0.025, 0.9 }, ns.T.border)
    d.mapFrame:SetFrameLevel(hud:GetFrameLevel())
    -- next node: a dark pill inside the map, bottom-left
    local np = CreateFrame("Frame", nil, canvas)
    np:SetHeight(20); np:SetPoint("BOTTOMLEFT", canvas, "BOTTOMLEFT", 6, 6)
    np:SetFrameLevel(top:GetFrameLevel() + 12)
    np.bg = ns.Pill(np, "fill", "BACKGROUND"):Follow(np, 0, 0)
    np.bg:SetColor(0.02, 0.03, 0.04, 0.88)
    np.text = np:CreateFontString(nil, "OVERLAY"); np.text:SetFontObject(ns.fontMicro or ns.font)
    np.text:SetPoint("LEFT", 12, 0); np.text:SetWordWrap(false)
    np:Hide()
    hud.nextPill = np

    -- live yield
    -- live yield: built inside hud.money; the compact parts of hud.money hide while the dock is on
    local y = hud.money
    d.yield = y
    y.compactParts = { y.div, y.line1, y.line2 }
    d.yLabel = micro(y); d.yLabel:SetPoint("TOPLEFT", 0, 0)
    d.yLabel:SetText(ns.Gray("Live Yield  ·  Gold per Hour"))
    d.delta = CreateFrame("Frame", nil, y)
    d.delta:SetHeight(18); d.delta:SetPoint("TOPRIGHT", 0, 2)
    d.delta.fill = ns.Pill(d.delta, "fill", "BACKGROUND"):Follow(d.delta, 0, 0)
    d.delta.text = micro(d.delta); d.delta.text:SetPoint("CENTER", 0, 0)
    d.gph = y:CreateFontString(nil, "OVERLAY"); d.gph:SetFontObject(ns.fontHero or ns.fontTitle or ns.fontBig)
    d.gph:SetPoint("TOPLEFT", d.yLabel, "BOTTOMLEFT", 0, -8); d.gph:SetJustifyH("LEFT"); d.gph:SetTextColor(1, 1, 1)
    d.gphNote = micro(y); d.gphNote:SetPoint("BOTTOMLEFT", d.gph, "BOTTOMRIGHT", 8, 3)
    d.spark = ns.Sparkline(y, 200, 28)
    -- divider, then shopping-list progress
    d.div = d:CreateTexture(nil, "ARTWORK"); d.div:SetColorTexture(ns.T.border[1], ns.T.border[2], ns.T.border[3], 1); d.div:SetHeight(1)
    d.goalHead = micro(d); d.goalHead:SetText(ns.Gray("Shopping List Progress"))
    d.rows = {}
    function Route._DockRow(i)
        local r = CreateFrame("Button", nil, d)
        r:SetHeight(30)
        r.name = r:CreateFontString(nil, "OVERLAY"); r.name:SetFontObject(ns.font); r.name:SetPoint("TOPLEFT", 0, -2)
        r.name:SetJustifyH("LEFT"); r.name:SetWordWrap(false)
        r.count = r:CreateFontString(nil, "OVERLAY"); r.count:SetFontObject(ns.font); r.count:SetPoint("TOPRIGHT", 0, -2)
        r.name:SetPoint("RIGHT", r.count, "LEFT", -8, 0)
        r.track = r:CreateTexture(nil, "ARTWORK"); r.track:SetHeight(3)
        r.track:SetPoint("BOTTOMLEFT", 0, 6); r.track:SetPoint("BOTTOMRIGHT", 0, 6)
        r.track:SetColorTexture(1, 1, 1, 0.08)
        r.fill = r:CreateTexture(nil, "ARTWORK", nil, 1); r.fill:SetHeight(3)
        r.fill:SetColorTexture(1, 1, 1, 1); r.fill:SetPoint("BOTTOMLEFT", r.track, "BOTTOMLEFT")
        local hl = r:CreateTexture(nil, "HIGHLIGHT"); hl:SetPoint("TOPLEFT", -4, 0); hl:SetPoint("BOTTOMRIGHT", 4, 0)
        hl:SetColorTexture(A[1], A[2], A[3], 0.07)
        r:SetScript("OnClick", function(self)
            if self.goal then
                if ns.ToggleBrowser then ns.ToggleBrowser(true) end
                ns.ShowItem(self.goal.id)
            end
        end)
        r:SetScript("OnEnter", function(self)
            ns.HoverSound()
            GameTooltip:SetOwner(self, "ANCHOR_LEFT")
            GameTooltip:SetItemByID(self.goal and self.goal.id)
            GameTooltip:AddLine("Click to open it in Supplyline", ns.T.accent[1], ns.T.accent[2], ns.T.accent[3])
            GameTooltip:Show()
        end)
        r:SetScript("OnLeave", function() GameTooltip:Hide() end)
        d.rows[i] = r
        return r
    end
    -- footer: settings and lock on the left, status chips on the right
    local function iconBtn(path, onClick, tip)
        local b = CreateFrame("Button", nil, d, "BackdropTemplate")
        b:SetSize(24, 24)
        ns.SkinFrame(b, { 0.06, 0.065, 0.075, 0.95 }, ns.T.border)
        b.t = b:CreateTexture(nil, "ARTWORK"); b.t:SetSize(14, 14); b.t:SetPoint("CENTER"); b.t:SetTexture(path)
        b.t:SetVertexColor(ns.T.dim[1], ns.T.dim[2], ns.T.dim[3], 1)
        b:SetScript("OnClick", onClick)
        b:SetScript("OnEnter", function(self)
            ns.HoverSound()
            self.t:SetVertexColor(A[1], A[2], A[3], 1)
            GameTooltip:SetOwner(self, "ANCHOR_TOP"); GameTooltip:AddLine(tip()); GameTooltip:Show()
        end)
        b:SetScript("OnLeave", function(self) self.t:SetVertexColor(ns.T.dim[1], ns.T.dim[2], ns.T.dim[3], 1); GameTooltip:Hide() end)
        return b
    end
    d.fGear = iconBtn("Interface\\AddOns\\Supplyline\\Media\\UI\\Gear", function(self) hudMenu(self) end, function() return "Route options" end)
    d.fLock = iconBtn("Interface\\AddOns\\Supplyline\\Media\\UI\\LockOpen", function() db().locked = not db().locked; applyHudLook(); Route.UpdateDock() end,
        function() return db().locked and "Unlock the route window" or "Lock the route window" end)
    d.fLock:SetPoint("LEFT", d.fGear, "RIGHT", 6, 0)
    d.lockChip = ns.FlatButton(d, "HUD Unlocked", 90, 24, function() db().locked = not db().locked; applyHudLook(); Route.UpdateDock() end)
    d.trackChip = ns.FlatButton(d, "Auto-tracking On", 110, 24, function()
        db().autoTrack = not db().autoTrack
        ns.Fire("ROUTE_CHANGED")
        Route.UpdateDock()
    end, true)
    d.trackChip:SetPoint("RIGHT", d, "RIGHT", 0, 0)   -- placed properly in _DockLayout
    d.lockChip:SetPoint("RIGHT", d.trackChip, "LEFT", -8, 0)

    -- lay the dock out under the map; returns nothing, sets hud.dockBodyH
    function Route._DockLayout(nGoals, ROW)
        local W = hudW()
        local inner = W - DOCK_PAD * 2
        local yTop = 10                                      -- gap under the map
        y:ClearAllPoints()
        y:SetPoint("TOPLEFT", hud.canvas, "BOTTOMLEFT", 0, -yTop - 6)
        y:SetWidth(inner)
        local gphH = math.max(24, d.gph:GetStringHeight() or 30)
        d.spark:ClearAllPoints()
        d.spark:SetSize(y:GetWidth() - 8, 28)                -- full width of the card
        d.spark:SetPoint("TOPLEFT", d.gph, "BOTTOMLEFT", 0, -8)
        local yieldH = 14 + 8 + gphH + 8 + 28
        y:SetHeight(yieldH)
        local yy = yTop + 6 + yieldH + 14
        d.div:ClearAllPoints()
        d.div:SetPoint("TOPLEFT", hud.canvas, "BOTTOMLEFT", 0, -yy); d.div:SetWidth(inner)
        yy = yy + 1 + 12
        if nGoals > 0 then
            d.goalHead:ClearAllPoints(); d.goalHead:SetPoint("TOPLEFT", hud.canvas, "BOTTOMLEFT", 0, -yy)
            yy = yy + 18
            for i = 1, nGoals do
                local r = d.rows[i]
                r:ClearAllPoints()
                r:SetPoint("TOPLEFT", hud.canvas, "BOTTOMLEFT", 0, -yy)
                r:SetWidth(inner)
                r.fill:SetWidth(math.max(1, inner * (r.frac or 0)))
                yy = yy + ROW
            end
            yy = yy + 6
        end
        -- footer: the chips on the right; the settings and lock icons on the left only when they fit
        -- (both are in the header too)
        d.fGear:ClearAllPoints(); d.fGear:SetPoint("TOPLEFT", hud.canvas, "BOTTOMLEFT", 0, -yy)
        d.trackChip:ClearAllPoints(); d.trackChip:SetPoint("TOPRIGHT", hud.canvas, "BOTTOMRIGHT", -14, -yy)   -- clear of the resize grip
        local chipsW = d.trackChip:GetWidth() + 8 + d.lockChip:GetWidth() + 14
        local iconsFit = inner - chipsW >= 24 + 6 + 24 + 10
        d.fGear:SetShown(iconsFit); d.fLock:SetShown(iconsFit)
        d.fLock.t:SetTexture(db().locked and "Interface\\AddOns\\Supplyline\\Media\\UI\\LockClosed" or "Interface\\AddOns\\Supplyline\\Media\\UI\\LockOpen")
        yy = yy + 24 + DOCK_PAD
        hud.dockBodyH = yy                                   -- from under the map to the window's bottom edge
    end

    applyHudLook()
end

-- switch the window between the compact layout and the dock
function Route.ApplyDock()
    if not hud then return end
    local on = dockOn()
    local d = hud.dock
    hud.canvas:ClearAllPoints()
    if on then
        hud.canvas:SetPoint("TOPLEFT", DOCK_PAD, -DOCK_HEAD)
        d.mapFrame:ClearAllPoints()
        d.mapFrame:SetPoint("TOPLEFT", hud.canvas, "TOPLEFT", -1, 1)
        d.mapFrame:SetPoint("BOTTOMRIGHT", hud.canvas, "BOTTOMRIGHT", 1, -1)
    else
        hud.canvas:SetPoint("TOPLEFT", 4, -22)
    end
    hud:SetWidth(hudW())
    d:SetShown(on); d.mapFrame:SetShown(on)
    -- Skip / Reverse / Stop: top-right of the map, under the POV | Map switch (the status pill is bottom-left)
    if hud.actions then
        hud.actions:ClearAllPoints()
        hud.actions:SetPoint("TOPRIGHT", hud.canvas, "TOPRIGHT", -6, -30)
    end
    for _, p in ipairs(d.headParts) do p:SetShown(on) end
    hud.title:SetShown(not on)
    if hud.logo then hud.logo:SetShown(not on) end
    hud.info:SetShown(not on and not Route.active)
    if on then hud.dir:Hide() end
    hud.money:SetShown(Route.active ~= nil)
    for _, p in ipairs(hud.money.compactParts or {}) do p:SetShown(not on) end
    for _, p in ipairs({ d.yLabel, d.delta, d.gph, d.gphNote }) do p:SetShown(on) end
    if not on then
        d.spark:Hide()
        hud.money:ClearAllPoints()
        hud.money:SetPoint("TOPLEFT", hud.canvas, "BOTTOMLEFT", 0, -(Route.active and 6 or (hud.infoH or 42)))
        hud.money:SetPoint("RIGHT", hud, "RIGHT", -4, 0)
    end
    if hud.nextPill then hud.nextPill:SetShown(Route.active ~= nil) end
    -- header buttons: vertically centred in the taller header
    if hud.closeBtn then
        hud.closeBtn:ClearAllPoints()
        if on then hud.closeBtn:SetPoint("TOPRIGHT", -DOCK_PAD + 2, -14) else hud.closeBtn:SetPoint("TOPRIGHT", -3, -3) end
        d.timer:ClearAllPoints()
        d.timer:SetPoint("RIGHT", hud.gearBtn, "LEFT", -10, 0)
        d.title:SetPoint("RIGHT", d.timer, "LEFT", -10, 0)
    end
    hudLayout(); hudUpdate(); Route.UpdateMoney()
    if ns.SyncTrackerDock then ns.SyncTrackerDock() end
end

local updateTicker
-- the route window only exists while a route runs (force: the tour's preview)
function Route.ShowHUD(show, force)
    if show == nil then show = not (hud and hud:IsShown()) end
    if show and not Route.active and not force then
        ns.Print("No route running. Open a reagent and tick Farm here on a zone's map to start one.")
        return
    end
    db().hud = show and true or false
    if show and not hud then
        buildHUD()
        hud:HookScript("OnHide", function() updateTicker(); if ns.SyncTrackerDock then ns.SyncTrackerDock() end end)
        hud:HookScript("OnShow", function() if ns.SyncTrackerDock then ns.SyncTrackerDock() end end)
    end
    if hud then
        hud:SetShown(show)
        if show then Route.ApplyDock() end
    end
    if updateTicker then updateTicker() end
end

----------------------------------------------------------------------------------------------------
-- minimap lines and node dots
----------------------------------------------------------------------------------------------------
local OUT_D = { [0] = 466 + 2 / 3, 400, 333 + 1 / 3, 266 + 2 / 3, 200, 133 + 1 / 3 }
local IN_D = { [0] = 300, 240, 180, 120, 80, 50 }
local mmHolder, mmDots, mmLines, mmLineBgs = nil, {}, {}, {}

-- clip segment A-B to the minimap (circle of radius R, or square half-size R); returns the inside part or nil
local function clipSegment(ax, ay, bx, by, R, square)
    local dx, dy = bx - ax, by - ay
    local t0, t1 = 0, 1
    if square then
        local p = { -dx, dx, -dy, dy }
        local q = { ax + R, R - ax, ay + R, R - ay }
        for k = 1, 4 do
            if p[k] == 0 then
                if q[k] < 0 then return nil end
            else
                local r = q[k] / p[k]
                if p[k] < 0 then if r > t1 then return nil elseif r > t0 then t0 = r end
                else if r < t0 then return nil elseif r < t1 then t1 = r end end
            end
        end
    else
        local a = dx * dx + dy * dy
        local b = 2 * (ax * dx + ay * dy)
        local c = ax * ax + ay * ay - R * R
        if a == 0 then return nil end
        local disc = b * b - 4 * a * c
        if disc <= 0 then return nil end
        local sq = math.sqrt(disc)
        local e0, e1 = (-b - sq) / (2 * a), (-b + sq) / (2 * a)
        t0, t1 = math.max(0, e0), math.min(1, e1)
        if t0 >= t1 then return nil end
    end
    return ax + dx * t0, ay + dy * t0, ax + dx * t1, ay + dy * t1
end

local function mmLine(i)
    local l = mmLines[i]
    if not l then l = mmHolder:CreateLine(nil, "ARTWORK", nil, 1); mmLines[i] = l end
    return l
end
local function mmLineBg(i)
    local lb = mmLineBgs[i]
    if not lb then lb = mmHolder:CreateLine(nil, "ARTWORK", nil, -1); mmLineBgs[i] = lb end
    return lb
end

local function minimapRadius()
    if Minimap.GetViewRadius then
        local ok, r = pcall(Minimap.GetViewRadius, Minimap)
        r = ok and num(r)
        if r and r > 0 then return r end
    end
    local z = Minimap:GetZoom() or 0
    local indoor = IsIndoors and IsIndoors()
    return ((indoor and IN_D or OUT_D)[z] or 466) / 2
end

local function mmDot(i)
    local d = mmDots[i]
    if not d then
        d = mmHolder:CreateTexture(nil, "OVERLAY")
        d:SetTexture(MASK)
        mmDots[i] = d
    end
    return d
end

local function minimapUpdate()
    if not Minimap then return end
    local A = Route.active
    if not mmHolder then
        mmHolder = CreateFrame("Frame", nil, Minimap)
        mmHolder:SetAllPoints(Minimap)
        mmHolder:SetFrameLevel((Minimap:GetFrameLevel() or 1) + 6)
    end
    local used, lused = 0, 0
    local px, py
    if A and (db().minimap or db().minimapLines or db().guideLine) then px, py = playerPos(A.map) end
    if px then
        local rotate = GetCVar and GetCVar("rotateMinimap") == "1"
        local f = rotate and facing() or 0
        if not (rotate and not facing()) then
            local cs, sn = math.cos(f), math.sin(f)
            local r = minimapRadius()
            local hw, hh = Minimap:GetWidth() / 2, Minimap:GetHeight() / 2
            local scale = hw / r
            local square = GetMinimapShape and GetMinimapShape() == "SQUARE"
            local c = ns.PIN_COLOR.nodes
            -- node positions in minimap pixels (reused buffer to avoid per-tick allocations)
            local P = mmHolder._P or {}; mmHolder._P = P
            local nNodes = #A.nodes
            for i = 1, nNodes do
                local nd = A.nodes[i]
                local E, N = (nd.x - px) * A.W, -(nd.y - py) * A.H
                if rotate then E, N = E * cs + N * sn, -E * sn + N * cs end
                local pt = P[i]
                if pt then pt[1], pt[2] = E * scale, N * scale else P[i] = { E * scale, N * scale } end
            end
            for i = nNodes + 1, #P do P[i] = nil end
            local R = (square and math.min(hw, hh) or hw) - 3
            local function seg(ax, ay, bx, by, cr, cg, cb, ca, thick)
                local x1, y1, x2, y2 = clipSegment(ax, ay, bx, by, R, square)
                if not x1 then return end
                lused = lused + 1
                local lb = mmLineBg(lused)
                lb:SetThickness(thick + 2)
                lb:SetColorTexture(0, 0, 0, 0.7)
                lb:SetStartPoint("CENTER", Minimap, x1, y1)
                lb:SetEndPoint("CENTER", Minimap, x2, y2)
                lb:Show()
                local l = mmLine(lused)
                l:SetThickness(thick)
                l:SetColorTexture(cr, cg, cb, ca)
                l:SetStartPoint("CENTER", Minimap, x1, y1)
                l:SetEndPoint("CENTER", Minimap, x2, y2)
                l:Show()
            end
            if db().minimapLines then
                local n = #P
                local lim = 3 * R
                for i = 1, n do
                    local a, b = P[i], P[i % n + 1]
                    -- skip edges that are plainly off the minimap
                    if not ((a[1] > lim and b[1] > lim) or (a[1] < -lim and b[1] < -lim) or (a[2] > lim and b[2] > lim) or (a[2] < -lim and b[2] < -lim)) then
                        seg(a[1], a[2], b[1], b[2], ns.T.accent[1], ns.T.accent[2], ns.T.accent[3], 0.85, 2)
                    end
                end
            end
            if db().guideLine and A.idx and P[A.idx] then
                seg(0, 0, P[A.idx][1], P[A.idx][2], 1, 1, 1, 0.9, 2)
            end
            if db().minimap then for i, nd in ipairs(A.nodes) do
                local E, N = (nd.x - px) * A.W, -(nd.y - py) * A.H
                local isT = i == A.idx
                if isT or (math.abs(E) < r * 1.5 and math.abs(N) < r * 1.5) then
                    local x, y = E, N
                    if rotate then x, y = E * cs + N * sn, -E * sn + N * cs end
                    x, y = x * scale, y * scale
                    local inside
                    if square then inside = math.abs(x) <= hw - 4 and math.abs(y) <= hh - 4
                    else inside = (x * x + y * y) <= (hw - 4) * (hw - 4) end
                    if not inside and isT then
                        -- keep the next node on the edge so it shows the way
                        if square then
                            local k = math.max(math.abs(x) / (hw - 5), math.abs(y) / (hh - 5))
                            x, y = x / k, y / k
                        else
                            local k = math.sqrt(x * x + y * y) / (hw - 5)
                            x, y = x / k, y / k
                        end
                        inside = true
                    end
                    if inside then
                        used = used + 1
                        local d = mmDot(used)
                        d:ClearAllPoints()
                        d:SetPoint("CENTER", Minimap, "CENTER", x, y)
                        if isT then d:SetSize(12, 12); d:SetVertexColor(1, 1, 1, 1)
                        else
                            local kc = nodeColor(A, nd.kind, c)
                            d:SetSize(7, 7); d:SetVertexColor(kc[1], kc[2], kc[3], isUp(nd) and 1 or 0.3)
                        end
                        d:Show()
                    end
                end
            end end
        end
    end
    for i = used + 1, #mmDots do mmDots[i]:Hide() end
    for i = lused + 1, #mmLines do mmLines[i]:Hide() end
    for i = lused + 1, #mmLineBgs do mmLineBgs[i]:Hide() end
end

----------------------------------------------------------------------------------------------------
-- world map loop
----------------------------------------------------------------------------------------------------
local wm
local function worldMapDraw()
    if not (WorldMapFrame and WorldMapFrame.GetCanvas) then return end
    local canvas = WorldMapFrame:GetCanvas()
    if not canvas then return end
    if not wm then
        wm = CreateFrame("Frame", nil, canvas)
        wm:SetAllPoints(canvas)
        wm.lines = {}
        canvas:HookScript("OnSizeChanged", function() worldMapDraw() end)
        if WorldMapFrame.OnMapChanged then pcall(hooksecurefunc, WorldMapFrame, "OnMapChanged", function() worldMapDraw() end) end
        WorldMapFrame:HookScript("OnShow", function() worldMapDraw() end)
    end
    for _, l in ipairs(wm.lines) do l:Hide() end
    local A = Route.active
    if not (A and db().worldmap and WorldMapFrame:GetMapID() == A.map) then return end
    wm:SetFrameLevel((canvas:GetFrameLevel() or 1) + 3)
    local w, h = canvas:GetWidth(), canvas:GetHeight()
    if not (w and h and w > 0) then return end
    local n = #A.nodes
    for i, nd in ipairs(A.nodes) do
        local nx = A.nodes[i % n + 1]
        local l = wm.lines[i]
        if not l then l = wm:CreateLine(nil, "OVERLAY"); wm.lines[i] = l end
        l:SetThickness(math.max(2, w / 350))
        l:SetColorTexture(ns.T.accent[1], ns.T.accent[2], ns.T.accent[3], 0.9)
        l:SetStartPoint("TOPLEFT", wm, nd.x * w, -nd.y * h)
        l:SetEndPoint("TOPLEFT", wm, nx.x * w, -nx.y * h)
        l:Show()
    end
end

----------------------------------------------------------------------------------------------------
-- ticking
----------------------------------------------------------------------------------------------------
local ticker = CreateFrame("Frame")
local acc = 0
local arriveSq = ARRIVE_YD * ARRIVE_YD
local function tick(_, el)
    acc = acc + el
    if acc < 0.08 then return end
    local step = acc
    acc = 0
    local A = Route.active
    if A then
        local px, py = playerPos(A.map)
        if px and not A.anchored then Route.FromNearest(); px, py = playerPos(A.map) end
        if px then
            local t = now()
            if Route.session then Route.session.secs = Route.session.secs + step end
            local meX, meY = px * A.W, py * A.H
            -- every node you get close to counts as visited (gathered, or seen empty)
            local hitTarget = false
            for i, nd in ipairs(A.nodes) do
                local dx, dy = meX - nd.X, meY - nd.Y
                if math.abs(dx) <= ARRIVE_YD and math.abs(dy) <= ARRIVE_YD and (dx * dx + dy * dy) <= arriveSq then
                    if isUp(nd) or not nd.visited then
                        if A.pending and A.pending.key ~= nd.key then
                            local st = stats(A.map); local s = st[A.pending.key] or { 0, 0 }
                            s[2] = (s[2] or 0) + 1; st[A.pending.key] = s
                            if ns.RecordTraffic then ns.RecordTraffic(A.map, false) end
                        end
                        A.pending = { key = nd.key, t = t }
                        nd.visited = t
                        remember(A.map, nd)
                    end
                    if i == A.idx then hitTarget = true end
                end
            end
            if A.pending and t - A.pending.t > HIT_WINDOW then
                local st = stats(A.map); local s = st[A.pending.key] or { 0, 0 }
                s[2] = (s[2] or 0) + 1; st[A.pending.key] = s
                if ns.RecordTraffic then ns.RecordTraffic(A.map, false) end
                A.pending = nil
            end
            if hitTarget or (not A.waiting and not isUp(A.nodes[A.idx])) then Route.SetTarget(A.idx + A.dir)
            elseif A.waiting then
                for _, nd in ipairs(A.nodes) do if isUp(nd) then A.waiting = false; Route.SetTarget(A.idx); break end end
            end
        end
    end
    minimapUpdate()
    hudUpdate()
end
updateTicker = function()
    local need = Route.active ~= nil or (hud and hud:IsShown())
    ticker:SetScript("OnUpdate", need and tick or nil)
    if not need then acc = 0 end
end
Route._Tick = tick
updateTicker()

ns.On("ROUTE_CHANGED", function()
    -- a route started: show the window; stopped: hide it until the next one starts
    if hud then hud._fit = nil end
    if hud and hud.chainCard and not Route.chain then hud.chainCard:Hide() end
    if not Route.active and Route.ClearToasts then Route.ClearToasts() end
    if Route.active then
        if db().hud then Route.ShowHUD(true) end
    elseif hud and hud:IsShown() then
        hud:Hide()
    end
    hudLayout(); hudUpdate(); applyHudLook(); updateTicker()
    if ns.SyncTrackerDock then ns.SyncTrackerDock() end
    worldMapDraw()
    if ns.MiniMap and ns.MiniMap.frame then ns.MiniMap:Redraw() end
end)
ns.On("ROUTE_TARGET", function()
    if ns.MiniMap and ns.MiniMap.frame then ns.MiniMap:Redraw() end
    -- the new next node drops into its ring with a ripple (next frame, once the HUD has moved it)
    C_Timer.After(0, function()
        if hud and hud:IsShown() and Route.active and hud.target and hud.target:IsShown() then
            ns.PinDrop(hud.target, 10, 0.22)
            if hud.targetRim then ns.PinDrop(hud.targetRim, 10, 0.22) end
            if hud.ripple then hud.ripple:Fire(hud.target, (DOT_TARGET + 8) * 1.6) end
        end
    end)
end)
ns.On("PRICES_CHANGED", function() Route.ClearCache(); Route.UpdateMoney() end)
ns.On("LOGIN", function()
    -- once: the new "Fit the route" view replaces the old whole-zone default
    if not db().fitViewSet then
        db().fitViewSet = true
        if db().zoom == nil or db().zoom == "zone" then db().zoom = "route" end
    end
    -- once (3.14.36): the "Next" row and tall gold panel are gone, so the map takes their room
    if not db().hudV2 then
        db().hudV2 = true
        if db().mapH then db().mapH = math.min(MAX_MAP_H, db().mapH + 70) end
    end
    local a = db().active
    if a and a[1] then Route.Start(a[1], a[2], true) end
end)

Route._OnBags = onBags
local bagEv = CreateFrame("Frame")
bagEv:RegisterEvent("BAG_UPDATE_DELAYED")
bagEv:RegisterEvent("PLAYER_LOGOUT")
bagEv:RegisterEvent("CHAT_MSG_LOOT")
bagEv:RegisterEvent("PLAYER_REGEN_DISABLED")
bagEv:RegisterEvent("PLAYER_REGEN_ENABLED")
pcall(bagEv.RegisterEvent, bagEv, "LOOT_OPENED")
pcall(bagEv.RegisterEvent, bagEv, "LOOT_READY")
pcall(bagEv.RegisterUnitEvent, bagEv, "UNIT_SPELLCAST_SUCCEEDED", "player")
bagEv:SetScript("OnEvent", function(_, event, msg, _, _, _, who)
    if event == "PLAYER_LOGOUT" then saveSession()
    elseif event == "LOOT_OPENED" or event == "LOOT_READY" or event == "UNIT_SPELLCAST_SUCCEEDED" then Route.MarkGather()
    elseif event == "PLAYER_REGEN_DISABLED" or event == "PLAYER_REGEN_ENABLED" then
        Route.inCombat = event == "PLAYER_REGEN_DISABLED"
        applyHudLook()
    elseif event == "CHAT_MSG_LOOT" then onLoot(msg)
    else onBags() end
end)

----------------------------------------------------------------------------------------------------
-- quick start: Ctrl+Alt-click a gathered reagent (bags, chat links, tooltips' items)
----------------------------------------------------------------------------------------------------
if hooksecurefunc and HandleModifiedItemClick then
    hooksecurefunc("HandleModifiedItemClick", function(itemLink)
        if not (IsControlKeyDown and IsControlKeyDown() and IsAltKeyDown and IsAltKeyDown()) then return end
        local id = type(itemLink) == "string" and tonumber(itemLink:match("item:(%d+)"))
        if id and Route.HasNodes(id) then Route.Start(id) end
    end)
end

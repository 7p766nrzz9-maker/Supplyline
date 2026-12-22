-- Supplyline - the answers: can you use a source, the best way for YOU to get an item or learn a recipe,
-- buy or farm, and the crafting planner's reagent maths.
local _, ns = ...
local D = ns.Data

local function lvl() return UnitLevel and UnitLevel("player") or 60 end
local function onlyUsable() return SupplylineDB.onlyUsable ~= false end
ns.OnlyUsable = onlyUsable

----------------------------------------------------------------------------------------------------
-- can you use this source?  returns block (string: why not) and warn (string: careful)
----------------------------------------------------------------------------------------------------
function ns.EntryCheck(e)
    if not e then return nil end
    local block, warn
    if e.req and e.req[1] and e.req[2] then
        local name = ns.SKILL_NAME[e.req[1]] or "the profession"
        local have = ns.PlayerSkill(e.req[1])
        if not have then block = "needs " .. name
        elseif have < e.req[2] then block = string.format("needs %s %d (you have %d)", name, e.req[2], have) end
    end
    local npc = e.npc
    local me = ns.PlayerFaction()
    if npc and not block then
        local f = npc[6]
        if e.kind == "vend" or e.kind == "train" or e.kind == "quest" then
            if f and f ~= "" and f ~= "AH" and me and not f:find(me, 1, true) then
                block = f == "A" and "Alliance only" or "Horde only"
            end
        elseif e.kind == "mobs" or e.kind == "skin" or e.kind == "farm" then
            if f and me and f:find(me, 1, true) then block = "friendly to you - can't be attacked" end
            local lo = npc[2]
            if not block and lo and lo > lvl() + 8 then block = string.format("level %d mobs (you're %d)", lo, lvl())
            elseif not block and lo and lo > lvl() + 3 then warn = string.format("level %d - above you", lo) end
        end
    end
    if e.qlevel and not block and e.qlevel > lvl() + 5 then warn = "quest level " .. e.qlevel end
    if e.rep and e.rep[1] and not block then
        local have = ns.PlayerStanding(e.rep[1])
        if have and e.rep[2] and have < e.rep[2] then
            block = string.format("needs %s with %s (you're %s)", ns.STANDING[e.rep[2]] or "?", D.factions[e.rep[1]] or "?", ns.STANDING[have] or "?")
        end
    end
    return block, warn
end

----------------------------------------------------------------------------------------------------
-- helpers
----------------------------------------------------------------------------------------------------
local function here() return C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player") end

-- the zone of a spawn table that's best for you: yours, else the one with most spots
local function bestZone(spawns, openOnly)
    if not spawns then return nil end
    local h = here()
    if h and spawns[h] and (not openOnly or ns.OpenWorldMap(h)) then return h, true end
    local best, bn
    for map, packed in pairs(spawns) do
        if openOnly and not ns.OpenWorldMap(map) then packed = "" end
        local n = #packed / 6
        if n > 0 and (not bn or n > bn) then best, bn = map, n end
    end
    return best, false
end

local VERB = { ore = "Mine", herb = "Pick", pool = "Fish" }

-- the route zone to recommend: yours when it's worth it, else the best-ranked one
local function routeZone(itemID)
    local zones = ns.Route.Zones(itemID)
    local h = here()
    for _, z in ipairs(zones) do if z.map == h and z.n >= 8 and not z.danger then return z end end
    return zones[1]
end

-- how good a mob is for you: drop chance, weighted by level fit, elites and the other faction's land
local function mobScore(npc, chance)
    local L = lvl()
    local lo = npc[2] or L
    local fit = lo <= L + 2 and 1 or lo <= L + 5 and 0.5 or 0.15
    if (npc[4] or 0) > 0 then fit = fit * 0.4 end
    local map = bestZone(npc[9], true)
    local zi = map and D.zoneInfo and D.zoneInfo[map]
    local me = ns.PlayerFaction()
    if zi and me then
        local mineN, theirs = me == "A" and zi[3] or zi[4], me == "A" and zi[4] or zi[3]
        if theirs > 3 * mineN + 20 then fit = fit * 0.5 end
    end
    return (chance or 0) * fit
end

----------------------------------------------------------------------------------------------------
-- buy or farm: how much buying costs and how long farming takes
----------------------------------------------------------------------------------------------------
-- items per hour you'd get farming it yourself (measured from your runs when there are any)
function ns.FarmRate(itemID)
    local R = ns.Route
    -- nodes and open-world mobs alike: the best route zone
    local z = R and routeZone(itemID)
    if z then
        -- your own runs: count of this item looted per hour, not the gold value of everything you looted
        local iph = R.ItemsPerHour and R.ItemsPerHour(itemID, z.map)
        if iph then return iph, z.map, true end
        local est = R.EstItemsPerHour and R.EstItemsPerHour(z)   -- estimated items an hour, no prices involved
        if est and est > 0 then return est, z.map, false end
    end
    if R and R.HasNodes(itemID) then return nil end
    -- mob drops with no open-world route: about 60 kills an hour at the best usable mob
    local src = D.src[itemID]
    local best, bestScore, bmap
    for _, m in ipairs(ns.AttackableMobs(src and src.mobs)) do
        local npc = D.npcs[m[1]]
        local zmap = npc and npc[9] and (bestZone(npc[9], true))
        if zmap and m[2] then
            local block = ns.EntryCheck({ npc = npc, kind = "mobs" })
            local sc = mobScore(npc, m[2])
            if not block and (not bestScore or sc > bestScore) then best, bestScore, bmap = m[2], sc, zmap end
        end
    end
    if best then return 60 * best / 10000, bmap, false end
    return nil
end

function ns.BuyOrFarm(itemID, qty)
    qty = qty or 20
    local out = { qty = qty }
    local price, from = ns.Prices.BuyPrice(itemID)
    if price then out.buy, out.from = price * qty, from end
    local rate, map, measured = ns.FarmRate(itemID)
    if rate and rate > 0 then out.minutes, out.map, out.measured = qty / rate * 60, map, measured end
    return out
end

-- the buy-or-farm verdict for the detail card: both sides, and which one wins.
-- Farming wins when it takes 15 minutes or less, or earns at least 15g an hour (what the items you'd farm
-- are worth); otherwise buying wins. With only one side known, that side wins.
local FARM_QUICK_MIN, FARM_WORTH = 15, 150000
ns.FARM_RULE = { minutes = FARM_QUICK_MIN, gph = FARM_WORTH }
function ns.Verdict(itemID, qty)
    qty = math.max(1, math.floor(qty or 20))
    local P = ns.Prices
    local v = { qty = qty, itemID = itemID }
    local unit, from = P.BuyPrice(itemID)
    if unit then
        v.unit, v.total, v.from = unit, unit * qty, from
        if from ~= "vendor" then v.available, v.age = P.Available(itemID), P.AgeText(itemID) end
    end
    local rate, map, measured = ns.FarmRate(itemID)
    if rate and rate > 0 then
        v.rate, v.map, v.measured = rate, map, measured
        v.minutes = qty / rate * 60
        -- the same careful price the zone estimates use; estimates keep what's left after the 5% auction house cut
        local worth = (P.Estimate and P.Estimate(itemID)) or unit
        if worth then v.gph = rate * worth * (measured and 1 or (ns.Route and ns.Route.AH_CUT or 0.95)) end
        local R = ns.Route
        if R and map then
            for _, z in ipairs(R.Zones(itemID)) do
                if z.map == map then
                    v.zone = z
                    if z.kind == "mob" then v.perUnit, v.spots = z.chance, z.n
                    elseif z.chance and z.chance < 0.5 then v.perUnit, v.spots, v.isChance = z.chance, z.n, true   -- a rare find
                    else v.perUnit, v.spots = (R.YIELD[z.kind] or 1.5), z.n end
                    break
                end
            end
        end
        v.canRoute = R and R.CanFarm and map and R.CanFarm(itemID, map) or false
    end
    if v.total and v.minutes then
        v.pick = (v.minutes <= FARM_QUICK_MIN or (v.gph or 0) >= FARM_WORTH) and "farm" or "buy"
    elseif v.minutes then v.pick = "farm"
    elseif v.total then v.pick = "buy" end
    return v
end

-- minutes as "8 min", "1.5 hours"
function ns.MinutesText(m)
    if not m then return nil end
    if m < 1 then return "under a minute" end
    if m < 90 then return string.format("%d min", math.floor(m + 0.5)) end
    if m < 600 then return string.format("%.1f hours", m / 60) end
    return string.format("%d hours", math.floor(m / 60 + 0.5))
end

function ns.BuyOrFarmText(itemID, qty)
    local b = ns.BuyOrFarm(itemID, qty)
    local parts = {}
    -- one fact per line: what buying costs, how long farming takes, and what farming earns
    if b.buy then parts[#parts + 1] = ns.Gray("Buy " .. b.qty .. ":  ") .. ns.Money(b.buy) end
    if b.minutes then
        local m = b.minutes
        local t = m < 1 and "under a minute" or m < 90 and string.format("about %d min", math.floor(m + 0.5))
            or (m < 600 and string.format("about %.1f hours", m / 60) or string.format("about %d hours", math.floor(m / 60 + 0.5)))
        parts[#parts + 1] = ns.Gray("Farm " .. b.qty .. ":  ") .. t .. ns.Gray(b.map and (" in " .. ns.ZoneName(b.map)) or "")
    end
    if b.buy and b.minutes then
        local perHour = b.buy / (b.minutes / 60)
        parts[#parts + 1] = ns.Gray("Farming earns:  ") .. ns.Money(perHour) .. ns.Gray(" an hour")
    end
    return #parts > 0 and table.concat(parts, "\n") or nil
end

----------------------------------------------------------------------------------------------------
-- the best way for you to get an item
-- returns { title, detail, action = "farm"/"waypoint"/"recipe", map, spawns, name, spellID }
----------------------------------------------------------------------------------------------------
function ns.BestWay(itemID)
    local src = D.src[itemID] or {}
    local item = D.items[itemID]
    local R = ns.Route

    -- 1. a vendor you can use that never runs out
    for _, v in ipairs(src.vend or {}) do
        local npc = D.npcs[v[1]]
        if npc and not v[2] and not ns.EntryCheck({ npc = npc, kind = "vend" }) then
            local map, mine = bestZone(npc[9])
            return { title = "Buy it from " .. npc[1], detail = (map and (ns.ZoneName(map) .. (mine and "  -  you're here" or "")) or "location unknown") ..
                (item and item[6] and ("  -  " .. ns.Money(item[6]) .. " each") or ""), action = "waypoint", spawns = npc[9], name = npc[1] }
        end
    end
    -- 2. gather it with a profession you have
    if R and R.HasNodes(itemID) then
        for _, n in ipairs(src.nodes or {}) do
            local line = n[2] == "herb" and ns.SKILL.herb or n[2] == "ore" and ns.SKILL.ore or n[2] == "pool" and ns.SKILL.fish
            local have = line and ns.PlayerSkill(line)
            if have and have >= (n[3] or 1) then
                local h = here()
                local z = routeZone(itemID)
                local obj = D.objs[n[1]]
                if z then
                    return { title = string.format("%s %s in %s", VERB[n[2]] or "Gather", obj and obj[1] or "nodes", ns.ZoneName(z.map)),
                        detail = string.format("%s%d nodes  -  %s a lap%s", z.map == h and "You're here  -  " or "", z.n, R.LapText(z.len),
                            z.gph and ("  -  ~" .. ns.Money(z.gph) .. " an hour") or ""),
                        action = "farm", map = z.map }
                end
            end
        end
    end
    -- 3. craft it with a profession you have
    do
        local c, how = ns.CraftFor(itemID)
        if c then
            local reag = {}
            for i = 1, #c[5], 2 do reag[#reag + 1] = c[5][i + 1] .. "x " .. ns.ItemName(c[5][i]) end
            return { title = "Make it: " .. c[2], detail = table.concat(reag, ", ") ..
                (how == "maybe" and ("\n" .. ns.Gray("Recipe knowledge unknown: open your " .. c[3] .. " window once so Supplyline can check.")) or ""),
                action = "recipe", spellID = c[1] }
        end
    end
    -- 4. the best mob you can kill
    local best, bc
    for _, m in ipairs(ns.FarmableMobs(src.mobs)) do
        local npc = D.npcs[m[1]]
        if npc and npc[9] and next(npc[9]) and not ns.EntryCheck({ npc = npc, kind = "mobs" }) then
            local score = mobScore(npc, m[2])
            if not bc or score > bc then best, bc = { npc = npc, chance = m[2] }, score end
        end
    end
    if best and (best.chance or 0) >= 300 then
        local map, mine = bestZone(best.npc[9], true)
        return { title = string.format("Kill %s %s", best.npc[1], ns.Gray(ns.LevelText(best.npc[2], best.npc[3]))),
            detail = string.format("%s%s  -  %s drop chance", ns.ZoneName(map), mine and " (you're here)" or "", ns.Chance(best.chance)),
            action = (R and R.CanFarm(itemID, map)) and "farm" or "waypoint", map = map, spawns = best.npc[9], name = best.npc[1] }
    end
    -- 5. the auction house
    local price, from = ns.Prices.Market(itemID)
    if price then
        return { title = "Buy it on the auction house", detail = "About " .. ns.Money(price) .. " each  (" .. from .. ")" }
    end
    if best then
        local map = bestZone(best.npc[9], true)
        return { title = "Kill " .. best.npc[1], detail = ns.ZoneName(map) .. "  -  " .. ns.Chance(best.chance) .. " drop chance",
            action = "waypoint", map = map, spawns = best.npc[9], name = best.npc[1] }
    end
    if src.vend and src.vend[1] then
        local npc = D.npcs[src.vend[1][1]]
        if npc then return { title = "Sold by " .. npc[1], detail = ns.Red((ns.EntryCheck({ npc = npc, kind = "vend" })) or "limited stock"), action = "waypoint", spawns = npc[9], name = npc[1] } end
    end
    -- nothing you can use yet: the best source anyway, and why not
    local any, ac
    for _, m in ipairs(ns.FarmableMobs(src.mobs)) do
        local npc = D.npcs[m[1]]
        if npc and npc[9] and next(npc[9]) and (not ac or (m[2] or 0) > ac) then any, ac = { npc = npc, c = m[2] }, m[2] or 0 end
    end
    if any then
        local map = bestZone(any.npc[9], true)
        return { label = "Best source (not for you yet)", title = "Kill " .. any.npc[1] .. " " .. ns.Gray(ns.LevelText(any.npc[2], any.npc[3])),
            detail = ns.ZoneName(map) .. "  -  " .. ns.Chance(any.c) .. "  -  " .. ns.Red((ns.EntryCheck({ npc = any.npc, kind = "mobs" })) or ""),
            action = "waypoint", spawns = any.npc[9], name = any.npc[1] }
    end
    for _, c in ipairs(src.craft or {}) do
        return { label = "Best source (not for you yet)", title = "Made by " .. (c[3] or "a profession") .. ": " .. c[2],
            detail = ns.Red(string.format("needs %s %d", c[3] or "?", c[4] or 1)), action = "recipe", spellID = c[1] }
    end
    return nil
end

----------------------------------------------------------------------------------------------------
-- trade-reputation recipes (bought with Merchant's Favor from your faction's trade camp:
-- the Azeroth Commerce Authority for the Alliance, Durotar Supply and Logistics for the Horde).
-- returns the favor entry { favor, standing } or nil; cached once per recipe
local favorOf = {}
function ns.RecipeFavor(spellID)
    local v = favorOf[spellID]
    if v == nil then
        v = false
        local rs = D.rsrc and D.rsrc[spellID]
        for _, item in ipairs(rs and rs[3] or {}) do
            local ri = D.ritems and D.ritems[item]
            local src = ri and ri[10]
            if src and src.favor then v = src.favor; break end
        end
        favorOf[spellID] = v
    end
    return v or nil
end
-- your faction's trade organisation, and its short tag ("ACA" or "DSL")
function ns.TradeOrg()
    local me = ns.PlayerFaction and ns.PlayerFaction()
    local fac = me == "H" and ns.TRADE_REP.H or ns.TRADE_REP.A
    return fac, (me == "H" and "DSL" or "ACA")
end
function ns.FavorTag()
    local _, tag = ns.TradeOrg()
    return ns.Gold(tag)
end

-- the best way for you to learn a recipe
----------------------------------------------------------------------------------------------------
function ns.BestLearn(spellID)
    local r = D.recipes[spellID]
    if not r then return nil end
    local rs = D.rsrc and D.rsrc[spellID]
    local out = {}
    -- can you learn it at all?
    local line = ns.LineOf(r[2])
    local have = line and ns.PlayerSkill(line)
    local profName = ns.PROF[r[2]] and ns.PROF[r[2]].name or r[2]
    if not have then out.req = ns.Red("You don't have " .. profName)
    elseif r[3] and have < r[3] then out.req = ns.Red(string.format("Needs %s %d - you have %d", profName, r[3], have))
    else out.req = ns.Green(string.format("You can learn it (%s %d)", profName, have)) end
    if rs and rs[2] then out.kind = "auto"; out.title, out.detail = "Learned automatically", "Comes with the profession or a skill rank."; return out end
    if rs and rs[1] then
        local list = ns.TrainersFor(r[2], r[3], 1)
        local t = list[1]
        if t then
            local map, mine = bestZone(t.npc[9])
            out.title = "Train it at " .. t.npc[1]
            out.detail = (map and ns.ZoneName(map) .. (mine and " (you're here)" or "") or "") .. "  -  " .. ns.Money(rs[1])
            out.action, out.spawns, out.name = "waypoint", t.npc[9], t.npc[1]
            out.kind, out.short = "trainer", ns.Money(rs[1])
            return out
        end
    end
    for _, item in ipairs(rs and rs[3] or {}) do
        local ri = D.ritems[item]
        local src = ri and ri[10] or {}
        for _, v in ipairs(src.vend or {}) do
            local npc = D.npcs[v[1]]
            local block = npc and ns.EntryCheck({ npc = npc, kind = "vend", rep = ri[6] and { ri[6], ri[7] } or nil })
            if npc and not block then
                local map, mine = bestZone(npc[9])
                out.title = "Buy the pattern from " .. npc[1]
                out.detail = (map and ns.ZoneName(map) .. (mine and " (you're here)" or "") or "") .. (ri[8] and ("  -  " .. ns.Money(ri[8])) or "") ..
                    (ri[6] and ("  -  " .. (ns.RepText(ri[6], ri[7]) or "")) or "")
                out.action, out.spawns, out.name = "waypoint", npc[9], npc[1]
                out.kind, out.short, out.item = "vendor", map and ns.ZoneName(map) or npc[1], item
                out.zone = map and ns.ZoneName(map) or nil
                if ri[6] then out.kind = "rep" end   -- sold only at a reputation level
                return out
            end
        end
        if src.quests and src.quests[1] then
            local q = src.quests[1]
            local giver = q[4] and q[4][1] and D.npcs[q[4][1]]
            out.title = "Quest: " .. (q[2] or "?"):gsub("%s*%(%d+%)%a*$", "")
            out.detail = giver and ("from " .. giver[1]) or ""
            out.action, out.spawns, out.name = giver and "waypoint", giver and giver[9], giver and giver[1]
            out.kind, out.short, out.item = "quest", "Quest", item
            return out
        end
        if src.favor then
            out.title = "Trade reputation: " .. src.favor[1] .. " Merchant's Favor"
            out.detail = src.favor[2] and ("needs " .. ns.STANDING[src.favor[2]]) or "no reputation needed"
            out.kind, out.short, out.item = "rep", "Merchant's Favor", item
            return out
        end
        local best, bc
        for _, m in ipairs(ns.FarmableMobs(src.mobs)) do
            local npc = D.npcs[m[1]]
            if npc and npc[9] and next(npc[9]) and not ns.EntryCheck({ npc = npc, kind = "mobs" }) and (not bc or (m[2] or 0) > bc) then best, bc = { npc = npc, c = m[2] }, m[2] or 0 end
        end
        if best then
            local map = bestZone(best.npc[9], true)
            out.title = (ri[9] and "World drop - best: " or "Drops from ") .. best.npc[1]
            out.detail = ns.ZoneName(map) .. "  -  " .. ns.Chance(best.c) .. " drop chance"
            out.action, out.map, out.spawns, out.name, out.item = "farm", map, best.npc[9], best.npc[1], item
            out.kind, out.short, out.zone = "drop", ns.ZoneName(map) .. "  " .. ns.Chance(best.c), ns.ZoneName(map)
            out.chance = (best.c and best.c > 0) and ns.Chance(best.c) or nil
            return out
        end
    end
    -- nothing you can use yet: the best known drop anyway, and why not
    for _, item in ipairs(rs and rs[3] or {}) do
        local ri = D.ritems[item]
        local src = ri and ri[10] or {}
        local best, bc
        for _, m in ipairs(ns.FarmableMobs(src.mobs)) do
            local npc = D.npcs[m[1]]
            if npc and npc[9] and next(npc[9]) and (not bc or (m[2] or 0) > bc) then best, bc = { npc = npc, c = m[2] }, m[2] or 0 end
        end
        if best then
            local map = bestZone(best.npc[9], true)
            out.label = "Best source (not for you yet)"
            out.title = (ri[9] and "World drop - best: " or "Drops from ") .. best.npc[1] .. " " .. ns.Gray(ns.LevelText(best.npc[2], best.npc[3]))
            out.detail = ns.ZoneName(map) .. "  -  " .. ns.Chance(best.c) .. "  -  " .. ns.Red((ns.EntryCheck({ npc = best.npc, kind = "mobs" })) or "")
            out.action, out.spawns, out.name = "waypoint", best.npc[9], best.npc[1]
            out.kind, out.short, out.zone = "later", ns.ZoneName(map), ns.ZoneName(map)
            return out
        end
    end
    out.kind = "none"
    out.title, out.detail = "No source you can use right now", "Turn off \"Only what I can use\" to see every source."
    return out
end

----------------------------------------------------------------------------------------------------
-- crafting planner: what a list of crafts needs, after what you already have
-- plan = { [spellID] = crafts }; returns rows sorted { id, need, have, missing, craft = n made, via = recipe name, depth }
----------------------------------------------------------------------------------------------------
----------------------------------------------------------------------------------------------------
-- why a zone is the recommended one, in a few words: "Mining 65  -  In your current zone  -  Most spots"
----------------------------------------------------------------------------------------------------
local GATHER_PROF = { ore = "Mining", herb = "Herbalism", pool = "Fishing" }
function ns.RecommendReason(itemID, mapID, counts)
    local bits = {}
    local src = itemID and D.src[itemID]
    -- what it takes: the gathering skill for this zone's nodes, or the mobs' level
    local need, prof
    for _, n in ipairs(src and src.nodes or {}) do
        local o = D.objs[n[1]]
        if o and o[4] and o[4][mapID] and GATHER_PROF[o[2]] then
            local sk = math.max(1, o[3] or 1)
            if not need or sk < need then need, prof = sk, GATHER_PROF[o[2]] end
        end
    end
    if need then
        local line = ns.LineOf and ns.LineOf(prof)
        local have = line and ns.PlayerSkill(line)
        bits[#bits + 1] = ns.Color((have and have >= need) and "ff40d040" or "ffff5050", prof .. " " .. need)
    end
    local pmap = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player")
    if pmap == mapID then bits[#bits + 1] = ns.Color("ff40d040", "In your current zone") end
    if counts then
        local best, n = nil, 0
        for m, c in pairs(counts) do if c > n then best, n = m, c end end
        if best == mapID and n > 0 then bits[#bits + 1] = ns.Color("ffe6e6e6", "Most spots") end
    end
    return #bits > 0 and table.concat(bits, ns.Gray("  -  ")) or nil
end

----------------------------------------------------------------------------------------------------
-- which recipes this character knows. The game only tells addons once a profession window has been
-- opened, so Supplyline remembers it per character: true = known, false = not known, nil = can't tell yet
----------------------------------------------------------------------------------------------------
local function knownDB()
    SupplylineDB.known = SupplylineDB.known or {}
    local key = (UnitName and UnitName("player") or "?") .. "-" .. (GetRealmName and GetRealmName() or "?")
    SupplylineDB.known[key] = SupplylineDB.known[key] or { profs = {}, spells = {}, yield = {} }
    return SupplylineDB.known[key]
end
function ns.KnowsRecipe(spellID)
    local r = D.recipes[spellID]
    if not r then return nil end
    local k = knownDB()
    if k.spells[spellID] then return true end
    if k.profs[r[2]] then return false end          -- that profession's window was read and it isn't there
    if IsPlayerSpell then
        local ok, yes = pcall(IsPlayerSpell, spellID)
        if ok and yes then return true end
    end
    return nil
end
function ns.RecipeYield(spellID) return knownDB().yield[spellID] or 1 end
-- read the open profession window (C_TradeSkillUI + legacy CraftFrame fallback for Enchanting)
local function profKeyFromSkillLine(line)
    if not line then return nil end
    for k, l in pairs(ns.PROF_LINE or {}) do if l == line then return k end end
    return nil
end
local function readTradeSkill()
    local k = knownDB()
    local profs, changed = {}, false
    local basePk   -- the open window's profession; only counted as read once its recipes actually load
    local T = C_TradeSkillUI
    if T and T.GetBaseProfessionInfo then
        local ok, pi = pcall(T.GetBaseProfessionInfo)
        basePk = ok and pi and profKeyFromSkillLine(pi.professionID)
    end
    if T and T.GetAllRecipeIDs and T.GetRecipeInfo then
        local ok, ids = pcall(T.GetAllRecipeIDs)
        if ok and type(ids) == "table" and #ids > 0 then
            for _, id in ipairs(ids) do
                local ok2, info = pcall(T.GetRecipeInfo, id)
                if ok2 and info and info.learned then
                    if not k.spells[id] then changed = true end
                    k.spells[id] = true
                    local r = D.recipes[id]
                    if r then profs[r[2]] = true end
                    if T.GetRecipeSchematic then
                        local ok3, sch = pcall(T.GetRecipeSchematic, id, false)
                        if ok3 and sch and type(sch.quantityMin) == "number" and sch.quantityMin > 1 then
                            k.yield[id] = (sch.quantityMin + (sch.quantityMax or sch.quantityMin)) / 2
                        end
                    end
                end
            end
        end
    end
    if not next(profs) and GetNumCrafts and GetCraftInfo then
        local n = GetNumCrafts() or 0
        if n > 0 then
            for i = 1, n do
                local name, _, typ = GetCraftInfo(i)
                if name and typ ~= "header" then
                    for sid, r in pairs(D.recipes) do
                        if r[1] == name then
                            if not k.spells[sid] then changed = true end
                            k.spells[sid] = true
                            profs[r[2]] = true
                            break
                        end
                    end
                end
            end
        end
    end
    if basePk and next(profs) then profs[basePk] = true end
    for p in pairs(profs) do
        if not k.profs[p] then changed = true end
        k.profs[p] = true
    end
    if changed then
        ns.Fire("PLAN_CHANGED")
        ns.Fire("KNOWN_CHANGED")
    end
end
local tsEv = CreateFrame("Frame")
for _, e in ipairs({ "TRADE_SKILL_SHOW", "TRADE_SKILL_LIST_UPDATE", "CRAFT_SHOW", "NEW_RECIPE_LEARNED" }) do pcall(tsEv.RegisterEvent, tsEv, e) end
tsEv:SetScript("OnEvent", function(_, e, spell)
    if e == "NEW_RECIPE_LEARNED" and type(spell) == "number" then
        knownDB().spells[spell] = true
        ns.Fire("PLAN_CHANGED")
        ns.Fire("KNOWN_CHANGED")
        return
    end
    C_Timer.After(0.2, readTradeSkill)
end)

-- a craft of yours that makes this item. known: the character knows the recipe; maybe: they have the
-- skill but Supplyline can't tell yet whether they know it
local function craftFor(itemID)
    local src = D.src[itemID]
    local maybe
    for _, c in ipairs(src and src.craft or {}) do
        local line = ns.LineOf(c[3])
        local have = line and ns.PlayerSkill(line)
        if have and have >= (c[4] or 1) then
            local k = ns.KnowsRecipe(c[1])
            if k == true then return c, "known" end
            if k == nil and not maybe then maybe = c end
        end
    end
    if maybe then return maybe, "maybe" end
end
ns.CraftFor = craftFor

function ns.PlanReagents(plan)
    local demand, depth, via, made, maybeCraft = {}, {}, {}, {}, {}
    for sid, n in pairs(plan or {}) do
        local r = D.recipes[sid]
        if r and n > 0 then
            for i = 1, #r[5], 2 do
                local id = r[5][i]
                demand[id] = (demand[id] or 0) + r[5][i + 1] * n
                depth[id] = depth[id] or 0
            end
        end
    end
    -- make intermediates (bars from ore, bolts from cloth) yourself when you have the profession
    for _ = 1, 4 do
        local changed = false
        for id, need in pairs(demand) do
            local c, how = craftFor(id)
            local short = need - ns.ItemCount(id) - (made[id] or 0)
            if c and how == "maybe" then maybeCraft[id] = c end
            -- only plan to make it yourself when you're known to have the recipe
            if c and how == "known" and short > 0 and (depth[id] or 0) < 3 then
                local per = ns.RecipeYield(c[1])
                local crafts = math.ceil(short / per)
                made[id] = (made[id] or 0) + crafts * per
                via[id] = c[2]
                for i = 1, #c[5], 2 do
                    local rid = c[5][i]
                    demand[rid] = (demand[rid] or 0) + c[5][i + 1] * crafts
                    depth[rid] = math.max(depth[rid] or 0, (depth[id] or 0) + 1)
                end
                changed = true
            end
        end
        if not changed then break end
    end
    local rows = {}
    for id, need in pairs(demand) do
        local have = ns.ItemCount(id)
        local m = made[id] or 0
        rows[#rows + 1] = { id = id, need = need, have = have, craft = math.min(m, math.max(0, need - have)), via = via[id], depth = depth[id] or 0,
            missing = math.max(0, need - have - m), maybe = (m == 0) and maybeCraft[id] or nil }
    end
    table.sort(rows, function(a, b)
        if a.depth ~= b.depth then return a.depth < b.depth end
        return ns.ItemName(a.id) < ns.ItemName(b.id)
    end)
    return rows
end

----------------------------------------------------------------------------------------------------
-- trainers and vendors of a profession, for one faction ("A" or "H")
-- returns trainers, vendors: lists of { npc, id, map, x, y, note }
----------------------------------------------------------------------------------------------------
local profNPCCache = {}
local function forFaction(f, side)
    return not f or f == "" or f == "AH" or f:find(side, 1, true) ~= nil
end
local function firstSpot(npc)
    local best
    for map, packed in pairs(npc[9] or {}) do
        local name = ns.ZoneName(map)
        if not best or name < best.name then
            local p = ns.DecodePoints(packed)[1]
            if p then best = { map = map, x = p[1], y = p[2], name = name } end
        end
    end
    return best
end

function ns.ProfessionNPCs(p, side)
    local key = p .. side .. tostring(here())
    if profNPCCache[key] then return unpack(profNPCCache[key]) end
    local trainers, vendors = {}, {}
    for _, t in ipairs((D.trainers or {})[p] or {}) do
        local npc = D.npcs[t[1]]
        if npc and forFaction(t[3], side) then
            local spot = firstSpot(npc)
            trainers[#trainers + 1] = { id = t[1], npc = npc, spot = spot, note = (ns.TRAINER_RANK and ns.TRAINER_RANK[t[2]] or "Trainer") }
        end
    end
    -- vendors: anyone selling this profession's reagents or recipes
    local counts = {}
    local function addVendor(id, isRecipe)
        local c = counts[id] or { r = 0, i = 0 }
        if isRecipe then c.r = c.r + 1 else c.i = c.i + 1 end
        counts[id] = c
    end
    for id, it in pairs(D.items) do
        if it[4] and ("," .. it[4] .. ","):find("," .. p .. ",", 1, true) then
            local src = D.src[id]
            for _, v in ipairs(src and src.vend or {}) do addVendor(v[1], false) end
        end
    end
    for _, ri in pairs(D.ritems or {}) do
        local r = ri[4] and D.recipes[ri[4]]
        if r and r[2] == p then
            for _, v in ipairs(ri[10] and ri[10].vend or {}) do addVendor(v[1], true) end
        end
    end
    for id, c in pairs(counts) do
        local npc = D.npcs[id]
        local pname = ns.PROF[p] and ns.PROF[p].name or "?"
        local title = npc and npc[5] or ""
        -- profession vendors: they sell its recipes, several of its reagents, or are titled for it
        local relevant = c.r > 0 or c.i >= 3 or title:find(pname, 1, true) or title:find("Supplies", 1, true)
        if npc and relevant and forFaction(npc[6], side) then
            local bits = {}
            if c.i > 0 then bits[#bits + 1] = c.i .. (c.i == 1 and " reagent" or " reagents") end
            if c.r > 0 then bits[#bits + 1] = c.r .. (c.r == 1 and " recipe" or " recipes") end
            vendors[#vendors + 1] = { id = id, npc = npc, spot = firstSpot(npc), note = table.concat(bits, ", "), n = c.i + c.r * 3 }
        end
    end
    local h = here()
    local function byZone(a, b)
        local ha, hb = a.spot and a.spot.map == h, b.spot and b.spot.map == h
        if ha ~= hb then return ha end                           -- your zone first
        local za, zb = a.spot and a.spot.name or "~", b.spot and b.spot.name or "~"
        if za ~= zb then return za < zb end
        return a.npc[1] < b.npc[1]
    end
    table.sort(trainers, byZone)
    table.sort(vendors, byZone)
    profNPCCache[key] = { trainers, vendors }
    return trainers, vendors
end

-- the dropdown: trainers and vendors with zone and coordinates; click one for a waypoint
function ns.ProfessionNPCMenu(owner, p, side)
    local trainers, vendors = ns.ProfessionNPCs(p, side)
    local info = ns.PROF[p]
    local sideName = side == "A" and "Alliance" or "Horde"
    local function label(e)
        local loc = e.spot and string.format("%s  %.1f, %.1f", e.spot.name, e.spot.x * 100, e.spot.y * 100) or "location unknown"
        return e.npc[1] .. "  |cff9a9aa2" .. (e.note ~= "" and e.note or "") .. "|r\n   |cff00cfff" .. loc .. "|r"
    end
    local function go(e)
        if e.spot then
            ns.SetWaypoint(e.spot.map, e.spot.x, e.spot.y, e.npc[1])
            ns.Print(string.format("Waypoint: %s, %s %.1f %.1f", e.npc[1], e.spot.name, e.spot.x * 100, e.spot.y * 100))
        end
    end
    if not (MenuUtil and MenuUtil.CreateContextMenu) then
        ns.Print(sideName .. " " .. (info and info.name or p) .. " trainers and vendors:")
        for _, e in ipairs(trainers) do ns.Print("  Trainer " .. label(e):gsub("\n", " ")) end
        for _, e in ipairs(vendors) do ns.Print("  Vendor " .. label(e):gsub("\n", " ")) end
        return
    end
    MenuUtil.CreateContextMenu(owner, function(_, root)
        if root.SetScrollMode then pcall(root.SetScrollMode, root, 460) end
        root:CreateTitle(sideName .. " - " .. (info and info.name or p))
        root:CreateTitle("Trainers (" .. #trainers .. ")")
        if #trainers == 0 then root:CreateTitle("|cff9a9aa2none in the data|r") end
        for _, e in ipairs(trainers) do root:CreateButton(label(e), function() go(e) end) end
        root:CreateDivider()
        root:CreateTitle("Vendors by zone (" .. #vendors .. ")")
        if #vendors == 0 then root:CreateTitle("|cff9a9aa2none in the data|r") end
        -- one submenu per zone (yours first), so long lists stay short
        local zones, order = {}, {}
        for _, e in ipairs(vendors) do
            local z = e.spot and e.spot.name or "Unknown location"
            if not zones[z] then zones[z] = {}; order[#order + 1] = z end
            table.insert(zones[z], e)
        end
        local h = here()
        for _, z in ipairs(order) do
            local list = zones[z]
            local mineZone = list[1].spot and list[1].spot.map == h
            local sub = root:CreateButton((mineZone and "|cff00cfff" .. z .. " (you're here)|r" or z) .. "  |cff9a9aa2" .. #list .. "|r")
            if sub.SetScrollMode then pcall(sub.SetScrollMode, sub, 420) end
            for _, e in ipairs(list) do sub:CreateButton(label(e), function() go(e) end) end
        end
        root:CreateDivider()
        root:CreateTitle("|cff9a9aa2Click one for a waypoint|r")
    end)
end

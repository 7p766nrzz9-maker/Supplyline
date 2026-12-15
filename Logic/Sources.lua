-- Supplyline - turns the packed data into display entries, map pins and a zone index.
local _, ns = ...
local D = ns.Data

-- every catchable fish joins the Fishing list, with its full zone table (better skill data than the reagent build)
if D.fishing then
    D.src = D.src or {}
    for id, f in pairs(D.fishing) do
        local it = D.items[id]
        if not it then
            D.items[id] = { f[1], f[2], f[3], "FI", nil, nil, nil, nil, nil, nil }
        elseif not ("," .. (it[4] or "") .. ","):find(",FI,", 1, true) then
            it[4] = (it[4] and it[4] ~= "") and (it[4] .. ",FI") or "FI"
        end
        D.src[id] = D.src[id] or {}
        D.src[id].fish = f[5]
    end
end
function ns.FishSkill(id) local f = D.fishing and D.fishing[id]; return f and f[4] end

local KIND_LABEL = { herb = "Herb", ore = "Ore", pool = "Fishing pool", object = "Object" }

local function npcZones(npc)
    local zones = {}
    if npc[9] then
        for map in pairs(npc[9]) do zones[#zones + 1] = ns.ZoneName(map) end
    end
    table.sort(zones)
    if #zones == 0 and npc[8] then zones[1] = npc[8] end
    return zones
end

-- "53-54", coloured by how tough the top of the range is for you
local function levelText(lo, hi)
    if not lo then return "" end
    local t = (hi and hi ~= lo) and (lo .. "-" .. hi) or tostring(lo)
    return ns.Color(ns.LevelHex(hi or lo), t)
end
ns.LevelText = levelText

local function factionNote(f)
    if not f or f == "" then return ns.Gray("Hostile") end
    local me = ns.PlayerFaction()
    if f == "AH" then return nil end
    if me and not f:find(me, 1, true) then
        return ns.Red(f == "A" and "Alliance only" or "Horde only")
    end
    return nil
end

-- merge spawn tables of several entities
local function mergeSpawns(into, sp)
    if not sp then return into end
    for map, packed in pairs(sp) do into[map] = (into[map] or "") .. packed end
    return into
end

-- Returns an ordered list of sections: { key, title, entries = { {text, sub, spawns, name, onMap} } }
function ns.GetSources(itemID)
    local src = D.src[itemID]
    local item = D.items[itemID]
    local sections = {}
    if not src then return sections end
    local function section(key, title) local s = { key = key, title = title, entries = {} }; sections[#sections + 1] = s; return s end

    -- gathering nodes, grouped by node name
    if src.nodes then
        local byName, order = {}, {}
        for _, n in ipairs(src.nodes) do
            local obj = D.objs[n[1]]
            if obj then
                local key = obj[1]
                local g = byName[key]
                if not g then
                    g = { name = obj[1], kind = n[2], skill = n[3], chance = n[4], spawns = {} }
                    byName[key] = g; order[#order + 1] = key
                end
                if (n[4] or 0) > (g.chance or 0) then g.chance = n[4] end
                mergeSpawns(g.spawns, obj[4])
            end
        end
        local s = section("nodes", "Gather")
        for _, key in ipairs(order) do
            local g = byName[key]
            local zones = {}
            for map in pairs(g.spawns) do zones[#zones + 1] = ns.ZoneName(map) end
            table.sort(zones)
            local req = ""
            if g.kind == "herb" then req = ns.SkillText(ns.SKILL.herb, g.skill)
            elseif g.kind == "ore" then req = ns.SkillText(ns.SKILL.ore, g.skill)
            elseif g.kind == "pool" then req = ns.Gray("Fishing pool") end
            s.entries[#s.entries + 1] = {
                text = string.format("%s  %s  %s", g.name, req, ns.Chance(g.chance)),
                sub = #zones > 0 and table.concat(zones, ", ") or ns.Gray("No map positions known"),
                spawns = g.spawns, name = g.name, kind = "nodes", sym = (g.kind == "ore" or g.kind == "herb") and g.kind or nil,
                req = (g.kind == "herb" and { ns.SKILL.herb, g.skill }) or (g.kind == "ore" and { ns.SKILL.ore, g.skill })
                    or (g.kind == "pool" and { ns.SKILL.fish, 1 }) or nil,
                chance = g.chance,
            }
        end
    end

    local function mobSection(key, title, list, skinning)
        local s = section(key, title)
        for _, m in ipairs(list) do
            local npc = D.npcs[m[1]]
            if npc then
                local bits = { npc[1], levelText(npc[2], npc[3]) }
                if npc[4] and ns.RANK[npc[4]] then bits[#bits + 1] = ns.Gold(ns.RANK[npc[4]]) end
                bits[#bits + 1] = ns.Chance(m[2])
                if skinning then bits[#bits + 1] = ns.SkillText(ns.SKILL.skin, ns.SkinSkillFor(npc[3] or npc[2])) end
                local fn = npc[6] and npc[6] ~= "" and ns.Gray("(friendly to " .. (npc[6] == "AH" and "both" or (npc[6] == "A" and "Alliance" or "Horde")) .. ")") or nil
                if fn then bits[#bits + 1] = fn end
                local zones = npcZones(npc)
                s.entries[#s.entries + 1] = {
                    text = table.concat(bits, "  "),
                    sub = #zones > 0 and table.concat(zones, ", ") or ns.Gray("Location unknown"),
                    spawns = npc[9], name = npc[1], kind = key, npc = npc, chance = m[2],
                    req = skinning and { ns.SKILL.skin, ns.SkinSkillFor(npc[3] or npc[2]) } or nil,
                }
            end
        end
    end
    if src.farm then
        local s = section("farm", "Recommended farm spots  " .. ns.Gray("(wow-professions.com)"))
        for _, f in ipairs(src.farm) do
            local names, spawns = {}, {}
            for _, id in ipairs(f[3] or {}) do
                local npc = D.npcs[id]
                if npc and not ns.IsFactionNPC(npc) then
                    names[#names + 1] = npc[1]
                    for map, packed in pairs(npc[9] or {}) do spawns[map] = (spawns[map] or "") .. packed end
                end
            end
            local sub = {}
            if #names > 0 then sub[#sub + 1] = table.concat(names, ", ") end
            if f[4] then sub[#sub + 1] = ns.Gray(f[4]) end
            s.entries[#s.entries + 1] = {
                text = ns.Gold(f[1]) .. "  " .. ns.Gray("Mobs " .. (f[2] or "?")),
                sub = #sub > 0 and table.concat(sub, "  -  ") or nil,
                spawns = next(spawns) and spawns or nil, name = f[1], kind = "mobs",
            }
        end
        if src.rate then s.entries[#s.entries + 1] = { text = ns.Gray(src.rate), kind = "note" } end
    end
    -- mobs friendly to you can't be attacked, so they're left out of drops and skinning (lists and map pins)
    local mobsOK, skinOK = ns.AttackableMobs(src.mobs), ns.AttackableMobs(src.skin)
    if #mobsOK > 0 then mobSection("mobs", "Dropped by", mobsOK) end
    if #skinOK > 0 then
        mobSection("skin", src.skinClassic and "Skinning  " .. ns.Gray("(includes Classic skinning data)") or "Skinning", skinOK, true)
    end

    if src.vend then
        local s = section("vend", "Sold by")
        for _, v in ipairs(src.vend) do
            local npc = D.npcs[v[1]]
            if npc then
                local bits = { npc[1] }
                if npc[5] then bits[#bits + 1] = ns.Gray("<" .. npc[5] .. ">") end
                local fnote = factionNote(npc[6]); if fnote then bits[#bits + 1] = fnote end
                if v[2] then bits[#bits + 1] = ns.Gold(string.format("limited: %d, restocks %s", v[2], ns.Duration(v[3]))) end
                local sub = table.concat(npcZones(npc), ", ")
                if npc[7] and D.factions[npc[7]] then
                    sub = sub .. "  " .. ns.Gray("(" .. D.factions[npc[7]] .. " reputation: 10% off from Honored)")
                end
                s.entries[#s.entries + 1] = { text = table.concat(bits, "  "), sub = sub, spawns = npc[9], name = npc[1], kind = "vend", npc = npc, limited = v[2] }
            end
        end
        if item and item[6] then s.footer = "Price: " .. ns.Money(item[6]) end
        if item and item[7] and item[7] > 1 then s.footer = (s.footer and s.footer .. "   " or "") .. "Requires level " .. item[7] end
    end

    if src.fish then
        local s = section("fish", "Fishing")
        local have = ns.PlayerSkill(ns.SKILL.fish)
        for _, f in ipairs(src.fish) do
            local need = math.max(1, f[3] or 1)
            -- skill colour: green = no getaways, yellow = catchable with some getaways, red = not yet
            local hex = "ff9a9aa2"
            if have then hex = have >= need + 95 and "ff40d040" or (have >= need and "ffffd100" or "ffff5050") end
            local subs = {}
            if f[5] then subs[#subs + 1] = ns.Color("ffffcc33", f[5] == "winter" and "Winter only" or "Summer only") end
            subs[#subs + 1] = ns.Gray("No getaways at " .. (need + 95))
            if f[4] then subs[#subs + 1] = ns.Gray((f[4]:gsub("|", ", "))) end
            s.entries[#s.entries + 1] = {
                text = ns.Color(ns.ZONE_HEX, ns.ZoneName(f[1])) .. "   " .. ns.Color(hex, "Skill " .. need),
                sub = table.concat(subs, ns.Gray("  -  ")),
                right = f[2] and ns.Chance(math.floor(f[2] * 100 + 0.5)) or ns.Gray("Pools"),
                map = f[1], name = ns.ZoneName(f[1]), kind = "fish", req = { ns.SKILL.fish, need }, chance = f[2] and f[2] * 100,
                -- fishing pools and the named fishing spots on the map; zones with neither still get a map card
                spawns = { [f[1]] = f[6] or "" }, zoneWide = true,
            }
        end
        s.footer = ns.Gray("Open-water catch rates from the Classic world database; Forever's new zones may differ.")
    end

    if src.craft then
        local s = section("craft", "Made by")
        for _, c in ipairs(src.craft) do
            -- recipe name; profession and skill on the right; the reagents are listed under it (with what you have)
            local info
            for k, v in pairs(ns.PROF) do if v.name == c[3] then info = v end end
            s.entries[#s.entries + 1] = {
                text = c[2],
                right = (info and ("|T" .. info.icon .. ":14:14:0:0:64:64:5:59:5:59|t " .. ns.Color(info.color, info.name)) or ns.Gray(c[3] or "")) ..
                    (c[4] and ("  " .. ns.Accent(c[4])) or ""),
                craft = c, kind = "craft", req = ns.LineOf(c[3]) and { ns.LineOf(c[3]), c[4] or 1 } or nil,
            }
        end
    end

    if src.cont then
        local s = section("cont", "Found in")
        for _, c in ipairs(src.cont) do
            s.entries[#s.entries + 1] = { text = ns.ItemName(c[1]), right = ns.Chance(c[2]), kind = "cont", itemID = c[1] }
        end
    end

    if src.de then
        local s = section("de", "Disenchanting")
        s.entries[#s.entries + 1] = { text = src.de, sub = ns.Gray("Any Enchanting skill can disenchant; use the item's 'Requires Level'."), kind = "de" }
    end

    -- spots saved by GatherMate2 / ForeverGather
    if ns.ExternalSummary then
        for _, ext in ipairs(ns.ExternalSummary(itemID)) do
            local s = section("ext", "Saved in " .. ext[1])
            for map, n in pairs(ext[2]) do
                s.entries[#s.entries + 1] = { text = string.format("%s  %s", ns.ZoneName(map), ns.Gray(n .. " spot" .. (n == 1 and "" or "s"))),
                    map = map, name = ns.ZoneName(map), kind = "ext" }
            end
            table.sort(s.entries, function(a, b) return a.text < b.text end)
            s.footer = ns.Gray("Shown as map pins with the gather / fishing colours.")
        end
    end

    -- what you looted yourself
    local learned = SupplylineDB and SupplylineDB.learned[itemID]
    if learned then
        local s = section("learned", "Your loot records")
        for id, n in pairs(learned.npc or {}) do
            local npc = D.npcs[id]
            s.entries[#s.entries + 1] = { text = string.format("%s  x%d", npc and npc[1] or ("NPC " .. id), n), kind = "learned", spawns = npc and npc[9] }
        end
        for id, n in pairs(learned.obj or {}) do
            local obj = D.objs[id]
            s.entries[#s.entries + 1] = { text = string.format("%s  x%d", obj and obj[1] or ("Object " .. id), n), kind = "learned", spawns = obj and obj[4] }
        end
        for map, n in pairs(learned.fish or {}) do
            s.entries[#s.entries + 1] = { text = string.format("Fished in %s  x%d", ns.ZoneName(map), n), kind = "learned", map = map }
        end
        if learned.pos then s.footer = ns.Gray("Spots where you looted it are shown on the map.") end
    end
    return sections
end

----------------------------------------------------------------------------------------------------
-- Map pins: points for an item on one map
----------------------------------------------------------------------------------------------------
local PIN_CAP = 500
function ns.ItemPins(itemID, mapID, filter, out)
    out = out or {}
    local src = D.src[itemID]
    if not src then return out end
    local function add(kind, packed, label, extra, sym)
        if not packed then return end
        for _, p in ipairs(ns.DecodePoints(packed)) do
            if #out >= PIN_CAP then return end
            out[#out + 1] = { x = p[1], y = p[2], kind = kind, sym = sym, label = label, itemID = itemID, extra = extra }
        end
    end
    if filter.nodes and src.nodes then
        for _, n in ipairs(src.nodes) do
            local obj = D.objs[n[1]]
            if obj and obj[4] and obj[4][mapID] then
                local req = n[3] and ((n[2] == "herb" and "Herbalism " or "Mining ") .. n[3]) or nil
                add("nodes", obj[4][mapID], obj[1], req, n[2])
            end
        end
    end
    local function mobs(kind, list)
        for _, m in ipairs(list) do
            local npc = D.npcs[m[1]]
            if npc and npc[9] and npc[9][mapID] then
                local extra = levelText(npc[2], npc[3]) .. "  " .. ns.Chance(m[2])
                if kind == "skin" then extra = extra .. "  Skinning " .. (ns.SkinSkillFor(npc[3] or npc[2]) or "?") end
                add(kind, npc[9][mapID], npc[1], extra)
            end
        end
    end
    if filter.mobs and src.mobs then mobs("mobs", ns.AttackableMobs(src.mobs)) end
    if filter.mobs and src.farm then
        local seen = {}
        for _, m in ipairs(src.mobs or {}) do seen[m[1]] = true end
        for _, f in ipairs(src.farm) do
            for _, id in ipairs(f[3] or {}) do
                local npc = D.npcs[id]
                if npc and not seen[id] and not ns.IsFactionNPC(npc) and npc[9] and npc[9][mapID] then
                    seen[id] = true
                    add("mobs", npc[9][mapID], npc[1], levelText(npc[2], npc[3]) .. "  recommended farm spot")
                end
            end
        end
    end
    if filter.skin and src.skin then mobs("skin", ns.AttackableMobs(src.skin)) end
    if filter.vend and src.vend then
        for _, v in ipairs(src.vend) do
            local npc = D.npcs[v[1]]
            if npc and npc[9] and npc[9][mapID] then
                add("vend", npc[9][mapID], npc[1], v[2] and ("limited stock: " .. v[2]) or (npc[5] and ("<" .. npc[5] .. ">")))
            end
        end
    end
    if filter.fish and src.pins and src.pins[mapID] then add("fish", src.pins[mapID], ns.ItemName(itemID), "fishing spot") end
    local learned = SupplylineDB and SupplylineDB.learned[itemID]
    if learned and learned.pos and learned.pos[mapID] then add("learned", learned.pos[mapID], "You looted it here") end
    if ns.ExternalPins then
        local ext = ns.ExternalPins(itemID, mapID, filter, {})
        for _, p in ipairs(ext) do
            if #out >= PIN_CAP then break end
            out[#out + 1] = p
        end
    end
    return out
end

----------------------------------------------------------------------------------------------------
-- Zone index: [mapID] = { [itemID] = { nodes=true, mobs=true, ... } }  (built once, on demand)
----------------------------------------------------------------------------------------------------
local zoneIndex
function ns.ZoneIndex()
    if zoneIndex then return zoneIndex end
    zoneIndex = {}
    local function mark(map, itemID, kind)
        local z = zoneIndex[map]; if not z then z = {}; zoneIndex[map] = z end
        local e = z[itemID]; if not e then e = {}; z[itemID] = e end
        e[kind] = true
    end
    for itemID, src in pairs(D.src) do
        for _, n in ipairs(src.nodes or {}) do
            local obj = D.objs[n[1]]
            if obj and obj[4] then for map in pairs(obj[4]) do mark(map, itemID, "nodes") end end
        end
        for _, kind in ipairs({ "mobs", "skin", "vend" }) do
            for _, m in ipairs(src[kind] or {}) do
                local npc = D.npcs[m[1]]
                -- guards and town NPCs are never a drop or skinning source (vendors are fine)
                if npc and npc[9] and (kind == "vend" or not ns.IsFactionNPC(npc)) then
                    for map in pairs(npc[9]) do mark(map, itemID, kind) end
                end
            end
        end
        for _, f in ipairs(src.fish or {}) do mark(f[1], itemID, "fish") end
    end
    return zoneIndex
end

ns.KIND_LABEL = KIND_LABEL

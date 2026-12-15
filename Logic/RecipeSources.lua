-- Supplyline - where to learn recipes: trainers, pattern/plan/formula/schematic/recipe drops (with chance),
-- vendors (limited stock, reputation), quest rewards and containers. Feeds the Recipes view, map pins and tooltips.
local _, ns = ...
local D = ns.Data

-- reputation -------------------------------------------------------------------------------------
function ns.PlayerStanding(factionID)
    if C_Reputation and C_Reputation.GetFactionDataByID then
        local ok, data = pcall(C_Reputation.GetFactionDataByID, factionID)
        if ok and type(data) == "table" and data.reaction then return data.reaction - 1 end   -- 0 Hated .. 7 Exalted
    end
    if GetFactionInfoByID then
        local ok, _, _, standingID = pcall(GetFactionInfoByID, factionID)
        if ok and standingID then return standingID - 1 end
    end
end

function ns.RepText(factionID, standing)
    if not factionID or not standing then return nil end
    local label = (D.factions[factionID] or ("Faction " .. factionID)) .. " " .. (ns.STANDING[standing] or standing)
    local have = ns.PlayerStanding(factionID)
    if have == nil then return ns.Gray(label) end
    if have >= standing then return ns.Green(label) end
    return ns.Red(label .. " (you: " .. (ns.STANDING[have] or have) .. ")")
end

-- trainers -----------------------------------------------------------------------------------------
local RANK_NAME = { [0] = "Trainer", "Apprentice", "Journeyman", "Expert", "Artisan", "Master" }
ns.TRAINER_RANK = RANK_NAME
local function rankFor(skill)
    skill = skill or 0
    if skill < 50 then return 1 elseif skill < 125 then return 2 elseif skill < 200 then return 3 end
    return 4
end

local function distanceKey(spawns)
    local pmap = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player")
    if pmap and spawns and spawns[pmap] then
        local pos = C_Map.GetPlayerMapPosition and C_Map.GetPlayerMapPosition(pmap, "player")
        if pos then
            local px, py = pos:GetXY()
            local best
            for _, p in ipairs(ns.DecodePoints(spawns[pmap])) do
                local dd = (p[1] - px) ^ 2 + (p[2] - py) ^ 2
                if not best or dd < best then best = dd end
            end
            return best or 9
        end
        return 1
    end
    return 10
end

function ns.TrainersFor(prof, skill, limit)
    local need = rankFor(skill)
    local me = ns.PlayerFaction()
    local out = {}
    for _, t in ipairs((D.trainers or {})[prof] or {}) do
        local npc = D.npcs[t[1]]
        local friendly = t[3] or ""
        if npc and (t[2] == 0 or t[2] >= need) and (not me or friendly == "" or friendly:find(me, 1, true)) then
            out[#out + 1] = { id = t[1], npc = npc, rank = t[2], dist = distanceKey(npc[9]) }
        end
    end
    table.sort(out, function(a, b) if a.dist ~= b.dist then return a.dist < b.dist end return a.npc[1] < b.npc[1] end)
    while limit and #out > limit do table.remove(out) end
    return out, need
end

-- display sections -------------------------------------------------------------------------------
local function npcZones(npc)
    local zones = {}
    for map in pairs(npc[9] or {}) do zones[#zones + 1] = ns.ZoneName(map) end
    table.sort(zones)
    if #zones == 0 and npc[8] then zones[1] = npc[8] end
    return table.concat(zones, ", ")
end

-- one zone, or the first one and how many more (for the right-hand column)
local function zoneShort(npc)
    local zones = {}
    for map in pairs(npc[9] or {}) do zones[#zones + 1] = ns.ZoneName(map) end
    table.sort(zones)
    if #zones == 0 then return npc[8] or "" end
    return zones[1] .. (#zones > 1 and ns.Gray("  +" .. (#zones - 1)) or "")
end

local function itemSections(itemID, sections)
    local ri = D.ritems[itemID]
    if not ri then return end
    local function section(key, title) local s = { key = key, title = title, entries = {} }; sections[#sections + 1] = s; return s end
    local src = ri[10] or {}
    -- the recipe item itself: one fact per line, value on the right
    local head = section("ritem", ns.ItemName(itemID))
    head.headRight = ns.ItemCount(itemID) > 0 and "you have it" or nil
    if ri[8] then head.entries[#head.entries + 1] = { text = ns.Gray("Costs"), right = ns.Money(ri[8]), itemID = itemID, kind = "ritem" } end
    if ri[6] then head.entries[#head.entries + 1] = { text = ns.Gray("Reputation"), right = ns.RepText(ri[6], ri[7]), itemID = itemID, kind = "ritem" } end
    if ri[5] and ri[5] > 1 then head.entries[#head.entries + 1] = { text = ns.Gray("Requires level"), right = ns.Color(ns.LevelHex(ri[5]), ri[5]), itemID = itemID, kind = "ritem" } end
    if #head.entries == 0 then head.entries[1] = { text = ns.ItemColored(itemID), itemID = itemID, kind = "ritem" } end
    if ri[9] then
        head.entries[2] = { text = ns.Gold("World drop") .. ns.Gray(" - can drop from many mobs of the right level; the best known rates are listed."), kind = "note" }
    end
    local dropMobs = ns.AttackableMobs(src.mobs)
    if #dropMobs > 0 then
        local s = section("mobs", "Drops from")
        for _, m in ipairs(dropMobs) do
            local npc = D.npcs[m[1]]
            if npc then
                local t = { npc[1], ns.LevelText(npc[2], npc[3]) }
                if npc[4] and ns.RANK[npc[4]] then t[#t + 1] = ns.Gold(ns.RANK[npc[4]]) end
                t[#t + 1] = ns.Chance(m[2])
                s.entries[#s.entries + 1] = { text = table.concat(t, "  "), sub = npcZones(npc), spawns = npc[9], name = npc[1], kind = "mobs", npc = npc, chance = m[2] }
            end
        end
    end
    if src.favor then
        local f = src.favor
        local s = section("favor", "Merchant's Favor (trade reputation)")
        local me = ns.PlayerFaction()
        local fac = (me == "A" or (not me and f[3] == "A")) and ns.TRADE_REP.A or ns.TRADE_REP.H
        local t = { ns.Gold(f[1] .. " Merchant's Favor") }
        if f[2] then t[#t + 1] = ns.RepText(fac.id, f[2]) or (fac.name .. " " .. ns.STANDING[f[2]])
        else t[#t + 1] = ns.Gray("No reputation needed") end
        s.entries[1] = { text = table.concat(t, "   "), kind = "note" }
        s.entries[2] = { text = ns.Gray("Earn Favor and " .. fac.name .. " reputation with Craftsman's Writs and Shipping Labels at the trade camps (" .. fac.camp .. "). Turn in to " .. fac.turnin .. "."), kind = "note" }
    end
    if src.vend then
        local s = section("vend", "Sold by")
        for _, v in ipairs(src.vend) do
            local npc = D.npcs[v[1]]
            if npc then
                -- name on the left, zone on the right; title, faction and stock notes underneath
                local notes = {}
                if npc[5] then notes[#notes + 1] = ns.Gray(npc[5]) end
                local me = ns.PlayerFaction()
                if npc[6] and npc[6] ~= "AH" and me and not npc[6]:find(me, 1, true) then
                    notes[#notes + 1] = ns.Red(npc[6] == "A" and "Alliance only" or "Horde only")
                end
                if v[2] then notes[#notes + 1] = ns.Gold(string.format("Limited stock: %d, restocks %s", v[2], ns.Duration(v[3]))) end
                s.entries[#s.entries + 1] = { text = npc[1], right = ns.Color(ns.ZONE_HEX, zoneShort(npc)), sub = #notes > 0 and table.concat(notes, ns.Gray("  -  ")) or nil,
                    spawns = npc[9], name = npc[1], kind = "vend", npc = npc, rep = ri[6] and { ri[6], ri[7] } or nil }
            end
        end
    end
    if src.quests then
        local s = section("quest", "Quest reward")
        for _, q in ipairs(src.quests) do
            local giver = q[4] and q[4][1] and D.npcs[q[4][1]]
            local title = (q[2] or ("Quest " .. q[1])):gsub("%s*%(%d+%)%a*$", "")
            s.entries[#s.entries + 1] = {
                text = title, right = q[3] and (ns.Gray("level ") .. ns.Color(ns.LevelHex(q[3]), q[3])) or nil,
                sub = giver and (ns.Gray("From ") .. giver[1] .. ns.Gray("  -  ") .. ns.Color(ns.ZONE_HEX, npcZones(giver))) or nil,
                spawns = giver and giver[9], name = giver and giver[1] or title, kind = "quest", npc = giver, qlevel = q[3],
            }
        end
    end
    if src.cont then
        local s = section("cont", "Found in")
        for _, c in ipairs(src.cont) do
            s.entries[#s.entries + 1] = { text = ns.ItemName(c[1]), right = ns.Chance(c[2]), itemID = c[1], kind = "cont" }
        end
    end
end

-- sections for "How to learn" a recipe
function ns.GetRecipeSources(spellID)
    local r = D.recipes[spellID]
    local rs = D.rsrc and D.rsrc[spellID]
    local sections = {}
    if not r then return sections end
    if rs and rs[2] then
        sections[#sections + 1] = { key = "auto", title = "Learned automatically", entries = { { text = ns.Gray("Comes with the profession or a skill rank.") } } }
    end
    if rs and rs[1] then
        local list, need = ns.TrainersFor(r[2], r[3], 6)
        local s = { key = "train", title = "Trainer", headRight = ns.Money(rs[1]) .. ns.Gray("  -  " .. RANK_NAME[need] .. " or higher"), entries = {} }
        for _, t in ipairs(list) do
            s.entries[#s.entries + 1] = { text = t.npc[1], right = ns.Color(ns.ZONE_HEX, zoneShort(t.npc)),
                sub = ns.Gray(t.npc[5] or RANK_NAME[t.rank]), spawns = t.npc[9], name = t.npc[1], kind = "train", npc = t.npc }
        end
        if #s.entries == 0 then s.entries[1] = { text = ns.Gray("Any " .. (ns.PROF[r[2]] and ns.PROF[r[2]].name or r[2]) .. " trainer of the right rank.") } end
        sections[#sections + 1] = s
    end
    for _, item in ipairs(rs and rs[3] or {}) do itemSections(item, sections) end
    if #sections == 0 then
        sections[1] = { key = "unknown", title = "How to learn", entries = { { text = ns.Gray("No known source yet (new in Forever or not in the public data).") } } }
    end
    return sections
end

-- map pins for a recipe item (drops, vendors, quest givers)
function ns.RecipeItemPins(itemID, mapID, filter, out)
    local ri = D.ritems[itemID]
    if not ri then return out end
    local src = ri[10] or {}
    local function add(kind, npcID, label, extra)
        local npc = D.npcs[npcID]
        if not (npc and npc[9] and npc[9][mapID]) then return end
        for _, p in ipairs(ns.DecodePoints(npc[9][mapID])) do
            out[#out + 1] = { x = p[1], y = p[2], kind = kind, label = npc[1], itemID = itemID, extra = extra }
        end
    end
    if filter.mobs then
        for _, m in ipairs(ns.AttackableMobs(src.mobs)) do
            local npc = D.npcs[m[1]]
            add("mobs", m[1], nil, npc and (ns.LevelText(npc[2], npc[3]) .. "  " .. ns.Chance(m[2])))
        end
    end
    if filter.vend then
        for _, v in ipairs(src.vend or {}) do add("vend", v[1], nil, v[2] and ("limited stock: " .. v[2]) or "sells the recipe") end
        for _, q in ipairs(src.quests or {}) do
            for _, g in ipairs(q[4] or {}) do add("vend", g, nil, "quest: " .. tostring(q[2] or q[1])) end
        end
    end
    return out
end

-- trainers on the map for a recipe that is trainer-taught
function ns.TrainerPins(spellID, mapID, out)
    local r = D.recipes[spellID]
    local rs = D.rsrc and D.rsrc[spellID]
    if not (r and rs and rs[1]) then return out end
    local list = ns.TrainersFor(r[2], r[3])
    for _, t in ipairs(list) do
        local packed = t.npc[9] and t.npc[9][mapID]
        if packed then
            for _, p in ipairs(ns.DecodePoints(packed)) do
                out[#out + 1] = { x = p[1], y = p[2], kind = "vend", label = t.npc[1], itemID = r[4] or 0, extra = "trains " .. r[1] }
            end
        end
    end
    return out
end

-- ---------------------------------------------------------------------------------------------
-- Real skill requirements, read from your own game client.
-- Our recipe table comes from an extracted database that can lag behind WoW Forever's patches
-- (a pattern listed at Tailoring 300 that the game now teaches at 260). The game itself is the
-- truth, so we read it: the "Requires Tailoring (260)" line on every pattern, plan and formula,
-- and the skill each trainer asks for. Corrections are saved and applied on every login.
-- ---------------------------------------------------------------------------------------------
local SkillFix = {}
ns.SkillFix = SkillFix
local orig = {}          -- spell -> the value our data shipped with, for /sl skills

local function reqPattern()
    local fmt = ITEM_MIN_SKILL or "Requires %s (%d)"
    fmt = fmt:gsub("([%(%)%.%-%+%[%]%^%$%?%*])", "%%%1")
    fmt = fmt:gsub("%%s", "(.+)"):gsub("%%d", "(%%d+)")
    return "^" .. fmt .. "$"
end
local REQ

local function fixDB()
    SupplylineDB.skillFix = SupplylineDB.skillFix or {}
    return SupplylineDB.skillFix
end

-- set a recipe's learn skill to what the game says; true when it changed something
function SkillFix.Set(spell, n, from)
    local r = D.recipes[spell]
    n = tonumber(n)
    if not (r and n and n > 0 and n <= 450) then return false end
    if orig[spell] == nil then orig[spell] = r[3] or false end
    fixDB()[spell] = n
    if r[3] == n then return false end
    r[3] = n
    if ns.ListChanged then ns.ListChanged() end
    return true
end

function SkillFix.Apply()
    for spell, n in pairs(fixDB()) do
        local r = D.recipes[spell]
        if r and tonumber(n) then
            if orig[spell] == nil then orig[spell] = r[3] or false end
            r[3] = n
        end
    end
end

-- the last "Requires <profession> (N)" line on a recipe item's tooltip is the recipe's own requirement
-- (the item it makes is shown above it and can carry its own lines)
function SkillFix.FromLines(itemID, getLine, count)
    local ri = D.ritems and D.ritems[itemID]
    if not (ri and ri[4] and D.recipes[ri[4]]) then return nil end
    REQ = REQ or reqPattern()
    local found
    for i = 1, count do
        local t = getLine(i)
        if type(t) == "string" then
            local _, n = t:match(REQ)
            if n then found = tonumber(n) end
        end
    end
    if found then SkillFix.Set(ri[4], found, "tooltip") end
    return found
end

function SkillFix.FromTooltipData(itemID, data)
    if not (data and data.lines) then return nil end
    return SkillFix.FromLines(itemID, function(i) local l = data.lines[i]; return l and l.leftText end, #data.lines)
end

-- background check of every recipe item, a few at a time, once per game build
local queue, running, checked
local function step()
    if not queue then return end
    local budget = 12
    while budget > 0 and #queue > 0 do
        local id = table.remove(queue)
        local cached = not (C_Item and C_Item.IsItemDataCachedByID) or C_Item.IsItemDataCachedByID(id)
        if cached then
            local ok, data = pcall(C_TooltipInfo.GetItemByID, id)
            if ok and data then SkillFix.FromTooltipData(id, data); checked = checked + 1 end
        else
            if C_Item and C_Item.RequestLoadItemDataByID then C_Item.RequestLoadItemDataByID(id) end
            queue.retry[#queue.retry + 1] = id
        end
        budget = budget - 1
    end
    if #queue == 0 and #queue.retry > 0 and queue.pass < 4 then
        queue.pass = queue.pass + 1
        local again = queue.retry; again.retry, again.pass = {}, queue.pass
        queue = again
    end
    if #queue > 0 then C_Timer.After(0.2, step) else
        running = false
        SupplylineDB.skillFixBuild = SkillFix.Build()
        queue = nil
    end
end

function SkillFix.Build()
    if not GetBuildInfo then return "?" end
    local v, b = GetBuildInfo()
    return tostring(v) .. "." .. tostring(b)
end

function SkillFix.Scan(force)
    if running or not (C_TooltipInfo and C_TooltipInfo.GetItemByID) then return false end
    if not force and SupplylineDB.skillFixBuild == SkillFix.Build() then return false end
    queue = { retry = {}, pass = 1 }
    for id, ri in pairs(D.ritems or {}) do if ri[4] and D.recipes[ri[4]] then queue[#queue + 1] = id end end
    running, checked = true, 0
    step()
    return true
end

-- trainers: the skill each recipe asks for, straight from the trainer window
local byName
local function recipesNamed(name)
    if not byName then
        byName = {}
        for s, r in pairs(D.recipes) do
            local k = r[1]; byName[k] = byName[k] or {}; table.insert(byName[k], s)
        end
    end
    return byName[name]
end
function SkillFix.ReadTrainer()
    if not (GetNumTrainerServices and GetTrainerServiceInfo and GetTrainerServiceSkillReq) then return end
    local profByName = {}
    for abbr, info in pairs(ns.PROF) do if info.name then profByName[info.name] = abbr end end
    for i = 1, GetNumTrainerServices() or 0 do
        local name = GetTrainerServiceInfo(i)
        local skillName, rank = GetTrainerServiceSkillReq(i)
        local list = name and recipesNamed(name)
        if list and tonumber(rank) and tonumber(rank) > 0 then
            local abbr = skillName and profByName[skillName]
            for _, s in ipairs(list) do
                if not abbr or D.recipes[s][2] == abbr then SkillFix.Set(s, rank, "trainer") end
            end
        end
    end
end

-- what changed, for /sl skills
function SkillFix.Report()
    local rows = {}
    for spell, was in pairs(orig) do
        local r = D.recipes[spell]
        if r and was and r[3] ~= was then rows[#rows + 1] = { r, was } end
    end
    table.sort(rows, function(a, b) return a[1][1] < b[1][1] end)
    return rows, running, checked
end

local ev = CreateFrame("Frame")
ev:RegisterEvent("TRAINER_SHOW")
ev:RegisterEvent("TRAINER_UPDATE")
ev:SetScript("OnEvent", function() SkillFix.ReadTrainer() end)

ns.On("DB_READY", function() SkillFix.Apply() end)
ns.On("LOGIN", function() C_Timer.After(15, function() SkillFix.Scan(false) end) end)

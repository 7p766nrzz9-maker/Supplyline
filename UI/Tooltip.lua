-- Supplyline - item tooltip lines: which professions use it, where it comes from, shopping list progress.
local _, ns = ...
local D = ns.Data

local function isSecret(v)
    return issecretvalue and issecretvalue(v)
end

local SOURCE_WORD = { nodes = "Gather", mobs = "Drops", skin = "Skinning", vend = "Vendor", fish = "Fishing", craft = "Crafted", cont = "Containers", de = "Disenchant" }

local function summary(src)
    local parts = {}
    for _, k in ipairs({ "nodes", "skin", "mobs", "vend", "fish", "craft", "de", "cont" }) do
        if src[k] then parts[#parts + 1] = SOURCE_WORD[k] end
    end
    return table.concat(parts, ", ")
end

local function bestLine(src)
    if src.nodes and src.nodes[1] then
        local n = src.nodes[1]
        local obj = D.objs[n[1]]
        if obj then
            local skill = n[3] and (n[2] == "herb" and ns.SkillText(ns.SKILL.herb, n[3]) or (n[2] == "ore" and ns.SkillText(ns.SKILL.ore, n[3]))) or ""
            return obj[1] .. "  " .. (skill or "")
        end
    end
    if src.vend and src.vend[1] then
        local npc = D.npcs[src.vend[1][1]]
        if npc then return "Vendor: " .. npc[1] .. (npc[8] and (" (" .. npc[8] .. ")") or "") end
    end
    local firstMob = ns.FarmableMobs(src.mobs)[1]
    if firstMob then
        local m = firstMob; local npc = D.npcs[m[1]]
        if npc then return npc[1] .. " " .. ns.LevelText(npc[2], npc[3]) .. "  " .. ns.Chance(m[2]) .. (npc[8] and ("  (" .. npc[8] .. ")") or "") end
    end
    if src.fish and src.fish[1] then return "Fishing: " .. ns.ZoneName(src.fish[1][1]) end
    if src.craft and src.craft[1] then return "Made by " .. src.craft[1][2] end
    if src.de then return "Disenchant: " .. src.de end
end

local function onItemTooltip(tooltip, data)
    if not SupplylineDB or (tooltip ~= GameTooltip and tooltip ~= ItemRefTooltip) then return end
    if not data or isSecret(data) then return end
    local id = data.id
    if not id or isSecret(id) then return end
    local item = D.items[id]
    if not item then
        local ri = D.ritems and D.ritems[id]
        if not ri then return end
        if ns.SkillFix then ns.SkillFix.FromTooltipData(id, data) end   -- the game's own "Requires X (N)" wins
        local r = D.recipes[ri[4]]
        tooltip:AddLine(" ")
        if r then
            local info = ns.PROF[r[2]]
            tooltip:AddDoubleLine(ns.Accent("Supplyline"), ns.Color(info and info.color or "ffffffff", (info and info.name or r[2]) .. " " .. (r[3] or "")))
            tooltip:AddDoubleLine("Teaches", r[1], 0.6, 0.6, 0.65, 1, 1, 1)
        end
        local rt = ri[6] and ns.RepText(ri[6], ri[7]); if rt then tooltip:AddDoubleLine("Needs", rt, 0.6, 0.6, 0.65, 1, 1, 1) end
        local src = ri[10] or {}
        if src.vend and src.vend[1] then
            local npc = D.npcs[src.vend[1][1]]
            if npc then tooltip:AddDoubleLine("Sold by", npc[1] .. (npc[8] and ns.Gray("  " .. npc[8]) or "") .. (src.vend[1][2] and ns.Gold("  limited") or ""), 0.6, 0.6, 0.65, 1, 1, 1) end
        end
        local best = ns.FarmableMobs(src.mobs)[1]
        if best then
            local m = best; local npc = D.npcs[m[1]]
            if npc then
                tooltip:AddDoubleLine(ri[9] and "World drop, best" or "Drops from", npc[1] .. "  " .. ns.LevelText(npc[2], npc[3]) .. "  " .. ns.Chance(m[2]), 0.6, 0.6, 0.65, 1, 1, 1)
                if npc[8] then tooltip:AddDoubleLine(" ", ns.Gray(npc[8])) end
            end
        end
        if src.quests and src.quests[1] then
            tooltip:AddDoubleLine("Quest reward", (tostring(src.quests[1][2] or src.quests[1][1]):gsub("%s*%(%d+%)%a*$", "")), 0.6, 0.6, 0.65, 1, 1, 1)
        end
        return
    end
    tooltip:AddLine(" ")
    tooltip:AddDoubleLine(ns.Accent("Supplyline"), ns.ProfTags and ns.ProfTags(item[4]) or item[4])
    local src = D.src[id]
    if src then
        tooltip:AddLine(summary(src), 0.85, 0.85, 0.85)
        local best = bestLine(src)
        if best then tooltip:AddDoubleLine("Best source", best, 0.6, 0.6, 0.65, 1, 1, 1) end
        if ns.Route and ns.Route.HasNodes(id) then
            local price, from = ns.Prices.Get(id)
            if price then
                local age = from == "your scan" and ns.Prices.AgeText(id)
                tooltip:AddDoubleLine("Worth", ns.Prices.Money(price) .. ns.Gray(" each  (" .. from .. (age and (", " .. age) or "") .. ")"), 0.6, 0.6, 0.65, 1, 1, 1)
            end
            tooltip:AddLine("Ctrl+Alt-click: start a farming route", 0.5, 0.8, 1)
        end
    end
    local need = SupplylineDB.list[id]
    if need then
        local have = ns.ItemCount(id)
        tooltip:AddDoubleLine("Shopping list", string.format("%d / %d", math.min(have, need), need), 0.6, 0.6, 0.65, have >= need and 0.25 or 1, have >= need and 1 or 0.82, 0.25)
    end
end

ns.On("LOGIN", function()
    if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum and Enum.TooltipDataType then
        TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, function(tooltip, data)
            local ok, err = pcall(onItemTooltip, tooltip, data)
            if not ok and ns.debug then geterrorhandler()(err) end
        end)
    end
end)

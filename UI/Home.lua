-- Supplyline - the Home page and the Crafting planner page (they replace the map and details while open).
local _, ns = ...
local D = ns.Data
local T = ns.T

local page
local BANNER = "Interface\\AddOns\\Supplyline\\Media\\Brand\\HomeBanner"

----------------------------------------------------------------------------------------------------
-- small building blocks: cards with lines and buttons, pooled and laid out in one or two columns
----------------------------------------------------------------------------------------------------
local function Text(parent, big)
    local fs = parent:CreateFontString(nil, "OVERLAY")
    fs:SetFontObject(big and ns.fontBig or ns.font)
    fs:SetJustifyH("LEFT"); fs:SetWordWrap(true)
    return fs
end

local function newLine(card)
    local l = CreateFrame("Button", nil, card)
    l:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    l.iconBg = l:CreateTexture(nil, "BACKGROUND"); l.iconBg:SetSize(18, 18); l.iconBg:SetPoint("TOPLEFT", -1, 0)
    l.iconBg:SetColorTexture(0, 0, 0, 0.85)
    l.icon = l:CreateTexture(nil, "ARTWORK"); l.icon:SetSize(16, 16); l.icon:SetPoint("TOPLEFT", 0, -1)
    l.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    l.text = Text(l); l.right = Text(l); l.right:SetJustifyH("RIGHT"); l.right:SetWordWrap(false)
    l.right:SetPoint("TOPRIGHT", 0, -2)
    local hl = l:CreateTexture(nil, "HIGHLIGHT"); hl:SetAllPoints(); hl:SetColorTexture(T.accent[1], T.accent[2], T.accent[3], 0.10)
    l.track = l:CreateTexture(nil, "BACKGROUND"); l.track:SetHeight(2)
    l.track:SetPoint("BOTTOMLEFT", 0, 0); l.track:SetPoint("BOTTOMRIGHT", 0, 0)
    l.track:SetColorTexture(1, 1, 1, 0.08); l.track:Hide()
    l.fill = l:CreateTexture(nil, "ARTWORK"); l.fill:SetHeight(2)
    l.fill:SetPoint("TOPLEFT", l.track, "TOPLEFT")
    l.fill:SetColorTexture(T.accent[1], T.accent[2], T.accent[3], 0.85); l.fill:Hide()
    l:SetScript("OnClick", function(self, button) if self.onClick then self.onClick(button) end end)
    l:SetScript("OnEnter", function(self)
        if not self.tip then return end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        self.tip(GameTooltip)
        GameTooltip:Show()
    end)
    l:SetScript("OnLeave", function() GameTooltip:Hide() end)
    return l
end

local function newCard()
    local c = CreateFrame("Frame", nil, page.content, "BackdropTemplate")
    ns.SkinFrame(c, T.panel, T.border)
    c.headBg = c:CreateTexture(nil, "BACKGROUND", nil, 1)
    c.headBg:SetPoint("TOPLEFT", 1, -1); c.headBg:SetPoint("TOPRIGHT", -1, -1); c.headBg:SetHeight(32)
    c.headBg:SetColorTexture(0.11, 0.12, 0.145, 0.85)
    c.accentBar = c:CreateTexture(nil, "ARTWORK", nil, 1)
    c.accentBar:SetPoint("TOPLEFT", 1, -1); c.accentBar:SetPoint("BOTTOMLEFT", 1, 1); c.accentBar:SetWidth(2)
    c.accentBar:SetColorTexture(T.accent[1], T.accent[2], T.accent[3], 0.85)
    c.title = Text(c, true); c.title:SetPoint("TOPLEFT", 12, -9); c.title:SetWordWrap(false)
    c.badgeFrame = CreateFrame("Frame", nil, c); c.badgeFrame:SetSize(56, 15); c.badgeFrame:SetPoint("TOPRIGHT", -10, -9)
    c.badge = ns.Pill(c, "fill", "ARTWORK", 1); c.badge:Follow(c.badgeFrame, 0, 0)
    c.badge:SetColor(0.06, 0.22, 0.28, 0.95)
    c.badgeText = c:CreateFontString(nil, "OVERLAY"); c.badgeText:SetFontObject(ns.fontMicro or ns.font)
    c.badgeText:SetPoint("CENTER", c.badgeFrame, "CENTER", 0, 0); c.badgeText:SetTextColor(T.accent[1], T.accent[2], T.accent[3])
    c.badgeFrame:Hide(); c.badge:Hide(); c.badgeText:Hide()
    c.sub = Text(c); c.sub:SetPoint("TOPLEFT", c.title, "BOTTOMLEFT", 0, -4)
    c.spark = ns.Sparkline(c, 84, 18)
    c.spark:SetPoint("TOPRIGHT", -10, -34)
    c.lines, c.buttons = {}, {}
    for i = 1, 3 do
        local b = ns.FlatButton(c, "", 100, 22, function(self) if self.fn then self.fn() end end, i == 1)
        if i == 1 then b:SetPoint("BOTTOMLEFT", 12, 10) else b:SetPoint("LEFT", c.buttons[i - 1], "RIGHT", 6, 0) end
        c.buttons[i] = b
    end
    return c
end

-- spec = { title, sub, lines = { {icon, text, right, onClick, tip, indent} }, buttons = { {label, fn, width} } }
local function fillCard(c, spec, width)
    c:SetWidth(width)
    c.title:SetText(spec.title or "")
    c.sub:SetText(spec.sub or "")
    local ac = spec.accent or T.accent
    c.accentBar:SetColorTexture(ac[1], ac[2], ac[3], spec.accent and 0.95 or 0.55)
    if spec.badge and spec.badge ~= "" then
        c.badgeText:SetText(spec.badge)
        c.badgeFrame:SetWidth(math.max(36, (c.badgeText:GetStringWidth() or 24) + 12))
        c.badge:SetColor(ac[1] * 0.22, ac[2] * 0.22, ac[3] * 0.22, 0.95)
        c.badgeText:SetTextColor(ac[1], ac[2], ac[3])
        c.badgeFrame:Show(); c.badge:Show(); c.badgeText:Show()
    else
        c.badgeFrame:Hide(); c.badge:Hide(); c.badgeText:Hide()
    end
    local headH = 12 + (c.title:GetStringHeight() or 14) + 6
    c.headBg:SetHeight(headH)
    if c.spark then c.spark:SetValues(spec.spark, ac) end
    local y = 9 + (c.title:GetStringHeight() or 0) + ((spec.sub and spec.sub ~= "") and (5 + (c.sub:GetStringHeight() or 0)) or 0) + 10
    for i, ls in ipairs(spec.lines or {}) do
        local l = c.lines[i] or newLine(c)
        c.lines[i] = l
        local indent = ls.indent or 0
        l:ClearAllPoints()
        l:SetPoint("TOPLEFT", 12 + indent, -y)
        l:SetWidth(width - 24 - indent)
        l.icon:SetShown(ls.icon ~= nil); if l.iconBg then l.iconBg:SetShown(ls.icon ~= nil) end
        if ls.icon then l.icon:SetTexture(ls.icon) end
        l.right:SetText(ls.right or "")
        local rw = (ls.right and ls.right ~= "") and ((l.right:GetStringWidth() or 0) + 8) or 0
        l.text:ClearAllPoints()
        l.text:SetPoint("TOPLEFT", ls.icon and 22 or 0, -2)
        l.text:SetWidth(width - 24 - indent - (ls.icon and 22 or 0) - rw)
        l.text:SetText(ls.text or "")
        local h = math.max(18, (l.text:GetStringHeight() or 0) + (ls.pct and 7 or 4))
        if ls.pct then
            l.track:ClearAllPoints()
            l.track:SetPoint("BOTTOMLEFT", ls.icon and 22 or 0, 1)
            l.track:SetPoint("BOTTOMRIGHT", 0, 1)
            local pw = math.max(20, (width - 24 - indent) - (ls.icon and 22 or 0))
            ns.EaseWidth(l.fill, pw * math.min(1, ls.pct), ls.text)
            l.fill:SetColorTexture(ls.pct >= 1 and 0.25 or T.accent[1], ls.pct >= 1 and 0.95 or T.accent[2], ls.pct >= 1 and 0.45 or T.accent[3], 0.9)
            l.track:Show(); l.fill:Show()
        else
            l.track:Hide(); l.fill:Hide()
        end
        l:SetHeight(h)
        l.onClick, l.tip = ls.onClick, ls.tip
        l:Show()
        y = y + h + 2
    end
    for i = #(spec.lines or {}) + 1, #c.lines do c.lines[i]:Hide() end
    local anyBtn = false
    for i, b in ipairs(c.buttons) do
        local bs = spec.buttons and spec.buttons[i]
        if bs then b:SetText(bs[1]); b.fn = bs[2]; b:SetWidth(bs[3] or 110); b:Show(); anyBtn = true else b:Hide() end
    end
    c:SetHeight(y + (anyBtn and 36 or 6))
    return c:GetHeight()
end

----------------------------------------------------------------------------------------------------
-- page frame
----------------------------------------------------------------------------------------------------
local function clear()
    page.cardN = 0
    for _, c in ipairs(page.cards) do c:Hide() end
    page.banner:Hide()
end

local function layout(specs, withBanner)
    local W = page.scroll:GetWidth()
    if not W or W < 100 then W = page:GetWidth() - 14 end
    if not W or W < 100 then W = 980 end
    local twoCols = W >= 760
    local colW = twoCols and math.floor((W - 12) / 2) or W
    local top = 0
    if withBanner then
        local bh = math.floor(math.max(108, math.min(144, W * 0.17)))  -- compact hero banner so cards sit above the fold
        page.banner:SetSize(W, bh)
        if page.banner.Place then page.banner:Place(bh) end
        -- crop the 2:1 (1024x512) art to the banner shape, centred
        local frac = math.min(1, (bh / W) * 2)
        page.banner.art:SetTexCoord(0, 1, 0.5 - frac / 2, 0.5 + frac / 2)
        page.banner:Show()
        top = bh + 12
    end
    local colY = { top, top }
    for i, spec in ipairs(specs) do
        local c = page.cards[i] or newCard()
        page.cards[i] = c
        local col = twoCols and (spec.col or 1) or 1
        c:ClearAllPoints()
        c:SetPoint("TOPLEFT", page.content, "TOPLEFT", (col - 1) * (colW + 12), -colY[col])
        local h = fillCard(c, spec, colW)
        c:Show()
        colY[col] = colY[col] + h + 12
    end
    for i = #specs + 1, #page.cards do page.cards[i]:Hide() end
    local total = math.max(colY[1], colY[2])
    page.content:SetSize(W, total)
    local maxv = math.max(0, total - (page.scroll:GetHeight() or 0))
    page.bar:SetMinMaxValues(0, maxv); page.bar:SetShown(maxv > 0)
    local keep = (page.keepScroll and math.min(page.keepScroll, maxv)) or 0
    page.keepScroll = nil
    page.bar:SetValue(keep); page.scroll:SetVerticalScroll(keep)
end

----------------------------------------------------------------------------------------------------
-- Home
----------------------------------------------------------------------------------------------------
local VERB = { ore = "Mine", herb = "Pick", pool = "Fish" }
local GATHER_KEY = { ore = "MI", herb = "HE", pool = "FI" }

-- readable names for the ways an item can be found
local KIND_WORD = { vend = "Vendor", nodes = "Gather", mobs = "Drops", skin = "Skinning", fish = "Fishing", learned = "Your loot", ext = "Saved spots" }

local function here() return C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player") end

-- best gathering route right where you stand, for a gathering profession you have
local function suggestionHere(map)
    if not map then return nil end
    local idx = ns.ZoneIndex()[map]
    if not idx then return nil end
    local best
    for id in pairs(idx) do
        local src = D.src[id]
        if src and src.nodes and ns.Route.CanFarm(id, map) then
            for _, n in ipairs(src.nodes) do
                local line = n[2] == "herb" and ns.SKILL.herb or n[2] == "ore" and ns.SKILL.ore
                local have = line and ns.PlayerSkill(line)
                if have and have >= (n[3] or 1) then
                    local obj = D.objs[n[1]]
                    local cnt = obj and obj[4] and obj[4][map] and #obj[4][map] / 6 or 0
                    -- prefer nodes that still give skill-ups, then the most nodes
                    local band = ns.Route.SkillBand(n[2], n[3]) or 1
                    local score = cnt * (band >= 3 and 3 or band == 2 and 1.5 or 1)
                    if cnt >= 5 and (not best or score > best.score) then best = { id = id, obj = obj, kind = n[2], n = cnt, score = score } end
                end
            end
        end
    end
    return best
end

local homeSpecs
function ns._homeSpecs() return homeSpecs() end
homeSpecs = function()
    local specs = {}
    local map = here()
    local zoneName = map and ns.ZoneName(map) or "this zone"
    local mine = ns.PlayerProfs()

    -- 1. right now
    local R = ns.Route
    local A = R and R.active
    if A then
        local S = R.session
        local v = S and R.SessionValue(S) or 0
        local gph = (S and S.secs >= 60 and v > 0) and (ns.Money(v * 3600 / S.secs) .. ns.Gray(" an hour")) or ns.Gray("Gold per hour after a minute")
        local nowLines = { { icon = ns.ItemIcon(A.item), text = gph .. (S and ns.Gray(string.format("   %d:%02d this run", S.secs / 60, S.secs % 60)) or "") } }
        -- Contested Zone Memory: a busy zone gets a hint and a quiet backup (never stops the route)
        local _, _, traffic = ns.ZoneTraffic and ns.ZoneTraffic(A.map)
        if traffic == "high" then
            nowLines[#nowLines + 1] = { text = ns.Color("ffffb020", ns.ZoneName(A.map) .. " · High traffic"), right = ns.Gray("many spots empty lately") }
            local alt = R.QuietBackup and R.QuietBackup(A.item, A.map)
            if alt then
                nowLines[#nowLines + 1] = { text = ns.Color("ff2ecc71", ns.ZoneName(alt) .. " · Quiet backup"), right = ns.Accent("Switch"),
                    onClick = function() R.Start(A.item, alt); page:Render("home") end,
                    tip = function(tt) tt:AddLine(ns.ZoneName(alt)); tt:AddLine("Click: move this route here", 1, 1, 1) end }
            end
        end
        specs[#specs + 1] = { col = 1, title = "Right now", badge = "Live", accent = { 0.25, 0.95, 0.55 }, spark = S and S.gphHist, sub = ns.Accent("Farming ") .. ns.ItemName(A.item) .. ns.Gray(" in ") .. ns.ZoneName(A.map),
            lines = nowLines,
            buttons = { { "Route window", function() R.ShowHUD(true) end, 110 }, { "Stop route", function() R.Stop(); page:Render("home") end, 96 } } }
    else
        -- your last route (one click to pick it up again) and a good farm where you're standing
        local lines, buttons = {}, {}
        local last = SupplylineDB.route and SupplylineDB.route.last
        if last and last[1] and last[2] and ns.Data.items[last[1]] then
            local h = SupplylineDB.routeHistory and SupplylineDB.routeHistory[last[1] .. ":" .. last[2]]
            lines[#lines + 1] = { icon = ns.ItemIcon(last[1]), text = ns.Gray("Last route  ") .. ns.ItemColored(last[1]) .. ns.Gray("  in  ") .. ns.Color(ns.ZONE_HEX, ns.ZoneName(last[2])),
                right = (h and h.secs and h.secs >= 600 and h.value > 0) and (ns.Money(h.value * 3600 / h.secs) .. ns.Gray(" an hour")) or nil,
                onClick = function() ns.ShowItem(last[1]) end }
            buttons[#buttons + 1] = { "Resume route", function() R.Start(last[1], last[2]); page:Render("home") end, 110 }
        end
        local sug = suggestionHere(map)
        if sug then
            lines[#lines + 1] = { icon = ns.ItemIcon(sug.id), text = ns.Gray("Nearby  ") .. string.format("%s %s in %s", VERB[sug.kind] or "Gather", sug.obj and sug.obj[1] or ns.ItemName(sug.id), zoneName),
                right = ns.Gray(math.floor(sug.n) .. " nodes"), onClick = function() ns.ShowItem(sug.id) end }
            buttons[#buttons + 1] = { "Farm nearby", function() R.Start(sug.id, map); page:Render("home") end, 100 }
        end
        if #lines == 0 then
            lines[1] = { text = "Pick a profession on the left, open a reagent, and tick " .. ns.Accent("Farm here") .. " on a zone's map." }
        end
        specs[#specs + 1] = { col = 1, title = "Right now", sub = ns.Gray("No route running"), lines = lines, buttons = #buttons > 0 and buttons or nil }
    end


    -- 1a. Personal Run History: your recent finished runs and what they really made
    local runs = ns.RunHistory and ns.RunHistory() or {}
    if #runs > 0 then
        SupplylineDB.ui = SupplylineDB.ui or {}
        local byGold = SupplylineDB.ui.runsByGold
        local shown = {}
        for i = 1, #runs do shown[i] = runs[i] end
        if byGold then table.sort(shown, function(a, b) return (a.gphCopper or 0) > (b.gphCopper or 0) end) end
        local rlines = {}
        for i = 1, math.min(6, #shown) do
            local r = shown[i]
            rlines[#rlines + 1] = {
                text = ns.Color(ns.ZONE_HEX, r.zone or ns.ZoneName(r.mapID)) .. ns.Gray("  " .. (r.itemsLabel or "")),
                right = ((r.gphCopper or 0) > 0 and ns.Accent(ns.Money(r.gphCopper) .. "/hr") or ns.Gray("no price")) .. ns.Gray("   " .. ns.Duration(r.durationSec)),
                onClick = r.item and function() ns.ShowItem(r.item) end or nil,
                tip = function(tt)
                    tt:AddLine(r.zone or ns.ZoneName(r.mapID))
                    tt:AddLine(string.format("%s  ·  %d items  ·  earned %s", ns.Duration(r.durationSec), r.items or 0, ns.Money(r.earnedCopper or 0)), 1, 1, 1)
                    if r.ts and date then tt:AddLine(date("%b %d, %H:%M", r.ts), 0.7, 0.7, 0.7) end
                    if r.item then tt:AddLine("Click: open " .. ns.ItemName(r.item), ns.T.accent[1], ns.T.accent[2], ns.T.accent[3]) end
                end,
            }
        end
        -- the chart: real gold an hour of your last 12 runs, oldest to newest
        local spark = {}
        for i = math.min(12, #runs), 1, -1 do if (runs[i].gphCopper or 0) > 0 then spark[#spark + 1] = runs[i].gphCopper end end
        specs[#specs + 1] = { col = 1, title = "Personal Run History", spark = #spark >= 2 and spark or nil,
            sub = ns.Gray(byGold and "Your best runs by real gold an hour" or "Your most recent runs"),
            lines = rlines,
            buttons = { { byGold and "Most recent" or "Best gold an hour", function() SupplylineDB.ui.runsByGold = not byGold or nil; page:Render("home") end, 130 } } }
    end

    -- 1b. best overlap zones for your shopping list
    if R and R.BestOverlapZones then
        local overlaps = R.BestOverlapZones(2)
        if #overlaps > 0 then
            local olines, obuttons = {}, {}
            for _, ov in ipairs(overlaps) do
                local icons = {}
                for _, it in ipairs(ov.items) do
                    icons[#icons + 1] = ns.KeyIcon(it.kind or "nodes", 12) .. ns.ItemName(it.id)
                end
                olines[#olines + 1] = {
                    text = ns.Color(ns.ZONE_HEX, ns.ZoneName(ov.map)) .. ns.Gray("  (" .. ov.count .. " items)"),
                    right = table.concat(icons, "  "),
                    onClick = function() ns.OpenMap(ov.map) end,
                }
            end
            local top = overlaps[1]
            if top.farmableID then
                obuttons[#obuttons + 1] = { "Farm " .. ns.ZoneName(top.map), function() R.Start(top.farmableID, top.map); page:Render("home") end, 150 }
            else
                obuttons[#obuttons + 1] = { "Open " .. ns.ZoneName(top.map), function() ns.OpenMap(top.map) end, 150 }
            end
            specs[#specs + 1] = { col = 1, title = "Best overlap zones", sub = ns.Gray("Cover multiple shopping-list items in one trip"), lines = olines, buttons = obuttons }
        end
    end

    -- 2. farmable in this zone (for your professions when you have some)
    local zl = {}
    local idx = map and ns.ZoneIndex()[map] or {}
    for id, kinds in pairs(idx) do
        local it = D.items[id]
        if it then
            local forMe = not next(mine)
            for p in pairs(mine) do if it[4] and ("," .. it[4] .. ","):find("," .. p .. ",", 1, true) then forMe = true end end
            if forMe then
                local labels = {}
                for k in pairs(kinds) do labels[#labels + 1] = KIND_WORD[k] or k end
                table.sort(labels)
                zl[#zl + 1] = { id = id, how = table.concat(labels, ", "), sort = it[1] }
            end
        end
    end
    table.sort(zl, function(a, b) return a.sort < b.sort end)
    local zlines = {}
    for i = 1, math.min(10, #zl) do
        local z = zl[i]
        zlines[#zlines + 1] = { icon = ns.ItemIcon(z.id), text = ns.ItemColored(z.id), right = ns.Gray(z.how), onClick = function() ns.ShowItem(z.id) end }
    end
    if #zl > 10 then zlines[#zlines + 1] = { text = ns.Gray(string.format("+ %d more - see Zones", #zl - 10)), onClick = function() ns.SetMode("zones") end } end
    if #zlines == 0 then zlines[1] = { text = ns.Gray("Nothing for your professions here.") } end
    specs[#specs + 1] = { col = 1, title = "Farmable in " .. zoneName, sub = ns.Gray(next(mine) and "For your professions" or "Everything"), lines = zlines }

    -- 3. shopping list
    local sl = {}
    for id, need in pairs(SupplylineDB.list) do
        local have = ns.ItemCount(id)
        sl[#sl + 1] = { id = id, need = need, have = have, done = have >= need }
    end
    table.sort(sl, function(a, b) if a.done ~= b.done then return not a.done end return ns.ItemName(a.id) < ns.ItemName(b.id) end)
    local slines = {}
    for i = 1, math.min(7, #sl) do
        local s = sl[i]
        local t = math.min(s.have, s.need) .. " / " .. s.need
        slines[#slines + 1] = { icon = ns.ItemIcon(s.id), text = ns.ItemColored(s.id), right = s.done and ns.Green(t) or t, onClick = function() ns.ShowItem(s.id) end }
    end
    if #slines == 0 then slines[1] = { text = ns.Gray("Empty. Press Track on any reagent, or Plan on a recipe.") } end
    local done = 0
    for _, s in ipairs(sl) do if s.done then done = done + 1 end end
    specs[#specs + 1] = { col = 2, title = "Shopping list", sub = #sl > 0 and ns.Gray(string.format("%d of %d done", done, #sl)) or nil, lines = slines,
        buttons = { { "Open list", function() ns.SetMode("shopping") end, 96 }, { "Show tracker", function() ns.ToggleTracker(true) end, 110 } } }

    -- 3b. Top Craft -> Sell: your known recipes that make the most profit on the auction house
    if ns.Prices and ns.Prices.TopCrafts then
        local top, total = ns.Prices.TopCrafts(3)
        local hasCraft = false
        for p in pairs(mine) do if p ~= "HE" and p ~= "SK" and p ~= "FI" then hasCraft = true end end   -- Mining counts: smelting
        if #top > 0 or hasCraft then
            local clines = {}
            for _, c in ipairs(top) do
                clines[#clines + 1] = { icon = ns.ItemIcon(c.item), text = ns.ItemColored(c.item),
                    right = ns.Color("ff2ecc71", "+" .. ns.Money(c.profit)),
                    onClick = function() ns.SetMode("recipes"); ns.ShowRecipe(c.spell) end,
                    tip = function(tt)
                        tt:AddLine(ns.ItemName(c.item))
                        tt:AddLine("Sells for " .. ns.Money(c.net) .. (c.made > 1 and (" (" .. c.made .. " made)") or "") .. " after the 5% cut", 1, 1, 1)
                        tt:AddLine("Reagents cost " .. ns.Money(c.cost), 1, 1, 1)
                        tt:AddLine("Profit " .. ns.Money(c.profit) .. " a craft", 0.18, 0.8, 0.443)
                        tt:AddLine("Click: open the recipe", ns.T.accent[1], ns.T.accent[2], ns.T.accent[3])
                    end }
            end
            if #clines == 0 then
                clines[1] = { text = ns.Gray("Open your profession windows once and visit the auction house, and your most profitable crafts appear here.") }
            end
            specs[#specs + 1] = { col = 2, title = "Top Craft \226\134\146 Sell",
                sub = ns.Gray(total and total > 0 and string.format("%d profitable recipe%s you know  ·  after the 5%% AH cut", total, total == 1 and "" or "s") or "Profit a craft, from auction house prices"),
                lines = clines }
        end
    end

    -- 4. level up next: for each of your professions, the cheapest thing that still gives skill points
    -- (crafting: a recipe at or just under your skill, ideally one you already have the reagents for;
    --  mining and herbalism: the best node now and the next one to unlock; fishing: the next zone to try)
    local GATHER = { MI = "ore", HE = "herb" }
    local ulines = {}
    for _, p in ipairs(ns.PROF_ORDER) do
        local skill = mine[p]
        local info = ns.PROF[p]
        if skill and info then
            local tag = ns.Color(info.color, info.name) .. "  " .. ns.Accent(skill)
            if GATHER[p] then
                local now, nxt
                for _, o in pairs(D.objs) do
                    if o[2] == GATHER[p] and o[3] then
                        if o[3] <= skill and (not now or o[3] > now[3]) then now = o end
                        if o[3] > skill and (not nxt or o[3] < nxt[3]) then nxt = o end
                    end
                end
                ulines[#ulines + 1] = { icon = info.icon, text = (now and now[1] or ns.Gray("Nothing yet")) .. "\n" .. tag ..
                    (nxt and ns.Gray("   next: " .. nxt[1] .. " at " .. nxt[3]) or ""),
                    right = ns.Gray("gather"),
                    onClick = function() ns.BrowserState.prof = p; ns.SetMode("reagents") end }
            elseif p == "FI" then
                local nextZone
                for _, f in pairs(D.fishing or {}) do
                    for _, z in ipairs(f[5] or {}) do
                        if z[3] > skill and (not nextZone or z[3] < nextZone[2]) then nextZone = { z[1], z[3] } end
                    end
                end
                ulines[#ulines + 1] = { icon = info.icon, text = (nextZone and (ns.Gray("Next zone: ") .. ns.Color(ns.ZONE_HEX, ns.ZoneName(nextZone[1]))) or "Every zone is open to you") .. "\n" .. tag ..
                    (nextZone and ns.Gray("   at skill " .. nextZone[2]) or ""),
                    right = ns.Gray("fish"),
                    onClick = function() ns.BrowserState.prof = p; ns.SetMode("reagents") end }
            elseif p ~= "SK" then
                local best
                for sid, r in pairs(D.recipes) do
                    if r[2] == p and r[3] and r[3] <= skill and r[3] > skill - 25 then
                        local have, cost = true, 0
                        local reag = r[5] or {}
                        for i = 1, #reag, 2 do
                            local id, n = reag[i], reag[i + 1]
                            local short = n - ns.ItemCount(id)
                            if short > 0 then
                                have = false
                                local pr = ns.Prices.BuyPrice(id)
                                cost = cost + (pr and pr * short or 1e7)
                            end
                        end
                        local d = skill - r[3]
                        local score = (have and 0 or cost) + d * 50
                        if not best or score < best.score then best = { sid = sid, r = r, have = have, cost = cost, d = d, score = score } end
                    end
                end
                if best then
                    local b = best
                    local chance = b.d <= 10 and ns.Color("ffff8040", "orange") or ns.Color("ffffd100", "yellow")
                    ulines[#ulines + 1] = { icon = info.icon,
                        text = (b.r[4] and ns.QualityText(b.r[4], b.r[1]) or b.r[1]) .. "\n" .. tag .. ns.Gray("   ") .. chance,
                        right = b.have and ns.Green("have reagents") or (b.cost < 1e7 and ns.Money(b.cost) or ns.Gray("no purchase price")),
                        onClick = function() ns.SetMode("recipes"); ns.ShowRecipe(b.sid) end,
                        tip = function(tt)
                            tt:AddLine(b.r[1])
                            tt:AddDoubleLine("Learned at", b.r[3], 0.6, 0.6, 0.65, 1, 1, 1)
                            tt:AddDoubleLine("Your skill", skill, 0.6, 0.6, 0.65, 0, 0.81, 1)
                            tt:AddLine(b.have and "You have every reagent." or "Right side: what the missing reagents cost.", 1, 1, 1, true)
                            tt:AddLine("Learn it from a trainer if you don't have it yet. Click to open.", ns.T.accent[1], ns.T.accent[2], ns.T.accent[3], true)
                        end }
                end
            end
        end
    end
    if #ulines == 0 then ulines[1] = { text = ns.Gray("Learn a profession and the best next skill-up shows here.") } end
    specs[#specs + 1] = { col = 2, title = "Level up next", sub = ns.Gray("The cheapest skill points for each profession"), lines = ulines }

    -- 5. crafting planner
    local planN, missing, cost = 0, 0, 0
    for _ in pairs(SupplylineDB.plan or {}) do planN = planN + 1 end
    if planN > 0 then
        for _, r in ipairs(ns.PlanReagents(SupplylineDB.plan)) do
            if r.missing > 0 then
                missing = missing + 1
                local p = ns.Prices.BuyPrice(r.id)
                if p then cost = cost + p * r.missing end
            end
        end
    end
    specs[#specs + 1] = { col = 2, title = "Crafting planner",
        lines = { { text = planN > 0 and string.format("%d recipe%s planned  -  %d reagent%s still missing%s", planN, planN == 1 and "" or "s", missing, missing == 1 and "" or "s",
            cost > 0 and ("  -  about " .. ns.Money(cost) .. " to buy") or "") or ns.Gray("Plan crafts and see every reagent you still need, including bars and bolts you can make yourself.") } },
        buttons = { { "Open planner", function() ns.SetMode("planner") end, 110 } } }

    -- 6. getting started (until the tour is done)
    if not SupplylineDB.tourDone then
        specs[#specs + 1] = { col = 1, title = "New to Supplyline?",
            lines = { { text = "A two-minute tour shows every part of the window. The " .. ns.Accent("?") .. " button at the top brings it back any time." } },
            buttons = { { "Take the tour", function() ns.StartTour() end, 110 } } }
    end
    return specs
end

----------------------------------------------------------------------------------------------------
-- Crafting planner
----------------------------------------------------------------------------------------------------
function ns.PlanAdd(spellID, n)
    SupplylineDB.plan = SupplylineDB.plan or {}
    local r = D.recipes[spellID]
    if not r then return end
    n = math.max(1, math.floor(tonumber(n) or 1))
    SupplylineDB.plan[spellID] = (SupplylineDB.plan[spellID] or 0) + n
    ns.Print(string.format("Planned %dx %s (%d in the plan).", n, r[1], SupplylineDB.plan[spellID]))
    ns.Fire("PLAN_CHANGED")
end

function ns.PlanToList()
    local added = 0
    for _, r in ipairs(ns.PlanReagents(SupplylineDB.plan)) do
        if r.missing > 0 then
            local cur = SupplylineDB.list[r.id] or 0
            if cur < r.need then SupplylineDB.list[r.id] = r.need; added = added + 1 end
        end
    end
    ns.Fire("LIST_CHANGED")
    ns.Print(added > 0 and string.format("Added %d missing reagent%s to your shopping list.", added, added == 1 and "" or "s") or "Nothing missing - you have everything.")
end

local function plannerSpecs()
    local specs = {}
    local plan = SupplylineDB.plan or {}
    local rl = {}
    for sid, n in pairs(plan) do
        local r = D.recipes[sid]
        if r then
            local info = ns.PROF[r[2]]
            rl[#rl + 1] = { icon = r[4] and ns.ItemIcon(r[4]) or 134400, text = (r[4] and ns.QualityText(r[4], r[1]) or r[1]) .. "  " .. ns.Accent("\195\151" .. n), sort = r[1],
                right = info and ("|T" .. info.icon .. ":14:14:0:0:64:64:5:59:5:59|t " .. ns.Color(info.color, info.name) .. "  " .. ns.Accent(r[3] or "")) or ns.Gray(r[2]),
                onClick = function(button)
                    if IsShiftKeyDown() then plan[sid] = nil
                    elseif button == "RightButton" then plan[sid] = n > 1 and n - 1 or nil
                    else plan[sid] = n + 1 end
                    ns.Fire("PLAN_CHANGED")
                end,
                tip = function(tt) tt:AddLine(r[1]); tt:AddLine("Click: one more   Right-click: one less   Shift-click: remove", 1, 1, 1, true) end }
        end
    end
    table.sort(rl, function(a, b) return a.sort < b.sort end)
    if #rl == 0 then
        specs[1] = { col = 1, title = "Crafting planner", sub = ns.Gray("Nothing planned yet"),
            lines = { { text = "Open any recipe (Recipes on the left), set how many crafts you want, and press " .. ns.Accent("Plan") ..
                ". Everything you plan is added up here - with the bars, bolts and other parts you can make yourself worked out for you - and checked against your bags and bank." } },
            buttons = { { "Browse recipes", function() ns.SetMode("recipes") end, 120 } } }
        return specs
    end
    specs[#specs + 1] = { col = 1, title = "Planned crafts", sub = ns.Gray("Click: one more   Right-click: one less   Shift-click: remove"), lines = rl,
        buttons = { { "Track missing only", function() ns.PlanToList() end, 150 }, { "Clear", function()
            local saved = {}
            for k, v in pairs(SupplylineDB.plan or {}) do saved[k] = v end
            SupplylineDB.plan = {}; ns.Fire("PLAN_CHANGED")
            if next(saved) and ns.ShowToast then
                ns.ShowToast("Cleared crafting plan", function() SupplylineDB.plan = saved; ns.Fire("PLAN_CHANGED") end, 5)
            end
        end, 70 } } }

    local rows = ns.PlanReagents(plan)
    local buyLines, makeLines, haveLines = {}, {}, {}
    local cost, unpriced = 0, 0
    for _, r in ipairs(rows) do
        local price = ns.Prices.BuyPrice(r.id)
        local line = { icon = ns.ItemIcon(r.id), indent = r.depth > 0 and 14 or 0,
            pct = r.need > 0 and math.min(1, r.have / r.need) or 1,
            onClick = function() ns.ShowItem(r.id) end,
            tip = function(tt) tt:SetItemByID(r.id) end }
        if r.craft > 0 then
            line.text = ns.ItemColored(r.id) .. ns.Gray("  Make " .. r.craft .. (r.via and (" (" .. r.via .. ")") or ""))
            line.right = ns.Gray(r.have .. " / " .. r.need)
            makeLines[#makeLines + 1] = line
        elseif r.missing > 0 then
            line.text = ns.ItemColored(r.id) .. "  " .. ns.Accent(r.missing .. " missing") ..
                (price and ns.Gray("  ~" .. ns.Money(price * r.missing)) or ns.Gray("  No purchase price"))
            line.right = r.have .. " / " .. r.need
            if r.maybe then
                -- they have the skill to make it, but the game hasn't told us whether they know the recipe
                line.text = line.text .. "\n" .. ns.Gray("Recipe knowledge unknown: open your " .. r.maybe[3] .. " window once and Supplyline will plan to make it.")
            end
            if price then cost = cost + price * r.missing else unpriced = unpriced + 1 end
            buyLines[#buyLines + 1] = line
        else
            line.text = ns.ItemColored(r.id)
            line.right = ns.Green(r.need .. " / " .. r.need)
            haveLines[#haveLines + 1] = line
        end
    end
    local costText
    if #buyLines == 0 then costText = ns.Green("You have everything")
    elseif cost > 0 then costText = ns.Gray("About ") .. ns.Money(cost) .. ns.Gray(" to buy everything missing") .. (unpriced > 0 and ns.Gray(string.format(" (%d without a price)", unpriced)) or "")
    else costText = ns.Gray("No prices yet - open the auction house once and they fill in") end
    specs[#specs + 1] = { col = 2, title = "Still to get", sub = costText,
        lines = #buyLines > 0 and buyLines or { { text = ns.Green("Nothing missing.") } } }
    if #makeLines > 0 then specs[#specs + 1] = { col = 2, title = "Make yourself", sub = ns.Gray("Parts your professions can craft - their reagents are counted above"), lines = makeLines } end
    if #haveLines > 0 then specs[#specs + 1] = { col = 1, title = "Already in your bags", lines = haveLines } end
    return specs
end

----------------------------------------------------------------------------------------------------
-- Help
----------------------------------------------------------------------------------------------------
local function helpSpecs()
    local C = ns.PIN_COLOR
    return {
        { col = 1, title = "How it works", lines = {
            { text = ns.Accent("1.") .. " Pick a profession on the left, then a reagent or recipe. Or type in the search box - it searches everything." },
            { text = ns.Accent("2.") .. " The card at the top tells you the best way for you to get it, with a button to do it, and whether buying or farming is better." },
            { text = ns.Accent("3.") .. " Every source follows, best first. Click one to highlight it on the maps; click a dot on a map for a waypoint to that spot. Right-click a source for a waypoint to its nearest spot." },
            { text = ns.Accent("4.") .. " Tick " .. ns.Accent("Farm here") .. " on a zone's map to start a farming route there. The route window, minimap lines and waypoints guide you; gold per hour is tracked." },
            { text = ns.Accent("5.") .. " Right-click a reagent in the list (or press Track) to add it to your shopping list. Press Plan on a recipe to add it to the crafting planner." },
        }, buttons = { { "Take the tour", function() ns.StartTour() end, 110 }, { "Welcome window", function() ns.ShowWelcome() end, 130 } } },
        { col = 2, title = "Map key", lines = {
            { text = ns.KeyIcon("ore") .. "Ore   " .. ns.KeyIcon("herb") .. "Herbs   " .. ns.KeyIcon("mobs") .. "Mob drops" },
            { text = ns.KeyIcon("skin") .. "Skinning   " .. ns.KeyIcon("vend") .. "Vendors and trainers   " .. ns.KeyIcon("fish") .. "Fishing" },
            { text = ns.Swatch(C.learned or { 0.8, 0.4, 1 }) .. "Your own loot   " .. ns.Swatch({ 1, 1, 1 }) .. "You, and the next node of your route" },
            { text = "|TInterface\\AddOns\\Supplyline\\Media\\Markers\\KeyCooldown:14:14:0:0:128:128:0:128:0:128|t Respawning (estimate): a gathered node, with a ~ timer. "
                .. ns.Gray("Not a game timer, and the node may come back elsewhere in the zone.") },
            { text = ns.Gray("Route lines are cyan.") },
        } },
        { col = 2, title = "Map pins", lines = {
            { text = ns.Gray("Each teardrop pin shows its source's tactile marker: solid ring with a pickaxe (ore) or twin sprout (herbs) for gathering, dashed with crossed swords for drops, notched with claw marks for skinning, double with a coin for vendors, and wavy with a fishhook for fishing.") },
            { text = ns.Gray("A green check badge means your shopping list has enough of that item and the pin turns grey. Recently looted gathering pins dim with a cyan ~ cooldown ring (an estimate, not a game timer).") },
            { text = ns.Gray("Zoomed out, nearby pins join into a count pill (") .. ns.Accent("×12") .. ns.Gray("). Click a cluster to zoom in; click a single pin for a waypoint, or right-click to open it.") },
        } },
        { col = 2, title = "Commands", lines = {
            { text = ns.Accent("/sl") .. ns.Gray("  Open or close the window") },
            { text = ns.Accent("/sl route") .. ns.Gray("  The route window") .. "   " .. ns.Accent("/sl route stop | skip | reverse") },
            { text = ns.Accent("/sl list") .. ns.Gray("  Shopping list") .. "   " .. ns.Accent("/sl minimap") .. ns.Gray("  Minimap button") },
            { text = ns.Accent("/sl tour") .. "   " .. ns.Accent("/sl welcome") .. "   " .. ns.Accent("/sl help") },
            { text = ns.Accent("/sl sound") .. ns.Gray("  Sounds on or off") .. "   " .. ns.Accent("/sl cb") .. ns.Gray("  Colorblind-safe pins") },
            { text = ns.Accent("/sl next") .. ns.Gray("  Skip to next route node") .. "   " .. ns.Accent("/sl find") .. ns.Gray("  Quick-jump search") .. "   " .. ns.Accent("/sl export") .. ns.Gray("  Copy learned spots") },
            { text = ns.Accent("/sl skills") .. ns.Gray("  Recipe skill levels corrected to match your game") .. "   " .. ns.Accent("/sl skills scan") .. ns.Gray("  Check them all again") },
            { text = ns.Gray("Ctrl+Alt-click an ore or herb in your bags to start its best route.") },
        } },
        { col = 1, title = "Where the data comes from", lines = {
            { text = ns.Gray("WoW Forever client tables, QuestieDB (Forever), AllTheThings, Forever loot counts (Drop Tables), the VMaNGOS / cMaNGOS / pfQuest databases (merged by forever-db), Wowhead, ForeverNodes / GatherLite, Gathercraft and wow-professions.com. Loot you pick up is recorded to fill gaps.") },
            { text = ns.Gray("Recipe skill levels are checked against your own game: patterns, plans and formulas when you log in or hover them, trainer recipes when you open a trainer.") },
        } },
    }
end

----------------------------------------------------------------------------------------------------
-- create
----------------------------------------------------------------------------------------------------
function ns.CreatePages(parent)
    page = CreateFrame("Frame", nil, parent)
    page.cards = {}
    local scroll = CreateFrame("ScrollFrame", nil, page)
    scroll:SetPoint("TOPLEFT", 0, 0); scroll:SetPoint("BOTTOMRIGHT", -14, 0)
    local content = CreateFrame("Frame", nil, scroll)
    content:SetSize(10, 10)
    scroll:SetScrollChild(content)
    page.scroll, page.content = scroll, content
    local bar = ns.Scrollbar(page, function(v) scroll:SetVerticalScroll(v) end, 8)
    bar:SetPoint("TOPRIGHT", 0, 0); bar:SetPoint("BOTTOMRIGHT", 0, 0)
    page.bar = bar
    ns.SmoothScroll(scroll, bar, 64)

    -- banner: the Supplyline map art with a title strip
    local banner = CreateFrame("Frame", nil, content, "BackdropTemplate")
    banner:SetPoint("TOPLEFT", 0, 0)
    ns.SkinFrame(banner, { 0, 0, 0, 1 }, T.border)
    banner.art = banner:CreateTexture(nil, "BACKGROUND", nil, 2)
    banner.art:SetPoint("TOPLEFT", 1, -1); banner.art:SetPoint("BOTTOMRIGHT", -1, 1)
    banner.art:SetTexture(BANNER)
    -- shading so the words sit on the art: dark rising from the bottom, and from the left behind the text
    -- shading from baked alpha ramps (works on every client): dark rising from the bottom,
    -- and from the left behind the text, so the words sit on the picture
    local shadeB = banner:CreateTexture(nil, "ARTWORK")
    shadeB:SetTexture("Interface\\AddOns\\Supplyline\\Media\\UI\\ShadeV")
    shadeB:SetVertexColor(0, 0, 0, 0.9)
    shadeB:SetPoint("BOTTOMLEFT", 1, 1); shadeB:SetPoint("BOTTOMRIGHT", -1, 1)
    banner.shadeB = shadeB
    local shadeL = banner:CreateTexture(nil, "ARTWORK", nil, 1)
    shadeL:SetTexture("Interface\\AddOns\\Supplyline\\Media\\UI\\ShadeH")
    shadeL:SetVertexColor(0, 0, 0, 0.55)
    shadeL:SetPoint("TOPLEFT", 1, -1); shadeL:SetPoint("BOTTOMLEFT", 1, 1); shadeL:SetWidth(460)
    -- cyan rule along the bottom edge
    local line = banner:CreateTexture(nil, "OVERLAY", nil, 1)
    line:SetPoint("BOTTOMLEFT", 1, 1); line:SetPoint("BOTTOMRIGHT", -1, 1); line:SetHeight(2)
    line:SetColorTexture(T.accent[1], T.accent[2], T.accent[3], 1)
    -- emblem with a soft cyan glow
    local glow = banner:CreateTexture(nil, "OVERLAY")
    glow:SetTexture("Interface\\AddOns\\Supplyline\\Media\\UI\\RadialGlow")
    glow:SetVertexColor(T.accent[1], T.accent[2], T.accent[3], 0.35)
    local logo = banner:CreateTexture(nil, "OVERLAY", nil, 1); logo:SetTexture(ns.ICON)
    banner.logo, banner.glow = logo, glow
    -- headline, greeting and tagline
    banner.title = banner:CreateFontString(nil, "OVERLAY"); banner.title:SetFontObject(ns.fontHero)
    banner.title:SetJustifyH("LEFT"); banner.title:SetWordWrap(false)
    banner.hello = banner:CreateFontString(nil, "OVERLAY"); banner.hello:SetFontObject(ns.fontBig)
    banner.hello:SetJustifyH("LEFT"); banner.hello:SetTextColor(1, 1, 1); banner.hello:SetShadowColor(0, 0, 0, 0.45); banner.hello:SetShadowOffset(1, -1)
    banner.tag = banner:CreateFontString(nil, "OVERLAY"); banner.tag:SetFontObject(ns.font)
    banner.tag:SetJustifyH("LEFT"); banner.tag:SetTextColor(0.78, 0.8, 0.84); banner.tag:SetShadowColor(0, 0, 0, 0.40); banner.tag:SetShadowOffset(1, -1)
    -- placed for the banner's height (called whenever it is resized)
    function banner:Place(h)
        local L = math.floor(math.max(44, math.min(72, h * 0.42)))
        self.shadeB:SetHeight(math.floor(h * 0.75))
        logo:ClearAllPoints(); logo:SetSize(L, L); logo:SetPoint("BOTTOMLEFT", 16, 16)
        glow:ClearAllPoints(); glow:SetSize(L * 2.4, L * 2.4); glow:SetPoint("CENTER", logo, "CENTER")
        self.tag:ClearAllPoints(); self.tag:SetPoint("BOTTOMLEFT", logo, "BOTTOMRIGHT", 14, 2)
        self.tag:SetPoint("RIGHT", self, "RIGHT", -14, 0)
        self.hello:ClearAllPoints(); self.hello:SetPoint("BOTTOMLEFT", self.tag, "TOPLEFT", 0, 4)
        self.title:ClearAllPoints(); self.title:SetPoint("BOTTOMLEFT", self.hello, "TOPLEFT", -1, 2)
    end
    page.banner = banner

    function page:Render(name)
        if name == self.current and self.bar then self.keepScroll = self.bar:GetValue() end   -- a refresh keeps your place
        self.current = name
        clear()
        if name == "planner" then
            layout(plannerSpecs(), false)
        elseif name == "help" then
            layout(helpSpecs(), false)
        else
            local who = UnitName and UnitName("player") or ""
            banner.title:SetText("Supplyline")
            banner.hello:SetText(who ~= "" and ("Welcome back, " .. ns.Accent(who) .. ".") or "Welcome back.")
            banner.tag:SetText("Where every reagent comes from, and the best way for you to get it.")
            layout(homeSpecs(), true)
        end
    end
    ns.On("PLAN_CHANGED", function() if page:IsShown() then page:Render(page.current) end; if ns.RebuildBrowser then ns.RebuildBrowser() end end)
    ns.On("LIST_CHANGED", function() if page:IsShown() then page:Render(page.current) end end)
    ns.On("ROUTE_CHANGED", function() if page:IsShown() and page.current == "home" then page:Render("home") end end)
    ns.On("RUNS_CHANGED", function() if page:IsShown() and page.current == "home" then page:Render("home") end end)
    page:SetScript("OnSizeChanged", function(self) if self:IsShown() and self.current then self:Render(self.current) end end)
    page:Hide()
    return page
end

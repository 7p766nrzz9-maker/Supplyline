-- Supplyline - zone maps embedded in the browser window.
-- One map per zone where the reagent, pattern or mob can be found, stacked in a scrolling column: scroll down to
-- see every zone's spots. Each map has a "Farm here" box that starts a farming route in that zone.
-- Click a source line in the details to highlight it; click a dot for a waypoint to that exact spot.
local _, ns = ...
local D = ns.Data

local MAP_W, MAP_H = 420, 280      -- set by CreateMiniMap
local CARD_HEAD = 50               -- zone header above each map
local CARD_GAP = 12
local PIN_CAP = 450                -- per map
local MASK = "Interface\\CHARACTERFRAME\\TempPortraitAlphaMask"

local mm = { cards = {}, entries = {}, zones = {} }
ns.MiniMap = mm

-- section key -> pin colour
local function colorFor(key)
    local C = ns.PIN_COLOR or {}
    if key == "farm" then return C.mobs end
    if key == "train" or key == "quest" or key == "favor" then return C.vend end
    return C[key] or { 0.9, 0.9, 0.9 }
end
mm.ColorFor = colorFor

local function plain(s) return s and (s:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|T.-|t", "")) or nil end
local function npoints(packed) return type(packed) == "string" and math.floor(#packed / 6) or 0 end

----------------------------------------------------------------------------------------------------
-- one card: header (farm box, zone, counts, world map button) + map
----------------------------------------------------------------------------------------------------
local DOT_LIFT, DOT_IN, DOT_OUT = 1.32, 0.14, 0.09
local function dotEaseBack(t)
    local u = t - 1
    return 1 + 2.8 * u * u * u + 1.8 * u * u
end
local function dotLiftStep(self, elapsed)
    local dur = self.liftOn and DOT_IN or DOT_OUT
    self.liftT = math.min(1, (self.liftT or 0) + elapsed / dur)
    if self.liftOn then
        self.lift = (self.liftFrom or 1) + (DOT_LIFT - (self.liftFrom or 1)) * dotEaseBack(self.liftT)
    else
        local u = 1 - self.liftT
        self.lift = 1 + ((self.liftFrom or 1) - 1) * (u * u)
    end
    local s = math.floor((self.baseSize or 12) * self.lift + 0.5)
    self:SetSize(s, s)
    if self.liftT >= 1 then
        self.lift = self.liftOn and DOT_LIFT or 1
        s = math.floor((self.baseSize or 12) * self.lift + 0.5)
        self:SetSize(s, s)
        self:SetScript("OnUpdate", nil)
    end
end
local function setDotLift(self, on)
    if not self.baseSize then return end
    if on and not self.restLevel then
        self.restLevel = self:GetFrameLevel(); self:SetFrameLevel(self.restLevel + 20)
    elseif not on and self.restLevel then
        self:SetFrameLevel(self.restLevel); self.restLevel = nil
    end
    if self.liftOn == on then return end
    self.liftOn = on
    self.liftFrom = self.lift or 1
    self.liftT = 0
    if (on and self.liftFrom ~= DOT_LIFT) or (not on and self.liftFrom ~= 1) then
        self:SetScript("OnUpdate", dotLiftStep)
    end
end

local function pinEnter(self)
    if self.halo then self.halo:Show() end
    setDotLift(self, true); ns.PlayUISound("pin")
    local lines = { { text = self.name or "?" } }
    if self.info and self.info ~= "" then lines[#lines + 1] = { text = self.info } end
    lines[#lines + 1] = { text = string.format("%s  %.1f, %.1f", ns.ZoneName(self.card.map), self.x * 100, self.y * 100), color = { 0.7, 0.7, 0.7 } }
    lines[#lines + 1] = { text = "Click: waypoint here", color = ns.T.accent }
    ns.ShowPinTip(self, "ANCHOR_RIGHT", ns.T.accent, lines)
end
local function pinClick(self)
    ns.SetWaypoint(self.card.map, self.x, self.y, self.name)
    ns.Print(string.format("Waypoint: %s, %s %.1f %.1f", self.name or "?", ns.ZoneName(self.card.map), self.x * 100, self.y * 100))
end

-- round check in the addon's style
local function CheckBox(parent, onClick) return ns.RoundCheck(parent, 15, onClick) end

local function newCard(i)
    local c = { pins = {}, lines = {}, tiles = {} }
    local f = CreateFrame("Frame", nil, mm.content)
    f:SetSize(MAP_W, CARD_HEAD + MAP_H + 2)
    c.frame = f

    c.farm = CheckBox(f, function() mm:ToggleFarm(c) end)
    c.farm:SetPoint("TOPLEFT", 0, -7)
    c.farm:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        if self.checked then
            GameTooltip:AddLine("Farming here")
            GameTooltip:AddLine("Untick to stop the route.", 1, 1, 1)
        else
            GameTooltip:AddLine("Farm here")
            GameTooltip:AddLine("Tick to start a farming route in " .. ns.ZoneName(c.map) .. ", starting from where you are.", 1, 1, 1, true)
        end
        GameTooltip:Show()
    end)
    c.farm:SetScript("OnLeave", function() GameTooltip:Hide() end)
    c.farmLabel = f:CreateFontString(nil, "OVERLAY"); c.farmLabel:SetFontObject(ns.font)
    c.farmLabel:SetPoint("LEFT", c.farm, "RIGHT", 4, 0)

    -- two lines: [Farm here]  Zone name  Recommended ........ [World map]
    --            8 spots  -  Mobs 54-58 (dangerous)            (full width, so nothing gets cut)
    c.zone = f:CreateFontString(nil, "OVERLAY"); c.zone:SetFontObject(ns.fontBig)
    c.zone:SetPoint("LEFT", c.farmLabel, "RIGHT", 10, 0)
    c.zone:SetWordWrap(false); c.zone:SetJustifyH("LEFT")
    c.rec = f:CreateFontString(nil, "OVERLAY"); c.rec:SetFontObject(ns.font)
    c.rec:SetPoint("LEFT", c.zone, "RIGHT", 8, 0)
    c.info = f:CreateFontString(nil, "OVERLAY"); c.info:SetFontObject(ns.font)
    c.info:SetPoint("TOPLEFT", f, "TOPLEFT", 2, -30); c.info:SetPoint("RIGHT", f, "RIGHT", -2, 0)
    c.info:SetJustifyH("LEFT"); c.info:SetWordWrap(false)
    c.open = ns.FlatButton(f, "World map", 90, 22, function() ns.OpenMap(c.map) end)
    c.open:SetPoint("TOPRIGHT", 0, -2)

    local border = CreateFrame("Frame", nil, f, "BackdropTemplate")
    border:SetPoint("TOPLEFT", 0, -CARD_HEAD)
    border:SetSize(MAP_W, MAP_H + 2)
    ns.SkinFrame(border, { 0.02, 0.02, 0.025, 1 })
    c.border = border
    -- a second, outer cyan line so the recommended map stands out clearly
    local glow = CreateFrame("Frame", nil, f, "BackdropTemplate")
    glow:SetPoint("TOPLEFT", border, "TOPLEFT", -1, 1); glow:SetPoint("BOTTOMRIGHT", border, "BOTTOMRIGHT", 1, -1)
    glow:SetBackdrop({ edgeFile = "Interface\\Buttons\\WHITE8x8", edgeSize = 2 })
    glow:SetBackdropBorderColor(ns.T.accent[1], ns.T.accent[2], ns.T.accent[3], 0.85)
    glow:SetFrameLevel(border:GetFrameLevel() + 1)
    glow:EnableMouse(false)
    glow:Hide()
    c.recGlow = glow
    local canvas = CreateFrame("Frame", nil, border)
    canvas:SetPoint("TOPLEFT", 1, -1)
    canvas:SetSize(MAP_W - 2, MAP_H)
    canvas:SetClipsChildren(true)
    c.canvas = canvas
    c.noArt = canvas:CreateFontString(nil, "OVERLAY"); c.noArt:SetFontObject(ns.font)
    c.noArt:SetPoint("BOTTOM", 0, 6); c.noArt:SetText(ns.Gray("(map art not available for this zone)")); c.noArt:Hide()
    c.you = CreateFrame("Frame", nil, canvas)
    c.you:SetSize(12, 12); c.you:SetFrameLevel(canvas:GetFrameLevel() + 40)
    local yr = c.you:CreateTexture(nil, "ARTWORK"); yr:SetAllPoints(); yr:SetTexture(MASK); yr:SetVertexColor(0, 0, 0, 1)
    local yd = c.you:CreateTexture(nil, "OVERLAY"); yd:SetPoint("TOPLEFT", 2, -2); yd:SetPoint("BOTTOMRIGHT", -2, 2)
    yd:SetTexture(MASK); yd:SetVertexColor(1, 1, 1, 1)
    c.you:Hide()
    mm.cards[i] = c
    return c
end

local function drawArt(c)
    for _, t in ipairs(c.tiles) do t:Hide() end
    for _, t in ipairs(c.overlays or {}) do t:Hide() end
    local W, H = MAP_W - 2, MAP_H
    local layers = C_Map and C_Map.GetMapArtLayers and C_Map.GetMapArtLayers(c.map)
    local L = layers and layers[1]
    local tex = L and C_Map.GetMapArtLayerTextures and C_Map.GetMapArtLayerTextures(c.map, 1)
    if not (L and tex and #tex > 0 and (L.layerWidth or 0) > 0) then c.noArt:Show(); return end
    c.noArt:Hide()
    local cols = math.max(1, math.ceil(L.layerWidth / L.tileWidth))
    local sx, sy = W / L.layerWidth, H / L.layerHeight
    for i, fileID in ipairs(tex) do
        local t = c.tiles[i]
        if not t then t = c.canvas:CreateTexture(nil, "BACKGROUND"); c.tiles[i] = t end
        t:ClearAllPoints()
        t:SetTexture(fileID)
        t:SetSize(L.tileWidth * sx, L.tileHeight * sy)
        t:SetPoint("TOPLEFT", c.canvas, "TOPLEFT", ((i - 1) % cols) * L.tileWidth * sx, -math.floor((i - 1) / cols) * L.tileHeight * sy)
        t:Show()
    end
    -- fill in the whole zone: every overlay, explored or not
    c.overlays = c.overlays or {}
    ns.DrawMapOverlays(c.canvas, c.overlays, c.map, W, H, L.layerWidth, L.layerHeight, 1, 1)
end

local function getPin(c, i)
    local p = c.pins[i]
    if not p then
        p = CreateFrame("Button", nil, c.canvas)
        p.ring = p:CreateTexture(nil, "ARTWORK"); p.ring:SetAllPoints(); p.ring:SetTexture(MASK); p.ring:SetVertexColor(0, 0, 0, 1)
        p.dot = p:CreateTexture(nil, "OVERLAY"); p.dot:SetPoint("TOPLEFT", 1, -1); p.dot:SetPoint("BOTTOMRIGHT", -1, 1); p.dot:SetTexture(MASK)
        p.sym = p:CreateTexture(nil, "OVERLAY", nil, 2); p.sym:SetAllPoints()   -- the source's ring-and-icon marker
        p.halo = p:CreateTexture(nil, "OVERLAY", nil, 3)
        p.halo:SetTexture("Interface\\AddOns\\Supplyline\\Media\\UI\\PulseRing")
        p.halo:SetPoint("TOPLEFT", -4, 4); p.halo:SetPoint("BOTTOMRIGHT", 4, -4)
        p.halo:SetVertexColor(ns.T.accent[1], ns.T.accent[2], ns.T.accent[3], 0.9)
        p.halo:Hide()
        p.card = c
        p:SetScript("OnEnter", pinEnter)
        p:SetScript("OnLeave", function(self) if self.halo then self.halo:Hide() end; setDotLift(self, false); ns.HidePinTip() end)
        p:SetScript("OnClick", pinClick)
        c.pins[i] = p
    end
    return p
end

-- pins, route lines and "you" for one card
local function drawPins(c)
    for _, p in ipairs(c.pins) do p:SetScript("OnUpdate", nil); if p.restLevel then p:SetFrameLevel(p.restLevel) end; p.lift, p.liftOn, p.restLevel = 1, false, nil; if p.halo then p.halo:Hide() end; p:Hide() end
    for _, l in ipairs(c.lines) do l:Hide() end
    local W, H = MAP_W - 2, MAP_H
    local n = 0
    local function place(x, y, color, size, alpha, name, info, level, key)
        if n >= PIN_CAP then return end
        n = n + 1
        local p = getPin(c, n)
        p:ClearAllPoints()
        -- a source gets its marker (ring and icon in its colour) on a dark disc, a little bigger so the icon
        -- reads; everything else (you, your loot, route nodes) stays a plain dot
        local marker = key and ns.PIN_COLOR[ns.PinKind(key)] and true or false
        if marker then size = size + 5 end
        p.baseSize = size; if p.restLevel then p:SetFrameLevel(p.restLevel) end; p.lift, p.liftOn, p.restLevel = 1, false, nil; p:SetSize(size, size)
        if marker then
            p.sym:SetTexture("Interface\\AddOns\\Supplyline\\Media\\Markers\\Key_" .. ns.MarkerKey(key))
            p.sym:SetVertexColor(color[1], color[2], color[3], 1)
            p.sym:Show()
            p.dot:SetVertexColor(0.08, 0.09, 0.11, 1)
        else
            p.sym:Hide()
            p.dot:SetVertexColor(color[1], color[2], color[3], 1)
        end
        p:SetPoint("CENTER", c.canvas, "TOPLEFT", x * W, -y * H)
        p:SetAlpha(alpha)
        p:SetFrameLevel(c.canvas:GetFrameLevel() + level)
        p.x, p.y, p.name, p.info = x, y, name, info
        p:Show()
    end
    local focus = mm.focus
    local function draw(e, focused)
        local packed = e.spawns and e.spawns[c.map]
        if type(packed) ~= "string" then return end
        local color = colorFor(e.key)
        local size = focused and 12 or (focus and 6 or 9)
        local alpha = (focus and not focused) and 0.45 or 1
        local info = plain(e.text)
        for _, pt in ipairs(ns.DecodePoints(packed)) do place(pt[1], pt[2], color, size, alpha, e.name, info, focused and 20 or 5, e.sym or e.key or e.kind) end
    end
    -- draw the focused source first so PIN_CAP never drops it in dense zones (it still sits on top via FrameLevel 20)
    if focus then draw(focus, true) end
    for _, e in ipairs(mm.entries) do if e ~= focus then draw(e, false) end end

    -- the active farming route on this map
    local R = ns.Route and ns.Route.active
    if R and R.map == c.map then
        local cnt = #R.nodes
        for i, nd in ipairs(R.nodes) do
            local nx = R.nodes[i % cnt + 1]
            local l = c.lines[i]
            if not l then l = c.canvas:CreateLine(nil, "ARTWORK"); l:SetThickness(2); c.lines[i] = l end
            l:SetColorTexture(ns.T.accent[1], ns.T.accent[2], ns.T.accent[3], 0.85)
            l:SetStartPoint("TOPLEFT", c.canvas, nd.x * W, -nd.y * H)
            l:SetEndPoint("TOPLEFT", c.canvas, nx.x * W, -nx.y * H)
            l:Show()
        end
        -- a combo route marks each stop: ore cyan, herbs emerald
        if R.combo and ns.Route.NodeColor then
            for _, nd in ipairs(R.nodes) do
                place(nd.x, nd.y, ns.Route.NodeColor(R, nd.kind), 6, 0.95, nd.name or "Node", nd.kind == "herb" and "Herb on the combo route" or "Ore on the combo route", 20)
            end
        end
        local tg = R.nodes[R.idx]
        if tg then place(tg.x, tg.y, { 1, 1, 1 }, 12, 1, "Next: " .. (tg.name or "node"), "Farming route target", 30) end
    end
    c.drawn = true
end

local function updateYou(c)
    local pmap = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player")
    local x, y
    if pmap == c.map and C_Map.GetPlayerMapPosition then
        local pos = C_Map.GetPlayerMapPosition(c.map, "player")
        if pos then x, y = pos:GetXY() end
    end
    if x and y and x > 0 then
        c.you:ClearAllPoints(); c.you:SetPoint("CENTER", c.canvas, "TOPLEFT", x * (MAP_W - 2), -y * MAP_H); c.you:Show()
    else
        c.you:Hide()
    end
end

----------------------------------------------------------------------------------------------------
-- farm boxes
----------------------------------------------------------------------------------------------------
local function canFarm(map)
    local id = mm.itemID
    return id and ns.Route and ns.Route.CanFarm(id, map)
end

function mm:RefreshFarm()
    local R = ns.Route and ns.Route.active
    for _, c in ipairs(self.cards) do
        if c.frame:IsShown() and c.map then
            local ok = canFarm(c.map)
            c.farm:SetShown(ok); c.farmLabel:SetShown(ok)
            local on = ok and R and R.map == c.map and R.item == self.itemID
            c.farm:SetChecked(on)
            c.farmLabel:SetText(on and ns.Accent("Farming here") or ns.Gray("Farm here"))
            c.zone:ClearAllPoints()
            if ok then c.zone:SetPoint("LEFT", c.farmLabel, "RIGHT", 10, 0) else c.zone:SetPoint("TOPLEFT", c.frame, "TOPLEFT", 0, -7) end
        end
    end
end

function mm:ToggleFarm(c)
    if c.farm.checked then
        ns.Route.Stop()
    else
        ns.Route.Start(self.itemID, c.map)
    end
    self:RefreshFarm()
end

----------------------------------------------------------------------------------------------------
-- layout and scrolling
----------------------------------------------------------------------------------------------------
local function cardStep() return CARD_HEAD + MAP_H + 2 + CARD_GAP end

-- draw only the maps that are on screen (or about to be)
local function renderVisible()
    local top = mm.pos or 0
    local h = mm.scroll:GetHeight() or 0
    if h <= 0 then h = 450 end
    local step = cardStep()
    for i, c in ipairs(mm.cards) do
        if c.frame:IsShown() then
            local y0 = (i - 1) * step
            local visible = y0 + step > top - step and y0 < top + h + step
            if visible and not c.drawn then drawArt(c); drawPins(c) end
            if visible then updateYou(c) end
        end
    end
end

local function setScroll(v)
    local maxv = math.max(0, (mm.contentH or 0) - (mm.scroll:GetHeight() or 0))
    v = math.max(0, math.min(maxv, v or 0))
    mm.pos = v
    mm.scroll:SetVerticalScroll(v)
    mm.bar:SetMinMaxValues(0, maxv)
    mm.bar:SetShown(maxv > 0)
    if math.abs((mm.bar:GetValue() or 0) - v) > 0.5 then mm.bar:SetValue(v) end
    renderVisible()
end

function mm:ScrollToZone(map)
    for i, m in ipairs(self.zones) do
        if m == map then setScroll((i - 1) * cardStep()); return end
    end
end

-- zone order: where the focused source is, your zone first, then by number of spots
local function zoneOrder(entries, focus)
    local counts, fcounts = {}, {}
    for _, e in ipairs(entries) do
        for map, packed in pairs(e.spawns or {}) do
            local n = npoints(packed)
            if n > 0 or e.zoneWide then      -- fishing: the whole zone counts, even with no marked spots
                counts[map] = (counts[map] or 0) + n
                if e == focus then fcounts[map] = n end
            end
        end
    end
    local maps = {}
    for map in pairs(counts) do maps[#maps + 1] = map end
    local pmap = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player")
    table.sort(maps, function(a, b)
        local fa, fb = fcounts[a] or 0, fcounts[b] or 0
        if (fa > 0) ~= (fb > 0) then return fa > 0 end
        if (a == pmap) ~= (b == pmap) then return a == pmap end
        if counts[a] ~= counts[b] then return counts[a] > counts[b] end
        return ns.ZoneName(a) < ns.ZoneName(b)
    end)
    return maps, counts
end

local function zoneInfoText(map, count)
    local bits = { count > 0 and ns.Gray(count .. (count == 1 and " spot" or " spots")) or ns.Gray("Open water anywhere in the zone") }
    local warn = ns.Route and ns.Route.ZoneWarn and ns.Route.ZoneWarn(map)
    if warn then bits[#bits + 1] = warn end
    return table.concat(bits, ns.Gray("   -   "))
end

function mm:Layout(maps, counts)
    self.zones = maps
    local step = cardStep()
    for i, map in ipairs(maps) do
        local c = self.cards[i] or newCard(i)
        c.map = map
        c.drawn = false
        c.frame:ClearAllPoints()
        c.frame:SetPoint("TOPLEFT", self.content, "TOPLEFT", 0, -(i - 1) * step)
        local rec = map == self.rec
        c.zone:SetText(ns.Color(ns.ZONE_HEX or "ff00cfff", ns.ZoneName(map)))
        c.rec:SetText(rec and ns.Color("ffffcc33", "Recommended") or "")
        -- the recommended map says why, first thing on its second line
        local why = rec and ns.RecommendReason and ns.RecommendReason(mm.itemID, map, counts)
        c.info:SetText((why and (why .. ns.Gray("   -   ")) or "") .. zoneInfoText(map, counts and counts[map] or 0))
        -- recommended: cyan frame around the map; the rest grey
        local e = rec and ns.T.accent or ns.T.border
        c.border:SetBackdropBorderColor(e[1], e[2], e[3], 1)
        c.recGlow:SetShown(rec)
        c.frame:Show()
    end
    for i = #maps + 1, #self.cards do self.cards[i].frame:Hide(); self.cards[i].map = nil end
    self.contentH = math.max(1, #maps * step - CARD_GAP)
    self.content:SetHeight(self.contentH)
    self.title:SetText(#maps > 0 and (ns.Accent(#maps .. (#maps == 1 and " zone" or " zones")) ..
        ns.Gray(#maps > 1 and "  -  Scroll for every map" or "")) or "")
    self.msg:SetShown(#maps == 0)
    self:RefreshFarm()
end

----------------------------------------------------------------------------------------------------
-- public API (used by the browser and routes)
----------------------------------------------------------------------------------------------------
-- entries: list of { key, name, text, spawns }; focus: one of them (or nil); itemID: what a route would farm
function mm:Show(entries, focus, emptyText, itemID, recMap)
    if not self.frame then return end
    if recMap ~= nil or itemID ~= nil then self.rec = recMap or nil end
    self.entries = entries or {}
    self.focus = focus
    if itemID ~= nil then self.itemID = itemID end
    if focus and not next(focus.spawns or {}) then
        self:Layout({}, {})
        self.msg:SetText(ns.Accent(focus.name or "") .. "\n" .. (focus.where and (focus.where .. "\n") or "") ..
            ns.Gray("No outdoor map position known - it is inside a dungeon or raid, or has not been recorded yet."))
        self.foot:SetText("")
        return
    end
    local maps, counts = zoneOrder(self.entries, focus)
    -- the zone we recommend goes first (unless you clicked a source - then its zones lead)
    if self.rec and not focus then
        for i, m in ipairs(maps) do
            if m == self.rec then table.remove(maps, i); table.insert(maps, 1, m); break end
        end
    end
    -- nothing to show: your farming route's zone, with its loop
    local R = ns.Route and ns.Route.active
    if #maps == 0 and R then maps = { R.map }; counts = { [R.map] = #R.nodes } end
    self:Layout(maps, counts)
    self.msg:SetText(emptyText or ns.Gray("Pick a reagent, pattern or zone to see where it is."))
    if focus then
        local here = 0
        for _, packed in pairs(focus.spawns or {}) do here = here + npoints(packed) end
        self.foot:SetText(ns.Accent(focus.name or "") .. ns.Gray(string.format("  %d spot%s", here, here == 1 and "" or "s")) ..
            (focus.text and ("   " .. plain(focus.text)) or ""))
    else
        self.foot:SetText(#maps > 0 and ns.Gray("Click a source in the details to highlight it. Click a dot for a waypoint.") or "")
    end
    setScroll(0)
    if ns.RefreshPins then ns.RefreshPins() end   -- the world map shows the same dots
end

-- one zone with ready-made pins (Zones view)
function mm:ShowZone(mapID, entries)
    if not self.frame then return end
    self.entries, self.focus, self.itemID = entries or {}, nil, nil
    local n = 0
    for _, e in ipairs(self.entries) do n = n + npoints(e.spawns and e.spawns[mapID]) end
    self:Layout({ mapID }, { [mapID] = n })
    self.foot:SetText(ns.Gray("Everything farmable in this zone. Click a dot for a waypoint."))
    setScroll(0)
end

-- route changed: redraw the maps it touches, and the farm boxes
-- a waypoint was just set: if that spot is a pin on a map showing here, drop the pin into place
-- with a ripple behind it (one-shot native animations; nothing runs afterwards)
function mm:DropAt(mapID, x, y)
    if not (self.frame and self.frame:IsVisible() and mapID and x and y) then return end
    for _, c in ipairs(self.cards) do
        if c.map == mapID and c.frame and c.frame:IsVisible() then
            local best, bd
            for _, p in ipairs(c.pins) do
                if p:IsShown() and p.x then
                    local d = (p.x - x) ^ 2 + (p.y - y) ^ 2
                    if not bd or d < bd then best, bd = p, d end
                end
            end
            if best and bd < 0.002 ^ 2 then
                ns.PinDrop(best, 10, 0.22)
                c.ripple = c.ripple or ns.MakeRipple(c.canvas, "OVERLAY", 7)
                c.ripple:Fire(best, 30)
            end
            return
        end
    end
end

function mm:Redraw()
    if not self.frame then return end
    local R = ns.Route and ns.Route.active
    for _, c in ipairs(self.cards) do
        if c.frame:IsShown() and c.drawn and (c.hadRoute or (R and R.map == c.map)) then
            drawPins(c)
            c.hadRoute = R and R.map == c.map
        end
    end
    self:RefreshFarm()
end

-- kept for older callers: step to the next / previous zone
function mm:Step(dir)
    setScroll((self.pos or 0) + dir * cardStep())
end
mm.mapID = nil

----------------------------------------------------------------------------------------------------
-- frame
----------------------------------------------------------------------------------------------------
function ns.CreateMiniMap(parent, w, h)
    MAP_W, MAP_H = (w or MAP_W) - 14, math.floor(((w or MAP_W) - 14) * 2 / 3)   -- room for the scrollbar
    local fr = CreateFrame("Frame", nil, parent)
    fr:SetSize(MAP_W + 14, (h or MAP_H) + 120)
    mm.frame = fr

    mm.title = fr:CreateFontString(nil, "OVERLAY"); mm.title:SetFontObject(ns.font)
    mm.title:SetPoint("TOPLEFT", 0, -3)
    mm.wp = ns.FlatButton(fr, "Waypoint to nearest", 150, 22, function()
        local e = mm.focus
        local spawns = e and e.spawns
        if not spawns then
            spawns = {}
            for _, x in ipairs(mm.entries) do for m, p in pairs(x.spawns or {}) do spawns[m] = (spawns[m] or "") .. p end end
        end
        local map, x, y = ns.NearestPoint(spawns)
        if map then ns.SetWaypoint(map, x, y, e and e.name or "Supplyline") else ns.Print("No map position known.") end
    end)
    mm.wp:SetPoint("TOPRIGHT", 0, 0)

    local scroll = CreateFrame("ScrollFrame", nil, fr)
    scroll:SetPoint("TOPLEFT", 0, -30)
    scroll:SetPoint("BOTTOMRIGHT", -14, 44)
    local content = CreateFrame("Frame", nil, scroll)
    content:SetSize(MAP_W, 10)
    scroll:SetScrollChild(content)
    mm.scroll, mm.content = scroll, content
    -- the window can be resized: keep the scroll range right for the new height
    fr:HookScript("OnSizeChanged", function() if mm.bar then setScroll(mm.pos or 0) end end)
    scroll:EnableMouseWheel(true)
    scroll:SetScript("OnMouseWheel", function(_, delta) setScroll((mm.pos or 0) - delta * 120) end)

    -- the same pill scrollbar as the rest of the window
    local bar = ns.Scrollbar(fr, function(v) if math.abs((mm.pos or 0) - v) > 0.5 then setScroll(v) end end, 8)
    bar:SetPoint("TOPRIGHT", 0, -30); bar:SetPoint("BOTTOMRIGHT", 0, 44)
    mm.bar = bar

    mm.msg = fr:CreateFontString(nil, "OVERLAY"); mm.msg:SetFontObject(ns.font)
    mm.msg:SetPoint("CENTER", scroll, "CENTER", 0, 0); mm.msg:SetWidth(MAP_W - 60)
    mm.msg:SetJustifyH("CENTER"); mm.msg:SetWordWrap(true)

    mm.foot = fr:CreateFontString(nil, "OVERLAY"); mm.foot:SetFontObject(ns.font)
    mm.foot:SetJustifyH("LEFT"); mm.foot:SetWordWrap(false)

    -- the key: each source's ring shape in its colour with its symbol inside, as on the map pins.
    -- Entries flow left to right and wrap onto a new line, so a label is never cut off.
    local legend = CreateFrame("Frame", nil, fr)
    legend:SetPoint("BOTTOMLEFT", 0, 2); legend:SetPoint("RIGHT", fr, "RIGHT", 0, 0); legend:SetHeight(18)
    -- the hint line sits on top of the legend, and the maps end above the hint, however many lines the legend takes
    mm.foot:SetPoint("BOTTOMLEFT", legend, "TOPLEFT", 0, 5); mm.foot:SetPoint("RIGHT", fr, "RIGHT", 0, 0)
    scroll:ClearAllPoints()
    scroll:SetPoint("TOPLEFT", 0, -30)
    scroll:SetPoint("RIGHT", fr, "RIGHT", -14, 0)
    scroll:SetPoint("BOTTOM", mm.foot, "TOP", 0, 6)
    if mm.bar then mm.bar:ClearAllPoints(); mm.bar:SetPoint("TOPRIGHT", fr, "TOPRIGHT", 0, -30); mm.bar:SetPoint("BOTTOM", mm.foot, "TOP", 0, 6) end
    local C = ns.PIN_COLOR
    local ICON, ROW = 16, 20
    local entries = {}
    local function entry(key, label, gray, help)
        local e = CreateFrame("Frame", nil, legend)
        e:SetHeight(ROW)
        local ring = e:CreateTexture(nil, "ARTWORK")
        ring:SetSize(ICON, ICON); ring:SetPoint("LEFT", 0, 0)
        if key == "cooldown" then
            -- an example respawning pin: grey ring and icon, cyan arc part way round (a fixed picture)
            ring:SetTexture("Interface\\AddOns\\Supplyline\\Media\\Markers\\KeyCooldown"); ring:SetVertexColor(1, 1, 1, 1)
        elseif key then
            local c = C[ns.PinKind(key)]
            ring:SetTexture(ns.PinRing(key)); ring:SetVertexColor(c[1], c[2], c[3], 1)
            local sym = e:CreateTexture(nil, "OVERLAY")
            sym:SetSize(9, 9); sym:SetPoint("CENTER", ring, "CENTER")
            sym:SetTexture(ns.PinSymbol(key)); sym:SetVertexColor(c[1], c[2], c[3], 1)
        else
            -- you, and the next node of your route: a plain white dot
            ring:SetTexture("Interface\\CHARACTERFRAME\\TempPortraitAlphaMask"); ring:SetSize(10, 10)
            ring:ClearAllPoints(); ring:SetPoint("LEFT", 3, 0)
            ring:SetVertexColor(1, 1, 1, 1)
        end
        local fs = e:CreateFontString(nil, "OVERLAY"); fs:SetFontObject(ns.font)
        fs:SetPoint("LEFT", ICON + 5, 0); fs:SetWordWrap(false)
        fs:SetText(gray and ns.Gray(label) or label)
        e.fs = fs
        if help then
            -- a small "?" after the label; hovering the entry explains it
            local q = CreateFrame("Frame", nil, e)
            q:SetSize(13, 13); q:SetPoint("LEFT", fs, "RIGHT", 5, 0)
            local qb = q:CreateTexture(nil, "ARTWORK"); qb:SetAllPoints()
            qb:SetTexture("Interface\\CHARACTERFRAME\\TempPortraitAlphaMask"); qb:SetVertexColor(0.16, 0.18, 0.21, 1)
            local qt = q:CreateFontString(nil, "OVERLAY"); qt:SetFontObject(ns.fontMicro or ns.font)
            qt:SetPoint("CENTER", 0, 0); qt:SetText("?"); qt:SetTextColor(ns.T.accent[1], ns.T.accent[2], ns.T.accent[3])
            e.extraW = 18
            e:EnableMouse(true)
            e:SetScript("OnEnter", function(self)
                qb:SetVertexColor(ns.T.accent[1] * 0.35, ns.T.accent[2] * 0.35, ns.T.accent[3] * 0.35, 1)
                ns.ShowPinTip(self, "ANCHOR_TOP", ns.T.accent, help)
            end)
            e:SetScript("OnLeave", function()
                qb:SetVertexColor(0.16, 0.18, 0.21, 1)
                ns.HidePinTip()
            end)
        end
        entries[#entries + 1] = e
    end
    entry("ore", "Ore"); entry("herb", "Herbs"); entry("mobs", "Drops"); entry("skin", "Skinning")
    entry("vend", "Vendors and trainers"); entry("fish", "Fishing"); entry(nil, "You and the next node", true)
    entry("cooldown", "Respawning (estimate)", false, {
        { text = "Respawning (estimate)", color = ns.T.accent },
        { text = "After you gather a node, its pin on the world map turns grey. A cyan ring fills as it respawns, and a ~ timer counts down." },
        { text = "The time is only an estimate. WoW doesn't publish respawn times, so Supplyline counts from when you gathered it, using your Respawn Time in Route Options." },
        { text = "A node often comes back at a different spot in the zone. When a timer reaches zero, that exact spot may still be empty.", color = { 0.62, 0.64, 0.68 } },
    })
    local function flow()
        local w = legend:GetWidth() or 0
        if w < 40 then return end
        local x, row = 0, 0
        for _, e in ipairs(entries) do
            local ew = ICON + 5 + math.ceil(e.fs:GetStringWidth() or 40) + (e.extraW or 0)
            if x > 0 and x + ew > w then x, row = 0, row + 1 end
            e:SetWidth(ew)
            e:ClearAllPoints(); e:SetPoint("TOPLEFT", legend, "TOPLEFT", x, -row * ROW)
            x = x + ew + 14
        end
        legend:SetHeight((row + 1) * ROW)
    end
    mm.legendEntries = entries
    legend:SetScript("OnSizeChanged", flow)
    legend:SetScript("OnShow", flow)
    flow()

    -- keep "you are here" current on the visible maps
    local acc = 0
    fr:SetScript("OnUpdate", function(_, el)
        acc = acc + el
        if acc < 1 then return end
        acc = 0
        if not fr:IsVisible() then return end
        local top, hh, step = mm.pos or 0, scroll:GetHeight() or 0, cardStep()
        for i, c in ipairs(mm.cards) do
            local y0 = (i - 1) * step
            if c.frame:IsShown() and y0 + step > top and y0 < top + hh then updateYou(c) end
        end
    end)
    mm:Layout({}, {})
    mm.msg:SetText(ns.Gray("Pick a reagent, pattern or zone to see where it is."))
    return fr
end

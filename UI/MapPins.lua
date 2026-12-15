-- Supplyline - world map pins (MapCanvas data provider).
local _, ns = ...

local TEMPLATE = "SupplylineWorldMapPinTemplate"
local KIND_COLOR = {
    nodes   = { 0.133, 0.773, 0.369 },  -- gather   #22C55E
    mobs    = { 0.937, 0.267, 0.267 },  -- drops    #EF4444
    skin    = { 0.976, 0.451, 0.086 },  -- skinning #F97316
    vend    = { 0.961, 0.620, 0.043 },  -- vendors  #F59E0B
    fish    = { 0.231, 0.510, 0.965 },  -- fishing  #3B82F6
    learned = { 0.80, 0.40, 1.00 },  -- your own loot spots
}
local KIND_TEXT = { nodes = "Gather", mobs = "Drop", skin = "Skin", vend = "Vendor", fish = "Fishing", learned = "Your loot" }
ns.PIN_COLOR = KIND_COLOR

SupplylinePinMixin = CreateFromMixins(MapCanvasPinMixin)

-- teardrop pin: a dark slate teardrop (#14171C) with a cool-grey rim (#8A94A6) whose tip points at the spot;
-- in its round head, the source's tactile marker: its ring shape with its icon inside (leaf and pickaxe,
-- crossed swords, claw marks, stamped coin, fishhook), in the source's colour - the same marker as the map
-- key. The item itself is in the tooltip.
-- The pin frame is twice the teardrop's height with the tip at its centre (map pins are placed by their
-- centre), and only the top half takes the mouse.
local TD = "Interface\\AddOns\\Supplyline\\Media\\Markers\\Teardrop"
local TD_GLOW = "Interface\\AddOns\\Supplyline\\Media\\Markers\\TeardropGlow"
local TD_V = 156 / 256         -- the teardrop fills the top 156 of the image's 256 rows
local TD_HEAD = 62 / 156       -- centre of the round head, from the top, as a share of the teardrop's height
local TD_ASPECT = 1.22         -- height / width

function SupplylinePinMixin:OnLoad()
    if self.icon then return end
    self:SetScalingLimits(1, 1.0, 1.25)
    self:UseFrameLevelType("PIN_FRAME_LEVEL_AREA_POI")
    local DOT = "Interface\\CHARACTERFRAME\\TempPortraitAlphaMask"
    self.focusRing = self:CreateTexture(nil, "BACKGROUND", nil, -2)
    self.focusRing:SetTexture(TD_GLOW); self.focusRing:SetTexCoord(0, 1, 0, TD_V)
    self.focusRing:SetVertexColor(ns.T.accent[1], ns.T.accent[2], ns.T.accent[3], 0.9)
    self.focusRing:Hide()
    self.drop = self:CreateTexture(nil, "BACKGROUND", nil, 0)
    self.drop:SetTexture(TD); self.drop:SetTexCoord(0, 1, 0, TD_V)
    self.drop:SetPoint("BOTTOM", self, "CENTER", 0, 0)            -- the tip sits exactly on the spot
    self.well = CreateFrame("Frame", nil, self)                   -- the round head, for anchoring
    self.bg = self:CreateTexture(nil, "ARTWORK", nil, 0)          -- the source's ring shape
    self.bg:SetPoint("CENTER", self.well, "CENTER")
    self.icon = self:CreateTexture(nil, "ARTWORK", nil, 1)        -- the source's symbol inside its ring
    self.icon:SetPoint("CENTER", self.well, "CENTER")
    self.halo = self:CreateTexture(nil, "OVERLAY", nil, 3)
    self.halo:SetTexture(TD_GLOW); self.halo:SetTexCoord(0, 1, 0, TD_V)
    self.halo:SetVertexColor(1, 1, 1, 0.65)
    self.halo:Hide()
    -- cluster count: a crisp pill at the top-right of the head
    self.clusterFrame = CreateFrame("Frame", nil, self)
    self.clusterFrame:SetHeight(17)
    self.clusterFrame:SetPoint("CENTER", self.well, "TOPRIGHT", 1, -1)
    self.clusterFrame:SetFrameLevel(self:GetFrameLevel() + 4)
    self.clusterPill = ns.BorderPill(self.clusterFrame, "OVERLAY", 1):Follow(self.clusterFrame)
    self.clusterPill:SetFill(0.04, 0.05, 0.07)
    self.clusterText = self.clusterFrame:CreateFontString(nil, "OVERLAY", nil, 4)
    self.clusterText:SetFontObject(ns.font)
    self.clusterText:SetPoint("CENTER", 0, 0)
    self.clusterText:SetTextColor(1, 1, 1); self.clusterText:SetShadowOffset(0, 0)
    self.clusterFrame:Hide()
    -- completed: the ready-check tick (the Teacin font has no check mark glyph)
    self.check = self:CreateTexture(nil, "OVERLAY", nil, 4)
    self.check:SetTexture("Interface\\AddOns\\Supplyline\\Media\\Markers\\Check")
    self.check:SetSize(14, 14)
    self.check:SetPoint("CENTER", self.well, "TOPRIGHT", -1, -1)
    self.check:Hide()
    -- respawn cooldown: a cyan arc that fills round the ring (the game animates it) and a time pill
    local okCD, cd = pcall(CreateFrame, "Cooldown", nil, self, "CooldownFrameTemplate")
    if okCD and cd then
        cd:SetAllPoints(self.well)
        if cd.SetSwipeTexture then cd:SetSwipeTexture("Interface\\AddOns\\Supplyline\\Media\\Markers\\ProgressRing") end
        if cd.SetSwipeColor then cd:SetSwipeColor(ns.T.accent[1], ns.T.accent[2], ns.T.accent[3], 1) end
        if cd.SetReverse then cd:SetReverse(true) end               -- the filled part is the time already passed
        if cd.SetDrawEdge then cd:SetDrawEdge(false) end
        if cd.SetDrawBling then cd:SetDrawBling(false) end
        if cd.SetHideCountdownNumbers then cd:SetHideCountdownNumbers(true) end
        if cd.EnableMouse then cd:EnableMouse(false) end
        cd:Hide()
        self.cd = cd
    end
    self.cdFrame = CreateFrame("Frame", nil, self)
    self.cdFrame:SetHeight(14)
    self.cdFrame:SetPoint("LEFT", self.well, "RIGHT", -5, -math.floor(self.well:GetHeight() * 0.18))
    self.cdFrame:SetFrameLevel(self:GetFrameLevel() + 5)
    self.cdPill = ns.BorderPill(self.cdFrame, "OVERLAY", 1):Follow(self.cdFrame)
    self.cdPill:SetFill(0.04, 0.05, 0.07)
    self.cdPill:SetEdge(ns.T.accent[1], ns.T.accent[2], ns.T.accent[3], 1)
    self.cdText = self.cdFrame:CreateFontString(nil, "OVERLAY", nil, 4)
    self.cdText:SetFontObject(ns.fontMicro or ns.font)
    self.cdText:SetPoint("CENTER", 0, 0)
    self.cdText:SetTextColor(ns.T.accent[1], ns.T.accent[2], ns.T.accent[3]); self.cdText:SetShadowOffset(0, 0)
    self.cdFrame:Hide()
end

-- pins showing a respawn timer; one shared once-a-second ticker runs only while there are any
local cdPins, cdTicker = {}, nil
local function cdText(left) return string.format("%dm %02ds", math.floor(left / 60), math.floor(left % 60)) end
local function cdPillText(left) return "~" .. cdText(left) end      -- "~" marks it as an estimate
local function cdTick()
    local t = GetTime()
    for pin in pairs(cdPins) do
        local left = (pin.cdEnd or 0) - t
        if left <= 0 or not pin.info then pin:ClearCooldown()
        else
            pin.cdText:SetText(cdPillText(left))
            pin.cdFrame:SetWidth(math.max(34, math.ceil(pin.cdText:GetStringWidth() or 30) + 10))
        end
    end
    if not next(cdPins) and cdTicker then cdTicker:Cancel(); cdTicker = nil end
end

function SupplylinePinMixin:ClearCooldown()
    cdPins[self] = nil
    self.cdEnd = nil
    if self.cd then self.cd:Hide() end
    if self.cdFrame then self.cdFrame:Hide() end
    local info = self.info
    if info and not info.done then
        local c = KIND_COLOR[info.kind] or KIND_COLOR.nodes
        self.bg:SetVertexColor(c[1], c[2], c[3], 1)
        self.icon:SetVertexColor(c[1], c[2], c[3], 1)
    end
end

function SupplylinePinMixin:ShowCooldown(left, total)
    self.bg:SetVertexColor(0.42, 0.44, 0.47, 1)                  -- greyed ring and icon while it respawns
    self.icon:SetVertexColor(0.55, 0.57, 0.60, 1)
    local t = GetTime()
    self.cdEnd = t + left
    if self.cd then
        self.cd:SetCooldown(t - (total - left), total)
        self.cd:Show()
    end
    self.cdFrame:ClearAllPoints()
    self.cdFrame:SetPoint("LEFT", self.well, "RIGHT", -5, -math.floor((self.headSize or 24) * 0.18))
    self.cdText:SetText(cdPillText(left))
    self.cdFrame:SetWidth(math.max(34, math.ceil(self.cdText:GetStringWidth() or 30) + 10))
    self.cdFrame:Show()
    cdPins[self] = true
    if SupplylineDB and not SupplylineDB.respawnNoticeSeen then
        SupplylineDB.respawnNoticeSeen = true
        ns.Print("Respawn timers on map pins are estimates, counted from when you gathered the node. WoW doesn't publish real respawn times, and a node often comes back at a different spot in the zone, so a pin can reach zero and still be empty. Set the estimate in Route Options.")
    end
    if not cdTicker and C_Timer and C_Timer.NewTicker then cdTicker = C_Timer.NewTicker(1, cdTick) end
end

function SupplylinePinMixin:OnAcquired(info)
    if not self.icon then self:OnLoad() end
    self.info = info
    local baseSize = (SupplylineDB and SupplylineDB.pins.size) or 36
    local isCluster = info.clusterCount and info.clusterCount > 1
    local size = isCluster and (baseSize + 4) or baseSize
    local h = math.floor(size * TD_ASPECT)
    self:SetSize(size, h * 2)
    if self.SetHitRectInsets then self:SetHitRectInsets(0, 0, 0, h) end   -- only the teardrop takes the mouse
    self.focusRing:ClearAllPoints(); self.focusRing:SetPoint("CENTER", self.drop, "CENTER")
    self.halo:ClearAllPoints(); self.halo:SetPoint("CENTER", self.drop, "CENTER")
    self.baseSize = size
    self.lift, self.liftOn, self.liftT = 1, false, 1
    self:SetScript("OnUpdate", nil)
    self:LayoutLift()
    local head = self.headSize

    local c = KIND_COLOR[info.kind] or KIND_COLOR.nodes
    local isDone = info.done and true or false
    self.bg:SetTexture(ns.PinRing(info.kind))
    if isDone then self.bg:SetVertexColor(0.45, 0.45, 0.48, 1)
    else self.bg:SetVertexColor(c[1], c[2], c[3], 1) end
    self.icon:SetTexture(ns.PinSymbol(info.sym or info.kind))
    if isDone then self.icon:SetVertexColor(0.45, 0.45, 0.48, 1)
    else self.icon:SetVertexColor(c[1], c[2], c[3], 1) end
    self.focusRing:SetShown(info.focused and not isDone)

    if isCluster then
        self.check:Hide()
        self.clusterText:SetText("×" .. info.clusterCount)
        self.clusterFrame:SetWidth(math.max(26, math.ceil(self.clusterText:GetStringWidth() or 18) + 12))
        self.clusterPill:SetEdge(0.541, 0.580, 0.651, 1)           -- #8A94A6, like the teardrop's rim
        self.clusterFrame:Show()
    else
        self.clusterFrame:Hide()
        self.check:SetShown(isDone)
    end
    self:ClearCooldown()
    if not isCluster and not isDone and info.kind == "nodes" and ns.Route and ns.Route.Cooldown then
        local map = self.GetMap and self:GetMap()
        local mapID = map and map.GetMapID and map:GetMapID()
        local left, total = ns.Route.Cooldown(mapID, info.x, info.y)
        if left then self:ShowCooldown(left, total) end
    end
    self:SetPosition(info.x, info.y)
    self:Show()
end

-- sizes every layer from baseSize x lift, growing upward so the tip stays on the spot
function SupplylinePinMixin:LayoutLift()
    local size = math.floor(self.baseSize * self.lift + 0.5)
    local h = math.floor(size * TD_ASPECT)
    self.drop:SetSize(size, h)
    local head = math.floor(size * 0.68 + 0.5)                 -- clean dark margin inside the teardrop rim
    self.headSize = head
    self.well:ClearAllPoints(); self.well:SetSize(head, head)
    self.well:SetPoint("CENTER", self.drop, "TOP", 0, -math.floor(h * TD_HEAD + 0.5))
    self.bg:SetSize(head, head)
    local symSize = math.floor(head * 0.62 + 0.5)               -- bold icon inside the ring
    self.icon:SetSize(symSize, symSize)
    self.focusRing:SetSize(size + 8, h + 10)
    self.halo:SetSize(size + 4, h + 5)
end

local LIFT, LIFT_IN, LIFT_OUT = 1.24, 0.14, 0.09
local function easeOutBack(t)
    local u = t - 1
    return 1 + 2.8 * u * u * u + 1.8 * u * u
end
local function liftStep(self, elapsed)
    local dur = self.liftOn and LIFT_IN or LIFT_OUT
    self.liftT = math.min(1, (self.liftT or 0) + elapsed / dur)
    if self.liftOn then
        self.lift = (self.liftFrom or 1) + (LIFT - (self.liftFrom or 1)) * easeOutBack(self.liftT)
    else
        local u = 1 - self.liftT
        self.lift = 1 + ((self.liftFrom or 1) - 1) * (u * u)
    end
    self:LayoutLift()
    if self.liftT >= 1 then
        self.lift = self.liftOn and LIFT or 1
        self:LayoutLift()
        self:SetScript("OnUpdate", nil)
    end
end
function SupplylinePinMixin:SetLift(on)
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
    if (on and self.liftFrom ~= LIFT) or (not on and self.liftFrom ~= 1) then
        self:SetScript("OnUpdate", liftStep)
    end
end

function SupplylinePinMixin:OnReleased()
    self.info = nil
    self:SetScript("OnUpdate", nil)
    if self.restLevel then self:SetFrameLevel(self.restLevel); self.restLevel = nil end
    if self.baseSize then self.lift, self.liftOn, self.liftT = 1, false, 1; self:LayoutLift() end
    if self.halo then self.halo:Hide() end
    if self.focusRing then self.focusRing:Hide() end
    if self.clusterFrame then self.clusterFrame:Hide() end
    if self.cdFrame then self:ClearCooldown() end
end

function SupplylinePinMixin:OnMouseEnter()
    local info = self.info
    if not info then return end
    if self.halo then self.halo:Show() end
    self:SetLift(true); ns.PlayUISound("pin")
    local c = KIND_COLOR[info.kind] or KIND_COLOR.nodes
    local lines = {
        { text = info.label or "", color = c },
        { text = (info.itemID and ns.ItemColored(info.itemID) or "") .. "  " .. ns.Gray(KIND_TEXT[info.kind] or "") },
    }
    if info.clusterCount and info.clusterCount > 1 then
        lines[#lines + 1] = { text = string.format("%d spots close together. Click to zoom in.", info.clusterCount), color = ns.T.accent }
    end
    if info.extra then lines[#lines + 1] = { text = info.extra } end
    if self.cdEnd and self.cdEnd > GetTime() then
        lines[#lines + 1] = { text = "Estimated respawn: about " .. cdText(self.cdEnd - GetTime()), color = ns.T.accent }
        lines[#lines + 1] = { text = "An estimate from when you gathered here, not a game timer. The node may come back somewhere else in the zone, so this spot can stay empty.", color = { 0.62, 0.64, 0.68 } }
    end
    local need = SupplylineDB.list[info.itemID]
    if need then lines[#lines + 1] = { text = string.format("Shopping list: %d / %d", ns.ItemCount(info.itemID), need), color = { 0.8, 0.8, 0.8 } } end
    lines[#lines + 1] = { text = string.format("%.1f, %.1f", info.x * 100, info.y * 100), color = { 0.6, 0.6, 0.6 } }
    lines[#lines + 1] = { text = "Click: waypoint   Right-click: open in browser", color = ns.T.accent }
    ns.ShowPinTip(self, "ANCHOR_RIGHT", c, lines)
end

function SupplylinePinMixin:OnMouseLeave()
    if self.halo then self.halo:Hide() end
    self:SetLift(false)
    ns.HidePinTip()
end

-- keep right-clicks on our pins (the map would otherwise zoom out)
function SupplylinePinMixin:CheckMouseButtonPassthrough() end
function SupplylinePinMixin:OnMouseUp(button) end
function SupplylinePinMixin:OnMouseDown(button) end

function SupplylinePinMixin:OnClick(button)
    local info = self.info
    if not info then return end
    if button == "RightButton" then
        ns.ShowItem(info.itemID)
    elseif info.clusterCount and info.clusterCount > 1 then
        -- a cluster: zoom the map in, centred on it, so its spots spread out into single pins
        ns.ZoomToCluster(self:GetMap(), info)
    else
        ns.SetWaypoint(self:GetMap():GetMapID(), info.x, info.y, info.label)
    end
end

-- zoom the world map to its closest level, centred on the cluster's spots
function ns.ZoomToCluster(map, info)
    local sc = map and map.ScrollContainer
    if not sc then return end
    local x0, x1, y0, y1 = 1, 0, 1, 0
    for _, m in ipairs(info.members or { info }) do
        x0, x1 = math.min(x0, m.x), math.max(x1, m.x)
        y0, y1 = math.min(y0, m.y), math.max(y1, m.y)
    end
    local cx, cy = (x0 + x1) / 2, (y0 + y1) / 2
    ns.PlayUISound("tab")
    if sc.GetScaleForMaxZoom and sc.InstantPanAndZoom and sc.SetPanTarget and sc.SetZoomTarget then
        sc:SetPanTarget(cx, cy)
        sc:SetZoomTarget(sc:GetScaleForMaxZoom())
    elseif sc.PanAndZoomTo then
        sc:PanAndZoomTo(cx, cy)
    end
end

----------------------------------------------------------------------------------------------------
local Provider = CreateFromMixins(MapCanvasDataProviderMixin)

function Provider:RemoveAllData()
    self:GetMap():RemoveAllPinsByTemplate(TEMPLATE)
end

-- items that get pins: shopping list + the item focused in the browser
function ns.PinItems()
    local set = {}
    local p = SupplylineDB.pins
    if p.list then for id in pairs(SupplylineDB.list) do set[id] = true end end
    if p.focus and ns.focusItem then set[ns.focusItem] = true end
    return set
end

function Provider:RefreshAllData()
    self:RemoveAllData()
    local db = SupplylineDB
    if not db or not db.pins.enabled then return end
    local map = self:GetMap()
    local mapID = map and map:GetMapID()
    if not mapID then return end
    local pins = {}
    -- whatever the Supplyline window's map shows right now goes on the world map too, dot for dot
    -- (gathering, drops, skinning, vendors, trainers, fishing pools and spots, recipe sources)
    -- the same rules as every other pin: the focus toggle, and the per-type toggles
    local mm = ns.MiniMap
    local mirrored = false
    if db.pins.focus and mm and mm.entries and #mm.entries > 0 and (not mm.itemID or mm.itemID == ns.focusItem) then
        local function addEntry(e)
            local packed = e.spawns and e.spawns[mapID]
            if type(packed) == "string" and #packed >= 6 then
                local key = e.key or e.kind
                local kind = (key == "farm" and "mobs") or ((key == "train" or key == "quest" or key == "favor") and "vend") or key
                if not KIND_COLOR[kind] then kind = "nodes" end
                if db.pins[kind] == false then return end
                local extra = e.text and e.text:gsub("|T.-|t", "") or nil
                for _, pt in ipairs(ns.DecodePoints(packed)) do
                    pins[#pins + 1] = { x = pt[1], y = pt[2], kind = kind, sym = kind == "nodes" and e.sym or nil, label = e.name, itemID = mm.itemID or ns.focusItem, extra = extra }
                end
                mirrored = true
            end
        end
        if mm.focus then addEntry(mm.focus) end
        for _, e in ipairs(mm.entries) do if e ~= mm.focus then addEntry(e) end end
    end
    for itemID in pairs(ns.PinItems()) do
        -- completed shopping-list items stop showing unless focused
        local need = db.list[itemID]
        if not (mirrored and itemID == ns.focusItem) and (itemID == ns.focusItem or not need or ns.ItemCount(itemID) < need) then
            ns.ItemPins(itemID, mapID, db.pins, pins)
        end
    end
    if db.pins.focus and not mirrored and ns.focusRecipe and ns.Data.recipes[ns.focusRecipe] then
        local rs = ns.Data.rsrc and ns.Data.rsrc[ns.focusRecipe]
        for _, item in ipairs(rs and rs[3] or {}) do ns.RecipeItemPins(item, mapID, db.pins, pins) end
        ns.TrainerPins(ns.focusRecipe, mapID, pins)
    end
    -- Visual hierarchy: mark focused + completed shopping-list state
    for _, info in ipairs(pins) do
        if info.itemID and info.itemID == ns.focusItem then info.focused = true end
        local need = info.itemID and db.list[info.itemID]
        if need and ns.ItemCount(info.itemID) >= need then info.done = true end
    end

    -- Cluster aggregation when zoomed out and many pins are present
    local zoom = (map.GetCanvasZoomPercent and map:GetCanvasZoomPercent()) or 0
    if #pins >= 18 and zoom < 0.55 then
        local radius = 0.045 * (1 - zoom * 0.65)
        local r2 = radius * radius
        local clusters = {}
        for _, p in ipairs(pins) do
            local placed = false
            for _, cl in ipairs(clusters) do
                if cl.kind == p.kind and cl.sym == p.sym and cl.itemID == p.itemID then
                    local dx, dy = cl.x - p.x, cl.y - p.y
                    if dx * dx + dy * dy <= r2 then
                        local n = cl.clusterCount
                        cl.x = (cl.x * n + p.x) / (n + 1)
                        cl.y = (cl.y * n + p.y) / (n + 1)
                        cl.clusterCount = n + 1
                        cl.members[#cl.members + 1] = p
                        placed = true
                        break
                    end
                end
            end
            if not placed then
                clusters[#clusters + 1] = {
                    x = p.x, y = p.y, kind = p.kind, sym = p.sym, label = p.label,
                    itemID = p.itemID, extra = p.extra,
                    focused = p.focused, done = p.done,
                    clusterCount = 1, members = { p },
                }
            end
        end
        pins = clusters
    end

    for i, info in ipairs(pins) do
        if i > 900 then break end
        map:AcquirePin(TEMPLATE, info)
    end
end

-- the map calls this on every frame of a zoom; wait until it settles, then re-sort pins only if the
-- clustering would change (crossing the zoom threshold, or the cluster size step)
local lastBucket, settle = nil, nil
local function zoomBucket(map)
    local z = (map.GetCanvasZoomPercent and map:GetCanvasZoomPercent()) or 0
    if z >= 0.55 then return "single" end
    return math.floor(z * 10)
end
function Provider:OnCanvasScaleChanged()
    local map = self:GetMap()
    if not map then return end
    if settle then settle:Cancel() end
    settle = C_Timer.NewTimer(0.15, function()
        settle = nil
        local b = zoomBucket(map)
        if b ~= lastBucket then lastBucket = b; self:RefreshAllData() end
    end)
end
function Provider:OnMapChanged()
    lastBucket = zoomBucket(self:GetMap())
    self:RefreshAllData()
end

ns.mapProvider = Provider

local function refresh()
    if WorldMapFrame and WorldMapFrame:IsShown() then Provider:RefreshAllData() end
end
ns.RefreshPins = refresh

local providerAdded = false
local function addProvider()
    if providerAdded or not (WorldMapFrame and WorldMapFrame.AddDataProvider) then return end
    WorldMapFrame:AddDataProvider(Provider)
    providerAdded = true
end
ns.On("LIST_CHANGED", refresh)
ns.On("PINS_CHANGED", refresh)
ns.On("ROUTE_COOLDOWN", function() if WorldMapFrame and WorldMapFrame:IsShown() then refresh() end end)
ns.On("FOCUS_CHANGED", refresh)

----------------------------------------------------------------------------------------------------
-- Pin filter toggles on the world map (small bar at the top-right of the map)
----------------------------------------------------------------------------------------------------
local barBuilt = false
local function buildBar()
    if barBuilt or not WorldMapFrame or not WorldMapFrame.ScrollContainer then return end
    barBuilt = true
    local bar = CreateFrame("Frame", nil, WorldMapFrame.ScrollContainer)
    bar:SetSize(150, 20)
    bar:SetPoint("TOPRIGHT", WorldMapFrame.ScrollContainer, "TOPRIGHT", -8, -8)
    bar:SetFrameStrata("HIGH")
    local kinds = { "nodes", "mobs", "skin", "vend", "fish" }
    local x = 0
    for _, kind in ipairs(kinds) do
        local b = CreateFrame("Button", nil, bar, "BackdropTemplate")
        b:SetSize(22, 18)
        b:SetPoint("LEFT", bar, "LEFT", x, 0)
        x = x + 25
        local c = KIND_COLOR[kind]
        ns.SkinFrame(b, { 0.05, 0.05, 0.06, 0.9 }, ns.T.border)
        local t
        local dot = b:CreateTexture(nil, "ARTWORK"); dot:SetSize(16, 16); dot:SetPoint("CENTER")
        dot:SetTexture(ns.PinRing(kind))
        t = b:CreateTexture(nil, "OVERLAY")
        t:SetSize(9, 9); t:SetPoint("CENTER"); t:SetTexture(ns.PinSymbol(kind))
        local hl = b:CreateTexture(nil, "HIGHLIGHT"); hl:SetAllPoints()
        hl:SetColorTexture(ns.T.accent[1], ns.T.accent[2], ns.T.accent[3], 0.15)
        local function paint()
            local on = SupplylineDB.pins[kind]
            dot:SetVertexColor(c[1], c[2], c[3], on and 1 or 0.22)
            t:SetVertexColor(0, 0, 0, on and 0.9 or 0.4)
            local bd = on and c or ns.T.border
            b:SetBackdropBorderColor(bd[1], bd[2], bd[3], on and 0.85 or 1)
        end
        b:SetScript("OnShow", paint)
        b:SetScript("OnClick", function()
            SupplylineDB.pins[kind] = not SupplylineDB.pins[kind]
            paint(); refresh()
        end)
        b:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
            GameTooltip:AddLine("Supplyline: " .. KIND_TEXT[kind] .. " pins")
            GameTooltip:AddLine(SupplylineDB.pins[kind] and "Shown - click to hide" or "Hidden - click to show", 1, 1, 1)
            GameTooltip:Show()
        end)
        b:SetScript("OnLeave", function() GameTooltip:Hide() end)
        paint()
    end
    local master = CreateFrame("Button", nil, bar, "BackdropTemplate")
    master:SetSize(20, 20)
    master:SetPoint("LEFT", bar, "LEFT", x + 2, 0)
    ns.SkinFrame(master, { 0.05, 0.05, 0.06, 0.9 }, ns.T.border)
    local mt = master:CreateTexture(nil, "ARTWORK"); mt:SetPoint("TOPLEFT", 2, -2); mt:SetPoint("BOTTOMRIGHT", -2, 2); mt:SetTexture(ns.MICRO_ICON)
    local mhl = master:CreateTexture(nil, "HIGHLIGHT"); mhl:SetAllPoints(); mhl:SetColorTexture(ns.T.accent[1], ns.T.accent[2], ns.T.accent[3], 0.2)
    local function paintMaster() mt:SetDesaturated(not SupplylineDB.pins.enabled) end
    master:SetScript("OnShow", paintMaster)
    master:SetScript("OnClick", function(_, button)
        if button == "RightButton" then ns.ToggleBrowser() return end
        SupplylineDB.pins.enabled = not SupplylineDB.pins.enabled
        paintMaster(); refresh()
    end)
    master:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    master:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        GameTooltip:AddLine("Supplyline")
        GameTooltip:AddLine("Left-click: pins on/off   Right-click: browser", 1, 1, 1)
        GameTooltip:Show()
    end)
    master:SetScript("OnLeave", function() GameTooltip:Hide() end)
    paintMaster()
end

local zoomHooked = false
local function setupMap()
    addProvider(); buildBar()
    zoomHooked = true      -- zoom changes now come through Provider:OnCanvasScaleChanged
end
ns.On("LOGIN", setupMap)
local mapWatcher = CreateFrame("Frame")
mapWatcher:RegisterEvent("ADDON_LOADED")
mapWatcher:SetScript("OnEvent", function(_, _, name)
    if name == "Blizzard_WorldMap" then setupMap() end
end)

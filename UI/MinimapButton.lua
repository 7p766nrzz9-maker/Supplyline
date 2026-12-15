-- Supplyline - minimap button (drag it around the minimap edge; /sl minimap hides or shows it).
local _, ns = ...

local ICON = "Interface\\AddOns\\Supplyline\\Media\\Brand\\MinimapIcon"
local btn

local function mdb() return SupplylineDB.minimapButton end

-- square minimaps (EllesmereUI, ElvUI...) report "SQUARE"; everything else is treated as round
local function place()
    if not btn then return end
    local angle = math.rad(mdb().angle or 200)
    local x, y = math.cos(angle), math.sin(angle)
    local hw, hh = Minimap:GetWidth() / 2, Minimap:GetHeight() / 2
    local shape = GetMinimapShape and GetMinimapShape() or "ROUND"
    if shape == "SQUARE" then
        local k = 1 / math.max(math.abs(x), math.abs(y))      -- push out to the square's edge
        x, y = x * k * (hw + 2), y * k * (hh + 2)
    else
        x, y = x * (hw + 8), y * (hh + 8)
    end
    btn:ClearAllPoints()
    btn:SetPoint("CENTER", Minimap, "CENTER", x, y)
end

local function onDragUpdate()
    local mx, my = Minimap:GetCenter()
    local cx, cy = GetCursorPosition()
    local scale = Minimap:GetEffectiveScale()
    cx, cy = cx / scale, cy / scale
    mdb().angle = math.deg(math.atan2(cy - my, cx - mx)) % 360
    place()
end

local function build()
    btn = CreateFrame("Button", "SupplylineMinimapButton", Minimap)
    btn:SetSize(30, 30)
    btn:SetFrameStrata("MEDIUM")
    btn:SetFrameLevel((Minimap:GetFrameLevel() or 1) + 8)
    btn:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    btn:RegisterForDrag("LeftButton")
    btn:SetMovable(true)

    local icon = btn:CreateTexture(nil, "ARTWORK")
    icon:SetTexture(ICON)
    icon:SetSize(30, 30)
    icon:SetPoint("CENTER")
    btn.icon = icon

    -- hover: crisp cyan PulseRing glow
    local hl = btn:CreateTexture(nil, "HIGHLIGHT")
    hl:SetTexture("Interface\\AddOns\\Supplyline\\Media\\UI\\PulseRing")
    hl:SetPoint("TOPLEFT", -5, 5); hl:SetPoint("BOTTOMRIGHT", 5, -5)
    hl:SetVertexColor(ns.T.accent[1], ns.T.accent[2], ns.T.accent[3], 0.85)
    hl:SetBlendMode("ADD")

    btn:SetScript("OnClick", function(_, button)
        if IsShiftKeyDown() then ns.Route.ShowHUD()
        elseif button == "RightButton" then ns.ToggleTracker()
        else ns.ToggleBrowser() end
    end)
    btn:SetScript("OnDragStart", function(self)
        self:LockHighlight()
        self:SetScript("OnUpdate", onDragUpdate)
        GameTooltip:Hide()
    end)
    btn:SetScript("OnDragStop", function(self)
        self:SetScript("OnUpdate", nil)
        self:UnlockHighlight()
    end)
    btn:SetScript("OnEnter", function(self)
        if self.icon then self.icon:SetSize(33, 33) end
        ns.HoverSound()
        GameTooltip:SetOwner(self, "ANCHOR_LEFT")
        GameTooltip:AddLine("|T" .. ns.MICRO_ICON .. ":18:18|t  " .. ns.Accent("Supplyline"))
        GameTooltip:AddLine(" ")
        GameTooltip:AddDoubleLine(ns.Accent("Click"), "Open the browser", nil, nil, nil, 1, 1, 1)
        GameTooltip:AddDoubleLine(ns.Accent("Right-click"), "Shopping list", nil, nil, nil, 1, 1, 1)
        GameTooltip:AddDoubleLine(ns.Accent("Shift-click"), "Route window", nil, nil, nil, 1, 1, 1)
        GameTooltip:AddDoubleLine(ns.Accent("Drag"), "Move this button", nil, nil, nil, 1, 1, 1)
        local A = ns.Route and ns.Route.active
        if A then
            GameTooltip:AddLine(" ")
            GameTooltip:AddLine(ns.Gray("Farming ") .. ns.ItemName(A.item) .. ns.Gray(" in " .. ns.ZoneName(A.map)))
        end
        GameTooltip:Show()
    end)
    btn:SetScript("OnLeave", function(self) if self.icon then self.icon:SetSize(30, 30) end; GameTooltip:Hide() end)
    place()
end

function ns.ShowMinimapButton(show)
    if show == nil then show = mdb().hide end      -- toggle
    mdb().hide = not show
    if show and not btn then build() end
    if btn then btn:SetShown(show); place() end
    ns.Print(show and "Minimap button shown." or "Minimap button hidden - /sl minimap brings it back.")
end

ns.On("LOGIN", function()
    if not mdb().hide then build() end
    -- the minimap can change size or shape after login (UI addons skin it late)
    if Minimap then Minimap:HookScript("OnSizeChanged", place) end
    C_Timer.After(2, place)
end)

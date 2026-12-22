-- Supplyline - shopping list tracker (movable panel).
local _, ns = ...

local ROW_H = 18
local CHECK = 14
local frame, rows = nil, {}
local wasDone = {}   -- item -> done last time we looked; the check only pops on the change to done

local function savePoint(f, key)
    local point, _, rel, x, y = f:GetPoint()
    SupplylineDB[key].point = { point, rel, x, y }
end

local function restorePoint(f, key, default)
    local p = SupplylineDB[key].point
    f:ClearAllPoints()
    if p then f:SetPoint(p[1], UIParent, p[2], p[3], p[4]) else f:SetPoint(unpack(default)) end
end
ns.SavePoint, ns.RestorePoint = savePoint, restorePoint

local function sortedList()
    local out = {}
    for id, need in pairs(SupplylineDB.list) do
        local have = ns.ItemCount(id)
        out[#out + 1] = { id = id, need = need, have = have, done = have >= need }
    end
    table.sort(out, function(a, b)
        if a.done ~= b.done then return not a.done end
        return ns.ItemName(a.id) < ns.ItemName(b.id)
    end)
    return out
end

local function makeRow(i)
    local r = CreateFrame("Button", nil, frame)
    r:SetHeight(ROW_H)
    r:SetPoint("TOPLEFT", frame, "TOPLEFT", 8, -24 - (i - 1) * ROW_H)
    r:SetPoint("RIGHT", frame, "RIGHT", -8, 0)
    r:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    r.icon = r:CreateTexture(nil, "ARTWORK")
    r.icon:SetSize(ROW_H - 2, ROW_H - 2)
    r.icon:SetPoint("LEFT")
    r.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    -- completion: a green check circle on the right, which pops in when the count is reached
    r.check = r:CreateTexture(nil, "OVERLAY")
    r.check:SetTexture("Interface\\AddOns\\Supplyline\\Media\\UI\\CheckCircle")
    r.check:SetSize(CHECK, CHECK); r.check:SetPoint("RIGHT", 0, 0); r.check:Hide()
    r.count = r:CreateFontString(nil, "OVERLAY")
    r.count:SetFontObject(ns.fontWorld or ns.font)
    r.count:SetPoint("RIGHT")
    r.name = r:CreateFontString(nil, "OVERLAY")
    r.name:SetFontObject(ns.fontWorld or ns.font)
    r.name:SetPoint("LEFT", r.icon, "RIGHT", 4, 0)
    r.name:SetPoint("RIGHT", r.count, "LEFT", -4, 0)
    r.name:SetJustifyH("LEFT")
    r.name:SetWordWrap(false)
    local hl = r:CreateTexture(nil, "HIGHLIGHT"); hl:SetAllPoints(); hl:SetColorTexture(1, 1, 1, 0.08)
    r.track = r:CreateTexture(nil, "BACKGROUND"); r.track:SetHeight(2)
    r.track:SetPoint("BOTTOMLEFT", r.icon, "BOTTOMRIGHT", 4, 0); r.track:SetPoint("BOTTOMRIGHT", r, "BOTTOMRIGHT", 0, 0)
    r.track:SetColorTexture(1, 1, 1, 0.08)
    r.fill = r:CreateTexture(nil, "ARTWORK"); r.fill:SetHeight(2)
    r.fill:SetPoint("TOPLEFT", r.track, "TOPLEFT")
    r.fill:SetColorTexture(ns.T.accent[1], ns.T.accent[2], ns.T.accent[3], 0.85)
    r.flash = r:CreateTexture(nil, "OVERLAY"); r.flash:SetAllPoints()
    r.flash:SetColorTexture(0.25, 1, 0.45, 0.55); r.flash:SetAlpha(0)
    if r.flash.CreateAnimationGroup then
        local ag = r.flash:CreateAnimationGroup()
        local a1 = ag:CreateAnimation("Alpha"); a1:SetFromAlpha(0); a1:SetToAlpha(0.8); a1:SetDuration(0.12); a1:SetOrder(1)
        local a2 = ag:CreateAnimation("Alpha"); a2:SetFromAlpha(0.8); a2:SetToAlpha(0); a2:SetDuration(0.32); a2:SetOrder(2)
        ag:SetScript("OnFinished", function() r.flash:SetAlpha(0) end)
        r.flashAnim = ag
    end
    r:SetScript("OnClick", function(self, button)
        if not self.id then return end
        if IsShiftKeyDown() and button == "LeftButton" then
            local getInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
            local link = getInfo and select(2, getInfo(self.id))
            local insert = ChatEdit_InsertLink or (ChatFrameUtil and ChatFrameUtil.InsertLink)
            if link and insert then insert(link) end
        elseif button == "RightButton" then
            MenuUtil.CreateContextMenu(self, function(_, root)
                root:CreateTitle(ns.ItemName(self.id))
                root:CreateButton("Open in browser", function() ns.ShowItem(self.id) end)
                if ns.Route and ns.Route.HasNodes and ns.Route.HasNodes(self.id) then
                    root:CreateButton("Start farm route", function() ns.Route.Start(self.id) end)
                end
                root:CreateButton("Set quantity...", function() ns.PromptQty(self.id) end)
                root:CreateButton("Remove", function() ns.RemoveFromList(self.id) end)
            end)
        else
            ns.ShowItem(self.id)
        end
    end)
    r:SetScript("OnEnter", function(self)
        if not self.id then return end
        GameTooltip:SetOwner(self, "ANCHOR_LEFT")
        GameTooltip:SetItemByID(self.id)
        GameTooltip:AddLine("Click: details   Right-click: menu   Shift-click: link", 0.5, 0.8, 1)
        GameTooltip:Show()
    end)
    r:SetScript("OnLeave", function() GameTooltip:Hide() end)
    rows[i] = r
    return r
end

function ns.UpdateTracker()
    if not frame then return end
    local list = sortedList()
    local doneCount = 0
    for _, e in ipairs(list) do if e.done then doneCount = doneCount + 1 end end
    if frame.badgeText then
        if #list > 0 then
            frame.badgeText:SetText(doneCount .. "/" .. #list)
            frame.badge:SetShown(true)
            frame.badgeFrame:SetWidth(math.max(26, (frame.badgeText:GetStringWidth() or 18) + 10))
            if doneCount == #list then
                frame.badge:SetColor(0.18, 0.65, 0.30, 0.9)
            else
                frame.badge:SetColor(0.12, 0.14, 0.18, 0.95)
            end
        else
            frame.badge:SetShown(false)
        end
    end
    if #list == 0 then
        frame.empty:Show()
    else
        frame.empty:Hide()
    end
    local barMax = math.max(20, (frame:GetWidth() or 240) - 16 - (ROW_H - 2) - 4)
    for i, e in ipairs(list) do
        local r = rows[i] or makeRow(i)
        r.id = e.id
        r.icon:SetTexture(ns.ItemIcon(e.id))
        local mk = ns.ItemSourceKey and ns.ItemSourceKey(e.id)
        r.name:SetText((mk and ns.KeyIcon(mk, 11) or "") .. ns.ItemColored(e.id))
        local txt = string.format("%d/%d", math.min(e.have, e.need), e.need)
        r.count:SetText(e.done and ns.Green(txt) or txt)
        r.count:ClearAllPoints(); r.count:SetPoint("RIGHT", e.done and -(CHECK + 4) or 0, 0)
        r.check:SetShown(e.done)
        if e.done and wasDone[e.id] == false then ns.SpringPop(r.check, 0.5, 1.18, 0.22) end
        wasDone[e.id] = e.done
        r.icon:SetDesaturated(e.done)
        local pct = e.need > 0 and math.min(1, e.have / e.need) or 1
        ns.EaseWidth(r.fill, barMax * pct, e.id)
        if e.done then
            r.fill:SetColorTexture(0.25, 0.95, 0.45, 0.9)
        else
            r.fill:SetColorTexture(ns.T.accent[1], ns.T.accent[2], ns.T.accent[3], 0.85)
        end
        r:Show()
    end
    for i = #list + 1, #rows do rows[i]:Hide(); rows[i].id = nil end
    frame:SetHeight(32 + math.max(1, #list) * ROW_H)
end

function ns.PromptQty(itemID)
    StaticPopupDialogs.SUPPLYLINE_QTY = StaticPopupDialogs.SUPPLYLINE_QTY or {
        text = "How many %s do you need?",
        button1 = OKAY, button2 = CANCEL,
        hasEditBox = true, timeout = 0, whileDead = true, hideOnEscape = true,
        OnShow = function(self, data)
            local eb = self.editBox or self.EditBox
            eb:SetNumeric(true)
            eb:SetText(tostring(SupplylineDB.list[data] or 1))
            eb:HighlightText()
        end,
        OnAccept = function(self, data)
            local eb = self.editBox or self.EditBox
            ns.SetListQty(data, tonumber(eb:GetText()) or 0)
        end,
        EditBoxOnEnterPressed = function(self)
            local parent = self:GetParent()
            ns.SetListQty(parent.data, tonumber(self:GetText()) or 0)
            parent:Hide()
        end,
    }
    StaticPopup_Show("SUPPLYLINE_QTY", ns.ItemName(itemID), nil, itemID)
end

local function build()
    frame = CreateFrame("Frame", "SupplylineTracker", UIParent, "BackdropTemplate")
    frame:SetWidth(240)
    ns.SkinFrame(frame, { 0.03, 0.03, 0.04, 0.88 })
    ns.AddShadow(frame, 10)
    frame:SetMovable(true)
    frame:EnableMouse(true)
    frame:RegisterForDrag("LeftButton")
    frame:SetClampedToScreen(true)
    frame:SetScript("OnDragStart", function(self) if not SupplylineDB.tracker.locked then self:StartMoving() end end)
    frame:SetScript("OnDragStop", function(self) self:StopMovingOrSizing(); savePoint(self, "tracker") end)
    restorePoint(frame, "tracker", { "RIGHT", UIParent, "RIGHT", -260, 120 })

    frame.title = frame:CreateFontString(nil, "OVERLAY")
    frame.title:SetFontObject(ns.fontWorld or ns.font)
    frame.title:SetPoint("TOPLEFT", 8, -6)
    frame.title:SetText(ns.Gold("Shopping list"))
    frame.badge = ns.Pill(frame, "fill", "ARTWORK", 1)
    frame.badgeFrame = CreateFrame("Frame", nil, frame)
    frame.badgeFrame:SetSize(28, 13)
    frame.badgeFrame:SetPoint("LEFT", frame.title, "RIGHT", 6, 0)
    frame.badge:Follow(frame.badgeFrame, 0, 0)
    frame.badge:SetColor(0.12, 0.14, 0.18, 0.95)
    frame.badgeText = frame:CreateFontString(nil, "OVERLAY")
    frame.badgeText:SetFontObject(ns.fontWorldMicro or ns.font)
    frame.badgeText:SetPoint("CENTER", frame.badgeFrame, "CENTER", 0, 0)
    frame.badgeText:SetTextColor(1, 1, 1)

    local close = ns.CloseButton(frame, function() ns.ToggleTracker(false) end)
    close:SetPoint("TOPRIGHT", -3, -3)

    local open = CreateFrame("Button", nil, frame)
    open:SetSize(16, 16)
    open:SetPoint("RIGHT", close, "LEFT", -2, 0)
    open:SetNormalTexture(ns.MICRO_ICON)
    local openHL = open:CreateTexture(nil, "HIGHLIGHT")
    openHL:SetAllPoints()
    openHL:SetTexture("Interface\\AddOns\\Supplyline\\Media\\UI\\PulseRing")
    openHL:SetVertexColor(ns.T.accent[1], ns.T.accent[2], ns.T.accent[3], 0.3)
    openHL:SetBlendMode("ADD")
    open:SetScript("OnClick", function() ns.ToggleBrowser(true) end)
    open:SetScript("OnEnter", function(self) GameTooltip:SetOwner(self, "ANCHOR_TOP"); GameTooltip:AddLine("Open Supplyline"); GameTooltip:Show() end)
    open:SetScript("OnLeave", function() GameTooltip:Hide() end)

    frame.empty = frame:CreateFontString(nil, "OVERLAY")
    frame.empty:SetFontObject(ns.fontWorld or ns.font)
    frame.empty:SetPoint("TOPLEFT", 8, -26)
    frame.empty:SetText(ns.Gray("Empty - add reagents from /sl"))

    frame:RegisterEvent("BAG_UPDATE_DELAYED")
    frame:RegisterEvent("BANKFRAME_OPENED")
    frame:RegisterEvent("PLAYERBANKSLOTS_CHANGED")
    local pending = false
    frame:SetScript("OnEvent", function()
        if pending then return end
        pending = true
        C_Timer.After(0.3, function()
            pending = false
            ns.UpdateTracker()
            ns.CheckCompleted()
        end)
    end)
end

-- announce items that just reached their target - once. What was announced is saved per character, so a
-- login or /reload doesn't repeat it; and checks wait a few seconds after login, until your bags have loaded
-- (an empty-looking bag at login would otherwise reset everything and re-announce it).
local ready = false
ns.On("LOGIN", function() C_Timer.After(5, function() ready = true; ns.CheckCompleted() end) end)
local function announcedFor()
    SupplylineDB.announced = SupplylineDB.announced or {}
    local key = (UnitName and UnitName("player") or "?") .. "-" .. (GetRealmName and GetRealmName() or "?")
    SupplylineDB.announced[key] = SupplylineDB.announced[key] or {}
    return SupplylineDB.announced[key]
end
function ns.CheckCompleted()
    if not ready then return end
    local announced = announcedFor()
    for id in pairs(announced) do if not SupplylineDB.list[id] then announced[id] = nil end end
    for id, need in pairs(SupplylineDB.list) do
        local have = ns.ItemCount(id)
        if have >= need and not announced[id] then
            announced[id] = true
            ns.Print(ns.ItemColored(id) .. ns.Green(" complete (" .. have .. "/" .. need .. ")"))
            ns.PlayUISound("complete")
            for _, r in ipairs(rows) do
                if r:IsShown() and r.id == id and r.flashAnim then r.flashAnim:Stop(); r.flashAnim:Play() end
            end
            ns.RefreshPins()
            if ns.Route and ns.Route.active and ns.Route.active.item == id then
                local nextID
                for oid, oneed in pairs(SupplylineDB.list) do
                    if oid ~= id and ns.ItemCount(oid) < oneed and ns.Route.HasNodes(oid) then
                        nextID = oid; break
                    end
                end
                if nextID and ns.ShowToast then
                    ns.ShowToast(ns.ItemName(id) .. " complete - Farm " .. ns.ItemName(nextID) .. "?", function()
                        ns.Route.Start(nextID)
                    end, 6, "Switch")
                end
            end
        elseif have < need then
            announced[id] = nil
        end
    end
end

-- while the farming dock is open it shows the shopping list itself, so this window steps aside;
-- it comes back (if you had it open) when the route stops or the dock is turned off
function ns.TrackerDocked()
    local hud = _G.SupplylineRouteHUD
    return SupplylineDB.route and SupplylineDB.route.dock and ns.Route and ns.Route.active ~= nil and hud and hud:IsShown() and true or false
end
function ns.SyncTrackerDock()
    if not frame then return end
    if ns.TrackerDocked() then frame:Hide()
    else frame:SetShown(SupplylineDB.tracker.shown and next(SupplylineDB.list) ~= nil) end
end

function ns.ToggleTracker(show)
    if not frame then build() end
    if show == nil then show = not frame:IsShown() end
    SupplylineDB.tracker.shown = show
    frame:SetShown(show)
    if show then ns.UpdateTracker(); ns.AnimateOpen(frame) end
end

ns.On("LOGIN", function()
    build()
    -- items already complete at login count as announced (saved per character)
    local announced = announcedFor()
    for id, need in pairs(SupplylineDB.list) do
        if ns.ItemCount(id) >= need then announced[id] = true end
    end
    frame:SetShown(SupplylineDB.tracker.shown and next(SupplylineDB.list) ~= nil and not ns.TrackerDocked())
    ns.UpdateTracker()
end)
ns.On("LIST_CHANGED", function()
    if frame and next(SupplylineDB.list) and not frame:IsShown() and SupplylineDB.tracker.shown ~= false and not ns.TrackerDocked() then frame:Show() end
    ns.UpdateTracker()
end)

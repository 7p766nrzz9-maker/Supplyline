-- Supplyline - main browser window: Reagents, Recipes, Zones and Shopping modes.
local _, ns = ...
local D = ns.Data

-- estimated gold an hour reads as whole gold once it's 1g or more (it's a guess, so copper is noise)
local function roundEstGph(gph, measured)
    if measured or not gph or gph < 10000 then return gph end
    return math.floor(gph / 10000 + 0.5) * 10000
end

local W, H = 860, 600
local f                    -- main frame
local MAP_W, MAP_H = 600, 400  -- the embedded zone map: the biggest thing in the window
local MAP_COL = MAP_W + 16     -- width the map takes between the list and the details
local DETAIL_W = 380           -- details column beside the map
local function mapOn() return not (SupplylineDB and SupplylineDB.hideBrowserMap) end
local LIST_W = 280
local function defaultW() return mapOn() and (LIST_W + 24 + MAP_COL + DETAIL_W + 10) or W end
-- the window can be resized from its bottom-right corner; these are the smallest sizes that still show everything
local MIN_DETAIL, MIN_MAP_COL = DETAIL_W, 316   -- details never get narrower than at 100%, so no line is ever cut
local function minW() return mapOn() and (LIST_W + 24 + MIN_MAP_COL + MIN_DETAIL + 10) or 780 end
local MIN_H = 440
local function savedW()
    local b = SupplylineDB and SupplylineDB.browser
    local w = b and (mapOn() and b.w or b.wNoMap)
    return math.max(minW(), w or defaultW())
end
local function savedH()
    local b = SupplylineDB and SupplylineDB.browser
    return math.max(MIN_H, (b and b.h) or H)
end
local function frameW() return (f and f:GetWidth() and f:GetWidth() > 0) and f:GetWidth() or savedW() end
local function frameH() return (f and f:GetHeight() and f:GetHeight() > 0) and f:GetHeight() or savedH() end
local ROW_H = 18
local HDR_H = 30   -- a rank header (Apprentice, Journeyman...): taller than a row, shorter than the profession bar
-- the header strip is 48px tall; everything under it (tabs, search row, panes) starts 12px lower than
-- it did under the old 36px header
local HEADER_H = 48
local PANE_TOP = -116          -- top of the list, map and details panes
local PROF_BAR_H = 52          -- the profession header; the list moves down by the part below the search row (26px)
local PROF_BAR_DROP = PROF_BAR_H - 26
local PANE_EDGE = { 0, 0.81, 1, 0.70 }   -- pane outlines: #00CFFF at 70%
local state ={ mode = "home", search = "", prof = nil, selected = nil, zone = nil, hereOnly = false }
ns.BrowserState = state

local function profList(profString)
    local out = {}
    for p in (profString or ""):gmatch("[^,]+") do if ns.PROF[p] then out[#out + 1] = p end end
    return out
end

----------------------------------------------------------------------------------------------------
-- tiny widgets
----------------------------------------------------------------------------------------------------
local function Text(parent, big)
    local fs = parent:CreateFontString(nil, "OVERLAY")
    fs:SetFontObject(big and ns.fontBig or ns.font)
    fs:SetJustifyH("LEFT")
    return fs
end

local function Button(parent, label, w, h, onClick)
    return ns.FlatButton(parent, label, w, h, onClick)
end

local function Scrollbar(parent, onChange)
    return ns.Scrollbar(parent, onChange, 8)
end

-- a crisp 1px pane outline in 70% cyan with softly rounded corners: the straight edges stop 2px short
-- of each corner and one diagonal pixel joins them (a backdrop's 1px edge can only make square corners).
-- It lives on the window, not inside the pane, so a scaled pane (the zone map) still gets an exact 1px line,
-- and it shows and hides with the pane it wraps.
local function PaneOutline(parent, target)
    local o = CreateFrame("Frame", nil, parent)
    o:SetFrameLevel((parent:GetFrameLevel() or 1) + 1)
    local c = PANE_EDGE
    local function px(...)
        local t = o:CreateTexture(nil, "BORDER")
        t:SetColorTexture(c[1], c[2], c[3], c[4])
        for i = 1, select("#", ...), 3 do
            local pt, x, y = select(i, ...)
            t:SetPoint(pt, o, pt, x, y)
        end
        return t
    end
    local top = px("TOPLEFT", 2, 0, "TOPRIGHT", -2, 0); top:SetHeight(1)
    local bot = px("BOTTOMLEFT", 2, 0, "BOTTOMRIGHT", -2, 0); bot:SetHeight(1)
    local lft = px("TOPLEFT", 0, -2, "BOTTOMLEFT", 0, 2); lft:SetWidth(1)
    local rgt = px("TOPRIGHT", 0, -2, "BOTTOMRIGHT", 0, 2); rgt:SetWidth(1)
    for _, p in ipairs({ { "TOPLEFT", 1, -1 }, { "TOPRIGHT", -1, -1 }, { "BOTTOMLEFT", 1, 1 }, { "BOTTOMRIGHT", -1, 1 } }) do
        px(p[1], p[2], p[3]):SetSize(1, 1)
    end
    if target then
        o:SetShown(target:IsShown())
        target:HookScript("OnShow", function() o:Show() end)
        target:HookScript("OnHide", function() o:Hide() end)
    end
    return o
end

----------------------------------------------------------------------------------------------------
-- virtual list (left pane)
----------------------------------------------------------------------------------------------------
local list = { data = {}, offset = 0, rows = {} }
local picker   -- profession cards (built with the list)

local MAX_ROWS = 90
local function availH()
    local h = list.box and list.box:GetHeight() or 0
    if h <= 0 then h = H + PANE_TOP - 10 end
    return h - 14
end
local SEC_H = 34   -- a section title ("Learn At Your Level", "All Recipes"): above the 30px group headers
local function rowH(e)
    if e and e.section then return SEC_H end
    return (e and e.rankGroup) and HDR_H or ROW_H
end
-- how many entries fit in the list from the current offset (rank headers are taller than rows)
local function listVisible()
    local avail, used, n = availH(), 0, 0
    for i = list.offset + 1, #list.data do
        used = used + rowH(list.data[i])
        if used > avail or n >= MAX_ROWS then break end
        n = n + 1
    end
    return math.max(1, n)
end
-- the largest scroll offset that still fills the list to the bottom
local function maxOffset()
    local avail, used, off = availH(), 0, #list.data
    while off > 0 do
        used = used + rowH(list.data[off])
        if used > avail then break end
        off = off - 1
    end
    return off
end

-- the list's top: lower while the profession header shows. Returns true when it moved (redraw needed).
local function placeListTop(barShown)
    local top = barShown and (PANE_TOP - PROF_BAR_DROP) or PANE_TOP
    if list.boxTop == top or not list.box then return false end
    list.boxTop = top
    list.box:ClearAllPoints()
    list.box:SetPoint("TOPLEFT", 10, top)
    list.box:SetPoint("BOTTOMLEFT", 10, 10)
    return true
end

function list:Refresh()
    -- nothing picked yet: show the profession cards instead of rows
    local isPicker = picker and not state.prof and state.search == "" and #self.data > 0
    if isPicker then for _, e in ipairs(self.data) do if not (e.header or e.prof) then isPicker = false break end end end
    if picker then
        picker:SetShown(isPicker and true or false)
        if isPicker then
            for _, r in ipairs(self.rows) do r:Hide() end
            self.bar:Hide()
            picker:Render(self.data)
            if f and f.profBar then f.profBar:Hide() end
            if f and f.crumb then f.crumb:Show(); f.crumb:SetText(ns.Gray("Pick a profession")) end
            if placeListTop(false) then C_Timer.After(0, function() list:Refresh() end) end
            return
        end
    end
    local maxOff = maxOffset()
    if self.offset > maxOff then self.offset = maxOff end
    self.bar:SetMinMaxValues(0, maxOff)
    self.bar:SetShown(maxOff > 0)
    local vis = listVisible()
    for i = vis + 1, #self.rows do self.rows[i]:Hide() end
    local y = 0
    for i = 1, vis do
        local r = self.rows[i]
        local e = self.data[i + self.offset]
        if e then
            r.entry = e
            r.icon:SetTexture(e.icon or 134400)
            -- rank headers are taller rounded pills; the rows stack down from the top
            local rank = e.rankGroup and true or false
            -- section titles: large cyan text over a full-width cyan rule; notes: plain grey rows
            local section = e.section and true or false
            local strip = (e.header and not e.note and not section) or e.back
            local h = rowH(e)
            r:ClearAllPoints(); r:SetHeight(h); r:SetPoint("TOPLEFT", 0, -y); r:SetPoint("RIGHT", list.bar, "LEFT", -2, 0)
            y = y + h
            r.hbg:SetShown(strip and true or false); r.hbar:SetShown(strip and true or false); r.hline:SetShown(strip and true or false)
            r.pill:SetShown(rank)
            r.text:SetFontObject((rank or section) and ns.fontBig or ns.font)
            if section then
                r.hline:Show(); r.hline:SetHeight(2); r.hline:SetColorTexture(ns.T.accent[1], ns.T.accent[2], ns.T.accent[3], 0.7)
            else
                r.hline:SetHeight(1); r.hline:SetColorTexture(ns.T.accent[1], ns.T.accent[2], ns.T.accent[3], 0.35)
            end
            r.icon:SetSize(rank and 20 or ROW_H - 2, rank and 20 or ROW_H - 2)
            r.icon:ClearAllPoints(); r.icon:SetPoint("LEFT", (e.indent and 12 or 0) + (rank and 9 or (strip and 5 or 0)), 0)
            if e.back then r.icon:SetTexCoord(0, 1, 0, 1); r.icon:SetVertexColor(ns.T.accent[1], ns.T.accent[2], ns.T.accent[3])
            else r.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92); r.icon:SetVertexColor(1, 1, 1) end
            if r.band then r.band:Hide() end
            if e.pct then
                r.track:Show(); r.fill:Show()
                local rw = r:GetWidth() or 0; if rw < 50 then rw = LIST_W - 14 end; local w = rw - ROW_H - 6
                r.fill:SetWidth(math.max(1, w * math.min(1, e.pct)))
            else r.track:Hide(); r.fill:Hide() end
            r.text:SetText(e.text)
            r.right:SetText(e.right or "")
            local pl = e.profs and profList(e.profs) or {}
            if #pl > 0 then
                r.prof.icon:SetTexture(ns.PROF[pl[1]].icon)
                r.prof.n:SetText(#pl > 1 and ("+" .. (#pl - 1)) or "")
                r.prof.profs, r.prof.title = e.profs, e.profTitle
                r.prof:Show()
                r.right:ClearAllPoints(); r.right:SetPoint("RIGHT", r.prof, "LEFT", (#pl > 1 and -22 or -4), 0)
            else
                r.prof:Hide()
                r.right:ClearAllPoints(); r.right:SetPoint("RIGHT", e.done and -20 or -2, 0)
            end
            -- a finished shopping-list line gets the green check (popping in once when it completes)
            r.check:SetShown(e.done and true or false)
            if e.pop then e.pop = nil; ns.SpringPop(r.check, 0.5, 1.18, 0.22) end
            r.sel:SetShown(state.selected ~= nil and e.key == state.selected)
            if e.header then r.icon:SetTexture(nil) end
            -- never cut a header short: if it doesn't fit at its size, step the font down
            if (rank or section or e.header or e.fit) and r.text.IsTruncated and r.text:IsTruncated() then
                r.text:SetFontObject((rank or section) and ns.font or ns.fontMicro)
                if r.text:IsTruncated() and (rank or section) then r.text:SetFontObject(ns.fontMicro) end
            end
            r:Show()
        else
            r.entry = nil
            r:Hide()
        end
    end
    local shown = 0
    for _, e in ipairs(self.data) do if not e.header and not e.back and not e.prof and not e.rankGroup then shown = shown + 1 end end
    -- inside a profession (Reagents or Recipes) the profession header replaces the crumb; it's taller, so the
    -- list moves down while it shows
    local info = ns.PROF[state.prof]
    local showBar = (info and (state.mode == "reagents" or state.mode == "recipes")) and true or false
    for i, b in ipairs(f.facTabs or {}) do
        b:SetShown(showBar)
        -- your own faction stands out
        local me = ns.PlayerFaction()
        if (i == 1 and me == "A") or (i == 2 and me == "H") then b:LockHighlight() else b:UnlockHighlight() end
    end
    if f.profBar then
        f.profBar:SetShown(showBar)
        -- the taller profession header pushes the list down while it shows
        if not list.reanchoring and placeListTop(showBar) then
            -- redraw once with the new height (now, and next frame once the size has settled)
            list.reanchoring = true
            list:Refresh()
            list.reanchoring = nil
            C_Timer.After(0, function() list:Refresh() end)
            return
        end
        f.crumb:SetShown(not showBar)
        if showBar then f.profBar:SetProfession(info, shown, state.mode == "recipes" and "recipes" or "reagents") end
    end
    if state.mode == "reagents" or state.mode == "recipes" or state.mode == "home" then
        f.crumb:SetText(info and (ns.Color(info.color, info.name) .. ns.Gray("  " .. shown .. (state.mode == "recipes" and " recipes" or " reagents")))
            or (state.search ~= "" and ns.Gray(shown .. " found") or ns.Gray("Pick a profession")))
    else
        f.crumb:SetText(ns.Gray(shown .. " shown"))
    end
end

-- profession picker: when nothing is picked yet, the left column shows the professions as roomy cards
-- (yours big, with rank, skill and a skill bar; the rest smaller with how many reagents/recipes)
local function buildPicker(box)
    local A = ns.T.accent
    local MASK = "Interface\\CHARACTERFRAME\\TempPortraitAlphaMask"
    local sf = CreateFrame("ScrollFrame", nil, box)
    sf:SetPoint("TOPLEFT", 0, 0); sf:SetPoint("BOTTOMRIGHT", -12, 0)
    local content = CreateFrame("Frame", nil, sf); content:SetSize(LIST_W - 12, 10)
    sf:SetScrollChild(content)
    picker = { sf = sf, content = content, cards = {}, heads = {}, pos = 0 }
    picker.bar = Scrollbar(box, function(v) picker.pos = v; sf:SetVerticalScroll(v) end)
    picker.bar:SetPoint("TOPRIGHT", 0, 0); picker.bar:SetPoint("BOTTOMRIGHT", 0, 0)
    ns.SmoothScroll(sf, picker.bar, 48)

    local function head(i)
        local h = picker.heads[i]
        if not h then
            h = CreateFrame("Frame", nil, content); h:SetHeight(22)
            h.text = Text(h); h.text:SetPoint("BOTTOMLEFT", 2, 4)
            h.right = Text(h); h.right:SetPoint("BOTTOMRIGHT", -2, 4)
            h.line = h:CreateTexture(nil, "ARTWORK"); h.line:SetHeight(1)
            h.line:SetPoint("BOTTOMLEFT", 0, 0); h.line:SetPoint("BOTTOMRIGHT", 0, 0)
            h.line:SetColorTexture(A[1], A[2], A[3], 0.35)
            picker.heads[i] = h
        end
        return h
    end
    local baseLevel = content:GetFrameLevel() + 1
    local function card(i)
        local c = picker.cards[i]
        if c then return c end
        c = CreateFrame("Button", nil, content)
        c:SetFrameLevel(baseLevel)
        c.bg = c:CreateTexture(nil, "BACKGROUND"); c.bg:SetAllPoints(); c.bg:SetColorTexture(0.06, 0.06, 0.075, 0.92)
        -- on hover the card turns into a long rounded pill: the square card fades out under it
        -- same as the tabs: grey pill, black 1px border (a solid pill with the fill 1px smaller on top, so the edge is exact)
        c.rim = ns.Pill(c, "fill", "BACKGROUND", 2); c.rim:SetColor(0, 0, 0, 1); c.rim:SetAlpha(0)
        c.pill = ns.Pill(c, "fill", "BACKGROUND", 3); c.pill:SetColor(0.22, 0.23, 0.25, 1); c.pill:SetAlpha(0)
        c.edge = c:CreateTexture(nil, "ARTWORK", nil, 3); c.edge:SetWidth(3); c.edge:SetPoint("TOPLEFT"); c.edge:SetPoint("BOTTOMLEFT")
        c.edge:SetColorTexture(A[1], A[2], A[3], 1); c.edge:SetAlpha(0)
        c.ring = c:CreateTexture(nil, "ARTWORK"); c.ring:SetTexture(MASK)
        c.icon = c:CreateTexture(nil, "ARTWORK", nil, 1)
        local m = c.CreateMaskTexture and c:CreateMaskTexture()
        if m then m:SetTexture(MASK, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE"); m:SetAllPoints(c.icon); c.icon:AddMaskTexture(m) end
        c.name = c:CreateFontString(nil, "OVERLAY"); c.name:SetFontObject(ns.fontBig); c.name:SetJustifyH("LEFT")
        c.sub = Text(c); c.sub:SetJustifyH("LEFT")
        c.num = c:CreateFontString(nil, "OVERLAY"); c.num:SetJustifyH("RIGHT")
        c.unit = Text(c); c.unit:SetJustifyH("RIGHT")
        c.track = c:CreateTexture(nil, "ARTWORK"); c.track:SetHeight(3); c.track:SetColorTexture(1, 1, 1, 0.08)
        c.fill = c:CreateTexture(nil, "ARTWORK", nil, 1); c.fill:SetHeight(3); c.fill:SetColorTexture(A[1], A[2], A[3], 0.9)

        -- smooth pop-out hover animation (expands visual card + icon and raises frame level without shifting hitbox)
        c.pop = 0
        local function paintPop(k)
            local ox, oy = math.floor(4 * k + 0.5), math.floor(3 * k + 0.5)
            c:SetFrameLevel(k > 0.02 and (baseLevel + 10) or baseLevel)
            c.bg:SetAlpha(1 - k)
            c.rim:Place(c, ox, oy); c.rim:SetAlpha(k)
            c.pill:Place(c, ox - 1, oy - 1); c.pill:SetAlpha(k)
            c.edge:SetAlpha(0)
            local baseI = c.baseI or 22
            local curI = baseI * (1 + 0.16 * k)
            c.ring:SetSize(curI + 4, curI + 4)
            c.icon:SetSize(curI, curI)
        end
        c.paintPop = paintPop
        local drv = CreateFrame("Frame", nil, c)
        local function stepPop(_, el)
            local want = c:IsMouseOver() and 1 or 0
            if c.pop ~= want then
                local step = (el or 0.016) / 0.10
                c.pop = want > c.pop and math.min(want, c.pop + step) or math.max(want, c.pop - step)
                local ease = c.pop * (2 - c.pop)
                paintPop(ease)
            end
            if c.pop == want then drv:SetScript("OnUpdate", nil) end
        end
        local function wakePop() drv:SetScript("OnUpdate", stepPop) end

        c:SetScript("OnEnter", function(self)
            ns.HoverSound()
            wakePop()
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            local e, info = self.entry, ns.PROF[self.entry.prof]
            GameTooltip:AddLine(ns.Color(info.color, info.name))
            if e.skill then
                GameTooltip:AddDoubleLine("Your rank", e.rankName or "?", 0.6, 0.6, 0.65, 1, 1, 1)
                GameTooltip:AddDoubleLine("Your skill", e.skill .. (e.maxRank and (" of " .. e.maxRank) or ""), 0.6, 0.6, 0.65, A[1], A[2], A[3])
            end
            GameTooltip:AddDoubleLine(e.what .. " in Supplyline", e.count, 0.6, 0.6, 0.65, 1, 1, 1)
            GameTooltip:AddLine("Click to open", A[1], A[2], A[3])
            GameTooltip:Show()
        end)
        c:SetScript("OnLeave", function(self) wakePop(); GameTooltip:Hide() end)
        c:SetScript("OnHide", function(self) self.pop = 0; paintPop(0); drv:SetScript("OnUpdate", nil) end)
        c:SetScript("OnClick", function(self) ns.ShowDetails(self.entry) end)
        picker.cards[i] = c
        return c
    end

    function picker:Render(data)
        local y, ci, hi = 4, 0, 0
        local W = LIST_W - 22
        for _, e in ipairs(data) do
            if e.header then
                hi = hi + 1
                local h = head(hi)
                h:ClearAllPoints(); h:SetPoint("TOPLEFT", 4, -y); h:SetWidth(W)
                local mine = e.key == "hdr1"
                h.text:SetText(mine and ns.Accent("Your Professions") or ns.Gray(e.key == "hdr2" and "Other Professions" or "Professions"))
                h.right:SetText(e.right or "")
                h:Show()
                y = y + 22 + 8
            elseif e.prof then
                ci = ci + 1
                local c = card(ci)
                c.entry = e
                local info = ns.PROF[e.prof]
                local big = e.mine
                local H = big and 52 or 34
                local I = big and 32 or 22
                c.baseI = I
                c.pop = c:IsMouseOver() and 1 or 0
                c:ClearAllPoints(); c:SetPoint("TOPLEFT", 4, -y); c:SetSize(W, H)
                c.ring:ClearAllPoints(); c.ring:SetSize(I + 4, I + 4); c.ring:SetPoint("LEFT", 8, big and 2 or 0)
                local col = info.color or "ffffffff"
                local r, g, b = tonumber(col:sub(3, 4), 16) / 255, tonumber(col:sub(5, 6), 16) / 255, tonumber(col:sub(7, 8), 16) / 255
                c.ring:SetVertexColor(r, g, b, 0.9)
                c.icon:ClearAllPoints(); c.icon:SetSize(I, I); c.icon:SetPoint("CENTER", c.ring, "CENTER")
                c.icon:SetTexture(info.icon); c.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
                c.name:ClearAllPoints(); c.sub:ClearAllPoints(); c.num:ClearAllPoints(); c.unit:ClearAllPoints()
                c.name:SetText(ns.Color(col, info.name))
                if big then
                    c.name:SetPoint("TOPLEFT", c.ring, "TOPRIGHT", 10, 0)
                    c.sub:SetPoint("TOPLEFT", c.name, "BOTTOMLEFT", 0, -3)
                    c.sub:SetText(ns.Gray((e.rankName or "") .. "  -  " .. e.count .. " " .. e.what:lower()))
                    c.num:SetFontObject(ns.fontBig)
                    c.num:SetPoint("TOPRIGHT", -10, -9)   -- on the name line, clear of the rank line below
                    c.num:SetText(ns.Accent(e.skill) .. ns.Gray(e.maxRank and (" / " .. e.maxRank) or ""))
                    c.unit:SetText("")   -- the "Skill" column heading says what the number is
                    c.track:ClearAllPoints(); c.track:SetPoint("BOTTOMLEFT", 8, 6); c.track:SetPoint("BOTTOMRIGHT", -10, 6)
                    c.fill:ClearAllPoints(); c.fill:SetPoint("LEFT", c.track, "LEFT")
                    c.fill:SetWidth(math.max(1, (W - 18) * math.min(1, e.pct or 0)))
                    c.track:Show(); c.fill:Show()
                else
                    c.name:SetPoint("LEFT", c.ring, "RIGHT", 10, 0)
                    c.sub:SetText("")
                    c.num:SetFontObject(ns.font)
                    c.num:SetPoint("RIGHT", -10, 0)
                    c.num:SetText(ns.Color("ffd8d8d8", e.count))   -- the column heading says reagents or recipes
                    c.unit:SetText("")
                    c.track:Hide(); c.fill:Hide()
                end
                c.paintPop(c.pop)
                c:Show()
                y = y + H + (big and 8 or 5)
            end
        end
        for i = ci + 1, #picker.cards do picker.cards[i]:Hide() end
        for i = hi + 1, #picker.heads do picker.heads[i]:Hide() end
        content:SetHeight(y)
        local maxv = math.max(0, y - (sf:GetHeight() or 0))
        self.bar:SetMinMaxValues(0, maxv); self.bar:SetShown(maxv > 0)
        if self.pos > maxv then self.bar:SetValue(maxv) end
    end
    function picker:SetShown(v) sf:SetShown(v); if not v then self.bar:Hide() end end
end

local function buildList(parent)
    local box = CreateFrame("Frame", nil, parent)
    box:SetPoint("TOPLEFT", 10, PANE_TOP)
    box:SetPoint("BOTTOMLEFT", 10, 10)
    box:SetWidth(LIST_W)
    box:EnableMouseWheel(true)
    list.box = box
    list.bar = Scrollbar(box, function(v) list.offset = v; list:Refresh() end)
    list.bar:SetPoint("TOPRIGHT", 0, 0)
    list.bar:SetPoint("BOTTOMRIGHT", 0, 0)
    box:SetScript("OnMouseWheel", function(_, delta)
        local v = list.bar:GetValue() - delta * 3
        local lo, hi = list.bar:GetMinMaxValues()
        list.bar:SetValue(math.max(lo, math.min(hi, v)))
    end)
    for i = 1, MAX_ROWS do   -- enough rows for the tallest window; extra ones stay hidden
        local r = CreateFrame("Button", nil, box)
        r:SetHeight(ROW_H)
        r:SetPoint("TOPLEFT", 0, -(i - 1) * ROW_H)
        r:SetPoint("RIGHT", list.bar, "LEFT", -2, 0)
        r:RegisterForClicks("LeftButtonUp", "RightButtonUp")
        r.icon = r:CreateTexture(nil, "ARTWORK"); r.icon:SetSize(ROW_H - 2, ROW_H - 2); r.icon:SetPoint("LEFT")
        r.band = r:CreateTexture(nil, "BACKGROUND"); r.band:SetAllPoints(); r.band:SetColorTexture(ns.T.accent[1], ns.T.accent[2], ns.T.accent[3], 0.08); r.band:Hide()
        -- defined header strip: dark fill, cyan bar on the left, a hairline underneath
        r.hbg = r:CreateTexture(nil, "BACKGROUND", nil, -1); r.hbg:SetAllPoints(); r.hbg:SetColorTexture(0.11, 0.115, 0.13, 1); r.hbg:Hide()
        r.hbar = r:CreateTexture(nil, "BORDER"); r.hbar:SetPoint("TOPLEFT"); r.hbar:SetPoint("BOTTOMLEFT"); r.hbar:SetWidth(2)
        r.hbar:SetColorTexture(ns.T.accent[1], ns.T.accent[2], ns.T.accent[3], 1); r.hbar:Hide()
        r.hline = r:CreateTexture(nil, "BORDER"); r.hline:SetPoint("BOTTOMLEFT"); r.hline:SetPoint("BOTTOMRIGHT"); r.hline:SetHeight(1)
        r.hline:SetColorTexture(ns.T.accent[1], ns.T.accent[2], ns.T.accent[3], 0.35); r.hline:Hide()
        r.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        r.check = r:CreateTexture(nil, "OVERLAY")
        r.check:SetTexture("Interface\\AddOns\\Supplyline\\Media\\UI\\CheckCircle")
        r.check:SetSize(14, 14); r.check:SetPoint("RIGHT", -2, 0); r.check:Hide()
        -- rank headers: a rounded dark pill behind the row (the same look as the profession bar)
        r.pill = ns.Pill(r, "fill", "BACKGROUND", 0):Follow(r, 0, 0); r.pill:SetColor(0.05, 0.07, 0.09, 0.96); r.pill:Hide()
        -- profession badge: one icon (+n when several use it); hover lists them all
        local pb = CreateFrame("Button", nil, r, "BackdropTemplate")
        pb:SetSize(16, 16); pb:SetPoint("RIGHT", -2, 0)
        ns.SkinFrame(pb, { 0, 0, 0, 1 }, ns.T.border)
        pb.icon = pb:CreateTexture(nil, "ARTWORK"); pb.icon:SetPoint("TOPLEFT", 1, -1); pb.icon:SetPoint("BOTTOMRIGHT", -1, 1)
        pb.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        pb.n = pb:CreateFontString(nil, "OVERLAY"); pb.n:SetFontObject(ns.font); pb.n:SetPoint("RIGHT", pb, "LEFT", -2, 0)
        pb.n:SetTextColor(ns.T.accent[1], ns.T.accent[2], ns.T.accent[3])
        pb:RegisterForClicks("LeftButtonUp", "RightButtonUp")
        pb:SetScript("OnClick", function(_, button) r:Click(button) end)
        pb:SetScript("OnEnter", function(self)
            if not self.profs then return end
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            ns.ProfTooltip(GameTooltip, self.profs, self.title)
            GameTooltip:Show()
        end)
        pb:SetScript("OnLeave", function() GameTooltip:Hide() end)
        r.prof = pb
        r.right = Text(r); r.right:SetPoint("RIGHT", pb, "LEFT", -4, 0); r.right:SetJustifyH("RIGHT")
        r.text = Text(r); r.text:SetPoint("LEFT", r.icon, "RIGHT", 4, 0); r.text:SetPoint("RIGHT", r.right, "LEFT", -4, 0)
        r.text:SetWordWrap(false)
        -- skill bar under your own professions: faint track, cyan fill up to your skill
        r.track = r:CreateTexture(nil, "BORDER"); r.track:SetHeight(2)
        r.track:SetPoint("BOTTOMLEFT", r.icon, "BOTTOMRIGHT", 4, -1); r.track:SetPoint("RIGHT", -2, 0)
        r.track:SetColorTexture(1, 1, 1, 0.08); r.track:Hide()
        r.fill = r:CreateTexture(nil, "ARTWORK"); r.fill:SetHeight(2)
        r.fill:SetPoint("LEFT", r.track, "LEFT"); r.fill:SetPoint("TOP", r.track, "TOP")
        r.fill:SetColorTexture(ns.T.accent[1], ns.T.accent[2], ns.T.accent[3], 0.85); r.fill:Hide()
        -- selected and hover highlights are long rounded pills
        r.sel = ns.Pill(r, "fill", "BACKGROUND"):Follow(r, 2, 0); r.sel:SetColor(ns.T.accent[1], ns.T.accent[2], ns.T.accent[3], 0.2); r.sel:Hide()
        ns.Pill(r, "fill", "HIGHLIGHT"):Follow(r, 2, 0):SetColor(1, 1, 1, 0.08)
        r:SetScript("OnClick", function(self, button)
            local e = self.entry; if not e then return end
            if button == "RightButton" and e.itemID then
                ns.AddToList(e.itemID, 1); ns.Print("Added " .. ns.ItemName(e.itemID))
                return
            end
            if IsShiftKeyDown() and e.itemID then
                local link = select(2, C_Item.GetItemInfo(e.itemID))
                local insert = ChatEdit_InsertLink or (ChatFrameUtil and ChatFrameUtil.InsertLink)
                if link and insert then insert(link) end
                return
            end
            state.selected = e.key
            ns.ShowDetails(e)
            list:Refresh()
        end)
        r:SetScript("OnEnter", function(self)
            local e = self.entry
            if e and e.back then
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                GameTooltip:AddLine("Back to all professions")
                GameTooltip:Show()
                return
            end
            if e and e.prof and e.count then
                local info = ns.PROF[e.prof]
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                GameTooltip:AddLine(ns.Color(info.color, info.name))
                if e.skill then
                    GameTooltip:AddDoubleLine("Your rank", e.rankName or "?", 0.6, 0.6, 0.65, 1, 1, 1)
                    GameTooltip:AddDoubleLine("Your skill", e.skill .. (e.maxRank and (" of " .. e.maxRank) or ""), 0.6, 0.6, 0.65, 0, 0.81, 1)
                else
                    GameTooltip:AddLine("You don't have this profession.", 0.6, 0.6, 0.65)
                end
                GameTooltip:AddDoubleLine(e.what .. " in Supplyline", e.count, 0.6, 0.6, 0.65, 1, 1, 1)
                GameTooltip:AddLine("Click to open", ns.T.accent[1], ns.T.accent[2], ns.T.accent[3])
                GameTooltip:Show()
                return
            end
            if not e or not e.itemID then return end
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:SetItemByID(e.itemID)
            GameTooltip:Show()
        end)
        r:SetScript("OnLeave", function() GameTooltip:Hide() end)
        list.rows[i] = r
    end
end

----------------------------------------------------------------------------------------------------
-- filters and list data
----------------------------------------------------------------------------------------------------
local function profMatch(profString)
    if not state.prof then return true end
    for p in (profString or ""):gmatch("[^,]+") do if p == state.prof then return true end end
    return false
end

-- profession rows. Yours: name, rank, and skill out of the cap with a skill bar.
-- The rest: name and how many reagents/recipes Supplyline has. Each block labels its one number column.
local function professionRows(count)
    local mine = ns.PlayerProfs()
    local what = state.mode == "recipes" and "Recipes" or "Reagents"
    local yours, others = {}, {}
    for _, p in ipairs(ns.PROF_ORDER) do
        local info = ns.PROF[p]
        local n = count(p)
        if n > 0 then
            local e = { key = "p" .. p, prof = p, icon = info.icon, count = n, what = what, sort = info.name }
            if mine[p] then
                local _, maxRank = ns.PlayerProfInfo(ns.PROF_LINE[p])
                e.skill, e.maxRank, e.rankName, e.mine = mine[p], maxRank, ns.ProfRankName(maxRank), true
                e.text = ns.Color(info.color, info.name) .. (e.rankName and ns.Gray("  " .. e.rankName) or "")
                e.right = ns.Accent(e.skill) .. (maxRank and ns.Gray(" / " .. maxRank) or "")
                e.pct = maxRank and maxRank > 0 and e.skill / maxRank or nil
                yours[#yours + 1] = e
            else
                e.text = ns.Color(info.color, info.name)
                e.right = ns.Color("ffd8d8d8", n)
                others[#others + 1] = e
            end
        end
    end
    local function byName(a, b) return a.sort < b.sort end
    table.sort(yours, byName); table.sort(others, byName)
    local out = {}
    if #yours > 0 then
        out[#out + 1] = { key = "hdr1", header = true, text = ns.Accent("Your professions"), right = ns.Gray("Skill") }
        for _, e in ipairs(yours) do out[#out + 1] = e end
    end
    if #others > 0 then
        out[#out + 1] = { key = "hdr2", header = true, text = ns.Gray(#yours > 0 and "Other professions" or "Professions"), right = ns.Gray(what) }
        for _, e in ipairs(others) do out[#out + 1] = e end
    end
    return out
end

local function searchMatch(...)
    local s = state.search
    if s == "" then return true end
    for i = 1, select("#", ...) do
        local v = select(i, ...)
        if v and v:lower():find(s, 1, true) then return true end
    end
    return false
end

-- small inline profession icons (used in headers and tooltips)
local function profTags(profString)
    local out = {}
    for _, p in ipairs(profList(profString)) do out[#out + 1] = "|T" .. ns.PROF[p].icon .. ":14:14:0:0:64:64:5:59:5:59|t" end
    return table.concat(out, " ")
end
ns.ProfTags = profTags

-- "Used by" tooltip for a profession list
function ns.ProfTooltip(tt, profString, title)
    tt:AddLine(title or "Used by")
    for _, p in ipairs(profList(profString)) do
        local info = ns.PROF[p]
        tt:AddLine("|T" .. info.icon .. ":16:16:0:0:64:64:5:59:5:59|t  " .. ns.Color(info.color, info.name))
    end
end

local usedBy
local function recipesUsing(itemID)
    if not usedBy then
        usedBy = {}
        for sid, r in pairs(D.recipes) do
            local reag = r[5]
            for i = 1, #reag, 2 do
                local t = usedBy[reag[i]]; if not t then t = {}; usedBy[reag[i]] = t end
                t[#t + 1] = sid
            end
        end
    end
    return usedBy[itemID] or {}
end
ns.RecipesUsing = recipesUsing

local builders = {}
-- rank brackets for the recipe list; the one matching your skill starts open
local RANKS = { { "Apprentice", 1, 74 }, { "Journeyman", 75, 149 }, { "Expert", 150, 224 }, { "Artisan", 225, 300 }, { "Master", 301, 9999 } }
local function rankOf(skill) for i, rk in ipairs(RANKS) do if skill <= rk[3] then return i end end return #RANKS end
ns.RecipeRankOf = rankOf
state.openRanks = {}
local function groupByRank(rows)
    local prof = state.prof
    local mySkill = ns.PlayerProfInfo and ns.PlayerProfInfo(ns.LineOf and ns.LineOf(prof))
    local open = state.openRanks[prof]
    if not open then
        open = { [mySkill and rankOf(mySkill) or 1] = true }
        state.openRanks[prof] = open
    end
    local buckets = {}
    for _, e in ipairs(rows) do local i = rankOf(e.skill); buckets[i] = buckets[i] or {}; table.insert(buckets[i], e) end
    local out = {}   -- the way back is the profession bar's arrow (f.profBar)
    local searching = state.search ~= ""
    for i, rk in ipairs(RANKS) do
        local b = buckets[i]
        if b then
            local isOpen = searching or open[i]
            local mine = mySkill and rankOf(mySkill) == i
            local range = rk[3] >= 9999 and (rk[2] .. "+") or (rk[2] .. " - " .. rk[3])
            local label = rk[1]
            if prof == "FI" and rk[3] >= 9999 then label = "Lures and gear"; range = "over 300" end
            out[#out + 1] = { key = "rank" .. i, rankGroup = i, icon = isOpen and "Interface\\Buttons\\UI-MinusButton-Up" or "Interface\\Buttons\\UI-PlusButton-Up",
                text = ns.Accent(label) .. "  " .. ns.Gray(range),
                right = (mine and (ns.Color("ffffffff", "You " .. mySkill) .. ns.Gray("  ·  ")) or "") .. ns.Gray(#b) }
            if isOpen then for _, e in ipairs(b) do e.indent = true; out[#out + 1] = e end end
        end
    end
    return out
end
function builders.reagents()
    -- "Here: <zone>" filter: only reagents you can get in the zone you're standing in
    local here = state.hereOnly and C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player")
    local hereSet = here and ns.ZoneIndex()[here]
    if not state.prof and state.search == "" and not state.hereOnly then
        return professionRows(function(p)
            local n = 0
            for _, it in pairs(D.items) do if it[4] and (("," .. it[4] .. ","):find("," .. p .. ",", 1, true)) then n = n + 1 end end
            return n
        end)
    end
    local out = {}
    for id, it in pairs(D.items) do
        if profMatch(it[4]) and searchMatch(it[1]) and (not state.hereOnly or (hereSet and hereSet[id])) then
            out[#out + 1] = { key = "i" .. id, itemID = id, icon = it[3], text = ns.ItemColored(id), profs = it[4], sort = it[1] }
        end
    end
    table.sort(out, function(a, b) return a.sort < b.sort end)
    -- Fishing: every fish you can catch, in brackets by the fishing skill you need
    if state.prof == "FI" then
        local fish, other = {}, {}
        for _, e in ipairs(out) do
            local sk = ns.FishSkill(e.itemID)
            if sk then e.skill = sk; e.right = ns.Gray(sk); e.profs = nil; fish[#fish + 1] = e else other[#other + 1] = e end
        end
        table.sort(fish, function(a, b) if a.skill ~= b.skill then return a.skill < b.skill end return a.sort < b.sort end)
        local res = groupByRank(fish)
        if #other > 0 then
            local o = state.openRanks.FI
            local isOpen = state.search ~= "" or (o and o.other)
            res[#res + 1] = { key = "rankother", rankGroup = "other", icon = isOpen and "Interface\\Buttons\\UI-MinusButton-Up" or "Interface\\Buttons\\UI-PlusButton-Up",
                text = ns.Accent("Other fishing items"), right = ns.Gray(#other) }
            if isOpen then for _, e in ipairs(other) do e.indent = true; res[#res + 1] = e end end
        end
        return res
    end
    return out
end
-- "Learn At Your Level": inside a profession, the recipes your skill allows that you don't know yet,
-- grouped by where you get them. Worked out once per profession, skill and known-recipes change.
local LEARN_GROUPS = {
    { "trainer", "From A Trainer" },
    { "vendor",  "From A Vendor" },
    { "drop",    "Drops" },
    { "quest",   "Quests" },
    { "favor",   "" },   -- your faction's trade organisation; named when drawn
    { "rep",     "Reputation" },
    { "later",   "Not Available To You Yet" },
}
local learnCache = {}
ns.On("KNOWN_CHANGED", function() learnCache = {} end)
local function learnRows(prof)
    local line = ns.LineOf and ns.LineOf(prof)
    local skill = line and ns.PlayerSkill(line)
    if not skill then return nil end
    local ck = prof .. ":" .. skill
    local c = learnCache[ck]
    if not c then
        c = { groups = {}, unknownKnown = false, total = 0 }
        for sid, r in pairs(D.recipes) do
            if r[2] == prof and (r[3] or 0) <= skill then
                local known = ns.KnowsRecipe(sid)
                if known == nil then c.unknownKnown = true end
                if known ~= true then
                    local bl = ns.BestLearn(sid)
                    local kind = bl and bl.kind
                    if kind == "none" then kind = "later" end
                    local fav = ns.RecipeFavor(sid)
                    if fav and kind ~= "trainer" then kind = "favor" end
                    if kind and kind ~= "auto" then
                        c.groups[kind] = c.groups[kind] or {}
                        -- inside Enchanting every name starts "Enchant "; drop it so the rest fits
                        local name = (prof == "EN") and (r[1]:gsub("^Enchant ", "")) or r[1]
                        local right
                        if fav then right = ns.FavorTag() .. ns.Gray("  " .. fav[1])
                        elseif kind == "drop" then right = bl.chance or ""
                        elseif kind == "trainer" or kind == "quest" or kind == "rep" then right = ns.Gray(bl.short or "")
                        else right = "" end
                        table.insert(c.groups[kind], { key = "L" .. kind .. sid, spellID = sid, icon = r[4] and ns.ItemIcon(r[4]) or 134400,
                            text = r[4] and ns.QualityText(r[4], name) or name, right = right, fit = true,
                            zone = (kind == "drop" or kind == "vendor" or kind == "later") and bl.zone or nil,
                            skill = r[3] or 0, sort = name })
                        c.total = c.total + 1
                    end
                end
            end
        end
        -- zone groups (drops, vendors) read by zone A-Z, then by skill; the rest by skill
        for _, g in pairs(c.groups) do
            table.sort(g, function(a, b)
                if (a.zone or "") ~= (b.zone or "") then return (a.zone or "") < (b.zone or "") end
                if a.skill ~= b.skill then return a.skill > b.skill end
                return a.sort < b.sort
            end)
        end
        learnCache[ck] = c
    end
    local open = state.openRanks[prof]
    if not open then open = {}; state.openRanks[prof] = open end
    local out = {}
    local pname = ns.PROF[prof] and ns.PROF[prof].name or prof
    out[#out + 1] = { key = "Lhead", header = true, section = true, text = ns.Accent("Learn At Your Level"), right = ns.Gray(c.total .. " To Learn") }
    if c.unknownKnown then
        out[#out + 1] = { key = "Lhint", header = true, note = true, text = ns.Gray("Open " .. pname .. " once to hide known recipes.") }
    end
    for _, g in ipairs(LEARN_GROUPS) do
        local rows = c.groups[g[1]]
        if rows and #rows > 0 then
            local gk = "L_" .. g[1]
            local isOpen = open[gk]
            local label = g[2]
            if g[1] == "favor" then label = ns.TradeOrg().name end
            out[#out + 1] = { key = gk, rankGroup = gk, icon = isOpen and "Interface\\Buttons\\UI-MinusButton-Up" or "Interface\\Buttons\\UI-PlusButton-Up",
                text = (g[1] == "later" and ns.Gray(label)) or (g[1] == "favor" and ns.Gold(label)) or ns.Accent(label), right = ns.Gray(#rows) }
            if isOpen then
                local zoneCount, lastZone = {}, nil
                for _, e in ipairs(rows) do if e.zone then zoneCount[e.zone] = (zoneCount[e.zone] or 0) + 1 end end
                for _, e in ipairs(rows) do
                    if e.zone and e.zone ~= lastZone then
                        lastZone = e.zone
                        out[#out + 1] = { key = gk .. ":" .. e.zone, header = true, zoneHead = true,
                            text = ns.Color(ns.ZONE_HEX, e.zone), right = ns.Gray(zoneCount[e.zone]) }
                    end
                    e.indent = true; out[#out + 1] = e
                end
            end
        end
    end
    if c.total == 0 and not c.unknownKnown then
        out[#out + 1] = { key = "Lnone", header = true, note = true, text = ns.Green("All known up to " .. skill .. ".") }
    end
    out[#out + 1] = { key = "Lall", header = true, section = true, text = ns.Accent("All Recipes") }
    return out
end

function builders.recipes()
    if not state.prof and state.search == "" then
        return professionRows(function(p)
            local n = 0
            for _, r in pairs(D.recipes) do if r[2] == p then n = n + 1 end end
            return n
        end)
    end
    local out = {}
    for sid, r in pairs(D.recipes) do
        local ok = profMatch(r[2]) and searchMatch(r[1])
        if not ok and state.search ~= "" and profMatch(r[2]) then
            local reag = r[5]
            for i = 1, #reag, 2 do if searchMatch(ns.ItemName(reag[i])) then ok = true break end end
        end
        if ok then
            local info = ns.PROF[r[2]]
            local fav = ns.RecipeFavor(sid)
            out[#out + 1] = { key = "r" .. sid, spellID = sid, icon = r[4] and ns.ItemIcon(r[4]) or 134400,
                text = r[4] and ns.QualityText(r[4], r[1]) or r[1], right = (fav and (ns.FavorTag() .. "  ") or "") .. ns.Gray(r[3] or ""),
                profs = r[2], profTitle = "Profession", sort = r[1], skill = r[3] or 0 }
        end
    end
    -- inside a profession, sort by skill and fold into rank brackets (Apprentice, Journeyman, Expert, Artisan)
    if state.prof then
        table.sort(out, function(a, b) if a.skill ~= b.skill then return a.skill < b.skill end return a.sort < b.sort end)
        local ranked = groupByRank(out)
        local learn = state.search == "" and learnRows(state.prof)
        if learn then
            for _, e in ipairs(ranked) do learn[#learn + 1] = e end
            return learn
        end
        return ranked
    else
        table.sort(out, function(a, b) if a.sort == b.sort then return a.spellID < b.spellID end return a.sort < b.sort end)
    end
    return out
end
function builders.zones()
    local out = {}
    local idx = ns.ZoneIndex()
    local here = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player")
    for map, items in pairs(idx) do
        local n = 0
        for id in pairs(items) do if D.items[id] and profMatch(D.items[id][4]) then n = n + 1 end end
        local name = ns.ZoneName(map)
        if n > 0 and searchMatch(name) then
            out[#out + 1] = { key = "z" .. map, mapID = map, icon = "Interface\\Icons\\INV_Misc_Map_01", text = (map == here and ns.Green(name .. " (you are here)") or name),
                right = ns.Gray(n), sort = (map == here and "" or name) }
        end
    end
    table.sort(out, function(a, b) return a.sort < b.sort end)
    return out
end
function builders.help() local saved = state.prof; state.prof = nil; local r = builders.reagents(); state.prof = saved; return r end
function builders.home() local saved = state.prof; state.prof = nil; local r = builders.reagents(); state.prof = saved; return r end
function builders.planner()
    local out = {}
    for sid, n in pairs(SupplylineDB.plan or {}) do
        local r = D.recipes[sid]
        if r then
            out[#out + 1] = { key = "r" .. sid, spellID = sid, icon = r[4] and ns.ItemIcon(r[4]) or 134400, text = r[1],
                right = ns.Accent("\195\151" .. n), profs = r[2], profTitle = "Profession", sort = r[1] }
        end
    end
    table.sort(out, function(a, b) return a.sort < b.sort end)
    if #out == 0 then out[1] = { key = "none", header = true, text = ns.Gray("Nothing planned yet - open a recipe and press Plan.") } end
    return out
end
local shopDone = {}   -- item -> done at the last rebuild; a change to done flags a one-time pop
function builders.shopping()
    local out = {}
    for id, need in pairs(SupplylineDB.list) do
        if searchMatch(ns.ItemName(id)) then
            local have = ns.ItemCount(id)
            local txt = math.min(have, need) .. "/" .. need
            local done = have >= need
            out[#out + 1] = { key = "i" .. id, itemID = id, icon = ns.ItemIcon(id), text = ns.ItemColored(id),
                right = done and ns.Green(txt) or txt, sort = (done and "1" or "0") .. ns.ItemName(id),
                done = done, pop = done and shopDone[id] == false or nil }
            shopDone[id] = done
        end
    end
    table.sort(out, function(a, b) return a.sort < b.sort end)
    return out
end

local function rebuild()
    if not f then return end
    list.data = builders[state.mode]()
    list:Refresh()
end
ns.RebuildBrowser = rebuild

----------------------------------------------------------------------------------------------------
-- detail pane (scrolling lines)
----------------------------------------------------------------------------------------------------
local detail = { lines = {}, used = 0, expanded = {} }
local mapEntries = {}      -- sources on the current page that have map positions (for the embedded map)

local function detailLine()
    detail.used = detail.used + 1
    local l = detail.lines[detail.used]
    if not l then
        l = CreateFrame("Button", nil, detail.content)
        l:RegisterForClicks("LeftButtonUp", "RightButtonUp")
        l.text = Text(l); l.text:SetPoint("TOPLEFT", 0, -1); l.text:SetPoint("RIGHT", -4, 0); l.text:SetWordWrap(true)
        l.sub = Text(l); l.sub:SetPoint("TOPLEFT", l.text, "BOTTOMLEFT", 12, -1); l.sub:SetPoint("RIGHT", -4, 0); l.sub:SetWordWrap(true)
        l.sub:SetTextColor(0.75, 0.75, 0.75)
        l.right = Text(l); l.right:SetPoint("TOPRIGHT", -4, -1); l.right:SetJustifyH("RIGHT"); l.right:SetWordWrap(false)
        l.right2 = Text(l); l.right2:SetPoint("TOPRIGHT", l.right, "TOPLEFT", 0, 0); l.right2:SetJustifyH("RIGHT"); l.right2:SetWordWrap(false)
        local hl = l:CreateTexture(nil, "HIGHLIGHT"); hl:SetAllPoints(); hl:SetColorTexture(1, 1, 1, 0.06)
        l.sel = l:CreateTexture(nil, "BACKGROUND"); l.sel:SetAllPoints(); l.sel:SetColorTexture(ns.T.accent[1], ns.T.accent[2], ns.T.accent[3], 0.18); l.sel:Hide()
        -- section heading strip: dark band, cyan bar on the left, hairline under it
        l.hbg = l:CreateTexture(nil, "BACKGROUND", nil, -1); l.hbg:SetAllPoints(); l.hbg:SetColorTexture(0.11, 0.115, 0.13, 1); l.hbg:Hide()
        l.hbar = l:CreateTexture(nil, "BORDER"); l.hbar:SetPoint("TOPLEFT"); l.hbar:SetPoint("BOTTOMLEFT"); l.hbar:SetWidth(2)
        l.hbar:SetColorTexture(ns.T.accent[1], ns.T.accent[2], ns.T.accent[3], 1); l.hbar:Hide()
        l.hline = l:CreateTexture(nil, "BORDER"); l.hline:SetPoint("BOTTOMLEFT"); l.hline:SetPoint("BOTTOMRIGHT"); l.hline:SetHeight(1)
        l.hline:SetColorTexture(ns.T.accent[1], ns.T.accent[2], ns.T.accent[3], 0.35); l.hline:Hide()
        l:SetScript("OnClick", function(self, button) if self.onClick then self.onClick(button, self) end end)
        l:SetScript("OnEnter", function(self)
            if not self.tip then return end
            GameTooltip:SetOwner(self, "ANCHOR_LEFT")
            self.tip(GameTooltip)
            GameTooltip:Show()
        end)
        l:SetScript("OnLeave", function() GameTooltip:Hide() end)
        detail.lines[detail.used] = l
    end
    l.onClick, l.tip = nil, nil
    l.sel:Hide()
    l.isHead = nil; l.hbg:Hide(); l.hbar:Hide(); l.hline:Hide()
    l.text:ClearAllPoints(); l.text:SetPoint("TOPLEFT", 0, -1); l.text:SetPoint("RIGHT", -4, 0)
    l.text:SetFontObject(ns.font)
    l.text:SetText(""); l.sub:SetText(""); l.right:SetText(""); l.right2:SetText("")
    l.text:SetWordWrap(true); l.cols = nil
    l.right:ClearAllPoints(); l.right:SetPoint("TOPRIGHT", -4, -1); l.right:SetWidth(0)
    l:Show()
    return l
end

local function layoutDetail()
    local y = 0
    local width = (detail.width or detail.scroll:GetWidth()) - 14
    local c = detail.card
    local scrollTop = -80
    if c and c:IsShown() and c.mode == "verdict" then
        c:SetWidth(width)
        local h = c.v.Layout(width)
        c:SetHeight(h)
        scrollTop = -80 - h - 10
    elseif c and c:IsShown() then
        c:SetWidth(width)
        for _, fs in ipairs({ c.title, c.detail, c.extra }) do fs:SetWidth(width - 20) end
        local h = 10 + (c.label:GetStringHeight() or 0) + 4 + (c.title:GetStringHeight() or 0) + 4 + (c.detail:GetStringHeight() or 0)
        if (c.extra:GetText() or "") ~= "" then h = h + 6 + (c.extra:GetStringHeight() or 0) end
        local anyBtn = false
        for _, b in ipairs(c.buttons) do if b:IsShown() then anyBtn = true end end
        if anyBtn then h = h + 30 end
        h = h + 10
        c:SetHeight(h)
        scrollTop = -80 - h - 10
    end
    if detail.scroll then
        detail.scroll:ClearAllPoints()
        detail.scroll:SetPoint("TOPLEFT", 0, scrollTop)
        detail.scroll:SetPoint("BOTTOMRIGHT", -12, 0)
    end
    if detail.bar then
        detail.bar:ClearAllPoints()
        detail.bar:SetPoint("TOPRIGHT", 0, scrollTop)
        detail.bar:SetPoint("BOTTOMRIGHT", 0, 0)
    end
    for i = 1, detail.used do
        local l = detail.lines[i]
        l:ClearAllPoints()
        l:SetPoint("TOPLEFT", detail.content, "TOPLEFT", l.indent or 0, -y)
        local lw = width - (l.indent or 0)
        l:SetWidth(lw)
        local rt = l.right:GetText()
        local rw = (rt and rt ~= "") and ((l.right:GetStringWidth() or 0) + 12) or 0
        if l.cols then rw = l.cols + 12 end
        -- the text is pinned to the row's right edge, so pin it short of the right-hand column instead
        -- (a width alone doesn't override the pin, and the text would run under the numbers)
        l.text:SetPoint("RIGHT", l, "RIGHT", -(4 + rw), 0)
        l.text:SetWidth(lw - 4 - rw)
        l.sub:SetWidth(lw - 16)
        if l.isHead and i > 1 then                      -- breathing room before every section
            local prev = detail.lines[i - 1]
            y = y + ((prev and prev.text:GetText() == " ") and 2 or 14)
        end
        local h = (l.text:GetStringHeight() or 0) + 3
        if l.isHead then h = (l.text:GetStringHeight() or 0) + 10 end
        if (l.sub:GetText() or "") ~= "" then h = h + (l.sub:GetStringHeight() or 0) + 2 end
        if l.isHead then l:SetPoint("TOPLEFT", detail.content, "TOPLEFT", 0, -y) end
        l:SetHeight(h)
        if l.gap then h = h + l.gap end
        y = y + h
    end
    for i = detail.used + 1, #detail.lines do detail.lines[i]:Hide() end
    detail.content:SetSize(width, math.max(y, 1))
    local maxScroll = math.max(0, y - detail.scroll:GetHeight())
    detail.bar:SetMinMaxValues(0, maxScroll)
    detail.bar:SetShown(maxScroll > 0)
    detail.bar:SetValue(0)
end

local showIdle
local function clearDetail()
    detail.idle = false
    if detail.watermark then detail.watermark:Hide() end
    detail.recMap = nil
    mapEntries = {}
    if detail.card then detail.card:Hide() end
    detail.used = 0
    for _, l in ipairs(detail.lines) do l:Hide(); l.indent = nil; l.gap = nil end
end

-- section heading: a defined strip with the title on the left and a count (or note) on the right
local function addHeading(text, right)
    local l = detailLine()
    l.isHead = true; l.indent = 0; l.gap = 6
    l.hbg:Show(); l.hbar:Show(); l.hline:Show()
    l.text:SetFontObject(ns.fontBig)
    l.text:ClearAllPoints(); l.text:SetPoint("TOPLEFT", 10, -4); l.text:SetPoint("RIGHT", -4, 0)
    l.text:SetWordWrap(false)
    l.text:SetText(ns.Accent(text))
    l.right:ClearAllPoints(); l.right:SetPoint("TOPRIGHT", -8, -5)
    l.right:SetText(right and ns.Gray(right) or "")
    return l
end

local function addText(text, sub, indent)
    local l = detailLine()
    l.text:SetText(text or ""); l.sub:SetText(sub or ""); l.indent = indent or 8
    return l
end

local function addSpacer()
    local l = detailLine(); l.text:SetText(" "); l.indent = 0
end

local function selectLine(line)
    for i = 1, detail.used do detail.lines[i].sel:Hide() end
    if line then line.sel:Show() end
end

-- entry click: left = show on the embedded map (or waypoint when the map is hidden), right = waypoint
local function sourceClick(entry)
    return function(button, line)
        if button == "LeftButton" and mapOn() and ns.MiniMap.frame and (entry.spawns or entry.where) then
            selectLine(line)
            ns.MiniMap:Show(mapEntries, entry)
            return
        end
        if entry.map then
            if button == "RightButton" then ns.OpenMap(entry.map) else ns.OpenMap(entry.map) end
            return
        end
        if not entry.spawns then return end
        local map, x, y = ns.NearestPoint(entry.spawns)
        if not map then ns.Print("No map position known for " .. (entry.name or "this")); return end
        if button == "RightButton" or mapOn() then ns.SetWaypoint(map, x, y, entry.name)
        else ns.OpenMap(map) end
    end
end

local function plainText(s) return (s or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "") end

-- the answer card at the top of the details: the best way for you, with the buttons to do it
local function showCard(a, extra, buttons)
    local c = detail.card
    if not a then c:Hide(); detail.cardH = 0; return end
    c.SetMode("text")
    c.label:SetText(ns.Gray(a.label or "Best way for you"))
    c.title:SetText(a.title or "")
    c.detail:SetText(a.detail or "")
    c.extra:SetText(extra or "")
    for i, b in ipairs(c.buttons) do
        local spec = buttons and buttons[i]
        if spec then b:SetText(spec[1]); b.fn = spec[2]; b:SetWidth(spec[3] or 100); b:Show() else b:Hide() end
    end
    c:Show()
    detail.cardH = nil   -- measured in layoutDetail
end
ns.ShowAnswerCard = showCard

-- one source line, with its clicks
local function registerEntry(s, e)
    local mappable = e.kind and e.kind ~= "note" and not e.itemID and not e.map and e.name
    if mappable or (e.spawns and (not e.map or e.zoneWide)) then
        e.key = s.key
        if not e.spawns then e.where = e.sub end
        if e.spawns then mapEntries[#mapEntries + 1] = e end
    end
    return mappable
end

local function renderEntry(s, e, text, sub, indent, big)
    local mappable = e.mappable
    local l = addText(text, sub, indent)
    if big then l.text:SetFontObject(ns.fontBig) end
    if e.spawns or e.map or (mappable and mapOn()) then
        l.onClick = sourceClick(e)
        l.tip = function(tt)
            tt:AddLine(e.name or "")
            if mapOn() and not e.map then
                tt:AddLine(e.spawns and "Click: show on the map" or "Click: where it is", 1, 1, 1)
                if e.spawns then tt:AddLine("Right-click: waypoint to the nearest spot", 1, 1, 1) end
            else
                tt:AddLine("Click: waypoint to the nearest spot", 1, 1, 1)
                tt:AddLine("Right-click: open the map there", 1, 1, 1)
            end
        end
    elseif e.itemID then
        l.onClick = function() if D.items[e.itemID] then ns.ShowItem(e.itemID) end end
        l.tip = function(tt) tt:SetItemByID(e.itemID) end
    end
    if e.craft then
        local r = e.craft[5]
        for i = 1, #r, 2 do
            local rid = r[i]
            local have = ns.ItemCount(rid)
            local sl = addText(ns.Gray(r[i + 1] .. "x  ") .. ns.ItemColored(rid), nil, 24)
            sl.right:SetText(have >= r[i + 1] and ns.Green("have " .. have) or ns.Gray("have " .. have))
            sl.onClick = function(button)
                if button == "RightButton" then ns.AddToList(rid, r[i + 1]) ns.Print("Added " .. ns.ItemName(rid))
                elseif D.items[rid] then ns.ShowItem(rid) end
            end
            sl.tip = function(tt) tt:SetItemByID(rid); tt:AddLine("Click: open   Right-click: add to list", 0.5, 0.8, 1) end
        end
    end
    return l
end

-- the text of a source with its name made the main thing: white name, the rest grey
local function nameFirst(e)
    local t = e.text or ""
    if e.block then return ns.Color("ffb0b0b0", e.name or plainText(t)) .. "  " .. ns.Red(e.block) end
    local rest = t
    if e.name and t:sub(1, #e.name) == e.name then rest = t:sub(#e.name + 1) end
    return ns.Color(ns.MOB_HEX, e.name or "") .. ns.Tint("ff9a9aa2", rest) .. (e.warn and ("  " .. ns.Color("ffff9933", e.warn)) or "")
end

-- sections shown as zones you open (mob drops, skinning, herbs); ore and fish stay as plain lists
local function groupable(s)
    if s.key == "mobs" or s.key == "skin" then return true end
    if s.key == "nodes" then
        for _, e in ipairs(s.entries) do if not (e.req and e.req[1] == ns.SKILL.herb) then return false end end
        return true
    end
    return false
end

local COL_N, COL_P = 52, 56
local function renderGrouped(s, list)
    local here = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player")
    local groups, order = {}, {}
    local function add(key, label, map, e)
        local g = groups[key]
        if not g then g = { key = key, label = label, map = map, list = {}, best = 0, usable = false }; groups[key] = g; order[#order + 1] = g end
        g.list[#g.list + 1] = e
        if (e.chance or 0) > (g.bestAny or 0) then g.bestAny = e.chance end
        if not e.block then
            g.usable = true
            if (e.chance or 0) > g.best then g.best = e.chance or 0 end
        end
    end
    for _, e in ipairs(list) do
        local any = false
        for map in pairs(e.spawns or {}) do add("m" .. map, ns.ZoneName(map), map, e); any = true end
        if not any then
            local where = plainText(e.sub or "")
            if where == "" then where = "Location unknown" end
            add("u" .. where, where, nil, e)
        end
    end
    local rec = detail.recMap
    table.sort(order, function(a, b)
        if rec and (a.map == rec) ~= (b.map == rec) then return a.map == rec end
        if (a.map == here) ~= (b.map == here) then return a.map == here end
        if a.usable ~= b.usable then return a.usable end
        if a.best ~= b.best then return a.best > b.best end
        return a.label < b.label
    end)
    -- the best zone starts open
    local ex = detail.expanded
    local anyOpen = false
    for _, g in ipairs(order) do if ex[s.key .. g.key] then anyOpen = true end end
    if not anyOpen and order[1] and not ex[s.key .. "_init"] then ex[s.key .. order[1].key] = true; ex[s.key .. "_init"] = true end
    local cap = addText(ns.Gray("Zone"), nil, 2)
    cap.cols = COL_N + COL_P
    cap.right:ClearAllPoints(); cap.right:SetPoint("TOPRIGHT", -4, -1); cap.right:SetWidth(COL_P); cap.right:SetText(ns.Gray("Best"))
    cap.right2:SetWidth(COL_N); cap.right2:SetText(ns.Gray(s.key == "nodes" and "Herbs" or "Mobs"))
    cap.tip = function(tt) tt:AddLine("Columns"); tt:AddLine((s.key == "nodes" and "Herbs" or "Mobs") .. ": how many in that zone carry it.", 1, 1, 1, true); tt:AddLine("Best: the highest drop chance among them.", 1, 1, 1, true) end
    for _, g in ipairs(order) do
        local open = ex[s.key .. g.key]
        local zl = addText((open and ns.Accent("-  ") or ns.Gray("+  ")) .. ns.Color(open and ns.ZONE_HEX or "ff7fdcf5", g.label) ..
            (g.map == here and ns.Color("ff40d040", "  (you're here)") or "") .. (g.map and g.map == rec and ns.Color("ffffcc33", "  Recommended") or ""), nil, 8)
        zl.text:SetFontObject(ns.fontBig)
        zl.text:SetWordWrap(false)
        -- two tidy columns on the right: how many, and the best drop chance
        zl.cols = COL_N + COL_P
        zl.right:ClearAllPoints(); zl.right:SetPoint("TOPRIGHT", -4, -3); zl.right:SetWidth(COL_P)
        zl.right:SetText(g.best > 0 and ns.Chance(g.best) or ((g.bestAny or 0) > 0 and ns.Gray(plainText(ns.Chance(g.bestAny)))) or ns.Gray("-"))
        zl.right2:SetWidth(COL_N); zl.right2:SetText(ns.Gray(#g.list))
        zl.onClick = function()
            ex[s.key .. g.key] = not open or nil
            if not open and g.map and ns.MiniMap.frame then ns.MiniMap:ScrollToZone(g.map) end
            detail.rerender()
        end
        zl.tip = function(tt)
            tt:AddLine(g.label)
            tt:AddDoubleLine(s.key == "nodes" and "Herbs here" or "Mobs here", #g.list, 0.6, 0.6, 0.65, 1, 1, 1)
            if g.best > 0 then tt:AddDoubleLine("Best drop chance", ns.Chance(g.best), 0.6, 0.6, 0.65, 1, 1, 1) end
            tt:AddLine(open and "Click to close" or "Click to see them", ns.T.accent[1], ns.T.accent[2], ns.T.accent[3])
        end
        if open then
            for _, e in ipairs(g.list) do
                -- name and level on the left, the drop chance lined up under "Best"
                local saved = e.text
                local ch = e.chance and e.chance > 0 and ns.Chance(e.chance)
                if ch and e.text then
                    local a, b = e.text:find(ch, 1, true)
                    if a then e.text = (e.text:sub(1, a - 1) .. e.text:sub(b + 1)):gsub("%s+$", ""):gsub("  +", "  ") end
                end
                local el = renderEntry(s, e, nameFirst(e), nil, 26, true)
                e.text = saved
                el.text:SetWordWrap(true)                -- a long name wraps rather than running under "Best"
                el.cols = COL_P
                el.right:ClearAllPoints(); el.right:SetPoint("TOPRIGHT", -4, -3); el.right:SetWidth(COL_P)
                el.right:SetText(ch or "")
            end
        end
    end
end

local function renderSections(sections)
    for _, s in ipairs(sections) do
        local c = ns.PIN_COLOR[s.key]
        local swatch = c and (s.key == "nodes" and ns.GatherIcons() or ns.KeyIcon(s.key)) or ""
        -- what you can use first; with "Only what I can use" on, the rest is hidden behind one line
        local usableList, blocked, hidden = {}, {}, 0
        for _, e in ipairs(s.entries) do
            e.block, e.warn = ns.EntryCheck(e)
            if e.block then
                if ns.OnlyUsable() then hidden = hidden + 1 else blocked[#blocked + 1] = e end
            else usableList[#usableList + 1] = e end
        end
        for _, e in ipairs(blocked) do usableList[#usableList + 1] = e end
        local shownN = #usableList
        addHeading(swatch .. s.title, s.headRight or (#s.entries > 1 and (hidden > 0 and (shownN .. " of " .. #s.entries) or tostring(#s.entries))) or nil)
        for _, e in ipairs(usableList) do e.mappable = registerEntry(s, e) end
        if groupable(s) and #usableList > 0 then
            renderGrouped(s, usableList)
        else
            if s.key == "fish" then
                local cap = addText(ns.Gray("Zone and fishing skill needed"), nil, 2)
                cap.cols = COL_P
                cap.right:ClearAllPoints(); cap.right:SetPoint("TOPRIGHT", -4, -1); cap.right:SetWidth(COL_P); cap.right:SetText(ns.Gray("Catch"))
                cap.tip = function(tt) tt:AddLine("Fishing"); tt:AddLine("Skill: the fishing skill the zone needs. Green: no getaways. Yellow: you can fish here but some get away. Red: not yet.", 1, 1, 1, true); tt:AddLine("Catch: the chance a cast lands this fish.", 1, 1, 1, true) end
            end
            for _, e in ipairs(usableList) do
                local txt = e.text
                if e.kind == "fish" then -- the coloured skill already says whether you can fish there
                elseif e.block then txt = ns.Gray(plainText(txt)) .. "  " .. ns.Red(e.block)
                elseif e.warn then txt = txt .. "  " .. ns.Color("ffff9933", e.warn) end
                local el = renderEntry(s, e, txt, e.sub)
                if e.right then
                    el.right:ClearAllPoints(); el.right:SetPoint("TOPRIGHT", -4, -1)
                    if e.kind == "fish" or e.kind == "cont" then el.cols = COL_P; el.right:SetWidth(COL_P) end
                    el.right:SetText(e.right)
                end
            end
        end
        if hidden > 0 then
            local hl = addText(ns.Gray(string.format("%d more you can't use yet - ", hidden)) .. ns.Accent("Show them"), nil, 8)
            hl.onClick = function() SupplylineDB.onlyUsable = false; ns.Fire("USABLE_CHANGED") end
            hl.tip = function(tt) tt:AddLine("Show everything"); tt:AddLine("Other faction, far above your level, above your skill or behind reputation.", 1, 1, 1, true) end
        end
        if s.footer then addText(s.footer, nil, 8) end
        addSpacer()
    end
end

----------------------------------------------------------------------------------------------------
-- Buy vs. farm verdict: a stepper row, two boxes side by side (buy | farm) with a "Recommended" badge
-- on the winner, and a row of buttons with the estimate on the right
----------------------------------------------------------------------------------------------------
local PAD, GAP, BOX_PAD = 12, 12, 10
local BUY_BORDER, BUY_FILL = { 0.38, 0.16, 0.16, 0.9 }, { 0.08, 0.04, 0.045, 0.9 }
local FARM_FILL_ON, FARM_FILL_OFF = { 0.02, 0.08, 0.11, 0.95 }, { 0.05, 0.055, 0.065, 0.95 }

-- border beam: a soft cyan streak that sweeps along the recommended box's top border (3.2s, linear,
-- ~45% alpha), clipped to the border. A native looping animation that runs only while the box shows.
local BEAM_W = 72
local function beamFor(box)
    if box.beam then return box.beam end
    local A = ns.T.accent
    local clip = CreateFrame("Frame", nil, box)
    clip:SetPoint("TOPLEFT", box, "TOPLEFT", 2, 0); clip:SetPoint("TOPRIGHT", box, "TOPRIGHT", -2, 0)
    clip:SetHeight(2)
    if clip.SetClipsChildren then clip:SetClipsChildren(true) end
    clip:SetFrameLevel(box:GetFrameLevel() + 3)
    local streak = CreateFrame("Frame", nil, clip)
    streak:SetSize(BEAM_W, 2); streak:SetPoint("LEFT", clip, "LEFT", -BEAM_W, 0)
    local l = streak:CreateTexture(nil, "OVERLAY"); l:SetColorTexture(1, 1, 1, 1)
    l:SetPoint("TOPLEFT"); l:SetPoint("BOTTOMLEFT"); l:SetWidth(BEAM_W / 2)
    local r = streak:CreateTexture(nil, "OVERLAY"); r:SetColorTexture(1, 1, 1, 1)
    r:SetPoint("TOPRIGHT"); r:SetPoint("BOTTOMRIGHT"); r:SetWidth(BEAM_W / 2)
    if l.SetGradient and CreateColor then
        l:SetGradient("HORIZONTAL", CreateColor(A[1], A[2], A[3], 0), CreateColor(A[1], A[2], A[3], 1))
        r:SetGradient("HORIZONTAL", CreateColor(A[1], A[2], A[3], 1), CreateColor(A[1], A[2], A[3], 0))
    else
        l:SetVertexColor(A[1], A[2], A[3], 0.6); r:SetVertexColor(A[1], A[2], A[3], 0.6)
    end
    streak:SetAlpha(0.45)
    local ag = streak:CreateAnimationGroup()
    local mv = ag:CreateAnimation("Translation"); mv:SetDuration(3.2); mv:SetSmoothing("NONE")
    ag:SetLooping("REPEAT")
    clip.anim, clip.move = ag, mv
    function clip:Run()
        local w = self:GetWidth() or 0
        if w < 20 or not self:IsVisible() then self.anim:Stop(); return end
        self.move:SetOffset(w + BEAM_W, 0)
        self.anim:Stop(); self.anim:Play()
    end
    clip:SetScript("OnShow", function(self) self:Run() end)
    clip:SetScript("OnHide", function(self) self.anim:Stop() end)
    box.beam = clip
    return clip
end

function ns.BuildVerdict(card)
    local A = ns.T.accent
    local v = CreateFrame("Frame", nil, card)
    v:SetAllPoints()
    v:Hide()
    card.v = v

    -- row 1: what this is, and the quantity stepper
    v.title = Text(v); v.title:SetPoint("TOPLEFT", PAD, -PAD); v.title:SetWordWrap(false)
    v.sub = v:CreateFontString(nil, "OVERLAY"); v.sub:SetFontObject(ns.fontMicro or ns.font)
    v.sub:SetPoint("TOPLEFT", v.title, "BOTTOMLEFT", 0, -3); v.sub:SetJustifyH("LEFT"); v.sub:SetWordWrap(false)
    local function setQty(q, fromUser)
        local id = v.itemID
        if not id then return end
        q = math.max(1, math.min(9999, math.floor(q)))
        detail.qty = detail.qty or {}
        detail.qty[id] = q
        if SupplylineDB.list[id] then ns.SetListQty(id, q) end      -- tracked: the list follows the stepper
        if fromUser ~= "edit" then v.qty:SetText(tostring(q)) end
        card.ShowVerdict(id, v.best, true)
        layoutDetail()
    end
    local function stepBy(d) return function() setQty((tonumber(v.qty:GetText()) or 20) + (IsShiftKeyDown() and d * 10 or d)) end end
    v.plus = ns.FlatButton(v, "+", 22, 22, stepBy(1))
    v.plus:SetPoint("TOPRIGHT", -PAD, -PAD + 1)
    v.qty = CreateFrame("EditBox", nil, v, "InputBoxTemplate")
    ns.SkinEditBox(v.qty)
    v.qty:SetSize(44, 22); v.qty:SetAutoFocus(false); v.qty:SetNumeric(true); v.qty:SetJustifyH("CENTER")
    v.qty:SetPoint("RIGHT", v.plus, "LEFT", -6, 0)
    v.qty:SetScript("OnEnterPressed", function(self) self:ClearFocus(); setQty(tonumber(self:GetText()) or 20, "edit") end)
    v.qty:SetScript("OnEditFocusLost", function(self) setQty(tonumber(self:GetText()) or 20, "edit") end)
    v.minus = ns.FlatButton(v, "-", 22, 22, stepBy(-1))
    v.minus:SetPoint("RIGHT", v.qty, "LEFT", -6, 0)
    for _, b in ipairs({ v.minus, v.plus }) do
        b:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:AddLine("How many you need")
            GameTooltip:AddLine("Shift-click to change it by 10. If the item is on your shopping list, the list follows.", 1, 1, 1, true)
            GameTooltip:Show()
        end)
        b:SetScript("OnLeave", function() GameTooltip:Hide() end)
    end
    v.title:SetPoint("RIGHT", v.minus, "LEFT", -10, 0)
    v.sub:SetPoint("RIGHT", v.minus, "LEFT", -10, 0)

    v.div = v:CreateTexture(nil, "ARTWORK")
    v.div:SetColorTexture(ns.T.border[1], ns.T.border[2], ns.T.border[3], 1); v.div:SetHeight(1)

    -- row 2: the two boxes
    local function box(fill, border)
        local b = CreateFrame("Frame", nil, v, "BackdropTemplate")
        ns.SkinFrame(b, fill, border)
        b.hdr = Text(b); b.hdr:SetPoint("TOPLEFT", BOX_PAD, -BOX_PAD); b.hdr:SetJustifyH("LEFT"); b.hdr:SetWordWrap(true)
        b.big = Text(b, true); b.big:SetPoint("TOPLEFT", b.hdr, "BOTTOMLEFT", 0, -6); b.big:SetJustifyH("LEFT"); b.big:SetWordWrap(true)
        b.small = b:CreateFontString(nil, "OVERLAY"); b.small:SetFontObject(ns.fontMicro or ns.font)
        b.small:SetPoint("TOPLEFT", b.big, "BOTTOMLEFT", 0, -5); b.small:SetJustifyH("LEFT"); b.small:SetWordWrap(true)
        return b
    end
    v.left = box(BUY_FILL, BUY_BORDER)
    v.right = box(FARM_FILL_OFF, ns.T.border)

    -- the badge on the winning box: a cyan pill riding its top edge, near the right
    v.badge = CreateFrame("Frame", nil, v)
    v.badge:SetHeight(18)
    v.badge.pill = ns.Pill(v.badge, "fill", "OVERLAY"):Follow(v.badge, 0, 0)
    v.badge.pill:SetColor(A[1], A[2], A[3], 1)
    v.badge.text = v.badge:CreateFontString(nil, "OVERLAY", nil, 2); v.badge.text:SetFontObject(ns.fontMicro or ns.font)
    v.badge.text:SetPoint("CENTER", 0, 0); v.badge.text:SetTextColor(0.01, 0.07, 0.10)
    v.badge:EnableMouse(true)
    v.badge:SetScript("OnEnter", function(self)
        local R = ns.FARM_RULE
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:AddLine("Why this one")
        GameTooltip:AddLine(string.format("Farming is recommended when it takes %d minutes or less, or earns at least %s an hour. Otherwise buying is.",
            R.minutes, ns.Money(R.gph)), 1, 1, 1, true)
        GameTooltip:Show()
    end)
    v.badge:SetScript("OnLeave", function() GameTooltip:Hide() end)

    -- row 3: the buttons, and the estimate on the right
    v.primary = ns.FlatButton(v, "Start Best Route", 120, 26, function() if v.primaryFn then v.primaryFn() end end, "solid")
    v.secondary = ns.FlatButton(v, "Show Pins", 96, 26, function()
        local id = v.itemID
        if ns.focusItem == id then ns.focusItem = nil else ns.focusItem = id; ns.OpenMap(C_Map.GetBestMapForUnit("player")) end
        ns.Fire("FOCUS_CHANGED")
        v.secondary:SetText(ns.focusItem == id and "Hide Pins" or "Show Pins")
    end)
    v.est = v:CreateFontString(nil, "OVERLAY"); v.est:SetFontObject(ns.fontMicro or ns.font)
    v.est:SetJustifyH("RIGHT"); v.est:SetWordWrap(true)

    -- size everything to the card's width; both boxes take the taller one's height
    function v.Layout(width)
        local y = PAD
        local rowH = math.max(26, (v.title:GetStringHeight() or 14) + 3 + (v.sub:GetStringHeight() or 10))
        y = y + rowH + 10
        v.div:ClearAllPoints()
        v.div:SetPoint("TOPLEFT", 1, -y); v.div:SetPoint("TOPRIGHT", -1, -y)
        y = y + 1 + 16                                   -- room for the badge riding the box's top edge
        local bw = math.floor((width - PAD * 2 - GAP) / 2)
        local function measure(b)
            for _, fs in ipairs({ b.hdr, b.big, b.small }) do fs:SetWidth(bw - BOX_PAD * 2) end
            local h = BOX_PAD + (b.hdr:GetStringHeight() or 14) + 6 + (b.big:GetStringHeight() or 18)
            if (b.small:GetText() or "") ~= "" then h = h + 5 + (b.small:GetStringHeight() or 10) end
            return h + BOX_PAD
        end
        local bh = math.max(measure(v.left), measure(v.right))
        v.left:ClearAllPoints(); v.left:SetPoint("TOPLEFT", PAD, -y); v.left:SetSize(bw, bh)
        v.right:ClearAllPoints(); v.right:SetPoint("TOPRIGHT", -PAD, -y); v.right:SetSize(bw, bh)
        -- the beam follows the recommendation; the other box has none
        local winBox = v.badge:IsShown() and (v.pick == "buy" and v.left or v.right) or nil
        for _, box in ipairs({ v.left, v.right }) do
            if box == winBox then
                local b = beamFor(box); b:Show()
                if b.forW ~= bw or b.forPick ~= v.pick then b.forW, b.forPick = bw, v.pick; b:Run() end
            elseif box.beam then box.beam:Hide(); box.beam.forPick = nil end
        end
        if v.badge:IsShown() then
            local win = v.pick == "buy" and v.left or v.right
            local tw = math.ceil(v.badge.text:GetStringWidth() or 100) + 22
            v.badge:SetWidth(tw)
            v.badge:ClearAllPoints()
            v.badge:SetPoint("CENTER", win, "TOPRIGHT", -14 - tw / 2, 0)
            v.badge:SetFrameLevel(win:GetFrameLevel() + 5)
        end
        y = y + bh + 14
        v.primary:ClearAllPoints(); v.primary:SetPoint("TOPLEFT", PAD, -y)
        v.secondary:ClearAllPoints(); v.secondary:SetPoint("LEFT", v.primary, "RIGHT", 8, 0)
        local estW = width - PAD * 2 - v.primary:GetWidth() - 8 - v.secondary:GetWidth() - 14
        v.est:SetWidth(math.max(60, estW))
        v.est:ClearAllPoints(); v.est:SetPoint("RIGHT", v, "TOPRIGHT", -PAD, -(y + 13))
        local estH = v.est:GetStringHeight() or 12
        y = y + math.max(26, estH) + PAD
        return y
    end

    -- fill it for an item; `best` is ns.BestWay's answer (used when farming isn't possible)
    function card.ShowVerdict(itemID, best, keepQty)
        card.SetMode("verdict")
        v.itemID, v.best = itemID, best
        local need = SupplylineDB.list[itemID]
        local qty = need or (detail.qty and detail.qty[itemID]) or 20
        if not keepQty then v.qty:SetText(tostring(qty)) end
        local vd = ns.Verdict(itemID, qty)
        -- the zone map's recommended zone follows the Farm card's zone, so the two always agree
        detail.recMap = (vd and vd.map) or (best and (best.map or (best.spawns and ns.NearestPoint(best.spawns)))) or nil
        v.pick = vd.pick
        local have = ns.ItemCount(itemID)
        v.title:SetText(ns.Accent("Buy or Farm"))
        v.sub:SetText(ns.Gray(string.format("%d needed  ·  you have %d%s", qty, have, need and "  ·  on your shopping list" or "")))

        -- left: buying
        local L = v.left
        if vd.from == "vendor" then
            L.hdr:SetText(ns.Color("ffff7a7a", "Buy from a Vendor"))
        else
            L.hdr:SetText(ns.Color("ffff7a7a", "Buy on Auction House"))
        end
        if vd.total then
            L.big:SetText(ns.Money(vd.unit) .. " each  " .. ns.Gray("(") .. ns.Money(vd.total) .. ns.Gray(" total)"))
            local bits = { "Source: " .. (vd.from == "vendor" and "vendor" or (vd.from == "your scan" and "AH" or (vd.from or "AH"))) }
            if vd.available then bits[#bits + 1] = vd.available .. " available" end
            if vd.age then bits[#bits + 1] = vd.age end
            L.small:SetText(ns.Gray(table.concat(bits, "  ·  ")))
        else
            L.big:SetText(ns.Gray("No price yet"))
            L.small:SetText(ns.Gray("Open the auction house and press Scan reagent prices."))
        end

        -- right: farming, or the best way when farming isn't possible
        local Rb = v.right
        local farmRoute = vd.canRoute and vd.map
        if vd.minutes then
            Rb.hdr:SetText(ns.Accent("Farm in " .. ns.ZoneName(vd.map)))
            local gphText = vd.gph and ((vd.measured and "" or "~") .. ns.Money(roundEstGph(vd.gph, vd.measured)) .. "/hr") or ns.Gray("No price")
            Rb.big:SetText(gphText .. "  " .. ns.Gray("(" .. ns.MinutesText(vd.minutes) .. " total)"))
            local bits = {}
            if vd.measured then
                bits[#bits + 1] = string.format("From your runs: %d an hour", math.floor(vd.rate + 0.5))
            elseif vd.zone and vd.zone.kind == "mob" and vd.perUnit then
                bits[#bits + 1] = string.format("Drop chance: %.1f%%", vd.perUnit * 100)
                bits[#bits + 1] = vd.spots .. " spawns"
            elseif vd.isChance and vd.perUnit then
                bits[#bits + 1] = string.format("Drop chance: %.1f%%", vd.perUnit * 100)
                bits[#bits + 1] = vd.spots .. " nodes"
            elseif vd.perUnit then
                bits[#bits + 1] = string.format("Yield: ~%.1f per node", vd.perUnit)
                bits[#bits + 1] = vd.spots .. " nodes"
            else
                bits[#bits + 1] = string.format("About %d an hour", math.floor(vd.rate + 0.5))
            end
            if vd.gph and not vd.measured then bits[#bits + 1] = "est. (5% AH cut)" end
            Rb.small:SetText(ns.Gray(table.concat(bits, "  ·  ")))
        elseif best then
            Rb.hdr:SetText(ns.Accent("Best Way for You"))
            Rb.big:SetText(best.title or "")
            Rb.small:SetText(best.detail or "")
        else
            Rb.hdr:SetText(ns.Gray("Farm"))
            Rb.big:SetText(ns.Gray("No source you can use"))
            Rb.small:SetText(ns.Gray("Turn off \"Only what I can use\" above to see every source."))
        end
        local farmWins = vd.pick == "farm"
        local fill = farmWins and FARM_FILL_ON or FARM_FILL_OFF
        Rb:SetBackdropColor(fill[1], fill[2], fill[3], fill[4])
        local bd = farmWins and { A[1], A[2], A[3], 1 } or ns.T.border
        Rb:SetBackdropBorderColor(bd[1], bd[2], bd[3], bd[4] or 1)
        if vd.pick then
            v.badge.text:SetText("★ Recommended: " .. (farmWins and "Farm" or "Buy"))
            v.badge:Show()
        else
            v.badge:Hide()
        end

        -- buttons: start the route when farming is possible, else what the best way says, else track
        local p = v.primary
        if farmRoute then
            p:SetText("Start Best Route")
            v.primaryFn = function()
                ns.Route.Start(itemID, vd.map)
                if ns.MiniMap.frame then ns.MiniMap:RefreshFarm() end
            end
        elseif best and best.action == "waypoint" and best.spawns then
            p:SetText("Set Waypoint")
            v.primaryFn = function() local m, x, y = ns.NearestPoint(best.spawns); if m then ns.SetWaypoint(m, x, y, best.name) end end
        elseif best and best.action == "recipe" and best.spellID then
            p:SetText("Open Recipe")
            v.primaryFn = function() ns.SetMode("recipes"); ns.ShowRecipe(best.spellID) end
        else
            p:SetText(need and "Update List" or "Track")
            v.primaryFn = function() ns.SetListQty(itemID, tonumber(v.qty:GetText()) or qty); ns.ShowItem(itemID) end
        end
        v.secondary:SetText(ns.focusItem == itemID and "Hide Pins" or "Show Pins")
        if vd.minutes then
            v.est:SetText(ns.Gray("Est. time: " .. ns.MinutesText(vd.minutes) .. "  ·  Yield: " .. qty .. "× " .. ns.ItemName(itemID)))
        elseif vd.total then
            v.est:SetText(ns.Gray("Buy " .. qty .. " for ") .. ns.Money(vd.total))
        else
            v.est:SetText("")
        end
        card:Show()
        detail.cardH = nil
    end
end

local function showItem(itemID)
    local it = D.items[itemID]
    if ns.HidePage then ns.HidePage() end
    if detail.viewKey ~= "i" .. itemID then detail.expanded = {}; detail.usedOpen = {}; detail.viewKey = "i" .. itemID end
    detail.rerender = function()
        local v = detail.bar:GetValue()
        detail.keepMap = true; showItem(itemID); detail.keepMap = false
        detail.bar:SetValue(v)
    end
    clearDetail()
    detail.header.icon:SetTexture(ns.ItemIcon(itemID))
    detail.header.name:SetText(ns.ItemColored(itemID))
    local nUses = #recipesUsing(itemID)
    detail.header.info:SetText((it and profTags(it[4]) or "") .. "   " .. ns.Gray("Used in " .. nUses .. " recipe" .. (nUses == 1 and "" or "s")))
    local need = SupplylineDB.list[itemID]
    detail.header.have:SetText(string.format("You have %d%s", ns.ItemCount(itemID), need and (" / need " .. need) or ""))
    detail.header.itemID = itemID
    detail.header.qty:SetText(tostring(need or (detail.qty and detail.qty[itemID]) or 20))
    detail.header.qty:Hide(); detail.header.focus:Hide()
    detail.header.track:ClearAllPoints(); detail.header.track:SetPoint("BOTTOMRIGHT", 0, 2)
    detail.header.track:SetText(need and "Stop tracking" or "Track")
    detail.header:Show()
    detail.recipeHeader:Hide()

    -- the answer first
    local best = ns.BestWay(itemID)
    detail.recMap = best and (best.map or (best.spawns and (ns.NearestPoint(best.spawns)))) or nil
    detail.qty = detail.qty or {}
    if need then detail.qty[itemID] = need end
    detail.card.ShowVerdict(itemID, best)
    if it and it[8] then addText(ns.Accent(it[8]), nil, 0); addSpacer() end
    if it and it[9] and it[10] then addText(ns.SkillText(it[9], it[10]) .. ns.Gray(" needed to use it"), nil, 0) end

    if ns.Route and ns.Route.HasNodes(itemID) then
        local R = ns.Route
        local zones = R.Zones(itemID)
        local A = R.active
        local rdb = SupplylineDB.route
        local RANKS = { travel = "least travel", gold = "gold per hour", skill = "skill-ups" }
        local NEXT = { travel = "gold", gold = "skill", skill = "travel" }
        addHeading(ns.KeyIcon("nodes") .. "Farming Route")
        local opt = addText(ns.Gray("Ranked by ") .. ns.Accent(RANKS[rdb.rank or "travel"]) ..
            ns.Gray("   ") .. ns.Accent(rdb.combine and "both professions" or "this reagent only") ..
            ns.Gray("   prices: " .. ns.Prices.SourceLabel()), nil, 8)
        opt.onClick = function(button)
            if button == "RightButton" then rdb.combine = not rdb.combine else rdb.rank = NEXT[rdb.rank or "travel"] end
            R.Rebuild(); showItem(itemID)
        end
        opt.tip = function(tt)
            tt:AddLine("Farming route options")
            tt:AddLine("Click: rank zones by least travel, gold per hour or skill-ups", 1, 1, 1, true)
            tt:AddLine("Right-click: include your other gathering profession's nodes on the loop", 1, 1, 1, true)
            tt:AddLine("More options: the gear on the route window", 0.7, 0.7, 0.7)
        end
        -- Mining + Herb: one loop for both gathering professions (shown when you have both)
        if ns.PlayerSkill(ns.SKILL.ore) and ns.PlayerSkill(ns.SKILL.herb) then
            local combo = addText((rdb.combine and ns.Green("On") or ns.Gray("Off")) .. "   " ..
                ns.Color("ff00cfff", "Mining") .. ns.Gray(" + ") .. ns.Color("ff2ecc71", "Herb") .. ns.Gray("  combo route"), nil, 8)
            combo.onClick = function() rdb.combine = not rdb.combine; R.Rebuild(); showItem(itemID) end
            combo.tip = function(tt)
                tt:AddLine("Mining + Herb")
                tt:AddLine("Gather ore and herbs on one loop. On the route, ore shows cyan and herbs emerald, and the gold an hour counts both.", 1, 1, 1, true)
                tt:AddLine("Click to turn it " .. (rdb.combine and "off" or "on"), ns.T.accent[1], ns.T.accent[2], ns.T.accent[3])
            end
        end
        -- Contested Zone Memory: zones where many spots stood empty lately get a hint, and the best quiet
        -- zone below them gets "Quiet backup". Nothing is hidden; it's only a hint.
        local busy, backup = {}, nil
        if ns.ZoneTraffic then
            local anyBusy = false
            for i = 1, math.min(6, #zones) do
                local _, _, st = ns.ZoneTraffic(zones[i].map)
                if st == "high" then busy[zones[i].map] = true; anyBusy = true
                elseif anyBusy and not backup then backup = zones[i].map end
            end
        end
        if #zones == 0 then
            addText(ns.Gray(rdb.rank == "skill" and "No zone has nodes of this that still give you skill-ups. Click the line above to rank another way."
                or "No node positions you can gather are known yet."), nil, 8)
        end
        for i = 1, math.min(6, #zones) do
            local z = zones[i]
            local on = A and A.item == itemID and A.map == z.map
            local bits = { string.format("%d nodes, %d yd apart, %s a lap", z.n, math.floor(z.per + 0.5), R.LapText(z.len)) }
            if z.combo and z.gph then
                bits[#bits + 1] = ns.Color("ff2ecc71", "Mining + Herb") .. ns.Gray(" · ") .. ns.Accent((z.measured and "" or "~") .. ns.Prices.Money(roundEstGph(z.gph, z.measured)) .. "/hr")
            elseif z.gph then bits[#bits + 1] = ns.Prices.Money(roundEstGph(z.gph, z.measured)) .. ns.Gray(z.measured and " an hour (your runs)" or " an hour (est., 5% AH cut)") end
            if z.skillN > 0 then bits[#bits + 1] = ns.Color("ffff8040", z.skillN .. " skill-up nodes") end
            local warn = R.ZoneWarn(z.map)
            if warn then bits[#bits + 1] = warn end
            local hint = busy[z.map] and ns.Color("ffffb020", "  · High traffic") or (backup == z.map and ns.Color("ff2ecc71", "  · Quiet backup") or "")
            local l = addText(ns.Gold(ns.ZoneName(z.map)) .. hint .. (on and ns.Green("  (active)") or ""), table.concat(bits, "  "))
            l.onClick = function(button)
                if button == "RightButton" then R.Stop() else R.Start(itemID, z.map) end
                showItem(itemID)
            end
            l.tip = function(tt)
                tt:AddLine(ns.ZoneName(z.map))
                tt:AddLine("Click: start this route (route window, minimap lines, waypoint to the next node)", 1, 1, 1, true)
                tt:AddLine("Right-click: stop the active route", 1, 1, 1)
                if busy[z.map] then
                    local f, e = ns.ZoneTraffic(z.map)
                    tt:AddLine(string.format("High traffic: %d of the last %d spots you reached here were empty (last 48 hours). Other gatherers are likely about.", e, f + e), 1, 0.69, 0.13, true)
                elseif backup == z.map then
                    tt:AddLine("Quiet backup: the best zone above it looks busy lately; this one doesn't.", 0.18, 0.8, 0.443, true)
                end
                if z.combo then tt:AddLine("Mining + Herb: the estimate counts the ore and the herbs on this loop.", 0.18, 0.8, 0.443, true) end
                if not z.measured then
                    local live = (R.LIVE_POOL and R.LIVE_POOL[z.kind] or 0.25) * 100
                    tt:AddLine(string.format("Estimate assumes ~%d%% of spots are up, solo farming, and a 5%% AH cut. Replaced by your own rate after 10 min on this route.", math.floor(live + 0.5)), 0.7, 0.7, 0.7, true)
                end
            end
        end
        addText(ns.Gray("Uses nodes your skill can gather. Straight lines between nodes - go round water and cliffs. Ctrl+Alt-click the reagent in your bags to start its best route."), nil, 8)
        addSpacer()
    end

    local sections = ns.GetSources(itemID)
    if #sections == 0 then addText(ns.Gray("No known source yet. Loot it once and Supplyline will remember where."), nil, 0) end
    renderSections(sections)
    if ns.MiniMap.frame and not detail.keepMap then
        ns.MiniMap:Show(mapEntries, nil, nil, itemID, detail.recMap or false)
    end
    -- recipes that use it
    local rs = recipesUsing(itemID)
    if #rs > 0 then
        -- grouped by profession; each group opens to its recipes (sorted by skill)
        addHeading("Used in", #rs .. " recipe" .. (#rs == 1 and "" or "s"))
        local byProf, order = {}, {}
        for _, sid in ipairs(rs) do
            local r = D.recipes[sid]
            local g = byProf[r[2]]
            if not g then g = { prof = r[2], list = {} }; byProf[r[2]] = g; order[#order + 1] = g end
            g.list[#g.list + 1] = sid
        end
        table.sort(order, function(x, y) if #x.list ~= #y.list then return #x.list > #y.list end return x.prof < y.prof end)
        detail.usedOpen = detail.usedOpen or {}
        local single = #order == 1
        for _, g in ipairs(order) do
            table.sort(g.list, function(x, y) return (D.recipes[x][3] or 0) < (D.recipes[y][3] or 0) end)
            local info = ns.PROF[g.prof]
            local open = single or #rs <= 8 or detail.usedOpen[g.prof]
            local lo, hi = D.recipes[g.list[1]][3] or 0, D.recipes[g.list[#g.list]][3] or 0
            local gl = addText((single and "" or (open and ns.Accent("-  ") or ns.Gray("+  "))) ..
                (info and ("|T" .. info.icon .. ":16:16:0:0:64:64:5:59:5:59|t  " .. ns.Color(info.color, info.name)) or g.prof), nil, 6)
            gl.text:SetFontObject(ns.fontBig)
            gl.right:SetText(ns.Gray(#g.list .. "   skill ") .. ns.Accent(lo == hi and lo or (lo .. "-" .. hi)))
            if not single then
                gl.onClick = function() detail.usedOpen[g.prof] = not detail.usedOpen[g.prof] or nil; if detail.rerender then detail.rerender() end end
                gl.tip = function(tt) tt:AddLine(info and info.name or g.prof); tt:AddLine(open and "Click to close" or "Click to see the recipes", ns.T.accent[1], ns.T.accent[2], ns.T.accent[3]) end
            end
            if open then
                for _, sid in ipairs(g.list) do
                    local r = D.recipes[sid]
                    local l = addText(r[4] and ns.QualityText(r[4], r[1]) or r[1], nil, 26)
                    l.right:SetText(ns.Accent(r[3] or ""))
                    l.onClick = function() state.mode = "recipes"; ns.SetMode("recipes"); ns.ShowRecipe(sid) end
                    l.tip = function(tt)
                        if r[4] then tt:SetItemByID(r[4]) else tt:AddLine(r[1]) end
                        tt:AddLine("Click: open the recipe", ns.T.accent[1], ns.T.accent[2], ns.T.accent[3])
                    end
                end
            end
        end
    end
    layoutDetail()
end

function ns.ShowRecipe(spellID)
    local r = D.recipes[spellID]
    if not r then return end
    if ns.HidePage then ns.HidePage() end
    if state.mode == "recipes" and state.prof == r[2] then
        local o = state.openRanks[r[2]] or {}; state.openRanks[r[2]] = o
        local g = rankOf(r[3] or 0)
        if not o[g] then o[g] = true; rebuild() end
    end
    if detail.viewKey ~= "r" .. spellID then detail.expanded = {}; detail.viewKey = "r" .. spellID end
    detail.rerender = function()
        local v = detail.bar:GetValue()
        detail.keepMap = true; ns.ShowRecipe(spellID); detail.keepMap = false
        detail.bar:SetValue(v)
    end
    clearDetail()
    detail.header:Hide()
    local rh = detail.recipeHeader
    rh.spellID = spellID
    rh.icon:SetTexture(r[4] and ns.ItemIcon(r[4]) or 134400)
    rh.name:SetText(r[1])
    local info = ns.PROF[r[2]]
    rh.info:SetText(ns.Color(info and info.color or "ffffffff", (info and info.name or r[2]) .. (r[3] and (" " .. r[3]) or "")) ..
        (r[4] and ("   makes " .. ns.ItemColored(r[4])) or ""))
    rh:Show()
    rh.pins:SetText(ns.focusRecipe == spellID and "Hide pins" or "Show pins")
    local bl = ns.BestLearn(spellID)
    detail.recMap = bl and (bl.map or (bl.spawns and (ns.NearestPoint(bl.spawns)))) or nil
    if bl then
        local btns = {}
        if bl.action == "farm" and bl.item and bl.map then
            btns[#btns + 1] = { "Farm here", function() ns.Route.Start(bl.item, bl.map); if ns.MiniMap.frame then ns.MiniMap:RefreshFarm() end end, 96 }
        elseif bl.spawns then
            btns[#btns + 1] = { "Waypoint", function() local m, x, y = ns.NearestPoint(bl.spawns); if m then ns.SetWaypoint(m, x, y, bl.name) end end, 90 }
        end
        btns[#btns + 1] = { "Plan", function() ns.PlanAdd(spellID, tonumber(rh.qty:GetText()) or 1) end, 70 }
        bl.label = "How to learn it"
        showCard(bl, bl.req, btns)
    end
    renderSections(ns.GetRecipeSources(spellID))
    if ns.MiniMap.frame and not detail.keepMap then
        local pattern
        for id, ri in pairs(D.ritems or {}) do if ri[4] == spellID then pattern = id; break end end
        local rec = bl and (bl.map or (bl.spawns and (ns.NearestPoint(bl.spawns))))
        ns.MiniMap:Show(mapEntries, nil, nil, pattern or false, rec or false)
    end
    local crafts = tonumber(rh.qty:GetText()) or 1
    addHeading("Reagents", crafts .. " craft" .. (crafts == 1 and "" or "s"))
    local reag = r[5]
    for i = 1, #reag, 2 do
        local rid, cnt = reag[i], reag[i + 1] * crafts
        local have = ns.ItemCount(rid)
        local l = addText(ns.Gray(cnt .. "x  ") .. ns.ItemColored(rid))
        l.right:SetText(have >= cnt and ns.Green("have " .. have) or ns.Red("have " .. have))
        l.onClick = function() if D.items[rid] then ns.ShowItem(rid) end end
        l.tip = function(tt) tt:SetItemByID(rid); tt:AddLine("Click: where to farm it", 0.5, 0.8, 1) end
    end
    layoutDetail()
end

local function showZone(mapID)
    clearDetail()
    detail.header:Hide(); detail.recipeHeader:Hide()
    if detail.viewKey ~= "z" .. mapID then detail.zoneOpen = {}; detail.viewKey = "z" .. mapID end
    detail.rerender = function()
        local v = detail.bar:GetValue()
        showZone(mapID)
        detail.bar:SetValue(v)
    end
    local items = ns.ZoneIndex()[mapID] or {}
    local zh = addHeading(ns.ZoneName(mapID), "World map")
    zh.right:SetText(ns.Accent("World map"))
    zh.onClick = function() ns.OpenMap(mapID) end
    zh.tip = function(tt) tt:AddLine("Open " .. ns.ZoneName(mapID) .. " on the world map", 1, 1, 1) end
    local groups = { nodes = {}, mobs = {}, skin = {}, vend = {}, fish = {} }
    for id, kinds in pairs(items) do
        local it = D.items[id]
        if it and profMatch(it[4]) then
            for k in pairs(kinds) do table.insert(groups[k], id) end
        end
    end
    local titles = { { "nodes", "Gather here" }, { "mobs", "Mob drops here" }, { "skin", "Skin here" }, { "vend", "Buy here" }, { "fish", "Fish here" } }
    local zoneEntries = {}
    for _, t in ipairs(titles) do
        for _, id in ipairs(groups[t[1]]) do
            if #zoneEntries < 120 then
                local pins = ns.ItemPins(id, mapID, { [t[1]] = true }, {})
                local buf = {}
                for i = 1, math.min(#pins, 60) do
                    local p = pins[i]
                    buf[#buf + 1] = string.format("%03d%03d", math.floor(p.x * 1000 + 0.5), math.floor(p.y * 1000 + 0.5))
                end
                if #buf > 0 then
                    zoneEntries[#zoneEntries + 1] = { key = t[1], name = ns.ItemName(id), text = (pins[1].label or "") .. (pins[1].extra and ("  " .. pins[1].extra) or ""),
                        spawns = { [mapID] = table.concat(buf) } }
                end
            end
        end
    end
    if ns.MiniMap.frame and not detail.keepMap then ns.MiniMap:ShowZone(mapID, zoneEntries) end
    -- what kind of group an item falls in: gathering by node type, everything else by the profession that uses it most
    local NODE_GROUP = { herb = "Herbalism", ore = "Mining", pool = "Fishing pools" }
    local function groupOf(kind, id)
        if kind == "nodes" then
            local src = D.src[id]
            for _, n in ipairs(src and src.nodes or {}) do if NODE_GROUP[n[2]] then return NODE_GROUP[n[2]], n[2] end end
            return "Other", nil
        end
        local first = (D.items[id][4] or ""):match("^([^,]+)")
        local info = first and ns.PROF[first]
        return info and info.name or "Other", first
    end
    local NODE_ICON = { herb = "Interface\\Icons\\Trade_Herbalism", ore = "Interface\\Icons\\Trade_Mining", pool = "Interface\\Icons\\Trade_Fishing" }
    for _, t in ipairs(titles) do
        local ids = groups[t[1]]
        if #ids > 0 then
            table.sort(ids, function(a, b) return D.items[a][1] < D.items[b][1] end)
            local c = ns.PIN_COLOR[t[1]]
            addHeading((c and (t[1] == "nodes" and ns.GatherIcons() or ns.KeyIcon(t[1])) or "") .. t[2], #ids .. " item" .. (#ids == 1 and "" or "s"))
            -- grouped, each group opens to its items (all open when the section is short)
            local byG, order = {}, {}
            for _, id in ipairs(ids) do
                local gname, gkey = groupOf(t[1], id)
                local g = byG[gname]
                if not g then g = { name = gname, key = gkey, list = {} }; byG[gname] = g; order[#order + 1] = g end
                g.list[#g.list + 1] = id
            end
            table.sort(order, function(x, y) if #x.list ~= #y.list then return #x.list > #y.list end return x.name < y.name end)
            local single = #order == 1
            for _, g in ipairs(order) do
                local okey = t[1] .. ":" .. g.name
                local open = single or #ids <= 8 or detail.zoneOpen[okey]
                local icon = (t[1] == "nodes" and NODE_ICON[g.key]) or (ns.PROF[g.key] and ns.PROF[g.key].icon)
                local col = ns.PROF[g.key] and ns.PROF[g.key].color or "ffe6e6e6"
                if not single then
                    local gl = addText((open and ns.Accent("-  ") or ns.Gray("+  ")) .. (icon and ("|T" .. icon .. ":16:16:0:0:64:64:5:59:5:59|t  ") or "") .. ns.Color(col, g.name), nil, 6)
                    gl.text:SetFontObject(ns.fontBig)
                    gl.right:SetText(ns.Gray(#g.list))
                    gl.onClick = function() detail.zoneOpen[okey] = not detail.zoneOpen[okey] or nil; detail.keepMap = true; detail.rerender(); detail.keepMap = false end
                    gl.tip = function(tt) tt:AddLine(g.name); tt:AddLine(open and "Click to close" or "Click to see them", ns.T.accent[1], ns.T.accent[2], ns.T.accent[3]) end
                end
                if open then
                    for _, id in ipairs(g.list) do
                        local need = SupplylineDB.list[id]
                        local line = addText("|T" .. ns.ItemIcon(id) .. ":14:14:0:0:64:64:5:59:5:59|t  " .. ns.ItemColored(id), nil, single and 8 or 26)
                        line.right:SetText((need and ns.Gold("On your list   ") or "") .. profTags(D.items[id][4]))
                        line.onClick = function(button)
                            if button == "RightButton" then ns.AddToList(id, 1) ns.Print("Added " .. ns.ItemName(id)) else ns.ShowItem(id) end
                        end
                        line.tip = function(tt) tt:SetItemByID(id); tt:AddLine("Click: details   Right-click: add to list", 0.5, 0.8, 1) end
                    end
                end
            end
        end
    end
    layoutDetail()
end

-- nothing selected: your farming at a glance instead of an empty page
local function clock(secs)
    secs = math.floor(secs or 0)
    if secs >= 3600 then return string.format("%dh %02dm", secs / 3600, (secs % 3600) / 60) end
    return string.format("%dm %02ds", secs / 60, secs % 60)
end
showIdle = function()
    if not f then return end
    clearDetail()
    detail.header:Hide(); detail.recipeHeader:Hide()
    detail.idle = true
    if detail.watermark then detail.watermark:Show() end
    local R = ns.Route
    local A = R and R.active
    local S = R and R.session
    addHeading("Your farming", A and "route running" or nil)
    if A then
        local v = S and R.SessionValue(S) or 0
        local gph = (S and S.secs >= 60 and v > 0) and (v * 3600 / S.secs) or nil
        local l = addText("|T" .. ns.ItemIcon(A.item) .. ":14:14:0:0:64:64:5:59:5:59|t  " .. ns.ItemColored(A.item), nil, 8)
        l.right:SetText(ns.Color(ns.ZONE_HEX, ns.ZoneName(A.map)))
        l.onClick = function() ns.ShowItem(A.item) end
        local g = addText(ns.Gray("Gold per hour"), nil, 8); g.right:SetText(gph and ns.Money(gph) or ns.Gray("--"))
        if S then
            local items = 0
            for _, n in pairs(S.gained) do items = items + n end
            local t1 = addText(ns.Gray("This run"), nil, 8); t1.right:SetText(clock(S.secs))
            local t2 = addText(ns.Gray("Items looted"), nil, 8); t2.right:SetText(items)
            local t3 = addText(ns.Gray("Earned"), nil, 8); t3.right:SetText(v > 0 and ns.Money(v) or "0")
            local rows = {}
            for id, n in pairs(S.gained) do local p = ns.Prices.Get(id); rows[#rows + 1] = { id = id, n = n, v = p and p * n or 0 } end
            table.sort(rows, function(a, b) return a.v > b.v end)
            for k = 1, math.min(5, #rows) do
                local r = rows[k]
                local il = addText(string.format("|T%s:14:14:0:0:64:64:5:59:5:59|t  %s  %s", ns.ItemIcon(r.id), ns.Gray(r.n .. "\195\151"), ns.ItemColored(r.id)), nil, 20)
                il.right:SetText(r.v > 0 and ns.Money(r.v) or ns.Gray("No price"))
                il.onClick = function() ns.ShowItem(r.id) end
            end
        end
        local b = addText(ns.Accent("Show the route window"), nil, 8)
        b.right:SetText(ns.Gray("right-click to stop"))
        b.onClick = function(button) if button == "RightButton" then R.Stop() else R.ShowHUD(true) end end
        b.tip = function(tt) tt:AddLine("Click: route window   Right-click: stop the route", 1, 1, 1) end
    else
        addText(ns.Gray("No route running. Pick a reagent, then tick ") .. ns.Accent("Farm here") .. ns.Gray(" on a zone's map. Your gold per hour shows up here."), nil, 8)
    end
    addSpacer()
    -- your best runs, measured
    local hist = {}
    for key, h in pairs(SupplylineDB.routeHistory or {}) do
        local id, map = key:match("^(%d+):(%d+)")
        if id and h.secs and h.secs >= 300 and (h.value or 0) > 0 then
            hist[#hist + 1] = { id = tonumber(id), map = tonumber(map), gph = h.value * 3600 / h.secs, secs = h.secs }
        end
    end
    table.sort(hist, function(a, b) return a.gph > b.gph end)
    addHeading("Your best runs", #hist > 0 and "gold per hour" or nil)
    if #hist == 0 then addText(ns.Gray("Farm anywhere for 5 minutes and your real gold per hour is kept here, best first."), nil, 8) end
    for k = 1, math.min(8, #hist) do
        local h = hist[k]
        local l = addText(string.format("|T%s:14:14:0:0:64:64:5:59:5:59|t  %s", ns.ItemIcon(h.id), ns.ItemColored(h.id)),
            ns.Color(ns.ZONE_HEX, ns.ZoneName(h.map)) .. ns.Gray("  -  " .. clock(h.secs) .. " run"), 8)
        l.right:SetText(ns.Money(h.gph))
        l.onClick = function(button) if button == "RightButton" then R.Start(h.id, h.map) else ns.ShowItem(h.id) end end
        l.tip = function(tt) tt:AddLine(ns.ItemName(h.id)); tt:AddLine("Click: open   Right-click: farm it here again", 1, 1, 1) end
    end
    addSpacer()
    -- shopping list in one glance
    local open, total = 0, 0
    for id, need in pairs(SupplylineDB.list) do total = total + 1; if ns.ItemCount(id) < need then open = open + 1 end end
    addHeading("Shopping list", total > 0 and (open .. " of " .. total .. " to get") or nil)
    local sl = addText(total == 0 and ns.Gray("Empty. Press Track on any reagent.") or ns.Accent("Open the shopping list"), nil, 8)
    sl.onClick = function() ns.SetMode("shopping") end
    layoutDetail()
    -- the map shows your route's zone while nothing is selected
    if ns.MiniMap.frame then ns.MiniMap:Show({}, nil, ns.Gray("Pick a reagent, pattern or zone to see where it is."), A and A.item or false) end
end

function ns.ShowDetails(e)
    if e.header then return end
    if e.rankGroup then
        local o = state.openRanks[state.prof] or {}; state.openRanks[state.prof] = o
        o[e.rankGroup] = not o[e.rankGroup] or nil
        rebuild(); return
    end
    if e.back then state.prof = nil; list.offset = 0; rebuild(); state.selected = nil; showIdle(); return end
    if e.prof then
        state.prof = e.prof
        if state.mode == "home" then ns.SetMode("reagents") else list.offset = 0; rebuild() end
        return
    end
    if ns.HidePage then ns.HidePage() end
    if e.itemID then
        if ns.RecordRecent then ns.RecordRecent("item", e.itemID) end
        ns.focusItem = e.itemID; ns.Fire("FOCUS_CHANGED")
        showItem(e.itemID)
    elseif e.spellID then ns.ShowRecipe(e.spellID)
    elseif e.mapID then
        if ns.RecordRecent then ns.RecordRecent("zone", e.mapID) end
        showZone(e.mapID)
    end
end

----------------------------------------------------------------------------------------------------
-- frame
----------------------------------------------------------------------------------------------------
local modeButtons = {}
-- switching tabs: the new tab's panes fade in (0.11s) and settle 6px upward; the list leads and the
-- map, details or page follow 0.03s later. Clicking again mid-way restarts it cleanly.
local function tabEntrance(frame, delay)
    if not frame or not frame.CreateAnimationGroup or not frame:IsShown() then return end
    local te = frame._tabIn
    if not te then
        local ag = frame:CreateAnimationGroup()
        -- step 1 (lasts `delay`, can be 0): the pane waits hidden, 6px low; step 2: fades in and rises
        local d = ag:CreateAnimation("Translation"); d:SetOrder(1); d:SetOffset(0, -6)
        local h = ag:CreateAnimation("Alpha"); h:SetOrder(1); h:SetFromAlpha(0); h:SetToAlpha(0)
        local a = ag:CreateAnimation("Alpha"); a:SetOrder(2); a:SetFromAlpha(0); a:SetToAlpha(1); a:SetDuration(0.11); a:SetSmoothing("OUT")
        local u = ag:CreateAnimation("Translation"); u:SetOrder(2); u:SetDuration(0.11); u:SetOffset(0, 6); u:SetSmoothing("OUT")
        te = { ag = ag, d = d, h = h }
        frame._tabIn = te
    end
    te.ag:Stop()
    te.d:SetDuration(delay or 0); te.h:SetDuration(delay or 0)
    te.ag:Play()
end
local function playTabEntrance()
    if not f or not f:IsShown() then return end
    tabEntrance(list.box, 0)
    tabEntrance(f.page, 0.03); tabEntrance(f.mapFrame, 0.03); tabEntrance(f.right, 0.03)
end

function ns.SetMode(mode)
    local changed = state.mode ~= mode
    if changed then ns.PlayUISound("tab") end
    state.mode = mode
    if mode == "home" or mode == "planner" or mode == "help" then
        if ns.ShowPage then ns.ShowPage(mode) end
    elseif ns.HidePage then
        ns.HidePage()
        if f and (detail.idle or not state.selected) then showIdle() end
    end
    for m, b in pairs(modeButtons) do
        if m == mode then b:LockHighlight(); if f and f.GlideTab then f.GlideTab(b) end else b:UnlockHighlight() end
    end
    list.offset = 0
    rebuild()
    if changed then playTabEntrance() end
end

-- back to a clean Home page: no profession picked, nothing selected
function ns.GoHome()
    ns.ToggleBrowser(true)
    state.prof, state.selected = nil, nil
    ns.SetMode("home")
end

local function build()
    f = CreateFrame("Frame", "SupplylineBrowser", UIParent, "BackdropTemplate")
    f:SetSize(savedW(), savedH())
    f:SetResizable(true)
    local function bounds()
        local s = f:GetScale() or 1
        local mw, mh = (UIParent:GetWidth() or 4000) / s, (UIParent:GetHeight() or 3000) / s
        if f.SetResizeBounds then f:SetResizeBounds(minW(), MIN_H, math.max(minW(), mw), math.max(MIN_H, mh))
        elseif f.SetMinResize then f:SetMinResize(minW(), MIN_H) end
    end
    bounds()
    f:HookScript("OnShow", bounds)
    f.UpdateBounds = bounds
    ns.SkinFrame(f)
    ns.AddShadow(f, 14)
    f:SetFrameStrata("HIGH")
    f:SetToplevel(true)
    f:SetMovable(true); f:EnableMouse(true); f:RegisterForDrag("LeftButton"); f:SetClampedToScreen(true)
    f:SetScript("OnDragStart", f.StartMoving)
    f:SetScript("OnDragStop", function(self) self:StopMovingOrSizing(); ns.SavePoint(self, "browser") end)
    f:SetScale(ns.WindowScale())     -- the whole window scales as one, so nothing is ever cut or hidden
    ns.RestorePoint(f, "browser", { "CENTER", UIParent, "CENTER", 0, 40 })
    tinsert(UISpecialFrames, "SupplylineBrowser")
    f:Hide()

    -- matte window backdrop behind every pane (1px inside the window's own edge)
    local wbg = f:CreateTexture(nil, "BACKGROUND", nil, 0)
    wbg:SetTexture("Interface\\AddOns\\Supplyline\\Media\\UI\\WindowBg")
    wbg:SetPoint("TOPLEFT", 1, -1); wbg:SetPoint("BOTTOMRIGHT", -1, 1)

    -- 48px panoramic header: the gathering-map strip, with "Supplyline" centred over it
    local hdr = f:CreateTexture(nil, "BACKGROUND", nil, 1)
    hdr:SetPoint("TOPLEFT", 1, -1); hdr:SetPoint("BOTTOMRIGHT", f, "TOPRIGHT", -1, -HEADER_H - 1)
    hdr:SetTexture("Interface\\AddOns\\Supplyline\\Media\\UI\\HeaderBg")
    hdr:SetTexCoord(0, 1, 0, 1)
    hdr:SetVertexColor(1, 1, 1, 1)
    -- the strip is 2048x128; show a centred band of it at the header's own proportions, so a wide
    -- window never stretches the art sideways
    local function fitHeaderArt()
        local w = (f:GetWidth() or 0) - 2
        if w <= 0 then return end
        local band = math.min(1, (HEADER_H / w) * (2048 / 128))
        hdr:SetTexCoord(0, 1, 0.5 - band / 2, 0.5 + band / 2)
    end
    f:HookScript("OnSizeChanged", fitHeaderArt)
    fitHeaderArt()
    -- the title keeps its high-contrast look when the font changes (/sl font, font size)
    local titleFont = CreateFont("SupplylineFontHeaderTitle")
    local function styleTitleFont()
        titleFont:CopyFontObject(ns.fontTitle)
        titleFont:SetTextColor(1, 1, 1, 1)
        titleFont:SetShadowColor(0, 0, 0, 0.95)
        titleFont:SetShadowOffset(1.5, -1.5)
    end
    styleTitleFont()
    hooksecurefunc(ns, "ApplyFont", styleTitleFont)
    local title = f:CreateFontString(nil, "OVERLAY"); title:SetFontObject(titleFont)
    title:ClearAllPoints()
    title:SetPoint("CENTER", hdr, "CENTER", 0, 0)
    title:SetText("Supplyline")
    -- header controls sit on the header's centre line
    local close = ns.CloseButton(f); close:SetPoint("RIGHT", f, "TOPRIGHT", -8, -(HEADER_H / 2 + 1))
    local bar = ns.AccentLine(f); bar:SetPoint("TOPLEFT", 1, -HEADER_H - 1); bar:SetPoint("TOPRIGHT", -1, -HEADER_H - 1)
    local help = Button(f, "?", 20, 18, function() ns.StartTour() end)
    help:SetPoint("RIGHT", close, "LEFT", -6, 0)
    help:SetScript("OnEnter", function(self) GameTooltip:SetOwner(self, "ANCHOR_BOTTOM"); GameTooltip:AddLine("Take the tour"); GameTooltip:AddLine("A walk through every Supplyline feature.", 1, 1, 1); GameTooltip:Show() end)
    help:HookScript("OnLeave", function() GameTooltip:Hide() end)
    f.help = help

    -- window scale: 60% to 130%, applied when you let go (so the slider doesn't jump under the mouse)
    local sc = CreateFrame("Slider", nil, f)
    sc:SetOrientation("HORIZONTAL"); sc:SetSize(110, 14)
    sc:SetPoint("RIGHT", help, "LEFT", -16, 0)
    sc:SetMinMaxValues(60, 130); sc:SetValueStep(1); sc:SetObeyStepOnDrag(true)
    local A = ns.T.accent
    local track = sc:CreateTexture(nil, "BACKGROUND"); track:SetHeight(2)
    track:SetPoint("LEFT", 0, 0); track:SetPoint("RIGHT", 0, 0); track:SetColorTexture(1, 1, 1, 0.18)
    local fill = sc:CreateTexture(nil, "BORDER"); fill:SetHeight(2); fill:SetPoint("LEFT", 0, 0)
    fill:SetColorTexture(A[1], A[2], A[3], 1)
    local thumb = sc:CreateTexture(nil, "OVERLAY"); thumb:SetTexture("Interface\\CHARACTERFRAME\\TempPortraitAlphaMask")
    thumb:SetSize(12, 12); thumb:SetVertexColor(A[1], A[2], A[3], 1)
    sc:SetThumbTexture(thumb)
    local val = f:CreateFontString(nil, "OVERLAY"); val:SetFontObject(ns.font)
    val:SetPoint("RIGHT", sc, "LEFT", -8, 0); val:SetJustifyH("RIGHT")
    local lbl = f:CreateFontString(nil, "OVERLAY"); lbl:SetFontObject(ns.font)
    lbl:SetPoint("RIGHT", val, "LEFT", -4, 0); lbl:SetText(ns.Gray("Scale"))

    -- Supplyline's sounds on or off (sliding pill switch)
    local snd = ns.Switch(f, 32, 16)
    snd:SetPoint("RIGHT", lbl, "LEFT", -16, 0)
    local sndLbl = f:CreateFontString(nil, "OVERLAY"); sndLbl:SetFontObject(ns.font)
    sndLbl:SetPoint("RIGHT", snd, "LEFT", -6, 0)
    local function paintSnd(instant)
        local on = SupplylineDB.hoverSound ~= false
        snd:SetChecked(on, instant)
        sndLbl:SetText(on and ns.Color("ffffffff", "Sound") or ns.Gray("Sound"))
    end
    snd:SetScript("OnClick", function()
        SupplylineDB.hoverSound = SupplylineDB.hoverSound == false
        paintSnd(false); ns.HoverSound()
    end)
    snd:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        GameTooltip:AddLine("Sounds")
        GameTooltip:AddLine("All of Supplyline's sounds: a soft tick on hover, opening and closing windows, switching tabs, waypoints, route steps and finished shopping-list items. Also /sl sound.", 1, 1, 1, true)
        GameTooltip:Show()
    end)
    snd:SetScript("OnLeave", function() GameTooltip:Hide() end)
    ns.On("SOUND_CHANGED", function() paintSnd(false) end)
    paintSnd(true)
    local function show(v)
        val:SetText(ns.Color("ffffffff", math.floor(v + 0.5) .. "%"))
        local _, mx = sc:GetMinMaxValues(); mx = (mx and mx > 60) and mx or 130
        fill:SetWidth(math.max(1, 110 * (v - 60) / (mx - 60)))
    end
    sc:SetValue(ns.WindowScale() * 100); show(ns.WindowScale() * 100)
    sc:SetScript("OnValueChanged", function(self, v) show(v) end)
    sc:SetScript("OnMouseUp", function(self) ns.SetWindowScale(self:GetValue() / 100, true) end)
    -- on a small screen the top of the range stops where the window would no longer fit
    f:HookScript("OnShow", function()
        local mx = ns.MaxWindowScale() * 100
        sc:SetMinMaxValues(60, mx)
        sc:SetValue(ns.WindowScale() * 100); show(ns.WindowScale() * 100)
    end)
    sc:EnableMouseWheel(true)
    sc:SetScript("OnMouseWheel", function(self, d)
        self:SetValue(math.max(60, math.min(ns.MaxWindowScale() * 100, self:GetValue() + d * 5)))
        ns.SetWindowScale(self:GetValue() / 100)
    end)
    sc:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        GameTooltip:AddLine("Window scale")
        GameTooltip:AddLine("Drag or use the mouse wheel. Right-click for 100%.", 1, 1, 1, true)
        GameTooltip:Show()
    end)
    sc:SetScript("OnLeave", function() GameTooltip:Hide() end)
    sc:HookScript("OnMouseDown", function(self, btn)
        if btn == "RightButton" then self:SetValue(100); ns.SetWindowScale(1) end
    end)
    f.scaleSlider = sc

    -- resize grip, bottom-right: drag to change the window's width and height. The panels reflow:
    -- lists and details show more or fewer rows (and scroll), the map column grows or shrinks.
    local grip = CreateFrame("Button", nil, f)
    grip:SetSize(14, 14); grip:SetPoint("BOTTOMRIGHT", -1, 1)
    grip:SetFrameLevel(f:GetFrameLevel() + 20)
    local gt = grip:CreateTexture(nil, "OVERLAY"); gt:SetAllPoints()
    gt:SetTexture("Interface\\AddOns\\Supplyline\\Media\\UI\\Grip")
    gt:SetVertexColor(0.6, 0.6, 0.65, 0.8)
    grip:SetScript("OnEnter", function(self)
        gt:SetVertexColor(A[1], A[2], A[3], 1)
        GameTooltip:SetOwner(self, "ANCHOR_TOPLEFT")
        GameTooltip:AddLine("Resize")
        GameTooltip:AddLine("Drag to change the window's width and height. Use Scale at the top to make the text and map bigger.", 1, 1, 1, true)
        GameTooltip:Show()
    end)
    grip:SetScript("OnLeave", function() if not grip.sizing then gt:SetVertexColor(0.6, 0.6, 0.65, 0.8) end; GameTooltip:Hide() end)
    grip:SetScript("OnMouseDown", function(self, btn)
        if btn ~= "LeftButton" then return end
        GameTooltip:Hide()
        self.sizing = true
        f:StartSizing("BOTTOMRIGHT")
    end)
    grip:SetScript("OnMouseUp", function(self)
        if not self.sizing then return end
        self.sizing = nil
        f:StopMovingOrSizing()
        if not self:IsMouseOver() then gt:SetVertexColor(0.6, 0.6, 0.65, 0.8) end
        local b = SupplylineDB.browser
        if mapOn() then b.w = math.floor(f:GetWidth() + 0.5) else b.wNoMap = math.floor(f:GetWidth() + 0.5) end
        b.h = math.floor(f:GetHeight() + 0.5)
        ns.SavePoint(f, "browser")
    end)

    -- mode buttons
    local modes = { { "home", "Home" }, { "reagents", "Reagents" }, { "recipes", "Recipes" }, { "zones", "Zones" }, { "shopping", "Shopping list" }, { "planner", "Crafting planner" }, { "help", "Help" } }
    local prev
    for _, m in ipairs(modes) do
        local b = ns.Tab(f, m[2], function()
            if m[1] == state.mode and (m[1] == "reagents" or m[1] == "recipes") then state.prof = nil end   -- click again: back to professions
            ns.SetMode(m[1])
        end)
        b.hideOwnLine = true
        if prev then b:SetPoint("LEFT", prev, "RIGHT", 2, 0) else b:SetPoint("TOPLEFT", 6, -53) end
        modeButtons[m[1]] = b; prev = b
    end
    f.modeButtons = modeButtons
    -- the floating cyan bar under the selected tab, with a soft glow behind it; the glow is anchored to
    -- the bar, so it glides with it
    local tabLine = f:CreateTexture(nil, "OVERLAY", nil, 3)
    tabLine:SetHeight(2)
    tabLine:SetColorTexture(ns.T.accent[1], ns.T.accent[2], ns.T.accent[3], 1)
    local tabGlow = f:CreateTexture(nil, "OVERLAY", nil, 2)
    tabGlow:SetTexture("Interface\\AddOns\\Supplyline\\Media\\UI\\TabGlow")
    tabGlow:SetVertexColor(0, 0.81, 1, 0.55)
    tabGlow:SetPoint("TOPLEFT", tabLine, "TOPLEFT", -10, 6)
    tabGlow:SetPoint("BOTTOMRIGHT", tabLine, "BOTTOMRIGHT", 10, -6)
    hooksecurefunc(tabLine, "Show", function() tabGlow:Show() end)
    hooksecurefunc(tabLine, "Hide", function() tabGlow:Hide() end)
    local tabDrv = CreateFrame("Frame", nil, f)
    local tlX, tlW, tlTX, tlTW = 14, 40, 14, 40
    local function paintTabLine()
        tabLine:ClearAllPoints()
        tabLine:SetPoint("TOPLEFT", f, "TOPLEFT", tlX, -75)
        tabLine:SetWidth(math.max(12, tlW))
    end
    local lineOn                     -- the tab the underline sits under
    function f.GlideTab(btn)
        if not btn then return end
        lineOn = btn
        local fl, bl = f:GetLeft(), btn:GetLeft()
        local targetW = math.max(12, (btn:GetWidth() or 40) - 20)   -- inset 10px each side: a floating bar
        if not (fl and bl) then
            -- not laid out yet (the window hasn't been shown): sit under the tab now, glide from here later
            tabDrv:SetScript("OnUpdate", nil)
            tabLine:ClearAllPoints()
            tabLine:SetPoint("BOTTOMLEFT", btn, "BOTTOMLEFT", 10, 0)
            tabLine:SetWidth(targetW)
            tabLine:Show()
            tlX = nil
            return
        end
        local targetX = (bl - fl) + 10
        if not tabLine:IsShown() or not tlX then
            tabDrv:SetScript("OnUpdate", nil)
            tlX, tlW = targetX, targetW
            tabLine:Show()
            paintTabLine()
            return
        end
        tlTX, tlTW = targetX, targetW
        tabDrv:SetScript("OnUpdate", function(_, el)
            local k = math.min(1, (el or 0.016) * 18)
            tlX = tlX + (tlTX - tlX) * k
            tlW = tlW + (tlTW - tlW) * k
            if math.abs(tlTX - tlX) < 0.4 and math.abs(tlTW - tlW) < 0.4 then
                tlX, tlW = tlTX, tlTW
                paintTabLine()
                tabDrv:SetScript("OnUpdate", nil)
                return
            end
            paintTabLine()
        end)
    end
    tabLine:Hide()
    -- once the window is on screen, pin the underline to real positions so the next switch can glide
    f:HookScript("OnShow", function() C_Timer.After(0, function() if lineOn then tlX = nil; f.GlideTab(lineOn) end end) end)

    -- search
    local search = CreateFrame("EditBox", nil, f, "SearchBoxTemplate")
    search:SetSize(420, 26)   -- 26px: its underline stays clear of the pane outlines below
    search:SetPoint("TOPLEFT", f, "TOPLEFT", LIST_W + 24, -81)
    ns.SearchBubble(search)
    search:SetScript("OnTextChanged", function(self, user)
        SearchBoxTemplate_OnTextChanged(self)
        state.search = (self:GetText() or ""):lower()
        list.offset = 0
        rebuild()
    end)
    f.search = search

    -- where you are in the list, and the "only what I can use" switch
    f.crumb = Text(f); f.crumb:SetPoint("TOPLEFT", 12, -91); f.crumb:SetWidth(LIST_W - 64); f.crumb:SetWordWrap(false)
    f.count = f.crumb

    -- profession title bar: shown instead of the crumb while you're inside a profession (Reagents or
    -- Recipes). Back button, the profession's name and how many it has, its faction trainer buttons on the right.
    local profBar = CreateFrame("Frame", nil, f)
    profBar:SetPoint("TOPLEFT", f, "TOPLEFT", 10, -82)
    profBar:SetSize(LIST_W, PROF_BAR_H)
    profBar:Hide()
    -- a dark pill behind the header (no outline)
    profBar.bg = ns.Pill(profBar, "fill", "BACKGROUND", 0):Follow(profBar, 0, 0)
    profBar.bg:SetColor(0.05, 0.07, 0.09, 0.96)
    local back = CreateFrame("Button", nil, profBar)
    back:SetSize(26, 26); back:SetPoint("LEFT", 8, 0)
    back.ring = ns.Pill(back, "fill", "BORDER", 0):Follow(back, 0, 0)
    back.ring:SetColor(ns.T.accent[1], ns.T.accent[2], ns.T.accent[3], 0.16)
    back.arrow = back:CreateTexture(nil, "ARTWORK")
    back.arrow:SetTexture("Interface\\AddOns\\Supplyline\\Media\\UI\\Arrow")
    back.arrow:SetSize(16, 16); back.arrow:SetPoint("CENTER", 0, 0)
    back.arrow:SetVertexColor(ns.T.accent[1], ns.T.accent[2], ns.T.accent[3], 1)
    back:SetScript("OnClick", function() ns.PlayUISound("tab"); ns.ShowDetails({ back = true }) end)
    back:SetScript("OnEnter", function(self)
        ns.HoverSound()
        back.ring:SetColor(ns.T.accent[1], ns.T.accent[2], ns.T.accent[3], 0.34)
        back.arrow:SetVertexColor(1, 1, 1, 1)
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        GameTooltip:AddLine("Back to all professions")
        GameTooltip:Show()
    end)
    back:SetScript("OnLeave", function()
        back.ring:SetColor(ns.T.accent[1], ns.T.accent[2], ns.T.accent[3], 0.16)
        back.arrow:SetVertexColor(ns.T.accent[1], ns.T.accent[2], ns.T.accent[3], 1)
        GameTooltip:Hide()
    end)
    profBar.back = back
    -- the profession's icon, in a circle with a thin cyan ring
    profBar.iconRing = profBar:CreateTexture(nil, "BORDER")
    profBar.iconRing:SetTexture("Interface\\CHARACTERFRAME\\TempPortraitAlphaMask")
    profBar.iconRing:SetVertexColor(ns.T.accent[1], ns.T.accent[2], ns.T.accent[3], 0.85)
    profBar.iconRing:SetSize(40, 40); profBar.iconRing:SetPoint("LEFT", back, "RIGHT", 7, 0)
    profBar.icon = profBar:CreateTexture(nil, "ARTWORK")
    profBar.icon:SetSize(36, 36); profBar.icon:SetPoint("CENTER", profBar.iconRing, "CENTER")
    local mk = profBar.CreateMaskTexture and profBar:CreateMaskTexture()
    if mk then
        mk:SetTexture("Interface\\CHARACTERFRAME\\TempPortraitAlphaMask", "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
        mk:SetAllPoints(profBar.icon)
        profBar.icon:AddMaskTexture(mk)
    end
    -- two lines: the name (large title font, in the profession's colour), and its count underneath
    profBar.name = Text(profBar, true); profBar.name:SetPoint("BOTTOMLEFT", profBar.iconRing, "RIGHT", 9, 1); profBar.name:SetWordWrap(false)
    profBar.sub = Text(profBar); profBar.sub:SetPoint("TOPLEFT", profBar.iconRing, "RIGHT", 10, -3); profBar.sub:SetWordWrap(false)
    profBar.nameFont, profBar.subFont = ns.fontTitle or profBar.name:GetFontObject(), ns.font
    -- Long names ("Leatherworking", "Blacksmithing") are never cut off with "...": a name too wide for the
    -- title font steps down a size.
    function profBar:SetProfession(info, shown, what)
        local function width(fs) return math.ceil(fs:GetStringWidth() or 0) + 1 end
        -- room from the name's start (back 8+26, gap 7, icon 40, gap 9) to the stacked faction buttons
        -- (the last 8 + 22px), with 6px of air
        local room = LIST_W - (8 + 26 + 7 + 40 + 9) - (8 + 22) - 6
        self.icon:SetTexture(info.icon or "Interface\\Icons\\INV_Misc_QuestionMark")
        self.name:SetFontObject(self.nameFont); self.sub:SetFontObject(self.subFont)
        self.name:SetText(ns.Color(info.color, info.name))
        self.sub:SetText(ns.Gray(shown .. " " .. what))
        local nw = width(self.name)
        if nw > room then self.name:SetFontObject(ns.fontBig or ns.font); nw = width(self.name) end
        if nw > room then self.name:SetFontObject(ns.font); nw = width(self.name) end
        self.sub:Show()
        self.name:SetWidth(nw); self.sub:SetWidth(width(self.sub))
    end
    f.profBar = profBar

    -- trainers and vendors of the open profession, per faction (right end of the profession bar)
    f.facTabs = {}
    for i, side in ipairs({ { "A", "Alliance", "Interface\\Icons\\INV_BannerPVP_02" }, { "H", "Horde", "Interface\\Icons\\INV_BannerPVP_01" } }) do
        local b = CreateFrame("Button", nil, profBar, "BackdropTemplate")
        b:SetSize(22, 22)
        ns.SkinFrame(b, { 0, 0, 0, 1 }, ns.T.border)
        b.ic = b:CreateTexture(nil, "ARTWORK"); b.ic:SetPoint("TOPLEFT", 1, -1); b.ic:SetPoint("BOTTOMRIGHT", -1, 1)
        b.ic:SetTexture(side[3]); b.ic:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        local hl = b:CreateTexture(nil, "HIGHLIGHT"); hl:SetAllPoints(); hl:SetColorTexture(ns.T.accent[1], ns.T.accent[2], ns.T.accent[3], 0.25)
        b:SetScript("OnClick", function(self) if state.prof then ns.ProfessionNPCMenu(self, state.prof, side[1]) end end)
        hooksecurefunc(b, "LockHighlight", function(self) self:SetBackdropBorderColor(ns.T.accent[1], ns.T.accent[2], ns.T.accent[3], 1) end)
        hooksecurefunc(b, "UnlockHighlight", function(self) self:SetBackdropBorderColor(ns.T.border[1], ns.T.border[2], ns.T.border[3], 1) end)
        -- stacked on the bar's right end: Alliance above, Horde below
        if i == 1 then b:SetPoint("BOTTOMRIGHT", profBar, "RIGHT", -8, 2) else b:SetPoint("TOPRIGHT", profBar, "RIGHT", -8, -2) end
        b:SetScript("OnEnter", function(self)
            local info = ns.PROF[state.prof]
            GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
            GameTooltip:AddLine(side[2] .. " " .. (info and info.name or "") .. " trainers and vendors")
            GameTooltip:AddLine("Click for the list with zones and coordinates; click a name for a waypoint.", 1, 1, 1, true)
            GameTooltip:Show()
        end)
        b:HookScript("OnLeave", function() GameTooltip:Hide() end)
        b:Hide()
        f.facTabs[i] = b
    end
    local usable = ns.RoundCheck(f, 16)
    usable:SetPoint("LEFT", search, "RIGHT", 18, 0)
    usable.label = Text(f); usable.label:SetPoint("LEFT", usable, "RIGHT", 6, 0)
    local function paintUsable()
        usable:SetChecked(ns.OnlyUsable())
        usable.label:SetText(ns.OnlyUsable() and ns.Accent("Only what I can use") or ns.Gray("Showing everything"))
    end
    usable:SetScript("OnClick", function()
        SupplylineDB.onlyUsable = not ns.OnlyUsable()
        paintUsable()
        ns.Fire("USABLE_CHANGED")
    end)
    usable:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        GameTooltip:AddLine("Only what I can use")
        GameTooltip:AddLine("Hides vendors of the other faction, mobs far above your level or friendly to you, nodes and recipes above your skill, and items behind reputation you don't have. A line under each section tells you how many are hidden.", 1, 1, 1, true)
        GameTooltip:Show()
    end)
    usable:SetScript("OnLeave", function() GameTooltip:Hide() end)
    paintUsable()
    f.usable = usable

    -- small pills after the filter: "Here: <Zone>" (a toggle) and how fresh your prices are.
    -- Each has a crisp 1px edge and grows to fit its text, so a long zone name is never cut off.
    local function pillButton()
        local b = CreateFrame("Button", nil, f)
        b:SetHeight(20)
        b.pill = ns.BorderPill(b, "BACKGROUND", 0):Follow(b)
        b.text = b:CreateFontString(nil, "OVERLAY"); b.text:SetFontObject(ns.fontMicro or ns.font)
        b.text:SetPoint("CENTER", 0, 0); b.text:SetWordWrap(false)
        function b:Fit() self:SetWidth(math.max(64, math.ceil(self.text:GetStringWidth() or 48) + 18)) end
        return b
    end
    local herePill = pillButton()
    herePill:SetPoint("LEFT", usable.label, "RIGHT", 14, 0)
    local function paintHere()
        local map = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player")
        herePill.text:SetText("Here: " .. (map and ns.ZoneName(map) or "Unknown"))
        herePill:Fit()
        if state.hereOnly then
            herePill.pill:SetFill(0.04, 0.22, 0.28, 1)
            herePill.pill:SetEdge(ns.T.accent[1], ns.T.accent[2], ns.T.accent[3], 1)
            herePill.text:SetTextColor(ns.T.accent[1], ns.T.accent[2], ns.T.accent[3])
        else
            herePill.pill:SetFill(0.08, 0.085, 0.10, 1)
            herePill.pill:SetEdge(ns.T.border[1], ns.T.border[2], ns.T.border[3], 1)
            herePill.text:SetTextColor(ns.T.dim[1], ns.T.dim[2], ns.T.dim[3])
        end
    end
    herePill:SetScript("OnClick", function()
        ns.PlayUISound("tab")
        state.hereOnly = not state.hereOnly
        if state.hereOnly and state.mode == "home" then ns.SetMode("reagents") end
        paintHere(); list.offset = 0; rebuild()
    end)
    herePill:SetScript("OnEnter", function(self)
        ns.HoverSound()
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        GameTooltip:AddLine("Only this zone")
        GameTooltip:AddLine("Shows only the reagents you can get in the zone you're standing in. Click again to show every zone.", 1, 1, 1, true)
        GameTooltip:Show()
    end)
    herePill:SetScript("OnLeave", function() GameTooltip:Hide() end)
    -- moving to a new zone updates the pill, and the list when the filter is on
    local zoneWatch = CreateFrame("Frame")
    zoneWatch:RegisterEvent("ZONE_CHANGED_NEW_AREA")
    zoneWatch:SetScript("OnEvent", function()
        if not f:IsShown() then return end
        paintHere()
        if state.hereOnly then list.offset = 0; rebuild() end
    end)
    paintHere()
    f.herePill = herePill

    local ahPill = pillButton()
    ahPill:SetPoint("LEFT", herePill, "RIGHT", 8, 0)
    ahPill.pill:SetFill(0.08, 0.085, 0.10, 1)
    ahPill.pill:SetEdge(ns.T.border[1], ns.T.border[2], ns.T.border[3], 1)
    ahPill.text:SetTextColor(ns.T.dim[1], ns.T.dim[2], ns.T.dim[3])
    local function paintAH()
        local age = ns.Prices and ns.Prices.LatestAgeText and ns.Prices.LatestAgeText()
        ahPill.text:SetText(age and ("AH: " .. age) or ("Prices: " .. (ns.Prices and ns.Prices.SourceLabel() or "None")))
        ahPill:Fit()
    end
    ahPill:SetScript("OnEnter", function(self)
        ns.HoverSound()
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        GameTooltip:AddLine("How fresh your prices are")
        GameTooltip:AddLine("Prices from: " .. (ns.Prices and ns.Prices.SourceLabel() or "None"), 1, 1, 1, true)
        GameTooltip:AddLine("To update, open the auction house and press Scan reagent prices (or type /sl route scan).", 1, 1, 1, true)
        GameTooltip:Show()
    end)
    ahPill:SetScript("OnLeave", function() GameTooltip:Hide() end)
    ns.On("PRICES_CHANGED", paintAH)
    f:HookScript("OnShow", function() paintHere(); paintAH() end)
    paintAH()
    f.ahPill = ahPill

    buildList(f)
    f.listBox = list.box
    buildPicker(list.box)

    -- embedded zone map (right column)
    local mapFrame = ns.CreateMiniMap(f, MAP_W, MAP_H)
    mapFrame:SetWidth(MAP_W)
    mapFrame:SetShown(mapOn())
    f.mapFrame = mapFrame

    -- detail pane
    local right = CreateFrame("Frame", nil, f)
    right:SetPoint("TOPLEFT", LIST_W + 24, PANE_TOP)
    f.right = right
    -- fits the map column and the details into the window's current width and height.
    -- The map column keeps its proportions and is shown smaller or larger as a whole (like the
    -- Scale slider, but only for the map), so every card, label and pin is always there.
    local function anchorRight()
        local fw, fh = frameW(), frameH()
        local x = LIST_W + 24
        if mapOn() then
            local avail = fw - x - 10
            local mapCol = math.floor(avail * MAP_COL / (MAP_COL + DETAIL_W))
            if avail - mapCol < MIN_DETAIL then mapCol = avail - MIN_DETAIL end
            mapCol = math.max(MIN_MAP_COL, mapCol)
            local k = (mapCol - 16) / MAP_W
            mapFrame:SetScale(k)
            mapFrame:ClearAllPoints()
            mapFrame:SetPoint("TOPLEFT", f, "TOPLEFT", x / k, PANE_TOP / k)
            mapFrame:SetHeight((fh + PANE_TOP - 10) / k)
            x = x + mapCol
        end
        right:ClearAllPoints()
        right:SetPoint("TOPLEFT", x, PANE_TOP)
        right:SetPoint("BOTTOMRIGHT", -10, 16)   -- leaves the corner free for the resize grip
        detail.width = fw - 10 - x - 12
        -- the search bar shares its row with "Only what I can use"
        if f.search then f.search:SetWidth(math.max(170, math.min(340, fw - (LIST_W + 24) - 430))) end
    end
    f.Relayout = function()
        anchorRight()
        list:Refresh()
        if detail.scroll then layoutDetail() end
    end
    local relayoutPending
    f:HookScript("OnSizeChanged", function()
        if relayoutPending then return end
        relayoutPending = true
        C_Timer.After(0, function() relayoutPending = false; if f.Relayout then f.Relayout() end end)
    end)
    anchorRight()
    local mapToggle = Button(f, mapOn() and "Hide map" or "Show map", 80, 20, function(self)
        SupplylineDB.hideBrowserMap = mapOn() or nil
        f.UpdateBounds()
        f:SetWidth(savedW())
        if ns.SetWindowScale then ns.SetWindowScale(SupplylineDB.browser.scale or 1, true) end   -- still fits with the map open?
        mapFrame:SetShown(mapOn())
        anchorRight()
        self:SetText(mapOn() and "Hide map" or "Show map")
        if detail.scroll then layoutDetail() end
    end)
    mapToggle:SetPoint("TOPRIGHT", -12, -54)
    -- 70% cyan outlines around the list, the zone map and the details (they replace the old grey divider).
    -- Each sits 4px outside its pane; the map's outline follows the map at any map scale.
    local listEdge = PaneOutline(f, list.box)
    listEdge:SetPoint("TOPLEFT", list.box, "TOPLEFT", -4, 4); listEdge:SetPoint("BOTTOMRIGHT", list.box, "BOTTOMRIGHT", 4, -4)
    -- (offsets are in the outline's own, unscaled pixels, so the map's air stays 4px at any map scale)
    local mapEdge = PaneOutline(f, mapFrame)
    mapEdge:SetPoint("TOPLEFT", mapFrame, "TOPLEFT", -4, 4); mapEdge:SetPoint("BOTTOMRIGHT", mapFrame, "BOTTOMRIGHT", 4, -4)
    local rightEdge = PaneOutline(f, right)
    rightEdge:SetPoint("TOPLEFT", right, "TOPLEFT", -6, 4); rightEdge:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -6, 6)

    -- item header
    local hd = CreateFrame("Frame", nil, right)
    hd:SetPoint("TOPLEFT"); hd:SetPoint("TOPRIGHT"); hd:SetHeight(74)
    local hdBg = CreateFrame("Frame", nil, hd, "BackdropTemplate"); hdBg:SetSize(42, 42); hdBg:SetPoint("TOPLEFT"); ns.SkinFrame(hdBg, { 0, 0, 0, 1 }, ns.T.border)
    hd.icon = hdBg:CreateTexture(nil, "ARTWORK"); hd.icon:SetPoint("TOPLEFT", 1, -1); hd.icon:SetPoint("BOTTOMRIGHT", -1, 1); hd.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    hd.name = Text(hd, true); hd.name:SetPoint("TOPLEFT", hd.icon, "TOPRIGHT", 8, 0); hd.name:SetPoint("RIGHT", hd, "RIGHT", -4, 0); hd.name:SetWordWrap(false)
    hd.info = Text(hd); hd.info:SetPoint("TOPLEFT", hd.name, "BOTTOMLEFT", 0, -3)
    hd.have = Text(hd); hd.have:SetPoint("TOPLEFT", hd.info, "BOTTOMLEFT", 0, -3)
    hd.focus = Button(hd, "Show pins", 84, 20, function()
        if ns.focusItem == hd.itemID then ns.focusItem = nil else ns.focusItem = hd.itemID; ns.OpenMap(C_Map.GetBestMapForUnit("player")) end
        ns.Fire("FOCUS_CHANGED")
        hd.focus:SetText(ns.focusItem == hd.itemID and "Hide pins" or "Show pins")
    end)
    hd.focus:SetPoint("BOTTOMRIGHT", 0, 2)
    hd.track = Button(hd, "Track", 64, 20, function()
        if SupplylineDB.list[hd.itemID] then
            ns.SetListQty(hd.itemID, 0)
        else
            local q = (detail.qty and detail.qty[hd.itemID]) or tonumber(hd.qty:GetText()) or 20
            ns.SetListQty(hd.itemID, q)
        end
        showItem(hd.itemID)
    end)
    hd.track:SetPoint("RIGHT", hd.focus, "LEFT", -4, 0)
    hd.qty = CreateFrame("EditBox", nil, hd, "InputBoxTemplate")
    ns.SkinEditBox(hd.qty)
    hd.qty:SetSize(40, 20); hd.qty:SetAutoFocus(false); hd.qty:SetNumeric(true)
    hd.qty:SetPoint("RIGHT", hd.track, "LEFT", -6, 0)
    hd.qty:SetScript("OnEnterPressed", function(self) self:ClearFocus(); hd.track:Click() end)
    detail.header = hd

    -- recipe header
    local rh = CreateFrame("Frame", nil, right)
    rh:SetAllPoints(hd)
    local rhBg = CreateFrame("Frame", nil, rh, "BackdropTemplate"); rhBg:SetSize(42, 42); rhBg:SetPoint("TOPLEFT"); ns.SkinFrame(rhBg, { 0, 0, 0, 1 }, ns.T.border)
    rh.icon = rhBg:CreateTexture(nil, "ARTWORK"); rh.icon:SetPoint("TOPLEFT", 1, -1); rh.icon:SetPoint("BOTTOMRIGHT", -1, 1); rh.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    rh.name = Text(rh, true); rh.name:SetPoint("TOPLEFT", rh.icon, "TOPRIGHT", 8, 0); rh.name:SetPoint("RIGHT", rh, "RIGHT", -4, 0); rh.name:SetWordWrap(false)
    rh.info = Text(rh); rh.info:SetPoint("TOPLEFT", rh.name, "BOTTOMLEFT", 0, -3)
    rh.add = Button(rh, "Add to list", 90, 20, function()
        ns.AddRecipe(rh.spellID, tonumber(rh.qty:GetText()) or 1)
    end)
    rh.add:SetPoint("RIGHT", rh.pins or rh, "LEFT", -4, 0)
    rh.pins = Button(rh, "Show pins", 90, 20, function()
        if ns.focusRecipe == rh.spellID then ns.focusRecipe = nil else ns.focusRecipe = rh.spellID; ns.OpenMap(C_Map.GetBestMapForUnit("player")) end
        ns.Fire("FOCUS_CHANGED")
        rh.pins:SetText(ns.focusRecipe == rh.spellID and "Hide pins" or "Show pins")
    end)
    rh.pins:SetPoint("BOTTOMRIGHT", 0, 2)
    rh.add:ClearAllPoints(); rh.add:SetPoint("RIGHT", rh.pins, "LEFT", -4, 0)
    rh.qty = CreateFrame("EditBox", nil, rh, "InputBoxTemplate")
    ns.SkinEditBox(rh.qty)
    rh.qty:SetSize(40, 20); rh.qty:SetAutoFocus(false); rh.qty:SetNumeric(true); rh.qty:SetText("1")
    rh.qty:SetPoint("RIGHT", rh.add, "LEFT", -6, 0)
    rh.qty:SetScript("OnTextChanged", function(self, user) if user and rh.spellID then ns.ShowRecipe(rh.spellID) end end)
    rh.qty:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
    local crafts = Text(rh); crafts:SetPoint("RIGHT", rh.qty, "LEFT", -6, 0); crafts:SetText(ns.Gray("Crafts"))
    rh:Hide()
    detail.recipeHeader = rh

    -- answer card (inside the scrolling body, above the sources)
    -- scrolling body
    -- faint SL coin in the empty details pane
    local wm = right:CreateTexture(nil, "BACKGROUND", nil, 1)
    wm:SetTexture("Interface\\AddOns\\Supplyline\\Media\\Brand\\Watermark")
    wm:SetSize(200, 200); wm:SetPoint("BOTTOMRIGHT", -30, 20)
    wm:SetVertexColor(0.75, 0.9, 1, 0.06)
    wm:Hide()
    detail.watermark = wm
    local scroll = CreateFrame("ScrollFrame", nil, right)
    scroll:SetPoint("TOPLEFT", 0, -80)
    scroll:SetPoint("BOTTOMRIGHT", -12, 0)
    local content = CreateFrame("Frame", nil, scroll)
    content:SetSize(10, 10)
    scroll:SetScrollChild(content)
    detail.scroll, detail.content = scroll, content
    local card = CreateFrame("Frame", nil, right, "BackdropTemplate")
    card:SetPoint("TOPLEFT", 0, -80)
    ns.SkinFrame(card, { 0.025, 0.065, 0.085, 0.96 }, ns.T.accent)
    local cbar = card:CreateTexture(nil, "ARTWORK"); cbar:SetPoint("TOPLEFT", 1, -1); cbar:SetPoint("BOTTOMLEFT", 1, 1); cbar:SetWidth(2)
    cbar:SetColorTexture(ns.T.accent[1], ns.T.accent[2], ns.T.accent[3], 1)
    card.label = Text(card); card.label:SetPoint("TOPLEFT", 10, -10)
    card.title = Text(card, true); card.title:SetPoint("TOPLEFT", card.label, "BOTTOMLEFT", 0, -4); card.title:SetJustifyH("LEFT"); card.title:SetWordWrap(true)
    card.detail = Text(card); card.detail:SetPoint("TOPLEFT", card.title, "BOTTOMLEFT", 0, -4); card.detail:SetJustifyH("LEFT"); card.detail:SetWordWrap(true)
    card.extra = Text(card); card.extra:SetPoint("TOPLEFT", card.detail, "BOTTOMLEFT", 0, -6); card.extra:SetJustifyH("LEFT"); card.extra:SetWordWrap(true)
    card.buttons = {}
    for i = 1, 3 do
        local b = ns.FlatButton(card, "", 90, 22, function(self) if self.fn then self.fn() end end, i == 1)
        if i == 1 then b:SetPoint("BOTTOMLEFT", 10, 10) else b:SetPoint("LEFT", card.buttons[i - 1], "RIGHT", 6, 0) end
        card.buttons[i] = b
    end
    -- text mode (recipes) or verdict mode (reagents): which parts show
    local textParts = { cbar, card.label, card.title, card.detail, card.extra }
    function card.SetMode(mode)
        card.mode = mode
        local verdict = mode == "verdict"
        for _, p in ipairs(textParts) do p:SetShown(not verdict) end
        if verdict then for _, b in ipairs(card.buttons) do b:Hide() end end
        card.v:SetShown(verdict)
        if verdict then
            card:SetBackdropColor(0.045, 0.05, 0.06, 0.97)
            card:SetBackdropBorderColor(ns.T.border[1], ns.T.border[2], ns.T.border[3], 1)
        else
            card:SetBackdropColor(0.025, 0.065, 0.085, 0.96)
            card:SetBackdropBorderColor(ns.T.accent[1], ns.T.accent[2], ns.T.accent[3], 1)
        end
    end
    ns.BuildVerdict(card)
    card:Hide()
    detail.card = card
    detail.bar = Scrollbar(right, function(v) scroll:SetVerticalScroll(v) end)
    detail.bar:SetPoint("TOPRIGHT", 0, -80); detail.bar:SetPoint("BOTTOMRIGHT", 0, 0)
    ns.SmoothScroll(scroll, detail.bar, 48)
    hd:Hide()

    showIdle()

    -- Home and Crafting planner pages cover the map and details
    if ns.CreatePages then
        local page = ns.CreatePages(f)
        page:SetPoint("TOPLEFT", LIST_W + 24, PANE_TOP)
        page:SetPoint("BOTTOMRIGHT", -10, 10)
        f.page = page
        local pageEdge = PaneOutline(f, page)
        pageEdge:SetPoint("TOPLEFT", page, "TOPLEFT", -4, 4); pageEdge:SetPoint("BOTTOMRIGHT", page, "BOTTOMRIGHT", 4, -4)
    end
    ns.On("ROUTE_CHANGED", function() if f:IsShown() and detail.idle then showIdle() end end)
    ns.On("PRICES_CHANGED", function() if f:IsShown() and detail.idle then showIdle() end end)
    local idleTick = 0
    f:HookScript("OnUpdate", function(_, el)
        idleTick = idleTick + el
        if idleTick < 5 then return end
        idleTick = 0
        if detail.idle and f.right:IsShown() then showIdle() end
    end)
    ns.On("USABLE_CHANGED", function()
        paintUsable()
        rebuild()
        if detail.header:IsShown() and detail.header.itemID then showItem(detail.header.itemID)
        elseif detail.recipeHeader:IsShown() and detail.recipeHeader.spellID then ns.ShowRecipe(detail.recipeHeader.spellID) end
    end)

    f:SetScript("OnShow", function() ns.SetMode(state.mode); layoutDetail() end)
    ns.On("LIST_CHANGED", function()
        if not f:IsShown() then return end
        if state.mode == "shopping" then
            local off = list.offset
            rebuild()
            list.offset = math.min(off or 0, maxOffset()); list:Refresh()
        end
        -- redraw the open item in place: same scroll position, maps untouched
        if detail.header:IsShown() and detail.header.itemID then
            if detail.rerender then detail.rerender() else showItem(detail.header.itemID) end
        end
    end)
    ns.On("PALETTE_CHANGED", function()
        if not f:IsShown() then return end
        rebuild(); list:Refresh()
        if detail.header:IsShown() and detail.header.itemID then
            if detail.rerender then detail.rerender() else showItem(detail.header.itemID) end
        end
    end)
    ns.On("KNOWN_CHANGED", function()
        if not f:IsShown() then return end
        if detail.header:IsShown() and detail.header.itemID then
            if detail.rerender then detail.rerender() else showItem(detail.header.itemID) end
        end
    end)
end

-- pages (Home, Crafting planner) swap with the map + details
function ns.ShowPage(name)
    if not f or not f.page then return end
    f.mapFrame:Hide(); f.right:Hide()
    f.page:Show()
    f.page:Render(name)
end
function ns.HidePage()
    if not f or not f.page then return end
    f.page:Hide()
    f.mapFrame:SetShown(mapOn()); f.right:Show()
end
ns.BrowserMapOn = mapOn

-- window scale (shared by the main window, the welcome window and the tour card)
-- the biggest scale that still fits the whole window on your screen (never above 130%)
function ns.MaxWindowScale()
    local sw, sh = UIParent:GetWidth() or 0, UIParent:GetHeight() or 0
    if sw <= 0 or sh <= 0 then return 1.3 end
    local fit = math.min(sw * 0.98 / frameW(), sh * 0.98 / frameH())
    return math.max(0.6, math.min(1.3, math.floor(fit * 20) / 20))
end
function ns.WindowScale()
    local v = SupplylineDB and SupplylineDB.browser and SupplylineDB.browser.scale or 1
    return math.max(0.6, math.min(ns.MaxWindowScale(), v))
end
function ns.SetWindowScale(v, exact)
    v = math.max(0.6, math.min(1.3, exact and math.floor(v * 100 + 0.5) / 100 or math.floor(v * 20 + 0.5) / 20))
    SupplylineDB.browser.scale = v                 -- what you picked; shown smaller only if it wouldn't fit
    v = math.min(v, ns.MaxWindowScale())
    for _, name in ipairs({ "SupplylineBrowser", "SupplylineWelcome", "SupplylineTourCard" }) do
        local w = _G[name]
        if w and w.GetScale then
            local old = w:GetScale() or 1
            if math.abs(old - v) > 0.001 then
                -- keep the window's top-left corner where it is on screen
                local l, t = w:GetLeft(), w:GetTop()
                w:SetScale(v)
                if w.UpdateBounds then w.UpdateBounds() end
                if l and t and name == "SupplylineBrowser" then
                    w:ClearAllPoints()
                    w:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", l * old / v, t * old / v)
                    ns.SavePoint(w, "browser")
                end
            end
        end
    end
    if f and f.scaleSlider and math.abs(f.scaleSlider:GetValue() - v * 100) > 0.5 then f.scaleSlider:SetValue(v * 100) end
end

function ns.ToggleBrowser(show)
    if not f then build() end
    if show == nil then show = not f:IsShown() end
    local was = f:IsShown()
    f:SetShown(show)
    if show and not was then ns.AnimateOpen(f); ns.PlayUISound("open")
    elseif not show and was then ns.PlayUISound("close") end
end

function ns.ShowItem(itemID)
    if not f then build() end
    if ns.RecordRecent then ns.RecordRecent("item", itemID) end
    f:Show()
    if state.mode ~= "reagents" and state.mode ~= "shopping" then state.prof = nil; ns.SetMode("reagents") end
    state.selected = "i" .. itemID
    ns.focusItem = itemID; ns.Fire("FOCUS_CHANGED")
    showItem(itemID)
    list:Refresh()
end

-- read-only hooks for the offline test harness (no effect in game)
ns._test = {
    picker = function() return picker end,
    list = function() return list.data end,
    mode = function() return state.mode, state.prof end,
    detail = function() return detail end,
    selftest = function()
        local fails = {}
        local function check(name, cond) if not cond then fails[#fails + 1] = name end end
        local id1, n1 = ns.Route.ParseLoot("You receive loot: |cff1eff00|Hitem:2770::::::::60:::::::|h[Copper Ore]|h|rx3.")
        check("ParseLoot multi", id1 == 2770 and n1 == 3)
        local id2, n2, pushed = ns.Route.ParseLoot("You receive item: |cffffffff|Hitem:2770::::::::60:::::::|h[Copper Ore]|h|r.")
        check("ParseLoot pushed is flagged", id2 == 2770 and n2 == 1 and pushed == true)
        local id3 = ns.Route.ParseLoot("Ally receives loot: |cffffffff|Hitem:2770::::::::60:::::::|h[Copper Ore]|h|r.")
        check("ParseLoot ignores others", id3 == nil)
        local P = ns.Prices
        check("BuyPrice never uses a sell value", (P.Market(2770) or P.VendorBuy(2770)) and true or P.BuyPrice(2770) == nil)
        check("KnowsRecipe safe on nil", ns.KnowsRecipe(nil) == nil)
        return #fails == 0, fails
    end,
}

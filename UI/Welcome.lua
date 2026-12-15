-- Supplyline - welcome window and guided tour.
-- The welcome window opens once on your first login (and any time with /sl welcome). The tour opens the windows it
-- talks about, outlines each part in cyan and explains it in a small card with Back / Next.
local _, ns = ...

local T = ns.T

----------------------------------------------------------------------------------------------------
-- welcome window
----------------------------------------------------------------------------------------------------
local welcome

local FEATURES = {
    { "The answer first", "Open any reagent or pattern and the top card says the best way for you to get it - and whether buying or farming is better." },
    { "See it on the map", "A zone map inside the window, pins on your world map, and a waypoint to the nearest spot in one click." },
    { "Farm on a route", "The best zones ranked, then a loop through every node with lines on your minimap and a small route window." },
    { "Know what it's worth", "Gold per hour from TSM, Auctionator, Auctioneer, Naowh or your own auction house scans." },
    { "Shopping list", "Track what you need; progress shows in tooltips and on the route, with a sound when you're done." },
    { "Crafting planner", "Plan your crafts; it works out every reagent, the parts you can make, what you already have and what the rest costs." },
}

local function buildWelcome()
    local f = CreateFrame("Frame", "SupplylineWelcome", UIParent, "BackdropTemplate")
    f:SetSize(560, 494)
    f:SetPoint("CENTER", 0, 40)
    f:SetFrameStrata("DIALOG")
    f:SetToplevel(true)
    f:EnableMouse(true); f:SetMovable(true); f:RegisterForDrag("LeftButton"); f:SetClampedToScreen(true)
    f:SetScript("OnDragStart", f.StartMoving)
    f:SetScript("OnDragStop", f.StopMovingOrSizing)
    ns.SkinFrame(f)
    ns.AddShadow(f, 14)
    tinsert(UISpecialFrames, "SupplylineWelcome")
    if ns.WindowScale then f:SetScale(ns.WindowScale()) end

    local close = ns.CloseButton(f); close:SetPoint("TOPRIGHT", -6, -6)

    -- the Supplyline map art across the top
    local art = f:CreateTexture(nil, "BACKGROUND", nil, 1)
    art:SetTexture("Interface\\AddOns\\Supplyline\\Media\\Brand\\HomeBanner")
    art:SetPoint("TOPLEFT", 1, -1); art:SetPoint("TOPRIGHT", -1, -1); art:SetHeight(150)
    art:SetTexCoord(0, 1, 0.22, 0.78)
    local artLine = ns.AccentLine(f); artLine:SetPoint("TOPLEFT", 1, -151); artLine:SetPoint("TOPRIGHT", -1, -151)

    local icon = f:CreateTexture(nil, "ARTWORK")
    icon:SetTexture(ns.ICON); icon:SetSize(84, 84); icon:SetPoint("TOPLEFT", 18, -168)
    local frameLine = CreateFrame("Frame", nil, f, "BackdropTemplate")
    frameLine:SetPoint("TOPLEFT", icon, -1, 1); frameLine:SetPoint("BOTTOMRIGHT", icon, 1, -1)
    ns.SkinFrame(frameLine, { 0, 0, 0, 0 }, T.accent)

    local title = f:CreateFontString(nil, "OVERLAY"); title:SetFontObject(ns.fontBig)
    title:SetPoint("TOPLEFT", icon, "TOPRIGHT", 16, -6)
    title:SetText("Welcome to Supplyline")
    local sub = f:CreateFontString(nil, "OVERLAY"); sub:SetFontObject(ns.font)
    sub:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -8); sub:SetPoint("RIGHT", -24, 0)
    sub:SetJustifyH("LEFT"); sub:SetWordWrap(true)
    sub:SetText(ns.Gray("Where every reagent comes from, and the best way to farm it."))
    local by = f:CreateFontString(nil, "OVERLAY"); by:SetFontObject(ns.font)
    by:SetPoint("TOPLEFT", sub, "BOTTOMLEFT", 0, -8)
    by:SetText(ns.Gray("By ") .. ns.Accent("Teacin") .. ns.Gray("   Version " .. (C_AddOns and C_AddOns.GetAddOnMetadata and C_AddOns.GetAddOnMetadata("Supplyline", "Version") or "")))

    local line = ns.AccentLine(f); line:SetPoint("TOPLEFT", 18, -268); line:SetPoint("TOPRIGHT", -18, -268)

    -- 2x3 feature grid of compact mini-cards
    local cardW, cardH, gap = 256, 52, 10
    -- each card is as tall as its text; both cards in a row share the taller height
    local cards = {}
    for i, ft in ipairs(FEATURES) do
        local mc = CreateFrame("Frame", nil, f, "BackdropTemplate")
        mc:SetWidth(cardW)
        ns.SkinFrame(mc, T.panel, T.border)
        local bar = mc:CreateTexture(nil, "ARTWORK")
        bar:SetColorTexture(T.accent[1], T.accent[2], T.accent[3], 0.85)
        bar:SetWidth(2); bar:SetPoint("TOPLEFT", 1, -1); bar:SetPoint("BOTTOMLEFT", 1, 1)
        local h = mc:CreateFontString(nil, "OVERLAY"); h:SetFontObject(ns.font)
        h:SetPoint("TOPLEFT", 10, -7); h:SetText(ns.Accent(ft[1]))
        local d = mc:CreateFontString(nil, "OVERLAY"); d:SetFontObject(ns.fontMicro or ns.font)
        d:SetPoint("TOPLEFT", h, "BOTTOMLEFT", 0, -3); d:SetWidth(cardW - 18)
        d:SetJustifyH("LEFT"); d:SetWordWrap(true)
        d:SetText(ns.Gray(ft[2]))
        cards[i] = { mc, 7 + (h:GetStringHeight() or 14) + 3 + (d:GetStringHeight() or 30) + 9 }
    end
    local y = 278
    for i = 1, #cards, 2 do
        local rowH = math.max(cardH, cards[i][2], cards[i + 1] and cards[i + 1][2] or 0)
        for j = 0, 1 do
            local c = cards[i + j]
            if c then
                c[1]:SetHeight(rowH)
                c[1]:SetPoint("TOPLEFT", 19 + j * (cardW + gap), -y)
            end
        end
        y = y + rowH + 8
    end
    f:SetHeight(y + 64)        -- room for the buttons under the cards

    local tour = ns.FlatButton(f, "Take the tour", 140, 26, function() f:Hide(); ns.StartTour() end, true)
    tour:SetPoint("BOTTOMLEFT", 20, 18)
    local open = ns.FlatButton(f, "Open Supplyline", 140, 26, function() f:Hide(); ns.ToggleBrowser(true) end)
    open:SetPoint("LEFT", tour, "RIGHT", 8, 0)
    local later = ns.FlatButton(f, "Close", 90, 26, function() f:Hide() end)
    later:SetPoint("LEFT", open, "RIGHT", 8, 0)
    local hint = f:CreateFontString(nil, "OVERLAY"); hint:SetFontObject(ns.font)
    hint:SetPoint("BOTTOMRIGHT", -20, 24)
    hint:SetText(ns.Gray("/sl welcome  -  /sl tour"))
    f:Hide()
    return f
end

function ns.ShowWelcome()
    welcome = welcome or buildWelcome()
    welcome:Show()
    ns.AnimateOpen(welcome)
    ns.PlayUISound("open")
    SupplylineDB.welcomeSeen = true
end

----------------------------------------------------------------------------------------------------
-- tour
----------------------------------------------------------------------------------------------------
local tour = { i = 0 }
local card, glow, proxy

local function browser() return _G.SupplylineBrowser end

-- a frame that covers several others (e.g. a row of buttons)
local function span(first, last, pad)
    proxy = proxy or CreateFrame("Frame", nil, UIParent)
    proxy:ClearAllPoints()
    pad = pad or 0
    proxy:SetPoint("TOPLEFT", first, "TOPLEFT", -pad, pad)
    proxy:SetPoint("BOTTOMRIGHT", last, "BOTTOMRIGHT", pad, -pad)
    return proxy
end

local function openBrowser(mode)
    ns.ToggleBrowser(true)
    if mode and ns.SetMode then ns.SetMode(mode) end
    return browser()
end

local hudWasShown, trackerWasShown

local STEPS = {
    {
        title = "Home",
        text = "Supplyline opens here: what's worth farming where you stand, your active route and gold per hour, your shopping list, your professions and your crafting plan - all on one page.\nOpen the window any time with /sl or the button on your minimap (right-click it for the shopping list, Shift-click for the route window).",
        prepare = function() openBrowser("home") end,
        target = function() return browser().page end, side = "INSIDE",
    },
    {
        title = "The tabs",
        text = "Home: this page.  Reagents: what professions use.  Recipes: every pattern and how to learn it.  Zones: what each zone has.  Shopping list: what you're collecting.  Crafting planner: everything a set of crafts needs.",
        prepare = function() openBrowser("home") end,
        target = function() local b = browser(); return span(b.modeButtons.home, b.modeButtons.planner, 4) end, side = "BOTTOM",
    },
    {
        title = "Professions first",
        text = "Reagents and Recipes start with the professions - yours at the top with your skill. Click one to see only what it uses (recipes in skill order); the top row takes you back. Searching looks through everything.",
        prepare = function() ns.BrowserState.prof = nil; openBrowser("reagents") end,
        target = function() return browser().listBox end, side = "RIGHT",
    },
    {
        title = "Only what I can use",
        text = "Ticked, every list hides what you can't use yet: the other faction's vendors, mobs far above your level or friendly to you, nodes and recipes above your skill, and reputation you don't have. Each section says how many it hid - one click shows them.",
        target = function() local b = browser(); return span(b.usable, b.usable, 4) end, side = "BOTTOM",
    },
    {
        title = "The answer first",
        text = "Open anything and the top card tells you the best way for you to get it - buy it, gather it, make it or which mob to kill - with the button to do it. Under it: what buying costs against how long farming takes.\nAll the sources follow, best first; click one to see it on the map.",
        prepare = function() openBrowser("reagents"); ns.ShowItem(2770) end,
        target = function() return browser().right end, side = "INSIDE",
    },
    {
        title = "The zone map",
        text = "One map for every zone where it can be found - scroll down to see them all. A source you click in the details is highlighted and its zones come first. Hover a dot for its name and drop chance, click it for a waypoint.\nTick Farm here on a zone to start a farming route there (nodes for ore and herbs, mob spawns for drops). Hide map gives you a narrower window.",
        target = function() return browser().mapFrame end, side = "INSIDE",
    },
    {
        title = "Farming routes",
        text = "For ore, herbs and fishing, the best zones are ranked at the top: by least travel, gold per hour or skill-ups (click the ranking line to switch). Each zone shows its node count, lap time, gold per hour and a warning if the mobs are above your level.\nClick a zone to start its route. You can also Ctrl+Alt-click an ore or herb in your bags.",
        prepare = function() openBrowser("reagents"); ns.ShowItem(2770) end,
        target = function() return browser().right end, side = "INSIDE",
    },
    {
        title = "The route window",
        text = "While you farm: the loop, the nodes, you, and the next node in white, with an arrow and distance. Nodes you've just gathered fade for an estimated respawn time (WoW doesn't publish one, and a node may come back somewhere else in the zone). Below that: session time, items, gold and gold per hour, and your shopping-list goals.\nThe gear holds every option - both professions on one loop, respawn time, price source, view, opacity and size.",
        prepare = function()
            hudWasShown = _G.SupplylineRouteHUD and _G.SupplylineRouteHUD:IsShown()
            ns.Route.ShowHUD(true, true)
        end,
        leave = function() if not hudWasShown and not ns.Route.active then ns.Route.ShowHUD(false) end end,
        target = function() return _G.SupplylineRouteHUD end, side = "LEFT",
    },
    {
        title = "Your minimap",
        text = "With a route running, the loop is drawn on your minimap with the nodes as dots and a white line from you to the next node. When the next node is out of range, its dot waits on the minimap edge to point the way. The world map shows the loop too.",
        target = function() return Minimap end, side = "LEFT",
    },
    {
        title = "Shopping list",
        text = "Track reagents with an amount you need. This small list shows what you have and what's left; tooltips show it too, and a route tells you when a goal is reached.",
        prepare = function()
            trackerWasShown = _G.SupplylineTracker and _G.SupplylineTracker:IsShown()
            ns.ToggleTracker(true)
        end,
        leave = function() if not trackerWasShown then ns.ToggleTracker(false) end end,
        target = function() return _G.SupplylineTracker end, side = "LEFT",
    },
    {
        title = "Crafting planner",
        text = "Press Plan on any recipe. The planner adds up every reagent for everything you've planned, works out the bars, bolts and other parts you can make yourself, checks your bags and bank, prices what's missing, and puts it on your shopping list in one click.",
        prepare = function() openBrowser("planner") end,
        target = function() return browser().page end, side = "INSIDE",
    },
    {
        title = "Tooltips, prices and commands",
        text = "Hover any reagent or recipe for its best source and its price. At the auction house, Scan reagent prices fills in prices if you don't use a pricing addon.\n\n/sl  open the window\n/sl route  show the route window\n/sl list  shopping list\n/sl welcome  /sl tour\n\nThat's it - happy farming.",
        target = function() return nil end, side = "CENTER",
    },
}

local function buildGlow()
    glow = CreateFrame("Frame", nil, UIParent)
    glow:SetFrameStrata("FULLSCREEN_DIALOG")
    glow:EnableMouse(false)
    local A = T.accent
    glow.edges = {}
    local function edges(off, thick, alpha)
        for _, e in ipairs({ { "TOPLEFT", "TOPRIGHT", true, 1 }, { "BOTTOMLEFT", "BOTTOMRIGHT", true, -1 }, { "TOPLEFT", "BOTTOMLEFT", false, 1 }, { "TOPRIGHT", "BOTTOMRIGHT", false, -1 } }) do
            local t = glow:CreateTexture(nil, "OVERLAY")
            t:SetColorTexture(A[1], A[2], A[3], alpha)
            if e[3] then
                t:SetPoint(e[1], -off, e[4] * off); t:SetPoint(e[2], off, e[4] * off); t:SetHeight(thick)
            else
                t:SetPoint(e[1], -e[4] * off, off); t:SetPoint(e[2], -e[4] * off, -off); t:SetWidth(thick)
            end
            glow.edges[#glow.edges + 1] = { t, alpha }
        end
    end
    edges(0, 2, 1)
    edges(4, 2, 0.35)
    local tt = 0
    glow:SetScript("OnUpdate", function(_, el)
        tt = tt + el
        local k = 0.65 + 0.35 * math.sin(tt * 4)
        for _, e in ipairs(glow.edges) do e[1]:SetAlpha(e[2] * k) end
    end)
end

local function buildCard()
    card = CreateFrame("Frame", "SupplylineTourCard", UIParent, "BackdropTemplate")
    if ns.WindowScale then card:SetScale(ns.WindowScale()) end
    card:SetSize(320, 160)
    card:SetFrameStrata("FULLSCREEN_DIALOG")
    card:SetFrameLevel(50)
    card:EnableMouse(true)
    card:SetClampedToScreen(true)
    ns.SkinFrame(card, { 0.02, 0.02, 0.025, 0.97 }, T.accent)
    ns.AddShadow(card, 12)
    tinsert(UISpecialFrames, "SupplylineTourCard")
    card:SetScript("OnHide", function() if tour.running then ns.EndTour() end end)

    local icon = card:CreateTexture(nil, "ARTWORK"); icon:SetTexture(ns.ICON); icon:SetSize(18, 18); icon:SetPoint("TOPLEFT", 10, -10)
    card.title = card:CreateFontString(nil, "OVERLAY"); card.title:SetFontObject(ns.fontBig)
    card.title:SetPoint("LEFT", icon, "RIGHT", 8, 0); card.title:SetPoint("RIGHT", -60, 0); card.title:SetJustifyH("LEFT")
    card.count = card:CreateFontString(nil, "OVERLAY"); card.count:SetFontObject(ns.font)
    card.count:SetPoint("TOPRIGHT", -30, -13)
    local close = ns.CloseButton(card, function() ns.EndTour() end); close:SetPoint("TOPRIGHT", -6, -7)
    local line = ns.AccentLine(card); line:SetPoint("TOPLEFT", 10, -34); line:SetPoint("TOPRIGHT", -10, -34)
    card.text = card:CreateFontString(nil, "OVERLAY"); card.text:SetFontObject(ns.font)
    card.text:SetPoint("TOPLEFT", 12, -44); card.text:SetPoint("RIGHT", -12, 0)
    card.text:SetJustifyH("LEFT"); card.text:SetJustifyV("TOP"); card.text:SetWordWrap(true); card.text:SetSpacing(2)

    card.back = ns.FlatButton(card, "Back", 70, 22, function() ns.TourStep(tour.i - 1) end)
    card.back:SetPoint("BOTTOMLEFT", 10, 10)
    card.next = ns.FlatButton(card, "Next", 90, 22, function()
        if tour.i >= #STEPS then ns.EndTour() else ns.TourStep(tour.i + 1) end
    end, true)
    card.next:SetPoint("BOTTOMRIGHT", -10, 10)
    card.skip = ns.FlatButton(card, "End tour", 80, 22, function() ns.EndTour() end)
    card.skip:SetPoint("RIGHT", card.next, "LEFT", -6, 0)
end

local function place(target, side)
    card:ClearAllPoints()
    glow:ClearAllPoints()
    if not target or not target:IsVisible() then
        glow:Hide()
        card:SetPoint("CENTER", UIParent, "CENTER", 0, 60)
        return
    end
    glow:SetPoint("TOPLEFT", target, "TOPLEFT", -3, 3)
    glow:SetPoint("BOTTOMRIGHT", target, "BOTTOMRIGHT", 3, -3)
    glow:Show()
    if side == "BOTTOM" then card:SetPoint("TOPLEFT", target, "BOTTOMLEFT", 0, -14)
    elseif side == "RIGHT" then card:SetPoint("TOPLEFT", target, "TOPRIGHT", 14, 0)
    elseif side == "LEFT" then card:SetPoint("TOPRIGHT", target, "TOPLEFT", -14, 0)
    elseif side == "TOP" then card:SetPoint("BOTTOMLEFT", target, "TOPLEFT", 0, 14)
    else card:SetPoint("BOTTOM", target, "BOTTOM", 0, 14) end   -- INSIDE: lower middle of the target
end

function ns.TourStep(i)
    if i < 1 or i > #STEPS then return end
    local old = STEPS[tour.i]
    if old and old.leave and tour.i ~= i then pcall(old.leave) end
    tour.i = i
    local s = STEPS[i]
    if s.prepare then pcall(s.prepare) end
    card.title:SetText(s.title)
    card.count:SetText(ns.Gray(i .. " / " .. #STEPS))
    card.text:SetText(s.text)
    card:SetHeight(44 + card.text:GetStringHeight() + 44)
    card.back:SetEnabled(i > 1)
    card.next:SetText(i == #STEPS and "Finish" or "Next")
    card.skip:SetShown(i < #STEPS)
    local ok, target = pcall(s.target)
    place(ok and target or nil, s.side)
    card:Show()
    ns.AnimateOpen(card)
    ns.PlayUISound("tab")
end

function ns.StartTour()
    if not card then buildCard(); buildGlow() end
    if welcome then welcome:Hide() end
    tour.running = true
    tour.i = 0
    ns.TourStep(1)
end

function ns.EndTour()
    if not tour.running then return end
    tour.running = false
    local s = STEPS[tour.i]
    if s and s.leave then pcall(s.leave) end
    tour.i = 0
    if glow then glow:Hide() end
    if card and card:IsShown() then card:Hide() end
    SupplylineDB.tourDone = true
    -- finish on the Home page, whichever step the tour ended on
    if ns.GoHome then ns.GoHome() end
end

-- first login: show the welcome window once
ns.On("LOGIN", function()
    if not SupplylineDB.welcomeSeen then
        C_Timer.After(3, function() if not InCombatLockdown() then ns.ShowWelcome() end end)
    end
end)

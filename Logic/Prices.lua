-- Supplyline - item prices for gold per hour.
-- Reads any auction pricing addon that is loaded: TradeSkillMaster, Auctionator, Auctioneer, Naowh Forever's
-- auction prices, plus Supplyline's own auction house scans. Vendor price is the last fallback.
local _, ns = ...

local Prices = {}
ns.Prices = Prices

local function pdb() return SupplylineDB.price end
local function okNum(v)
    if type(v) ~= "number" then return nil end
    if issecretvalue and issecretvalue(v) then return nil end
    return v > 0 and v or nil
end
local function link(id)
    local l = C_Item and C_Item.GetItemInfo and select(2, C_Item.GetItemInfo(id))
    return l or ("item:" .. id)
end

-- each source: name, available(), price(id)
local SOURCES = {
    { key = "tsm", name = "TSM",
      ok = function() return TSM_API and TSM_API.GetCustomPriceValue end,
      get = function(id)
          -- your chosen TSM price first, then the others (the TSM app refreshes these each time it syncs)
          local first = pdb().tsm or "DBMinBuyout"
          for _, str in ipairs({ first, "DBMinBuyout", "DBMarket", "DBRegionMarketAvg" }) do
              local ok, v = pcall(TSM_API.GetCustomPriceValue, str, "i:" .. id)
              v = ok and okNum(v)
              if v then return v end
          end
          return nil
      end },
    { key = "auctionator", name = "Auctionator",
      ok = function() return Auctionator and Auctionator.API and Auctionator.API.v1 and Auctionator.API.v1.GetAuctionPriceByItemID end,
      get = function(id)
          local ok, v = pcall(Auctionator.API.v1.GetAuctionPriceByItemID, "Supplyline", id)
          return ok and okNum(v)
      end },
    { key = "auctioneer", name = "Auctioneer",
      ok = function() return AucAdvanced and AucAdvanced.API and AucAdvanced.API.GetMarketValue end,
      get = function(id)
          local ok, v = pcall(AucAdvanced.API.GetMarketValue, link(id))
          return ok and okNum(v)
      end },
    { key = "naowh", name = "Naowh",
      ok = function() return NaowhForever and type(NaowhForever.AuctionPrice) == "function" end,
      get = function(id)
          local ok, v = pcall(NaowhForever.AuctionPrice, id)
          return ok and okNum(v)
      end },
    { key = "scan", name = "your scan",
      ok = function() return true end,
      get = function(id)
          local e = SupplylineDB.prices[id]
          return e and okNum(e[1])
      end },
}
Prices.SOURCES = SOURCES

-- copper value of one item, and where it came from
local FRESH = 30 * 60      -- your own scan beats saved addon data for half an hour after you see the auction house

function Prices.Get(id)
    if not id then return nil end
    local want = pdb().source or "auto"
    -- what you just saw at the auction house is the most current price there is
    if want == "auto" then
        local e = SupplylineDB.prices[id]
        if e and okNum(e[1]) and time and (time() - (e[2] or 0)) < FRESH then return e[1], "your scan" end
    end
    for _, s in ipairs(SOURCES) do
        if (want == "auto" or want == s.key) and s.ok() then
            local v = s.get(id)
            if v then return v, s.name end
        end
    end
    if want ~= "auto" then
        -- the chosen addon has no price for it: try the rest before vendor
        for _, s in ipairs(SOURCES) do
            if s.key ~= want and s.ok() then
                local v = s.get(id)
                if v then return v, s.name end
            end
        end
    end
    -- last resort for valuing loot: what a vendor pays you for it (never used as a cost to buy)
    local sell = Prices.VendorSell(id)
    if sell then return sell, "vendor sell" end
    return nil
end

-- a careful price for estimates: the lowest auction value any source gives. One silly listing (a
-- single item posted at 500g) can make the cheapest-buyout price huge; market averages don't
function Prices.Estimate(id)
    local best
    local function take(v) v = okNum(v); if v and (not best or v < best) then best = v end end
    local m = Prices.Market(id); take(m)
    if TSM_API and TSM_API.GetCustomPriceValue then
        for _, str in ipairs({ "DBMarket", "DBRegionMarketAvg", "DBRegionSaleAvg" }) do
            local ok, v = pcall(TSM_API.GetCustomPriceValue, str, "i:" .. id)
            if ok then take(v) end
        end
    end
    local e = SupplylineDB.prices[id]; if e then take(e[1]) end
    return best
end

-- Three kinds of price, kept apart:
--   Market(id)     what it sells for on the auction house (your scan, TSM, Auctionator ...)
--   VendorBuy(id)  what a vendor charges you, for items a vendor sells
--   VendorSell(id) what a vendor pays you
-- BuyPrice(id) is the cost of buying one: the market price, else the vendor's price, else nil.
function Prices.Market(id)
    local v, from = Prices.Get(id)
    if v and from ~= "vendor sell" then return v, from end
    return nil
end
function Prices.VendorBuy(id)
    local it = id and ns.Data.items[id]
    local src = id and ns.Data.src and ns.Data.src[id]
    if it and okNum(it[6]) and src and src.vend then return it[6] end
    return nil
end
function Prices.VendorSell(id)
    if not (id and C_Item and C_Item.GetItemInfo) then return nil end
    local sell = select(11, C_Item.GetItemInfo(id))
    return okNum(sell) or nil
end
function Prices.BuyPrice(id)
    local m, from = Prices.Market(id)
    local vb = Prices.VendorBuy(id)
    if vb and (not m or vb < m) then return vb, "vendor" end
    if m then return m, from end
    return nil
end

-- copper as coins: 12g 34s, 56s 7c
function Prices.Money(copper, plainText)
    if not copper then return "?" end
    copper = math.floor(copper + 0.5)
    local g, s, c = math.floor(copper / 10000), math.floor(copper / 100) % 100, copper % 100
    local G = plainText and "g" or "|TInterface\\MoneyFrame\\UI-GoldIcon:0:0:2:0|t"
    local S = plainText and "s" or "|TInterface\\MoneyFrame\\UI-SilverIcon:0:0:2:0|t"
    local C = plainText and "c" or "|TInterface\\MoneyFrame\\UI-CopperIcon:0:0:2:0|t"
    if g >= 100 then return string.format("%d%s", g, G) end
    if g > 0 then return s > 0 and string.format("%d%s %d%s", g, G, s, S) or string.format("%d%s", g, G) end
    if s > 0 then return c > 0 and s < 10 and string.format("%d%s %d%s", s, S, c, C) or string.format("%d%s", s, S) end
    return string.format("%d%s", c, C)
end
ns.Money = Prices.Money

-- how old the price you'd get for an item is, as text ("2 min ago"); nil when it isn't one of your scans
-- how long ago any price was last recorded ("12m ago"), for the price pill
function Prices.LatestAgeText()
    local best
    for _, e in pairs(SupplylineDB.prices or {}) do
        if type(e) == "table" and e[2] and (not best or e[2] > best) then best = e[2] end
    end
    if best and time then
        local a = time() - best
        if a < 60 then return "just now" end
        if a < 3600 then return math.floor(a / 60) .. "m ago" end
        if a < 86400 then return math.floor(a / 3600) .. "h ago" end
        return math.floor(a / 86400) .. "d ago"
    end
    return nil
end

-- how many your last auction house scan found for sale (nil when unknown)
function Prices.Available(id)
    local e = SupplylineDB.prices[id]
    return e and e[3] or nil
end

function Prices.AgeText(id)
    local e = SupplylineDB.prices[id]
    if not (e and e[2] and time) then return nil end
    local a = time() - e[2]
    if a < 60 then return "just now" end
    if a < 3600 then return math.floor(a / 60) .. " min ago" end
    if a < 86400 then return math.floor(a / 3600) .. " h ago" end
    return math.floor(a / 86400) .. " days ago"
end

local pending = false
local function changed()
    if pending then return end
    pending = true
    C_Timer.After(1, function() pending = false; ns.Fire("PRICES_CHANGED") end)
end
Prices.Changed = changed

function Prices.SourceLabel()
    local want = pdb().source or "auto"
    if want ~= "auto" then
        for _, s in ipairs(SOURCES) do if s.key == want then return s.name end end
    end
    for _, s in ipairs(SOURCES) do if s.key ~= "scan" and s.ok() then return s.name end end
    return "your scan"
end

----------------------------------------------------------------------------------------------------
-- own auction house scans: prices for every gathered reagent and your shopping list
----------------------------------------------------------------------------------------------------
local queue, scanning, current = {}, false, nil
local scan = { total = 0, found = {}, quick = false }   -- the scan in progress, for the chat messages
local function record(id, unit, available)
    unit = okNum(unit)
    if not (id and unit) then return end
    if scanning then scan.found[id] = true end
    local t = time and time() or 0
    local e = SupplylineDB.prices[id]
    if e and e[2] == t then unit = math.min(unit, e[1]) end
    SupplylineDB.prices[id] = { unit, t, okNum(available) }
    changed()
end

local function scanList()
    local ids, seen = {}, {}
    local function add(id) if id and not seen[id] then seen[id] = true; ids[#ids + 1] = id end end
    for id in pairs(SupplylineDB.list or {}) do add(id) end
    for id, src in pairs(ns.Data.src) do if src.nodes then add(id) end end
    if ns.Route and ns.Route.active then for id in pairs(ns.Route.active.loot or {}) do add(id) end end
    return ids
end

-- the few items that matter right now: your route, your shopping list, what you've farmed and gathered lately
local function quickList()
    local ids, seen = {}, {}
    local function add(id) if id and not seen[id] then seen[id] = true; ids[#ids + 1] = id end end
    for id in pairs(SupplylineDB.list or {}) do add(id) end
    local R = ns.Route
    if R and R.active then for id in pairs(R.active.loot or {}) do add(id) end end
    if R and R.session then for id in pairs(R.session.gained or {}) do add(id) end end
    for key in pairs(SupplylineDB.routeHistory or {}) do add(tonumber(key:match("^(%d+)"))) end
    return ids
end

local ev = CreateFrame("Frame")
local function modern() return C_AuctionHouse and C_AuctionHouse.SendSearchQuery and C_AuctionHouse.MakeItemKey end
local function legacy() return QueryAuctionItems and GetAuctionItemInfo and CanSendAuctionQuery end

local function foundCount() local n = 0; for _ in pairs(scan.found) do n = n + 1 end; return n end
local function setButton()
    if not Prices.button then return end
    if scanning and not scan.quick then
        Prices.button:SetText(string.format("Scanning %d / %d", scan.total - #queue, scan.total))
    else
        Prices.button:SetText("Scan reagent prices")
    end
end

-- every scan has its own id; anything scheduled for later checks the id and that the auction house
-- is still open, so an old or stopped scan can never send a search
local ahOpen, scanSeq = false, 0
local nextQuery
local function later(delay, fn)
    local id = scan.id
    C_Timer.After(delay, function()
        if scanning and ahOpen and scan.id == id then (fn or nextQuery)() end
    end)
end

nextQuery = function()
    if not scanning then return end
    if not ahOpen then scanning = false; setButton(); return end
    current = table.remove(queue, 1)
    if not current then
        scanning = false
        local n = foundCount()
        if scan.quick then
            if n > 0 then ns.Print(string.format("Updated %d price%s from the auction house.", n, n == 1 and "" or "s")) end
        else
            if n > 0 then
                ns.Print(ns.Green("Price scan finished.") .. string.format(" Found prices for %d of %d reagents. Gold per hour is up to date.", n, scan.total))
            else
                ns.Print("Price scan finished. None of the " .. scan.total .. " reagents are listed on the auction house right now.")
            end
        end
        setButton()
        ns.Fire("PRICES_CHANGED")
        return
    end
    setButton()
    -- progress in chat at the halfway mark of a full scan
    if not scan.quick and scan.total >= 20 and not scan.half and #queue <= scan.total / 2 then
        scan.half = true
        ns.Print(string.format("Price scan halfway: %d of %d reagents checked...", scan.total - #queue, scan.total))
    end
    -- the modern auction house drops searches sent too fast: wait until it is ready
    if modern() and C_AuctionHouse.IsThrottledMessageSystemReady and not C_AuctionHouse.IsThrottledMessageSystemReady() then
        table.insert(queue, 1, current); current = nil
        later(0.3)
        return
    end
    if modern() then
        local ok = pcall(C_AuctionHouse.SendSearchQuery, C_AuctionHouse.MakeItemKey(current), {}, false)
        if not ok then later(0.5) end
    elseif legacy() then
        local name = C_Item.GetItemInfo(current)
        if not name then later(0.05); return end
        local send
        send = function()
            if CanSendAuctionQuery() then QueryAuctionItems(name, nil, nil, 0, false, nil, false, true)
            else later(0.3, send) end
        end
        send()
    end
    -- never hang on an item with no results
    local mine = current
    later(4, function() if current == mine then nextQuery() end end)
end

-- quick = the small automatic refresh when the auction house opens; otherwise the full scan from the button
function Prices.StartScan(quick)
    quick = quick == true
    if scanning then
        if scan.quick and not quick then
            scanning = false            -- the button wins over the automatic refresh: switch to the full scan
        else
            scanning = false
            ns.Print(string.format("Price scan stopped (%d of %d checked).", scan.total - #queue, scan.total))
            setButton()
            return
        end
    end
    queue = quick and quickList() or scanList()
    if #queue == 0 then
        if not quick then ns.Print("Nothing to scan yet.") end
        return
    end
    if C_Item and C_Item.RequestLoadItemDataByID then for _, id in ipairs(queue) do C_Item.RequestLoadItemDataByID(id) end end
    if not ahOpen then
        if not quick then ns.Print("Open the auction house first, then press Scan reagent prices.") end
        return
    end
    scanSeq = scanSeq + 1
    scan = { id = scanSeq, total = #queue, found = {}, quick = quick }
    scanning = true
    if not quick then
        ns.Print(string.format("Scanning the auction house for %d reagent prices... keep the auction house open. Click the button again to stop.", #queue))
    end
    Prices.quiet = quick
    nextQuery()
end
function Prices.IsScanning() return scanning, scan end

ev:RegisterEvent("AUCTION_HOUSE_SHOW")
ev:RegisterEvent("AUCTION_HOUSE_CLOSED")
pcall(ev.RegisterEvent, ev, "COMMODITY_SEARCH_RESULTS_UPDATED")
pcall(ev.RegisterEvent, ev, "ITEM_SEARCH_RESULTS_UPDATED")
pcall(ev.RegisterEvent, ev, "AUCTION_ITEM_LIST_UPDATE")
ev:SetScript("OnEvent", function(_, event, arg)
    if event == "AUCTION_HOUSE_SHOW" then
        ahOpen = true
        local parent = AuctionHouseFrame or AuctionFrame
        if parent and not Prices.button and (modern() or legacy()) then
            local b = ns.FlatButton(parent, nil, 150, 22, nil, true)
            b:SetSize(150, 22); b:SetText("Scan reagent prices")
            b:SetPoint("TOPRIGHT", parent, "TOPRIGHT", -60, -2)
            b:SetScript("OnClick", function() Prices.StartScan(false) end)   -- (OnClick's own arguments would read as "quick")
            b:SetScript("OnEnter", function(self)
                GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
                GameTooltip:AddLine("Supplyline")
                GameTooltip:AddLine("Looks up the lowest price of every gathered reagent and your shopping list, for gold per hour. Click again to stop.", 1, 1, 1, true)
                GameTooltip:Show()
            end)
            b:SetScript("OnLeave", function() GameTooltip:Hide() end)
            Prices.button = b
        end
        -- refresh the prices that matter right now as soon as the auction house opens
        if pdb().autoScan ~= false and not scanning and (modern() or legacy()) then
            C_Timer.After(1.5, function() if ahOpen and not scanning then Prices.StartScan(true) end end)
        end
    elseif event == "AUCTION_HOUSE_CLOSED" then
        ahOpen = false
        if scanning and not scan.quick then
            ns.Print(ns.Red("Price scan stopped: the auction house closed.") .. string.format(" %d of %d checked; open it again and press Scan reagent prices to finish.", scan.total - #queue, scan.total))
        end
        scanning = false
        setButton()
    elseif event == "COMMODITY_SEARCH_RESULTS_UPDATED" then
        local ok, info = pcall(C_AuctionHouse.GetCommoditySearchResultInfo, arg, 1)
        -- how many are up for sale: the quantity of every listing
        local avail
        if C_AuctionHouse.GetCommoditySearchResultsQuantity then
            local okN, rows = pcall(C_AuctionHouse.GetCommoditySearchResultsQuantity, arg)
            if okN and rows and rows > 0 then
                avail = 0
                for i = 1, math.min(rows, 500) do
                    local okR, r = pcall(C_AuctionHouse.GetCommoditySearchResultInfo, arg, i)
                    if okR and r and r.quantity then avail = avail + r.quantity end
                end
            end
        end
        if ok and info then record(arg, info.unitPrice, avail) end
        if scanning and arg == current then nextQuery() end
    elseif event == "ITEM_SEARCH_RESULTS_UPDATED" then
        local id = type(arg) == "table" and arg.itemID
        local ok, info = pcall(C_AuctionHouse.GetItemSearchResultInfo, arg, 1)
        if id and ok and info then record(id, info.buyoutAmount and (info.buyoutAmount / math.max(1, info.quantity or 1))) end
        if scanning and id == current then nextQuery() end
    elseif event == "AUCTION_ITEM_LIST_UPDATE" then
        local n = GetNumAuctionItems and GetNumAuctionItems("list") or 0
        local best = {}
        for i = 1, n do
            local _, _, count, _, _, _, _, _, _, buyout, _, _, _, _, _, _, itemID = GetAuctionItemInfo("list", i)
            if itemID and buyout and buyout > 0 and count and count > 0 then
                local u = buyout / count
                if not best[itemID] or u < best[itemID] then best[itemID] = u end
            end
        end
        for id, u in pairs(best) do record(id, math.floor(u)) end
        if scanning and current and (best[current] or n == 0) then later(0.2) end
    end
end)

-- other pricing addons update in the background (Auctionator scans, TSM's app sync on reload): re-read regularly
C_Timer.NewTicker(120, function() ns.Fire("PRICES_CHANGED") end)

----------------------------------------------------------------------------------------------------
-- Crafting arbitrage ("Top Craft -> Sell"): for recipes this character knows, what the crafted item
-- sells for on the auction house (less the 5% cut) minus what its reagents cost to buy.
--   craftCost = sum of reagent prices (auction house, or a vendor's price when cheaper)
--   netSale   = the item's auction price x 0.95 x items made per craft
-- Recipes with a missing price or no profit are left out. Worked out when asked, then kept until
-- prices or your known recipes change.
----------------------------------------------------------------------------------------------------
local craftCache
function Prices.TopCrafts(limit)
    if not craftCache then
        craftCache = {}
        local R = ns.Data.recipes or {}
        for sid, r in pairs(R) do
            local out, reag = r[4], r[5]
            if out and reag and ns.KnowsRecipe and ns.KnowsRecipe(sid) == true then
                local sale = Prices.Market(out)
                if sale then
                    local cost, ok = 0, true
                    for i = 1, #reag, 2 do
                        local p = Prices.BuyPrice(reag[i])
                        if not p then ok = false; break end
                        cost = cost + p * (reag[i + 1] or 1)
                    end
                    local made = (ns.RecipeYield and ns.RecipeYield(sid)) or 1
                    local net = sale * 0.95 * made
                    local profit = ok and (net - cost) or 0
                    if ok and profit >= 1 then
                        craftCache[#craftCache + 1] = { spell = sid, item = out, profit = profit, cost = cost, net = net, made = made }
                    end
                end
            end
        end
        table.sort(craftCache, function(a, b) return a.profit > b.profit end)
    end
    local outList = {}
    for i = 1, math.min(limit or 3, #craftCache) do outList[i] = craftCache[i] end
    return outList, #craftCache
end
local function dropCrafts() craftCache = nil end
ns.On("PRICES_CHANGED", dropCrafts)
ns.On("KNOWN_CHANGED", dropCrafts)

-- offline test harness hook (no effect in game)
Prices._test = { setOpen = function(v) ahOpen = v end }

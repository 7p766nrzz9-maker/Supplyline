-- Supplyline - core: namespace, saved variables, fonts, helpers, slash commands.
-- Author: Teacin
local ADDON, ns = ...
ns.Data = ns.Data or {}
ns.name = "Supplyline"
ns.ICON = "Interface\\AddOns\\Supplyline\\Media\\Brand\\Icon"
ns.MICRO_ICON = "Interface\\AddOns\\Supplyline\\Media\\Brand\\MinimapIcon"
_G.Supplyline = ns

local DEFAULTS = {
    list = {},            -- [itemID] = quantity needed
    learned = {},         -- [itemID] = { npc = {[id]=n}, obj = {[id]=n}, fish = {[uiMap]=n}, pos = {[uiMap] = "xxxyyy..."} }
    pins = { enabled = true, nodes = true, mobs = true, skin = true, vend = true, fish = true, list = true, focus = true, size = 36, colorblind = false },
    tracker = { shown = true, point = nil, locked = false },
    browser = { point = nil },
    fontPath = nil,       -- custom font path; nil = Teacin via LibSharedMedia, else the game font
    fontSize = 12,
    learn = true,
    external = true,      -- show GatherMate2 / ForeverGather saved spots
    route = { hud = false, minimap = true, minimapLines = true, guideLine = true, worldmap = true, autoWaypoint = true, art = true, zoom = "route",
              alpha = 0.85, scale = 1, locked = false, includeAbove = false, skipIsolated = true, point = nil, active = nil,
              combine = true, skipRecent = true, respawn = 300, history = true, prune = true, autoTrack = true,
              stopAtGoal = false, rank = "travel", w = 280, mapH = 181, glass = false, dock = false, combatFade = true },
    minimapButton = { angle = 200, hide = false },
    price = { source = "auto", tsm = "DBMinBuyout", autoScan = true },   -- gold per hour price source
    prices = {},          -- [itemID] = { copper, time } from your own auction house scans
    nodeStats = {},       -- [uiMap][xxxyyy] = { times a node was there, times it wasn't }
    routeHistory = {},    -- ["item:map"] = { secs, value, nodes } of your farming sessions
    recentJump = {},      -- last 5 items or zones looked up / routed
    runHistory = {},      -- your last 50 finished farming runs, newest first (Personal Run History)
    zoneTraffic = {},     -- [uiMap][hour] = { nodes found, nodes empty } over the last 48 hours (Contested Zone Memory)
}

local function copyDefaults(dst, src)
    for k, v in pairs(src) do
        if type(v) == "table" then
            if type(dst[k]) ~= "table" then dst[k] = {} end
            copyDefaults(dst[k], v)
        elseif dst[k] == nil then
            dst[k] = v
        end
    end
end

----------------------------------------------------------------------------------------------------
-- Small helpers
----------------------------------------------------------------------------------------------------
ns.PROF = {
    AL = { name = "Alchemy",        color = "ff66ccff", icon = "Interface\\Icons\\Trade_Alchemy" },
    BS = { name = "Blacksmithing",  color = "ffc0c0c0", icon = "Interface\\Icons\\Trade_BlackSmithing" },
    CO = { name = "Cooking",        color = "ffffb366", icon = "Interface\\Icons\\INV_Misc_Food_15" },
    EN = { name = "Enchanting",     color = "ffcc88ff", icon = "Interface\\Icons\\Trade_Engraving" },
    EG = { name = "Engineering",    color = "ffffd700", icon = "Interface\\Icons\\Trade_Engineering" },
    FA = { name = "First Aid",      color = "ffff6666", icon = "Interface\\Icons\\Spell_Holy_SealOfSacrifice" },
    LW = { name = "Leatherworking", color = "ffc69b6d", icon = "Interface\\Icons\\INV_Misc_ArmorKit_17" },
    MI = { name = "Mining",         color = "ffb0a070", icon = "Interface\\Icons\\Trade_Mining" },
    TA = { name = "Tailoring",      color = "ffe6e6e6", icon = "Interface\\Icons\\Trade_Tailoring" },
    HE = { name = "Herbalism",      color = "ff66dd66", icon = "Interface\\Icons\\Spell_Nature_NatureTouchGrow" },
    SK = { name = "Skinning",       color = "ffd2a679", icon = "Interface\\Icons\\INV_Misc_Pelt_Wolf_01" },
    FI = { name = "Fishing",        color = "ff66b3ff", icon = "Interface\\Icons\\Trade_Fishing" },
}
-- Forever trade-reputation factions (Merchant's Favor recipes); source: wow-professions.com/forever
ns.TRADE_REP = {
    H = { id = 2587, name = "Durotar Supply and Logistics", camp = "Crossroads west gate, The Barrens", turnin = "Dokimi" },
    A = { id = 2586, name = "Azeroth Commerce Authority",   camp = "Three Corners, Redridge Mountains", turnin = "Marcy Baker" },
}
ns.PROF_ORDER = { "AL", "BS", "CO", "EN", "EG", "FA", "LW", "MI", "TA", "HE", "SK", "FI" }

-- skill line IDs used for gathering requirements
ns.SKILL = { herb = 182, ore = 186, skin = 393, fish = 356 }
ns.SKILL_NAME = { [182] = "Herbalism", [186] = "Mining", [393] = "Skinning", [356] = "Fishing", [202] = "Engineering",
    [164] = "Blacksmithing", [165] = "Leatherworking", [171] = "Alchemy", [197] = "Tailoring", [333] = "Enchanting",
    [185] = "Cooking", [129] = "First Aid" }

-- profession key -> skill line
ns.PROF_LINE = { AL = 171, BS = 164, CO = 185, EN = 333, EG = 202, FA = 129, LW = 165, MI = 186, TA = 197, HE = 182, SK = 393, FI = 356 }
-- skill line from a profession key ("TA") or name ("Tailoring", "First Aid")
function ns.LineOf(p)
    if not p then return nil end
    if ns.PROF_LINE[p] then return ns.PROF_LINE[p] end
    for line, name in pairs(ns.SKILL_NAME) do if name == p then return line end end
    return nil
end
-- your skill and the cap of your current rank in a skill line
function ns.PlayerProfInfo(skillLine)
    if not GetProfessions or not GetProfessionInfo then return nil end
    local profs = { GetProfessions() }
    for i = 1, 6 do
        local idx = profs[i]
        if idx then
            local ok, _, _, rank, maxRank, _, _, line = pcall(GetProfessionInfo, idx)
            if ok and line == skillLine then return rank, maxRank end
        end
    end
    return nil
end
-- rank from the skill cap: 75 Apprentice, 150 Journeyman, 225 Expert, 300 Artisan, beyond that Master
function ns.ProfRankName(maxRank)
    if not maxRank then return nil end
    if maxRank <= 75 then return "Apprentice" elseif maxRank <= 150 then return "Journeyman"
    elseif maxRank <= 225 then return "Expert" elseif maxRank <= 300 then return "Artisan" end
    return "Master"
end
-- your professions: { key = skill } (empty table when you have none)
function ns.PlayerProfs()
    local out = {}
    for k, line in pairs(ns.PROF_LINE) do
        local s = ns.PlayerSkill(line)
        if s then out[k] = s end
    end
    return out
end

ns.STANDING = { [0] = "Hated", "Hostile", "Unfriendly", "Neutral", "Friendly", "Honored", "Revered", "Exalted" }
ns.RANK = { [1] = "Elite", [2] = "Rare Elite", [3] = "Boss", [4] = "Rare" }

function ns.Color(hex, text) return "|c" .. hex .. tostring(text) .. "|r" end
function ns.Gray(text) return ns.Color("ff9a9aa2", text) end
-- colour only the uncoloured parts of a string (coloured pieces inside keep their own colour)
function ns.Tint(hex, text)
    text = tostring(text or "")
    return "|c" .. hex .. text:gsub("|r", "|r|c" .. hex) .. "|r"
end
ns.ZONE_HEX = "ff00cfff"      -- zone headers
ns.MOB_HEX = "ffffd27a"       -- mob and node names
function ns.Green(text) return ns.Color("ff40ff40", text) end
function ns.Red(text) return ns.Color("ffff5050", text) end
-- Teacin's palette: black panels, grey lines and text, cyan accent
ns.T = {
    bg      = { 0.035, 0.035, 0.04, 0.96 },   -- window background (near-black)
    panel   = { 0.075, 0.075, 0.085, 1 },     -- buttons, inputs, inner panels
    hover   = { 0.12, 0.12, 0.135, 1 },
    border  = { 0.26, 0.26, 0.29, 1 },        -- grey 1px lines
    text    = { 0.92, 0.92, 0.94 },
    dim     = { 0.62, 0.62, 0.66 },           -- grey text
    accent  = { 0, 0.812, 1 },                -- cyan #00CFFF
    ACCENT  = "ff00cfff",
    GREY    = "ff9a9aa2",
}
function ns.Accent(text) return ns.Color(ns.T.ACCENT, text) end
-- highlights (names, headings, numbers) use the cyan accent everywhere
function ns.Gold(text) return ns.Color(ns.T.ACCENT, text) end

-- small coloured square as a texture escape (works with any font)
-- a small coloured dot (legends, headings)
function ns.Swatch(c)
    return string.format("|TInterface\\CHARACTERFRAME\\TempPortraitAlphaMask:10:10:0:0:64:64:0:64:0:64:%d:%d:%d|t ", math.floor(c[1] * 255), math.floor(c[2] * 255), math.floor(c[3] * 255))
end

-- a source's ring with its symbol inside, in its colour, for use inside text (Media/Markers/Key_<kind>: ring + symbol in one image)
function ns.KeyIcon(key, size)
    local c = (ns.PIN_COLOR or {})[ns.PinKind(key)] or { 1, 1, 1 }
    size = size or 14
    return string.format("|TInterface\\AddOns\\Supplyline\\Media\\Markers\\Key_%s:%d:%d:0:0:128:128:0:128:0:128:%d:%d:%d|t ", ns.MarkerKey(key), size, size,
        math.floor(c[1] * 255), math.floor(c[2] * 255), math.floor(c[3] * 255))
end

-- the kind's marker in its colour, for legends and headings (the same ring-and-icon as the map key)
function ns.KindMark(key) return ns.KeyIcon(key, 12) end
-- a heading for all gathering: the ore and herb markers side by side
function ns.GatherIcons(size) return ns.KeyIcon("mine", size) .. ns.KeyIcon("herb", size) end

function ns.Print(msg)
    DEFAULT_CHAT_FRAME:AddMessage("|T" .. ns.MICRO_ICON .. ":14:14|t |cff00cfffSupplyline|r: " .. tostring(msg))
end

-- packed "xxxyyy" tokens (map percent x10) -> list of {x, y} in 0..1
local decodeCache, decodeCount = {}, 0
function ns.DecodePoints(packed)
    if type(packed) ~= "string" then return {} end
    local cached = decodeCache[packed]
    if cached then return cached end
    local pts = {}
    for i = 1, #packed - 5, 6 do
        local x = tonumber(packed:sub(i, i + 2))
        local y = tonumber(packed:sub(i + 3, i + 5))
        if x and y then pts[#pts + 1] = { x / 1000, y / 1000 } end
    end
    if decodeCount >= 250 then wipe(decodeCache); decodeCount = 0 end
    decodeCache[packed] = pts
    decodeCount = decodeCount + 1
    return pts
end

-- drop chances get their own colour (mint) so they stand out from names and levels
ns.CHANCE_HEX = "ff5cf0a6"
function ns.Chance(c)
    if c == nil or c == 0 then return ns.Gray("Rate unknown") end
    local pct = c / 100
    local t
    if pct >= 10 then t = string.format("%d%%", math.floor(pct + 0.5))
    elseif pct >= 1 then t = string.format("%.1f%%", pct)
    else t = string.format("%.2f%%", pct) end
    return ns.Color(ns.CHANCE_HEX, t)
end

-- level colours against your own level, like quest difficulty: red, orange, yellow, green, grey
function ns.LevelHex(level)
    local me = UnitLevel and UnitLevel("player") or nil
    if type(me) ~= "number" or not level then return "ffd8d8d8" end
    local d = level - me
    if d >= 5 then return "ffff4040" end           -- red: far above you
    if d >= 3 then return "ffff8c1a" end           -- orange: tough
    if d >= -2 then return "ffffd100" end          -- yellow: your level
    local grey
    if me <= 5 then grey = 0 elseif me <= 39 then grey = me - math.floor(me / 10) - 5 elseif me <= 59 then grey = me - math.floor(me / 5) - 1 else grey = me - 9 end
    if level > grey then return "ff40d040" end     -- green: easy
    return "ff8a8a8a"                              -- grey: trivial
end

function ns.Money(copper)
    if not copper then return "" end
    if C_CurrencyInfo and C_CurrencyInfo.GetCoinTextureString then
        local ok, s = pcall(C_CurrencyInfo.GetCoinTextureString, copper)
        if ok and s then return s end
    end
    if GetCoinTextureString then
        local ok, s = pcall(GetCoinTextureString, copper)
        if ok and s then return s end
    end
    local g, s, c = math.floor(copper / 10000), math.floor(copper / 100) % 100, copper % 100
    return (g > 0 and (g .. "g ") or "") .. (s > 0 and (s .. "s ") or "") .. c .. "c"
end

function ns.Duration(sec)
    if not sec then return "" end
    if sec >= 3600 then return string.format("%dh", math.floor(sec / 3600 + 0.5)) end
    return string.format("%dm", math.floor(sec / 60 + 0.5))
end

function ns.ItemName(id)
    local it = ns.Data.items and ns.Data.items[id]
    if it then return it[1] end
    if ns.Data.names and ns.Data.names[id] then return ns.Data.names[id] end
    local ri = ns.Data.ritems and ns.Data.ritems[id]
    if ri then return ri[1] end
    local name = C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(id)
    return name or ("item:" .. tostring(id))
end

function ns.ItemIcon(id)
    if not id then return 134400 end
    local it = ns.Data.items and ns.Data.items[id]
    if it and it[3] then return it[3] end
    local ri = ns.Data.ritems and ns.Data.ritems[id]
    if ri and ri[3] then return ri[3] end
    local icon = C_Item and C_Item.GetItemIconByID and C_Item.GetItemIconByID(id)
    return icon or 134400
end

local QUALITY_HEX = { [0] = "ff9d9d9d", "ffffffff", "ff1eff00", "ff0070dd", "ffa335ee", "ffff8000", "ffe6cc80" }
-- any text in the colour of an item's rarity (grey, white, green, blue, purple, orange)
function ns.QualityText(id, text)
    local it = id and ((ns.Data.items and ns.Data.items[id]) or (ns.Data.ritems and ns.Data.ritems[id]))
    local q = it and it[2]
    if not q and id and C_Item and C_Item.GetItemQualityByID then
        local ok, qq = pcall(C_Item.GetItemQualityByID, id)
        if ok and type(qq) == "number" then q = qq end
    end
    return ns.Color(QUALITY_HEX[q or 1] or "ffffffff", text)
end

function ns.ItemColored(id)
    local it = (ns.Data.items and ns.Data.items[id]) or (ns.Data.ritems and ns.Data.ritems[id])
    local q = it and it[2] or 1
    return ns.Color(QUALITY_HEX[q] or "ffffffff", ns.ItemName(id))
end

function ns.ItemCount(id)
    if C_Item and C_Item.GetItemCount then
        local ok, n = pcall(C_Item.GetItemCount, id, true, false, true, true)
        if ok and type(n) == "number" then return n end
        ok, n = pcall(C_Item.GetItemCount, id, true)
        if ok and type(n) == "number" then return n end
    end
    if GetItemCount then
        local ok, n = pcall(GetItemCount, id, true)
        if ok and type(n) == "number" then return n end
    end
    return 0
end

function ns.ZoneName(mapID)
    local n = ns.Data.zones and ns.Data.zones[mapID]
    if n then return n end
    local info = C_Map and C_Map.GetMapInfo and C_Map.GetMapInfo(mapID)
    return info and info.name or ("map " .. tostring(mapID))
end

-- an NPC friendly to your faction can't be attacked, so it's never a place to farm drops or skins
-- ("A" = Alliance, "H" = Horde, "AH" = friendly to both)
-- guards and town NPCs: anything friendly to a faction (npc[6] is "A", "H" or "AH"). They are never a
-- drop or skinning source, for either faction: killing the other side's guards is not farming.
function ns.IsFactionNPC(npc)
    local f = npc and npc[6]
    return f == "A" or f == "H" or f == "AH"
end
-- open-world zones (they have mob-level info); dungeons and raids don't, and are never recommended
function ns.OpenWorldMap(mapID)
    return mapID and ns.Data.zoneInfo and ns.Data.zoneInfo[mapID] ~= nil or false
end
-- mobs worth recommending: not guards or town NPCs, and found somewhere in the open world
function ns.FarmableMobs(list)
    local out = {}
    for _, m in ipairs(list or {}) do
        local npc = ns.Data.npcs[m[1]]
        if npc and not ns.IsFactionNPC(npc) and npc[9] then
            for map in pairs(npc[9]) do
                if ns.OpenWorldMap(map) then out[#out + 1] = m; break end
            end
        end
    end
    return out
end
-- a mob list ({ {npcID, chance}, ... }) without guards and town NPCs
function ns.AttackableMobs(list)
    local out = {}
    for _, m in ipairs(list or {}) do
        if not ns.IsFactionNPC(ns.Data.npcs[m[1]]) then out[#out + 1] = m end
    end
    return out
end

function ns.PlayerFaction()
    local f = UnitFactionGroup and UnitFactionGroup("player")
    if f == "Alliance" then return "A" elseif f == "Horde" then return "H" end
    return nil
end

-- player's skill in a skill line, or nil when not learned
function ns.PlayerSkill(skillLine)
    if not GetProfessions or not GetProfessionInfo then return nil end
    local profs = { GetProfessions() }
    for i = 1, 6 do
        local idx = profs[i]
        if idx then
            local ok, _, _, rank, _, _, _, line = pcall(GetProfessionInfo, idx)
            if ok and line == skillLine then return rank end
        end
    end
    return nil
end

-- "Skill 125" coloured green / red against the player's own skill
function ns.SkillText(skillLine, needed)
    if not needed then return "" end
    local label = (ns.SKILL_NAME[skillLine] or "Skill") .. " " .. needed
    local have = ns.PlayerSkill(skillLine)
    if have == nil then return ns.Gray(label) end
    if have >= needed then return ns.Green(label) end
    return ns.Red(label .. " (you: " .. have .. ")")
end

-- required skinning skill for a mob level (Classic rule, unchanged in Forever)
function ns.SkinSkillFor(level)
    if not level then return nil end
    if level <= 10 then return 1 end
    if level < 20 then return (level - 10) * 10 end
    return level * 5
end

----------------------------------------------------------------------------------------------------
-- Fonts: Teacin through LibSharedMedia when present, a custom path, or the game font.
----------------------------------------------------------------------------------------------------
ns.font = CreateFont("SupplylineFont")
ns.font:CopyFontObject(GameFontHighlightSmall)
ns.fontMicro = CreateFont("SupplylineFontMicro")
ns.fontMicro:CopyFontObject(GameFontHighlightSmall)
ns.fontBig = CreateFont("SupplylineFontBig")
ns.fontWorld = CreateFont("SupplylineFontWorld")   -- body text over the game world: keeps a shadow
ns.fontWorldMicro = CreateFont("SupplylineFontWorldMicro")
ns.fontTitle = CreateFont("SupplylineFontTitle")
ns.fontHero = CreateFont("SupplylineFontHero")     -- banner headline
ns.fontHero:CopyFontObject(GameFontNormalHuge or GameFontNormalLarge)
ns.fontTitle:CopyFontObject(GameFontNormalLarge)
ns.fontBig:CopyFontObject(GameFontNormal)

function ns.ApplyFont()
    local db = SupplylineDB
    local path = db and db.fontPath
    if not path and LibStub then
        local LSM = LibStub("LibSharedMedia-3.0", true)
        if LSM then path = LSM:Fetch("font", "Teacin", true) end
    end
    local size = (db and db.fontSize) or 12
    ns.font:CopyFontObject(GameFontHighlightSmall)
    ns.fontBig:CopyFontObject(GameFontNormal)
    if path then
        local ok1, res1 = pcall(ns.font.SetFont, ns.font, path, size, "")
        local ok2 = pcall(ns.fontBig.SetFont, ns.fontBig, path, size + 3, "")
        if not ok1 or res1 == false or not ok2 then
            ns.font:CopyFontObject(GameFontHighlightSmall)
            ns.fontBig:CopyFontObject(GameFontNormal)
        end
    else
        local p, _, flags = GameFontHighlightSmall:GetFont()
        if p then pcall(ns.font.SetFont, ns.font, p, size, flags or "") end
    end
    -- window titles: the same face, larger
    local tp, _, tf = ns.fontBig:GetFont()
    ns.fontTitle:CopyFontObject(GameFontNormalLarge)
    if tp then pcall(ns.fontTitle.SetFont, ns.fontTitle, tp, size + 8, tf or "") end
    ns.fontTitle:SetTextColor(ns.T.accent[1], ns.T.accent[2], ns.T.accent[3])
    ns.fontTitle:SetShadowColor(0, 0, 0, 0.35); ns.fontTitle:SetShadowOffset(1, -1)
    ns.fontHero:CopyFontObject(GameFontNormalHuge or GameFontNormalLarge)
    if tp then pcall(ns.fontHero.SetFont, ns.fontHero, tp, size + 20, tf or "") end
    ns.fontHero:SetTextColor(ns.T.accent[1], ns.T.accent[2], ns.T.accent[3])
    ns.fontHero:SetShadowColor(0, 0, 0, 0.45); ns.fontHero:SetShadowOffset(1, -1)
    local mp = tp
    ns.fontMicro:CopyFontObject(GameFontHighlightSmall)
    if mp then pcall(ns.fontMicro.SetFont, ns.fontMicro, mp, math.max(9, size - 2), tf or "") end
    ns.fontMicro:SetTextColor(ns.T.dim[1], ns.T.dim[2], ns.T.dim[3])
    ns.fontMicro:SetShadowOffset(0, 0)
    ns.font:SetTextColor(ns.T.text[1], ns.T.text[2], ns.T.text[3])
    ns.fontBig:SetTextColor(ns.T.accent[1], ns.T.accent[2], ns.T.accent[3])
    ns.font:SetShadowOffset(0, 0)
    ns.fontBig:SetShadowColor(0, 0, 0, 0.35); ns.fontBig:SetShadowOffset(1, -1)
    -- the tracker and glass route window float over the world, where bright ground needs a shadow
    ns.fontWorld:CopyFontObject(ns.font)
    ns.fontWorld:SetShadowColor(0, 0, 0, 0.9); ns.fontWorld:SetShadowOffset(1, -1)
    ns.fontWorldMicro:CopyFontObject(ns.fontMicro)
    ns.fontWorldMicro:SetShadowColor(0, 0, 0, 0.9); ns.fontWorldMicro:SetShadowOffset(1, -1)
end

----------------------------------------------------------------------------------------------------
-- Skin: flat black panels, 1px grey borders, cyan accent (used by every Supplyline window)
----------------------------------------------------------------------------------------------------
local WHITE = "Interface\\Buttons\\WHITE8x8"
function ns.SkinFrame(frame, bg, border)
    if not frame.SetBackdrop then Mixin(frame, BackdropTemplateMixin) end
    frame:SetBackdrop({ bgFile = WHITE, edgeFile = WHITE, edgeSize = 1 })
    local b, e = bg or ns.T.bg, border or ns.T.border
    frame:SetBackdropColor(b[1], b[2], b[3], b[4] or 1)
    frame:SetBackdropBorderColor(e[1], e[2], e[3], e[4] or 1)
end

-- soft outer drop shadow + subtle 1px inner top highlight for floating windows
function ns.AddShadow(frame, size)
    if not frame or frame._shadow then return end
    size = size or 12
    -- Shadow.tga is one soft square (clear at its edges, solid in the middle). Its four quarters make the
    -- corners and its centre strips stretch into the sides; every piece sits outside the window, so
    -- nothing is drawn over the window itself. (A backdrop border would need an 8-strip image instead.)
    local sh = CreateFrame("Frame", nil, frame)
    sh:SetAllPoints(frame)
    sh:EnableMouse(false)
    local SHADOW = "Interface\\AddOns\\Supplyline\\Media\\UI\\Shadow"
    local function piece(l, r, t, b)
        local tx = sh:CreateTexture(nil, "BACKGROUND", nil, -8)
        tx:SetTexture(SHADOW); tx:SetTexCoord(l, r, t, b); tx:SetVertexColor(0, 0, 0, 0.75)
        return tx
    end
    local tl = piece(0, 0.5, 0, 0.5);    tl:SetSize(size, size); tl:SetPoint("BOTTOMRIGHT", frame, "TOPLEFT")
    local tr = piece(0.5, 1, 0, 0.5);    tr:SetSize(size, size); tr:SetPoint("BOTTOMLEFT", frame, "TOPRIGHT")
    local bl = piece(0, 0.5, 0.5, 1);    bl:SetSize(size, size); bl:SetPoint("TOPRIGHT", frame, "BOTTOMLEFT")
    local br = piece(0.5, 1, 0.5, 1);    br:SetSize(size, size); br:SetPoint("TOPLEFT", frame, "BOTTOMRIGHT")
    local t = piece(0.49, 0.51, 0, 0.5); t:SetHeight(size); t:SetPoint("BOTTOMLEFT", frame, "TOPLEFT"); t:SetPoint("BOTTOMRIGHT", frame, "TOPRIGHT")
    local b = piece(0.49, 0.51, 0.5, 1); b:SetHeight(size); b:SetPoint("TOPLEFT", frame, "BOTTOMLEFT"); b:SetPoint("TOPRIGHT", frame, "BOTTOMRIGHT")
    local l = piece(0, 0.5, 0.49, 0.51); l:SetWidth(size); l:SetPoint("TOPRIGHT", frame, "TOPLEFT"); l:SetPoint("BOTTOMRIGHT", frame, "BOTTOMLEFT")
    local r = piece(0.5, 1, 0.49, 0.51); r:SetWidth(size); r:SetPoint("TOPLEFT", frame, "TOPRIGHT"); r:SetPoint("BOTTOMLEFT", frame, "BOTTOMRIGHT")
    frame._shadow = sh
    local hi = frame:CreateTexture(nil, "BORDER", nil, 2)
    hi:SetPoint("TOPLEFT", 1, -1); hi:SetPoint("TOPRIGHT", -1, -1); hi:SetHeight(1)
    hi:SetColorTexture(1, 1, 1, 0.06)
    frame._topHi = hi
end

-- custom pill-capped scrollbar (dim at rest, brightens on hover or drag)
function ns.Scrollbar(parent, onChange, width)
    local w = width or 8
    local s = CreateFrame("Slider", nil, parent)
    s:SetOrientation("VERTICAL")
    s:SetWidth(w)
    local bg = s:CreateTexture(nil, "BACKGROUND"); bg:SetAllPoints(); bg:SetColorTexture(1, 1, 1, 0.04)
    -- the slider moves an invisible thumb; a vertical pill (round top and bottom caps, stretched middle) rides on it
    local thumb = s:CreateTexture(nil, "OVERLAY")
    thumb:SetColorTexture(0, 0, 0, 0)
    thumb:SetSize(w, 34)
    s:SetThumbTexture(thumb)
    local parts = {}
    for i = 1, 3 do
        local t = s:CreateTexture(nil, "OVERLAY", nil, 1)
        t:SetTexture("Interface\\AddOns\\Supplyline\\Media\\UI\\PillDisc")
        parts[i] = t
    end
    local cap = math.floor(w / 2 + 0.5)
    parts[1]:SetTexCoord(0, 1, 0, 0.5); parts[1]:SetHeight(cap)
    parts[1]:SetPoint("TOPLEFT", thumb, "TOPLEFT"); parts[1]:SetPoint("TOPRIGHT", thumb, "TOPRIGHT")
    parts[3]:SetTexCoord(0, 1, 0.5, 1); parts[3]:SetHeight(cap)
    parts[3]:SetPoint("BOTTOMLEFT", thumb, "BOTTOMLEFT"); parts[3]:SetPoint("BOTTOMRIGHT", thumb, "BOTTOMRIGHT")
    parts[2]:SetTexCoord(0, 1, 0.49, 0.51)
    parts[2]:SetPoint("TOPLEFT", parts[1], "BOTTOMLEFT"); parts[2]:SetPoint("BOTTOMRIGHT", parts[3], "TOPRIGHT")
    s:SetMinMaxValues(0, 0); s:SetValueStep(1); s:SetObeyStepOnDrag(true); s:SetValue(0)
    s:SetScript("OnValueChanged", function(_, v) onChange(math.floor(v + 0.5)) end)
    local function setBright(on)
        for i = 1, 3 do parts[i]:SetVertexColor(ns.T.accent[1], ns.T.accent[2], ns.T.accent[3], on and 0.85 or 0.38) end
    end
    setBright(false)
    s:SetScript("OnEnter", function() setBright(true) end)
    s:SetScript("OnLeave", function() if not s._dragging then setBright(false) end end)
    s:SetScript("OnMouseDown", function() s._dragging = true; setBright(true) end)
    s:SetScript("OnMouseUp", function() s._dragging = false; if not s:IsMouseOver() then setBright(false) end end)
    return s
end

-- native C++ AnimationGroup entrance (130ms fade + 6px upward glide)
function ns.AnimateOpen(frame)
    if not frame or not frame.CreateAnimationGroup then return end
    if not frame._openAnim then
        local ag = frame:CreateAnimationGroup()
        local a = ag:CreateAnimation("Alpha")
        a:SetFromAlpha(0); a:SetToAlpha(1); a:SetDuration(0.13); a:SetSmoothing("OUT")
        local tr = ag:CreateAnimation("Translation")
        tr:SetOffset(0, 6); tr:SetDuration(0.13); tr:SetSmoothing("OUT")
        ag:SetScript("OnPlay", function() frame:SetAlpha(0) end)
        ag:SetScript("OnFinished", function() frame:SetAlpha(1) end)
        frame._openAnim = ag
    end
    frame._openAnim:Stop()
    frame._openAnim:Play()
end

-- smooth progress bars: ease a bar texture's width to `target` over 0.25s (eased out). A bar that's new
-- to this `key` (another skill, another item) grows in from empty. The driver lives on the bar's parent,
-- so it only runs while the bar can be seen, and clears itself when the bar arrives.
function ns.EaseWidth(tex, target, key, dur)
    target = math.max(1, target or 1)
    local parent = tex:GetParent()
    if not parent or not parent.GetObjectType then tex:SetWidth(target); return end
    local st = tex._ease
    if not st then
        st = { cur = tex:GetWidth() or 0 }
        st.drv = CreateFrame("Frame", nil, parent)
        tex._ease = st
    end
    if st.key ~= key then st.key = key; st.cur = 1 end
    if not st.cur or st.cur <= 0 then st.cur = 1 end
    st.from, st.to, st.k, st.dur = st.cur, target, 0, dur or 0.25
    if math.abs(st.to - st.from) < 0.5 then
        st.cur = target; tex:SetWidth(target); st.drv:SetScript("OnUpdate", nil); return
    end
    tex:SetWidth(math.max(1, st.from))
    st.drv:SetScript("OnUpdate", function(self, el)
        st.k = math.min(1, st.k + (el or 0.016) / st.dur)
        local e = 1 - (1 - st.k) ^ 3
        st.cur = st.from + (st.to - st.from) * e
        tex:SetWidth(math.max(1, st.cur))
        if st.k >= 1 then st.cur = st.to; self:SetScript("OnUpdate", nil) end
    end)
end

-- one-shot spring pop: scales from `from` up past full size to `peak`, then settles at 1.
-- A native AnimationGroup built once per region; nothing runs after it finishes.
function ns.SpringPop(region, from, peak, dur)
    if not region or not region.CreateAnimationGroup then return end
    from, peak, dur = from or 0.5, peak or 1.18, dur or 0.22
    if not region._spring then
        local ag = region:CreateAnimationGroup()
        local s0 = ag:CreateAnimation("Scale"); s0:SetOrder(1); s0:SetDuration(0)
        local s1 = ag:CreateAnimation("Scale"); s1:SetOrder(2); s1:SetSmoothing("OUT")
        local s2 = ag:CreateAnimation("Scale"); s2:SetOrder(3); s2:SetSmoothing("IN_OUT")
        for _, a in ipairs({ s0, s1, s2 }) do if a.SetOrigin then a:SetOrigin("CENTER", 0, 0) end end
        region._spring = { ag = ag, s0 = s0, s1 = s1, s2 = s2 }
    end
    local sp = region._spring
    sp.s0:SetScale(from, from)
    sp.s1:SetScale(peak / from, peak / from); sp.s1:SetDuration(dur * 0.64)
    sp.s2:SetScale(1 / peak, 1 / peak); sp.s2:SetDuration(dur * 0.36)
    sp.ag:Stop(); sp.ag:Play()
end

-- one-shot drop: the region falls `dy` px into place and settles (map pins, the route's next node)
function ns.PinDrop(region, dy, dur)
    if not region or not region.CreateAnimationGroup then return end
    dy, dur = dy or 10, dur or 0.22
    if not region._drop then
        local ag = region:CreateAnimationGroup()
        local up = ag:CreateAnimation("Translation"); up:SetOrder(1); up:SetDuration(0)
        local down = ag:CreateAnimation("Translation"); down:SetOrder(2); down:SetSmoothing("OUT")
        region._drop = { ag = ag, up = up, down = down }
    end
    local d = region._drop
    d.up:SetOffset(0, dy); d.down:SetOffset(0, -dy); d.down:SetDuration(dur)
    d.ag:Stop(); d.ag:Play()
end

-- one-shot ripple: a cyan ring (RippleRing) that grows from 0.4x to 1.8x of `size` and fades, then hides
function ns.MakeRipple(parent, layer, sub)
    local t = parent:CreateTexture(nil, layer or "ARTWORK", nil, sub or 0)
    t:SetTexture("Interface\\AddOns\\Supplyline\\Media\\UI\\RippleRing")
    t:Hide()
    if t.CreateAnimationGroup then
        local ag = t:CreateAnimationGroup()
        local s0 = ag:CreateAnimation("Scale"); s0:SetOrder(1); s0:SetDuration(0); s0:SetScale(0.4, 0.4)
        local s1 = ag:CreateAnimation("Scale"); s1:SetOrder(2); s1:SetDuration(0.45); s1:SetScale(4.5, 4.5); s1:SetSmoothing("OUT")
        local a1 = ag:CreateAnimation("Alpha"); a1:SetOrder(2); a1:SetDuration(0.45); a1:SetFromAlpha(0.9); a1:SetToAlpha(0)
        for _, a in ipairs({ s0, s1 }) do if a.SetOrigin then a:SetOrigin("CENTER", 0, 0) end end
        ag:SetScript("OnFinished", function() t:Hide() end)
        t.anim = ag
    end
    function t:Fire(anchor, size)
        self:ClearAllPoints(); self:SetPoint("CENTER", anchor, "CENTER"); self:SetSize(size or 28, size or 28)
        if self.anim then self.anim:Stop(); self:Show(); self.anim:Play() end
    end
    return t
end

-- smooth wheel-scroll damping (zero idle CPU)
function ns.SmoothScroll(sf, bar, step)
    step = step or 44
    local target = bar:GetValue() or 0
    local cur = target
    local drv = CreateFrame("Frame", nil, sf)
    local function tick(_, el)
        local lo, hi = bar:GetMinMaxValues()
        target = math.max(lo, math.min(hi, target))
        local diff = target - cur
        if math.abs(diff) < 0.6 then
            cur = target
            bar:SetValue(cur)
            drv:SetScript("OnUpdate", nil)
            return
        end
        cur = cur + diff * math.min(1, (el or 0.016) * 16)
        bar:SetValue(cur)
    end
    sf:EnableMouseWheel(true)
    sf:SetScript("OnMouseWheel", function(_, d)
        local lo, hi = bar:GetMinMaxValues()
        if not drv:GetScript("OnUpdate") then cur = bar:GetValue() or 0; target = cur end
        target = math.max(lo, math.min(hi, target - d * step))
        drv:SetScript("OnUpdate", tick)
    end)
    bar:HookScript("OnValueChanged", function(_, v)
        if not drv:GetScript("OnUpdate") then cur = v; target = v end
    end)
end

-- lightweight cyan sparkline using CreateLine
-- a vertical gradient from (r,g,b,a0) at the bottom to (r,g,b,a1) at the top
local function vGradient(t, r, g, b, a0, a1)
    if t.SetGradient and CreateColor then
        t:SetGradient("VERTICAL", CreateColor(r, g, b, a0), CreateColor(r, g, b, a1))
    elseif t.SetGradientAlpha then
        t:SetGradientAlpha("VERTICAL", r, g, b, a0, r, g, b, a1)
    end
end
ns.VGradient = vGradient

-- sparkline: a cyan line over a soft area fill (~30% under the line fading to nothing at the baseline),
-- with a small glowing dot on the newest point. Fades in when it first appears.
local SPARK_COL_W = 2     -- width of each area-fill column, in pixels
function ns.Sparkline(parent, w, h)
    local f = CreateFrame("Frame", nil, parent)
    f:SetSize(w, h)
    f.lines, f.cols = {}, {}
    f.glow = f:CreateTexture(nil, "OVERLAY", nil, 1)
    f.glow:SetTexture("Interface\\AddOns\\Supplyline\\Media\\UI\\RadialGlow"); f.glow:SetSize(10, 10); f.glow:Hide()
    f.dot = f:CreateTexture(nil, "OVERLAY", nil, 2)
    f.dot:SetTexture("Interface\\AddOns\\Supplyline\\Media\\UI\\PillDisc"); f.dot:SetSize(4, 4); f.dot:Hide()
    if f.CreateAnimationGroup then
        local ag = f:CreateAnimationGroup()
        local a = ag:CreateAnimation("Alpha"); a:SetFromAlpha(0); a:SetToAlpha(1); a:SetDuration(0.18); a:SetSmoothing("OUT")
        f.fadeIn = ag
    end
    f:SetScript("OnHide", function(self) if self.fadeIn then self.fadeIn:Stop() end end)
    function f:SetValues(vals, color)
        for _, l in ipairs(self.lines) do l:Hide() end
        for _, t in ipairs(self.cols) do t:Hide() end
        self.dot:Hide(); self.glow:Hide()
        if not vals or #vals < 2 then self:Hide(); return end
        local wasShown = self:IsShown()
        local lo, hi = vals[1], vals[1]
        for i = 2, #vals do
            if vals[i] < lo then lo = vals[i] end
            if vals[i] > hi then hi = vals[i] end
        end
        local span = (hi - lo) > 0 and (hi - lo) or 1
        local cw, ch = self:GetWidth(), self:GetHeight()
        local c = color or ns.T.accent
        for i = 1, #vals - 1 do
            local l = self.lines[i]
            if not l then l = self:CreateLine(nil, "ARTWORK"); self.lines[i] = l end
            local x1 = (i - 1) / (#vals - 1) * cw
            local x2 = i / (#vals - 1) * cw
            local y1 = 2 + ((vals[i] - lo) / span) * (ch - 4)
            local y2 = 2 + ((vals[i + 1] - lo) / span) * (ch - 4)
            l:SetThickness(1.5)
            l:SetColorTexture(c[1], c[2], c[3], 0.9)
            l:SetStartPoint("BOTTOMLEFT", self, x1, y1)
            l:SetEndPoint("BOTTOMLEFT", self, x2, y2)
            l:Show()
        end
        -- the area fill: narrow columns from the baseline up to the line, each a vertical gradient
        local n = math.max(1, math.floor(cw / SPARK_COL_W))
        for j = 1, n do
            local t = self.cols[j]
            if not t then t = self:CreateTexture(nil, "BACKGROUND", nil, 1); t:SetColorTexture(1, 1, 1, 1); self.cols[j] = t end
            local x = (j - 0.5) * cw / n
            local pos = x / cw * (#vals - 1)
            local i = math.min(#vals - 1, math.floor(pos) + 1)
            local fr = pos - (i - 1)
            local v = vals[i] + (vals[i + 1] - vals[i]) * fr
            local y = 2 + ((v - lo) / span) * (ch - 4)
            t:ClearAllPoints()
            t:SetPoint("BOTTOMLEFT", self, "BOTTOMLEFT", (j - 1) * cw / n, 0)
            t:SetSize(cw / n + 0.2, math.max(0.5, y))
            vGradient(t, c[1], c[2], c[3], 0, 0.30)
            t:Show()
        end
        -- the newest point: a small dot with a soft glow
        local ey = 2 + ((vals[#vals] - lo) / span) * (ch - 4)
        self.dot:ClearAllPoints(); self.dot:SetPoint("CENTER", self, "BOTTOMLEFT", cw, ey)
        self.dot:SetVertexColor(c[1], c[2], c[3], 1); self.dot:Show()
        self.glow:ClearAllPoints(); self.glow:SetPoint("CENTER", self.dot, "CENTER")
        self.glow:SetVertexColor(c[1], c[2], c[3], 0.6); self.glow:Show()
        self:Show()
        if not wasShown and self.fadeIn and self:IsVisible() then self.fadeIn:Stop(); self.fadeIn:Play() end
    end
    f:Hide()
    return f
end

-- Supplyline-styled custom hover tooltip for map pins
local pinTip
function ns.ShowPinTip(owner, anchor, accentColor, lines)
    if not pinTip then
        pinTip = CreateFrame("Frame", "SupplylinePinTooltip", UIParent, "BackdropTemplate")
        pinTip:SetFrameStrata("TOOLTIP")
        pinTip:SetClampedToScreen(true)
        ns.SkinFrame(pinTip, { 0.025, 0.025, 0.032, 0.96 }, ns.T.border)
        ns.AddShadow(pinTip, 10)
        pinTip.bar = pinTip:CreateTexture(nil, "ARTWORK")
        pinTip.bar:SetPoint("TOPLEFT", 1, -1); pinTip.bar:SetPoint("BOTTOMLEFT", 1, 1); pinTip.bar:SetWidth(2)
        pinTip.rows = {}
        -- a calm 0.09s fade-in. Moving straight from one pin to the next (within 0.15s) skips the fade,
        -- so sweeping across a dense cluster doesn't blink.
        if pinTip.CreateAnimationGroup then
            local ag = pinTip:CreateAnimationGroup()
            local a = ag:CreateAnimation("Alpha"); a:SetFromAlpha(0); a:SetToAlpha(1); a:SetDuration(0.09); a:SetSmoothing("OUT")
            ag:SetScript("OnFinished", function() pinTip:SetAlpha(1) end)
            pinTip.fadeIn = ag
        end
        pinTip:SetScript("OnHide", function(self)
            if self.fadeIn then self.fadeIn:Stop() end
            self:SetAlpha(1)
            self.hiddenAt = GetTime and GetTime() or 0
        end)
    end
    local ac = accentColor or ns.T.accent
    pinTip.bar:SetColorTexture(ac[1], ac[2], ac[3], 1)
    local y, maxW = 8, 120
    for i, item in ipairs(lines) do
        local fs = pinTip.rows[i]
        if not fs then
            fs = pinTip:CreateFontString(nil, "OVERLAY")
            fs:SetJustifyH("LEFT"); fs:SetWordWrap(true)
            pinTip.rows[i] = fs
        end
        fs:SetFontObject(i == 1 and ns.fontBig or ns.font)
        fs:SetWidth(0)
        fs:SetText(item.text or "")
        if item.color then fs:SetTextColor(item.color[1], item.color[2], item.color[3])
        else fs:SetTextColor(1, 1, 1) end
        local sw = math.min(260, fs:GetStringWidth() or 0)
        if sw > maxW then maxW = sw end
        fs:SetWidth(260)
        fs:ClearAllPoints()
        fs:SetPoint("TOPLEFT", 12, -y)
        fs:Show()
        y = y + (fs:GetStringHeight() or 12) + 3
    end
    for i = #lines + 1, #pinTip.rows do pinTip.rows[i]:Hide() end
    pinTip:SetSize(maxW + 22, y + 6)
    pinTip:ClearAllPoints()
    if anchor == "ANCHOR_LEFT" then pinTip:SetPoint("TOPRIGHT", owner, "TOPLEFT", -6, 0)
    elseif anchor == "ANCHOR_TOP" then pinTip:SetPoint("BOTTOMLEFT", owner, "TOPLEFT", 0, 6)
    else pinTip:SetPoint("TOPLEFT", owner, "TOPRIGHT", 6, 0) end
    local fresh = not pinTip:IsShown()
    local now = GetTime and GetTime() or 0
    pinTip:Show()
    if fresh and pinTip.fadeIn and not (pinTip.hiddenAt and now - pinTip.hiddenAt < 0.15) then
        pinTip.fadeIn:Stop(); pinTip.fadeIn:Play()
    end
end
function ns.HidePinTip()
    if pinTip then pinTip:Hide() end
end

-- flat button: black fill, grey border, cyan border and text on hover; LockHighlight marks the selected one
function ns.FlatButton(parent, label, w, h, onClick, primary)
    local b = CreateFrame("Button", nil, parent, "BackdropTemplate")
    local A = ns.T.accent
    local minW, PAD = w or 80, 14           -- the button grows to fit its label, never cuts a word
    b:SetSize(minW, math.max(h or 22, 22))
    -- primary == "solid": a filled cyan button with dark text (the main call to action)
    local solid = primary == "solid"
    if solid then
        ns.SkinFrame(b, { A[1] * 0.92, A[2] * 0.92, A[3] * 0.92, 1 }, { A[1], A[2], A[3], 1 })
    else
        ns.SkinFrame(b, { 0.07, 0.07, 0.08, 0.95 }, primary and { A[1], A[2], A[3], 0.7 } or { 0.22, 0.22, 0.25, 1 })
    end
    local fs = b:CreateFontString(nil, "OVERLAY")
    fs:SetFontObject(ns.font)
    fs:SetPoint("CENTER", 0, 0); fs:SetJustifyH("CENTER"); fs:SetWordWrap(false)
    b:SetFontString(fs)
    -- hover: a soft cyan wash, cyan edges and a cyan underline that fade in and out
    local hov = {}
    local wash = b:CreateTexture(nil, "ARTWORK"); wash:SetPoint("TOPLEFT", 1, -1); wash:SetPoint("BOTTOMRIGHT", -1, 1)
    wash:SetColorTexture(A[1], A[2], A[3], 1); wash.max = 0.12; hov[#hov + 1] = wash
    if solid then wash:SetColorTexture(1, 1, 1, 1); wash.max = 0.22 end
    for _, e in ipairs({ { "TOPLEFT", "TOPRIGHT", true }, { "BOTTOMLEFT", "BOTTOMRIGHT", true }, { "TOPLEFT", "BOTTOMLEFT" }, { "TOPRIGHT", "BOTTOMRIGHT" } }) do
        local t = b:CreateTexture(nil, "ARTWORK", nil, 2)
        t:SetColorTexture(A[1], A[2], A[3], 1); t.max = 0.9
        t:SetPoint(e[1]); t:SetPoint(e[2])
        if e[3] then t:SetHeight(1) else t:SetWidth(1) end
        hov[#hov + 1] = t
    end
    local bar = b:CreateTexture(nil, "ARTWORK", nil, 3)
    bar:SetColorTexture(A[1], A[2], A[3], 1); bar.max = 1
    bar:SetPoint("BOTTOMLEFT", 1, 1); bar:SetPoint("BOTTOMRIGHT", -1, 1); bar:SetHeight(2)
    hov[#hov + 1] = bar
    local amt = 0
    local function paint()
        for _, t in ipairs(hov) do t:SetAlpha(t.max * amt) end
        local from, to = ns.T.text, A                       -- plain button: grey-white text turns cyan
        if b.locked or primary then from, to = A, { 1, 1, 1 } end   -- cyan button: brightens to white
        if not b:IsEnabled() then fs:SetTextColor(0.45, 0.45, 0.48) return end
        if solid then fs:SetTextColor(0.01, 0.07, 0.10) return end
        fs:SetTextColor(from[1] + (to[1] - from[1]) * amt, from[2] + (to[2] - from[2]) * amt, from[3] + (to[3] - from[3]) * amt)
    end
    -- a tiny driver frame does the fade only while animating, so idle buttons use zero OnUpdate CPU
    local drv = CreateFrame("Frame", nil, b)
    local function stepFade(_, el)
        local want = (b.locked or (b:IsEnabled() and b:IsMouseOver())) and 1 or 0
        if amt ~= want then
            local step = (el or 0.016) / 0.12
            amt = want > amt and math.min(want, amt + step) or math.max(want, amt - step)
            paint()
        end
        if amt == want then drv:SetScript("OnUpdate", nil) end
    end
    local function wake() drv:SetScript("OnUpdate", stepFade) end
    b:HookScript("OnEnter", wake)
    b:HookScript("OnLeave", wake)
    b:HookScript("OnShow", wake)
    -- SetScript replaces a handler together with its hooks, and many callers set their own OnEnter/OnLeave
    -- (tooltips) after creating the button: hook those again so the hover fade still wakes up
    hooksecurefunc(b, "SetScript", function(self, name)
        if name == "OnEnter" or name == "OnLeave" or name == "OnShow" then self:HookScript(name, wake) end
    end)
    local function fit()
        local tw = fs:GetStringWidth() or 0
        b:SetWidth(math.max(minW, math.ceil(tw) + PAD * 2))
    end
    hooksecurefunc(b, "SetText", fit)
    hooksecurefunc(b, "LockHighlight", function(self) self.locked = true; amt = 1; paint(); drv:SetScript("OnUpdate", nil) end)
    hooksecurefunc(b, "UnlockHighlight", function(self) self.locked = false; wake() end)
    hooksecurefunc(b, "SetEnabled", function() paint(); wake() end)
    hooksecurefunc(b, "Enable", function() paint(); wake() end)
    hooksecurefunc(b, "Disable", function() paint(); wake() end)
    paint()
    b:SetText(label or "")
    if onClick then b:SetScript("OnClick", onClick) end
    return b
end

-- round on/off toggle (a ring that fills cyan when on)
local DOT = "Interface\\CHARACTERFRAME\\TempPortraitAlphaMask"
-- a pill with a crisp 1px edge: a solid pill in the edge colour with the fill pill 1px smaller on top
-- (a thin ring image shrunk to small sizes blurs; this never does). Fill colours should be opaque.
function ns.BorderPill(owner, layer, sub)
    local o = {}
    o.edge = ns.Pill(owner, "fill", layer or "BACKGROUND", sub or 0)
    o.fill = ns.Pill(owner, "fill", layer or "BACKGROUND", (sub or 0) + 1)
    function o:Follow(anchor) self.edge:Follow(anchor, 0, 0); self.fill:Follow(anchor, -1, -1); return self end
    function o:SetFill(r, g, b, a) self.fill:SetColor(r, g, b, a or 1) end
    function o:SetEdge(r, g, b, a) self.edge:SetColor(r, g, b, a or 1) end
    return o
end

-- sliding pill switch (left = off, right = on)
function ns.Switch(parent, w, h, onClick)
    w, h = w or 32, h or 16
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(w, h)
    local A, BD = ns.T.accent, ns.T.border
    local pill = ns.BorderPill(b, "BACKGROUND", 0):Follow(b)
    local tsz = h - 4
    local thumb = b:CreateTexture(nil, "OVERLAY")
    thumb:SetTexture(DOT); thumb:SetSize(tsz, tsz)
    thumb:SetVertexColor(1, 1, 1, 1)
    local amt, want = 0, 0
    local function paint(k)
        local pad = 2
        local x = math.floor(pad + (w - tsz - pad * 2) * k + 0.5)
        thumb:ClearAllPoints(); thumb:SetPoint("LEFT", b, "LEFT", x, 0)
        pill:SetFill(0.11 + (A[1] - 0.11) * k, 0.12 + (A[2] - 0.12) * k, 0.14 + (A[3] - 0.14) * k, 1)
        pill:SetEdge(BD[1] + (A[1] - BD[1]) * k, BD[2] + (A[2] - BD[2]) * k, BD[3] + (A[3] - BD[3]) * k, 1)
    end
    local drv = CreateFrame("Frame", nil, b)
    local function step(_, el)
        if amt ~= want then
            local s = (el or 0.016) / 0.14   -- 0.14s glide, eased out in both directions
            amt = want > amt and math.min(want, amt + s) or math.max(want, amt - s)
            local e = want == 1 and amt or (1 - amt)
            e = 1 - (1 - e) * (1 - e)
            paint(want == 1 and e or (1 - e))
        end
        if amt == want then drv:SetScript("OnUpdate", nil) end
    end
    function b:SetChecked(on, instant)
        self.checked = on and true or false
        want = self.checked and 1 or 0
        if instant then amt = want; paint(amt); drv:SetScript("OnUpdate", nil)
        else drv:SetScript("OnUpdate", step) end
    end
    b:SetScript("OnHide", function() amt = want; paint(amt); drv:SetScript("OnUpdate", nil) end)
    b._drv = drv
    b:SetChecked(false, true)
    if onClick then b:SetScript("OnClick", onClick) end
    return b
end

-- a 5-second toast with Undo (removing from the shopping list, clearing the plan)
local toast
local function toastTick(self)
    if not self._end then self:SetScript("OnUpdate", nil); return end
    local rem = self._end - (GetTime and GetTime() or 0)
    if rem <= 0 then
        self._end = nil; self._undo = nil; self:SetAlpha(1); self:Hide(); self:SetScript("OnUpdate", nil)
        return
    end
    if rem < 0.16 then
        self:SetAlpha(math.max(0, rem / 0.16))
    end
    self.bar:SetWidth(math.max(1, (self:GetWidth() - 2) * (rem / self._dur)))
end
function ns.ShowToast(msg, undoFn, duration, btnLabel)
    duration = duration or 5
    if not toast then
        toast = CreateFrame("Frame", "SupplylineToast", UIParent, "BackdropTemplate")
        toast:SetSize(280, 34)
        toast:SetFrameStrata("DIALOG")
        ns.SkinFrame(toast, { 0.03, 0.035, 0.045, 0.96 }, ns.T.border)
        ns.AddShadow(toast, 10)
        toast.text = toast:CreateFontString(nil, "OVERLAY")
        toast.text:SetFontObject(ns.font)
        toast.text:SetPoint("LEFT", 12, 1)
        toast.text:SetJustifyH("LEFT")
        toast.undo = ns.FlatButton(toast, "Undo", 54, 20, function()
            if toast._undo then local fn = toast._undo; toast._undo = nil; toast._end = nil; toast:Hide(); ns.PlayUISound("undo"); fn() end
        end, true)
        toast.undo:SetPoint("RIGHT", -8, 1)
        toast.track = toast:CreateTexture(nil, "BACKGROUND")
        toast.track:SetHeight(2); toast.track:SetPoint("BOTTOMLEFT", 1, 1); toast.track:SetPoint("BOTTOMRIGHT", -1, 1)
        toast.track:SetColorTexture(1, 1, 1, 0.08)
        toast.bar = toast:CreateTexture(nil, "OVERLAY")
        toast.bar:SetHeight(2); toast.bar:SetPoint("BOTTOMLEFT", 1, 1)
        toast.bar:SetColorTexture(ns.T.accent[1], ns.T.accent[2], ns.T.accent[3], 1)
    end
    toast._undo = undoFn
    toast._dur = duration
    toast._end = (GetTime and GetTime() or 0) + duration
    toast.text:SetText(msg or "")
    toast.undo:SetText(btnLabel or "Undo")
    toast.undo:SetShown(undoFn ~= nil)
    local tw = (toast.text:GetStringWidth() or 120) + (undoFn and 92 or 28)
    toast:SetWidth(math.max(220, math.min(420, tw)))
    toast:ClearAllPoints()
    local br = _G.SupplylineBrowser
    if br and br:IsShown() then
        toast:SetPoint("BOTTOM", br, "BOTTOM", 0, 14)
    else
        toast:SetPoint("BOTTOM", UIParent, "BOTTOM", 0, 60)
    end
    toast:SetScript("OnUpdate", toastTick)        -- runs only while the toast is up
    toast:SetAlpha(1)
    toast:Show()
    ns.AnimateOpen(toast)
    ns.PlayUISound("toast")
end

function ns.RoundCheck(parent, size, onClick)
    local b = CreateFrame("Button", nil, parent)
    size = size or 16
    b:SetSize(size, size)
    b.ring = b:CreateTexture(nil, "BACKGROUND"); b.ring:SetAllPoints(); b.ring:SetTexture(DOT)
    b.hole = b:CreateTexture(nil, "BORDER"); b.hole:SetPoint("TOPLEFT", 2, -2); b.hole:SetPoint("BOTTOMRIGHT", -2, 2); b.hole:SetTexture(DOT)
    b.hole:SetVertexColor(0.02, 0.02, 0.025, 1)
    b.dot = b:CreateTexture(nil, "ARTWORK"); b.dot:SetPoint("TOPLEFT", 4, -4); b.dot:SetPoint("BOTTOMRIGHT", -4, 4); b.dot:SetTexture(DOT)
    b.dot:SetVertexColor(ns.T.accent[1], ns.T.accent[2], ns.T.accent[3], 1)
    local hl = b:CreateTexture(nil, "HIGHLIGHT"); hl:SetAllPoints(); hl:SetTexture(DOT); hl:SetVertexColor(ns.T.accent[1], ns.T.accent[2], ns.T.accent[3], 0.25)
    function b:SetChecked(on)
        self.checked = on and true or false
        self.dot:SetShown(self.checked)
        local e = self.checked and ns.T.accent or ns.T.border
        self.ring:SetVertexColor(e[1], e[2], e[3], 1)
    end
    b:SetChecked(false)
    if onClick then b:SetScript("OnClick", onClick) end
    return b
end

-- a pill: two round caps and a stretched middle, so it stays a true pill at any width.
-- The middle reuses the centre column of the same circle, so its edge is exactly as thick as the caps'.
local PILL = { fill = "Interface\\AddOns\\Supplyline\\Media\\UI\\PillDisc", ring = "Interface\\AddOns\\Supplyline\\Media\\UI\\PillRing" }
function ns.Pill(owner, kind, layer, sub)
    local p = {}
    for i = 1, 3 do
        local t = owner:CreateTexture(nil, layer or "BACKGROUND", nil, sub or 0)
        t:SetTexture(PILL[kind] or PILL.fill)
        p[i] = t
    end
    p[1]:SetTexCoord(0, 0.5, 0, 1); p[2]:SetTexCoord(0.49, 0.51, 0, 1); p[3]:SetTexCoord(0.5, 1, 0, 1)
    -- wrap `anchor`, grown outward by ox / oy
    function p:Place(anchor, ox, oy)
        ox, oy = ox or 0, oy or 0
        local w, h = (anchor:GetWidth() or 0) + 2 * ox, (anchor:GetHeight() or 0) + 2 * oy
        local cap = math.max(1, math.floor(math.min(h, w) / 2 + 0.5))   -- whole pixels, so the caps meet the middle cleanly
        self[1]:ClearAllPoints(); self[1]:SetPoint("TOPLEFT", anchor, "TOPLEFT", -ox, oy); self[1]:SetPoint("BOTTOMLEFT", anchor, "BOTTOMLEFT", -ox, -oy); self[1]:SetWidth(cap)
        self[3]:ClearAllPoints(); self[3]:SetPoint("TOPRIGHT", anchor, "TOPRIGHT", ox, oy); self[3]:SetPoint("BOTTOMRIGHT", anchor, "BOTTOMRIGHT", ox, -oy); self[3]:SetWidth(cap)
        self[2]:ClearAllPoints(); self[2]:SetPoint("TOPLEFT", self[1], "TOPRIGHT"); self[2]:SetPoint("BOTTOMRIGHT", self[3], "BOTTOMLEFT")
    end
    -- keep it wrapped around `anchor` whenever that resizes (list rows are sized after they're made)
    function p:Follow(anchor, ox, oy)
        self:Place(anchor, ox, oy)
        anchor:HookScript("OnSizeChanged", function() self:Place(anchor, ox, oy) end)
        return self
    end
    function p:SetShown(on) for i = 1, 3 do self[i]:SetShown(on) end end
    function p:Show() self:SetShown(true) end
    function p:Hide() self:SetShown(false) end
    function p:IsShown() return self[1]:IsShown() end
    function p:SetColor(r, g, b, a) for i = 1, 3 do self[i]:SetVertexColor(r, g, b, a or 1) end end
    function p:SetAlpha(a) for i = 1, 3 do self[i]:SetAlpha(a) end end
    return p
end

-- a soft tick when the mouse lands on a tab, card or button (/sl sound, or the speaker by the scale slider)
local lastTick = 0
function ns.HoverSound()
    if not SupplylineDB or SupplylineDB.hoverSound == false or not PlaySound then return end
    local now = GetTime and GetTime() or 0
    if now - lastTick < 0.06 then return end
    lastTick = now
    local kit = (SOUNDKIT and SOUNDKIT.U_CHAT_SCROLL_BUTTON) or 1115
    pcall(PlaySound, kit, "SFX")
end

-- semantic UI sound cues (gated by the same /sl sound preference)
local lastPinTick = 0
function ns.PlayUISound(kind)
    if not SupplylineDB or SupplylineDB.hoverSound == false or not PlaySound then return end
    if kind == "pin" then
        local now = GetTime and GetTime() or 0
        if now - lastPinTick < 0.06 then return end
        lastPinTick = now
    end
    local SK = SOUNDKIT or {}
    local map = {
        tab      = SK.IG_MAINMENU_OPTION_CHECKBOX_ON or 856,
        open     = SK.IG_CHARACTER_INFO_OPEN or 839,
        close    = SK.IG_CHARACTER_INFO_CLOSE or 840,
        waypoint = SK.IG_QUEST_LOG_OPEN or 844,
        step     = SK.U_CHAT_SCROLL_BUTTON or 1115,
        complete = SK.IG_QUEST_COMPLETE or 878,
        toast    = SK.UI_BNET_TOAST or SK.IG_ABILITY_PAGE_TURN or 851,
        undo     = SK.IG_MAINMENU_OPTION or 850,
        pin      = SK.IG_MINIMAP_ZOOM_IN or 824,
    }
    local kit = map[kind]
    if kit then pcall(PlaySound, kit, "SFX") end
end

-- tab (Cartographer style): plain words on the header strip. The selected tab is bright white over a
-- floating cyan bar (drawn by its window, or by the tab itself unless hideOwnLine is set); the others
-- are muted grey, and on hover brighten and show a faint 1px cyan underline.
local TAB_ON   = { 0.95, 0.97, 0.99 }   -- selected
local TAB_OFF  = { 0.60, 0.64, 0.70 }   -- at rest
local TAB_HOV  = { 0.90, 0.95, 0.99 }   -- hovered
function ns.Tab(parent, label, onClick)
    local A = ns.T.accent
    local b = CreateFrame("Button", nil, parent)
    local baseLevel = (parent:GetFrameLevel() or 1) + 2
    b:SetFrameLevel(baseLevel)
    local fs = b:CreateFontString(nil, "OVERLAY"); fs:SetFontObject(ns.fontBig); fs:SetPoint("CENTER", 0, 1)
    b:SetFontString(fs)
    b:SetText(label)
    b:SetSize(math.max(40, (fs:GetStringWidth() or 40) + 22), 24)
    fs:SetTextColor(TAB_OFF[1], TAB_OFF[2], TAB_OFF[3])

    -- the selected tab's own bar (windows with a gliding bar set hideOwnLine and draw their own)
    local line = b:CreateTexture(nil, "ARTWORK", nil, 2); line:SetHeight(2)
    line:SetPoint("BOTTOMLEFT", 10, 0); line:SetPoint("BOTTOMRIGHT", -10, 0)
    line:SetColorTexture(A[1], A[2], A[3], 1); line:SetAlpha(0)
    -- hover underline for tabs that aren't selected: 1px, muted cyan
    local hov = b:CreateTexture(nil, "ARTWORK", nil, 1); hov:SetHeight(1)
    hov:SetPoint("BOTTOMLEFT", 10, 0); hov:SetPoint("BOTTOMRIGHT", -10, 0)
    hov:SetColorTexture(0, 0.81, 1, 0.30); hov:SetAlpha(0)

    local amt = 0
    local function paint(k)
        b:SetFrameLevel(k > 0.02 and (baseLevel + 10) or baseLevel)
        line:SetAlpha((b.selected and not b.hideOwnLine) and 1 or 0)
        if b.selected then
            hov:SetAlpha(0)
            fs:SetTextColor(TAB_ON[1], TAB_ON[2], TAB_ON[3], 1)
        else
            hov:SetAlpha(k)
            fs:SetTextColor(TAB_OFF[1] + (TAB_HOV[1] - TAB_OFF[1]) * k, TAB_OFF[2] + (TAB_HOV[2] - TAB_OFF[2]) * k,
                TAB_OFF[3] + (TAB_HOV[3] - TAB_OFF[3]) * k, 1)
        end
    end

    local drv = CreateFrame("Frame", nil, b)
    local function step(_, el)
        local want = b:IsMouseOver() and 1 or 0
        if amt ~= want then
            local s = (el or 0.016) / 0.10
            amt = want > amt and math.min(want, amt + s) or math.max(want, amt - s)
            paint(amt * (2 - amt))
        end
        if amt == want then drv:SetScript("OnUpdate", nil) end
    end
    local function wake() drv:SetScript("OnUpdate", step) end
    b:SetScript("OnEnter", function() ns.HoverSound(); wake() end)
    b:SetScript("OnLeave", wake)
    b:SetScript("OnHide", function() amt = 0; paint(0); drv:SetScript("OnUpdate", nil) end)
    hooksecurefunc(b, "SetScript", function(self, name)
        if name == "OnEnter" or name == "OnLeave" or name == "OnHide" then self:HookScript(name, wake) end
    end)
    hooksecurefunc(b, "LockHighlight", function() b.selected = true; paint(amt * (2 - amt)) end)
    hooksecurefunc(b, "UnlockHighlight", function() b.selected = false; paint(amt * (2 - amt)) end)
    paint(0)
    if onClick then b:SetScript("OnClick", onClick) end
    return b
end

-- Teacin 3.210 symbols (✓ ✕ ▸ ↺ ...) when Teacin is the active font; a plain fallback otherwise
function ns.Sym(glyph, fallback)
    local path = ns.font and ns.font:GetFont()
    if type(path) == "string" and path:lower():find("teacin", 1, true) then return glyph end
    return fallback
end

-- small close button
function ns.CloseButton(parent, onClick)
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(18, 18)
    local fs = b:CreateFontString(nil, "OVERLAY"); fs:SetFontObject(ns.fontBig); fs:SetPoint("CENTER"); fs:SetText("X")   -- plain X: no missing-glyph box on older fonts
    fs:SetTextColor(ns.T.dim[1], ns.T.dim[2], ns.T.dim[3])
    b:SetScript("OnEnter", function() fs:SetTextColor(ns.T.accent[1], ns.T.accent[2], ns.T.accent[3]) end)
    b:SetScript("OnLeave", function() fs:SetTextColor(ns.T.dim[1], ns.T.dim[2], ns.T.dim[3]) end)
    b:SetScript("OnClick", onClick or function() parent:Hide() end)
    return b
end

-- restyle a Blizzard edit box (InputBoxTemplate / SearchBoxTemplate) to the flat look
function ns.SkinEditBox(eb)
    for _, k in ipairs({ "Left", "Middle", "Right", "Mid" }) do local r = eb[k]; if type(r) == "table" and r.SetAlpha then r:SetAlpha(0) end end
    local bgf = CreateFrame("Frame", nil, eb, "BackdropTemplate")
    bgf:SetPoint("TOPLEFT", -5, 1); bgf:SetPoint("BOTTOMRIGHT", 1, -1)
    bgf:SetFrameLevel(math.max(0, eb:GetFrameLevel() - 1))
    ns.SkinFrame(bgf, ns.T.panel, ns.T.border)
    eb:HookScript("OnEditFocusGained", function() bgf:SetBackdropBorderColor(ns.T.accent[1], ns.T.accent[2], ns.T.accent[3], 1) end)
    eb:HookScript("OnEditFocusLost", function() local e = ns.T.border; bgf:SetBackdropBorderColor(e[1], e[2], e[3], 1) end)
    if eb.SetTextColor then eb:SetTextColor(ns.T.text[1], ns.T.text[2], ns.T.text[3]) end
end

-- underline search: no box, a cyan underline as its edge, big cyan magnifier, white "Search".
-- On hover (or while typing) the underline thickens and brightens and the magnifier grows a touch.
function ns.SearchBubble(eb)
    for _, k in ipairs({ "Left", "Middle", "Right", "Mid" }) do local r = eb[k]; if type(r) == "table" and r.SetAlpha then r:SetAlpha(0) end end
    local h = eb:GetHeight()
    local A = ns.T.accent
    local line = eb:CreateTexture(nil, "BORDER")
    line:SetPoint("BOTTOMLEFT", 0, 0); line:SetPoint("BOTTOMRIGHT", 0, 0)
    line:SetColorTexture(A[1], A[2], A[3], 1)
    local glow = eb:CreateTexture(nil, "BACKGROUND")      -- soft cyan wash rising from the line
    glow:SetPoint("BOTTOMLEFT", 0, 0); glow:SetPoint("BOTTOMRIGHT", 0, 0); glow:SetHeight(h * 0.6)
    glow:SetTexture("Interface\\AddOns\\Supplyline\\Media\\UI\\ShadeV")   -- baked fade: strongest at the line
    glow:SetVertexColor(A[1], A[2], A[3], 0.12)

    -- focus ring: a soft cyan outline round the whole field, shown only while you type in it.
    -- Nine-sliced so its rounded corners stay round at any width; the stroke sits 12-15px in from
    -- the texture's edge, so the ring is the field grown 15px each way.
    local ring = eb:CreateTexture(nil, "BACKGROUND", nil, -1)
    ring:SetTexture("Interface\\AddOns\\Supplyline\\Media\\UI\\SearchGlow")
    ring:SetPoint("TOPLEFT", -15, 15); ring:SetPoint("BOTTOMRIGHT", 15, -15)
    if ring.SetTextureSliceMargins then
        ring:SetTextureSliceMargins(28, 28, 28, 28)
        if ring.SetTextureSliceMode then ring:SetTextureSliceMode(0) end   -- 0 = stretched middles
    end
    ring:SetAlpha(0)
    eb.focusRing = ring

    local icon = eb:CreateTexture(nil, "OVERLAY")
    icon:SetTexture("Interface\\AddOns\\Supplyline\\Media\\UI\\Search")
    icon:SetPoint("LEFT", 2, 0)
    local DIM = ns.T.dim
    icon:SetVertexColor(DIM[1], DIM[2], DIM[3], 1)
    eb.bigIcon = icon
    local iconSize = h * 0.62
    icon:SetSize(iconSize, iconSize)
    if type(eb.searchIcon) == "table" then eb.searchIcon:SetAlpha(0) end
    eb:SetTextInsets(iconSize + 10, 22, 0, 0)
    if type(eb.Instructions) == "table" then
        eb.Instructions:SetText("Search")
        eb.Instructions:SetFontObject(ns.fontBig)
        eb.Instructions:SetTextColor(1, 1, 1, 0.9)
        eb.Instructions:ClearAllPoints()
        eb.Instructions:SetPoint("LEFT", icon, "RIGHT", 8, 0)
    end
    if eb.SetFontObject then eb:SetFontObject(ns.fontBig) end
    if eb.SetTextColor then eb:SetTextColor(1, 1, 1) end
    if type(eb.clearButton) == "table" then eb.clearButton:ClearAllPoints(); eb.clearButton:SetPoint("RIGHT", -2, 0) end

    local p, DUR = 0, 0.15
    local fp = 0   -- focus only: the ring and the magnifier's colour (hovering alone doesn't light them)
    local function backOut(x) local c = 2.2; x = x - 1; return 1 + (c + 1) * x * x * x + c * x * x end
    -- the same springy pop as before: the field swells outward a few pixels with a little overshoot,
    -- the underline thickens and brightens, a cyan wash rises and the magnifier grows
    local function apply(k, q)
        local sw = 4 * k
        line:ClearAllPoints(); line:SetPoint("BOTTOMLEFT", -sw, -k); line:SetPoint("BOTTOMRIGHT", sw, -k)
        glow:ClearAllPoints(); glow:SetPoint("BOTTOMLEFT", -sw, -k); glow:SetPoint("BOTTOMRIGHT", sw, -k)
        glow:SetHeight(h * (0.6 + 0.25 * k))
        line:SetHeight(1 + k)
        line:SetAlpha(0.55 + 0.45 * q)
        glow:SetAlpha(q)
        icon:SetSize(iconSize * (1 + 0.18 * k), iconSize * (1 + 0.18 * k))
    end
    local drv = CreateFrame("Frame", nil, eb)
    local function paintFocus(k)
        local e = k * (2 - k)
        ring:SetAlpha(0.85 * e)
        icon:SetVertexColor(DIM[1] + (A[1] - DIM[1]) * e, DIM[2] + (A[2] - DIM[2]) * e, DIM[3] + (A[3] - DIM[3]) * e, 1)
    end
    local function stepBubble(_, el)
        local up = eb:IsMouseOver() or eb:HasFocus()
        local np = math.max(0, math.min(1, p + (up and 1 or -1) * (el or 0.016) / DUR))
        if np ~= p then
            p = np
            apply(up and backOut(p) or (p * p * (3 - 2 * p)), p)
        end
        local fo = eb:HasFocus() and true or false
        local nf = math.max(0, math.min(1, fp + (fo and 1 or -1) * (el or 0.016) / DUR))
        if nf ~= fp then fp = nf; paintFocus(fp) end
        local settledP = (up and p >= 1) or (not up and p <= 0)
        local settledF = (fo and fp >= 1) or (not fo and fp <= 0)
        if settledP and settledF then drv:SetScript("OnUpdate", nil) end
    end
    local function wakeBubble() drv:SetScript("OnUpdate", stepBubble) end
    eb:HookScript("OnEnter", wakeBubble)
    eb:HookScript("OnLeave", wakeBubble)
    eb:HookScript("OnEditFocusGained", wakeBubble)
    eb:HookScript("OnEditFocusLost", wakeBubble)
    eb:HookScript("OnShow", wakeBubble)
    apply(0, 0); paintFocus(0)
end

-- every overlay piece of a classic zone map (explored or not), drawn over the base map art so
-- the whole zone shows with no fog. `pool` keeps the textures for reuse; returns how many were used.
local function pow2(n) local p = 16; while p < n do p = p * 2 end; return p end
function ns.DrawMapOverlays(canvas, pool, mapID, W, H, layerW, layerH, alpha, sublevel)
    local used = 0
    local ov = ns.Data.overlays and ns.Data.overlays[mapID]
    if ov then
        local sx, sy = W / (layerW or 1002), H / (layerH or 668)
        local folder = "Interface\\WorldMap\\" .. ov[1] .. "\\"
        for _, spec in ipairs(ov[2]) do
            local name, w, h, x, y = spec:match("^([^:]+):(%d+):(%d+):(%d+):(%d+)")
            w, h, x, y = tonumber(w), tonumber(h), tonumber(x), tonumber(y)
            if name and w then
                local nw, nh = math.ceil(w / 256), math.ceil(h / 256)
                for j = 1, nh do
                    local ph = (j < nh) and 256 or (h - 256 * (nh - 1))
                    local fh = pow2(ph)
                    for k = 1, nw do
                        local pw = (k < nw) and 256 or (w - 256 * (nw - 1))
                        local fw = pow2(pw)
                        used = used + 1
                        local t = pool[used]
                        if not t then t = canvas:CreateTexture(nil, "BACKGROUND", nil, sublevel or 1); pool[used] = t end
                        t:ClearAllPoints()
                        t:SetTexture(folder .. name .. ((j - 1) * nw + k))
                        t:SetTexCoord(0, pw / fw, 0, ph / fh)
                        t:SetSize(pw * sx, ph * sy)
                        t:SetPoint("TOPLEFT", canvas, "TOPLEFT", (x + 256 * (k - 1)) * sx, -(y + 256 * (j - 1)) * sy)
                        t:SetAlpha(alpha or 1)
                        t:Show()
                    end
                end
            end
        end
    end
    for i = used + 1, #pool do pool[i]:Hide() end
    return used
end

-- the kind of a source ("farm", "train" ... map onto the five pin kinds) and its symbol, drawn inside
-- the round pins so the kinds differ by shape as well as colour:
-- gather = triangle, drops = cross, skinning = diamond, vendors/trainers = coin, fishing = waves
function ns.PinKind(key)
    if key == "farm" then return "mobs" end
    if key == "train" or key == "quest" or key == "favor" then return "vend" end
    if key == "nodes" or key == "mobs" or key == "skin" or key == "vend" or key == "fish" then return key end
    return "nodes"
end
-- ore and herb nodes share the Gather ring, colour and filter, but each has its own icon
function ns.MarkerKey(key)
    if key == "ore" or key == "mine" then return "mine" end   -- pickaxe (Media\\Markers\\Sym_mine, Key_mine)
    if key == "herb" then return "herb" end                    -- twin sprout (Media\\Markers\\Sym_herb, Key_herb)
    return ns.PinKind(key)
end
-- the gathering marker for an item: "mine" for ore, "herb" for herbs, "nodes" if it comes from both
function ns.ItemGatherKey(itemID)
    local src = ns.Data.src and ns.Data.src[itemID]
    if not (src and src.nodes and #src.nodes > 0) then return nil end
    local ore, herb
    for _, n in ipairs(src.nodes) do
        if n[2] == "ore" then ore = true elseif n[2] == "herb" then herb = true end
    end
    if ore and not herb then return "mine" elseif herb and not ore then return "herb" end
    return "nodes"
end

-- the main source marker for an item, for small icons beside its name
function ns.ItemSourceKey(itemID)
    local g = ns.ItemGatherKey(itemID)
    if g then return g end
    local src = ns.Data.src and ns.Data.src[itemID]
    if not src then return nil end
    if src.vend and #src.vend > 0 then return "vend" end
    if src.fish and #src.fish > 0 then return "fish" end
    -- drops or skinning: whichever gives the better chance (leather is skinned, cloth drops)
    local function best(list) local b = 0; for _, m in ipairs(list or {}) do if (m[2] or 0) > b then b = m[2] end end; return b end
    local bm, bs = best(src.mobs), best(src.skin)
    if bs > 0 and bs >= bm then return "skin" end
    if bm > 0 then return "mobs" end
    if bs > 0 then return "skin" end
    return nil
end

function ns.PinSymbol(key) return "Interface\\AddOns\\Supplyline\\Media\\Markers\\Sym_" .. ns.MarkerKey(key) end
function ns.PinRing(key) return "Interface\\AddOns\\Supplyline\\Media\\Markers\\Ring_" .. ns.PinKind(key) end

-- a cyan 1px strip, e.g. under a title bar
function ns.AccentLine(parent, layer)
    local t = parent:CreateTexture(nil, layer or "ARTWORK")
    t:SetColorTexture(ns.T.accent[1], ns.T.accent[2], ns.T.accent[3], 0.85)
    t:SetHeight(1)
    return t
end

----------------------------------------------------------------------------------------------------
-- Waypoints and map
----------------------------------------------------------------------------------------------------
-- every waypoint drops its pin on the browser map (when that zone shows there)
local function dropPin(mapID, x, y)
    if ns.MiniMap and ns.MiniMap.DropAt then ns.MiniMap:DropAt(mapID, x, y) end
end
function ns.SetWaypoint(mapID, x, y, title)
    if TomTom and TomTom.AddWaypoint then
        TomTom:AddWaypoint(mapID, x, y, { title = title, persistent = false })
        ns.PlayUISound("waypoint")
        dropPin(mapID, x, y)
        return true
    end
    if C_Map and C_Map.CanSetUserWaypointOnMap and C_Map.CanSetUserWaypointOnMap(mapID) and UiMapPoint then
        C_Map.SetUserWaypoint(UiMapPoint.CreateFromCoordinates(mapID, x, y))
        if C_SuperTrack and C_SuperTrack.SetSuperTrackedUserWaypoint then C_SuperTrack.SetSuperTrackedUserWaypoint(true) end
        ns.PlayUISound("waypoint")
        ns.Print(string.format("Waypoint: %s %.1f, %.1f (%s)", title or "", x * 100, y * 100, ns.ZoneName(mapID)))
        dropPin(mapID, x, y)
        return true
    end
    ns.Print("Can't place a waypoint on that map.")
    return false
end

function ns.OpenMap(mapID)
    if not WorldMapFrame then return end
    if not WorldMapFrame:IsShown() then
        if ToggleWorldMap then ToggleWorldMap() else ShowUIPanel(WorldMapFrame) end
    end
    if mapID then WorldMapFrame:SetMapID(mapID) end
end

-- nearest point of a spawns table ({[map] = packed}) to the player, else the first point
function ns.NearestPoint(spawns)
    if not spawns then return nil end
    local pmap = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player")
    local ppos = pmap and C_Map.GetPlayerMapPosition and C_Map.GetPlayerMapPosition(pmap, "player")
    if pmap and spawns[pmap] and ppos then
        local px, py = ppos:GetXY()
        local best, bd
        for _, p in ipairs(ns.DecodePoints(spawns[pmap])) do
            local dx, dy = p[1] - px, p[2] - py
            local dd = dx * dx + dy * dy
            if not bd or dd < bd then best, bd = p, dd end
        end
        if best then return pmap, best[1], best[2] end
    end
    for map, packed in pairs(spawns) do
        local pts = ns.DecodePoints(packed)
        if pts[1] then return map, pts[1][1], pts[1][2] end
    end
end

----------------------------------------------------------------------------------------------------
-- Shopping list API (UI lives in Tracker.lua)
----------------------------------------------------------------------------------------------------
ns.callbacks = {}
function ns.On(event, fn) ns.callbacks[event] = ns.callbacks[event] or {}; table.insert(ns.callbacks[event], fn) end
function ns.Fire(event, ...)
    for _, fn in ipairs(ns.callbacks[event] or {}) do
        local ok, err = pcall(fn, ...)
        if not ok then geterrorhandler()(err) end
    end
end

-- several list changes in a row (a whole recipe's reagents) refresh the windows once, on the next frame
local listPending = false
local function listChanged()
    if listPending then return end
    listPending = true
    local run = function() listPending = false; ns.Fire("LIST_CHANGED") end
    if C_Timer and C_Timer.After then C_Timer.After(0, run) else run() end
end
ns.ListChanged = listChanged

function ns.AddToList(itemID, qty)
    if not itemID then return end
    qty = math.max(1, math.floor(tonumber(qty) or 1))
    local list = SupplylineDB.list
    list[itemID] = (list[itemID] or 0) + qty
    listChanged()
end

function ns.SetListQty(itemID, qty)
    qty = math.floor(tonumber(qty) or 0)
    SupplylineDB.list[itemID] = qty > 0 and qty or nil
    listChanged()
end

function ns.RemoveFromList(itemID)
    local prev = SupplylineDB.list[itemID]
    SupplylineDB.list[itemID] = nil
    listChanged()
    if prev then
        ns.ShowToast("Removed " .. ns.ItemName(itemID), function()
            ns.SetListQty(itemID, prev)
        end, 5)
    end
end

function ns.AddRecipe(spellID, crafts)
    local r = ns.Data.recipes and ns.Data.recipes[spellID]
    if not r then return end
    crafts = math.max(1, math.floor(tonumber(crafts) or 1))
    local reag = r[5]
    for i = 1, #reag, 2 do
        ns.AddToList(reag[i], reag[i + 1] * crafts)
    end
    ns.Print(string.format("Added reagents for %dx %s.", crafts, r[1]))
end

----------------------------------------------------------------------------------------------------
-- Slash commands, compartment, init
----------------------------------------------------------------------------------------------------
local function itemFromArg(arg)
    if not arg or arg == "" then return nil end
    local id = tonumber(arg) or tonumber(arg:match("item:(%d+)"))
    if id then return id end
    local needle = arg:lower()
    for iid, it in pairs(ns.Data.items) do
        if it[1]:lower() == needle then return iid end
    end
end

local HELP = {
    "/sl - open or close the browser",
    "/sl list - show or hide the shopping list",
    "/sl add <item link | id | name> [qty] - add to the shopping list",
    "/sl clear - empty the shopping list",
    "/sl pins - turn map pins on or off",
    "/sl learn - turn loot recording on or off",
    "/sl external - show or hide GatherMate2 / ForeverGather saved spots",
    "/sl font <path> | reset - font file for the addon (Teacin via LibSharedMedia is used by default)",
    "/sl size <8-20> - font size",
    "/sl route - show or hide the farming route window",
    "/sl welcome - the welcome window   /sl tour - a guided tour of every feature",
    "/sl minimap - show or hide the minimap button",
    "/sl sound - turn Supplyline's sounds on or off",
    "/sl skills - recipe skill levels corrected to match your game (/sl skills scan to check them all again)",
    "/sl route <item link | id | name> - start a route for an ore, herb or fish in its best zone",
    "/sl route stop | skip | reverse | nearest | reset - control the active route (reset = new session)",
    "/sl route scan - scan reagent prices at the auction house (or use the button there)",
    "/sl next - skip to the next route node (also a key binding under Supplyline)",
    "/sl cb - turn the colorblind-safe pin colours on or off",
    "/sl export - copy your learned spawn spots",
    "/sl find - open Quick-Jump search",
    "Ctrl+Alt-click an ore or herb in your bags to start its farming route",
}

SLASH_SUPPLYLINE1 = "/sl"

-- colorblind / high-contrast pin palette toggle
local STD_PALETTE = {
    nodes   = { 0.133, 0.773, 0.369 },
    mine    = { 0.133, 0.773, 0.369 },
    herb    = { 0.133, 0.773, 0.369 },
    mobs    = { 0.937, 0.267, 0.267 },
    skin    = { 0.976, 0.451, 0.086 },
    vend    = { 0.961, 0.620, 0.043 },
    fish    = { 0.231, 0.510, 0.965 },
    learned = { 0.80,  0.40,  1.00  },
}
local CB_PALETTE = {
    nodes   = { 0.180, 0.769, 0.627 },  -- blue-green #2EC4A0 (apart from fishing blue and the #00CFFF accent)
    mine    = { 0.180, 0.769, 0.627 },
    herb    = { 0.180, 0.769, 0.627 },
    mobs    = { 1.000, 0.420, 0.208 },  -- vivid vermilion
    skin    = { 0.980, 0.800, 0.082 },  -- bright yellow
    vend    = { 0.910, 0.475, 0.976 },  -- magenta
    fish    = { 0.376, 0.647, 0.980 },  -- sky blue
    learned = { 0.85,  0.55,  1.00  },
}
function ns.ApplyPinPalette()
    if not ns.PIN_COLOR then return end
    local src = (SupplylineDB and SupplylineDB.pins and SupplylineDB.pins.colorblind) and CB_PALETTE or STD_PALETTE
    for k, v in pairs(src) do
        ns.PIN_COLOR[k] = { v[1], v[2], v[3] }
    end
    if ns.Route and ns.Route.SyncPalette then ns.Route.SyncPalette() end
    ns.Fire("PINS_CHANGED")
    ns.Fire("PALETTE_CHANGED")
    if ns.MiniMap and ns.MiniMap.frame and ns.MiniMap.frame:IsShown() then ns.MiniMap:Redraw() end
end
ns.On("LOGIN", function() ns.ApplyPinPalette() end)

-- copyable text modal (e.g. /sl export)
local copyBox
function ns.ShowCopyBox(titleText, bodyText)
    if not copyBox then
        copyBox = CreateFrame("Frame", "SupplylineCopyBox", UIParent, "BackdropTemplate")
        copyBox:SetSize(480, 320)
        copyBox:SetPoint("CENTER")
        copyBox:SetFrameStrata("DIALOG")
        copyBox:SetMovable(true); copyBox:EnableMouse(true); copyBox:RegisterForDrag("LeftButton")
        copyBox:SetScript("OnDragStart", copyBox.StartMoving)
        copyBox:SetScript("OnDragStop", copyBox.StopMovingOrSizing)
        ns.SkinFrame(copyBox, ns.T.bg, ns.T.border)
        ns.AddShadow(copyBox, 12)
        copyBox.title = copyBox:CreateFontString(nil, "OVERLAY")
        copyBox.title:SetFontObject(ns.fontBig); copyBox.title:SetPoint("TOPLEFT", 14, -12)
        local close = ns.CloseButton(copyBox, function() copyBox:Hide() end)
        close:SetPoint("TOPRIGHT", -8, -8)
        local sf = CreateFrame("ScrollFrame", nil, copyBox)
        sf:SetPoint("TOPLEFT", 14, -40); sf:SetPoint("BOTTOMRIGHT", -14, 42)
        local eb = CreateFrame("EditBox", nil, sf)
        eb:SetMultiLine(true); eb:SetAutoFocus(false); eb:SetFontObject(ns.font)
        eb:SetWidth(430); eb:SetHeight(230)
        eb:SetScript("OnEscapePressed", function() copyBox:Hide() end)
        eb:SetScript("OnCursorChanged", function(_, _, y, _, h)
            local top, view = sf:GetVerticalScroll(), sf:GetHeight()
            if -y < top then sf:SetVerticalScroll(-y)
            elseif -y + h > top + view then sf:SetVerticalScroll(math.max(0, -y + h - view)) end
        end)
        sf:EnableMouseWheel(true)
        sf:SetScript("OnMouseWheel", function(self, d)
            local maxS = self:GetVerticalScrollRange() or 0
            self:SetVerticalScroll(math.max(0, math.min(maxS, self:GetVerticalScroll() - d * 40)))
        end)
        sf:SetScrollChild(eb)
        copyBox.eb = eb
        local sel = ns.FlatButton(copyBox, "Select All", 96, 24, function()
            copyBox.eb:SetFocus(); copyBox.eb:HighlightText()
        end, true)
        sel:SetPoint("BOTTOMLEFT", 14, 10)
    end
    copyBox.title:SetText(titleText or "Copy")
    copyBox.eb:SetText(bodyText or "")
    copyBox:Show()
    ns.AnimateOpen(copyBox)
    copyBox.eb:SetFocus()
    copyBox.eb:HighlightText()
end

-- keybinding globals
BINDING_HEADER_SUPPLYLINE = "Supplyline"
BINDING_NAME_SUPPLYLINE_NEXT_NODE = "Next / Skip Route Node"
BINDING_NAME_SUPPLYLINE_REVERSE_ROUTE = "Reverse Route Direction"
function Supplyline_NextNode()
    if ns.Route and ns.Route.active then ns.Route.Advance() end
end

-- Quick-Jump search modal (/sl find or keybind)
local qj
-- recent lookups and routes for Quick-Jump (last 5 items or zones, newest first)
function ns.RecordRecent(kind, id)
    if not (SupplylineDB and id) then return end
    local rec = SupplylineDB.recentJump
    if type(rec) ~= "table" then rec = {}; SupplylineDB.recentJump = rec end
    local entry = (kind == "zone") and { mapID = id } or { itemID = id }
    for i = #rec, 1, -1 do
        local r = rec[i]
        if (entry.itemID and r.itemID == entry.itemID) or (entry.mapID and r.mapID == entry.mapID) then
            table.remove(rec, i)
        end
    end
    table.insert(rec, 1, entry)
    while #rec > 5 do table.remove(rec) end
end

function ns.ShowQuickJump()
    if not qj then
        qj = CreateFrame("Frame", "SupplylineQuickJump", UIParent, "BackdropTemplate")
        qj:SetSize(440, 344)
        qj:SetPoint("TOP", UIParent, "CENTER", 0, 252)   -- its top stays put as the results grow or shrink
        qj:SetFrameStrata("DIALOG")
        qj:SetMovable(true); qj:EnableMouse(true); qj:RegisterForDrag("LeftButton")
        qj:SetScript("OnDragStart", qj.StartMoving)
        qj:SetScript("OnDragStop", qj.StopMovingOrSizing)
        ns.SkinFrame(qj, { 0.03, 0.035, 0.045, 0.96 }, ns.T.accent)
        ns.AddShadow(qj, 14)

        local title = qj:CreateFontString(nil, "OVERLAY")
        title:SetFontObject(ns.fontBig); title:SetPoint("TOPLEFT", 14, -12)
        title:SetText("Quick-Jump Search")
        local close = ns.CloseButton(qj, function() qj:Hide() end)
        close:SetPoint("TOPRIGHT", -8, -8)

        local sb = CreateFrame("EditBox", nil, qj, "SearchBoxTemplate")
        sb:SetSize(412, 30); sb:SetPoint("TOPLEFT", 14, -38)
        ns.SearchBubble(sb)
        sb:SetScript("OnTextChanged", function(self)
            if SearchBoxTemplate_OnTextChanged then SearchBoxTemplate_OnTextChanged(self) end
            qj.Filter(self:GetText())
        end)
        qj.eb = sb

        qj.hint = qj:CreateFontString(nil, "OVERLAY")
        qj.hint:SetFontObject(ns.font)
        qj.hint:SetPoint("TOPLEFT", 16, -74)
        qj.hint:SetPoint("RIGHT", -16, 0)
        qj.hint:SetJustifyH("LEFT")

        -- grouped results: muted uppercase section headers (RECENT, REAGENTS, RECIPES, ZONES / ROUTES) over
        -- the rows; one cyan bar glides to the row picked with Up/Down (0.09s, then the driver stops)
        local ROW_H, HEAD_H, TOP, MAX_ROWS = 26, 18, -96, 10
        qj.rows, qj.heads, qj.sel, qj.count, qj.pick = {}, {}, 0, 0, {}
        qj.selBar = CreateFrame("Frame", nil, qj)
        qj.selBar:SetFrameLevel(qj:GetFrameLevel() + 1)
        qj.selBar:SetSize(412, ROW_H)
        qj.selBar.pill = ns.BorderPill(qj.selBar, "BACKGROUND", 0):Follow(qj.selBar)
        qj.selBar.pill:SetFill(ns.T.accent[1], ns.T.accent[2], ns.T.accent[3], 0.13)
        qj.selBar.pill:SetEdge(ns.T.accent[1], ns.T.accent[2], ns.T.accent[3], 0.85)
        qj.selBar:Hide()
        local glide = { y = nil, from = 0, to = 0, k = 1 }
        local glideDrv = CreateFrame("Frame", nil, qj)
        qj.glideDrv = glideDrv
        local function placeBar(y) qj.selBar:ClearAllPoints(); qj.selBar:SetPoint("TOPLEFT", qj, "TOPLEFT", 14, math.floor(y + 0.5)) end
        glideDrv:SetScript("OnHide", function(self) self:SetScript("OnUpdate", nil) end)
        local function updateSel(instant)
            local r = qj.pick[qj.sel]
            if not (r and r:IsShown()) then qj.selBar:Hide(); glideDrv:SetScript("OnUpdate", nil); return end
            local ty = r.y
            if instant or not qj.selBar:IsShown() or glide.y == nil or not qj:IsVisible() then
                glide.y, glide.k = ty, 1; placeBar(ty); qj.selBar:Show(); glideDrv:SetScript("OnUpdate", nil); return
            end
            glide.from, glide.to, glide.k = glide.y, ty, 0
            glideDrv:SetScript("OnUpdate", function(self, el)
                glide.k = math.min(1, glide.k + (el or 0.016) / 0.09)
                local e = 1 - (1 - glide.k) ^ 3
                glide.y = glide.from + (glide.to - glide.from) * e
                placeBar(glide.y)
                if glide.k >= 1 then self:SetScript("OnUpdate", nil) end
            end)
        end
        qj.UpdateSel = updateSel
        local function getHead(i)
            local h = qj.heads[i]
            if not h then
                h = qj:CreateFontString(nil, "OVERLAY"); h:SetFontObject(ns.fontMicro or ns.font); h:SetJustifyH("LEFT")
                h:SetTextColor(0.55, 0.58, 0.63, 1)
                qj.heads[i] = h
            end
            return h
        end
        local function makeRow(i)
            local r = CreateFrame("Button", nil, qj)
            r:SetSize(412, ROW_H)
            r:SetFrameLevel(qj:GetFrameLevel() + 2)
            r.bg = ns.Pill(r, "fill", "HIGHLIGHT"):Follow(r, 0, 0); r.bg:SetColor(1, 1, 1, 0.06)
            r.txt = r:CreateFontString(nil, "OVERLAY"); r.txt:SetFontObject(ns.font)
            r.txt:SetPoint("LEFT", 8, 0); r.txt:SetPoint("RIGHT", -130, 0); r.txt:SetJustifyH("LEFT"); r.txt:SetWordWrap(false)
            r.btnRoute = ns.FlatButton(r, "Route", 56, 20, function()
                if r.itemID and ns.Route then ns.Route.Start(r.itemID); qj:Hide() end
            end, true)
            r.btnRoute:SetPoint("RIGHT", -62, 0)
            r.btnTrack = ns.FlatButton(r, "Track", 56, 20, function()
                if r.itemID then ns.RecordRecent("item", r.itemID); ns.AddToList(r.itemID, 1); ns.Print("Added " .. ns.ItemName(r.itemID) .. " \195\1511 to your shopping list.") end
            end)
            r.btnTrack:SetPoint("RIGHT", -2, 0)
            r:SetScript("OnEnter", function(self) if self.pickIndex then qj.sel = self.pickIndex; updateSel() end end)
            r:SetScript("OnClick", function()
                if r.itemID then ns.RecordRecent("item", r.itemID); ns.ShowItem(r.itemID); qj:Hide()
                elseif r.spellID then
                    if ns.ToggleBrowser then ns.ToggleBrowser(true) end
                    if ns.SetMode then ns.SetMode("recipes") end
                    if ns.ShowRecipe then ns.ShowRecipe(r.spellID) end
                    qj:Hide()
                elseif r.mapID then ns.RecordRecent("zone", r.mapID); ns.OpenMap(r.mapID); qj:Hide() end
            end)
            qj.rows[i] = r
            return r
        end

        local function zoneName(z) return type(z) == "string" and z or (type(z) == "table" and z[1]) or nil end
        function qj.Filter(text)
            local q = (text or ""):lower():match("^%s*(.-)%s*$")
            local groups = { { head = "RECENT", rows = {} }, { head = "REAGENTS", rows = {} },
                             { head = "RECIPES", rows = {} }, { head = "ZONES / ROUTES", rows = {} } }
            local seen = {}
            local function hit(name) return q == "" or (name and name:lower():find(q, 1, true)) end
            -- recent: the last 5 items or zones you opened (only the ones that match what you typed)
            for _, entry in ipairs(type(SupplylineDB and SupplylineDB.recentJump) == "table" and SupplylineDB.recentJump or {}) do
                local it = entry.itemID and ns.Data.items and ns.Data.items[entry.itemID]
                local zn = entry.mapID and ns.Data.zones and zoneName(ns.Data.zones[entry.mapID])
                if it and hit(it[1]) then
                    table.insert(groups[1].rows, { itemID = entry.itemID, name = it[1] }); seen["i" .. entry.itemID] = true
                elseif zn and hit(zn) then
                    table.insert(groups[1].rows, { mapID = entry.mapID, name = zn }); seen["z" .. entry.mapID] = true
                end
                if #groups[1].rows >= 5 then break end
            end
            if q ~= "" then
                local function collect(src, key, nameOf, into, cap)
                    local list = {}
                    for id, v in pairs(src or {}) do
                        local name = nameOf(v)
                        if name and not seen[key .. id] then
                            local at = name:lower():find(q, 1, true)
                            if at then list[#list + 1] = { id = id, name = name, sort = at == 1 and 0 or 1 } end
                        end
                    end
                    table.sort(list, function(a, b) if a.sort ~= b.sort then return a.sort < b.sort end return a.name < b.name end)
                    for i = 1, math.min(cap, #list) do into[#into + 1] = list[i] end
                end
                local items, recipes, zones = {}, {}, {}
                collect(ns.Data.items, "i", function(v) return v[1] end, items, 5)
                collect(ns.Data.recipes, "r", function(v) return v[1] end, recipes, 3)
                collect(ns.Data.zones, "z", zoneName, zones, 3)
                for _, m in ipairs(items) do table.insert(groups[2].rows, { itemID = m.id, name = m.name }) end
                for _, m in ipairs(recipes) do table.insert(groups[3].rows, { spellID = m.id, name = m.name }) end
                for _, m in ipairs(zones) do table.insert(groups[4].rows, { mapID = m.id, name = m.name }) end
            end
            -- lay out: header, its rows, next header... at most 10 rows in all
            for _, h in ipairs(qj.heads) do h:Hide() end
            local y, ri, hi, total = TOP, 0, 0, 0
            wipe(qj.pick)
            for _, g in ipairs(groups) do
                if #g.rows > 0 and total < MAX_ROWS then
                    hi = hi + 1
                    local h = getHead(hi)
                    if hi > 1 then y = y - 4 end
                    h:ClearAllPoints(); h:SetPoint("TOPLEFT", qj, "TOPLEFT", 20, y - 4); h:SetText(g.head); h:Show()
                    y = y - HEAD_H
                    for _, m in ipairs(g.rows) do
                        if total >= MAX_ROWS then break end
                        total = total + 1; ri = ri + 1
                        local r = qj.rows[ri] or makeRow(ri)
                        r:ClearAllPoints(); r:SetPoint("TOPLEFT", qj, "TOPLEFT", 14, y); r.y = y
                        r.itemID, r.mapID, r.spellID = m.itemID, m.mapID, m.spellID
                        r.txt:SetFontObject(ns.font)
                        if m.itemID then
                            local mk = ns.ItemSourceKey(m.itemID)
                            r.txt:SetText((mk and ns.KeyIcon(mk, 12) or "") .. ns.ItemColored(m.itemID))
                            r.btnRoute:SetShown(ns.Route and ns.Route.HasNodes(m.itemID) and true or false)
                            r.btnTrack:Show()
                        elseif m.spellID then
                            local rc = ns.Data.recipes[m.spellID]
                            local pn = rc and ns.PROF and ns.PROF[rc[2]] and ns.PROF[rc[2]].name or ""
                            r.txt:SetText((rc and rc[4] and ns.QualityText(rc[4], m.name) or m.name) .. ns.Gray("  " .. pn .. (rc and rc[3] and (" " .. rc[3]) or "")))
                            r.btnRoute:Hide(); r.btnTrack:Hide()
                        else
                            r.txt:SetText(ns.Color(ns.ZONE_HEX, m.name))
                            r.btnRoute:Hide(); r.btnTrack:Hide()
                        end
                        -- a long name drops to the small font rather than being cut off
                        if r.txt.IsTruncated and r.txt:IsTruncated() then r.txt:SetFontObject(ns.fontMicro or ns.font) end
                        r.pickIndex = total
                        qj.pick[total] = r
                        r:Show()
                        y = y - ROW_H
                    end
                end
            end
            for i = ri + 1, #qj.rows do qj.rows[i].itemID, qj.rows[i].mapID, qj.rows[i].spellID = nil, nil, nil; qj.rows[i]:Hide() end
            qj.count = total
            if q == "" then
                qj.hint:SetText(ns.Gray(total > 0 and "Up/Down to pick  -  Enter to open  -  Esc to close" or "Type an item, recipe or zone name."))
            else
                qj.hint:SetText(ns.Gray(total > 0 and "Up/Down to pick  -  Enter to open  -  Esc to close" or "No matching items, recipes or zones."))
            end
            -- the window fits what it shows
            qj:SetHeight(math.max(140, -y + 14))
            qj.sel = (total > 0) and 1 or 0
            updateSel(true)
        end
        if qj.eb and qj.eb.HookScript then
            qj.eb:HookScript("OnEscapePressed", function() qj:Hide() end)
            qj.eb:HookScript("OnEnterPressed", function()
                local r = qj.pick[qj.sel] or qj.pick[1]
                if r and r:IsShown() then r:Click() end
            end)
            -- Up/Down move the cyan bar (edit boxes get arrow keys through OnArrowPressed)
            qj.eb:HookScript("OnArrowPressed", function(_, key)
                if qj.count == 0 then return end
                if key == "DOWN" then qj.sel = (qj.sel % qj.count) + 1; updateSel()
                elseif key == "UP" then qj.sel = ((qj.sel - 2) % qj.count) + 1; updateSel() end
            end)
        end
    end
    if qj.Filter and qj.eb then qj.Filter(qj.eb:GetText()) end
    qj:Show()
    ns.AnimateOpen(qj)
    ns.PlayUISound("open")
    if qj.eb and qj.eb.SetFocus then qj.eb:SetFocus(); qj.eb:HighlightText() end
end

BINDING_NAME_SUPPLYLINE_QUICK_JUMP = "Quick-Jump Search"
function Supplyline_QuickJump()
    ns.ShowQuickJump()
end

function Supplyline_ReverseRoute()
    if ns.Route and ns.Route.active then ns.Route.Reverse() end
end

SlashCmdList.SUPPLYLINE = function(msg)
    msg = msg or ""
    local cmd, rest = msg:match("^(%S*)%s*(.-)%s*$")
    cmd = (cmd or ""):lower()
    if cmd == "" then
        ns.ToggleBrowser()
    elseif cmd == "list" then
        ns.ToggleTracker()
    elseif cmd == "add" then
        local qty = tonumber(rest:match("(%d+)%s*$"))
        local itemArg = qty and rest:gsub("%s*%d+%s*$", "") or rest
        local id = itemFromArg(itemArg)
        if id then ns.AddToList(id, qty or 1); ns.Print("Added " .. ns.ItemName(id) .. " x" .. (qty or 1))
        else ns.Print("Unknown item: " .. tostring(itemArg)) end
    elseif cmd == "clear" then
        wipe(SupplylineDB.list); ns.Fire("LIST_CHANGED"); ns.Print("Shopping list cleared.")
    elseif cmd == "pins" then
        SupplylineDB.pins.enabled = not SupplylineDB.pins.enabled
        ns.Fire("PINS_CHANGED")
        ns.Print("Map pins " .. (SupplylineDB.pins.enabled and "on" or "off"))
    elseif cmd == "learn" then
        SupplylineDB.learn = not SupplylineDB.learn
        ns.Print("Loot recording " .. (SupplylineDB.learn and "on" or "off"))
    elseif cmd == "external" then
        SupplylineDB.external = not SupplylineDB.external
        ns.Fire("PINS_CHANGED")
        ns.Print("GatherMate2 / ForeverGather spots " .. (SupplylineDB.external and "on" or "off") .. "  (" .. ns.ExternalStatus() .. ")")
    elseif cmd == "font" then
        if rest == "" or rest == "reset" then SupplylineDB.fontPath = nil else SupplylineDB.fontPath = rest end
        ns.ApplyFont(); ns.Print("Font: " .. (SupplylineDB.fontPath or "Teacin (LibSharedMedia) / game font"))
    elseif cmd == "minimap" then ns.ShowMinimapButton()
    elseif cmd == "welcome" then ns.ShowWelcome()
    elseif cmd == "tour" then ns.StartTour()
    elseif cmd == "route" then
        local sub = rest:lower()
        if sub == "" then ns.Route.ShowHUD()
        elseif sub == "stop" then ns.Route.Stop()
        elseif sub == "skip" then ns.Route.Advance()
        elseif sub == "reverse" then ns.Route.Reverse()
        elseif sub == "nearest" then ns.Route.FromNearest()
        elseif sub == "reset" then ns.Route.ResetSession()
        elseif sub == "scan" then ns.Prices.StartScan()
        else
            local id = itemFromArg(rest)
            if id then ns.Route.Start(id) else ns.Print("Unknown item: " .. rest) end
        end
    elseif cmd == "next" or cmd == "skip" then
        if ns.Route and ns.Route.active then ns.Route.Advance() else ns.Print("No active route.") end
    elseif cmd == "colorblind" or cmd == "cb" then
        SupplylineDB.pins.colorblind = not SupplylineDB.pins.colorblind
        ns.ApplyPinPalette()
        ns.Print("Colorblind-safe pin palette: " .. (SupplylineDB.pins.colorblind and ns.Accent("On") or ns.Gray("Off")))
    elseif cmd == "find" or cmd == "jump" then
        ns.ShowQuickJump()
    elseif cmd == "export" then
        if ns.ExportLearned then ns.ExportLearned() end
    elseif cmd == "sound" or cmd == "sounds" then
        SupplylineDB.hoverSound = SupplylineDB.hoverSound == false
        ns.Print("Sounds " .. (SupplylineDB.hoverSound and ns.Accent("on") or ns.Gray("off")) .. ".")
        ns.Fire("SOUND_CHANGED")
    elseif cmd == "skills" then
        local F = ns.SkillFix
        if rest:lower() == "scan" then
            if F.Scan(true) then ns.Print("Checking every pattern, plan and formula against your game. Type /sl skills in a minute to see what changed.")
            else ns.Print("A check is already running.") end
            return
        end
        local rows, busy, n = F.Report()
        if busy then ns.Print(string.format("Still checking recipes against your game (%d done so far).", n or 0)) end
        if #rows == 0 then
            ns.Print(busy and "No corrections yet." or "Every recipe checked so far matches your game.")
        else
            ns.Print(string.format("%d recipe skill %s corrected to match your game:", #rows, #rows == 1 and "level" or "levels"))
            for i = 1, math.min(#rows, 40) do
                local r, was = rows[i][1], rows[i][2]
                local info = ns.PROF[r[2]]
                ns.Print(string.format("  %s (%s): %s %s %s", r[1], info and info.name or r[2], ns.Gray(tostring(was)), ns.Gray("->"), ns.Accent(tostring(r[3]))))
            end
            if #rows > 40 then ns.Print(ns.Gray(string.format("  ...and %d more.", #rows - 40))) end
        end
    elseif cmd == "size" then
        local n = tonumber(rest)
        if n and n >= 8 and n <= 20 then SupplylineDB.fontSize = n; ns.ApplyFont() end
    else
        for _, line in ipairs(HELP) do ns.Print(line) end
    end
end

function Supplyline_OnAddonCompartmentClick(_, button)
    if IsShiftKeyDown and IsShiftKeyDown() then ns.Route.ShowHUD()
    elseif button == "RightButton" then ns.ToggleTracker() else ns.ToggleBrowser() end
end
function Supplyline_OnAddonCompartmentEnter(_, frame)
    GameTooltip:SetOwner(frame, "ANCHOR_LEFT")
    GameTooltip:AddLine(ns.name)
    GameTooltip:AddLine("Left-click: browser   Right-click: shopping list", 1, 1, 1)
    GameTooltip:AddLine("Shift-click: farming route window", 1, 1, 1)
    GameTooltip:Show()
end
function Supplyline_OnAddonCompartmentLeave() GameTooltip:Hide() end

local boot = CreateFrame("Frame")
boot:RegisterEvent("ADDON_LOADED")
boot:RegisterEvent("PLAYER_LOGIN")
boot:SetScript("OnEvent", function(self, event, arg1)
    if event == "ADDON_LOADED" and arg1 == ADDON then
        SupplylineDB = SupplylineDB or {}
        copyDefaults(SupplylineDB, DEFAULTS)
        -- round pins need room for the icon: lift the old small default
        if SupplylineDB.pins and (SupplylineDB.pins.size or 0) < 36 then SupplylineDB.pins.size = 36 end   -- teardrop pins need room
        ns.ApplyFont()
        ns.Fire("DB_READY")
    elseif event == "PLAYER_LOGIN" then
        ns.ApplyFont()   -- LibSharedMedia fonts registered by other addons are available now
        ns.Fire("LOGIN")
        local loaded = C_AddOns and C_AddOns.IsAddOnLoaded and C_AddOns.IsAddOnLoaded("ReagentAtlas")
        if loaded then ns.Print(ns.Red("The old Reagent Atlas addon is also loaded. Supplyline replaces it - disable or delete the ReagentAtlas folder.")) end
    end
end)

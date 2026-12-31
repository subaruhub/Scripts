--[[
    INVENTORY VAULT
    ------------------------------------------------------------------
    หน้า "black screen" สำหรับดูของใน inventory จริงของเกม
    แท็บ: ITEMS / GEARS / MOUNTS / UNITS / PACKS / AURAS

    แหล่งข้อมูล
      UNITS  : DataReceiver > Inventory.Packs.Backpack + CharacterConfig.IconId
      ITEMS  : CosmeticUtil (ItemConfig.Items + potions) + attribute Count
      GEARS  : CosmeticUtil (ItemConfig.Gears) + รูปจาก Roblox thumbnails (cache)
      AURAS  : DataReceiver > Auras.Owned + AurasConfig.Ordered
      MOUNTS : CosmeticUtil (Nimbus / Tiger / Eagle)
      PACKS  : กล่องแพ็คที่ยังไม่เปิด

    เปิด-ปิด : ปุ่ม INVENTORY มุมขวาบน หรือ RightAlt
    ขณะเปิด : ปิด 3D rendering + ลด FPS (ปรับใน CONFIG)
    ไม่แตะข้อมูลเกม / ไม่ใช้ remote ใด ๆ
]]

local CONFIG = {
    TOGGLE_KEY       = Enum.KeyCode.RightAlt,
    SHOW_BUTTON      = true,
    LOW_MODE         = true,
    LOW_FPS          = 15,
    DISABLE_3D       = true,
    POLL_INTERVAL    = 5,
    PERSIST_TELEPORT = true,
    SELF_FILE        = "InventoryVault.luau",

    TOP_INSET        = 44,
    MARGIN           = 20,
    DEFAULT_TAB      = "units",
    GRID_GAP         = 10,
    MIN_CARD_W       = 148,
    MIN_CARD_H       = 150,
    MAX_CARD_W       = 196,
    MAX_CARD_H       = 214,
}

local Players           = game:GetService("Players")
local RunService        = game:GetService("RunService")
local UIS               = game:GetService("UserInputService")
local TweenService      = game:GetService("TweenService")
local HttpService       = game:GetService("HttpService")
local TextService       = game:GetService("TextService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local player    = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

-- ถ้ารันซ้ำ ให้เก็บกวาดตัวเก่าก่อน
do
    local previous = rawget(_G, "__INVENTORY_VAULT__")
    if type(previous) == "table" and type(previous.cleanup) == "function" then
        pcall(previous.cleanup)
    end
    local oldGui = playerGui:FindFirstChild("InventoryVault")
    if oldGui then oldGui:Destroy() end
end

------------------------------------------------------------------------
-- helpers
------------------------------------------------------------------------

local function create(className, props, parent)
    local inst = Instance.new(className)
    if props then
        for key, value in pairs(props) do
            inst[key] = value
        end
    end
    if parent then inst.Parent = parent end
    return inst
end

local function corner(radius, parent)
    return create("UICorner", { CornerRadius = UDim.new(0, radius) }, parent)
end

local function stroke(color, transparency, thickness, parent)
    return create("UIStroke", {
        Color = color,
        Transparency = transparency or 0.5,
        Thickness = thickness or 1,
    }, parent)
end

local function commas(value)
    local text = tostring(math.floor(tonumber(value) or 0))
    local ok, result
    repeat
        text, ok = text:gsub("^(%d+)(%d%d%d)", "%1,%2")
    until ok == 0
    return text
end

local function getFpsCap()
    if type(getfpscap) ~= "function" then return nil end
    local ok, value = pcall(getfpscap)
    if ok and type(value) == "number" then return value end
    return nil
end

local function setFpsCap(value)
    if type(setfpscap) ~= "function" then return false end
    return (pcall(setfpscap, value))
end

local function set3dRendering(enabled)
    return (pcall(function()
        RunService:Set3dRenderingEnabled(enabled)
    end))
end

-- แปลง id แบบ CamelCase เป็นคำอ่านง่าย เช่น BloodstormReaperAura -> Bloodstorm Reaper Aura
local function prettify(id)
    local text = tostring(id or "")
    text = text:gsub("(%l)(%u)", "%1 %2")
    text = text:gsub("(%a)(%d)", "%1 %2")
    return text
end

local function truncate(text, maxLength)
    text = tostring(text or "")
    if #text <= maxLength then return text end
    return text:sub(1, maxLength - 1) .. "..."
end

------------------------------------------------------------------------
-- rarity palette
------------------------------------------------------------------------

local RARITY = {
    ["???"]        = { order = 0,  color = Color3.fromRGB(126, 138, 158) },
    ["Common"]     = { order = 1,  color = Color3.fromRGB(180, 180, 180) },
    ["Uncommon"]   = { order = 2,  color = Color3.fromRGB(50, 205, 50) },
    ["Rare"]       = { order = 3,  color = Color3.fromRGB(0, 150, 255) },
    ["Epic"]       = { order = 4,  color = Color3.fromRGB(148, 0, 211) },
    ["Legendary"]  = { order = 5,  color = Color3.fromRGB(255, 215, 0) },
    ["Mythical"]   = { order = 6,  color = Color3.fromRGB(255, 79, 216) },
    ["Mythic"]     = { order = 6,  color = Color3.fromRGB(255, 79, 216) },
    ["Divine"]     = { order = 7,  color = Color3.fromRGB(255, 224, 102) },
    ["Godlike"]    = { order = 8,  color = Color3.fromRGB(255, 61, 61) },
    ["Immortal"]   = { order = 9,  color = Color3.fromRGB(255, 140, 0) },
    ["Eternal"]    = { order = 10, color = Color3.fromRGB(0, 229, 255) },
    ["Cosmic"]     = { order = 11, color = Color3.fromRGB(138, 92, 255) },
    ["Absolute"]   = { order = 12, color = Color3.fromRGB(232, 232, 255) },
    ["Supreme"]    = { order = 13, color = Color3.fromRGB(255, 92, 138) },
    ["Primordial"] = { order = 14, color = Color3.fromRGB(255, 107, 53) },
    ["Exclusive"]  = { order = 15, color = Color3.fromRGB(34, 211, 238) },
    ["Omniversal"] = { order = 16, color = Color3.fromRGB(255, 255, 255) },
    ["Divinity"]   = { order = 17, color = Color3.fromRGB(125, 249, 255) },
    ["Above All"]  = { order = 18, color = Color3.fromRGB(255, 236, 180) },
}

local FALLBACK_RARITY = { order = 0, color = Color3.fromRGB(140, 158, 186) }

local function rarityInfo(name)
    return RARITY[name] or FALLBACK_RARITY
end

-- ขนาดตัวละคร -> ป้ายสั้น ๆ บนการ์ด (Normal ไม่ต้องแสดง)
local SIZE_LABEL = {
    Small      = "SMALL",
    Large      = "LARGE",
    LargePlus  = "LARGE+",
    Huge       = "HUGE",
    HugePlus   = "HUGE+",
    Giant      = "GIANT",
    GiantPlus  = "GIANT+",
    Colossal   = "COLOSSAL",
    Titan      = "TITAN",
    Behemoth   = "BEHEMOTH",
}

-- วัดความกว้างข้อความจริง ใช้คำนวณขนาด chip ให้พอดี
local function textWidth(text, size, font)
    local ok, bounds = pcall(function()
        return TextService:GetTextSize(tostring(text), size, font or Enum.Font.GothamBold, Vector2.new(2000, 200))
    end)
    if ok and bounds then return bounds.X end
    return #tostring(text) * size * 0.64
end

------------------------------------------------------------------------
-- game data modules
------------------------------------------------------------------------

local DataReceiver, CharacterConfig, ItemConfig, AurasConfig, CosmeticUtil

do
    local ok, mod = pcall(require, ReplicatedStorage.Shared.Modules.DataReceiver)
    if ok then DataReceiver = mod end

    ok, mod = pcall(require, ReplicatedStorage.Shared.Configs.CharacterConfig)
    if ok then CharacterConfig = mod end

    ok, mod = pcall(require, ReplicatedStorage.Shared.Configs.ItemConfig)
    if ok then ItemConfig = mod end

    ok, mod = pcall(require, ReplicatedStorage.Shared.Configs.AurasConfig)
    if ok then AurasConfig = mod end

    ok, mod = pcall(require, ReplicatedStorage.Shared.Utilities.CosmeticUtil)
    if ok then CosmeticUtil = mod end
end

local ITEM_DEFS = {}
if ItemConfig and type(ItemConfig.Items) == "table" then
    for _, def in ipairs(ItemConfig.Items) do
        if def.Id then ITEM_DEFS[def.Id] = def end
    end
end

local GEAR_DEFS = {}
if ItemConfig and type(ItemConfig.Gears) == "table" then
    for _, def in ipairs(ItemConfig.Gears) do
        if def.Id then GEAR_DEFS[def.Id] = def end
    end
end

local AURA_DEFS = {}
if AurasConfig and type(AurasConfig.Ordered) == "table" then
    for _, def in ipairs(AurasConfig.Ordered) do
        if def.Id then AURA_DEFS[def.Id] = def end
    end
end

local function profile()
    if not DataReceiver then return nil end
    local ok, data = pcall(function() return DataReceiver.Data end)
    if not ok or type(data) ~= "table" then return nil end
    return data.Player
end

-- อ่านจำนวนของที่มีจาก attribute ของผู้เล่นโดยตรง (เร็วกว่าเรียก GetPlayerCount ทีละชิ้น)
local function ownedCounts()
    local counts = {}
    local ok, attributes = pcall(function() return player:GetAttributes() end)
    if not ok or type(attributes) ~= "table" then return counts end

    for key, value in pairs(attributes) do
        local id = key:match("^(.-)Count$")
        if id then
            local number = tonumber(value)
            if number and number > 0 then
                counts[id] = number
            end
        end
    end

    return counts
end

local function characterIcon(name)
    local characters = CharacterConfig and CharacterConfig.Characters
    local info = characters and characters[name]
    local icon = info and info.IconId
    if icon and tonumber(icon) then
        return "rbxassetid://" .. tostring(math.floor(tonumber(icon)))
    end
    return ""
end


------------------------------------------------------------------------
-- state
------------------------------------------------------------------------

local state = {
    open        = false,
    cleaned     = false,
    activeTab   = CONFIG.DEFAULT_TAB,
    filter      = "ALL",
    sort        = "WEIGHT",
    search      = "",
    page        = 1,

    data        = { items = {}, gears = {}, mounts = {}, units = {}, packs = {}, auras = {} },
    view        = {},
    signature   = "",
    totalWeight = 0,

    cols        = 5,
    rows        = 2,
    cardW       = 151,
    cardH       = 181,
    pageSize    = 10,
    gridW       = 0,
    gridH       = 0,

    savedCap    = nil,
    renderOff   = false,

    gearImages  = {},
    gearByAsset = {},
    auraColors  = {},
    fetchStarted = false,
    fetchQueued  = false,
}

------------------------------------------------------------------------
-- aura accent colors (ดึงสีจริงจาก ParticleEmitter ในเกม)
------------------------------------------------------------------------

local AssetsRoot = ReplicatedStorage:FindFirstChild("Assets")
local AuraModels = AssetsRoot and AssetsRoot:FindFirstChild("Auras")

-- auras ที่ไม่มีโมเดลใน Assets ใช้สีประจำตัวแทน
local AURA_FALLBACK = {
    BloodstormReaperAura = Color3.fromRGB(255, 72, 96),
    FallenSeraphAura     = Color3.fromRGB(255, 206, 122),
}

local function colorScore(color)
    local maxC = math.max(color.R, color.G, color.B)
    local minC = math.min(color.R, color.G, color.B)
    return maxC + (maxC - minC) * 1.5
end

local function auraAccent(def, id)
    local cached = state.auraColors[id]
    if cached then return cached end

    local accent
    local assetName = def and def.AssetName
    local model = assetName and AuraModels and AuraModels:FindFirstChild(assetName)

    if model then
        local best, bestScore = nil, 0.45
        for _, descendant in ipairs(model:GetDescendants()) do
            if descendant:IsA("ParticleEmitter") then
                local ok, sequence = pcall(function() return descendant.Color end)
                if ok and sequence then
                    for _, keypoint in ipairs(sequence.Keypoints) do
                        local color = keypoint.Value
                        local score = colorScore(color)
                        if score > bestScore then
                            best, bestScore = color, score
                        end
                    end
                end
            end
        end
        accent = best
    end

    accent = accent or AURA_FALLBACK[id] or rarityInfo(def and def.Rarity or "???").color
    state.auraColors[id] = accent
    return accent
end

local function potionTag(def, id)
    local minutes = def and tonumber(def.Minutes)
    if not minutes then
        local _, _, mins = tostring(id):match("^(%a+)PotionX([%d%.]+)_(%d+)$")
        minutes = mins and tonumber(mins) or nil
    end
    if not minutes then return nil end
    if minutes >= 1440 then
        return math.floor(minutes / 1440 + 0.5) .. "D"
    elseif minutes >= 60 then
        return math.floor(minutes / 60 + 0.5) .. "H"
    end
    return math.floor(minutes) .. "M"
end

------------------------------------------------------------------------
-- data readers
------------------------------------------------------------------------

local function itemDetail(def, id)
    if def then
        if def.Potion then
            return string.format("x%s / %d min", tostring(def.Multiplier), tonumber(def.Minutes) or 0)
        elseif def.Luck then
            return string.format("x%s luck", tostring(def.Luck))
        elseif def.Fragment then
            return "Craft fragment"
        elseif def.Summon then
            return "Summon item"
        elseif def.TimeSkip then
            return "Time skip"
        elseif def.Syringe then
            return "Mutation syringe"
        elseif def.Fusion then
            return "Fusion item"
        elseif def.Description then
            return truncate(def.Description, 34)
        end
    end

    local kind, mult, mins = tostring(id):match("^(%a+)PotionX([%d%.]+)_(%d+)$")
    if kind then
        return string.format("x%s / %s min", mult, mins)
    end

    return ""
end

local function readUnits()
    local data = profile()
    local inventory = data and data.Inventory
    local packs = inventory and inventory.Packs
    local backpack = packs and packs.Backpack
    local list = {}
    local totalWeight = 0

    if type(backpack) ~= "table" then
        return list, totalWeight
    end

    for _, pack in pairs(backpack) do
        if type(pack) == "table" and pack.CharacterName then
            local weight = tonumber(pack.Weight) or 0
            local rarity = pack.Rarity or "???"
            local name = pack.CharacterName
            local packName = pack.PackName or ""

            totalWeight += weight

            list[#list + 1] = {
                key       = tostring(pack.Id or name),
                id        = tostring(pack.Id or name),
                kind      = "unit",
                name      = name,
                sub       = packName,
                rarity    = rarity,
                weight    = weight,
                sizeId    = pack.SizeId or "",
                size      = tonumber(pack.Size) or 1,
                mutation  = pack.Mutation,
                fuse      = pack.FuseMutation == true,
                grade     = pack.Grade,
                stage     = pack.Stage or "",
                claimed   = tonumber(pack.ClaimedAt) or 0,
                image     = characterIcon(name),
                badge     = "",
                foot      = prettify(pack.Stage or ""),
                search    = string.lower(table.concat({ name, packName, rarity, tostring(pack.SizeId or ""), tostring(pack.Mutation or ""), tostring(pack.Grade or "") }, " ")),
            }
        end
    end

    return list, totalWeight
end

local function readCosmetics(kindFilter, detailBuilder, counts)
    local list = {}
    if not CosmeticUtil then return list end

    local ok, all = pcall(CosmeticUtil.GetAll)
    if not ok or type(all) ~= "table" then return list end

    for _, cosmetic in ipairs(all) do
        if cosmetic.ItemKind == kindFilter then
            local count = counts[cosmetic.Id] or 0
            if count > 0 then
                list[#list + 1] = detailBuilder(cosmetic, count)
            end
        end
    end

    return list
end

local function readItems()
    local counts = ownedCounts()
    return readCosmetics("Item", function(cosmetic, count)
        local def = ITEM_DEFS[cosmetic.Id]
        return {
            key    = tostring(cosmetic.Id),
            id     = tostring(cosmetic.Id),
            kind   = "item",
            name   = cosmetic.DisplayName or prettify(cosmetic.Id),
            sub    = itemDetail(def, cosmetic.Id),
            rarity = cosmetic.Rarity or "???",
            image  = cosmetic.Image or "",
            count  = count,
            tag    = potionTag(def, cosmetic.Id),
            foot   = "",
            search = string.lower(table.concat({ tostring(cosmetic.DisplayName or ""), tostring(cosmetic.Id), tostring(cosmetic.Rarity or ""), tostring(itemDetail(def, cosmetic.Id)) }, " ")),
        }
    end, counts)
end

local function readGears()
    local counts = ownedCounts()
    local list = readCosmetics("Gear", function(cosmetic, count)
        local def = GEAR_DEFS[cosmetic.Id]
        local asset = def and def.Asset
        local slot = def and def.Slot or ""

        if asset then
            state.gearByAsset[tonumber(asset)] = tostring(cosmetic.Id)
        end

        return {
            key    = tostring(cosmetic.Id),
            id     = tostring(cosmetic.Id),
            kind   = "gear",
            name   = cosmetic.DisplayName or prettify(cosmetic.Id),
            sub    = slot ~= "" and slot or "Gear",
            rarity = cosmetic.Rarity or "???",
            image  = state.gearImages[cosmetic.Id] or "",
            asset  = tonumber(asset),
            count  = count,
            foot   = "",
            search = string.lower(table.concat({ tostring(cosmetic.DisplayName or ""), tostring(cosmetic.Id), tostring(cosmetic.Rarity or ""), tostring(slot) }, " ")),
        }
    end, counts)

    return list
end

local function readMounts()
    local list = {}
    if not CosmeticUtil then return list end

    local ok, all = pcall(CosmeticUtil.GetAll)
    if not ok or type(all) ~= "table" then return list end

    local counts = ownedCounts()
    for _, cosmetic in ipairs(all) do
        if cosmetic.ItemKind == nil and cosmetic.Label == "COSMETIC" then
            local count = counts[cosmetic.Id] or 0
            if count > 0 then
                list[#list + 1] = {
                    key    = tostring(cosmetic.Id),
                    id     = tostring(cosmetic.Id),
                    kind   = "mount",
                    name   = cosmetic.DisplayName or prettify(cosmetic.Id),
                    sub    = "Mount",
                    rarity = cosmetic.Rarity or "???",
                    image  = cosmetic.Image or "",
                    count  = count,
                    foot   = "",
                    search = string.lower(table.concat({ tostring(cosmetic.DisplayName or ""), tostring(cosmetic.Id), tostring(cosmetic.Rarity or "") }, " ")),
                }
            end
        end
    end

    return list
end

local function readAuras()
    local list = {}
    local data = profile()
    local owned = data and data.Auras and data.Auras.Owned
    if type(owned) ~= "table" then return list end

    for id in pairs(owned) do
        local def = AURA_DEFS[id]
        local count = tonumber(player:GetAttribute(tostring(id) .. "Count")) or 1
        local displayName = def and def.DisplayName or prettify(id)
        local rarity = def and def.Rarity or "???"
        local speed = def and tonumber(def.SpeedMultiplier)
        local sub = speed and string.format("x%g speed", speed) or "Aura"

        list[#list + 1] = {
            key    = tostring(id),
            id     = tostring(id),
            kind   = "aura",
            name   = displayName,
            sub    = sub,
            rarity = rarity,
            image  = def and def.Image or "",
            count  = math.max(1, count),
            accent = auraAccent(def, id),
            foot   = "",
            search = string.lower(table.concat({ tostring(displayName), tostring(id), tostring(rarity) }, " ")),
        }
    end

    return list
end

local function readPacks()
    local list = {}
    local data = profile()
    local inventory = data and data.Inventory
    local packs = inventory and inventory.Packs
    local backpack = packs and packs.Backpack
    if type(backpack) ~= "table" then return list end

    for _, pack in pairs(backpack) do
        if type(pack) == "table" then
            local opened = pack.ClaimedAt ~= nil or pack.OpenedAt ~= nil or pack.Kind == "Character"
            if not opened then
                list[#list + 1] = {
                    key    = tostring(pack.Id or pack.PackName),
                    id     = tostring(pack.Id or pack.PackName),
                    kind   = "pack",
                    name   = pack.PackName or "Pack",
                    sub    = pack.Stage or "Pack",
                    rarity = pack.Rarity or "???",
                    weight = tonumber(pack.Weight) or 0,
                    count  = 1,
                    foot   = "",
                    search = string.lower(table.concat({ tostring(pack.PackName or ""), tostring(pack.Rarity or ""), tostring(pack.Stage or "") }, " ")),
                }
            end
        end
    end

    return list
end

local function refreshData()
    local units, totalWeight = readUnits()
    state.data.units = units
    state.totalWeight = totalWeight
    state.data.items = readItems()
    state.data.gears = readGears()
    state.data.mounts = readMounts()
    state.data.auras = readAuras()
    state.data.packs = readPacks()

    local itemsTotal = 0
    for _, entry in ipairs(state.data.items) do
        itemsTotal += entry.count or 0
    end

    local signature = table.concat({
        #state.data.units,
        math.floor(totalWeight),
        #state.data.items,
        itemsTotal,
        #state.data.gears,
        #state.data.mounts,
        #state.data.auras,
        #state.data.packs,
    }, ":")

    state.signature = signature
end

local function sortView(view)
    local mode = state.sort

    table.sort(view, function(a, b)
        if mode == "WEIGHT" then
            if a.weight == b.weight then return (a.claimed or 0) > (b.claimed or 0) end
            return (a.weight or 0) > (b.weight or 0)
        elseif mode == "COUNT" then
            if (a.count or 1) == (b.count or 1) then
                return rarityInfo(a.rarity).order > rarityInfo(b.rarity).order
            end
            return (a.count or 1) > (b.count or 1)
        elseif mode == "NEW" then
            if (a.claimed or 0) == (b.claimed or 0) then
                return (a.weight or 0) > (b.weight or 0)
            end
            return (a.claimed or 0) > (b.claimed or 0)
        elseif mode == "RARITY" then
            local orderA = rarityInfo(a.rarity).order
            local orderB = rarityInfo(b.rarity).order
            if orderA == orderB then
                if (a.weight or 0) ~= (b.weight or 0) then
                    return (a.weight or 0) > (b.weight or 0)
                end
                return tostring(a.name) < tostring(b.name)
            end
            return orderA > orderB
        else
            return string.lower(tostring(a.name)) < string.lower(tostring(b.name))
        end
    end)
end

local function applyView()
    local source = state.data[state.activeTab] or {}
    local view = {}
    local query = state.search

    for _, entry in ipairs(source) do
        local rarityOK = state.filter == "ALL" or entry.rarity == state.filter
        local searchOK = query == "" or string.find(entry.search or "", query, 1, true) ~= nil
        if rarityOK and searchOK then
            view[#view + 1] = entry
        end
    end

    sortView(view)
    state.view = view

    local pages = math.max(1, math.ceil(#view / math.max(1, state.pageSize)))
    state.page = math.clamp(state.page, 1, pages)
end


------------------------------------------------------------------------
-- tabs
------------------------------------------------------------------------

local TAB_DEFS = {
    { key = "items",  label = "ITEMS",  icon = "rbxassetid://91962308607101", accent = Color3.fromRGB(56, 189, 248) },
    { key = "gears",  label = "GEARS",  icon = "rbxassetid://76370558958926", accent = Color3.fromRGB(167, 139, 250) },
    { key = "mounts", label = "MOUNTS", icon = "rbxassetid://136544445957019", accent = Color3.fromRGB(251, 191, 36) },
    { key = "units",  label = "UNITS",  icon = "rbxassetid://90872177910630", accent = Color3.fromRGB(52, 211, 153) },
    { key = "packs",  label = "PACKS",  icon = "rbxassetid://99539718935457", accent = Color3.fromRGB(251, 146, 60) },
    { key = "auras",  label = "AURAS",  icon = "rbxassetid://73183143073688", accent = Color3.fromRGB(244, 114, 182) },
}

local TAB_BY_KEY = {}
for _, def in ipairs(TAB_DEFS) do
    TAB_BY_KEY[def.key] = def
end

local layout = {
    w = 0, h = 0,
    railW = 190, contentX = 232, contentW = 760,
    contentY = 106, contentH = 420,
    gridW = 760, gridH = 342,
    footerY = 0,
}

-- forward declarations (ตัวจริงอยู่ด้านล่าง)
local renderGrid, buildChips, buildSortButtons, refreshView, setTab
local updateStats, updateTabCounts, updateEmpty, updateFooter
local applyLayout, toggleVault, openVault, closeVault

------------------------------------------------------------------------
-- root
------------------------------------------------------------------------

local ScreenGui = create("ScreenGui", {
    Name = "InventoryVault",
    ResetOnSpawn = false,
    IgnoreGuiInset = true,
    DisplayOrder = 999999,
    ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
}, playerGui)

local Root = create("Frame", {
    Name = "Root",
    Size = UDim2.fromScale(1, 1),
    BackgroundTransparency = 1,
    Visible = false,
}, ScreenGui)

------------------------------------------------------------------------
-- backdrop
------------------------------------------------------------------------

local Backdrop = create("Frame", {
    Name = "Backdrop",
    Size = UDim2.fromScale(1, 1),
    BackgroundColor3 = Color3.fromRGB(6, 9, 17),
    BorderSizePixel = 0,
}, Root)

create("UIGradient", {
    Rotation = 130,
    Color = ColorSequence.new({
        ColorSequenceKeypoint.new(0.00, Color3.fromRGB(10, 14, 26)),
        ColorSequenceKeypoint.new(0.48, Color3.fromRGB(5, 7, 13)),
        ColorSequenceKeypoint.new(1.00, Color3.fromRGB(17, 11, 31)),
    }),
}, Backdrop)

local function addGlow(color, size, position, strength)
    strength = strength or 1
    for layer = 1, 4 do
        local scale = 0.5 + 0.5 * (layer / 4)
        local alpha = (0.11 - (layer - 1) * 0.018) * strength
        local glow = create("Frame", {
            Size = UDim2.fromOffset(math.floor(size * scale), math.floor(size * scale)),
            Position = position,
            AnchorPoint = Vector2.new(0.5, 0.5),
            BackgroundColor3 = color,
            BackgroundTransparency = 1 - alpha,
            BorderSizePixel = 0,
            ZIndex = 1,
        }, Root)
        corner(9999, glow)
    end
end

addGlow(Color3.fromRGB(56, 104, 255), 780, UDim2.fromScale(0.13, 0.86), 1.0)
addGlow(Color3.fromRGB(146, 78, 255), 680, UDim2.fromScale(0.89, 0.10), 0.85)
addGlow(Color3.fromRGB(28, 190, 210), 500, UDim2.fromScale(0.62, 0.56), 0.55)

for _ = 1, 80 do
    local px = math.random(1, 2)
    create("Frame", {
        Size = UDim2.fromOffset(px, px),
        Position = UDim2.fromScale(math.random(), math.random()),
        BackgroundColor3 = Color3.fromRGB(176, 198, 255),
        BackgroundTransparency = math.random(58, 93) / 100,
        BorderSizePixel = 0,
        ZIndex = 1,
    }, Root)
end

local function addVignette(size, position, rotation, from, to)
    local edge = create("Frame", {
        Size = size,
        Position = position,
        BackgroundColor3 = Color3.new(0, 0, 0),
        BorderSizePixel = 0,
        ZIndex = 1,
    }, Root)

    create("UIGradient", {
        Rotation = rotation,
        Transparency = NumberSequence.new({
            NumberSequenceKeypoint.new(0, from),
            NumberSequenceKeypoint.new(1, to),
        }),
    }, edge)
end

addVignette(UDim2.new(1, 0, 0, 230), UDim2.fromOffset(0, 0), 90, 0.18, 1)
addVignette(UDim2.new(1, 0, 0, 230), UDim2.new(0, 0, 1, -230), 270, 0.30, 1)
addVignette(UDim2.new(0, 260, 1, 0), UDim2.fromOffset(0, 0), 0, 0.24, 1)
addVignette(UDim2.new(0, 260, 1, 0), UDim2.new(1, -260, 0, 0), 180, 0.24, 1)

local Watermark = create("TextLabel", {
    Name = "Watermark",
    AnchorPoint = Vector2.new(1, 1),
    Position = UDim2.new(1, -34, 1, -30),
    Size = UDim2.fromOffset(620, 90),
    BackgroundTransparency = 1,
    Text = "INVENTORY",
    Font = Enum.Font.GothamBlack,
    TextSize = 76,
    TextColor3 = Color3.fromRGB(120, 150, 210),
    TextTransparency = 0.955,
    TextXAlignment = Enum.TextXAlignment.Right,
    ZIndex = 1,
}, Root)

------------------------------------------------------------------------
-- header
------------------------------------------------------------------------

local Header = create("Frame", {
    Name = "Header",
    Position = UDim2.fromOffset(CONFIG.MARGIN, CONFIG.TOP_INSET),
    Size = UDim2.new(1, -CONFIG.MARGIN * 2, 0, 56),
    BackgroundTransparency = 1,
    ZIndex = 3,
}, Root)

local Eyebrow = create("TextLabel", {
    Name = "Eyebrow",
    Position = UDim2.fromOffset(2, 0),
    Size = UDim2.fromOffset(420, 12),
    BackgroundTransparency = 1,
    Text = "S T E A L   A N   A N I M E   P A C K      /      C O L L E C T I O N",
    Font = Enum.Font.Gotham,
    TextSize = 9,
    TextColor3 = Color3.fromRGB(120, 145, 178),
    TextXAlignment = Enum.TextXAlignment.Left,
    ZIndex = 4,
}, Header)

local Title = create("TextLabel", {
    Name = "Title",
    Position = UDim2.fromOffset(0, 10),
    Size = UDim2.fromOffset(460, 30),
    BackgroundTransparency = 1,
    Text = "INVENTORY VAULT",
    Font = Enum.Font.GothamBlack,
    TextSize = 25,
    TextColor3 = Color3.fromRGB(238, 244, 255),
    TextXAlignment = Enum.TextXAlignment.Left,
    ZIndex = 4,
}, Header)

create("UIGradient", {
    Color = ColorSequence.new({
        ColorSequenceKeypoint.new(0, Color3.fromRGB(255, 255, 255)),
        ColorSequenceKeypoint.new(1, Color3.fromRGB(150, 196, 255)),
    }),
}, Title)

local StatsText = create("TextLabel", {
    Name = "Stats",
    Position = UDim2.fromOffset(2, 39),
    Size = UDim2.fromOffset(560, 14),
    BackgroundTransparency = 1,
    Text = "Loading inventory...",
    Font = Enum.Font.Gotham,
    TextSize = 10,
    TextColor3 = Color3.fromRGB(140, 156, 180),
    TextXAlignment = Enum.TextXAlignment.Left,
    ZIndex = 4,
}, Header)

local LowChip = create("Frame", {
    Name = "LowChip",
    AnchorPoint = Vector2.new(1, 0),
    Position = UDim2.new(1, -262, 0, 20),
    Size = UDim2.fromOffset(104, 22),
    BackgroundColor3 = Color3.fromRGB(18, 26, 40),
    BackgroundTransparency = 0.15,
    BorderSizePixel = 0,
    Visible = CONFIG.LOW_MODE,
    ZIndex = 4,
}, Header)

corner(7, LowChip)
stroke(Color3.fromRGB(52, 70, 96), 0.45, 1, LowChip)

local LowDot = create("Frame", {
    Name = "Dot",
    Position = UDim2.fromOffset(8, 8),
    Size = UDim2.fromOffset(6, 6),
    BackgroundColor3 = Color3.fromRGB(64, 220, 140),
    BorderSizePixel = 0,
    ZIndex = 5,
}, LowChip)
corner(9999, LowDot)

create("TextLabel", {
    Position = UDim2.fromOffset(19, 0),
    Size = UDim2.new(1, -24, 1, 0),
    BackgroundTransparency = 1,
    Text = string.format("LOW %d FPS", CONFIG.LOW_FPS),
    Font = Enum.Font.GothamBold,
    TextSize = 8,
    TextColor3 = Color3.fromRGB(132, 214, 172),
    TextXAlignment = Enum.TextXAlignment.Left,
    ZIndex = 5,
}, LowChip)

local SearchBox = create("TextBox", {
    Name = "Search",
    AnchorPoint = Vector2.new(1, 0),
    Position = UDim2.new(1, -44, 0, 16),
    Size = UDim2.fromOffset(210, 32),
    BackgroundColor3 = Color3.fromRGB(14, 20, 32),
    BackgroundTransparency = 0.05,
    BorderSizePixel = 0,
    Text = "",
    PlaceholderText = "Search...",
    PlaceholderColor3 = Color3.fromRGB(108, 122, 144),
    TextColor3 = Color3.fromRGB(228, 236, 248),
    TextSize = 11,
    Font = Enum.Font.Gotham,
    TextXAlignment = Enum.TextXAlignment.Left,
    ClearTextOnFocus = false,
    ZIndex = 5,
}, Header)

corner(9, SearchBox)
stroke(Color3.fromRGB(46, 60, 82), 0.4, 1, SearchBox)
create("UIPadding", { PaddingLeft = UDim.new(0, 10), PaddingRight = UDim.new(0, 10) }, SearchBox)

local CloseButton = create("TextButton", {
    Name = "Close",
    AnchorPoint = Vector2.new(1, 0),
    Position = UDim2.new(1, 0, 0, 15),
    Size = UDim2.fromOffset(34, 34),
    BackgroundColor3 = Color3.fromRGB(18, 24, 38),
    BorderSizePixel = 0,
    Text = "X",
    Font = Enum.Font.GothamBold,
    TextSize = 12,
    TextColor3 = Color3.fromRGB(214, 224, 240),
    AutoButtonColor = false,
    ZIndex = 5,
}, Header)

corner(9, CloseButton)
stroke(Color3.fromRGB(50, 64, 88), 0.4, 1, CloseButton)

local HeaderLine = create("Frame", {
    Name = "AccentLine",
    Position = UDim2.new(0, 0, 1, 8),
    Size = UDim2.new(1, 0, 0, 1),
    BackgroundColor3 = Color3.new(1, 1, 1),
    BorderSizePixel = 0,
    ZIndex = 4,
}, Header)

create("UIGradient", {
    Transparency = NumberSequence.new({
        NumberSequenceKeypoint.new(0.00, 1),
        NumberSequenceKeypoint.new(0.20, 0.72),
        NumberSequenceKeypoint.new(0.80, 0.72),
        NumberSequenceKeypoint.new(1.00, 1),
    }),
    Color = ColorSequence.new({
        ColorSequenceKeypoint.new(0, Color3.fromRGB(56, 189, 248)),
        ColorSequenceKeypoint.new(1, Color3.fromRGB(167, 139, 250)),
    }),
}, HeaderLine)


------------------------------------------------------------------------
-- left rail
------------------------------------------------------------------------

local Rail = create("Frame", {
    Name = "Rail",
    Position = UDim2.fromOffset(CONFIG.MARGIN, layout.contentY),
    Size = UDim2.new(0, layout.railW, 0, layout.contentH),
    BackgroundColor3 = Color3.fromRGB(10, 15, 25),
    BackgroundTransparency = 0.12,
    BorderSizePixel = 0,
    ZIndex = 3,
}, Root)

corner(14, Rail)
stroke(Color3.fromRGB(40, 53, 74), 0.5, 1, Rail)

local RailList = create("Frame", {
    Name = "List",
    Position = UDim2.fromOffset(8, 10),
    Size = UDim2.new(1, -16, 1, -20),
    BackgroundTransparency = 1,
    ZIndex = 4,
}, Rail)

create("UIListLayout", {
    FillDirection = Enum.FillDirection.Vertical,
    Padding = UDim.new(0, 4),
    SortOrder = Enum.SortOrder.LayoutOrder,
}, RailList)

local tabButtons = {}
local tabCountLabels = {}

for index, def in ipairs(TAB_DEFS) do
    local button = create("TextButton", {
        Name = def.key,
        LayoutOrder = index,
        Size = UDim2.new(1, 0, 0, 50),
        BackgroundColor3 = Color3.fromRGB(20, 28, 43),
        BackgroundTransparency = 0.82,
        BorderSizePixel = 0,
        Text = "",
        AutoButtonColor = false,
        ZIndex = 4,
    }, RailList)

    corner(9, button)

    local activeBar = create("Frame", {
        Name = "ActiveBar",
        Position = UDim2.new(0, 0, 0.5, -11),
        Size = UDim2.fromOffset(3, 22),
        BackgroundColor3 = def.accent,
        BorderSizePixel = 0,
        Visible = false,
        ZIndex = 6,
    }, button)
    corner(9999, activeBar)

    local icon = create("ImageLabel", {
        Name = "Icon",
        Position = UDim2.fromOffset(12, 14),
        Size = UDim2.fromOffset(22, 22),
        BackgroundTransparency = 1,
        Image = def.icon,
        ImageColor3 = Color3.fromRGB(150, 162, 182),
        ImageTransparency = 0.15,
        ZIndex = 5,
    }, button)

    local label = create("TextLabel", {
        Name = "Label",
        Position = UDim2.fromOffset(42, 0),
        Size = UDim2.new(1, -82, 1, 0),
        BackgroundTransparency = 1,
        Text = def.label,
        Font = Enum.Font.GothamBold,
        TextSize = 11,
        TextColor3 = Color3.fromRGB(172, 186, 206),
        TextXAlignment = Enum.TextXAlignment.Left,
        ZIndex = 5,
    }, button)

    local countLabel = create("TextLabel", {
        Name = "Count",
        AnchorPoint = Vector2.new(1, 0),
        Position = UDim2.new(1, -10, 0, 0),
        Size = UDim2.fromOffset(34, 50),
        BackgroundTransparency = 1,
        Text = "0",
        Font = Enum.Font.GothamBold,
        TextSize = 10,
        TextColor3 = Color3.fromRGB(118, 134, 158),
        TextXAlignment = Enum.TextXAlignment.Right,
        ZIndex = 5,
    }, button)

    tabButtons[def.key] = {
        button = button,
        bar = activeBar,
        icon = icon,
        label = label,
        count = countLabel,
        def = def,
    }
    tabCountLabels[def.key] = countLabel

    button.MouseButton1Click:Connect(function()
        if setTab then setTab(def.key) end
    end)

    button.MouseEnter:Connect(function()
        if state.activeTab ~= def.key then
            button.BackgroundTransparency = 0.72
        end
    end)

    button.MouseLeave:Connect(function()
        if state.activeTab ~= def.key then
            button.BackgroundTransparency = 0.82
        end
    end)
end

------------------------------------------------------------------------
-- content
------------------------------------------------------------------------

local Content = create("Frame", {
    Name = "Content",
    Position = UDim2.fromOffset(layout.contentX, layout.contentY),
    Size = UDim2.new(0, layout.contentW, 0, layout.contentH),
    BackgroundTransparency = 1,
    ZIndex = 3,
}, Root)

local Toolbar = create("Frame", {
    Name = "Toolbar",
    Position = UDim2.fromOffset(0, 0),
    Size = UDim2.new(1, 0, 0, 32),
    BackgroundTransparency = 1,
    ZIndex = 4,
}, Content)

local ChipScroll = create("ScrollingFrame", {
    Name = "Chips",
    Position = UDim2.fromOffset(0, 1),
    Size = UDim2.new(1, -212, 0, 30),
    BackgroundTransparency = 1,
    BorderSizePixel = 0,
    CanvasSize = UDim2.new(0, 0, 0, 0),
    AutomaticCanvasSize = Enum.AutomaticSize.X,
    ScrollingDirection = Enum.ScrollingDirection.X,
    ScrollBarThickness = 2,
    ScrollBarImageColor3 = Color3.fromRGB(70, 92, 130),
    ScrollBarImageTransparency = 0.55,
    ZIndex = 4,
}, Toolbar)

create("UIListLayout", {
    FillDirection = Enum.FillDirection.Horizontal,
    Padding = UDim.new(0, 6),
    SortOrder = Enum.SortOrder.LayoutOrder,
    VerticalAlignment = Enum.VerticalAlignment.Center,
}, ChipScroll)

local SortHolder = create("Frame", {
    Name = "Sorts",
    AnchorPoint = Vector2.new(1, 0),
    Position = UDim2.new(1, 0, 0, 0),
    Size = UDim2.fromOffset(206, 32),
    BackgroundTransparency = 1,
    ZIndex = 4,
}, Toolbar)

create("UIListLayout", {
    FillDirection = Enum.FillDirection.Horizontal,
    Padding = UDim.new(0, 5),
    SortOrder = Enum.SortOrder.LayoutOrder,
    VerticalAlignment = Enum.VerticalAlignment.Center,
    HorizontalAlignment = Enum.HorizontalAlignment.Right,
}, SortHolder)

local Grid = create("Frame", {
    Name = "Grid",
    Position = UDim2.fromOffset(0, 42),
    Size = UDim2.new(1, 0, 1, -78),
    BackgroundTransparency = 1,
    ZIndex = 4,
}, Content)

local GridLayout = create("UIGridLayout", {
    CellSize = UDim2.fromOffset(151, 164),
    CellPadding = UDim2.fromOffset(CONFIG.GRID_GAP, CONFIG.GRID_GAP),
    SortOrder = Enum.SortOrder.LayoutOrder,
    HorizontalAlignment = Enum.HorizontalAlignment.Left,
    VerticalAlignment = Enum.VerticalAlignment.Top,
}, Grid)

local Empty = create("Frame", {
    Name = "Empty",
    Position = UDim2.fromOffset(0, 42),
    Size = UDim2.new(1, 0, 1, -78),
    BackgroundTransparency = 1,
    Visible = false,
    ZIndex = 8,
}, Content)

local EmptyPanel = create("Frame", {
    Name = "Panel",
    AnchorPoint = Vector2.new(0.5, 0.5),
    Position = UDim2.fromScale(0.5, 0.5),
    Size = UDim2.fromOffset(540, 222),
    BackgroundColor3 = Color3.fromRGB(9, 13, 22),
    BackgroundTransparency = 0.12,
    BorderSizePixel = 0,
    ZIndex = 8,
}, Empty)

corner(16, EmptyPanel)
stroke(Color3.fromRGB(48, 62, 86), 0.55, 1, EmptyPanel)

create("UIGradient", {
    Rotation = 115,
    Color = ColorSequence.new({
        ColorSequenceKeypoint.new(0.00, Color3.fromRGB(14, 20, 33)),
        ColorSequenceKeypoint.new(0.55, Color3.fromRGB(9, 13, 22)),
        ColorSequenceKeypoint.new(1.00, Color3.fromRGB(14, 11, 26)),
    }),
}, EmptyPanel)

local EmptyIcon = create("ImageLabel", {
    Name = "Icon",
    AnchorPoint = Vector2.new(0.5, 0.5),
    Position = UDim2.fromScale(0.5, 0.36),
    Size = UDim2.fromOffset(54, 54),
    BackgroundTransparency = 1,
    Image = TAB_DEFS[1].icon,
    ImageColor3 = Color3.fromRGB(120, 140, 168),
    ImageTransparency = 0.35,
    ZIndex = 9,
}, Empty)

local EmptyTitle = create("TextLabel", {
    Name = "Title",
    AnchorPoint = Vector2.new(0.5, 0),
    Position = UDim2.fromScale(0.5, 0.44),
    Size = UDim2.fromOffset(520, 26),
    BackgroundTransparency = 1,
    Text = "NOTHING HERE",
    Font = Enum.Font.GothamBlack,
    TextSize = 17,
    TextColor3 = Color3.fromRGB(220, 230, 245),
    ZIndex = 9,
}, Empty)

local EmptyText = create("TextLabel", {
    Name = "Text",
    AnchorPoint = Vector2.new(0.5, 0),
    Position = UDim2.fromScale(0.5, 0.50),
    Size = UDim2.fromOffset(480, 20),
    BackgroundTransparency = 1,
    Text = "",
    Font = Enum.Font.Gotham,
    TextSize = 11,
    TextColor3 = Color3.fromRGB(128, 144, 168),
    ZIndex = 9,
}, Empty)

local Footer = create("Frame", {
    Name = "Footer",
    Position = UDim2.new(0, 0, 1, -30),
    Size = UDim2.new(1, 0, 0, 30),
    BackgroundTransparency = 1,
    ZIndex = 4,
}, Content)

local Hint = create("TextLabel", {
    Name = "Hint",
    Position = UDim2.fromOffset(2, 0),
    Size = UDim2.new(1, -220, 1, 0),
    BackgroundTransparency = 1,
    Text = "RIGHT ALT / ESC  -  CLOSE     |     CLICK A TAB TO SWITCH",
    Font = Enum.Font.Gotham,
    TextSize = 9,
    TextColor3 = Color3.fromRGB(104, 118, 140),
    TextXAlignment = Enum.TextXAlignment.Left,
    ZIndex = 5,
}, Footer)

local PreviousButton = create("TextButton", {
    Name = "Prev",
    AnchorPoint = Vector2.new(1, 0.5),
    Position = UDim2.new(1, -122, 0.5, 0),
    Size = UDim2.fromOffset(32, 26),
    BackgroundColor3 = Color3.fromRGB(18, 25, 38),
    BorderSizePixel = 0,
    Text = "<",
    Font = Enum.Font.GothamBold,
    TextSize = 12,
    TextColor3 = Color3.fromRGB(198, 212, 232),
    AutoButtonColor = false,
    ZIndex = 5,
}, Footer)

corner(7, PreviousButton)
stroke(Color3.fromRGB(46, 60, 82), 0.45, 1, PreviousButton)

local PageLabel = create("TextLabel", {
    Name = "PageLabel",
    AnchorPoint = Vector2.new(1, 0.5),
    Position = UDim2.new(1, -52, 0.5, 0),
    Size = UDim2.fromOffset(62, 26),
    BackgroundTransparency = 1,
    Text = "1 / 1",
    Font = Enum.Font.GothamBold,
    TextSize = 10,
    TextColor3 = Color3.fromRGB(196, 210, 228),
    ZIndex = 5,
}, Footer)

local NextButton = create("TextButton", {
    Name = "Next",
    AnchorPoint = Vector2.new(1, 0.5),
    Position = UDim2.new(1, -8, 0.5, 0),
    Size = UDim2.fromOffset(32, 26),
    BackgroundColor3 = Color3.fromRGB(18, 25, 38),
    BorderSizePixel = 0,
    Text = ">",
    Font = Enum.Font.GothamBold,
    TextSize = 12,
    TextColor3 = Color3.fromRGB(198, 212, 232),
    AutoButtonColor = false,
    ZIndex = 5,
}, Footer)

corner(7, NextButton)
stroke(Color3.fromRGB(46, 60, 82), 0.45, 1, NextButton)

------------------------------------------------------------------------
-- floating open button
------------------------------------------------------------------------

local OpenButton = create("TextButton", {
    Name = "Open",
    AnchorPoint = Vector2.new(1, 0),
    Position = UDim2.new(1, -16, 0, 46),
    Size = UDim2.fromOffset(146, 36),
    BackgroundColor3 = Color3.fromRGB(11, 16, 26),
    BackgroundTransparency = 0.05,
    BorderSizePixel = 0,
    Text = "  INVENTORY",
    Font = Enum.Font.GothamBold,
    TextSize = 11,
    TextColor3 = Color3.fromRGB(216, 228, 246),
    AutoButtonColor = false,
    Visible = CONFIG.SHOW_BUTTON,
    ZIndex = 20,
}, ScreenGui)

corner(10, OpenButton)
stroke(Color3.fromRGB(54, 68, 92), 0.35, 1, OpenButton)

local OpenDot = create("Frame", {
    Name = "Dot",
    Position = UDim2.fromOffset(11, 15),
    Size = UDim2.fromOffset(6, 6),
    BackgroundColor3 = Color3.fromRGB(56, 189, 248),
    BorderSizePixel = 0,
    ZIndex = 21,
}, OpenButton)
corner(9999, OpenDot)

create("UIPadding", { PaddingLeft = UDim.new(0, 24) }, OpenButton)

------------------------------------------------------------------------
-- layout
------------------------------------------------------------------------

function applyLayout()
    local w, h = Root.AbsoluteSize.X, Root.AbsoluteSize.Y
    if w < 100 or h < 100 then return end

    local m = CONFIG.MARGIN
    local top = CONFIG.TOP_INSET
    local railW = math.clamp(math.floor(w * 0.168), 154, 204)
    local contentX = m + railW + 12
    local contentW = w - contentX - m
    local contentY = top + 68
    local contentH = h - contentY - m - 34

    layout.w = w
    layout.h = h
    layout.railW = railW
    layout.contentX = contentX
    layout.contentW = contentW
    layout.contentY = contentY
    layout.contentH = contentH

    Header.Size = UDim2.new(1, -m * 2, 0, 56)

    Rail.Position = UDim2.fromOffset(m, contentY)
    Rail.Size = UDim2.new(0, railW, 0, contentH)

    Content.Position = UDim2.fromOffset(contentX, contentY)
    Content.Size = UDim2.new(0, contentW, 0, contentH)

    local gridH = contentH - 78
    layout.gridW = contentW
    layout.gridH = gridH

    local gap = CONFIG.GRID_GAP
    local cols = math.floor((contentW + gap) / (CONFIG.MIN_CARD_W + gap))
    cols = math.clamp(cols, 2, 10)
    local rows = math.floor((gridH + gap) / (CONFIG.MIN_CARD_H + gap))
    rows = math.clamp(rows, 1, 5)

    local cardW = math.floor((contentW - gap * (cols - 1)) / cols)
    cardW = math.clamp(cardW, CONFIG.MIN_CARD_W, CONFIG.MAX_CARD_W)

    local cardH = math.floor((gridH - gap * (rows - 1)) / rows)
    cardH = math.clamp(cardH, CONFIG.MIN_CARD_H, CONFIG.MAX_CARD_H)

    state.cols = cols
    state.rows = rows
    state.cardW = cardW
    state.cardH = cardH
    state.pageSize = math.max(1, cols * rows)

    GridLayout.CellSize = UDim2.fromOffset(cardW, cardH)
    GridLayout.CellPadding = UDim2.fromOffset(gap, gap)

    local pageChanged = false
    local pages = math.max(1, math.ceil(#state.view / state.pageSize))
    if state.page > pages then
        state.page = pages
        pageChanged = true
    end

    if state.open and refreshView then
        refreshView()
    end

    if pageChanged and updateFooter then
        updateFooter()
    end
end

Root:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
    applyLayout()
end)


------------------------------------------------------------------------
-- rendering helpers
------------------------------------------------------------------------

local sortButtons = {}
local function refreshSortStyles() end
local function primeGearCache() end
local function fetchGearThumbs() end

local function makeEnergyOrb(parent, color, diameter, seed)
    seed = seed or 7

    -- ชั้นเรืองแสงด้านนอก
    for layer = 4, 1, -1 do
        local size = math.floor(diameter * (0.55 + layer * 0.21))
        local glow = create("Frame", {
            AnchorPoint = Vector2.new(0.5, 0.5),
            Position = UDim2.fromScale(0.5, 0.5),
            Size = UDim2.fromOffset(size, size),
            BackgroundColor3 = color,
            BackgroundTransparency = 0.90 + layer * 0.017,
            BorderSizePixel = 0,
            ZIndex = 5,
        }, parent)
        corner(9999, glow)
    end

    -- วงแหวนบาง
    local ring = create("Frame", {
        AnchorPoint = Vector2.new(0.5, 0.5),
        Position = UDim2.fromScale(0.5, 0.5),
        Size = UDim2.fromOffset(math.floor(diameter * 0.98), math.floor(diameter * 0.98)),
        BackgroundTransparency = 1,
        BorderSizePixel = 0,
        ZIndex = 6,
    }, parent)
    corner(9999, ring)
    create("UIStroke", {
        Color = color,
        Transparency = 0.70,
        Thickness = 1,
    }, ring)

    -- แกนกลางแบบไล่สี
    local coreSize = math.max(10, math.floor(diameter * 0.62))
    local core = create("Frame", {
        AnchorPoint = Vector2.new(0.5, 0.5),
        Position = UDim2.fromScale(0.5, 0.5),
        Size = UDim2.fromOffset(coreSize, coreSize),
        BackgroundColor3 = color,
        BorderSizePixel = 0,
        ZIndex = 6,
    }, parent)
    corner(9999, core)

    create("UIGradient", {
        Rotation = 125,
        Color = ColorSequence.new({
            ColorSequenceKeypoint.new(0.00, color:Lerp(Color3.new(1, 1, 1), 0.58)),
            ColorSequenceKeypoint.new(0.52, color),
            ColorSequenceKeypoint.new(1.00, color:Lerp(Color3.new(0, 0, 0), 0.55)),
        }),
    }, core)

    create("UIStroke", {
        Color = Color3.new(1, 1, 1),
        Transparency = 0.84,
        Thickness = 1,
    }, core)

    -- ประกาย
    local shineSize = math.max(3, math.floor(coreSize * 0.22))
    local shine = create("Frame", {
        AnchorPoint = Vector2.new(0.5, 0.5),
        Position = UDim2.fromScale(0.36, 0.31),
        Size = UDim2.fromOffset(shineSize, shineSize),
        BackgroundColor3 = Color3.new(1, 1, 1),
        BackgroundTransparency = 0.5,
        BorderSizePixel = 0,
        ZIndex = 7,
    }, core)
    corner(9999, shine)

    -- จุดพลังงานรอบนอก
    for index = 1, 3 do
        local angle = seed * 1.37 + index * 2.09
        local sparkSize = 2 + (index % 2)
        local spark = create("Frame", {
            AnchorPoint = Vector2.new(0.5, 0.5),
            Position = UDim2.fromScale(0.5 + math.cos(angle) * 0.37, 0.5 + math.sin(angle) * 0.27),
            Size = UDim2.fromOffset(sparkSize, sparkSize),
            BackgroundColor3 = color:Lerp(Color3.new(1, 1, 1), 0.35),
            BackgroundTransparency = 0.25,
            BorderSizePixel = 0,
            ZIndex = 7,
        }, parent)
        corner(9999, spark)
    end
end

local function addMediaArt(media, entry, mediaH, info)
    if entry.image and entry.image ~= "" then
        create("ImageLabel", {
            Name = "Art",
            AnchorPoint = Vector2.new(0.5, 0.5),
            Position = UDim2.fromScale(0.5, 0.5),
            Size = UDim2.fromScale(0.93, 0.93),
            BackgroundTransparency = 1,
            Image = entry.image,
            ImageColor3 = Color3.new(1, 1, 1),
            ScaleType = Enum.ScaleType.Fit,
            ZIndex = 5,
        }, media)
    elseif entry.kind == "aura" or entry.kind == "mount" then
        makeEnergyOrb(media, entry.accent or info.color, math.floor(mediaH * 0.70), #tostring(entry.id))
    elseif entry.kind == "gear" then
        makeEnergyOrb(media, info.color, math.floor(mediaH * 0.64), #tostring(entry.id))
    else
        makeEnergyOrb(media, info.color, math.floor(mediaH * 0.52), #tostring(entry.id))
    end
end

local function addBadge(parent, text, color, x, y)
    local width = math.ceil(textWidth(text, 8, Enum.Font.GothamBold)) + 12
    local chip = create("Frame", {
        Position = UDim2.fromOffset(x, y),
        Size = UDim2.fromOffset(width, 16),
        BackgroundColor3 = color,
        BackgroundTransparency = 0.80,
        BorderSizePixel = 0,
        ZIndex = 7,
    }, parent)
    corner(5, chip)

    create("TextLabel", {
        Size = UDim2.fromScale(1, 1),
        BackgroundTransparency = 1,
        Text = text,
        Font = Enum.Font.GothamBold,
        TextSize = 8,
        TextColor3 = color:Lerp(Color3.new(1, 1, 1), 0.42),
        ZIndex = 8,
    }, chip)

    return width
end

local function makeCard(entry)
    local w, h = state.cardW, state.cardH
    local info = rarityInfo(entry.rarity)
    local mediaH = math.floor(h * 0.52)

    local card = create("Frame", {
        Name = entry.kind .. "_" .. tostring(entry.id),
        LayoutOrder = #Grid:GetChildren(),
        BackgroundColor3 = Color3.fromRGB(10, 15, 25),
        BackgroundTransparency = 0.02,
        BorderSizePixel = 0,
        ZIndex = 4,
    }, Grid)
    corner(10, card)

    create("UIGradient", {
        Rotation = 90,
        Color = ColorSequence.new({
            ColorSequenceKeypoint.new(0, Color3.fromRGB(14, 21, 34)),
            ColorSequenceKeypoint.new(1, Color3.fromRGB(8, 12, 21)),
        }),
    }, card)

    local cardStroke = stroke(info.color, 0.62, 1.2, card)

    local strip = create("Frame", {
        Name = "Strip",
        Position = UDim2.fromOffset(10, 0),
        Size = UDim2.new(1, -20, 0, 2),
        BackgroundColor3 = info.color,
        BackgroundTransparency = 0.2,
        BorderSizePixel = 0,
        ZIndex = 6,
    }, card)
    corner(9999, strip)

    local media = create("Frame", {
        Name = "Media",
        Position = UDim2.fromOffset(7, 7),
        Size = UDim2.new(1, -14, 0, mediaH),
        BackgroundColor3 = Color3.fromRGB(12, 18, 30),
        BackgroundTransparency = 0.10,
        BorderSizePixel = 0,
        ZIndex = 5,
    }, card)
    corner(8, media)

    create("UIStroke", {
        Color = info.color,
        Transparency = 0.82,
        Thickness = 1,
    }, media)

    -- halo ด้านหลังรูป
    for layer = 1, 2 do
        local size = math.floor(mediaH * (0.95 - layer * 0.22))
        local halo = create("Frame", {
            AnchorPoint = Vector2.new(0.5, 0.5),
            Position = UDim2.fromScale(0.5, 0.5),
            Size = UDim2.fromOffset(size, size),
            BackgroundColor3 = info.color,
            BackgroundTransparency = 0.90 + layer * 0.012,
            BorderSizePixel = 0,
            ZIndex = 5,
        }, media)
        corner(9999, halo)
    end

    -- เงาดำด้านล่างของภาพ ให้ badge อ่านง่าย
    local scrim = create("Frame", {
        Name = "Scrim",
        Position = UDim2.new(0, 0, 1, -30),
        Size = UDim2.new(1, 0, 0, 30),
        BackgroundColor3 = Color3.fromRGB(5, 8, 14),
        BorderSizePixel = 0,
        ZIndex = 6,
    }, media)
    corner(8, scrim)

    create("UIGradient", {
        Rotation = 90,
        Transparency = NumberSequence.new({
            NumberSequenceKeypoint.new(0, 1),
            NumberSequenceKeypoint.new(1, 0.25),
        }),
    }, scrim)

    addMediaArt(media, entry, mediaH, info)

    -- ป้ายมุมขวาบน : น้ำหนัก (units) หรือจำนวนที่มี
    local topRight
    if entry.kind == "unit" then
        topRight = commas(entry.weight) .. " KG"
    elseif (entry.count or 1) > 1 then
        topRight = "x" .. commas(entry.count)
    end

    if topRight then
        local width = math.ceil(textWidth(topRight, 8, Enum.Font.GothamBold)) + 12
        local chip = create("Frame", {
            AnchorPoint = Vector2.new(1, 0),
            Position = UDim2.new(1, -6, 0, 6),
            Size = UDim2.fromOffset(width, 17),
            BackgroundColor3 = Color3.fromRGB(6, 10, 18),
            BackgroundTransparency = 0.25,
            BorderSizePixel = 0,
            ZIndex = 7,
        }, media)
        corner(5, chip)
        create("TextLabel", {
            Size = UDim2.fromScale(1, 1),
            BackgroundTransparency = 1,
            Text = topRight,
            Font = Enum.Font.GothamBold,
            TextSize = 8,
            TextColor3 = Color3.fromRGB(240, 246, 255),
            ZIndex = 8,
        }, chip)
    end

    -- ป้ายมุมซ้ายบน : ระยะเวลาของ potion
    if entry.tag then
        local width = math.ceil(textWidth(entry.tag, 8, Enum.Font.GothamBold)) + 12
        local chip = create("Frame", {
            Position = UDim2.fromOffset(6, 6),
            Size = UDim2.fromOffset(width, 17),
            BackgroundColor3 = info.color,
            BackgroundTransparency = 0.72,
            BorderSizePixel = 0,
            ZIndex = 7,
        }, media)
        corner(5, chip)
        create("TextLabel", {
            Size = UDim2.fromScale(1, 1),
            BackgroundTransparency = 1,
            Text = entry.tag,
            Font = Enum.Font.GothamBold,
            TextSize = 8,
            TextColor3 = Color3.fromRGB(246, 250, 255),
            ZIndex = 8,
        }, chip)
    end

    -- badges : ขนาด / mutation / grade (วัดความกว้างจริงก่อนวาด)
    if entry.kind == "unit" then
        local badges = {}

        local sizeLabel = SIZE_LABEL[entry.sizeId]
        if sizeLabel then
            badges[#badges + 1] = { text = sizeLabel, color = info.color }
        end
        if entry.mutation then
            badges[#badges + 1] = { text = string.upper(tostring(entry.mutation)), color = Color3.fromRGB(255, 196, 80) }
        elseif entry.fuse then
            badges[#badges + 1] = { text = "FUSED", color = Color3.fromRGB(160, 130, 255) }
        end
        if entry.grade then
            badges[#badges + 1] = { text = tostring(entry.grade), color = Color3.fromRGB(255, 214, 92) }
        end

        local bx = 6
        local maxX = w - 20
        for index, badge in ipairs(badges) do
            if index > 2 then break end
            local width = math.ceil(textWidth(badge.text, 8, Enum.Font.GothamBold)) + 12
            if bx + width <= maxX then
                addBadge(media, badge.text, badge.color, bx, mediaH - 22)
                bx += width + 4
            end
        end
    end

    -- name
    local nameSize = (w >= 146) and 12 or 11
    create("TextLabel", {
        Name = "Name",
        Position = UDim2.fromOffset(9, mediaH + 10),
        Size = UDim2.new(1, -18, 0, 34),
        BackgroundTransparency = 1,
        Text = entry.name,
        Font = Enum.Font.GothamBold,
        TextSize = nameSize,
        TextColor3 = Color3.fromRGB(234, 241, 252),
        TextWrapped = true,
        TextTruncate = Enum.TextTruncate.AtEnd,
        TextXAlignment = Enum.TextXAlignment.Left,
        TextYAlignment = Enum.TextYAlignment.Top,
        ZIndex = 6,
    }, card)

    -- บรรทัดรายละเอียดใต้ชื่อ เช่น ระยะเวลา potion / ช่องสวมใส่ / แพ็คที่มา
    create("TextLabel", {
        Name = "Detail",
        Position = UDim2.fromOffset(9, mediaH + 42),
        Size = UDim2.new(1, -18, 0, 11),
        BackgroundTransparency = 1,
        Text = entry.sub or "",
        Font = Enum.Font.Gotham,
        TextSize = 10,
        TextColor3 = Color3.fromRGB(150, 166, 190),
        TextXAlignment = Enum.TextXAlignment.Left,
        TextTruncate = Enum.TextTruncate.AtEnd,
        ZIndex = 6,
    }, card)

    -- meta row
    create("TextLabel", {
        Name = "Rarity",
        AnchorPoint = Vector2.new(0, 1),
        Position = UDim2.new(0, 9, 1, -8),
        Size = UDim2.new(0.46, -9, 0, 12),
        BackgroundTransparency = 1,
        Text = string.upper(entry.rarity),
        Font = Enum.Font.GothamBold,
        TextSize = 8,
        TextColor3 = info.color,
        TextXAlignment = Enum.TextXAlignment.Left,
        ZIndex = 6,
    }, card)

    create("TextLabel", {
        Name = "Foot",
        AnchorPoint = Vector2.new(1, 1),
        Position = UDim2.new(1, -9, 1, -8),
        Size = UDim2.new(0.54, -9, 0, 12),
        BackgroundTransparency = 1,
        Text = entry.foot or "",
        Font = Enum.Font.Gotham,
        TextSize = 8,
        TextColor3 = Color3.fromRGB(128, 144, 168),
        TextXAlignment = Enum.TextXAlignment.Right,
        TextTruncate = Enum.TextTruncate.AtEnd,
        ZIndex = 6,
    }, card)

    card.MouseEnter:Connect(function()
        TweenService:Create(cardStroke, TweenInfo.new(0.14), { Transparency = 0.18 }):Play()
        TweenService:Create(card, TweenInfo.new(0.14), { BackgroundTransparency = 0 }):Play()
    end)

    card.MouseLeave:Connect(function()
        TweenService:Create(cardStroke, TweenInfo.new(0.18), { Transparency = 0.62 }):Play()
        TweenService:Create(card, TweenInfo.new(0.18), { BackgroundTransparency = 0.02 }):Play()
    end)
end

function renderGrid()
    for _, child in ipairs(Grid:GetChildren()) do
        if child:IsA("Frame") then
            child:Destroy()
        end
    end

    local total = #state.view
    local pages = math.max(1, math.ceil(total / math.max(1, state.pageSize)))
    state.page = math.clamp(state.page, 1, pages)

    local first = (state.page - 1) * state.pageSize + 1
    local last = math.min(total, state.page * state.pageSize)

    for index = first, last do
        makeCard(state.view[index])
    end

    updateFooter()
    updateEmpty()
end

function updateFooter()
    local pages = math.max(1, math.ceil(#state.view / math.max(1, state.pageSize)))
    PageLabel.Text = state.page .. " / " .. pages
    PreviousButton.BackgroundTransparency = state.page > 1 and 0 or 0.55
    NextButton.BackgroundTransparency = state.page < pages and 0 or 0.55
end

function updateStats()
    local units = #state.data.units
    local items = #state.data.items
    local gears = #state.data.gears
    local auras = #state.data.auras

    StatsText.Text = string.format(
        "%s UNITS    /    %s ITEM TYPES    /    %s GEARS    /    %s AURAS        -        %s KG COLLECTED",
        commas(units), commas(items), commas(gears), commas(auras), commas(state.totalWeight)
    )
end

function updateTabCounts()
    for _, def in ipairs(TAB_DEFS) do
        local label = tabCountLabels[def.key]
        if label then
            label.Text = tostring(#(state.data[def.key] or {}))
        end
    end
end

function updateEmpty()
    local tab = state.activeTab
    local source = state.data[tab] or {}

    if #source == 0 then
        Empty.Visible = true
        EmptyIcon.Image = TAB_BY_KEY[tab].icon
        EmptyIcon.ImageColor3 = TAB_BY_KEY[tab].accent
        if tab == "mounts" then
            EmptyTitle.Text = "NO MOUNTS YET"
            EmptyText.Text = "Mounts you own will appear here."
        elseif tab == "packs" then
            EmptyTitle.Text = "NO UNOPENED PACKS"
            EmptyText.Text = "Everything is opened. New packs will show up here."
        elseif tab == "units" then
            EmptyTitle.Text = "NO UNITS YET"
            EmptyText.Text = "Hatched characters will appear here."
        elseif tab == "gears" then
            EmptyTitle.Text = "NO GEARS YET"
            EmptyText.Text = "Equipable accessories you own will appear here."
        elseif tab == "auras" then
            EmptyTitle.Text = "NO AURAS YET"
            EmptyText.Text = "Auras you own will appear here."
        else
            EmptyTitle.Text = "NO ITEMS YET"
            EmptyText.Text = "Potions, spins and shards you own will appear here."
        end
        return
    end

    if #state.view == 0 then
        Empty.Visible = true
        EmptyIcon.Image = TAB_BY_KEY[tab].icon
        EmptyIcon.ImageColor3 = TAB_BY_KEY[tab].accent
        EmptyTitle.Text = "NO MATCHES"
        EmptyText.Text = "Try a different search or rarity filter."
        return
    end

    Empty.Visible = false
end

function refreshView()
    applyView()
    renderGrid()
    updateStats()
    updateTabCounts()
end

function buildChips()
    for _, child in ipairs(ChipScroll:GetChildren()) do
        if child:IsA("TextButton") then
            child:Destroy()
        end
    end

    local source = state.data[state.activeTab] or {}
    local counts = {}
    for _, entry in ipairs(source) do
        counts[entry.rarity] = (counts[entry.rarity] or 0) + 1
    end

    local rarities = {}
    for name, count in pairs(counts) do
        rarities[#rarities + 1] = { name = name, count = count }
    end
    table.sort(rarities, function(a, b)
        local orderA = rarityInfo(a.name).order
        local orderB = rarityInfo(b.name).order
        if orderA == orderB then return a.name < b.name end
        return orderA > orderB
    end)

    local entries = { { name = "ALL", count = #source } }
    for _, entry in ipairs(rarities) do
        entries[#entries + 1] = entry
    end

    for index, entry in ipairs(entries) do
        local selected = state.filter == entry.name
        local color = entry.name == "ALL" and Color3.fromRGB(110, 190, 255) or rarityInfo(entry.name).color
        local text = entry.name .. "  " .. tostring(entry.count)
        local width = math.clamp(math.floor(16 + #text * 5.5), 58, 168)

        local chip = create("TextButton", {
            Name = entry.name,
            LayoutOrder = index,
            Size = UDim2.fromOffset(width, 26),
            BackgroundColor3 = selected and color or Color3.fromRGB(17, 23, 35),
            BackgroundTransparency = selected and 0.78 or 0.05,
            BorderSizePixel = 0,
            Text = text,
            Font = Enum.Font.GothamBold,
            TextSize = 9,
            TextColor3 = selected and Color3.fromRGB(246, 250, 255) or Color3.fromRGB(170, 184, 204),
            TextTruncate = Enum.TextTruncate.AtEnd,
            AutoButtonColor = false,
            ZIndex = 5,
        }, ChipScroll)

        corner(7, chip)
        if selected then
            stroke(color, 0.25, 1, chip)
        end

        chip.MouseButton1Click:Connect(function()
            state.filter = entry.name
            state.page = 1
            buildChips()
            refreshView()
        end)
    end
end

function buildSortButtons()
    for _, child in ipairs(SortHolder:GetChildren()) do
        if child:IsA("TextButton") then
            child:Destroy()
        end
    end
    sortButtons = {}

    local options
    if state.activeTab == "units" then
        options = {
            { key = "WEIGHT", label = "KG" },
            { key = "RARITY", label = "RARE" },
            { key = "NEW", label = "NEW" },
            { key = "NAME", label = "A-Z" },
        }
    else
        local maxCount = 0
        for _, entry in ipairs(state.data[state.activeTab] or {}) do
            maxCount = math.max(maxCount, entry.count or 1)
        end

        options = {}
        if maxCount > 1 then
            options[#options + 1] = { key = "COUNT", label = "COUNT" }
        end
        options[#options + 1] = { key = "RARITY", label = "RARE" }
        options[#options + 1] = { key = "NAME", label = "A-Z" }

        local valid = false
        for _, option in ipairs(options) do
            if option.key == state.sort then valid = true break end
        end
        if not valid then state.sort = "RARITY" end
    end

    for index, option in ipairs(options) do
        local width = (option.key == "COUNT") and 56 or 46
        local button = create("TextButton", {
            Name = option.key,
            LayoutOrder = index,
            Size = UDim2.fromOffset(width, 26),
            BackgroundColor3 = Color3.fromRGB(17, 23, 35),
            BackgroundTransparency = 0.05,
            BorderSizePixel = 0,
            Text = option.label,
            Font = Enum.Font.GothamBold,
            TextSize = 9,
            TextColor3 = Color3.fromRGB(170, 184, 204),
            AutoButtonColor = false,
            ZIndex = 5,
        }, SortHolder)

        corner(7, button)

        button.MouseButton1Click:Connect(function()
            state.sort = option.key
            state.page = 1
            refreshSortStyles()
            refreshView()
        end)

        sortButtons[option.key] = button
    end

    refreshSortStyles()
end

function refreshSortStyles()
    for key, button in pairs(sortButtons) do
        local selected = state.sort == key
        button.BackgroundColor3 = selected and Color3.fromRGB(45, 110, 235) or Color3.fromRGB(17, 23, 35)
        button.BackgroundTransparency = selected and 0.2 or 0.05
        button.TextColor3 = selected and Color3.fromRGB(245, 250, 255) or Color3.fromRGB(170, 184, 204)
    end
end


------------------------------------------------------------------------
-- gear thumbnails (Roblox thumbnails API + cache ลงดิสก์)
------------------------------------------------------------------------

primeGearCache = function()
    if type(isfile) ~= "function" or type(getcustomasset) ~= "function" then return end
    for _, entry in ipairs(state.data.gears) do
        if (not entry.image or entry.image == "") and entry.asset then
            local path = "iv_gear_" .. tostring(entry.asset) .. ".png"
            local okCall, exists = pcall(isfile, path)
            if okCall and exists then
                local okAsset, assetPath = pcall(getcustomasset, path)
                if okAsset and assetPath then
                    entry.image = assetPath
                    state.gearImages[entry.id] = assetPath
                end
            end
        end
    end
end

fetchGearThumbs = function()
    if state.fetchStarted then return end
    if type(request) ~= "function" or type(writefile) ~= "function" or type(getcustomasset) ~= "function" then
        return
    end

    local wanted = {}
    for _, entry in ipairs(state.data.gears) do
        if entry.asset and (not state.gearImages[entry.id]) then
            wanted[#wanted + 1] = entry
        end
    end
    if #wanted == 0 then return end

    state.fetchStarted = true

    task.spawn(function()
        pcall(function()
            for start = 1, #wanted, 40 do
                local ids = {}
                for index = start, math.min(start + 39, #wanted) do
                    ids[#ids + 1] = tostring(wanted[index].asset)
                end

                local url = "https://thumbnails.roblox.com/v1/assets?assetIds="
                    .. table.concat(ids, ",")
                    .. "&size=150x150&format=Png"

                local response = request({ Url = url, Method = "GET" })
                if type(response) == "table" and response.Success then
                    local okDecode, decoded = pcall(function()
                        return HttpService:JSONDecode(response.Body)
                    end)

                    if okDecode and type(decoded) == "table" then
                        for _, info in ipairs(decoded.data or {}) do
                            if info.state == "Completed" and info.imageUrl then
                                local image = request({ Url = info.imageUrl, Method = "GET" })
                                if type(image) == "table" and image.Success then
                                    local target = tonumber(info.targetId)
                                    local gearId = target and state.gearByAsset[target]
                                    if gearId then
                                        local path = "iv_gear_" .. tostring(target) .. ".png"
                                        pcall(writefile, path, image.Body)
                                        local okAsset, assetPath = pcall(getcustomasset, path)
                                        if okAsset and assetPath then
                                            state.gearImages[gearId] = assetPath
                                        end
                                    end
                                end
                            end
                        end
                    end
                end
            end
        end)

        state.fetchStarted = false

        if state.open and not state.cleaned then
            refreshData()
            primeGearCache()
            if state.activeTab == "gears" then
                refreshView()
            end
        end
    end)
end

------------------------------------------------------------------------
-- tabs / open / close
------------------------------------------------------------------------

local function updateTabs()
    for key, tab in pairs(tabButtons) do
        local active = key == state.activeTab
        tab.button.BackgroundColor3 = active and Color3.fromRGB(22, 32, 50) or Color3.fromRGB(20, 28, 43)
        tab.button.BackgroundTransparency = active and 0.05 or 0.82
        tab.bar.Visible = active
        tab.icon.ImageColor3 = active and tab.def.accent or Color3.fromRGB(150, 162, 182)
        tab.icon.ImageTransparency = active and 0 or 0.15
        tab.label.TextColor3 = active and Color3.fromRGB(240, 246, 255) or Color3.fromRGB(172, 186, 206)
        tab.count.TextColor3 = active and tab.def.accent or Color3.fromRGB(118, 134, 158)
    end
end

function setTab(key)
    if not TAB_BY_KEY[key] then return end
    if state.activeTab == key then return end

    state.activeTab = key
    state.filter = "ALL"
    state.page = 1
    state.search = ""
    SearchBox.Text = ""
    state.sort = (key == "units") and "WEIGHT" or "RARITY"

    updateTabs()
    buildChips()
    buildSortButtons()
    refreshView()

    if key == "gears" then
        fetchGearThumbs()
    end
end

function openVault()
    if state.open then return end
    state.open = true
    Root.Visible = true
    OpenButton.Visible = false

    if CONFIG.LOW_MODE then
        state.savedCap = getFpsCap()
        state.renderOff = CONFIG.DISABLE_3D and set3dRendering(false) or false
        setFpsCap(CONFIG.LOW_FPS)
    end

    applyLayout()
    refreshData()
    primeGearCache()
    updateTabs()
    buildChips()
    buildSortButtons()
    refreshView()

    if state.activeTab == "gears" then
        fetchGearThumbs()
    end
end

function closeVault()
    if not state.open then return end
    state.open = false

    if UIS:GetFocusedTextBox() then
        UIS:GetFocusedTextBox():ReleaseFocus()
    end

    if CONFIG.LOW_MODE then
        if state.renderOff then
            set3dRendering(true)
            state.renderOff = false
        end
        if state.savedCap then
            setFpsCap(state.savedCap)
            state.savedCap = nil
        end
    end

    Root.Visible = false
    OpenButton.Visible = CONFIG.SHOW_BUTTON
end

function toggleVault()
    if state.open then
        closeVault()
    else
        openVault()
    end
end

------------------------------------------------------------------------
-- wiring
------------------------------------------------------------------------

OpenButton.MouseButton1Click:Connect(openVault)
CloseButton.MouseButton1Click:Connect(closeVault)

PreviousButton.MouseButton1Click:Connect(function()
    if state.page > 1 then
        state.page -= 1
        renderGrid()
    end
end)

NextButton.MouseButton1Click:Connect(function()
    local pages = math.max(1, math.ceil(#state.view / math.max(1, state.pageSize)))
    if state.page < pages then
        state.page += 1
        renderGrid()
    end
end)

local searchToken = 0
SearchBox:GetPropertyChangedSignal("Text"):Connect(function()
    searchToken += 1
    local token = searchToken

    task.delay(0.15, function()
        if token ~= searchToken or state.cleaned then return end
        local text = SearchBox.Text:lower():gsub("^%s+", ""):gsub("%s+$", "")
        state.search = text
        state.page = 1
        refreshView()
    end)
end)

local inputConnection = UIS.InputBegan:Connect(function(input, processed)
    if input.KeyCode == CONFIG.TOGGLE_KEY then
        toggleVault()
        return
    end

    if processed then return end

    if input.KeyCode == Enum.KeyCode.Escape and state.open then
        local focused = UIS:GetFocusedTextBox()
        if focused then
            focused:ReleaseFocus()
            return
        end
        closeVault()
    end
end)

local pollThread = task.spawn(function()
    while not state.cleaned do
        task.wait(CONFIG.POLL_INTERVAL)
        if state.open then
            local before = state.signature
            refreshData()
            if state.signature ~= before then
                primeGearCache()
                buildChips()
                refreshView()
            end
        end
    end
end)

------------------------------------------------------------------------
-- cleanup / api
------------------------------------------------------------------------

local api

local function cleanup()
    if state.cleaned then return end
    state.cleaned = true

    if state.renderOff then
        set3dRendering(true)
        state.renderOff = false
    end
    if state.savedCap then
        setFpsCap(state.savedCap)
        state.savedCap = nil
    end

    if inputConnection then
        pcall(function() inputConnection:Disconnect() end)
    end

    pcall(function() ScreenGui:Destroy() end)

    if rawget(_G, "__INVENTORY_VAULT__") == api then
        _G.__INVENTORY_VAULT__ = nil
    end
end

api = {
    state   = state,
    open    = openVault,
    close   = closeVault,
    toggle  = toggleVault,
    setTab  = setTab,
    cleanup = cleanup,
    refresh = function()
        refreshData()
        primeGearCache()
        refreshView()
    end,
    summary = function()
        return string.format(
            "units=%d items=%d gears=%d mounts=%d packs=%d auras=%d",
            #state.data.units, #state.data.items, #state.data.gears,
            #state.data.mounts, #state.data.packs, #state.data.auras
        )
    end,
}

_G.__INVENTORY_VAULT__ = api

------------------------------------------------------------------------
-- persist across teleport
------------------------------------------------------------------------

local function queuePersist()
    if not CONFIG.PERSIST_TELEPORT then return end
    if type(queue_on_teleport) ~= "function" or type(readfile) ~= "function" then return end

    local ok, source = pcall(readfile, CONFIG.SELF_FILE)
    if ok and type(source) == "string" and #source > 400 then
        pcall(queue_on_teleport, source)
        return true
    end

    return false
end

------------------------------------------------------------------------
-- startup
------------------------------------------------------------------------

refreshData()
primeGearCache()
updateTabs()
buildChips()
buildSortButtons()
applyLayout()
refreshView()

OpenButton.Visible = CONFIG.SHOW_BUTTON

task.delay(1.5, function()
    if not state.cleaned then
        fetchGearThumbs()
    end
end)

local queued = queuePersist()

print(string.format(
    "[INVENTORY VAULT] Loaded - %d units, %d items, %d gears, %d auras | %s toggle | teleport persist: %s",
    #state.data.units, #state.data.items, #state.data.gears, #state.data.auras,
    CONFIG.TOGGLE_KEY.Name, queued and "ON" or "OFF"
))

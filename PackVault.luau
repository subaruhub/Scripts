--[[
    PACK VAULT — inventory showcase
    ------------------------------------------------------------------
    อ่านของจริงจาก DataReceiver > Inventory.Packs.Backpack
    แล้วแสดงเป็นหน้า "black screen" สวย ๆ : header / filter rarity /
    search / sort / การ์ดแพ็คพร้อม rarity, weight, size, mutation, grade

    เปิด-ปิด : ปุ่ม PACK VAULT มุมขวาบน หรือ RightAlt
    ขณะเปิด  : ปิด 3D rendering + ลด FPS (ปรับได้ใน CONFIG)

    ไม่เขียนไฟล์ / ไม่ queue_on_teleport
]]

local CONFIG = {
    TOGGLE_KEY     = Enum.KeyCode.RightAlt,
    SHOW_BUTTON    = true,
    LOW_MODE       = true,
    LOW_FPS        = 10,
    DISABLE_3D     = true,
    POLL_INTERVAL  = 3,

    MARGIN         = 24,
    SIDEBAR_WIDTH  = 216,
    CARD_MIN_WIDTH = 150,
    CARD_MAX_WIDTH = 210,
    CARD_HEIGHT    = 190,
    CARD_GAP       = 12,
    GRID_ROWS      = 3,
}

local Players          = game:GetService("Players")
local RunService       = game:GetService("RunService")
local UIS              = game:GetService("UserInputService")
local TweenService     = game:GetService("TweenService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local player    = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

------------------------------------------------------------------------
-- utility
------------------------------------------------------------------------

local function new(className, props, parent)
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
    return new("UICorner", { CornerRadius = UDim.new(0, radius) }, parent)
end

local function stroke(color, transparency, thickness, parent)
    return new("UIStroke", {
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

------------------------------------------------------------------------
-- rarity palette
------------------------------------------------------------------------

local RARITY = {
    ["Common"]     = { order = 1,  color = Color3.fromRGB(180, 180, 180) },
    ["Uncommon"]   = { order = 2,  color = Color3.fromRGB(50, 205, 50) },
    ["Rare"]       = { order = 3,  color = Color3.fromRGB(0, 150, 255) },
    ["Epic"]       = { order = 4,  color = Color3.fromRGB(148, 0, 211) },
    ["Legendary"]  = { order = 5,  color = Color3.fromRGB(255, 215, 0) },
    ["Mythical"]   = { order = 6,  color = Color3.fromRGB(255, 79, 216) },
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
    ["???"]        = { order = 0,  color = Color3.fromRGB(122, 134, 154) },
}

local RARITY_ORDER = {
    "Omniversal", "Exclusive", "Primordial", "Supreme", "Absolute", "Cosmic",
    "Eternal", "Immortal", "Godlike", "Divine", "Mythical", "Legendary",
    "Epic", "Rare", "Uncommon", "Common", "???",
}

local FALLBACK_RARITY = { order = 0, color = Color3.fromRGB(140, 158, 186) }

local function rarityInfo(name)
    return RARITY[name] or FALLBACK_RARITY
end

------------------------------------------------------------------------
-- data
------------------------------------------------------------------------

local state = {
    open       = false,
    filter     = "ALL",
    sort       = "WEIGHT",
    search     = "",
    page       = 1,
    items      = {},
    view       = {},
    totalKg    = 0,
    signature  = "",
    savedCap   = nil,
    renderOff  = false,
    cleaned    = false,
    cleanup    = nil,
    lastW      = 0,
    lastH      = 0,
    pageSize   = 18,
}

local function readPacks()
    local ok, dataReceiver = pcall(function()
        return require(ReplicatedStorage.Shared.Modules.DataReceiver)
    end)
    if not ok or type(dataReceiver) ~= "table" then
        return {}, 0
    end

    local playerData = dataReceiver.Data and dataReceiver.Data.Player
    local inventory  = playerData and playerData.Inventory
    local packs      = inventory and inventory.Packs and inventory.Packs.Backpack
    if type(packs) ~= "table" then
        return {}, 0
    end

    local items = {}
    local totalWeight = 0

    for _, pack in pairs(packs) do
        local weight = tonumber(pack.Weight) or 0
        totalWeight += weight
        items[#items + 1] = {
            rarity    = pack.Rarity or "???",
            name      = pack.PackName or "Unknown Pack",
            character = pack.CharacterName or "",
            weight    = weight,
            size      = pack.SizeId or "",
            mutation  = pack.Mutation,
            fuse      = pack.FuseMutation == true,
            grade     = pack.Grade,
            stage     = pack.Stage or "",
            claimed   = tonumber(pack.ClaimedAt) or 0,
        }
    end

    return items, totalWeight
end

------------------------------------------------------------------------
-- build UI
------------------------------------------------------------------------

local ScreenGui = new("ScreenGui", {
    Name = "PackVault",
    ResetOnSpawn = false,
    IgnoreGuiInset = true,
    DisplayOrder = 999999,
    ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
}, playerGui)

local Root = new("Frame", {
    Name = "Root",
    Size = UDim2.fromScale(1, 1),
    BackgroundTransparency = 1,
    Visible = false,
}, ScreenGui)

-- background layers -----------------------------------------------------

local Backdrop = new("Frame", {
    Name = "Backdrop",
    Size = UDim2.fromScale(1, 1),
    BackgroundColor3 = Color3.fromRGB(5, 7, 13),
    BorderSizePixel = 0,
}, Root)

local backdropGradient = new("UIGradient", {
    Rotation = 135,
    Color = ColorSequence.new({
        ColorSequenceKeypoint.new(0.0, Color3.fromRGB(11, 15, 27)),
        ColorSequenceKeypoint.new(0.5, Color3.fromRGB(5, 7, 13)),
        ColorSequenceKeypoint.new(1.0, Color3.fromRGB(17, 11, 32)),
    }),
}, Backdrop)

local function makeGlow(color, size, position, strength)
    strength = strength or 1
    for n = 1, 5 do
        local scale = 0.45 + 0.55 * (n / 5)
        local alpha = (0.12 - (n - 1) * 0.015) * strength

        local glow = new("Frame", {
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

makeGlow(Color3.fromRGB(56, 104, 255), 760, UDim2.fromScale(0.14, 0.85), 1.0)
makeGlow(Color3.fromRGB(146, 78, 255), 660, UDim2.fromScale(0.88, 0.12), 0.8)
makeGlow(Color3.fromRGB(28, 190, 210), 480, UDim2.fromScale(0.62, 0.55), 0.55)

for _ = 1, 90 do
    local px = math.random(1, 2)
    new("Frame", {
        Size = UDim2.fromOffset(px, px),
        Position = UDim2.fromScale(math.random(), math.random()),
        BackgroundColor3 = Color3.fromRGB(175, 198, 255),
        BackgroundTransparency = math.random(55, 92) / 100,
        BorderSizePixel = 0,
        ZIndex = 1,
    }, Root)
end

local function makeVignette(size, position, rotation, from, to)
    local edge = new("Frame", {
        Size = size,
        Position = position,
        BackgroundColor3 = Color3.new(0, 0, 0),
        BorderSizePixel = 0,
        ZIndex = 1,
    }, Root)

    new("UIGradient", {
        Rotation = rotation,
        Transparency = NumberSequence.new({
            NumberSequenceKeypoint.new(0, from),
            NumberSequenceKeypoint.new(1, to),
        }),
    }, edge)
end

makeVignette(UDim2.new(1, 0, 0, 240), UDim2.fromOffset(0, 0), 90, 0.20, 1)
makeVignette(UDim2.new(1, 0, 0, 240), UDim2.new(0, 0, 1, -240), 270, 0.34, 1)
makeVignette(UDim2.new(0, 280, 1, 0), UDim2.fromOffset(0, 0), 0, 0.26, 1)
makeVignette(UDim2.new(0, 280, 1, 0), UDim2.new(1, -280, 0, 0), 180, 0.26, 1)

-- content ---------------------------------------------------------------

local Page = new("CanvasGroup", {
    Name = "Page",
    Size = UDim2.fromScale(1, 1),
    BackgroundTransparency = 1,
    GroupTransparency = 1,
    ZIndex = 2,
}, Root)

local M = CONFIG.MARGIN
local SIDEBAR = CONFIG.SIDEBAR_WIDTH

-- header
local Header = new("Frame", {
    Name = "Header",
    Position = UDim2.fromOffset(M, 20),
    Size = UDim2.new(1, -M * 2, 0, 64),
    BackgroundTransparency = 1,
    ZIndex = 3,
}, Page)

new("TextLabel", {
    Name = "Eyebrow",
    Position = UDim2.fromOffset(2, 0),
    Size = UDim2.fromOffset(220, 14),
    BackgroundTransparency = 1,
    Text = "C O L L E C T I O N",
    Font = Enum.Font.Gotham,
    TextSize = 10,
    TextColor3 = Color3.fromRGB(120, 148, 186),
    TextXAlignment = Enum.TextXAlignment.Left,
}, Header)

new("TextLabel", {
    Name = "Title",
    Position = UDim2.fromOffset(0, 12),
    Size = UDim2.fromOffset(360, 34),
    BackgroundTransparency = 1,
    Text = "PACK VAULT",
    Font = Enum.Font.GothamBlack,
    TextSize = 27,
    TextColor3 = Color3.fromRGB(236, 242, 252),
    TextXAlignment = Enum.TextXAlignment.Left,
}, Header)

local StatsLabel = new("TextLabel", {
    Name = "Stats",
    Position = UDim2.fromOffset(2, 46),
    Size = UDim2.fromOffset(520, 16),
    BackgroundTransparency = 1,
    Text = "Waiting for inventory...",
    Font = Enum.Font.Gotham,
    TextSize = 11,
    TextColor3 = Color3.fromRGB(138, 152, 174),
    TextXAlignment = Enum.TextXAlignment.Left,
}, Header)

local LiveDot = new("Frame", {
    Name = "LiveDot",
    Size = UDim2.fromOffset(7, 7),
    Position = UDim2.new(1, -132, 0, 30),
    BackgroundColor3 = Color3.fromRGB(64, 220, 140),
    BackgroundTransparency = 0.2,
    BorderSizePixel = 0,
    ZIndex = 3,
}, Header)

corner(9999, LiveDot)

new("TextLabel", {
    Name = "Live",
    Position = UDim2.new(1, -120, 0, 24),
    Size = UDim2.fromOffset(60, 18),
    BackgroundTransparency = 1,
    Text = "LIVE",
    Font = Enum.Font.GothamBold,
    TextSize = 9,
    TextColor3 = Color3.fromRGB(110, 214, 165),
    TextXAlignment = Enum.TextXAlignment.Left,
}, Header)

local CloseButton = new("TextButton", {
    Name = "Close",
    Position = UDim2.new(1, -38, 0, 18),
    Size = UDim2.fromOffset(38, 34),
    BackgroundColor3 = Color3.fromRGB(22, 28, 40),
    TextColor3 = Color3.fromRGB(210, 220, 235),
    Text = "X",
    Font = Enum.Font.GothamBold,
    TextSize = 13,
    AutoButtonColor = true,
    ZIndex = 4,
}, Header)

corner(10, CloseButton)
stroke(Color3.fromRGB(52, 64, 84), 0.4, 1, CloseButton)

-- sidebar ---------------------------------------------------------------

local Sidebar = new("Frame", {
    Name = "Sidebar",
    Position = UDim2.fromOffset(M, 96),
    Size = UDim2.new(0, SIDEBAR, 1, -96 - 88),
    BackgroundColor3 = Color3.fromRGB(11, 15, 24),
    BackgroundTransparency = 0.08,
    BorderSizePixel = 0,
    ZIndex = 3,
}, Page)

corner(14, Sidebar)
stroke(Color3.fromRGB(44, 55, 74), 0.45, 1, Sidebar)

local SearchBox = new("TextBox", {
    Name = "Search",
    Position = UDim2.fromOffset(12, 12),
    Size = UDim2.new(1, -24, 0, 34),
    BackgroundColor3 = Color3.fromRGB(17, 23, 35),
    BackgroundTransparency = 0.05,
    BorderSizePixel = 0,
    Text = "",
    PlaceholderText = "Search pack or character...",
    PlaceholderColor3 = Color3.fromRGB(110, 124, 146),
    TextColor3 = Color3.fromRGB(226, 234, 246),
    TextSize = 11,
    Font = Enum.Font.Gotham,
    TextXAlignment = Enum.TextXAlignment.Left,
    ClearTextOnFocus = false,
    ZIndex = 4,
}, Sidebar)

corner(9, SearchBox)
new("UIPadding", { PaddingLeft = UDim.new(0, 10), PaddingRight = UDim.new(0, 10) }, SearchBox)

new("TextLabel", {
    Name = "FilterLabel",
    Position = UDim2.fromOffset(14, 54),
    Size = UDim2.fromOffset(120, 14),
    BackgroundTransparency = 1,
    Text = "R A R I T Y",
    Font = Enum.Font.GothamBold,
    TextSize = 9,
    TextColor3 = Color3.fromRGB(116, 132, 156),
    TextXAlignment = Enum.TextXAlignment.Left,
}, Sidebar)

local ChipHolder = new("Frame", {
    Name = "Chips",
    Position = UDim2.fromOffset(12, 72),
    Size = UDim2.new(1, -24, 0, 256),
    BackgroundTransparency = 1,
    ZIndex = 4,
}, Sidebar)

local chipLayout = new("UIGridLayout", {
    CellSize = UDim2.new(0.5, -3, 0, 24),
    CellPadding = UDim2.fromOffset(6, 6),
    SortOrder = Enum.SortOrder.LayoutOrder,
}, ChipHolder)

new("TextLabel", {
    Name = "SortLabel",
    Position = UDim2.new(0, 14, 1, -76),
    Size = UDim2.fromOffset(120, 14),
    BackgroundTransparency = 1,
    Text = "S O R T   B Y",
    Font = Enum.Font.GothamBold,
    TextSize = 9,
    TextColor3 = Color3.fromRGB(116, 132, 156),
    TextXAlignment = Enum.TextXAlignment.Left,
}, Sidebar)

local SortHolder = new("Frame", {
    Name = "Sorts",
    Position = UDim2.new(0, 12, 1, -54),
    Size = UDim2.new(1, -24, 0, 28),
    BackgroundTransparency = 1,
    ZIndex = 4,
}, Sidebar)

new("UIListLayout", {
    FillDirection = Enum.FillDirection.Horizontal,
    Padding = UDim.new(0, 5),
    SortOrder = Enum.SortOrder.LayoutOrder,
}, SortHolder)

-- main grid -------------------------------------------------------------

local Main = new("Frame", {
    Name = "Main",
    Position = UDim2.fromOffset(M + SIDEBAR + 14, 96),
    Size = UDim2.new(1, -(M * 2 + SIDEBAR + 14), 1, -96 - 88),
    BackgroundTransparency = 1,
    ZIndex = 3,
}, Page)

local Grid = new("Frame", {
    Name = "Grid",
    Size = UDim2.new(1, 0, 1, -40),
    BackgroundTransparency = 1,
    ZIndex = 3,
}, Main)

local GridLayout = new("UIGridLayout", {
    CellSize = UDim2.fromOffset(180, CONFIG.CARD_HEIGHT),
    CellPadding = UDim2.fromOffset(CONFIG.CARD_GAP, CONFIG.CARD_GAP),
    SortOrder = Enum.SortOrder.LayoutOrder,
}, Grid)

local EmptyLabel = new("TextLabel", {
    Name = "Empty",
    Size = UDim2.fromScale(1, 1),
    BackgroundTransparency = 1,
    Text = "No packs match this view.",
    Font = Enum.Font.Gotham,
    TextSize = 13,
    TextColor3 = Color3.fromRGB(120, 134, 156),
    Visible = false,
    ZIndex = 4,
}, Grid)

-- footer ----------------------------------------------------------------

local Footer = new("Frame", {
    Name = "Footer",
    Position = UDim2.new(0, M + SIDEBAR + 14, 1, -64),
    Size = UDim2.new(1, -(M * 2 + SIDEBAR + 14), 0, 36),
    BackgroundTransparency = 1,
    ZIndex = 3,
}, Page)

local HintLabel = new("TextLabel", {
    Name = "Hint",
    Position = UDim2.fromOffset(2, 8),
    Size = UDim2.fromOffset(260, 20),
    BackgroundTransparency = 1,
    Text = "RIGHT ALT / BUTTON = CLOSE",
    Font = Enum.Font.Gotham,
    TextSize = 9,
    TextColor3 = Color3.fromRGB(104, 118, 140),
    TextXAlignment = Enum.TextXAlignment.Left,
}, Footer)

local PreviousButton = new("TextButton", {
    Name = "Prev",
    Position = UDim2.new(1, -156, 0, 3),
    Size = UDim2.fromOffset(38, 30),
    BackgroundColor3 = Color3.fromRGB(20, 26, 37),
    TextColor3 = Color3.fromRGB(198, 210, 228),
    Text = "<",
    Font = Enum.Font.GothamBold,
    TextSize = 13,
    AutoButtonColor = true,
    ZIndex = 4,
}, Footer)

corner(9, PreviousButton)
stroke(Color3.fromRGB(46, 58, 78), 0.45, 1, PreviousButton)

local PageLabel = new("TextLabel", {
    Name = "PageLabel",
    Position = UDim2.new(1, -114, 0, 3),
    Size = UDim2.fromOffset(74, 30),
    BackgroundTransparency = 1,
    Text = "1 / 1",
    Font = Enum.Font.GothamBold,
    TextSize = 11,
    TextColor3 = Color3.fromRGB(196, 208, 226),
}, Footer)

local NextButton = new("TextButton", {
    Name = "Next",
    Position = UDim2.new(1, -38, 0, 3),
    Size = UDim2.fromOffset(38, 30),
    BackgroundColor3 = Color3.fromRGB(20, 26, 37),
    TextColor3 = Color3.fromRGB(198, 210, 228),
    Text = ">",
    Font = Enum.Font.GothamBold,
    TextSize = 13,
    AutoButtonColor = true,
    ZIndex = 4,
}, Footer)

corner(9, NextButton)
stroke(Color3.fromRGB(46, 58, 78), 0.45, 1, NextButton)

-- floating open button (when closed) ------------------------------------

local OpenButton = new("TextButton", {
    Name = "Open",
    AnchorPoint = Vector2.new(1, 0),
    Position = UDim2.new(1, -16, 0, 16),
    Size = UDim2.fromOffset(126, 34),
    BackgroundColor3 = Color3.fromRGB(12, 16, 24),
    BackgroundTransparency = 0.05,
    TextColor3 = Color3.fromRGB(214, 226, 242),
    Text = "PACK VAULT",
    Font = Enum.Font.GothamBold,
    TextSize = 11,
    AutoButtonColor = true,
    Visible = CONFIG.SHOW_BUTTON,
    ZIndex = 10,
}, ScreenGui)

corner(10, OpenButton)
stroke(Color3.fromRGB(56, 68, 90), 0.35, 1, OpenButton)

local OpenDot = new("Frame", {
    Name = "Dot",
    Size = UDim2.fromOffset(6, 6),
    Position = UDim2.new(0, 12, 0.5, -3),
    BackgroundColor3 = Color3.fromRGB(56, 189, 248),
    BorderSizePixel = 0,
    ZIndex = 11,
}, OpenButton)

corner(9999, OpenDot)

new("UIPadding", { PaddingLeft = UDim.new(0, 24) }, OpenButton)

------------------------------------------------------------------------
-- rendering
------------------------------------------------------------------------

local chipButtons = {}
local sortButtons = {}

local function updateHeader()
    local count = #state.items
    local total = state.totalKg
    StatsLabel.Text = string.format(
        "%s PACKS   /   %s KG   /   %d MATCH",
        commas(count), commas(total), #state.view
    )
end

local function buildChips()
    for _, button in ipairs(chipButtons) do
        button:Destroy()
    end
    chipButtons = {}

    local counts = { ALL = #state.items }
    for _, item in ipairs(state.items) do
        counts[item.rarity] = (counts[item.rarity] or 0) + 1
    end

    local entries = { { name = "ALL", count = counts.ALL or 0 } }
    for _, name in ipairs(RARITY_ORDER) do
        if (counts[name] or 0) > 0 then
            entries[#entries + 1] = { name = name, count = counts[name] }
        end
    end

    for index, entry in ipairs(entries) do
        local info = entry.name == "ALL" and { color = Color3.fromRGB(120, 200, 255) } or rarityInfo(entry.name)
        local selected = state.filter == entry.name

        local button = new("TextButton", {
            Name = entry.name,
            LayoutOrder = index,
            BackgroundColor3 = selected and info.color or Color3.fromRGB(18, 24, 36),
            BackgroundTransparency = selected and 0.82 or 0.08,
            TextColor3 = selected and Color3.fromRGB(245, 250, 255) or Color3.fromRGB(176, 190, 210),
            Text = string.format("%s  %d", entry.name, entry.count),
            Font = Enum.Font.GothamBold,
            TextSize = 9,
            TextTruncate = Enum.TextTruncate.AtEnd,
            AutoButtonColor = true,
            ZIndex = 4,
        }, ChipHolder)

        corner(7, button)
        if selected then
            stroke(info.color, 0.25, 1, button)
        end

        button.MouseButton1Click:Connect(function()
            state.filter = entry.name
            state.page = 1
            buildChips()
            applyFilter()
        end)

        chipButtons[#chipButtons + 1] = button
    end
end

local function refreshSortButtons()
    for name, button in pairs(sortButtons) do
        local selected = state.sort == name
        button.BackgroundColor3 = selected and Color3.fromRGB(38, 99, 235) or Color3.fromRGB(18, 24, 36)
        button.BackgroundTransparency = selected and 0.15 or 0.08
        button.TextColor3 = selected and Color3.fromRGB(245, 250, 255) or Color3.fromRGB(164, 178, 198)
    end
end

local function buildSortButtons()
    local options = {
        { key = "WEIGHT", label = "KG" },
        { key = "NEWEST", label = "NEW" },
        { key = "RARITY", label = "RARE" },
    }

    for index, option in ipairs(options) do
        local button = new("TextButton", {
            Name = option.key,
            LayoutOrder = index,
            Size = UDim2.fromOffset(56, 28),
            BackgroundColor3 = Color3.fromRGB(18, 24, 36),
            TextColor3 = Color3.fromRGB(164, 178, 198),
            Text = option.label,
            Font = Enum.Font.GothamBold,
            TextSize = 9,
            AutoButtonColor = true,
            ZIndex = 4,
        }, SortHolder)

        corner(7, button)

        button.MouseButton1Click:Connect(function()
            state.sort = option.key
            state.page = 1
            refreshSortButtons()
            applyFilter()
        end)

        sortButtons[option.key] = button
    end

    refreshSortButtons()
end

local function applyFilter()
    local view = {}
    local query = state.search

    for _, item in ipairs(state.items) do
        local rarityOK = state.filter == "ALL" or item.rarity == state.filter
        local searchOK = query == ""
            or string.find(string.lower(item.name), query, 1, true) ~= nil
            or string.find(string.lower(item.character), query, 1, true) ~= nil

        if rarityOK and searchOK then
            view[#view + 1] = item
        end
    end

    table.sort(view, function(a, b)
        if state.sort == "WEIGHT" then
            if a.weight == b.weight then return a.claimed > b.claimed end
            return a.weight > b.weight
        elseif state.sort == "NEWEST" then
            return a.claimed > b.claimed
        else
            local orderA = rarityInfo(a.rarity).order
            local orderB = rarityInfo(b.rarity).order
            if orderA == orderB then return a.weight > b.weight end
            return orderA > orderB
        end
    end)

    state.view = view
    updateHeader()
    renderPage()
end

local function createCard(item, width, height)
    local info = rarityInfo(item.rarity)

    local card = new("Frame", {
        Name = item.rarity,
        BackgroundColor3 = Color3.fromRGB(11, 16, 26),
        BackgroundTransparency = 0.04,
        BorderSizePixel = 0,
        ZIndex = 4,
    }, Grid)

    corner(11, card)
    local cardStroke = stroke(info.color, 0.55, 1.4, card)

    -- rarity bar
    local bar = new("Frame", {
        Size = UDim2.new(1, -20, 0, 3),
        Position = UDim2.fromOffset(10, 0),
        BackgroundColor3 = info.color,
        BorderSizePixel = 0,
        ZIndex = 5,
    }, card)
    corner(9999, bar)

    if item.rarity == "Omniversal" then
        new("UIGradient", {
            Color = ColorSequence.new({
                ColorSequenceKeypoint.new(0.00, Color3.fromRGB(255, 92, 138)),
                ColorSequenceKeypoint.new(0.25, Color3.fromRGB(255, 215, 0)),
                ColorSequenceKeypoint.new(0.50, Color3.fromRGB(64, 220, 140)),
                ColorSequenceKeypoint.new(0.75, Color3.fromRGB(56, 189, 248)),
                ColorSequenceKeypoint.new(1.00, Color3.fromRGB(167, 139, 250)),
            }),
        }, bar)
    end

    new("TextLabel", {
        Position = UDim2.fromOffset(10, 8),
        Size = UDim2.new(1, -20, 0, 18),
        BackgroundTransparency = 1,
        Text = string.upper(item.rarity),
        Font = Enum.Font.GothamBold,
        TextSize = 8,
        TextColor3 = info.color,
        TextXAlignment = Enum.TextXAlignment.Right,
        ZIndex = 5,
    }, card)

    new("TextLabel", {
        Position = UDim2.fromOffset(10, 22),
        Size = UDim2.new(1, -20, 0, 26),
        BackgroundTransparency = 1,
        Text = "<b>" .. commas(item.weight) .. "</b> <font size=\"10\" color=\"#8A94A6\">KG</font>",
        RichText = true,
        Font = Enum.Font.GothamBold,
        TextSize = 21,
        TextColor3 = Color3.fromRGB(240, 246, 255),
        TextXAlignment = Enum.TextXAlignment.Left,
        ZIndex = 5,
    }, card)

    new("TextLabel", {
        Position = UDim2.fromOffset(10, 52),
        Size = UDim2.new(1, -20, 0, 34),
        BackgroundTransparency = 1,
        Text = item.name,
        Font = Enum.Font.GothamBold,
        TextSize = 12,
        TextColor3 = Color3.fromRGB(232, 239, 250),
        TextWrapped = true,
        TextXAlignment = Enum.TextXAlignment.Left,
        TextYAlignment = Enum.TextYAlignment.Top,
        ZIndex = 5,
    }, card)

    new("TextLabel", {
        Position = UDim2.fromOffset(10, 88),
        Size = UDim2.new(1, -20, 0, 26),
        BackgroundTransparency = 1,
        Text = item.character,
        Font = Enum.Font.Gotham,
        TextSize = 10,
        TextColor3 = Color3.fromRGB(138, 152, 174),
        TextWrapped = true,
        TextXAlignment = Enum.TextXAlignment.Left,
        TextYAlignment = Enum.TextYAlignment.Top,
        ZIndex = 5,
    }, card)

    -- bottom badges
    local badgeX = 10
    local function badge(text, color)
        local widthGuess = math.max(38, 10 + #text * 5.4)
        local chip = new("Frame", {
            Position = UDim2.fromOffset(badgeX, height - 30),
            Size = UDim2.fromOffset(widthGuess, 20),
            BackgroundColor3 = color,
            BackgroundTransparency = 0.84,
            BorderSizePixel = 0,
            ZIndex = 5,
        }, card)
        corner(6, chip)

        new("TextLabel", {
            Size = UDim2.fromScale(1, 1),
            BackgroundTransparency = 1,
            Text = text,
            Font = Enum.Font.GothamBold,
            TextSize = 9,
            TextColor3 = color:Lerp(Color3.new(1, 1, 1), 0.35),
            ZIndex = 6,
        }, chip)

        badgeX += widthGuess + 5
    end

    if item.size ~= "" then
        badge(string.upper(item.size), info.color)
    end

    if item.mutation then
        badge(string.upper(item.mutation), Color3.fromRGB(255, 196, 64))
    elseif item.fuse then
        badge("FUSED", Color3.fromRGB(150, 120, 255))
    end

    if item.grade then
        local grade = new("Frame", {
            Position = UDim2.new(1, -32, 1, -30),
            Size = UDim2.fromOffset(22, 20),
            BackgroundColor3 = Color3.fromRGB(255, 215, 0),
            BackgroundTransparency = 0.8,
            BorderSizePixel = 0,
            ZIndex = 5,
        }, card)
        corner(6, grade)

        new("TextLabel", {
            Size = UDim2.fromScale(1, 1),
            BackgroundTransparency = 1,
            Text = tostring(item.grade),
            Font = Enum.Font.GothamBold,
            TextSize = 10,
            TextColor3 = Color3.fromRGB(255, 226, 120),
            ZIndex = 6,
        }, grade)
    end

    card.MouseEnter:Connect(function()
        TweenService:Create(cardStroke, TweenInfo.new(0.15), { Transparency = 0.18 }):Play()
    end)
    card.MouseLeave:Connect(function()
        TweenService:Create(cardStroke, TweenInfo.new(0.15), { Transparency = 0.55 }):Play()
    end)
end

function renderPage()
    local gridSize = Grid.AbsoluteSize
    if gridSize.X < 10 or gridSize.Y < 10 then
        gridSize = Vector2.new(760, 560)
    end

    local gap = CONFIG.CARD_GAP
    local columns = math.floor((gridSize.X + gap) / (CONFIG.CARD_MIN_WIDTH + gap))
    columns = math.clamp(columns, 2, 6)

    local cardWidth = math.floor((gridSize.X - gap * (columns - 1)) / columns)
    cardWidth = math.min(cardWidth, CONFIG.CARD_MAX_WIDTH)

    local cardHeight = math.floor((gridSize.Y - gap * (CONFIG.GRID_ROWS - 1)) / CONFIG.GRID_ROWS)
    cardHeight = math.clamp(cardHeight, 150, CONFIG.CARD_HEIGHT)

    GridLayout.CellSize = UDim2.fromOffset(cardWidth, cardHeight)
    GridLayout.CellPadding = UDim2.fromOffset(gap, gap)

    state.pageSize = columns * CONFIG.GRID_ROWS

    local totalPages = math.max(1, math.ceil(#state.view / state.pageSize))
    state.page = math.clamp(state.page, 1, totalPages)

    for _, child in ipairs(Grid:GetChildren()) do
        if child:IsA("Frame") then
            child:Destroy()
        end
    end

    local first = (state.page - 1) * state.pageSize + 1
    local last = math.min(#state.view, state.page * state.pageSize)

    for index = first, last do
        createCard(state.view[index], cardWidth, cardHeight)
    end

    EmptyLabel.Visible = (#state.view == 0 and not EmptyLabel.Visible)
    EmptyLabel.Visible = (#state.view == 0)

    PageLabel.Text = state.page .. " / " .. totalPages
    PreviousButton.BackgroundTransparency = state.page > 1 and 0 or 0.5
    NextButton.BackgroundTransparency = state.page < totalPages and 0 or 0.5
end

------------------------------------------------------------------------
-- open / close
------------------------------------------------------------------------

local fadeTween
local hideToken = 0

local function refreshData()
    local items, totalWeight = readPacks()
    state.items = items
    state.totalKg = totalWeight

    local lastClaimed = 0
    for _, item in ipairs(items) do
        if item.claimed > lastClaimed then lastClaimed = item.claimed end
    end
    state.signature = string.format("%d:%d:%d", #items, math.floor(totalWeight), lastClaimed)

    buildChips()
    applyFilter()
end

local function showPage(fast)
    hideToken += 1
    Root.Visible = true
    OpenButton.Visible = false
    Page.GroupTransparency = fast and 0 or 1

    if not fast then
        if fadeTween then fadeTween:Cancel() end
        fadeTween = TweenService:Create(Page, TweenInfo.new(0.22, Enum.EasingStyle.Quad), { GroupTransparency = 0 })
        fadeTween:Play()
    end

    if state.pageSize < 1 then state.pageSize = 18 end
    refreshData()
    task.defer(renderPage)
end

local function closePage()
    if not state.open then return end
    state.open = false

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

    hideToken += 1
    local token = hideToken

    if fadeTween then fadeTween:Cancel() end
    fadeTween = TweenService:Create(Page, TweenInfo.new(0.18, Enum.EasingStyle.Quad), { GroupTransparency = 1 })
    fadeTween:Play()

    task.delay(0.2, function()
        if token ~= hideToken then return end
        Root.Visible = false
        Page.GroupTransparency = 1
        OpenButton.Visible = CONFIG.SHOW_BUTTON
    end)
end

local function openPage()
    if state.open then return end
    state.open = true

    if CONFIG.LOW_MODE then
        state.savedCap = getFpsCap()
        state.renderOff = CONFIG.DISABLE_3D and set3dRendering(false) or false
        setFpsCap(CONFIG.LOW_FPS)
    end

    showPage(false)
end

local function togglePage()
    if state.open then
        closePage()
    else
        openPage()
    end
end

------------------------------------------------------------------------
-- wiring
------------------------------------------------------------------------

OpenButton.MouseButton1Click:Connect(openPage)
CloseButton.MouseButton1Click:Connect(closePage)

PreviousButton.MouseButton1Click:Connect(function()
    if state.page > 1 then
        state.page -= 1
        renderPage()
    end
end)

NextButton.MouseButton1Click:Connect(function()
    local totalPages = math.max(1, math.ceil(#state.view / state.pageSize))
    if state.page < totalPages then
        state.page += 1
        renderPage()
    end
end)

local searchToken = 0
SearchBox:GetPropertyChangedSignal("Text"):Connect(function()
    searchToken += 1
    local token = searchToken
    local text = SearchBox.Text:lower()

    task.delay(0.12, function()
        if token ~= searchToken then return end
        state.search = text:gsub("^%s+", ""):gsub("%s+$", "")
        state.page = 1
        applyFilter()
    end)
end)

Grid:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
    if not state.open then return end
    local size = Grid.AbsoluteSize
    if math.abs(size.X - state.lastW) > 2 or math.abs(size.Y - state.lastH) > 2 then
        state.lastW = size.X
        state.lastH = size.Y
        renderPage()
    end
end)

local inputConnection = UIS.InputBegan:Connect(function(input, processed)
    if processed then return end
    if UIS:GetFocusedTextBox() then
        if input.KeyCode == Enum.KeyCode.Escape then
            UIS:GetFocusedTextBox():ReleaseFocus()
        end
        return
    end
    if input.KeyCode == CONFIG.TOGGLE_KEY then
        togglePage()
    end
end)

-- live refresh while open
local pollConnection = task.spawn(function()
    while not state.cleaned do
        task.wait(CONFIG.POLL_INTERVAL)
        if state.open then
            local items, totalWeight = readPacks()
            local lastClaimed = 0
            for _, item in ipairs(items) do
                if item.claimed > lastClaimed then lastClaimed = item.claimed end
            end
            local signature = string.format("%d:%d:%d", #items, math.floor(totalWeight), lastClaimed)
            if signature ~= state.signature then
                refreshData()
            end
        end
    end
end)

------------------------------------------------------------------------
-- cleanup / api
------------------------------------------------------------------------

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

    pcall(function() inputConnection:Disconnect() end)
    pcall(function() ScreenGui:Destroy() end)

    if rawget(_G, "__PACK_VAULT__") == state then
        _G.__PACK_VAULT__ = nil
    end
end

state.cleanup = cleanup
state.openPage = openPage
state.closePage = closePage
state.togglePage = togglePage
state.refresh = refreshData
state.setFilter = function(name)
    state.filter = name
    state.page = 1
    buildChips()
    applyFilter()
end
state.setSort = function(name)
    state.sort = name
    state.page = 1
    refreshSortButtons()
    applyFilter()
end
state.getCount = function() return #state.items end

_G.__PACK_VAULT__ = state

buildSortButtons()
refreshData()
OpenButton.Visible = CONFIG.SHOW_BUTTON

print(string.format("[PACK VAULT] Loaded - %d packs, %s kg | %s toggle",
    #state.items, commas(state.totalKg), CONFIG.TOGGLE_KEY.Name))

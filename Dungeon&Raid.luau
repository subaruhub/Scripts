--[[
    Dungeon & Raid Auto Play + Auto Analyzer (SubaruHub)
    - ทำงานได้ทุกด่าน/ทุกโหมดที่ใช้ระบบ DungeonController (Raid, Tower, Endless Dungeon, ทุกบอสใน BossConfig)
    - Auto Analyzer: วิเคราะห์ Raid / Boss / Mob / อาวุธ-สกิล จากข้อมูลเกมแบบไดนามิก (ไม่ hardcode ชื่อด่านหรือบอส)
        * Raid: โหมด (RaidModes), wave/boss wave/floor, พิกัดอารีนา, รัศมี, ห้อง (MugenPhase), Callout จาก RaidCall
        * Boss: ชื่อ/คำนำหน้า, HP %, Phase (จาก BossConfig.Fight.Phases), Weakness (Kind/Every/Seconds), Moves, สถานะ Immune/Enraged/Weak
        * Mob: จัดกลุ่มตามชื่อ/Minion, นับจำนวน, ตรวจเป้าสำคัญจาก Callout เช่น "BREAK THE ..." (RED LOCK / DRUMMER)
        * Weapon: อ่าน RaidWeaponConfig ของอาวุธที่ถืออยู่ (Shape/Range/Length/Radius/Cooldown/Power) มาคำนวณระยะและลำดับการใช้สกิล
    - ระบบต่อสู้อัตโนมัติ: Auto Basic / สกิลจากข้อมูลอาวุธ / Weapon Ult, Focus Target, Auto Clash QTE (CLICK!)
    - ระบบหลบหลีกบอส: หลบ BossWarning/BossColumn (วงกลม/เส้นทาง/เสา), วิ่งไปโซนสีเขียว-ช่องว่าง (RaidZone), กระโดดตอน JUMP!, หยุดตีตอน Compass/Immune
    - ระบบฟาร์มครบวงจร: เดินเก็บกล่อง (RaidChest), ข้ามคัตซีน (SkipFilm), กดเริ่มด่าน (StartNow), กดเล่นซ้ำ (Replay), Anti-AFK
    - UI: SubaruUI (โหลดจาก SubaruHub/SubaruUI.luau) + บันทึกค่าที่ InfiniteTrainAuto/config.json (คง path เดิมให้เข้ากับ config เดิม)
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local HttpService = game:GetService("HttpService")
local VirtualUser = game:GetService("VirtualUser")
local WS = workspace

local LP = Players.LocalPlayer

------------------------------------------------------------------------
-- cleanup & lifecycle
------------------------------------------------------------------------
local cleaned = false
local cleanups = {}
local function onCleanup(fn)
    cleanups[#cleanups + 1] = fn
end
local function doCleanup()
    if cleaned then return end
    cleaned = true
    for i = #cleanups, 1, -1 do
        pcall(cleanups[i])
    end
    cleanups = {}
end

local STATE: any = _G.STATE
if STATE and STATE.onCleanup then
    STATE.onCleanup(doCleanup)
elseif getgenv then
    pcall(function()
        local env = getgenv()
        if type(env.__InfiniteTrainCleanup) == "function" then
            pcall(env.__InfiniteTrainCleanup)
        end
        env.__InfiniteTrainCleanup = doCleanup
    end)
end

local conns = {}
local function connect(sig, fn)
    local c = sig:Connect(fn)
    conns[#conns + 1] = c
    return c
end
onCleanup(function()
    for _, c in ipairs(conns) do
        pcall(function() c:Disconnect() end)
    end
    conns = {}
end)

------------------------------------------------------------------------
-- config
------------------------------------------------------------------------
local Config = {
    main = {
        enabled = false,
        toggleKey = "F6",
        autoWalk = true,
        autoBasic = true,
        autoSkills = true,
        autoWeaponUlt = true,
        autoClash = true,
        autoFocus = true,
        targetMode = "smart", -- smart | boss | nearest
        attackDistance = 11,
        strafe = true,
        aimCamera = true, -- หันกล้องไปทางเป้าหมายก่อนใช้สกิล เพื่อให้ aimAt ของเกมเลือกเป้าที่วิเคราะห์ไว้
    },
    dodge = {
        autoDodge = true,
        autoGreenZone = true,
        autoJump = true,
        respectCompass = true,
        dodgePadding = 4,
        autoChests = true,
    },
    automation = {
        autoSkipFilm = true,
        autoSkipRolls = true,
        autoStartNow = true,
        autoReplay = true,
        syncAutoUlt = true,
        syncAutoReplay = true,
        antiAfk = true,
    },
    analyzer = {
        enabled = true,       -- วิเคราะห์ Raid/Boss/Mob/อาวุธอัตโนมัติ (ทำงานแม้ Auto Play ปิด)
        intervalMs = 250,     -- ความถี่ในการสแกน (มิลลิวินาที)
        autoWeaponSkills = true, -- true = เลือกสกิลจากค่า power/cd/ระยะของอาวุธ, false = เรียงสกิล 2 -> 1 แบบเดิม
    },
    settings = {
        menuKey = "RightShift",
        menuOnStart = true,
        theme = "Midnight",
        notifications = true,
        autoSave = true,
    },
}

local function deepCopy(v)
    if type(v) ~= "table" then return v end
    local out = {}
    for k, val in pairs(v) do
        out[k] = deepCopy(val)
    end
    return out
end
local DEFAULT_CONFIG = deepCopy(Config)

local THEME_NAMES = { "Midnight", "Ocean", "Ember", "Emerald", "Rose", "Daylight" }
local THEME_OPTIONS = {}
for _, name in ipairs(THEME_NAMES) do
    THEME_OPTIONS[#THEME_OPTIONS + 1] = { label = name, value = name }
end

local TARGET_MODE_OPTIONS = {
    { label = "Smart (Orbs/Hands > Boss > Nearest)", value = "smart" },
    { label = "Boss First", value = "boss" },
    { label = "Nearest Enemy", value = "nearest" },
}

local CONFIG_PATH = "InfiniteTrainAuto/config.json"
local CONFIG_SAVE_DELAY = 0.35
local configSavePending = false
local configLoaded = false
local setSaveIndicator = nil

local function validKeyName(name)
    local ok, code = pcall(function() return Enum.KeyCode[tostring(name or "")] end)
    return ok and typeof(code) == "EnumItem" and code.EnumType == Enum.KeyCode
end

local function normalizeTheme(v)
    for _, name in ipairs(THEME_NAMES) do
        if v == name then return name end
    end
    return "Midnight"
end

local function clampConfig()
    if Config.main.targetMode ~= "smart" and Config.main.targetMode ~= "boss" and Config.main.targetMode ~= "nearest" then
        Config.main.targetMode = "smart"
    end
    Config.main.attackDistance = math.clamp(tonumber(Config.main.attackDistance) or 11, 5, 25)
    Config.dodge.dodgePadding = math.clamp(tonumber(Config.dodge.dodgePadding) or 4, 1, 14)
    if not validKeyName(Config.main.toggleKey) then
        Config.main.toggleKey = "F6"
    end
    if not validKeyName(Config.settings.menuKey) then
        Config.settings.menuKey = "RightShift"
    end
    Config.settings.theme = normalizeTheme(Config.settings.theme)
    Config.analyzer.enabled = Config.analyzer.enabled ~= false
    Config.analyzer.autoWeaponSkills = Config.analyzer.autoWeaponSkills ~= false
    Config.analyzer.intervalMs = math.clamp(tonumber(Config.analyzer.intervalMs) or 250, 100, 1000)
    Config.main.aimCamera = Config.main.aimCamera ~= false
end

local function ensureConfigDir()
    if isfolder and makefolder then
        pcall(function()
            if not isfolder("InfiniteTrainAuto") then
                makefolder("InfiniteTrainAuto")
            end
        end)
    end
end

local function saveConfigNow()
    if not writefile then return false end
    ensureConfigDir()
    local ok = pcall(function()
        writefile(CONFIG_PATH, HttpService:JSONEncode(Config))
    end)
    if ok and setSaveIndicator then
        pcall(setSaveIndicator, "Saved")
    end
    return ok
end

local function scheduleConfigSave()
    if not configLoaded or not Config.settings.autoSave then return end
    if setSaveIndicator then
        pcall(setSaveIndicator, "Saving...")
    end
    if configSavePending then return end
    configSavePending = true
    task.delay(CONFIG_SAVE_DELAY, function()
        configSavePending = false
        if not cleaned and Config.settings.autoSave then
            saveConfigNow()
        end
    end)
end

local function mergeTable(dst, src)
    if type(src) ~= "table" then return end
    for k, v in pairs(dst) do
        local sv = src[k]
        if type(v) == "table" and type(sv) == "table" then
            mergeTable(v, sv)
        elseif type(sv) == type(v) then
            dst[k] = sv
        end
    end
end

local function loadConfig()
    if isfile and readfile then
        pcall(function()
            if isfile(CONFIG_PATH) then
                local raw = readfile(CONFIG_PATH)
                local parsed = HttpService:JSONDecode(raw)
                if type(parsed) == "table" then
                    mergeTable(Config, parsed)
                end
            end
        end)
    end
    clampConfig()
    configLoaded = true
end
loadConfig()

------------------------------------------------------------------------
-- load SubaruUI
------------------------------------------------------------------------
local function loadSubaruUI()
    local paths = {
        "SubaruHub/SubaruUI.luau",
        "libraries/SubaruUI.luau",
        "SubaruUI.luau",
        "scripts/MCP/SubaruUI.luau",
    }
    for _, path in ipairs(paths) do
        if isfile and readfile and isfile(path) then
            local ok, lib = pcall(function()
                return loadstring(readfile(path))()
            end)
            if ok and type(lib) == "table" then
                return lib
            end
        end
    end
    return nil
end

local SubaruUI = loadSubaruUI()

------------------------------------------------------------------------
-- game modules & remotes
------------------------------------------------------------------------
local function getControllers()
    local ps = LP:FindFirstChild("PlayerScripts")
    local client = ps and ps:FindFirstChild("Client")
    return client and client:FindFirstChild("Controllers")
end

local SkillFx, RaidWeapon, WeaponPanel, RaidWeaponConfig, TowerConfig, RaidReel, BossConfig, RaidModes
local bossInfoCache = {}
local minionInfoMap = nil
local moduleRefs = {}
local ensureMinionMap: any = nil -- สร้างภายหลัง (forward declaration ให้ pickBestTarget เรียกได้)

-- โหลดโมดูลแบบ cache ตาม Instance: ถ้า instance เดิมยังอยู่ใช้ค่าเดิม, ถ้าหายไป (เช่นเปลี่ยนเซิร์ฟ/เทเลพอร์ต) จะโหลดใหม่
-- และถ้ายังไม่เจอโมดูลจะลองใหม่ในรอบถัดไป (ไม่ cache ความล้มเหลว)
local function tryModule(key: string, inst: Instance?)
    local ref = moduleRefs[key]
    if ref then
        if ref.inst and ref.inst:IsDescendantOf(game) then
            return ref.value
        end
        moduleRefs[key] = nil
        ref = nil
    end
    if not inst then return nil end
    local ok, res = pcall(require, inst)
    if ok and type(res) == "table" then
        moduleRefs[key] = { inst = inst, value = res }
        return res
    end
    return nil
end

local function resolveModules()
    local ctrl = getControllers()
    local dc = ctrl and ctrl:FindFirstChild("DungeonController")
    local rh = ctrl and ctrl:FindFirstChild("RaidHud")
    local rc = ctrl and ctrl:FindFirstChild("RaidChests")

    SkillFx = tryModule("SkillFx", dc and dc:FindFirstChild("SkillFx"))
    RaidWeapon = tryModule("RaidWeapon", ctrl and ctrl:FindFirstChild("RaidWeapon"))
    WeaponPanel = tryModule("WeaponPanel", rh and rh:FindFirstChild("WeaponPanel"))
    RaidReel = tryModule("RaidReel", rc and rc:FindFirstChild("Reel"))

    local shared = ReplicatedStorage:FindFirstChild("Shared")
    local configs = shared and shared:FindFirstChild("Configs")
    RaidWeaponConfig = tryModule("RaidWeaponConfig", configs and configs:FindFirstChild("RaidWeaponConfig"))
    TowerConfig = tryModule("TowerConfig", configs and configs:FindFirstChild("TowerConfig"))
    local prevBossConfig = BossConfig
    BossConfig = tryModule("BossConfig", configs and configs:FindFirstChild("BossConfig"))
    if BossConfig ~= prevBossConfig then
        bossInfoCache = {}
        minionInfoMap = nil
    end
    RaidModes = tryModule("RaidModes", configs and configs:FindFirstChild("RaidModes"))
end
resolveModules()

local function getTowerRemote(name)
    local remotes = ReplicatedStorage:FindFirstChild("Remotes")
    local towers = remotes and remotes:FindFirstChild("Towers")
    return towers and towers:FindFirstChild(name)
end

------------------------------------------------------------------------
-- state & helpers
------------------------------------------------------------------------
local statusState = {
    mode = "Idle",
    wave = "-",
    targetName = "-",
    enemiesCount = 0,
    action = "Standby",
    boss = "-",
    weapon = "-",
}

-- ผลการวิเคราะห์เกมแบบไดนามิก (Auto Analyzer) - อัปเดตเป็นระยะจาก runAnalysis()
local analysis = {
    updatedAt = 0,
    inRun = false,
    isRaid = false,
    modeName = "Idle",
    modeInfo = nil,
    roomName = "",
    wave = nil,
    waves = nil,
    bossWave = false,
    bossIn = nil,
    floor = nil,
    endless = false,
    arenaCenter = nil,
    arenaRadius = 600,
    callText = "",
    callout = {},
    bosses = {},
    boss = nil,
    bossCount = 0,
    bossShort = "-",
    mobCount = 0,
    mobGroups = {},
    priorityMob = nil,
    unitCount = 0,
    unitUltReady = 0,
    hazardCount = 0,
    hazardKinds = {},
    greenZone = false,
    greenInZone = false,
    weakWindow = false,
    compass = false,
    weapon = nil,
    weaponShort = "-",
    expectedBossText = "",
    raidLine = "-",
    bossLine = "-",
    mobLine = "-",
    weaponLine = "-",
    mechLine = "-",
    analyzerEnabled = true,
    nextBoss = nil,
    autoOrderText = "-",
}

-- ค่าชั่วคราวสำหรับการขับเคลื่อนการต่อสู้ (ไม่เก็บ Instance ไว้ใน analysis เพื่อให้ export ได้ปลอดภัย)
local analysisRuntime = {
    hazardDest = nil, -- จุดหมายหลบอันตรายจาก telegraph
    greenDest = nil,  -- จุดหมายไปโซนเขียว (ครึ่งสนาม)
    gapDest = nil,    -- จุดหมายไปยืนในช่องว่าง (STAND IN THE GAP!)
}

-- คืนค่า attribute ทั้งจากผู้เล่นและ workspace (แล้วแต่ระบบเกมเก็บไว้ฝั่งไหน)
local function getWorldAttr(name: string)
    local v = LP:GetAttribute(name)
    if v ~= nil then return v end
    return WS:GetAttribute(name)
end

local function getDungeonConfig()
    if TowerConfig and type(TowerConfig.Dungeon) == "table" then
        return TowerConfig.Dungeon
    end
    return nil
end

local function getRaidConfig()
    local dc = getDungeonConfig()
    if dc and type(dc.Raid) == "table" then return dc.Raid end
    return nil
end

local function getCharParts()
    local char = LP.Character
    if not char then return nil, nil, nil end
    local hrp = char:FindFirstChild("HumanoidRootPart")
    local hum = char:FindFirstChildOfClass("Humanoid")
    if not hrp or not hum or hum.Health <= 0 then return nil, nil, nil end
    return char, hrp, hum
end

local function flatDist(a: Vector3, b: Vector3): number
    local dx = a.X - b.X
    local dz = a.Z - b.Z
    return math.sqrt(dx * dx + dz * dz)
end

local function flatUnit(from: Vector3, to: Vector3): Vector3
    local v = Vector3.new(to.X - from.X, 0, to.Z - from.Z)
    if v.Magnitude < 0.01 then
        return Vector3.new(0, 0, -1)
    end
    return v.Unit
end

-- รองรับทั้งค่า Vector3 และ attribute ที่เป็นสตริง "x, y, z"
local function parseVector3(v: any): Vector3?
    if typeof(v) == "Vector3" then return v end
    if type(v) == "string" then
        local x, y, z = string.match(v, "([%-%d%.]+)%s*,%s*([%-%d%.]+)%s*,%s*([%-%d%.]+)")
        if x and y and z then
            return Vector3.new(tonumber(x) or 0, tonumber(y) or 0, tonumber(z) or 0)
        end
    end
    return nil
end

-- ตรวจว่า GuiObject นี้มองเห็นได้จริง (ตัวมันและบรรพบุรุษทั้งหมดเปิดอยู่)
local function isShownInGui(obj: Instance?): boolean
    local cur = obj
    while cur and cur ~= game do
        if cur:IsA("ScreenGui") or cur:IsA("SurfaceGui") or cur:IsA("BillboardGui") then
            if not cur.Enabled then return false end
        elseif cur:IsA("GuiObject") then
            if not cur.Visible then return false end
        end
        cur = cur.Parent
    end
    return obj ~= nil
end

-- ลบแท็ก RichText เช่น <font color="#...">...</font> ออกจากข้อความ GUI และยุบช่องว่าง
local function stripRichText(s: any): string
    if type(s) ~= "string" then return "" end
    local out = string.gsub(s, "<[^<>]->", "")
    out = string.gsub(out, "%s+", " ")
    out = string.gsub(out, "^%s+", "")
    out = string.gsub(out, "%s+$", "")
    return out
end

local function readCallLabel(label: Instance?): string?
    if label and label:IsA("TextLabel") and label.Visible and label.TextTransparency < 0.6 then
        local clean = string.upper(stripRichText(label.Text))
        if clean ~= "" then
            return clean
        end
    end
    return nil
end

local function getRaidCallText(): string?
    local pg = LP:FindFirstChild("PlayerGui")
    if not pg then return nil end
    local raidHud = pg:FindFirstChild("RaidHud")
    if raidHud and raidHud.Enabled then
        local t = readCallLabel(raidHud:FindFirstChild("RaidCall"))
        if t then return t end
    end
    -- เผื่อด่านอื่นใช้ชื่อ GUI ต่างจาก RaidHud
    for _, gui in ipairs(pg:GetChildren()) do
        if gui:IsA("ScreenGui") and gui.Enabled and gui.Name ~= "RaidHud" then
            local call = gui:FindFirstChild("RaidCall")
            if call then
                local t = readCallLabel(call)
                if t then return t end
            end
        end
    end
    return nil
end

local function getRaidHudTitle(): string?
    local pg = LP:FindFirstChild("PlayerGui")
    local rh = pg and pg:FindFirstChild("RaidHud")
    if not rh or not rh.Enabled then return nil end
    local top = rh:FindFirstChild("Top")
    local titleNode = top and top:FindFirstChild("Title")
    local containers = {}
    if titleNode then containers[#containers + 1] = titleNode end
    containers[#containers + 1] = top or rh
    for _, c in ipairs(containers) do
        for _, d in ipairs(c:GetDescendants()) do
            if d:IsA("TextLabel") and d.Visible then
                local clean = stripRichText(d.Text)
                if string.find(clean, "|", 1, true) then
                    return string.gsub(string.gsub(clean, "%s*|%s*", " · "), "%s+", " ")
                end
            end
        end
    end
    return nil
end

-- แปลข้อความ Callout ของบอสเป็นธงการกระทำแบบทั่วไป (ไม่ผูกกับชื่อบอส/ด่าน)
local function classifyCallout(text: string?)
    local flags = {
        text = text or "",
        compass = false,
        jump = false,
        green = false,
        gap = false,
        attack = false,
        weakSoon = false,
        dodge = false,
        immuneHint = false,
        chains = false,
        breakKeyword = nil,
        breakTokens = {},
    }
    if not text or text == "" then return flags end
    local t = string.upper(text)
    if string.find(t, "COMPASS", 1, true) or string.find(t, "DON'T HIT", 1, true) or string.find(t, "DONT HIT", 1, true) then
        flags.compass = true
    end
    if string.find(t, "JUMP", 1, true) then flags.jump = true end
    if string.find(t, "GREEN SIDE", 1, true) or string.find(t, "GREEN ZONE", 1, true) or string.find(t, "SAFE SIDE", 1, true) then
        flags.green = true
    end
    if string.find(t, "GAP", 1, true) then flags.gap = true end
    if string.find(t, "ATTACK", 1, true) or string.find(t, "WEAK", 1, true) or string.find(t, "VULNERABLE", 1, true) then
        flags.attack = true
    end
    if string.find(t, "RUNNING DOWN", 1, true) or string.find(t, "AWAKE", 1, true) or string.find(t, "RUNNING OUT", 1, true) then
        flags.weakSoon = true
    end
    if string.find(t, "IMMUNE", 1, true) or string.find(t, "INVULNERABLE", 1, true) then
        flags.immuneHint = true
    end
    if string.find(t, "CHAIN", 1, true) then flags.chains = true end
    if string.find(t, "PERFECT DODGE", 1, true) then flags.dodge = true end
    local kw = string.match(t, "BREAK THE ([^!%.]+)")
    if kw then
        kw = string.gsub(string.gsub(kw, "^%s+", ""), "%s+$", "")
        flags.breakKeyword = kw
        for word in string.gmatch(kw, "[%w]+") do
            if #word >= 3 and word ~= "THE" and word ~= "RED" then
                flags.breakTokens[#flags.breakTokens + 1] = word
            end
        end
    end
    return flags
end

local function matchesKeyword(tokens: { string }, keyText: string): boolean
    if not tokens or #tokens == 0 then return false end
    for _, tok in ipairs(tokens) do
        if string.find(keyText, tok, 1, true) then
            return true
        end
    end
    return false
end

local function isCompassActive(callText: string?): boolean
    local flags = classifyCallout(callText)
    return flags.compass
end

local function guiHasClashText(gui: Instance): boolean
    for _, d in ipairs(gui:GetDescendants()) do
        if d:IsA("TextLabel") then
            local txt = d.Text
            if txt ~= "" then
                local t = string.upper(txt)
                if string.find(t, "CLICK!", 1, true) or string.find(t, "TAP!", 1, true) or string.find(t, "MASH!", 1, true) then
                    if isShownInGui(d) and d.TextTransparency < 0.6 then
                        return true
                    end
                end
            end
        end
    end
    return false
end

-- ตรวจ Clash QTE ทั่วไป: สแกน GUI ที่เปิดอยู่ทุกตัว (ไม่ผูกแค่ MugenCinematic)
local lastClashScanAt = 0
local lastClashResult = false
local function isClashActive(): boolean
    local now = os.clock()
    if now - lastClashScanAt < 0.07 then
        return lastClashResult
    end
    lastClashScanAt = now
    local pg = LP:FindFirstChild("PlayerGui")
    if not pg then
        lastClashResult = false
        return false
    end
    local found = false
    local cine = pg:FindFirstChild("MugenCinematic")
    if cine and cine:IsA("ScreenGui") and cine.Enabled then
        found = guiHasClashText(cine)
    end
    if not found then
        for _, gui in ipairs(pg:GetChildren()) do
            if gui:IsA("ScreenGui") and gui.Enabled and gui.Name ~= "MugenCinematic" then
                if guiHasClashText(gui) then
                    found = true
                    break
                end
            end
        end
    end
    lastClashResult = found
    return found
end

------------------------------------------------------------------------
-- hazard & zone detection
------------------------------------------------------------------------
-- ค้นหาโซนสีเขียว/แดงขนาดใหญ่จาก RaidZone (ข้ามชิ้นส่วนเส้น/ช่องว่างขนาดเล็ก)
local function findGreenZoneParts(): (BasePart?, BasePart?)
    local greenPart: BasePart? = nil
    local redPart: BasePart? = nil
    for _, child in ipairs(WS:GetChildren()) do
        if child:IsA("BasePart") and child.Name == "RaidZone" and child.Transparency < 0.95 then
            local area = child.Size.X * child.Size.Z
            if area >= 800 then
                local col = child.Color
                -- green safe half: Color3.fromRGB(80, 255, 120)
                if col.G > 0.7 and col.R < 0.5 then
                    if not greenPart or area > greenPart.Size.X * greenPart.Size.Z then
                        greenPart = child
                    end
                elseif col.R > 0.7 and col.G < 0.4 then
                    if not redPart or area > redPart.Size.X * redPart.Size.Z then
                        redPart = child
                    end
                end
            end
        end
    end
    return greenPart, redPart
end

-- วิเคราะห์โซนแบ่งครึ่งสนาม: คืนข้อมูลโซน + จุดหมายที่ต้องวิ่งไป (ถ้าจำเป็น)
local function computeGreenZoneDest(hrpPos: Vector3)
    local greenPart, redPart = findGreenZoneParts()
    if not greenPart then return nil end
    local info = { green = greenPart, red = redPart, dest = nil, inGreen = false }
    local localG = greenPart.CFrame:PointToObjectSpace(hrpPos)
    local halfG = greenPart.Size * 0.5
    if math.abs(localG.X) <= halfG.X - 4 and math.abs(localG.Z) <= halfG.Z - 4 then
        info.inGreen = true
    end
    if not info.inGreen then
        info.dest = Vector3.new(greenPart.Position.X, hrpPos.Y, greenPart.Position.Z)
    elseif redPart then
        local localR = redPart.CFrame:PointToObjectSpace(hrpPos)
        local halfR = redPart.Size * 0.5
        if math.abs(localR.X) <= halfR.X + 2 and math.abs(localR.Z) <= halfR.Z + 2 then
            info.dest = Vector3.new(greenPart.Position.X, hrpPos.Y, greenPart.Position.Z)
        end
    end
    return info
end

local function findSafeGreenZone(hrpPos: Vector3): Vector3?
    if not Config.dodge.autoGreenZone then return nil end
    local info = computeGreenZoneDest(hrpPos)
    return info and info.dest or nil
end

-- กลไก "STAND IN THE GAP!": RaidZone แผ่นยาว (แกน Z ~16) ที่บอกตำแหน่งช่องว่าง -> ขยับตามแนวขวางเท่านั้น
-- หมายเหตุ: แผ่นช่องว่าง (Ahead) เป็นสีเขียวเหมือนโซนครึ่งสนาม จึงแยกด้วยขนาด (บางยาว Z 10-17, กว้างไม่มาก)
local function findGapDest(hrpPos: Vector3): Vector3?
    local bestPart, bestDist = nil, math.huge
    for _, child in ipairs(WS:GetChildren()) do
        if child:IsA("BasePart") and child.Name == "RaidZone" and child.Transparency < 0.95 then
            local sz = child.Size
            local area = sz.X * sz.Z
            if sz.Z >= 10 and sz.Z <= 17 and sz.X <= 60 and sz.Y <= 0.5 and area <= 1500 then
                local d = flatDist(hrpPos, child.Position)
                if d < bestDist then
                    bestDist = d
                    bestPart = child
                end
            end
        end
    end
    if not bestPart then return nil end
    local room = WS:FindFirstChild("DungeonRoom")
    local root = room and room:FindFirstChild("Root")
    if root and root:IsA("BasePart") then
        local localGap = root.CFrame:PointToObjectSpace(bestPart.Position)
        local localPlayer = root.CFrame:PointToObjectSpace(hrpPos)
        local world = root.CFrame:PointToWorldSpace(Vector3.new(localGap.X, localPlayer.Y, localPlayer.Z))
        return Vector3.new(world.X, hrpPos.Y, world.Z)
    end
    return Vector3.new(bestPart.Position.X, hrpPos.Y, hrpPos.Z)
end

-- สแกนอันตรายรอบตัวจาก telegraph ของบอสทุกชนิด:
--   BossWarning (Cylinder = วงกลม, Block = เส้นทาง), BossColumn (เสาพุ่ง)
-- คืนค่า: จุดหมายหลบ (หรือ nil), จำนวนอันตรายที่อยู่ใกล้, รายชื่อชนิดอันตราย
local function scanHazards(hrpPos: Vector3, arenaCenter: Vector3?, padOverride: number?)
    local pad = padOverride or Config.dodge.dodgePadding
    local escapeVec = Vector3.zero
    local insideCount = 0
    local nearCircle, nearLane, nearColumn = 0, 0, 0

    local function process(container: Instance)
        for _, child in ipairs(container:GetChildren()) do
            if child:IsA("BasePart") and child.Transparency < 0.96 then
                local nm = child.Name
                if nm == "BossWarning" then
                    if child:IsA("Part") and child.Shape == Enum.PartType.Cylinder then
                        -- BossFx.disc: Size = (0.12, radius*2, radius*2)
                        local radius = math.max(child.Size.Y, child.Size.Z) * 0.5
                        if radius >= 2 then
                            local diff = Vector3.new(hrpPos.X - child.Position.X, 0, hrpPos.Z - child.Position.Z)
                            local dist = diff.Magnitude
                            if dist < radius + 22 then
                                nearCircle += 1
                            end
                            local safeDist = radius + pad
                            if dist < safeDist then
                                local pushDir = if dist > 0.25 then diff.Unit else Vector3.new(1, 0, 0)
                                escapeVec += pushDir * (safeDist - dist + 3)
                                insideCount += 1
                            end
                        end
                    elseif child:IsA("Part") and child.Shape == Enum.PartType.Block then
                        -- BossFx.laneWarning: oriented box along lane
                        local localP = child.CFrame:PointToObjectSpace(hrpPos)
                        local halfX = child.Size.X * 0.5
                        local halfZ = child.Size.Z * 0.5
                        if math.abs(localP.X) < halfX + 16 and math.abs(localP.Z) < halfZ + 16 then
                            nearLane += 1
                        end
                        local hx = halfX + pad
                        local hz = halfZ + pad
                        if math.abs(localP.X) < hx and math.abs(localP.Z) < hz then
                            local side = if localP.X >= 0 then 1 else -1
                            local rightFlat = Vector3.new(child.CFrame.RightVector.X, 0, child.CFrame.RightVector.Z)
                            if rightFlat.Magnitude < 0.01 then
                                rightFlat = Vector3.new(1, 0, 0)
                            else
                                rightFlat = rightFlat.Unit
                            end
                            escapeVec += rightFlat * (side * (hx - math.abs(localP.X) + 4))
                            insideCount += 1
                        end
                    end
                elseif nm == "BossColumn" and child:IsA("Part") and child.Shape == Enum.PartType.Cylinder then
                    local radius = math.max(child.Size.Y, child.Size.Z) * 0.5
                    if radius >= 1.5 then
                        local diff = Vector3.new(hrpPos.X - child.Position.X, 0, hrpPos.Z - child.Position.Z)
                        local dist = diff.Magnitude
                        if dist < radius + 20 then
                            nearColumn += 1
                        end
                        local safeDist = radius + pad * 0.5
                        if dist < safeDist then
                            local pushDir = if dist > 0.25 then diff.Unit else Vector3.new(1, 0, 0)
                            escapeVec += pushDir * (safeDist - dist + 3)
                            insideCount += 1
                        end
                    end
                end
            end
        end
    end

    process(WS)
    local df = WS:FindFirstChild("DungeonFighters")
    if df then process(df) end

    local dest: Vector3? = nil
    if insideCount > 0 and escapeVec.Magnitude >= 0.2 then
        dest = hrpPos + escapeVec.Unit * math.clamp(escapeVec.Magnitude, 6, 26)
        if arenaCenter then
            local maxR = tonumber(LP:GetAttribute("DungeonRadius"))
            if not maxR and TowerConfig and TowerConfig.Dungeon then
                maxR = tonumber(TowerConfig.Dungeon.BoundsRadius)
            end
            maxR = maxR or 600
            local offset = Vector3.new(dest.X - arenaCenter.X, 0, dest.Z - arenaCenter.Z)
            if offset.Magnitude > maxR then
                local clamped = offset.Unit * maxR
                dest = Vector3.new(arenaCenter.X + clamped.X, dest.Y, arenaCenter.Z + clamped.Z)
            end
        end
        dest = Vector3.new(dest.X, hrpPos.Y, dest.Z)
    end

    local kindBits = {}
    if nearCircle > 0 then kindBits[#kindBits + 1] = "วงกลม x" .. nearCircle end
    if nearLane > 0 then kindBits[#kindBits + 1] = "เส้นทาง x" .. nearLane end
    if nearColumn > 0 then kindBits[#kindBits + 1] = "เสาพุ่ง x" .. nearColumn end
    return dest, nearCircle + nearLane + nearColumn, kindBits
end

local function computeHazardEscape(hrpPos: Vector3, arenaCenter: Vector3?): Vector3?
    if not Config.dodge.autoDodge then return nil end
    return scanHazards(hrpPos, arenaCenter, Config.dodge.dodgePadding)
end

------------------------------------------------------------------------
-- target selection
------------------------------------------------------------------------
local function getLivingEnemies(run: any): ({ any }, number)
    local list = {}
    if not run or type(run.Entities) ~= "table" then
        return list, 0
    end
    for id, ent in pairs(run.Entities) do
        if type(ent) == "table" and not ent.IsUnit and not ent.DyingAt and (ent.Health == nil or ent.Health > 0) then
            local pos = ent.Pos
            if not pos and ent.Root and ent.Root.Parent then
                pos = ent.Root.Position
            end
            if pos then
                local boss = ent.Boss == true
                local charName = tostring(ent.CharacterName or ent.Name or "Enemy")
                local dispName = ent.DisplayName
                if type(dispName) ~= "string" or dispName == "" then dispName = charName end
                local maxHealth = tonumber(ent.MaxHealth) or 0
                list[#list + 1] = {
                    id = id,
                    ent = ent,
                    pos = pos,
                    boss = boss,
                    bossId = ent.BossId,
                    immune = ent.Immune == true,
                    enraged = ent.Enraged == true,
                    minion = ent.Minion,
                    characterName = charName,
                    name = dispName,
                    body = tonumber(ent.Body) or (if boss then 5.5 else 2.8),
                    health = tonumber(ent.Health) or maxHealth,
                    maxHealth = maxHealth,
                }
            end
        end
    end
    return list, #list
end

-- เลือกเป้าหมายโดยใช้ผลวิเคราะห์: เคารพ Weak Window (ATTACK!), เป้าจาก Callout (BREAK THE ...), Minion สำคัญ, บอส
local function pickBestTarget(enemies: { any }, hrpPos: Vector3, callout: any)
    if #enemies == 0 then return nil end

    local best = nil
    local bestScore = math.huge
    local mode = Config.main.targetMode
    local flags = callout or classifyCallout(nil)
    local breakTokens = flags.breakTokens or {}
    local weakWindow = flags.attack == true
    local compassOn = flags.compass == true

    for _, item in ipairs(enemies) do
        local effectivelyImmune = item.immune
            or (compassOn and item.boss and Config.dodge.respectCompass)
            or (flags.immuneHint and item.boss and Config.dodge.respectCompass and not weakWindow)
        if not effectivelyImmune then
            local dist = math.max(0, flatDist(hrpPos, item.pos) - item.body)
            local nameLower = string.lower(item.name .. " " .. item.characterName)
            local isPriorityMinion = item.minion == "Hand"
                or item.minion == "Orb"
                or string.find(nameLower, "orb", 1, true) ~= nil
                or string.find(nameLower, "hand", 1, true) ~= nil
            if not isPriorityMinion and type(ensureMinionMap) == "function" then
                -- Minion กลไกจาก BossConfig (Still = true, Damage = 0) เช่น Lock/Hand/Orb ของบอสนั้น ๆ
                local mmap = ensureMinionMap()
                local mi = if item.minion ~= nil then mmap[string.lower(tostring(item.minion))] else nil
                if not mi then
                    local lowN = string.lower(tostring(item.name or ""))
                    for _, m in pairs(mmap) do
                        if string.lower(m.displayName) == lowN then
                            mi = m
                            break
                        end
                    end
                end
                if mi and mi.still and (tonumber(mi.damage) or 0) <= 0 then
                    isPriorityMinion = true
                end
            end
            local isBreakTarget = false
            if not item.boss and #breakTokens > 0 then
                local keyText = string.upper(item.name .. " " .. item.characterName .. " " .. tostring(item.minion or ""))
                isBreakTarget = matchesKeyword(breakTokens, keyText)
            end

            local score = dist
            if mode ~= "nearest" then
                if weakWindow and item.boss then
                    score -= 2000
                end
                if isBreakTarget then
                    score -= 4000
                end
                if item.boss then
                    score -= (if mode == "boss" then 500 else 300)
                end
                if isPriorityMinion and mode == "smart" then
                    score -= 1000
                end
            end

            if score < bestScore then
                bestScore = score
                best = item
            end
        end
    end

    return best
end

------------------------------------------------------------------------
-- chests
------------------------------------------------------------------------
local lastChestFireAt = 0
local function findNearestChest(hrpPos: Vector3): (BasePart?, ProximityPrompt?, number?)
    if not Config.dodge.autoChests then return nil, nil, nil end
    local folder = WS:FindFirstChild("RaidChestsFolder")
    if not folder then return nil, nil, nil end

    local bestPart, bestPrompt, bestIdx = nil, nil, nil
    local bestDist = math.huge
    for _, obj in ipairs(folder:GetChildren()) do
        local prompt = obj:FindFirstChildWhichIsA("ProximityPrompt", true)
        if prompt and prompt.Enabled then
            local idx = prompt:GetAttribute("RaidChest")
            local part = if prompt.Parent and prompt.Parent:IsA("BasePart")
                then prompt.Parent
                else obj:FindFirstChildWhichIsA("BasePart", true)
            if part and idx ~= nil then
                local d = flatDist(hrpPos, part.Position)
                if d < bestDist then
                    bestDist = d
                    bestPart = part
                    bestPrompt = prompt
                    bestIdx = idx
                end
            end
        end
    end
    return bestPart, bestPrompt, bestIdx
end

------------------------------------------------------------------------
-- automation (skip film, start now, replay, settings sync, unit ult)
------------------------------------------------------------------------
local lastSkipAt = 0
local lastStartAt = 0
local lastReplayAt = 0
local lastFocusAt = 0
local lastFocusedId = nil
local lastClashAt = 0
local lastUnitUltAt = 0
local lastSyncAt = 0
local lastBasicAt = 0
local lastSkill1At = 0
local lastSkill2At = 0
local lastUltAt = 0
local strafeSign = 1
local lastStrafeFlip = 0

local function syncGameToggles()
    local now = os.clock()
    if now - lastSyncAt < 3 then return end
    lastSyncAt = now
    if Config.automation.syncAutoUlt and LP:GetAttribute("DungeonAutoUlt") ~= true then
        local r = getTowerRemote("SetAutoUlt")
        if r and r:IsA("RemoteEvent") then
            pcall(function() r:FireServer(true) end)
        end
    end
    if Config.automation.syncAutoReplay and LP:GetAttribute("DungeonAutoReplay") ~= true then
        local r = getTowerRemote("SetAutoReplay")
        if r and r:IsA("RemoteEvent") then
            pcall(function() r:FireServer(true) end)
        end
    end
end

local function checkAutomation()
    local now = os.clock()
    local pg = LP:FindFirstChild("PlayerGui")

    -- 1. Clash QTE ("CLICK! / TAP! / MASH!") ตรวจทุก GUI ที่เปิดอยู่
    if Config.main.enabled and Config.main.autoClash and isClashActive() then
        if now - lastClashAt >= 0.065 then
            lastClashAt = now
            if RaidWeapon and RaidWeapon.Film and type(RaidWeapon.Film.Send) == "function" then
                pcall(RaidWeapon.Film.Send, 5)
            else
                local r = getTowerRemote("Weapon")
                if r and r:IsA("RemoteEvent") then
                    pcall(function() r:FireServer({ DX = 0, DZ = 1, Target = 0, Slot = 5 }) end)
                end
            end
            statusState.action = "Clash QTE!"
        end
        return true
    end

    -- 2. Auto Skip Films / Intro
    if Config.automation.autoSkipFilm and now - lastSkipAt >= 1.0 then
        local hasIntro = LP:GetAttribute("DungeonIntro") ~= nil
        local hasCine = false
        local cineGui = pg and pg:FindFirstChild("MugenCinematic")
        if cineGui and (not cineGui:IsA("ScreenGui") or cineGui.Enabled) then
            hasCine = true
        end
        if hasIntro or hasCine then
            local r = getTowerRemote("SkipFilm")
            if r and r:IsA("RemoteEvent") then
                lastSkipAt = now
                pcall(function() r:FireServer() end)
            end
        end
    end

    -- 3. Auto Start Now (Lobby countdown)
    if Config.automation.autoStartNow and pg and now - lastStartAt >= 1.5 then
        local lobbyVisible = false
        for _, guiName in ipairs({ "RaidHud", "DungeonHud" }) do
            local gui = pg:FindFirstChild(guiName)
            if gui then
                local lobby = gui:FindFirstChild("Lobby")
                if not lobby and gui:IsA("ScreenGui") and gui.Enabled then
                    lobby = gui:FindFirstChild("Lobby", true)
                end
                if lobby and lobby:IsA("GuiObject") and lobby.Visible then
                    lobbyVisible = true
                    break
                end
            end
        end
        if lobbyVisible then
            local r = getTowerRemote("StartNow")
            if r and r:IsA("RemoteEvent") then
                lastStartAt = now
                pcall(function() r:FireServer() end)
                statusState.action = "Starting Raid..."
            end
        end
    end

    -- 4. Auto Replay (RaidEnd / Defeat / ปุ่ม Replay-Retry ที่แสดงอยู่)
    if Config.automation.autoReplay and pg and now - lastReplayAt >= 2.0 then
        local shouldReplay = false
        local dh = pg:FindFirstChild("DungeonHud")
        local defeat = dh and dh:FindFirstChild("Defeat")
        if defeat and defeat:IsA("GuiObject") and isShownInGui(defeat) then
            shouldReplay = true
        end
        if not shouldReplay then
            local raidEnd = pg:FindFirstChild("RaidEnd")
            for _, cand in ipairs({ raidEnd, dh }) do
                if cand and (not cand:IsA("ScreenGui") or cand.Enabled) then
                    for _, btnName in ipairs({ "Replay", "Retry", "PlayAgain" }) do
                        local btn = cand:FindFirstChild(btnName, true)
                        if btn and btn:IsA("GuiObject") and btn.Visible and isShownInGui(btn) then
                            shouldReplay = true
                            break
                        end
                    end
                end
                if shouldReplay then break end
            end
        end
        if shouldReplay then
            local r = getTowerRemote("Replay")
            if r and r:IsA("RemoteEvent") then
                lastReplayAt = now
                pcall(function() r:FireServer() end)
                statusState.action = "Replaying..."
            end
        end
    end

    return false
end

------------------------------------------------------------------------
-- weapon & combat execution
------------------------------------------------------------------------
local skillReadyAt: { [number]: number } = {}
local nextBasicAt = 0
local castLockUntil = 0 -- ล็อกจังหวะหลังร่ายสกิล/Ult ตาม WindUp ของเกม กันสั่งซ้อนจนถูกปฏิเสธ
local weaponCache = nil

local function getWeaponConfig()
    if not RaidWeaponConfig or not RaidWeaponConfig.Get then return nil end
    local wName = LP:GetAttribute(RaidWeaponConfig.Attribute or "RaidWeapon")
    if not wName then return nil end
    local ok, cfg = pcall(RaidWeaponConfig.Get, wName)
    if ok and type(cfg) == "table" then return cfg end
    return nil
end

-- คำนวณระยะใช้งานจริงของสกิลจากรูปทรง (Line = Length, Nova = Radius, Circle/Rain = Range + Radius บางส่วน)
local function skillReach(sk: any): number
    local shape = tostring(sk.Shape or "Circle")
    local range = tonumber(sk.Range) or 0
    local length = tonumber(sk.Length) or 0
    local radius = tonumber(sk.Radius) or 0
    if shape == "Line" then
        return math.max(length, range, 10)
    elseif shape == "Nova" then
        return math.max(radius, range, 8)
    elseif shape == "Rain" then
        return math.max(range, 10) + radius * 0.5
    else
        local base = math.max(range, length, 18)
        return base + radius * 0.75
    end
end

-- วิเคราะห์อาวุธ Raid ที่ถืออยู่จาก RaidWeaponConfig (แคชตาม config + ชื่ออาวุธ)
local function getWeaponAnalysis()
    local wCfg = getWeaponConfig()
    if not wCfg then
        weaponCache = nil
        return nil
    end
    local attrName = (RaidWeaponConfig and RaidWeaponConfig.Attribute) or "RaidWeapon"
    local wName = tostring(LP:GetAttribute(attrName) or "?")
    if weaponCache and weaponCache.cfg == wCfg and weaponCache.name == wName then
        return weaponCache
    end
    local basicRange, basicCooldown = 16, 0.42
    if RaidWeaponConfig and type(RaidWeaponConfig.Basic) == "table" then
        basicRange = tonumber(RaidWeaponConfig.Basic.Range) or basicRange
        basicCooldown = tonumber(RaidWeaponConfig.Basic.Cooldown) or basicCooldown
    end
    local w = {
        name = wName,
        cfg = wCfg,
        basicRange = basicRange,
        basicCooldown = basicCooldown,
        skills = {},
        skillsById = {},
    }
    for i, sk in ipairs(wCfg.Skills or {}) do
        if type(sk) == "table" then
            local idx = tonumber(sk.Index) or i
            local cd = tonumber(sk.Cooldown) or 0
            if cd <= 0 then
                cd = (RaidWeaponConfig and type(RaidWeaponConfig.Cooldowns) == "table" and tonumber(RaidWeaponConfig.Cooldowns[idx])) or 6
            end
            local entry = {
                slot = idx,
                listIndex = i,
                name = tostring(sk.Name or ("Skill " .. tostring(idx))),
                shape = tostring(sk.Shape or "Circle"),
                rawRange = tonumber(sk.Range),
                rawLength = tonumber(sk.Length),
                rawRadius = tonumber(sk.Radius),
                cooldown = cd,
                power = tonumber(sk.Power) or 0,
                windUp = tonumber(sk.WindUp) or 0,
                stun = tonumber(sk.Stun) or 0,
                reach = skillReach(sk),
                isUlt = idx >= 3,
            }
            w.skills[#w.skills + 1] = entry
            w.skillsById[idx] = entry
        end
    end
    weaponCache = w
    return w
end

------------------------------------------------------------------------
-- Auto Analyzer: วิเคราะห์ Raid / Boss / Mob / อาวุธ-สกิล แบบไดนามิก
------------------------------------------------------------------------
local function getBossInfo(bossId: any)
    if type(bossId) ~= "string" or bossId == "" then return nil end
    local cached = bossInfoCache[bossId]
    if cached ~= nil then
        if cached ~= false then return cached end
        return nil
    end
    local info = nil
    if BossConfig then
        if type(BossConfig.Get) == "function" then
            local ok, res = pcall(BossConfig.Get, bossId)
            if ok and type(res) == "table" then info = res end
        end
        if not info and type(BossConfig.Bosses) == "table" and type(BossConfig.Bosses[bossId]) == "table" then
            info = BossConfig.Bosses[bossId]
        end
    end
    bossInfoCache[bossId] = if info then info else false
    return info
end

ensureMinionMap = function()
    if minionInfoMap then return minionInfoMap end
    minionInfoMap = {}
    if BossConfig and type(BossConfig.Bosses) == "table" then
        for bId, bCfg in pairs(BossConfig.Bosses) do
            if type(bCfg) == "table" and type(bCfg.Minions) == "table" then
                for mKey, mCfg in pairs(bCfg.Minions) do
                    if type(mCfg) == "table" then
                        local info = {
                            key = tostring(mKey),
                            bossId = tostring(bId),
                            displayName = tostring(mCfg.DisplayName or mKey),
                            characterName = tostring(mCfg.CharacterName or ""),
                            still = mCfg.Still == true,
                            damage = tonumber(mCfg.Damage) or 0,
                            health = tonumber(mCfg.Health) or 1,
                            body = tonumber(mCfg.Body) or 3,
                        }
                        minionInfoMap[string.lower(info.key)] = info
                    end
                end
            end
        end
    end
    return minionInfoMap
end

local function getRaidModeInfo(modeName: any)
    if type(modeName) ~= "string" or modeName == "" or not RaidModes then return nil end
    local res = nil
    if type(RaidModes.Get) == "function" then
        local ok, r = pcall(RaidModes.Get, modeName)
        if ok and type(r) == "table" then res = r end
    end
    if not res and type(RaidModes.List) == "table" then
        for _, m in ipairs(RaidModes.List) do
            if type(m) == "table" and string.lower(tostring(m.Name or "")) == string.lower(modeName) then
                res = m
                break
            end
        end
    end
    if res then
        return {
            name = tostring(res.Name or modeName),
            health = tonumber(res.Health) or 1,
            damage = tonumber(res.Damage) or 1,
            boss = tonumber(res.Boss) or 1,
            team = tonumber(res.Team) or 0,
            playerHit = tonumber(res.PlayerHit),
            luck = tonumber(res.Luck),
        }
    end
    return nil
end

local function resolveBossId(item: any, waveNum: any, raidCfg: any)
    if type(item.bossId) == "string" and item.bossId ~= "" then return item.bossId end
    if raidCfg and type(raidCfg.BossWaves) == "table" and waveNum ~= nil then
        local v = raidCfg.BossWaves[tostring(waveNum)] or raidCfg.BossWaves[waveNum]
        if type(v) == "string" then return v end
    end
    return nil
end

-- วิเคราะห์เกมแบบไดนามิกทั้งหมด: Raid / Boss / Mob / อาวุธ-สกิล / กลไก Callout
-- อ่านค่าจาก config ของเกม (TowerConfig, BossConfig, RaidWeaponConfig, RaidModes) + สถานะจริง
-- ใน SkillFx.Run(), attributes และ GUI ขณะรัน (ไม่ผูกชื่อด่าน/บอส จึงใช้ได้ทุกด่าน)
local function runAnalysis(run: any, now: number?)
    now = now or os.clock()
    analysis.updatedAt = now
    analysis.inRun = run ~= nil
    analysis.analyzerEnabled = Config.analyzer.enabled == true

    local raidCfg = getRaidConfig()
    local dungeonCfg = getDungeonConfig()
    local pg = LP:FindFirstChild("PlayerGui")
    local raidHud = pg and pg:FindFirstChild("RaidHud")
    local raidHudOn = raidHud ~= nil and raidHud:IsA("ScreenGui") and raidHud.Enabled
    local wpShown = WeaponPanel ~= nil and type(WeaponPanel.Shown) == "function" and WeaponPanel.Shown() == true
    local raidMode = getWorldAttr("RaidMode")
    local isRaid = wpShown or raidHudOn or raidMode ~= nil

    -- Wave / Floor / Endless / Arena
    local wave = run and tonumber(run.Wave) or nil
    local waves = run and tonumber(run.Waves) or nil
    local floor = run and tonumber(run.Floor) or nil
    local endless = run ~= nil and run.Endless == true
    local bossWave = run ~= nil and run.BossWave == true
    local bossIn = run and tonumber(run.BossIn) or nil

    local dcArenaAttr = (dungeonCfg and type(dungeonCfg.ArenaAttribute) == "string") and dungeonCfg.ArenaAttribute or "DungeonArena"
    local dcRadiusAttr = (dungeonCfg and type(dungeonCfg.RadiusAttribute) == "string") and dungeonCfg.RadiusAttribute or "DungeonRadius"

    local arenaCenter = nil
    if run and typeof(run.Middle) == "Vector3" then
        arenaCenter = run.Middle
    end
    if not arenaCenter then
        arenaCenter = parseVector3(LP:GetAttribute(dcArenaAttr)) or parseVector3(WS:GetAttribute(dcArenaAttr))
    end
    local arenaRadius = tonumber(LP:GetAttribute(dcRadiusAttr)) or tonumber(WS:GetAttribute(dcRadiusAttr))
    if not arenaRadius and dungeonCfg then arenaRadius = tonumber(dungeonCfg.BoundsRadius) end
    arenaRadius = arenaRadius or 600

    -- โหมด / ชื่อห้อง
    local hudTitle = getRaidHudTitle()
    local roomName = ""
    local phaseAttr = getWorldAttr("MugenPhase")
    if type(phaseAttr) == "string" and phaseAttr ~= "" then
        roomName = phaseAttr
    else
        local ra = getWorldAttr("RaidRoom")
        if type(ra) == "string" and ra ~= "" then roomName = ra end
    end
    if roomName == "" and isRaid and raidCfg and type(raidCfg.Places) == "table" then
        local curW = wave or 0
        local bestW, bestName = -1, ""
        for _, pl in ipairs(raidCfg.Places) do
            if type(pl) == "table" and type(pl.Name) == "string" then
                local pw = tonumber(pl.Wave) or 0
                if pw <= curW and pw >= bestW then
                    bestW = pw
                    bestName = pl.Name
                end
            end
        end
        roomName = bestName
    end

    local modeName = "Idle"
    if isRaid then
        if hudTitle and hudTitle ~= "" then
            modeName = hudTitle
        else
            local base = (dungeonCfg and type(dungeonCfg.IntroTitle) == "string") and dungeonCfg.IntroTitle or "Raid"
            modeName = base .. (if raidMode ~= nil then " · " .. tostring(raidMode) else "")
        end
    elseif run then
        if endless then
            modeName = "Endless Dungeon" .. (if floor then " · Floor " .. tostring(floor) else "")
        else
            modeName = "Dungeon" .. (if floor then " · Floor " .. tostring(floor) else "") .. (if bossWave then " · Boss Wave" else "")
        end
    elseif getWorldAttr("DungeonIntro") ~= nil then
        modeName = "Cutscene"
    end

    local modeInfo = getRaidModeInfo(type(raidMode) == "string" and raidMode or nil)
    if not modeInfo and isRaid and hudTitle then
        local tail = string.match(hudTitle, "·%s*(.+)$")
        if tail then
            modeInfo = getRaidModeInfo((string.gsub(string.gsub(tail, "^%s+", ""), "%s+$", "")))
        end
    end

    -- Callout และธงกลไก
    local callText = getRaidCallText() or ""
    local flags = classifyCallout(callText)
    local weakWindow = flags.attack == true

    -- รายชื่อบอสตาม Wave ของด่าน (จาก config) และบอสถัดไป
    local expectedBossText = ""
    local nextBoss = nil
    if raidCfg and type(raidCfg.BossWaves) == "table" then
        local bl = {}
        for k, v in pairs(raidCfg.BossWaves) do
            local wn = tonumber(k)
            if wn and type(v) == "string" then bl[#bl + 1] = { wave = wn, name = v } end
        end
        table.sort(bl, function(a, b) return a.wave < b.wave end)
        local parts = {}
        for _, it in ipairs(bl) do
            parts[#parts + 1] = string.format("Wave %d: %s", it.wave, it.name)
            if (wave or 0) <= it.wave and not nextBoss then
                nextBoss = { wave = it.wave, name = it.name }
            end
        end
        if #parts > 0 then expectedBossText = table.concat(parts, " · ") end
    end

    local _, hrp = getCharParts()
    local hrpPos = hrp and hrp.Position or nil
    local enemies = getLivingEnemies(run)

    -- วิเคราะห์บอส: HP/Phase/Weakness/Moves/สถานะ จาก BossConfig + entity
    local bosses = {}
    for _, item in ipairs(enemies) do
        if item.boss then
            local bossId = resolveBossId(item, wave, raidCfg)
            local cfg = getBossInfo(bossId)
            local hp = item.health or 0
            local maxHp = item.maxHealth or 0
            if maxHp <= 0 then maxHp = hp end
            local frac = if maxHp > 0 then math.clamp(hp / maxHp, 0, 1) else 1
            local phasesTotal, phaseIdx, nextAt, nextFilm = 1, 1, nil, nil
            local weakness, moves = nil, {}
            if cfg then
                local fight = type(cfg.Fight) == "table" and cfg.Fight or nil
                if fight then
                    if type(fight.Phases) == "table" then
                        local sorted = {}
                        for _, ph in ipairs(fight.Phases) do
                            if type(ph) == "table" and tonumber(ph.At) ~= nil then sorted[#sorted + 1] = ph end
                        end
                        table.sort(sorted, function(a, b) return (tonumber(a.At) or 0) > (tonumber(b.At) or 0) end)
                        phasesTotal = #sorted + 1
                        for _, ph in ipairs(sorted) do
                            local at = tonumber(ph.At) or 0
                            if frac <= at then
                                phaseIdx += 1
                            elseif nextAt == nil then
                                nextAt = at
                                nextFilm = ph.Film
                            end
                        end
                    end
                    if type(fight.Weakness) == "table" then
                        local wk = fight.Weakness
                        weakness = {
                            kind = tostring(wk.Kind or "?"),
                            every = tonumber(wk.Every) or 0,
                            seconds = tonumber(wk.Seconds) or 0,
                            lead = tonumber(wk.Lead) or 0,
                        }
                    end
                    if type(fight.Moves) == "table" then
                        local seen = {}
                        for _, mv in ipairs(fight.Moves) do
                            if type(mv) == "table" then
                                local nm = tostring(mv.Name or mv.Type or "?")
                                if not seen[nm] then
                                    seen[nm] = true
                                    moves[#moves + 1] = nm
                                end
                            end
                        end
                    end
                end
            end
            bosses[#bosses + 1] = {
                id = bossId or tostring(item.characterName),
                displayName = tostring((cfg and (cfg.DisplayName or cfg.Title)) or item.name or bossId or "Boss"),
                title = cfg and cfg.Title or nil,
                characterName = tostring((cfg and cfg.CharacterName) or item.characterName or item.name),
                domain = cfg and cfg.DomainLabel or nil,
                model = cfg and cfg.Model or nil,
                hp = hp,
                maxHp = maxHp,
                hpPct = math.floor(frac * 100 + 0.5),
                phase = phaseIdx,
                phasesTotal = phasesTotal,
                nextPhaseAt = nextAt,
                nextPhaseFilm = nextFilm,
                weakness = weakness,
                moves = moves,
                immune = item.immune == true,
                enraged = item.enraged == true,
                dist = if hrpPos then math.floor(flatDist(hrpPos, item.pos) + 0.5) else nil,
            }
        end
    end
    table.sort(bosses, function(a, b)
        return (a.dist or 99999) < (b.dist or 99999)
    end)
    local boss = bosses[1]
    if boss then nextBoss = nil end

    -- วิเคราะห์ Mob: จัดกลุ่มตาม Minion/ชื่อ, ตรวจเป้าสำคัญตาม Callout และ Minion กลไก
    local minionMap = ensureMinionMap()
    local mobGroups, mobGroupMap = {}, {}
    local mobCount = 0
    for _, item in ipairs(enemies) do
        if not item.boss then
            mobCount += 1
            local mInfo = nil
            if item.minion ~= nil then
                mInfo = minionMap[string.lower(tostring(item.minion))]
            end
            if not mInfo then
                local lowName = string.lower(tostring(item.name or ""))
                for _, mi in pairs(minionMap) do
                    if string.lower(mi.displayName) == lowName then
                        mInfo = mi
                        break
                    end
                end
            end
            local key
            if mInfo then
                key = mInfo.key
            elseif item.minion ~= nil then
                key = tostring(item.minion)
            elseif item.characterName and item.characterName ~= "" then
                key = tostring(item.characterName)
            else
                key = tostring(item.name or "Enemy")
            end
            local g = mobGroupMap[key]
            if not g then
                g = {
                    key = key,
                    name = tostring(item.characterName or item.name or key),
                    displayName = tostring((mInfo and mInfo.displayName) or item.name or item.characterName or key),
                    minionKey = (mInfo and mInfo.key) or (item.minion and tostring(item.minion)) or nil,
                    still = (mInfo and mInfo.still) or false,
                    minionDamage = (mInfo and mInfo.damage) or nil,
                    count = 0,
                    hp = 0,
                    maxHp = 0,
                    isBreakTarget = false,
                    isObjective = false,
                    threat = 0,
                }
                mobGroupMap[key] = g
                mobGroups[#mobGroups + 1] = g
            end
            g.count += 1
            g.hp += item.health or 0
            g.maxHp += item.maxHealth or 0
        end
    end

    local soldiers = raidCfg and type(raidCfg.Soldiers) == "table" and raidCfg.Soldiers or nil
    local breakTokens = flags.breakTokens or {}
    for _, g in ipairs(mobGroups) do
        local sdmg = 1
        if soldiers and type(soldiers[g.name]) == "table" then
            sdmg = tonumber(soldiers[g.name].Damage) or 1
        elseif g.minionDamage ~= nil then
            sdmg = tonumber(g.minionDamage) or 0
        end
        g.threat = math.floor(sdmg * g.count * 100 + 0.5) / 100
        local nmLow = string.lower(g.displayName .. " " .. g.name .. " " .. tostring(g.key or ""))
        g.isObjective = g.still or string.find(nmLow, "orb", 1, true) ~= nil or string.find(nmLow, "hand", 1, true) ~= nil
        if #breakTokens > 0 then
            local keyText = string.upper(g.displayName .. " " .. g.name .. " " .. tostring(g.minionKey or "") .. " " .. tostring(g.key or ""))
            g.isBreakTarget = matchesKeyword(breakTokens, keyText)
        end
    end
    table.sort(mobGroups, function(a, b)
        if a.isBreakTarget ~= b.isBreakTarget then return a.isBreakTarget end
        if a.isObjective ~= b.isObjective then return a.isObjective end
        if a.threat ~= b.threat then return a.threat > b.threat end
        return a.count > b.count
    end)
    local priorityMob = nil
    for _, g in ipairs(mobGroups) do
        if g.isBreakTarget then
            priorityMob = { key = g.key, name = g.displayName, count = g.count, reason = "callout" }
            break
        end
    end
    if not priorityMob then
        for _, g in ipairs(mobGroups) do
            if g.isObjective then
                priorityMob = { key = g.key, name = g.displayName, count = g.count, reason = "objective" }
                break
            end
        end
    end

    -- ยูนิตในทีม (โหมดที่ยูนิตสู้แทน)
    local unitCount, unitUltReady = 0, 0
    if run and type(run.Entities) == "table" then
        for _, ent in pairs(run.Entities) do
            if type(ent) == "table" and ent.IsUnit and not ent.DyingAt then
                unitCount += 1
                if ent.UltFull then unitUltReady += 1 end
            end
        end
    end

    -- อันตราย/โซนเขียว/ช่องว่าง รอบตัวผู้เล่น
    analysisRuntime.hazardDest = nil
    analysisRuntime.greenDest = nil
    analysisRuntime.gapDest = nil
    local hazardCount = 0
    local hazardKinds = {}
    local greenZone, greenInZone = false, false
    if hrpPos then
        local hDest, hCount, hKinds = scanHazards(hrpPos, arenaCenter, Config.dodge.dodgePadding)
        analysisRuntime.hazardDest = hDest
        hazardCount = hCount or 0
        hazardKinds = hKinds or {}
        local gInfo = computeGreenZoneDest(hrpPos)
        if gInfo then
            greenZone = true
            greenInZone = gInfo.inGreen == true
            analysisRuntime.greenDest = gInfo.dest
        end
        if flags.gap then
            analysisRuntime.gapDest = findGapDest(hrpPos)
        end
    end

    -- วิเคราะห์อาวุธ/สกิลจาก RaidWeaponConfig ของอาวุธที่ถืออยู่
    local wa = getWeaponAnalysis()
    local ultCharge = tonumber(LP:GetAttribute("RaidUlt"))
    local weaponView = nil
    local weaponShort = "-"
    local autoOrderText = "-"
    if wa then
        local skillsView = {}
        for _, sk in ipairs(wa.skills) do
            local readyAt = skillReadyAt[sk.slot] or 0
            skillsView[#skillsView + 1] = {
                slot = sk.slot,
                name = sk.name,
                shape = sk.shape,
                cooldown = sk.cooldown,
                power = sk.power,
                windUp = sk.windUp,
                stun = sk.stun,
                reach = sk.reach,
                isUlt = sk.isUlt,
                readyIn = math.max(0, readyAt - now),
            }
        end
        weaponView = {
            name = wa.name,
            basicRange = wa.basicRange,
            basicCooldown = wa.basicCooldown,
            skills = skillsView,
            ult = ultCharge,
            ultReady = (ultCharge or 0) >= 100,
        }
        local shortBits = {}
        shortBits[#shortBits + 1] = tostring(wa.name)
        shortBits[#shortBits + 1] = string.format("basic %sm/%.2fs", tostring(wa.basicRange), wa.basicCooldown)
        for _, sk in ipairs(wa.skills) do
            if sk.isUlt then
                shortBits[#shortBits + 1] = string.format("ULT %s", if ultCharge then (tostring(math.floor(ultCharge + 0.5)) .. "%") else "?")
            else
                shortBits[#shortBits + 1] = string.format("S%d %s %sm", sk.slot, sk.name, tostring(math.floor(sk.reach + 0.5)))
            end
        end
        weaponShort = table.concat(shortBits, " · ")

        local order = {}
        for _, sk in ipairs(wa.skills) do
            if not sk.isUlt then order[#order + 1] = sk end
        end
        table.sort(order, function(a, b)
            local sa = (a.power / math.max(1, a.cooldown)) + (if a.stun > 0 then 0.15 else 0)
            local sb = (b.power / math.max(1, b.cooldown)) + (if b.stun > 0 then 0.15 else 0)
            if sa == sb then return a.slot > b.slot end
            return sa > sb
        end)
        local oParts = {}
        for _, sk in ipairs(order) do
            oParts[#oParts + 1] = string.format("Skill %d (%s)", sk.slot, sk.name)
        end
        if #oParts > 0 then autoOrderText = table.concat(oParts, " → ") end
    end

    -- ข้อความสรุปสำหรับ UI / export
    local function joinBits(bits: { string }, sep: string?): string
        if #bits == 0 then return "-" end
        return table.concat(bits, sep or " · ")
    end

    local raidBits = {}
    raidBits[#raidBits + 1] = "โหมด: " .. modeName
    if roomName ~= "" then raidBits[#raidBits + 1] = "ห้อง: " .. roomName end
    if wave ~= nil then
        raidBits[#raidBits + 1] = string.format("Wave %d/%s", wave, tostring(waves or "?"))
    end
    if bossWave then raidBits[#raidBits + 1] = "Boss Wave กำลังสู้!" end
    if bossIn ~= nil and not bossWave and bossIn > 0 then
        raidBits[#raidBits + 1] = "บอสในอีก " .. tostring(bossIn) .. " wave"
    end
    if endless then raidBits[#raidBits + 1] = "Endless" end
    if floor ~= nil then raidBits[#raidBits + 1] = "Floor " .. tostring(floor) end
    if unitCount > 0 then
        raidBits[#raidBits + 1] = string.format("Units %d (Ult พร้อม %d)", unitCount, unitUltReady)
    end
    if modeInfo then
        raidBits[#raidBits + 1] = string.format("RaidMode: HP x%s, DMG x%s, ทีม %d", tostring(modeInfo.health), tostring(modeInfo.damage), modeInfo.team)
    end
    if arenaCenter then
        raidBits[#raidBits + 1] = string.format(
            "Arena (%d, %d, %d) R=%dm",
            math.floor(arenaCenter.X + 0.5),
            math.floor(arenaCenter.Y + 0.5),
            math.floor(arenaCenter.Z + 0.5),
            math.floor(arenaRadius + 0.5)
        )
    else
        raidBits[#raidBits + 1] = string.format("R=%dm", math.floor(arenaRadius + 0.5))
    end
    if nextBoss then
        raidBits[#raidBits + 1] = string.format("บอสถัดไป: Wave %d %s", nextBoss.wave, nextBoss.name)
    end
    local raidLine = joinBits(raidBits)

    local bossBits = {}
    local bossShort = "-"
    if boss then
        bossBits[#bossBits + 1] = string.format("Boss: %s", boss.displayName)
        if type(boss.title) == "string" and boss.title ~= "" and boss.title ~= boss.displayName then
            bossBits[#bossBits + 1] = boss.title
        end
        bossBits[#bossBits + 1] = string.format("HP %d%% (%d/%d)", boss.hpPct, math.floor(boss.hp + 0.5), math.floor(boss.maxHp + 0.5))
        bossBits[#bossBits + 1] = string.format("Phase %d/%d", boss.phase, boss.phasesTotal)
        if boss.nextPhaseAt then
            local nxt = string.format("Phase ถัดไปที่ ≤%d%%", math.floor(boss.nextPhaseAt * 100 + 0.5))
            if type(boss.nextPhaseFilm) == "string" then nxt = nxt .. " (" .. boss.nextPhaseFilm .. ")" end
            bossBits[#bossBits + 1] = nxt
        end
        if boss.weakness then
            local wk = boss.weakness
            bossBits[#bossBits + 1] = string.format("Weakness: %s ทุก %ss (อ่อน %ss)", wk.kind, tostring(wk.every), tostring(wk.seconds))
        end
        local st
        if weakWindow then
            st = "Weak Window! (ตีเต็มที่)"
        elseif flags.weakSoon then
            st = "Weak กำลังจะมา"
        elseif boss.immune then
            st = "Immune (อย่าตี)"
        elseif boss.enraged then
            st = "Enraged"
        else
            st = "ปกติ"
        end
        bossBits[#bossBits + 1] = "สถานะ: " .. st
        if type(boss.domain) == "string" and boss.domain ~= "" then
            bossBits[#bossBits + 1] = "Domain: " .. boss.domain
        end
        if #boss.moves > 0 then
            bossBits[#bossBits + 1] = "ท่า: " .. table.concat(boss.moves, ", ")
        end
        bossShort = string.format("%s %d%% P%d/%d", boss.displayName, boss.hpPct, boss.phase, boss.phasesTotal)
    else
        bossBits[#bossBits + 1] = "Boss: ไม่พบในขณะนี้"
    end
    local bossLine = joinBits(bossBits, "\n")
    if expectedBossText ~= "" then
        bossLine = bossLine .. "\nบอสตาม Wave ของด่าน: " .. expectedBossText
    end

    local mobBits = {}
    if mobCount == 0 then
        mobBits[#mobBits + 1] = "Mob: ไม่พบศัตรูทั่วไปในขณะนี้"
    else
        mobBits[#mobBits + 1] = string.format("Mob: %d ตัว · %d กลุ่ม", mobCount, #mobGroups)
        for _, g in ipairs(mobGroups) do
            local tags = {}
            if g.isBreakTarget then
                tags[#tags + 1] = "เป้าจาก Callout!"
            elseif g.isObjective then
                tags[#tags + 1] = "เป้าหมายกลไก"
            end
            if g.still then tags[#tags + 1] = "อยู่กับที่" end
            if g.threat and g.threat > 0 then tags[#tags + 1] = "อันตราย " .. tostring(g.threat) end
            mobBits[#mobBits + 1] = string.format(
                "• %s x%d%s",
                g.displayName,
                g.count,
                if #tags > 0 then " [" .. table.concat(tags, ", ") .. "]" else ""
            )
        end
        if priorityMob then
            mobBits[#mobBits + 1] = string.format(
                "เป้าสำคัญ: %s x%d (%s)",
                priorityMob.name,
                priorityMob.count,
                if priorityMob.reason == "callout" then "Callout" else "Objective"
            )
        end
    end
    local mobLine = table.concat(mobBits, "\n")

    local weaponLine
    if weaponView then
        local wl = {}
        wl[#wl + 1] = string.format("อาวุธ: %s · Basic ระยะ %sm / คูลดาวน์ %.2fs", weaponView.name, tostring(weaponView.basicRange), weaponView.basicCooldown)
        for _, sk in ipairs(weaponView.skills) do
            local st
            if sk.readyIn > 0.01 then
                st = string.format("รอ %.1fs", sk.readyIn)
            elseif sk.isUlt then
                local ch = if ultCharge then string.format("%d%%", math.floor(ultCharge + 0.5)) else "?"
                st = if (ultCharge or 0) >= 100 then ("ULT " .. ch .. " พร้อม!") else ("ULT " .. ch .. " (ยังไม่เต็ม)")
            else
                st = "พร้อม"
            end
            local extra = ""
            if sk.isUlt then
                extra = " · ULT"
            elseif sk.stun and sk.stun > 0 then
                extra = " · stun " .. tostring(sk.stun)
            end
            wl[#wl + 1] = string.format(
                "• [%d] %s (%s) · ระยะ %dm · cd %ss · power %s%s · %s",
                sk.slot,
                sk.name,
                sk.shape,
                math.floor(sk.reach + 0.5),
                tostring(sk.cooldown),
                tostring(sk.power),
                extra,
                st
            )
        end
        wl[#wl + 1] = "ลำดับสกิลอัตโนมัติ: " .. autoOrderText
        weaponLine = table.concat(wl, "\n")
    else
        weaponLine = "อาวุธ: ไม่พบข้อมูลอาวุธ Raid (ยังไม่ถืออาวุธ หรือยังโหลด config ไม่ได้)"
    end

    local mechBits = {}
    if callText ~= "" then
        mechBits[#mechBits + 1] = 'Callout: "' .. callText .. '"'
    else
        mechBits[#mechBits + 1] = "Callout: (ไม่พบข้อความ)"
    end
    local ct = {}
    if flags.compass then ct[#ct + 1] = "COMPASS (ห้ามตีบอส)" end
    if flags.jump then ct[#ct + 1] = "JUMP!" end
    if flags.green then ct[#ct + 1] = "วิ่งไปโซนเขียว" end
    if flags.gap then ct[#ct + 1] = "ยืนในช่องว่าง (GAP)" end
    if flags.attack then ct[#ct + 1] = "Weak Window - โจมตี!" end
    if flags.weakSoon then ct[#ct + 1] = "Weak กำลังจะมา" end
    if flags.chains then ct[#ct + 1] = "โซ่/Lock" end
    if flags.breakKeyword then ct[#ct + 1] = "BREAK: " .. flags.breakKeyword end
    if flags.immuneHint then ct[#ct + 1] = "Immune" end
    if #ct > 0 then mechBits[#mechBits + 1] = "แปล: " .. table.concat(ct, ", ") end
    mechBits[#mechBits + 1] = string.format(
        "อันตรายใกล้ตัว: %d%s · โซนเขียว: %s · Compass: %s · Weak Window: %s",
        hazardCount,
        if #hazardKinds > 0 then " (" .. table.concat(hazardKinds, ", ") .. ")" else "",
        if not greenZone then "ไม่มี" elseif greenInZone then "อยู่ในโซนเขียว" else "ต้องวิ่งเข้าโซนเขียว",
        if flags.compass then "ติด (ห้ามตี)" else "ปกติ",
        if weakWindow then "เปิดอยู่!" else "ปิด"
    )
    if #breakTokens > 0 then
        mechBits[#mechBits + 1] = "คำสำคัญจาก Callout: " .. table.concat(breakTokens, ", ")
    end
    local mechLine = table.concat(mechBits, "\n")

    -- อัปเดตผลวิเคราะห์
    analysis.isRaid = isRaid
    analysis.modeName = modeName
    analysis.modeInfo = modeInfo
    analysis.roomName = roomName
    analysis.wave = wave
    analysis.waves = waves
    analysis.bossWave = bossWave
    analysis.bossIn = bossIn
    analysis.floor = floor
    analysis.endless = endless
    analysis.arenaCenter = arenaCenter
    analysis.arenaRadius = arenaRadius
    analysis.callText = callText
    analysis.callout = flags
    analysis.bosses = bosses
    analysis.boss = boss
    analysis.bossCount = #bosses
    analysis.bossShort = bossShort
    analysis.mobCount = mobCount
    analysis.mobGroups = mobGroups
    analysis.priorityMob = priorityMob
    analysis.unitCount = unitCount
    analysis.unitUltReady = unitUltReady
    analysis.hazardCount = hazardCount
    analysis.hazardKinds = hazardKinds
    analysis.greenZone = greenZone
    analysis.greenInZone = greenInZone
    analysis.weakWindow = weakWindow
    analysis.compass = flags.compass == true
    analysis.weapon = weaponView
    analysis.weaponShort = weaponShort
    analysis.expectedBossText = expectedBossText
    analysis.raidLine = raidLine
    analysis.bossLine = bossLine
    analysis.mobLine = mobLine
    analysis.weaponLine = weaponLine
    analysis.mechLine = mechLine
    analysis.nextBoss = nextBoss
    analysis.autoOrderText = autoOrderText
end

local function useWeaponSlot(slot: number, hrp: BasePart, target: any, now: number?)
    now = now or os.clock()
    local dir = flatUnit(hrp.Position, target.pos)
    -- หันหน้าเข้าหาเป้าหมายก่อนใช้ท่า (และหันกล้องถ้าเปิด aimCamera เพื่อให้ aimAt ของเกมเลือกเป้านี้)
    if UserInputService.MouseBehavior ~= Enum.MouseBehavior.LockCenter then
        pcall(function()
            hrp.CFrame = CFrame.lookAt(hrp.Position, hrp.Position + dir)
        end)
        if Config.main.aimCamera then
            local cam = WS.CurrentCamera
            if cam then
                pcall(function()
                    local camPos = cam.CFrame.Position
                    cam.CFrame = CFrame.lookAt(camPos, Vector3.new(target.pos.X, camPos.Y, target.pos.Z))
                end)
            end
        end
    end
    local wa = getWeaponAnalysis()
    if slot == 0 then
        nextBasicAt = now + ((wa and wa.basicCooldown) or 0.42) + 0.03
    else
        local cd
        local lock = 0.5
        local sk = wa and wa.skillsById[slot] or nil
        if slot == 3 then
            cd = 0.8
            lock = 0.9
        else
            cd = (sk and sk.cooldown) or 6
            if sk then
                lock = (sk.windUp or 0.3) + 0.18
            end
        end
        skillReadyAt[slot] = now + cd + 0.05
        castLockUntil = math.max(castLockUntil, now + lock)
    end
    if RaidWeapon and type(RaidWeapon.Use) == "function" then
        pcall(RaidWeapon.Use, slot)
        return
    end
    local r = getTowerRemote("Weapon")
    if r and r:IsA("RemoteEvent") then
        pcall(function()
            r:FireServer({
                Slot = slot,
                DX = dir.X,
                DZ = dir.Z,
                Target = target.id or 0,
            })
        end)
    end
end

local function stepEndlessFallback(run: any, enemies: { any }, hrpPos: Vector3?, callout: any)
    -- สำหรับโหมดที่ตัวละครผู้เล่นไม่ได้ถืออาวุธ (เช่น Endless Dungeon / Tower ที่ยูนิตสู้แทน)
    local now = os.clock()
    local best = pickBestTarget(enemies, hrpPos or Vector3.zero, callout)
    if Config.main.autoFocus and best and best.id ~= lastFocusedId and now - lastFocusAt >= 0.4 then
        lastFocusedId = best.id
        lastFocusAt = now
        local r = getTowerRemote("Target")
        if r and r:IsA("RemoteEvent") then
            pcall(function() r:FireServer(best.id) end)
        end
    end
    if best then
        statusState.targetName = best.name
            .. (if best.boss then " [BOSS]" else "")
            .. (if best.minion then " [" .. tostring(best.minion) .. "]" else "")
        statusState.action = "Units Attacking"
    else
        statusState.targetName = "-"
        statusState.action = "Supporting Units"
    end
    if now - lastUnitUltAt >= 0.5 and run and type(run.Entities) == "table" then
        local rUlt = getTowerRemote("Ult")
        if rUlt and rUlt:IsA("RemoteEvent") then
            for id, ent in pairs(run.Entities) do
                if type(ent) == "table" and ent.IsUnit and not ent.DyingAt and ent.UltFull then
                    lastUnitUltAt = now
                    pcall(function() rUlt:FireServer(id) end)
                    break
                end
            end
        end
    end
    statusState.mode = if analysis.inRun and analysis.modeName ~= "" then analysis.modeName else "Dungeon (Units)"
end

------------------------------------------------------------------------
-- main tick
------------------------------------------------------------------------
local lastRollSkipAt = 0
local function fireButtonActivated(btn: Instance?)
    if not btn or not btn:IsA("GuiButton") then return end
    if firesignal then
        pcall(firesignal, btn.Activated)
    end
end

local function stepAutoSkipRolls()
    if not Config.automation.autoSkipRolls then return end
    local now = os.clock()
    if now - lastRollSkipAt < 0.14 then return end
    lastRollSkipAt = now

    local pg = LP:FindFirstChild("PlayerGui")
    if not pg then return end

    -- 1. Raid Chest Reel (RaidChests.Reel)
    local raidReelGui = pg:FindFirstChild("RaidReel")
    if raidReelGui and raidReelGui:IsA("ScreenGui") and raidReelGui.Enabled then
        if RaidReel and type(RaidReel.Skip) == "function" then
            pcall(RaidReel.Skip)
        end
    end

    -- 2. Summon Spin & Summon Results
    local summonSpin = pg:FindFirstChild("SummonSpin")
    if summonSpin and summonSpin:IsA("ScreenGui") and summonSpin.Enabled then
        fireButtonActivated(summonSpin:FindFirstChild("Dim"))
    end

    local summonResults = pg:FindFirstChild("SummonResults")
    if summonResults and summonResults:IsA("ScreenGui") and summonResults.Enabled then
        local results = summonResults:FindFirstChild("Results")
        local tapText = results and results:FindFirstChild("TapText")
        local txt = if tapText and tapText:IsA("TextLabel") then string.upper(tapText.Text) else ""
        if txt == "" or string.find(txt, "CONTINUE", 1, true) then
            fireButtonActivated(summonResults:FindFirstChild("TapClose"))
        end
    end

    -- 3. Shibuya / Pack Spin
    local shibuya = pg:FindFirstChild("ShibuyaSpin")
    if shibuya and shibuya:IsA("ScreenGui") and shibuya.Enabled then
        local root = shibuya:FindFirstChild("Root")
        if root then
            fireButtonActivated(root:FindFirstChild("Catcher"))
        end
    end
end

local lastAnalysisAt = 0

local function stepAutoPlay()
    if cleaned then return end
    resolveModules()
    stepAutoSkipRolls()

    local run = SkillFx and SkillFx.Run and SkillFx.Run() or nil
    local now = os.clock()

    -- 1. Auto Analyzer: วิเคราะห์เกมเป็นระยะ (ทำงานแม้ Auto Play ปิด ถ้าเปิด Analyzer ไว้)
    if Config.analyzer.enabled or Config.main.enabled then
        local interval = math.max(0.1, (tonumber(Config.analyzer.intervalMs) or 250) / 1000)
        if now - lastAnalysisAt >= interval then
            lastAnalysisAt = now
            local okA, errA = pcall(runAnalysis, run, now)
            if not okA then
                statusState.action = "Analyze Err: " .. tostring(errA)
            end
        end
    end

    if run then
        local w = run.Wave or "-"
        local ws = run.Waves or "-"
        statusState.wave = tostring(w) .. "/" .. tostring(ws)
    else
        statusState.wave = "-"
    end
    statusState.boss = analysis.bossShort or "-"
    if analysis.weaponShort then statusState.weapon = analysis.weaponShort end

    if not Config.main.enabled then
        statusState.mode = "Paused"
        statusState.action = "Disabled"
        statusState.targetName = "-"
        statusState.enemiesCount = 0
        return
    end

    syncGameToggles()

    if checkAutomation() then
        return
    end

    local _, hrp, hum = getCharParts()
    if not hrp or not hum then
        statusState.action = "Waiting Character..."
        return
    end

    local enemies, enemyCount = getLivingEnemies(run)
    statusState.enemiesCount = enemyCount
    local callout = analysis.callout or classifyCallout(getRaidCallText())
    local callText = analysis.callText or ""

    -- 2. กระโดดเมื่อมีคำสั่ง JUMP!
    if Config.dodge.autoJump and (callout.jump or string.find(callText, "JUMP", 1, true)) then
        hum.Jump = true
    end

    -- 3. เช็กโซนเขียว (Half-arena mechanic: RUN TO THE GREEN SIDE!)
    if Config.dodge.autoGreenZone and analysisRuntime.greenDest then
        hum:MoveTo(analysisRuntime.greenDest)
        statusState.action = "Move to Green Zone!"
        return
    end

    -- 3b. กลไก STAND IN THE GAP!: ไปยืนในช่องว่างของแถวทหาร
    if callout.gap and Config.dodge.autoDodge and analysisRuntime.gapDest then
        local gapDest = analysisRuntime.gapDest
        if flatDist(hrp.Position, gapDest) > 2 then
            hum:MoveTo(gapDest)
        end
        statusState.action = "Stand in the Gap!"
        return
    end

    -- 4. เช็กหลบวงเตือน/เส้นทางบอส (BossWarning/BossColumn) — ใช้ผลจาก Analyzer
    local arenaCenter = analysis.arenaCenter or parseVector3(LP:GetAttribute("DungeonArena"))
    local escapeDest = nil
    if Config.dodge.autoDodge then
        escapeDest = analysisRuntime.hazardDest
        if not escapeDest and not Config.analyzer.enabled then
            escapeDest = computeHazardEscape(hrp.Position, arenaCenter)
        end
    end
    if escapeDest then
        hum:MoveTo(escapeDest)
        statusState.action = "Dodging Hazard!"
        return
    end

    -- 5. เช็กเก็บกล่องสมบัติ (RaidChestsFolder)
    local chestPart, chestPrompt, chestIdx = findNearestChest(hrp.Position)
    if chestPart and chestPrompt and chestIdx ~= nil then
        local dist = flatDist(hrp.Position, chestPart.Position)
        if dist > 11 then
            hum:MoveTo(Vector3.new(chestPart.Position.X, hrp.Position.Y, chestPart.Position.Z))
            statusState.action = "Walking to Chest #" .. tostring(chestIdx)
        else
            if now - lastChestFireAt >= 0.35 then
                lastChestFireAt = now
                if fireproximityprompt then
                    pcall(fireproximityprompt, chestPrompt)
                end
                local rChest = getTowerRemote("RaidChest")
                if rChest and rChest:IsA("RemoteEvent") then
                    pcall(function() rChest:FireServer(chestIdx) end)
                end
            end
            statusState.action = "Opening Chest #" .. tostring(chestIdx)
        end
        return
    end

    -- 6. เช็กโหมดที่ถืออาวุธได้ (Raid) vs โหมดที่ยูนิตสู้แทน (Dungeon/Endless/Tower)
    local wpShown = WeaponPanel and WeaponPanel.Shown and WeaponPanel.Shown() == true
    local inIntro = LP:GetAttribute("DungeonIntro") ~= nil
    local modeName = if analysis.modeName and analysis.modeName ~= "" and analysis.modeName ~= "Idle" then analysis.modeName else nil
    if not wpShown then
        if run then
            stepEndlessFallback(run, enemies, hrp.Position, callout)
        else
            statusState.mode = if inIntro then "Cutscene" elseif modeName then modeName elseif analysis.isRaid then "Waiting Raid" else "Idle"
            statusState.action = if inIntro then "Skipping/Intro" else "Idle"
            statusState.targetName = "-"
        end
        return
    end

    statusState.mode = modeName or "Raid"

    local compassOn = callout.compass or isCompassActive(callText)
    local target = pickBestTarget(enemies, hrp.Position, callout)
    if not target then
        statusState.targetName = if compassOn then "Boss (Compass!)" else "-"
        statusState.action = if compassOn then "Waiting Compass..." else "Waiting Wave..."
        -- ถ้าโดน Compass บอกห้ามตี และอยู่ใกล้บอสเกินไป ให้ถอยออกมาหน่อย
        if compassOn and #enemies > 0 then
            local boss = enemies[1]
            for _, e in ipairs(enemies) do
                if e.boss then
                    boss = e
                    break
                end
            end
            local away = flatUnit(boss.pos, hrp.Position)
            hum:MoveTo(Vector3.new(hrp.Position.X + away.X * 14, hrp.Position.Y, hrp.Position.Z + away.Z * 14))
        end
        return
    end

    local tTags = {}
    if target.boss then tTags[#tTags + 1] = "BOSS" end
    if target.minion ~= nil then tTags[#tTags + 1] = tostring(target.minion) end
    statusState.targetName = target.name .. (if #tTags > 0 then " [" .. table.concat(tTags, "/") .. "]" else "")

    -- Focus target ให้ยูนิตช่วยตี
    if Config.main.autoFocus and target.id ~= lastFocusedId and now - lastFocusAt >= 0.25 then
        lastFocusedId = target.id
        lastFocusAt = now
        local rTarget = getTowerRemote("Target")
        if rTarget and rTarget:IsA("RemoteEvent") then
            pcall(function() rTarget:FireServer(target.id) end)
        end
    end

    -- คำนวณระยะห่างจากขอบตัวศัตรู (ใช้ค่า body เดียวกับที่ตัวเกมใช้คิดระยะตี)
    local rawDist = flatDist(hrp.Position, target.pos)
    local edgeDist = math.max(0, rawDist - target.body)

    -- เดินเข้าหาเป้าหมาย
    if Config.main.autoWalk then
        local desiredDist = Config.main.attackDistance
        if edgeDist > desiredDist then
            local dirToTarget = flatUnit(hrp.Position, target.pos)
            local stopDist = math.max(3, target.body + desiredDist - 2)
            local moveGoal = Vector3.new(
                target.pos.X - dirToTarget.X * stopDist,
                hrp.Position.Y,
                target.pos.Z - dirToTarget.Z * stopDist
            )
            hum:MoveTo(moveGoal)
        elseif Config.main.strafe then
            if now - lastStrafeFlip >= 1.4 then
                lastStrafeFlip = now
                strafeSign = -strafeSign
            end
            local dirToTarget = flatUnit(hrp.Position, target.pos)
            local tangent = Vector3.new(-dirToTarget.Z * strafeSign, 0, dirToTarget.X * strafeSign)
            local orbitPos = hrp.Position + tangent * 6
            local ox, oz = orbitPos.X, orbitPos.Z
            -- ไม่ให้เดินหลุดขอบอารีนา (ใช้รัศมีจริงจาก Attribute ของเกม)
            if analysis.arenaCenter and analysis.arenaRadius then
                local offX = ox - analysis.arenaCenter.X
                local offZ = oz - analysis.arenaCenter.Z
                local d = math.sqrt(offX * offX + offZ * offZ)
                local lim = math.max(10, analysis.arenaRadius - 4)
                if d > lim and d > 0.01 then
                    ox = analysis.arenaCenter.X + (offX / d) * lim
                    oz = analysis.arenaCenter.Z + (offZ / d) * lim
                end
            end
            hum:MoveTo(Vector3.new(ox, hrp.Position.Y, oz))
        end
    end

    -- 7. โจมตี: Ult -> สกิล 1/2 (ตามระยะและคูลดาวน์จริงจาก RaidWeaponConfig) -> Basic
    local wa = getWeaponAnalysis()
    local ultCharge = tonumber(LP:GetAttribute("RaidUlt")) or 0
    local canCast = now >= castLockUntil
    local ultSkill = wa and wa.skillsById[3] or nil
    local ultReach = (ultSkill and ultSkill.reach) or 28

    if Config.main.autoWeaponUlt and canCast and ultCharge >= 100 and edgeDist <= ultReach + 2 and now - lastUltAt >= 0.8 then
        lastUltAt = now
        useWeaponSlot(3, hrp, target, now)
        statusState.action = "Casting ULT!" .. (if ultSkill and ultSkill.name then " " .. tostring(ultSkill.name) else "")
        return
    end

    if Config.main.autoSkills and canCast then
        local castOrder = {}
        if wa and #wa.skills > 0 then
            for _, sk in ipairs(wa.skills) do
                if not sk.isUlt then castOrder[#castOrder + 1] = sk end
            end
            if Config.analyzer.enabled and Config.analyzer.autoWeaponSkills then
                -- เรียงตามประสิทธิภาพ: power / cooldown (+ โบนัสสกิลมี stun)
                table.sort(castOrder, function(a, b)
                    local sa = (a.power / math.max(1, a.cooldown)) + (if a.stun > 0 then 0.15 else 0)
                    local sb = (b.power / math.max(1, b.cooldown)) + (if b.stun > 0 then 0.15 else 0)
                    if sa == sb then return a.slot > b.slot end
                    return sa > sb
                end)
            else
                table.sort(castOrder, function(a, b) return a.slot > b.slot end)
            end
        else
            castOrder = {
                { slot = 2, name = "Skill 2", reach = 20, cooldown = 10 },
                { slot = 1, name = "Skill 1", reach = 20, cooldown = 6 },
            }
        end
        for _, sk in ipairs(castOrder) do
            local readyAt = skillReadyAt[sk.slot] or 0
            local reach = tonumber(sk.reach) or 20
            if now >= readyAt and edgeDist <= math.max(4, reach - 2) then
                if sk.slot == 2 then
                    lastSkill2At = now
                elseif sk.slot == 1 then
                    lastSkill1At = now
                end
                useWeaponSlot(sk.slot, hrp, target, now)
                statusState.action = string.format("Casting Skill %d: %s", sk.slot, sk.name)
                return
            end
        end
    end

    local basicRange = (wa and wa.basicRange) or 16
    if Config.main.autoBasic and now >= nextBasicAt and now >= castLockUntil and edgeDist <= math.max(4, basicRange - 1.5) then
        lastBasicAt = now
        useWeaponSlot(0, hrp, target, now)
        statusState.action = "Attacking: " .. target.name
    elseif edgeDist > basicRange - 1.5 then
        statusState.action = "Approaching (" .. math.floor(edgeDist) .. "m)"
    else
        statusState.action = "Waiting Cooldown..."
    end
end

connect(RunService.Heartbeat, function()
    local ok, err = pcall(stepAutoPlay)
    if not ok then
        statusState.action = "Err: " .. tostring(err)
    end
end)

-- Anti-AFK
connect(LP.Idled, function()
    if Config.automation.antiAfk then
        pcall(function()
            VirtualUser:CaptureController()
            VirtualUser:ClickButton2(Vector2.new())
        end)
    end
end)

------------------------------------------------------------------------
-- SubaruUI Window & Controls
------------------------------------------------------------------------
local window = nil
local mainToggleCtrl = nil

local function notify(title, text, kind)
    if window and Config.settings.notifications then
        pcall(function()
            window:Notify({
                Title = title,
                Content = text,
                Type = kind or "Info",
                Duration = 2.5,
            })
        end)
    end
end

if SubaruUI then
    window = SubaruUI:CreateWindow({
        Title = "Dungeon & Raid · Auto Play",
        Subtitle = "Subaru Hub · Auto Analyzer & Raid Bot",
        Theme = Config.settings.theme,
        ToggleKey = Enum.KeyCode[Config.settings.menuKey],
        Resizable = true,
        Width = 720,
        Height = 500,
        ConfigFolder = "InfiniteTrainAuto",
        DisplayOrder = 999,
    })
    if not Config.settings.menuOnStart and window and window.SetVisible then
        pcall(function() window:SetVisible(false) end)
    end

    onCleanup(function()
        pcall(function()
            if window and window.Destroy then
                window:Destroy()
            end
        end)
        window = nil
    end)

    -- Tab 1: Auto Play
    local tabMain = window:CreateTab({
        Name = "Auto Play",
        Description = "ควบคุมบอทต่อสู้และกำหนดเป้าหมาย",
    })

    local secMaster = tabMain:Section({
        Name = "สถานะ & ควบคุมหลัก",
        Description = "เปิด-ปิดการทำงานหลักของ Auto Play",
    })

    local statusLabel = secMaster:Label({
        Text = "Status: Idle | Wave: - | Target: -",
    })

    mainToggleCtrl = secMaster:Toggle({
        Name = "Enable Auto Play",
        Description = "เริ่ม/หยุดบอท Auto Play ทั้งระบบ",
        Default = Config.main.enabled,
        Flag = "enabled",
        Callback = function(v)
            Config.main.enabled = v
            scheduleConfigSave()
            notify("Auto Play", if v then "เปิดใช้งาน Auto Play แล้ว" else "หยุดการทำงาน Auto Play แล้ว", if v then "Success" else "Warning")
        end,
    })

    secMaster:Keybind({
        Name = "Quick Toggle Key",
        Description = "ปุ่มลัดเปิด/ปิด Auto Play ทันที",
        Default = Config.main.toggleKey,
        Flag = "toggleKey",
        Callback = function(k)
            local name = typeof(k) == "EnumItem" and k.Name or tostring(k)
            if validKeyName(name) then
                Config.main.toggleKey = name
                scheduleConfigSave()
            end
        end,
    })

    local secCombat = tabMain:Section({
        Name = "การต่อสู้ & การเดิน",
        Description = "เลือกสกิลและการเข้าหาเป้าหมาย",
    })

    secCombat:Toggle({
        Name = "Auto Walk to Target",
        Description = "เดินเข้าหามอนสเตอร์และบอสอัตโนมัติ",
        Default = Config.main.autoWalk,
        Flag = "autoWalk",
        Callback = function(v) Config.main.autoWalk = v; scheduleConfigSave() end,
    })

    secCombat:Toggle({
        Name = "Strafe Around Target",
        Description = "เดินวนรอบเป้าหมายระหว่างโจมตีเพื่อลดโอกาสโดนตี",
        Default = Config.main.strafe,
        Flag = "strafe",
        Callback = function(v) Config.main.strafe = v; scheduleConfigSave() end,
    })

    secCombat:Toggle({
        Name = "Auto Basic Attack",
        Description = "ตีธรรมดาอัตโนมัติเมื่ออยู่ในระยะ",
        Default = Config.main.autoBasic,
        Flag = "autoBasic",
        Callback = function(v) Config.main.autoBasic = v; scheduleConfigSave() end,
    })

    secCombat:Toggle({
        Name = "Auto Skills (Z / X)",
        Description = "กดใช้สกิล 1 และ 2 อัตโนมัติเมื่อคูลดาวน์พร้อม",
        Default = Config.main.autoSkills,
        Flag = "autoSkills",
        Callback = function(v) Config.main.autoSkills = v; scheduleConfigSave() end,
    })

    secCombat:Toggle({
        Name = "Auto Weapon Ult (C)",
        Description = "ใช้ท่าไม้ตายอัตโนมัติเมื่อเกจ RaidUlt เต็ม 100%",
        Default = Config.main.autoWeaponUlt,
        Flag = "autoWeaponUlt",
        Callback = function(v) Config.main.autoWeaponUlt = v; scheduleConfigSave() end,
    })

    secCombat:Toggle({
        Name = "Auto Clash QTE (CLICK!)",
        Description = "กดรัวอัตโนมัติในช่วง Clash ปะทะบอส",
        Default = Config.main.autoClash,
        Flag = "autoClash",
        Callback = function(v) Config.main.autoClash = v; scheduleConfigSave() end,
    })

    secCombat:Toggle({
        Name = "Auto Focus Target",
        Description = "สั่งยูนิตในทีมโฟกัสเป้าหมายเดียวกัน",
        Default = Config.main.autoFocus,
        Flag = "autoFocus",
        Callback = function(v) Config.main.autoFocus = v; scheduleConfigSave() end,
    })

    secCombat:Dropdown({
        Name = "Target Priority",
        Description = "ลำดับความสำคัญในการเลือกเป้าหมาย",
        Options = TARGET_MODE_OPTIONS,
        Default = Config.main.targetMode,
        Flag = "targetMode",
        Callback = function(v) Config.main.targetMode = v; scheduleConfigSave() end,
    })

    secCombat:Slider({
        Name = "Attack Distance",
        Description = "ระยะห่างที่ต้องการยืนตีเป้าหมาย (studs)",
        Min = 5,
        Max = 25,
        Default = Config.main.attackDistance,
        Step = 1,
        Suffix = "m",
        Flag = "attackDistance",
        Callback = function(v) Config.main.attackDistance = v; scheduleConfigSave() end,
    })

    -- Tab 2: Dodge & World
    local tabDodge = window:CreateTab({
        Name = "Dodge & Chests",
        Description = "ระบบหลบท่าบอสและเก็บกล่องรางวัล",
    })

    local secDodge = tabDodge:Section({
        Name = "หลบหลีกท่าบอส (Boss Mechanics)",
        Description = "อ่านค่า BossWarning และ RaidZone แบบเรียลไทม์",
    })

    secDodge:Toggle({
        Name = "Auto Dodge Warnings",
        Description = "เดินออกจากวงแดงและเส้นทางพุ่งของบอส (BossWarning)",
        Default = Config.dodge.autoDodge,
        Flag = "autoDodge",
        Callback = function(v) Config.dodge.autoDodge = v; scheduleConfigSave() end,
    })

    secDodge:Toggle({
        Name = "Auto Move to Green Zone",
        Description = "วิ่งเข้าโซนสีเขียวอัตโนมัติเมื่อบอสแบ่งครึ่งสนาม",
        Default = Config.dodge.autoGreenZone,
        Flag = "autoGreenZone",
        Callback = function(v) Config.dodge.autoGreenZone = v; scheduleConfigSave() end,
    })

    secDodge:Toggle({
        Name = "Auto Jump Shockwaves",
        Description = "กระโดดอัตโนมัติเมื่อขึ้นข้อความ JUMP!",
        Default = Config.dodge.autoJump,
        Flag = "autoJump",
        Callback = function(v) Config.dodge.autoJump = v; scheduleConfigSave() end,
    })

    secDodge:Toggle({
        Name = "Respect Akaza Compass",
        Description = "หยุดตีบอสเมื่อขึ้น Compass / Immune เพื่อไม่ให้โดนสวน",
        Default = Config.dodge.respectCompass,
        Flag = "respectCompass",
        Callback = function(v) Config.dodge.respectCompass = v; scheduleConfigSave() end,
    })

    secDodge:Slider({
        Name = "Dodge Safety Margin",
        Description = "ระยะเผื่อปลอดภัยเพิ่มเติมจากขอบวงแดง",
        Min = 1,
        Max = 14,
        Default = Config.dodge.dodgePadding,
        Step = 1,
        Suffix = "m",
        Flag = "dodgePadding",
        Callback = function(v) Config.dodge.dodgePadding = v; scheduleConfigSave() end,
    })

    local secChests = tabDodge:Section({
        Name = "กล่องรางวัล (Raid Chests)",
        Description = "เดินเปิดกล่องระหว่างเวฟและหลังปราบบอส",
    })

    secChests:Toggle({
        Name = "Auto Open Raid Chests",
        Description = "เดินไปเปิดกล่องที่ยังไม่เปิดใน RaidChestsFolder อัตโนมัติ",
        Default = Config.dodge.autoChests,
        Flag = "autoChests",
        Callback = function(v) Config.dodge.autoChests = v; scheduleConfigSave() end,
    })

    -- Tab 3: Automation
    local tabAuto = window:CreateTab({
        Name = "Automation",
        Description = "ระบบอำนวยความสะดวกและฟาร์มต่อเนื่อง",
    })

    local secFlow = tabAuto:Section({
        Name = "ลูปการเล่นอัตโนมัติ",
        Description = "ข้ามคัตซีน เริ่มรอบ และกดเล่นซ้ำ",
    })

    secFlow:Toggle({
        Name = "Auto Skip Films",
        Description = "ข้ามคัตซีนเปิดตัว/ท่าบอสอัตโนมัติ (SkipFilm)",
        Default = Config.automation.autoSkipFilm,
        Flag = "autoSkipFilm",
        Callback = function(v) Config.automation.autoSkipFilm = v; scheduleConfigSave() end,
    })

    secFlow:Toggle({
        Name = "Auto Skip Rolls & Chests",
        Description = "กดข้ามแอนิเมชันสุ่มของ/เปิดกล่อง RaidReel, Summon, ShibuyaSpin อัตโนมัติ",
        Default = Config.automation.autoSkipRolls,
        Flag = "autoSkipRolls",
        Callback = function(v) Config.automation.autoSkipRolls = v; scheduleConfigSave() end,
    })

    secFlow:Toggle({
        Name = "Auto Start Now (Lobby)",
        Description = "กดเริ่ม Raid ทันทีเมื่ออยู่ในหน้า Lobby",
        Default = Config.automation.autoStartNow,
        Flag = "autoStartNow",
        Callback = function(v) Config.automation.autoStartNow = v; scheduleConfigSave() end,
    })

    secFlow:Toggle({
        Name = "Auto Replay on End",
        Description = "กดเล่นซ้ำอัตโนมัติเมื่อจบด่านหรือแพ้",
        Default = Config.automation.autoReplay,
        Flag = "autoReplay",
        Callback = function(v) Config.automation.autoReplay = v; scheduleConfigSave() end,
    })

    secFlow:Toggle({
        Name = "Sync Game Auto Ult",
        Description = "เปิดปุ่ม Auto Ult ของตัวเกมให้อัตโนมัติ",
        Default = Config.automation.syncAutoUlt,
        Flag = "syncAutoUlt",
        Callback = function(v) Config.automation.syncAutoUlt = v; scheduleConfigSave() end,
    })

    secFlow:Toggle({
        Name = "Sync Game Auto Replay",
        Description = "เปิดปุ่ม Auto Replay ของตัวเกมให้อัตโนมัติ",
        Default = Config.automation.syncAutoReplay,
        Flag = "syncAutoReplay",
        Callback = function(v) Config.automation.syncAutoReplay = v; scheduleConfigSave() end,
    })

    secFlow:Toggle({
        Name = "Anti-AFK",
        Description = "ป้องกันการโดนเตะเมื่อเปิดบอททิ้งไว้นาน",
        Default = Config.automation.antiAfk,
        Flag = "antiAfk",
        Callback = function(v) Config.automation.antiAfk = v; scheduleConfigSave() end,
    })

    -- Tab 4: Analyzer (Auto วิเคราะห์ Raid/Boss/Mob/อาวุธ)
    local tabAnalyzer = window:CreateTab({
        Name = "Analyzer",
        Description = "ผลวิเคราะห์ Raid / Boss / Mob / อาวุธ-สกิล อัตโนมัติแบบเรียลไทม์",
    })

    local secAnaView = tabAnalyzer:Section({
        Name = "ผลวิเคราะห์แบบเรียลไทม์",
        Description = "อัปเดตอัตโนมัติจากข้อมูลจริงของเกม (ไม่ผูกชื่อด่านหรือบอส)",
    })

    local anaRaidLabel = secAnaView:Label({ Text = "Raid: กำลังรอข้อมูล..." })
    local anaBossLabel = secAnaView:Label({ Text = "Boss: -" })
    local anaMobLabel = secAnaView:Label({ Text = "Mob: -" })
    local anaWeaponLabel = secAnaView:Label({ Text = "อาวุธ: -" })
    local anaMechLabel = secAnaView:Label({ Text = "กลไก: -" })

    local secAnaCfg = tabAnalyzer:Section({
        Name = "ตั้งค่า Auto Analyzer",
        Description = "ควบคุมการวิเคราะห์เกมและการใช้ผลกับบอท",
    })

    secAnaCfg:Toggle({
        Name = "Enable Auto Analyzer",
        Description = "วิเคราะห์ Raid/Boss/Mob/อาวุธอัตโนมัติ (ทำงานแม้ Auto Play ปิด)",
        Default = Config.analyzer.enabled,
        Flag = "analyzerEnabled",
        Callback = function(v)
            Config.analyzer.enabled = v
            scheduleConfigSave()
        end,
    })

    secAnaCfg:Toggle({
        Name = "Analyze Skill Rotation",
        Description = "เลือกสกิล 1/2 อัตโนมัติจากค่า power/คูลดาวน์/ระยะของอาวุธที่ถือ",
        Default = Config.analyzer.autoWeaponSkills,
        Flag = "analyzerAutoWeaponSkills",
        Callback = function(v)
            Config.analyzer.autoWeaponSkills = v
            scheduleConfigSave()
        end,
    })

    secAnaCfg:Slider({
        Name = "Analyze Interval",
        Description = "ความถี่ในการสแกนและอัปเดตผลวิเคราะห์",
        Min = 100,
        Max = 1000,
        Default = Config.analyzer.intervalMs,
        Step = 50,
        Suffix = "ms",
        Flag = "analyzerIntervalMs",
        Callback = function(v)
            Config.analyzer.intervalMs = math.clamp(tonumber(v) or 250, 100, 1000)
            scheduleConfigSave()
        end,
    })

    secAnaCfg:Label({ Text = "หมายเหตุ: Analyzer อ่านเฉพาะสถานะเกม (ไม่ยิง remote) ใช้ร่วมกับ Auto Play ได้ทันทีเมื่อเปิดสคริปต์" })

    -- Tab 5: Settings
    local tabSettings = window:CreateTab({
        Name = "Settings",
        Description = "ตั้งค่าหน้าต่าง ธีม และการบันทึกค่า",
    })

    local secUi = tabSettings:Section({
        Name = "หน้าต่าง & คีย์ลัด",
        Description = "ปรับแต่งการแสดงผลของเมนู",
    })

    secUi:Keybind({
        Name = "Menu Toggle Key",
        Description = "ปุ่มเปิด/ปิดหน้าต่างเมนู",
        Default = Config.settings.menuKey,
        Flag = "menuKey",
        Callback = function(k)
            local name = typeof(k) == "EnumItem" and k.Name or tostring(k)
            if validKeyName(name) then
                Config.settings.menuKey = name
                pcall(function()
                    if window and window.SetToggleKey then
                        window:SetToggleKey(Enum.KeyCode[name])
                    end
                end)
                scheduleConfigSave()
            end
        end,
    })

    secUi:Dropdown({
        Name = "Theme",
        Description = "เปลี่ยนธีมสีของหน้าต่าง SubaruUI",
        Options = THEME_OPTIONS,
        Default = Config.settings.theme,
        Flag = "theme",
        Callback = function(v)
            Config.settings.theme = normalizeTheme(v)
            pcall(function()
                if window and window.SetTheme then
                    window:SetTheme(Config.settings.theme)
                end
            end)
            scheduleConfigSave()
        end,
    })

    secUi:Toggle({
        Name = "Open Menu on Start",
        Description = "แสดงหน้าต่างเมนูทันทีเมื่อรันสคริปต์",
        Default = Config.settings.menuOnStart,
        Flag = "menuOnStart",
        Callback = function(v) Config.settings.menuOnStart = v; scheduleConfigSave() end,
    })

    secUi:Toggle({
        Name = "Notifications",
        Description = "แสดงการแจ้งเตือนเมื่อเปิด/ปิดฟังก์ชัน",
        Default = Config.settings.notifications,
        Flag = "notifications",
        Callback = function(v) Config.settings.notifications = v; scheduleConfigSave() end,
    })

    secUi:Toggle({
        Name = "Auto Save Config",
        Description = "บันทึกการตั้งค่าลงไฟล์อัตโนมัติ",
        Default = Config.settings.autoSave,
        Flag = "autoSave",
        Callback = function(v) Config.settings.autoSave = v; scheduleConfigSave() end,
    })

    local saveInfo = secUi:Label({ Text = "Config: " .. CONFIG_PATH })
    setSaveIndicator = function(msg)
        pcall(function()
            if saveInfo and saveInfo.Row then
                saveInfo.Row.Text = "Config: " .. CONFIG_PATH .. " (" .. msg .. ")"
            end
        end)
    end

    secUi:Button({
        Name = "Save Config Now",
        Style = "Primary",
        Callback = function()
            if saveConfigNow() then
                notify("Config", "บันทึกการตั้งค่าเรียบร้อย", "Success")
            end
        end,
    })

    secUi:Button({
        Name = "Reset Defaults",
        Style = "Secondary",
        Callback = function()
            Config = deepCopy(DEFAULT_CONFIG)
            clampConfig()
            saveConfigNow()
            notify("Config", "รีเซ็ตค่าเริ่มต้นแล้ว (โหลดสคริปต์ใหม่เพื่อรีเฟรช UI)", "Warning")
        end,
    })

    secUi:Button({
        Name = "Unload Script",
        Style = "Danger",
        Callback = function()
            doCleanup()
        end,
    })

    -- อัปเดต status label + แท็บ Analyzer เป็นระยะ
    task.spawn(function()
        while not cleaned do
            pcall(function()
                if statusLabel and statusLabel.Row then
                    statusLabel.Row.Text = string.format(
                        "[%s] Wave: %s | Enemies: %d | Boss: %s | Target: %s | %s",
                        statusState.mode,
                        statusState.wave,
                        statusState.enemiesCount,
                        tostring(statusState.boss or "-"),
                        statusState.targetName,
                        statusState.action
                    )
                end
                if Config.analyzer.enabled then
                    if anaRaidLabel and anaRaidLabel.Row then anaRaidLabel.Row.Text = analysis.raidLine end
                    if anaBossLabel and anaBossLabel.Row then anaBossLabel.Row.Text = analysis.bossLine end
                    if anaMobLabel and anaMobLabel.Row then anaMobLabel.Row.Text = analysis.mobLine end
                    if anaWeaponLabel and anaWeaponLabel.Row then anaWeaponLabel.Row.Text = analysis.weaponLine end
                    if anaMechLabel and anaMechLabel.Row then anaMechLabel.Row.Text = analysis.mechLine end
                else
                    if anaRaidLabel and anaRaidLabel.Row then anaRaidLabel.Row.Text = "Auto Analyzer ปิดอยู่ (เปิดได้ที่หัวข้อ ตั้งค่า Auto Analyzer)" end
                end
            end)
            task.wait(0.25)
        end
    end)
end

-- Quick toggle keybind listener
connect(UserInputService.InputBegan, function(input, gp)
    if gp or cleaned then return end
    if input.UserInputType == Enum.UserInputType.Keyboard and input.KeyCode.Name == Config.main.toggleKey then
        local nextVal = not Config.main.enabled
        Config.main.enabled = nextVal
        if mainToggleCtrl and mainToggleCtrl.Set then
            pcall(function() mainToggleCtrl:Set(nextVal) end)
        else
            scheduleConfigSave()
            notify("Auto Play", if nextVal then "เปิดใช้งาน Auto Play แล้ว" else "หยุดการทำงาน Auto Play แล้ว", if nextVal then "Success" else "Warning")
        end
    end
end)

-- เผื่อควบคุมจากภายนอก / test
if getgenv then
    pcall(function()
        getgenv().__InfiniteTrainAuto = {
            Version = "2026.12.30-analyzer",
            Config = Config,
            Status = statusState,
            Analysis = analysis, -- ผลวิเคราะห์ Raid/Boss/Mob/อาวุธแบบเรียลไทม์ (อ่านเท่านั้น)
            SetEnabled = function(v: boolean)
                Config.main.enabled = v == true
                if mainToggleCtrl and mainToggleCtrl.Set then
                    pcall(function() mainToggleCtrl:Set(Config.main.enabled) end)
                end
            end,
            Cleanup = doCleanup,
        }
    end)
end

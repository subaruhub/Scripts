--[[
    AFK Lite  —  จอดำ / ปิดเรนเดอร์ / ปิดเอฟเฟค / ลดโหลดเครื่อง
    ------------------------------------------------------------------
    • เปิด-ปิดได้ทีละอย่าง หรือกด "เปิดทั้งหมด" / "ปิดทั้งหมด"
    • RightShift = เปิด/ปิดเมนู
    • F9        = ปิดทุกอย่างฉุกเฉิน (คืนค่าทั้งหมด)
    • ทุกอย่างคืนค่าเดิมได้ (Transparency / Enabled / กล้อง / คุณภาพ / fps)
--]]

local Players           = game:GetService("Players")
local Lighting          = game:GetService("Lighting")
local RunService        = game:GetService("RunService")
local SoundService      = game:GetService("SoundService")
local UserInputService  = game:GetService("UserInputService")

local LP = Players.LocalPlayer
local WS = workspace

-- STATE มาจาก live-reload; ถ้ารันแบบ execute จะไม่มี
local R = STATE or { onCleanup = function() end }
local genv = (getgenv and getgenv()) or _G

-- เก็บกวาดของจากรอบก่อนที่อาจค้างอยู่ (กรณีสคริปต์เคย crash)
do
    local old = genv.__AFKLite
    if type(old) == "table" then
        for _, key in ipairs({ "black", "gui" }) do
            local o = old[key]
            if typeof(o) == "Instance" and o.Parent then
                pcall(function() o:Destroy() end)
            end
        end
        genv.__AFKLite = nil
    end
end

local function hud()
    local ok, h = pcall(function() return gethui() end)
    if ok and typeof(h) == "Instance" then return h end
    return game:GetService("CoreGui")
end

local function new(class, props, parent)
    local o = Instance.new(class)
    for k, v in pairs(props or {}) do o[k] = v end
    if parent then o.Parent = parent end
    return o
end

local UserSettingsFn
do
    local ok, v = pcall(function() return UserSettings end)
    if ok then UserSettingsFn = v end
end

local function gameSettings()
    if not UserSettingsFn then return nil end
    local ok, gs = pcall(function() return UserSettingsFn().GameSettings end)
    if ok then return gs end
    return nil
end

--==================================================================
--  จอดำ  (ScreenGui ดำเต็มจอ + คำใบ้)
--==================================================================
local blackGui = new("ScreenGui", {
    Name = "AFKLite_Black",
    DisplayOrder = 99999,
    IgnoreGuiInset = true,
    ResetOnSpawn = false,
    ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
    Enabled = false,
}, hud())

new("Frame", {
    Name = "Black",
    Size = UDim2.fromScale(1, 1),
    BackgroundColor3 = Color3.new(0, 0, 0),
    BackgroundTransparency = 0,
    BorderSizePixel = 0,
}, blackGui)

local hint = new("TextLabel", {
    Name = "Hint",
    Size = UDim2.fromOffset(560, 34),
    Position = UDim2.new(0.5, 0, 0, 18),
    AnchorPoint = Vector2.new(0.5, 0),
    BackgroundTransparency = 1,
    Font = Enum.Font.GothamMedium,
    TextSize = 15,
    TextColor3 = Color3.fromRGB(120, 190, 255),
    Text = "AFK Lite กำลังทำงาน  •  RightShift = เมนู  •  F9 = ปิดทั้งหมด",
    Visible = false,
    ZIndex = 2,
}, blackGui)

--==================================================================
--  ตัวช่วย: ปิด/เปิด Enabled ของ effect ตามคลาส
--==================================================================
local function makeDisabler(roots, classes)
    local ctrl = {
        enabled = false,
        saved = {},
        conns = {},
    }

    local function applyOne(inst)
        if not classes[inst.ClassName] then return end
        if ctrl.saved[inst] == nil then
            local ok, v = pcall(function() return inst.Enabled end)
            if not ok then return end
            ctrl.saved[inst] = v
        end
        pcall(function() inst.Enabled = false end)
    end

    function ctrl.scan()
        for _, root in ipairs(roots) do
            if root then
                for _, d in ipairs(root:GetDescendants()) do
                    applyOne(d)
                end
            end
        end
    end

    function ctrl.on(v)
        if ctrl.enabled == v then return end
        ctrl.enabled = v

        if v then
            ctrl.scan()
            for _, root in ipairs(roots) do
                if root then
                    table.insert(ctrl.conns, root.DescendantAdded:Connect(function(d)
                        if ctrl.enabled then applyOne(d) end
                    end))
                end
            end
        else
            for inst, v0 in pairs(ctrl.saved) do
                pcall(function() inst.Enabled = v0 end)
            end
            table.clear(ctrl.saved)
            for _, c in ipairs(ctrl.conns) do
                pcall(function() c:Disconnect() end)
            end
            table.clear(ctrl.conns)
        end
    end

    return ctrl
end

-- effect ทั่วโลก (อนุภาค/เส้น/แสง/highlight)
local fxClasses = {
    ParticleEmitter = true, Fire = true, Smoke = true, Sparkles = true,
    Trail = true, Beam = true,
    PointLight = true, SpotLight = true, SurfaceLight = true,
    Highlight = true,
}
local fxCtrl = makeDisabler({ WS, Lighting }, fxClasses)

-- post process ใน Lighting
local postClasses = {
    BloomEffect = true, BlurEffect = true, ColorCorrectionEffect = true,
    SunRaysEffect = true, DepthOfFieldEffect = true, Atmosphere = true,
}
local postCtrl = makeDisabler({ Lighting }, postClasses)

--==================================================================
--  เงา / แสงแวดล้อม
--==================================================================
local shadowCtrl = { enabled = false, saved = nil }
local function shadowOn(v)
    if shadowCtrl.enabled == v then return end
    shadowCtrl.enabled = v
    if v then
        shadowCtrl.saved = {
            GlobalShadows = Lighting.GlobalShadows,
            EnvironmentDiffuseScale = Lighting.EnvironmentDiffuseScale,
            EnvironmentSpecularScale = Lighting.EnvironmentSpecularScale,
            FogEnd = Lighting.FogEnd,
        }
        pcall(function()
            Lighting.GlobalShadows = false
            Lighting.EnvironmentDiffuseScale = 0
            Lighting.EnvironmentSpecularScale = 0
            Lighting.FogEnd = 1e5
        end)
    else
        local s = shadowCtrl.saved
        if s then
            pcall(function()
                Lighting.GlobalShadows = s.GlobalShadows
                Lighting.EnvironmentDiffuseScale = s.EnvironmentDiffuseScale
                Lighting.EnvironmentSpecularScale = s.EnvironmentSpecularScale
                Lighting.FogEnd = s.FogEnd
            end)
        end
        shadowCtrl.saved = nil
    end
end

--==================================================================
--  ปิดเสียง
--==================================================================
local soundCtrl = { enabled = false, saved = nil }
local function soundOn(v)
    if soundCtrl.enabled == v then return end
    soundCtrl.enabled = v
    if v then
        soundCtrl.saved = SoundService.Volume
        pcall(function() SoundService.Volume = 0 end)
    else
        local s = soundCtrl.saved
        if s then pcall(function() SoundService.Volume = s end) end
        soundCtrl.saved = nil
    end
end

--==================================================================
--  ลดคุณภาพกราฟิก
--==================================================================
local qualityCtrl = { enabled = false, saved = nil }
local function qualityOn(v)
    if qualityCtrl.enabled == v then return end
    qualityCtrl.enabled = v
    local gs = gameSettings()
    if v then
        if gs then
            local ok, cur = pcall(function() return gs.SavedQualityLevel end)
            if ok then qualityCtrl.saved = cur end
            pcall(function() gs.SavedQualityLevel = Enum.SavedQualitySetting.QualityLevel1 end)
        end
        -- เผื่อ executor มี settings()
        pcall(function() settings().Rendering.QualityLevel = 1 end)
    else
        if gs then
            local s = qualityCtrl.saved
            pcall(function()
                gs.SavedQualityLevel = s or Enum.SavedQualitySetting.Automatic
            end)
        end
        pcall(function() settings().Rendering.QualityLevel = 21 end)
        qualityCtrl.saved = nil
    end
end

--==================================================================
--  ปิดเรนเดอร์โลก (ย้ายกล้องออกนอกฉาก => ทุกอย่างถูก cull)
--==================================================================
local renderCtrl = { enabled = false, saved = nil, conn = nil }
local FAR = CFrame.new(0, 1e6, 0)

local function renderOn(v)
    if renderCtrl.enabled == v then return end
    renderCtrl.enabled = v
    local cam = WS.CurrentCamera
    if not cam then return end

    if v then
        if not renderCtrl.saved then
            renderCtrl.saved = {
                CameraType = cam.CameraType,
                CameraSubject = cam.CameraSubject,
                CFrame = cam.CFrame,
            }
        end
        pcall(function()
            cam.CameraType = Enum.CameraType.Scriptable
            cam.CameraSubject = nil
            cam.CFrame = FAR
        end)
        if not renderCtrl.conn then
            renderCtrl.conn = RunService.RenderStepped:Connect(function()
                if not renderCtrl.enabled then return end
                local c = WS.CurrentCamera
                if c and (c.CFrame.Position - Vector3.new(0, 1e6, 0)).Magnitude > 8 then
                    pcall(function() c.CFrame = FAR end)
                end
            end)
        end
    else
        if renderCtrl.conn then
            pcall(function() renderCtrl.conn:Disconnect() end)
            renderCtrl.conn = nil
        end
        local s = renderCtrl.saved
        if s then
            pcall(function()
                cam.CameraType = s.CameraType
                cam.CameraSubject = s.CameraSubject
                cam.CFrame = s.CFrame
            end)
        end
        renderCtrl.saved = nil
    end
end

--==================================================================
--  ซ่อน GUI ของเกม  (ยกเว้นของ AFK Lite)
--==================================================================
local uiGui = nil
local guiCtrl = { enabled = false, saved = {}, conns = {} }

local function isOwn(g)
    if not g then return false end
    if g == blackGui or g == uiGui then return true end
    if blackGui and g:IsDescendantOf(blackGui) then return true end
    if uiGui and g:IsDescendantOf(uiGui) then return true end
    return false
end

local function hideOne(g)
    if isOwn(g) then return end
    if guiCtrl.saved[g] == nil then
        local ok, v = pcall(function() return g.Enabled end)
        if not ok then return end
        guiCtrl.saved[g] = v
    end
    pcall(function() g.Enabled = false end)
end

local function guiRoots()
    local seen, list = {}, {}
    local candidates = {
        LP:FindFirstChild("PlayerGui"),
        game:GetService("CoreGui"),
        hud(),
    }
    for _, r in ipairs(candidates) do
        if r and not seen[r] then
            seen[r] = true
            table.insert(list, r)
        end
    end
    return list
end

local function guiScan()
    for _, root in ipairs(guiRoots()) do
        for _, c in ipairs(root:GetChildren()) do
            if c:IsA("ScreenGui") or c:IsA("LayerCollector") then
                hideOne(c)
            end
        end
    end
end

local function guiOn(v)
    if guiCtrl.enabled == v then return end
    guiCtrl.enabled = v

    if v then
        guiScan()
        for _, root in ipairs(guiRoots()) do
            table.insert(guiCtrl.conns, root.DescendantAdded:Connect(function(d)
                if guiCtrl.enabled and (d:IsA("ScreenGui") or d:IsA("LayerCollector")) then
                    hideOne(d)
                end
            end))
        end
    else
        for g, v0 in pairs(guiCtrl.saved) do
            pcall(function() g.Enabled = v0 end)
        end
        table.clear(guiCtrl.saved)
        for _, c in ipairs(guiCtrl.conns) do
            pcall(function() c:Disconnect() end)
        end
        table.clear(guiCtrl.conns)
    end
end

--==================================================================
--  จำกัด FPS
--==================================================================
local fpsCtrl = { enabled = false, saved = nil }
local function fpsOn(v)
    if fpsCtrl.enabled == v then return end
    fpsCtrl.enabled = v
    if v then
        local ok, cur = pcall(function() return getfpscap() end)
        fpsCtrl.saved = (ok and cur) or 0
        pcall(function() setfpscap(30) end)
    else
        pcall(function() setfpscap(fpsCtrl.saved or 0) end)
        fpsCtrl.saved = nil
    end
end

--==================================================================
--  จอดำ
--==================================================================
local blackCtrl = { enabled = false }
local function blackOn(v)
    if blackCtrl.enabled == v then return end
    blackCtrl.enabled = v
    blackGui.Enabled = v
    if v then
        hint.Visible = true
        task.delay(6, function()
            pcall(function() hint.Visible = false end)
        end)
    else
        hint.Visible = false
    end
end

--==================================================================
--  UI (WindUI)
--==================================================================
local okLoad, WindUI = pcall(function()
    return loadstring(game:HttpGet("https://github.com/Footagesus/WindUI/releases/latest/download/main.lua"))()
end)
if not okLoad or not WindUI then
    warn("[AFK Lite] โหลด WindUI ไม่สำเร็จ: " .. tostring(WindUI))
    return
end

local parentGui = hud()
local before = {}
for _, c in ipairs(parentGui:GetChildren()) do
    before[c] = true
end

local okWin, Window = pcall(function()
    return WindUI:CreateWindow({
        Title = "AFK Lite",
        Author = "ลดแลค • จอดำ • ปิดเอฟเฟค",
        Icon = "moon",
        Folder = "AFKLite",
        Theme = "Dark",
        Size = UDim2.fromOffset(540, 430),
        Transparent = false,
        Resizable = true,
        ToggleKey = Enum.KeyCode.RightShift,
        OpenButton = {
            Title = "AFK Lite",
            Icon = "moon",
            OnlyMobile = false,
            Enabled = true,
            Draggable = true,
            Color = ColorSequence.new(Color3.fromHex("4F8CFF"), Color3.fromHex("8B5CF6")),
        },
        User = { Enabled = false },
    })
end)

if not okWin or not Window then
    warn("[AFK Lite] สร้างหน้าต่าง WindUI ไม่สำเร็จ: " .. tostring(Window))
    return
end

-- หา ScreenGui ที่ WindUI เพิ่งสร้าง แล้วดันลำดับให้อยู่เหนือจอดำ
do
    local function pick(root)
        for _, c in ipairs(root:GetChildren()) do
            if not before[c] then
                if c:IsA("ScreenGui") then return c end
                if c:IsA("Folder") then
                    for _, g in ipairs(c:GetChildren()) do
                        if g:IsA("ScreenGui") then return g end
                    end
                end
            end
        end
    end
    uiGui = pick(parentGui)
    if uiGui then
        pcall(function()
            uiGui.Name = "AFKLite_UI"
            uiGui.DisplayOrder = 100000
        end)
    end
end

local reg = {}

local function makeToggle(tab, key, cfg, applyFn)
    local t = tab:Toggle({
        Title = cfg.Title,
        Desc = cfg.Desc,
        Icon = cfg.Icon,
        Value = false,
        Callback = function(v)
            local ok, err = pcall(applyFn, v)
            if not ok then
                warn("[AFK Lite] " .. key .. ": " .. tostring(err))
            end
        end,
    })
    reg[key] = { apply = applyFn, toggle = t }
    return t
end

--==================================================================
--  Tab: จอ & เรนเดอร์
--==================================================================
local tabScreen = Window:Tab({ Title = "จอ & เรนเดอร์", Icon = "monitor" })

makeToggle(tabScreen, "black", {
    Title = "จอดำ (Black Screen)",
    Desc = "ปิดภาพทั้งจอ ยังเล่น/ฟาร์มอยู่เบื้องหลัง",
    Icon = "moon",
}, blackOn)

makeToggle(tabScreen, "render", {
    Title = "ปิดเรนเดอร์โลก",
    Desc = "ย้ายกล้องออกนอกฉาก เกมไม่ต้องวาดแมพ/ของทั้งเกม (เบาสุด)",
    Icon = "video-off",
}, renderOn)

makeToggle(tabScreen, "gui", {
    Title = "ซ่อน GUI ของเกม",
    Desc = "ซ่อน HUD/ป้าย/ป๊อปอัปทั้งหมด เหลือแต่เมนูนี้",
    Icon = "layout-dashboard",
}, guiOn)

makeToggle(tabScreen, "quality", {
    Title = "ลดคุณภาพกราฟิก",
    Desc = "ตั้ง Graphics Quality ระดับต่ำสุด ลดเท็กซ์เชอร์/เงา/โพสต์เอฟเฟค",
    Icon = "gauge",
}, qualityOn)

--==================================================================
--  Tab: เอฟเฟค
--==================================================================
local tabFx = Window:Tab({ Title = "เอฟเฟค", Icon = "sparkles" })

makeToggle(tabFx, "fx", {
    Title = "ปิดเอฟเฟคทั้งหมด",
    Desc = "ปิด Particle / Fire / Smoke / Trail / Beam / Light / Highlight (ของใหม่ก็ปิดให้)",
    Icon = "flame",
}, fxCtrl.on)

makeToggle(tabFx, "post", {
    Title = "ปิดโพสต์เอฟเฟค",
    Desc = "Bloom / Blur / ColorCorrection / SunRays / DOF / Atmosphere",
    Icon = "wand-sparkles",
}, postCtrl.on)

makeToggle(tabFx, "shadow", {
    Title = "ปิดเงา & แสงแวดล้อม",
    Desc = "GlobalShadows = false, Environment scale = 0",
    Icon = "sun",
}, shadowOn)

--==================================================================
--  Tab: ระบบ
--==================================================================
local tabSys = Window:Tab({ Title = "ระบบ", Icon = "cpu" })

makeToggle(tabSys, "sound", {
    Title = "ปิดเสียง",
    Desc = "SoundService.Volume = 0 (ทั้งเกม)",
    Icon = "volume-x",
}, soundOn)

makeToggle(tabSys, "fps", {
    Title = "จำกัด FPS 30",
    Desc = "ลดภาระ CPU/GPU (คืนค่าเดิมเมื่อปิด)",
    Icon = "activity",
}, fpsOn)

local function setAll(state)
    for _, key in pairs(reg) do
        local ok = pcall(function() key.toggle:Set(state) end)
        if not ok then
            pcall(key.apply, state)
        end
        pcall(key.apply, state)
    end
    pcall(function()
        WindUI:Notify({
            Title = "AFK Lite",
            Content = state and "เปิดทุกอย่างแล้ว" or "ปิดทุกอย่าง คืนค่าเดิมแล้ว",
            Duration = 2.5,
            Icon = state and "power" or "rotate-ccw",
        })
    end)
end

tabSys:Button({
    Title = "เปิดทั้งหมด",
    Desc = "เปิดทุกสวิตช์พร้อมกัน",
    Icon = "power",
    Callback = function() setAll(true) end,
})

tabSys:Button({
    Title = "ปิดทั้งหมด (คืนค่า)",
    Desc = "ปิดทุกอย่างและคืนค่าที่บันทึกไว้",
    Icon = "rotate-ccw",
    Callback = function() setAll(false) end,
})

pcall(function()
    tabSys:Paragraph({
        Title = "ปุ่มลัด",
        Desc = "RightShift = เปิด/ปิดเมนู   •   F9 = ปิดทุกอย่างฉุกเฉิน\nโหมดจอดำ: ข้อความบนจอจะหายไปเองใน 6 วินาที",
        Image = "keyboard",
    })
end)

--==================================================================
--  ปุ่มลัดฉุกเฉิน F9
--==================================================================
local keyConn = UserInputService.InputBegan:Connect(function(input, processed)
    if processed then return end
    if input.KeyCode == Enum.KeyCode.F9 then
        setAll(false)
    end
end)

--==================================================================
--  Cleanup (live-reload จะเรียกให้อัตโนมัติ)
--==================================================================
local function cleanup()
    for _, e in pairs(reg) do
        pcall(e.apply, false)
    end
    pcall(function() if keyConn then keyConn:Disconnect() end end)

    pcall(function() Window:Destroy() end)
    if uiGui and uiGui.Parent then
        pcall(function() uiGui:Destroy() end)
    end
    if blackGui and blackGui.Parent then
        pcall(function() blackGui:Destroy() end)
    end
    genv.__AFKLite = nil
end

R.onCleanup(cleanup)
genv.__AFKLite = { black = blackGui, gui = uiGui }

pcall(function()
    WindUI:Notify({
        Title = "AFK Lite พร้อมใช้งาน",
        Content = "RightShift = เปิด/ปิดเมนู • F9 = ปิดทุกอย่าง",
        Duration = 4,
        Icon = "moon",
    })
end)

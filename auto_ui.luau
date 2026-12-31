--[[
    Chicken Rice Shop - Control Panel (Maclib UI only)
    ====================================================
    เมนูควบคุม auto_engine (รันผ่าน execute ให้ GUI ขึ้นจริง)
    - เปิด/ปิด Auto Cook / Auto Collect / Auto Serve / Walk / Anti-AFK
    - ปรับค่า (sliders)
    - แสดงสถานะ/สถิติสด
]]

local Players = game:GetService("Players")
local LP = Players.LocalPlayer

-- ===== settings (ใช้ร่วมกับ auto_engine) =====
local S = _G.ACS
if type(S) ~= "table" then
    S = {}
    _G.ACS = S
end
local DEFAULTS = {
    CookEnabled = true,
    CollectEnabled = true,
    ServeEnabled = false,
    Walk = true,
    AntiAfk = true,
    WalkStop = 4.5,
    CollectStop = 7,
    StationWait = 0.8,
    AdvanceTimeout = 2.5,
    ServeScore = 3,
    AntiAfkInterval = 12,
    CollectEvery = 20,
    LoopWait = 0.25,
    MoveMode = "hybrid",
    WalkSpeed = 16,
    HideMinigame = true,
}
for k, v in pairs(DEFAULTS) do
    if S[k] == nil then
        S[k] = v
    end
end

local STATS = _G.ACS_STATS
if type(STATS) ~= "table" then
    STATS = {}
    _G.ACS_STATS = STATS
end

-- ปิดหน้าต่างเก่า (กันซ้อน)
pcall(function()
    if _G.AC_UI and _G.AC_UI.Unload then
        _G.AC_UI:Unload()
    end
    if _G.__ProbeWindow and _G.__ProbeWindow.Unload then
        _G.__ProbeWindow:Unload()
    end
end)

local MacLib = loadstring(game:HttpGet("https://github.com/biggaboy212/Maclib/releases/latest/download/maclib.txt"))()

local Window = MacLib:Window({
    Title = "Chicken Rice Shop",
    Subtitle = "Auto Control Panel",
    Size = UDim2.fromOffset(868, 650),
    DragStyle = 1,
    DisabledWindowControls = {},
    ShowUserInfo = true,
    Keybind = Enum.KeyCode.RightControl,
    AcrylicBlur = true,
})
_G.AC_UI = Window
MacLib:SetFolder("ChickenRiceShop")

local tabGroup = Window:TabGroup()
local tabMain = tabGroup:Tab({ Name = "Automation", Image = "rbxassetid://18821914323" })
local tabSettings = tabGroup:Tab({ Name = "Settings", Image = "rbxassetid://10734950309" })

local secAuto = tabMain:Section({ Side = "Left" })
local secStatus = tabMain:Section({ Side = "Right" })
local secTune = tabSettings:Section({ Side = "Left" })
local secInfo = tabSettings:Section({ Side = "Right" })

-- ===== Automation =====
secAuto:Header({ Text = "เปิด/ปิด ระบบ" })

local tCook = secAuto:Toggle({
    Name = "Auto Cook (ทำอาหาร)",
    Default = S.CookEnabled,
    Callback = function(v)
        S.CookEnabled = v
    end,
}, "CookEnabled")

local tCollect = secAuto:Toggle({
    Name = "Auto Collect Money (เดินเก็บเงิน)",
    Default = S.CollectEnabled,
    Callback = function(v)
        S.CollectEnabled = v
    end,
}, "CollectEnabled")

local tServe = secAuto:Toggle({
    Name = "Auto Serve/Pickup (ผู้เล่นเสิร์ฟเอง)",
    Default = S.ServeEnabled,
    Callback = function(v)
        S.ServeEnabled = v
    end,
}, "ServeEnabled")

local tWalk = secAuto:Toggle({
    Name = "เดินเหมือนคนจริง (Walk)",
    Default = S.Walk,
    Callback = function(v)
        S.Walk = v
    end,
}, "WalkEnabled")

local tAfk = secAuto:Toggle({
    Name = "Anti-AFK",
    Default = S.AntiAfk,
    Callback = function(v)
        S.AntiAfk = v
    end,
}, "AntiAfkEnabled")

local tHide = secAuto:Toggle({
    Name = "ซ่อนมินิเกม / แถบงาน",
    Default = S.HideMinigame,
    Callback = function(v)
        S.HideMinigame = v
    end,
}, "HideMinigameEnabled")

-- เก็บ reference ไว้ให้ตรวจสอบ/ซิงก์จากภายนอกได้
_G.AC_UI_REFS = {
    Window = Window,
    TabMain = tabMain,
    TabSettings = tabSettings,
    Cook = tCook,
    Collect = tCollect,
    Serve = tServe,
    Walk = tWalk,
    Afk = tAfk,
    Hide = tHide,
}

secAuto:Divider()
secAuto:Header({ Text = "ลัด" })

secAuto:Button({
    Name = "เปิดทั้งหมด (แนะนำ)",
    Callback = function()
        S.CookEnabled = true
        S.CollectEnabled = true
        S.ServeEnabled = false
        S.Walk = true
        S.AntiAfk = true
        S.HideMinigame = true
        tCook:UpdateState(true)
        tCollect:UpdateState(true)
        tServe:UpdateState(false)
        tWalk:UpdateState(true)
        tAfk:UpdateState(true)
        tHide:UpdateState(true)
        Window:Notify({ Title = "Auto Shop", Description = "เปิดระบบทั้งหมดแล้ว", Lifetime = 3 })
    end,
})

secAuto:Button({
    Name = "ปิดทั้งหมด",
    Callback = function()
        S.CookEnabled = false
        S.CollectEnabled = false
        S.ServeEnabled = false
        tCook:UpdateState(false)
        tCollect:UpdateState(false)
        tServe:UpdateState(false)
        Window:Notify({ Title = "Auto Shop", Description = "ปิดระบบทั้งหมดแล้ว", Lifetime = 3 })
    end,
})

-- ===== Status =====
secStatus:Header({ Text = "สถานะสด" })
local pStatus = secStatus:Paragraph({ Header = "กำลังทำ", Body = "-" })
local pStats = secStatus:Paragraph({ Header = "สถิติ", Body = "-" })
local pMoney = secStatus:Paragraph({ Header = "เงิน", Body = "-" })

-- ===== Settings =====
secTune:Header({ Text = "ปรับแต่งค่า" })

secTune:Slider({
    Name = "ระยะหยุดหน้า station (studs)",
    Default = S.WalkStop,
    Minimum = 2,
    Maximum = 7,
    DisplayMethod = "Value",
    Precision = 1,
    Callback = function(v)
        S.WalkStop = v
    end,
}, "WalkStop")

secTune:Slider({
    Name = "ระยะหยุดตอนเก็บจาน (studs)",
    Default = S.CollectStop,
    Minimum = 3,
    Maximum = 10,
    DisplayMethod = "Value",
    Precision = 1,
    Callback = function(v)
        S.CollectStop = v
    end,
}, "CollectStop")

secTune:Slider({
    Name = "รอหลังกด station (วิ)",
    Default = S.StationWait,
    Minimum = 0.5,
    Maximum = 2.0,
    DisplayMethod = "Value",
    Precision = 1,
    Callback = function(v)
        S.StationWait = v
    end,
}, "StationWait")

secTune:Slider({
    Name = "รอ CookStep เปลี่ยน (วิ)",
    Default = S.AdvanceTimeout,
    Minimum = 1.0,
    Maximum = 5.0,
    DisplayMethod = "Value",
    Precision = 1,
    Callback = function(v)
        S.AdvanceTimeout = v
    end,
}, "AdvanceTimeout")

secTune:Slider({
    Name = "คะแนน mini-game",
    Default = S.ServeScore,
    Minimum = 1,
    Maximum = 10,
    DisplayMethod = "Value",
    Precision = 0,
    Callback = function(v)
        S.ServeScore = v
    end,
}, "ServeScore")

secTune:Slider({
    Name = "Anti-AFK ทุก (วิ)",
    Default = S.AntiAfkInterval,
    Minimum = 5,
    Maximum = 60,
    DisplayMethod = "Value",
    Precision = 0,
    Callback = function(v)
        S.AntiAfkInterval = v
    end,
}, "AntiAfkInterval")

secTune:Slider({
    Name = "เก็บเงินทุก (วิ)",
    Default = S.CollectEvery,
    Minimum = 3,
    Maximum = 60,
    DisplayMethod = "Value",
    Precision = 0,
    Callback = function(v)
        S.CollectEvery = v
    end,
}, "CollectEvery")

local dMoveMode = secTune:Dropdown({
    Name = "โหมด",
    Default = true,
    Options = { "ไฮบริด", "เดิน", "วาร์ป" },
    Callback = function(v)
        if v == "วาร์ป" then
            S.MoveMode = "warp"
        elseif v == "เดิน" then
            S.MoveMode = "walk"
        else
            S.MoveMode = "hybrid"
        end
    end,
}, "MoveMode")

dMoveMode:UpdateSelection({
    S.MoveMode == "warp" and "วาร์ป" or (S.MoveMode == "walk" and "เดิน" or "ไฮบริด"),
})

-- Maclib ตั้ง label ไม่ติดตอนสร้างครั้งแรก จึงซิงก์ซ้ำอีกรอบ
local function modeLabel(): string
    return S.MoveMode == "warp" and "วาร์ป" or (S.MoveMode == "walk" and "เดิน" or "ไฮบริด")
end

task.spawn(function()
    task.wait(0.4)
    pcall(function()
        dMoveMode:UpdateSelection({ modeLabel() })
        dMoveMode:UpdateName("โหมด • " .. modeLabel())
    end)
end)

local sWalkSpeed = secTune:Slider({
    Name = "ความเร็วเดิน (WalkSpeed)",
    Default = S.WalkSpeed,
    Minimum = 8,
    Maximum = 32,
    DisplayMethod = "Value",
    Precision = 0,
    Callback = function(v)
        S.WalkSpeed = v
    end,
}, "WalkSpeed")

_G.AC_UI_REFS.MoveMode = dMoveMode
_G.AC_UI_REFS.WalkSpeed = sWalkSpeed

secInfo:Header({ Text = "ข้อมูล" })
secInfo:Paragraph({
    Header = "วิธีใช้",
    Body = "เปิด Toggle ที่ต้องการ ระบบจะทำงานทันที\n\n"
        .. "- Auto Cook: ไป station แล้วเล่น mini-game อัตโนมัติ\n"
        .. "- Auto Collect: ไปเก็บเงินจากจานสกปรก\n"
        .. "- Auto Serve/Pickup: ผู้เล่นหยิบ/เสิร์ฟเอง (ปกติให้ worker ทำ)\n\n"
        .. "โหมดเคลื่อนที่ (แท็บ Settings):\n"
        .. "- ไฮบริด = เดินหลบของ ถ้าติดจะวาร์ปให้ (แนะนำ)\n"
        .. "- เดิน = เดินอย่างเดียว ไม่วาร์ป\n"
        .. "- วาร์ป = วาร์ปทุกจุด เร็วที่สุด\n\n"
        .. "กด RightCtrl เพื่อเปิด/ปิดหน้าต่าง",
})
secInfo:Paragraph({
    Header = "หมายเหตุ",
    Body = "เกมมี worker (Cook/Waiter/Washer/Collector) ช่วยอยู่แล้ว\n"
        .. "แนะนำ: เปิด Auto Cook + Auto Collect, ปิด Serve/Pickup",
})

-- ===== live status =====
task.spawn(function()
    while true do
        task.wait(0.5)
        local money = LP:GetAttribute("LB_Money") or 0
        local step = LP:GetAttribute("CookStep") or 0
        local steps = LP:GetAttribute("CookSteps") or ""
        local ids = {}
        for id in string.gmatch(tostring(steps), "[^,]+") do
            table.insert(ids, id)
        end
        local curId = ids[step] or "-"
        local tray = LP:GetAttribute("TrayCount") or 0
        local pass = LP:GetAttribute("PassCount") or 0
        local dirty = LP:GetAttribute("PlatesDirty") or 0
        local clean = LP:GetAttribute("PlatesClean") or 0
        pcall(function()
            pStatus:UpdateBody(string.format(
                "%s\nstep: %d/%d (%s)\nsteps: %s\ntray=%d pass=%d | plates clean=%d dirty=%d\nmode: %s",
                tostring(STATS.status or "-"), step, #ids, tostring(curId), tostring(steps), tray, pass, clean, dirty,
                (S.MoveMode == "warp" and "วาร์ป" or (S.MoveMode == "walk" and "เดิน" or "เดิน + วาร์ปสำรอง"))
            ))
            pStats:UpdateBody(string.format(
                "cooked=%d  served=%d  taken=%d\ncollected=%d plates (+%d)\nfail: %s",
                STATS.cooked or 0, STATS.served or 0, STATS.taken or 0,
                STATS.collected or 0, STATS.collectedMoney or 0, tostring(STATS.fail or "-")
            ))
            pMoney:UpdateBody(string.format("LB_Money: %s", tostring(money)))
        end)
    end
end)

Window.onUnloaded(function()
    print("[AutoUI] window unloaded")
end)

tabMain:Select()

-- ไม่ใช้ InsertConfigSection ของ Maclib (กันค่าเก่าโหลดมาทับ)

-- ปิดการเซฟ/โหลด config ของ Maclib (กันค่าเก่ามาทับ _G.ACS)
for _, el in ipairs({ tCook, tCollect, tServe, tWalk, tAfk, tHide }) do
    pcall(function()
        el.IgnoreConfig = true
    end)
end

-- บังคับให้สถานะ toggle บนหน้าจอตรงกับค่าจริงใน _G.ACS
local function syncToggles()
    pcall(function()
        tCook:UpdateState(S.CookEnabled == true)
        tCollect:UpdateState(S.CollectEnabled == true)
        tServe:UpdateState(S.ServeEnabled == true)
        tWalk:UpdateState(S.Walk == true)
        tAfk:UpdateState(S.AntiAfk == true)
        tHide:UpdateState(S.HideMinigame == true)
    end)
end

task.spawn(function()
    task.wait(0.5)
    syncToggles()
    task.wait(1.5)
    syncToggles()
end)

return "ui_ready"

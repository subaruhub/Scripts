--[[
    Chicken Rice Shop - Auto Control Panel (Maclib UI)
    ===================================================
    สคริปต์เดียวรวมทุกอย่าง:
      - Auto Cook (เดินไป station จริง + ยิง remote mini-game)
      - Auto Collect Money (เดินไปเก็บจานสกปรก)
      - Auto Serve/Pickup (ตัวเลือกเสริม: ผู้เล่นเสิร์ฟเอง)
      - Anti-AFK
      - เปิด/ปิด/ปรับค่าได้สดๆ จากเมนู

    เปิด/ปิดแต่ละระบบแยกกันได้อิสระ (Toggle)
    ใช้ผ่าน Real live-reload (label: auto_shop_ui)
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local PathfindingService = game:GetService("PathfindingService")
local VirtualUser = game:GetService("VirtualUser")

local LP = Players.LocalPlayer
local MY_PLOT = "Plot_" .. tostring(LP.UserId)

local Remotes = ReplicatedStorage:WaitForChild("Remotes")
local Cooking = Remotes:WaitForChild("Cooking")
local Customers = Remotes:WaitForChild("Customers")
local Coop = Remotes:WaitForChild("Coop")
local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config"))

local STATE: any = _G.STATE

_G.AutoShopGen = (_G.AutoShopGen or 0) + 1
local MY_GEN: number = _G.AutoShopGen

local function alive(): boolean
    if STATE and STATE.alive then
        return STATE.alive()
    end
    return _G.AutoShopGen == MY_GEN
end

-- ===== settings (UI ปรับได้สดๆ) =====
local S = _G.ACS
if type(S) ~= "table" then
    S = {}
    _G.ACS = S
end
local DEFAULTS = {
    CookEnabled = true,
    CollectEnabled = true,
    ServeEnabled = false,    -- true = ผู้เล่นหยิบ/เสิร์ฟเอง (ปิดไว้ให้ worker ทำ)
    Walk = true,
    AntiAfk = true,
    WalkStop = 9,
    StationWait = 0.8,
    AdvanceTimeout = 2.5,
    ServeScore = 3,
    AntiAfkInterval = 12,
    CollectEvery = 10,       -- เก็บเงินทุกกี่วินาที (ถ้ามีจาน)
    LoopWait = 0.25,
}
for k, v in pairs(DEFAULTS) do
    if S[k] == nil then
        S[k] = v
    end
end

local USE_DIST = (Config.Cooking and Config.Cooking.UseDistance) or 12

-- ===== สถิติ =====
local cooked = 0
local served = 0
local taken = 0
local collected = 0
local collectedMoney = 0
local pickupFail = 0
local serveBlacklist = {}
local lastActivity = os.clock()
local lastCollect = 0

_G.ACS_STATS = _G.ACS_STATS or {}
local STATS = _G.ACS_STATS

local function status(s: string)
    STATS.status = s
    if LP then
        pcall(function()
            LP:SetAttribute("AC_STATUS", s)
        end)
    end
end

local function fail(s: string)
    STATS.fail = s
    if LP then
        pcall(function()
            LP:SetAttribute("AC_FAIL", s)
        end)
    end
end

local function getHRP()
    local char = LP.Character
    return char and char:FindFirstChild("HumanoidRootPart")
end

local function getHum()
    local char = LP.Character
    return char and char:FindFirstChildOfClass("Humanoid")
end

local function getPlot()
    local plots = workspace:FindFirstChild("Plots")
    return plots and plots:FindFirstChild(MY_PLOT)
end

local function getPart(name: string)
    local plot = getPlot()
    if not plot then
        return nil
    end
    return plot:FindFirstChild(name, true)
end

local function partPos(part)
    if not part then
        return nil
    end
    if part:IsA("BasePart") then
        return part.Position
    end
    if part.PrimaryPart then
        return part.PrimaryPart.Position
    end
    local ok, piv = pcall(function()
        return part:GetPivot()
    end)
    if ok and piv then
        return piv.Position
    end
    local bp = part:FindFirstChildWhichIsA("BasePart", true)
    return bp and bp.Position or nil
end

-- ===== เดิน =====
local function walkTo(part, stopDist, timeout): boolean
    local hrp, hum = getHRP(), getHum()
    local pos = partPos(part)
    if not pos or not hrp or not hum then
        return false
    end
    stopDist = stopDist or S.WalkStop or 9
    timeout = timeout or 25
    local function distTo()
        return (hrp.Position - pos).Magnitude
    end
    if distTo() <= stopDist then
        return true
    end
    lastActivity = os.clock()

    if not S.Walk then
        local char = LP.Character
        if char then
            pcall(function()
                char:PivotTo(CFrame.new(pos + Vector3.new(0, 3, 3)))
            end)
            task.wait(0.35)
        end
        return distTo() <= stopDist + 3
    end

    local target = Vector3.new(pos.X, hrp.Position.Y, pos.Z + 3)
    local t0 = os.clock()
    local usedPath = false

    pcall(function()
        local path = PathfindingService:CreatePath({
            AgentRadius = 2,
            AgentHeight = 5,
            AgentCanJump = true,
            WaypointSpacing = 6,
        })
        path:ComputeAsync(hrp.Position, target)
        if path.Status == Enum.PathStatus.Success then
            usedPath = true
            for _, wp in ipairs(path:GetWaypoints()) do
                if not alive() or os.clock() - t0 > timeout then
                    return
                end
                if distTo() <= stopDist then
                    return
                end
                hum:MoveTo(wp.Position)
                if wp.Action == Enum.PathWaypointAction.Jump then
                    hum.Jump = true
                end
                local wt = os.clock()
                while os.clock() - wt < 3 do
                    task.wait(0.1)
                    if not alive() then
                        return
                    end
                    if (hrp.Position - wp.Position).Magnitude < 3.5 then
                        break
                    end
                    if distTo() <= stopDist then
                        return
                    end
                end
            end
        end
    end)

    if not usedPath then
        hum:MoveTo(target)
    end

    while os.clock() - t0 < timeout do
        task.wait(0.12)
        if not alive() then
            return false
        end
        if distTo() <= stopDist then
            hum:MoveTo(hrp.Position)
            return true
        end
    end

    hum:MoveTo(hrp.Position)
    if distTo() > stopDist + 2 then
        local char = LP.Character
        if char then
            pcall(function()
                char:PivotTo(CFrame.new(pos + Vector3.new(0, 3, 3)))
            end)
            task.wait(0.4)
        end
    end
    return distTo() <= stopDist + 3
end

-- ===== steps =====
local function stepIds(): { string }
    local t = {}
    local s = LP:GetAttribute("CookSteps")
    if type(s) == "string" and s ~= "" then
        for id in string.gmatch(s, "[^,]+") do
            table.insert(t, id)
        end
    end
    return t
end

local function getStepConfig(id: string)
    local dishName = LP:GetAttribute("CookDish") or Config.Cooking.Dish
    local dish = Config.Dishes[dishName]
    if not dish then
        return nil
    end
    for _, st in dish.Steps do
        if st.Id == id then
            return st
        end
    end
    return nil
end

local function bestMeat()
    local best, bestVal = nil, -1
    for key, info in Config.Chickens do
        local have = (LP:GetAttribute("Meat_" .. key) or 0) + (LP:GetAttribute("Cut_" .. key) or 0)
        if have > 0 and info.MeatValue > bestVal then
            best, bestVal = key, info.MeatValue
        end
    end
    return best
end

-- ===== หา prompt =====
local function findServeableTable()
    local plot = getPlot()
    local dining = plot and plot:FindFirstChild("Dining", true)
    if not dining then
        return nil, nil
    end
    local tray = LP:GetAttribute("TrayCount") or 0
    local trayMenus = {}
    for m in string.gmatch(LP:GetAttribute("TrayMenus") or "", "[^,]+") do
        trayMenus[m] = true
    end
    local now = os.clock()
    local fallback, fallbackModel
    for _, t in dining:GetChildren() do
        local num = tonumber(string.match(t.Name, "^Table_(%d+)$"))
        if num and not (serveBlacklist[num] and serveBlacklist[num] > now) then
            local sp = t:FindFirstChild("ServePrompt", true)
            if sp and sp.Enabled then
                if tray <= 0 then
                    return num, t
                end
                local matched = false
                for _, c in plot:GetChildren() do
                    if c.Name == "Customer"
                        and c:GetAttribute("Table") == num
                        and c:GetAttribute("Mood") == "waiting"
                        and trayMenus[c:GetAttribute("Menu")] then
                        matched = true
                        break
                    end
                end
                if matched then
                    return num, t
                end
                if not fallback then
                    fallback, fallbackModel = num, t
                end
            end
        end
    end
    return fallback, fallbackModel
end

local function passPickupPrompt()
    local plot = getPlot()
    local pass = plot and plot:FindFirstChild("Pass", true)
    if not pass then
        return nil, nil
    end
    local pp = pass:FindFirstChild("PickupPrompt", true)
    if pp and pp.Enabled then
        return pp, pass
    end
    return nil, pass
end

local function findOrderingCustomer()
    local plot = getPlot()
    if not plot then
        return nil, nil
    end
    for _, c in plot:GetChildren() do
        if c.Name == "Customer" and c:GetAttribute("Mood") == "ordering" then
            local tbl = c:GetAttribute("Table")
            if type(tbl) == "number" then
                return tbl, c
            end
        end
    end
    return nil, nil
end

-- ===== Anti-AFK =====
local idledConn = LP.Idled:Connect(function()
    if not S.AntiAfk then
        return
    end
    pcall(function()
        VirtualUser:CaptureController()
        VirtualUser:ClickButton2(Vector2.new())
    end)
end)

local function antiAfkTick()
    if not S.AntiAfk then
        return
    end
    if os.clock() - lastActivity < (S.AntiAfkInterval or 12) then
        return
    end
    lastActivity = os.clock()
    local hum = getHum()
    if hum then
        pcall(function()
            hum.Jump = true
        end)
    end
end

-- ===== ทำอาหาร =====
local function doCookStep(id: string, st): boolean
    if st.Uses and Config.Cooking.Pots[st.Uses] then
        local potVal = LP:GetAttribute("Pot_" .. st.Uses) or 0
        if potVal <= 0 then
            status("refill " .. st.Uses)
            local potPart = getPart(st.Uses .. "Pot")
            if potPart then
                walkTo(potPart, S.WalkStop or 9, 20)
            end
            pcall(function()
                Cooking:FireServer("refill", st.Uses, S.ServeScore)
            end)
            local t0 = os.clock()
            while os.clock() - t0 < 6.0 and (LP:GetAttribute("Pot_" .. st.Uses) or 0) <= 0 do
                task.wait(0.3)
            end
        end
    end

    local part = getPart(st.Station)
    if not part then
        fail("no station part: " .. tostring(st.Station))
        return false
    end

    if not walkTo(part, S.WalkStop or 9, 25) then
        fail("cannot reach station: " .. tostring(st.Station))
        return false
    end

    local beforeStep = LP:GetAttribute("CookStep")

    if st.UsesMeat then
        local meat = bestMeat()
        if meat then
            pcall(function()
                Coop:FireServer("choose", meat)
            end)
            task.wait(0.1)
        end
    end

    lastActivity = os.clock()
    pcall(function()
        Cooking:FireServer("station", st.Station)
    end)
    task.wait(S.StationWait or 0.8)
    pcall(function()
        Cooking:FireServer("minigame", id, true, S.ServeScore)
    end)

    local retried = false
    local t0 = os.clock()
    while os.clock() - t0 < (S.AdvanceTimeout or 2.5) do
        task.wait(0.08)
        local now = LP:GetAttribute("CookStep")
        if now and now ~= beforeStep then
            cooked = cooked + 1
            STATS.cooked = cooked
            status(("cooked %s (%d)"):format(id, cooked))
            return true
        end
        local ids = stepIds()
        local cur = now or 1
        local sc = ids[cur] and getStepConfig(ids[cur])
        if sc and sc.Id ~= id then
            cooked = cooked + 1
            STATS.cooked = cooked
            return true
        end
        if not retried and (os.clock() - t0) > 0.8
            and (st.Kind == "scoop" or st.Kind == "pour") then
            retried = true
            pcall(function()
                Cooking:FireServer("minigame", id, true, S.ServeScore)
            end)
        end
    end
    fail("step not advanced: " .. tostring(id))
    return false
end

-- ===== เก็บเงิน =====
local function findDirtyPlates()
    local plot = getPlot()
    if not plot then
        return {}
    end
    local list = {}
    for _, obj in plot:GetDescendants() do
        if obj.Name == "DirtyPlate" and obj:IsA("Model") then
            local pay = obj:GetAttribute("Pay")
            if pay and pay ~= 0 then
                table.insert(list, { obj = obj, pay = pay })
            end
        end
    end
    return list
end

local function collectOne(item): boolean
    local obj = item.obj
    if not obj.Parent then
        collected = collected + 1
        collectedMoney = collectedMoney + item.pay
        return true
    end
    local base = obj:FindFirstChild("Base")
    local prompt = (base and base:FindFirstChild("CollectPrompt"))
        or obj:FindFirstChild("CollectPrompt", true)
    local part = (base and base:IsA("BasePart") and base)
        or obj.PrimaryPart
        or obj:FindFirstChildWhichIsA("BasePart")
    if not part then
        return false
    end
    status("walk to plate (pay=" .. tostring(item.pay) .. ")")
    walkTo(part, S.WalkStop or 7, 20)
    lastActivity = os.clock()
    if prompt then
        pcall(fireproximityprompt, prompt)
    end
    task.wait(1.0)
    if not obj.Parent then
        collected = collected + 1
        collectedMoney = collectedMoney + item.pay
        STATS.collected = collected
        STATS.collectedMoney = collectedMoney
        status(("collected +%d (total %d)"):format(item.pay, collectedMoney))
        return true
    end
    return false
end

-- ===== เสิร์ฟ/หยิบ (ถ้าเปิด) =====
local function doServeOrPickup(): boolean
    local tray = LP:GetAttribute("TrayCount") or 0
    local trayMax = LP:GetAttribute("TrayMax") or 4

    local tableNo, model = findServeableTable()
    if tableNo then
        status("serve table " .. tableNo)
        if model then
            walkTo(model, S.WalkStop or 9, 20)
        end
        local beforeTray = tray
        local beforeDrink = LP:GetAttribute("DrinkCount") or 0
        pcall(function()
            Cooking:FireServer("serve", tableNo)
        end)
        task.wait(0.8)
        if (LP:GetAttribute("TrayCount") or 0) == beforeTray
            and (LP:GetAttribute("DrinkCount") or 0) == beforeDrink then
            serveBlacklist[tableNo] = os.clock() + 4
        else
            served = served + 1
            STATS.served = served
            serveBlacklist[tableNo] = nil
        end
        return true
    end

    local passCount = LP:GetAttribute("PassCount") or 0
    local curStep = LP:GetAttribute("CookStep") or 1
    local curId = stepIds()[curStep]
    local curSt = curId and getStepConfig(curId)
    local pp, passPart = passPickupPrompt()
    local pickupByRule = (passCount > 0) and (tray < trayMax)
        and (curStep <= 1 or (curSt ~= nil and curSt.Kind == "serve"))
    if (pp or pickupByRule) and pickupFail < 3 then
        status(("pickup plate (pass=%d)"):format(passCount))
        if passPart then
            walkTo(passPart, S.WalkStop or 9, 20)
        end
        pcall(function()
            Cooking:FireServer("pickup")
        end)
        task.wait(0.8)
        if (LP:GetAttribute("PassCount") or 0) >= passCount then
            pickupFail = pickupFail + 1
        else
            pickupFail = 0
        end
        return true
    end
    if passCount == 0 then
        pickupFail = 0
    end
    return false
end

-- ===== UI (Maclib) =====
local UI_OK, UI_ERR = pcall(function()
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

    MacLib:SetFolder("ChickenRiceShop")

    local tabGroup = Window:TabGroup()
    local tabMain = tabGroup:Tab({ Name = "Automation", Image = "rbxassetid://18821914323" })
    local tabSettings = tabGroup:Tab({ Name = "Settings", Image = "rbxassetid://10734950309" })

    local secAuto = tabMain:Section({ Side = "Left" })
    local secStatus = tabMain:Section({ Side = "Right" })
    local secTune = tabSettings:Section({ Side = "Left" })
    local secInfo = tabSettings:Section({ Side = "Right" })

    -- ===== Automation tab =====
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

    secAuto:Divider()
    secAuto:Header({ Text = "ลัด" })

    secAuto:Button({
        Name = "เปิดทั้งหมด",
        Callback = function()
            S.CookEnabled = true
            S.CollectEnabled = true
            S.ServeEnabled = false
            S.Walk = true
            S.AntiAfk = true
            tCook:UpdateState(true)
            tCollect:UpdateState(true)
            tServe:UpdateState(false)
            tWalk:UpdateState(true)
            tAfk:UpdateState(true)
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

    -- ===== Settings tab =====
    secTune:Header({ Text = "ปรับแต่งค่า" })

    secTune:Slider({
        Name = "ระยะหยุดหน้า station (studs)",
        Default = S.WalkStop,
        Minimum = 3,
        Maximum = 11,
        DisplayMethod = "Value",
        Precision = 0,
        Callback = function(v)
            S.WalkStop = v
        end,
    }, "WalkStop")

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

    secInfo:Header({ Text = "ข้อมูล" })
    secInfo:Paragraph({
        Header = "วิธีใช้",
        Body = "เปิด Toggle ที่ต้องการ ระบบจะทำงานทันที\n\n"
            .. "- Auto Cook: เดินไป station แล้วทำ mini-game อัตโนมัติ\n"
            .. "- Auto Collect: เดินไปเก็บเงินจากจานสกปรก\n"
            .. "- Auto Serve/Pickup: ผู้เล่นหยิบ/เสิร์ฟเอง (ปกติให้ worker ทำ)\n\n"
            .. "กด RightCtrl เพื่อเปิด/ปิดหน้าต่าง",
    })
    secInfo:Paragraph({
        Header = "หมายเหตุ",
        Body = "เกมนี้มี worker (Cook/Waiter/Washer/Collector) ช่วยทำงานอยู่แล้ว\n"
            .. "แนะนำเปิด Auto Cook + Auto Collect และปิด Serve/Pickup",
    })

    tabSettings:InsertConfigSection("Right")

    -- ===== live status updater =====
    task.spawn(function()
        while alive() do
            task.wait(0.5)
            local money = LP:GetAttribute("LB_Money") or 0
            local step = LP:GetAttribute("CookStep") or 0
            local steps = LP:GetAttribute("CookSteps") or ""
            local ids = stepIds()
            local curId = ids[step] or "-"
            local tray = LP:GetAttribute("TrayCount") or 0
            local pass = LP:GetAttribute("PassCount") or 0
            local dirty = LP:GetAttribute("PlatesDirty") or 0
            local clean = LP:GetAttribute("PlatesClean") or 0
            pcall(function()
                pStatus:UpdateBody(string.format(
                    "%s\nstep: %d/%d (%s)\nsteps: %s\ntray=%d pass=%d | plates clean=%d dirty=%d",
                    tostring(STATS.status or "-"), step, #ids, tostring(curId), tostring(steps), tray, pass, clean, dirty
                ))
                pStats:UpdateBody(string.format(
                    "cooked=%d  served=%d  taken=%d\ncollected=%d plates (+%d)\nfail: %s",
                    cooked, served, taken, collected, collectedMoney, tostring(STATS.fail or "-")
                ))
                pMoney:UpdateBody(string.format("LB_Money: %s", tostring(money)))
            end)
        end
    end)

    Window.onUnloaded(function()
        print("[AutoShopUI] window unloaded")
    end)

    tabMain:Select()
    MacLib:LoadAutoLoadConfig()
end)

if not UI_OK then
    warn("[AutoShopUI] Maclib load failed: " .. tostring(UI_ERR))
end

-- ===== engine loop =====
if STATE and STATE.onCleanup then
    STATE.onCleanup(function()
        if idledConn then
            idledConn:Disconnect()
        end
        print(("[AutoShopUI] stopped | cooked=%d collected=%d money=%d"):format(cooked, collected, collectedMoney))
    end)
end

task.spawn(function()
    print("[AutoShopUI] engine started | plot=" .. MY_PLOT)
    while alive() do
        local okRun, err = pcall(function()
            if not (S.CookEnabled or S.CollectEnabled or S.ServeEnabled) then
                status("paused (ทุกอย่างปิด)")
                antiAfkTick()
                task.wait(0.4)
                return
            end

            -- 1) เสิร์ฟ/หยิบ (ถ้าเปิด)
            if S.ServeEnabled and doServeOrPickup() then
                return
            end

            -- 2) เก็บเงิน (ทุก CollectEvery วินาที ถ้ามีจาน)
            if S.CollectEnabled and os.clock() - lastCollect >= (S.CollectEvery or 10) then
                local plates = findDirtyPlates()
                if #plates > 0 then
                    lastCollect = os.clock()
                    collectOne(plates[1])
                    return
                end
            end

            -- 3) ทำอาหาร
            if S.CookEnabled then
                local ids = stepIds()
                local cookStep = LP:GetAttribute("CookStep") or 1
                if #ids == 0 then
                    local tableNo, cust = findOrderingCustomer()
                    if tableNo then
                        status("take order table " .. tableNo)
                        if cust then
                            walkTo(cust, S.WalkStop or 9, 20)
                        end
                        pcall(function()
                            Customers:FireServer("take", tableNo)
                        end)
                        taken = taken + 1
                        STATS.taken = taken
                        task.wait(0.8)
                    else
                        status("idle: no order")
                        antiAfkTick()
                        task.wait(0.5)
                    end
                    return
                end
                local id = ids[cookStep]
                local st = id and getStepConfig(id)
                if not st then
                    status("unknown step " .. tostring(cookStep) .. "/" .. tostring(id))
                    task.wait(0.4)
                    return
                end
                if st.Kind == "serve" then
                    status("serve: waiting dish")
                    task.wait(0.4)
                else
                    doCookStep(id, st)
                end
                return
            end

            antiAfkTick()
            task.wait(0.3)
        end)

        if not okRun then
            fail("loop error: " .. tostring(err))
            task.wait(0.5)
        end

        task.wait(S.LoopWait or 0.25)
    end
end)

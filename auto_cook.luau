--[[
    Auto Cook (Chicken Rice Shop) v3
    -------------------------------------------
    - เดินไป station จริงก่อนทำอาหาร (Humanoid:MoveTo + Pathfinding)
    - เดินไป Pass ก่อนหยิบจาน / เดินไปโต๊ะก่อนเสิร์ฟ
    - Anti-AFK (Idled + ขยับตัวเมื่อว่างนาน)
    - ตั้งค่าผ่าน _G.ACS (ให้ UI เปิด-ปิด/ปรับค่าได้สดๆ)

    กลไกที่ reverse มาได้ (จาก CookingUI):
      - รับออเดอร์   : Remotes.Customers :FireServer("take", tableNo)
      - เข้า station  : Remotes.Cooking   :FireServer("station", stationName)
      - ผล mini-game  : Remotes.Cooking   :FireServer("minigame", stepId, success, score)
      - เลือกเนื้อ    : Remotes.Coop      :FireServer("choose", meatKey)
      - หยิบจาน Pass  : Remotes.Cooking   :FireServer("pickup")
      - เสิร์ฟ        : Remotes.Cooking   :FireServer("serve", tableNo)
      - เติมหม้อ      : Remotes.Cooking   :FireServer("refill", potKey, score)

    IMPORTANT: server ตรวจระยะห่างจาก station (Config.Cooking.UseDistance = 12)
    -> ต้องเดินไปให้ใกล้ก่อนยิง station/minigame ไม่งั้น CookStep ไม่เดินหน้า

    ใช้ผ่าน Real live-reload (label: auto_cook)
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

_G.AutoCookGen = (_G.AutoCookGen or 0) + 1
local MY_GEN: number = _G.AutoCookGen

-- ===== shared settings (UI ปรับได้สดๆ) =====
local S = _G.ACS
if type(S) ~= "table" then
    S = {}
    _G.ACS = S
end
local DEFAULTS = {
    CookEnabled = true,      -- เปิด/ปิด auto cook
    Walk = true,             -- เดินไป station จริง (เหมือนคน)
    CookOnly = true,         -- true = ทำอาหารอย่างเดียว (worker เสิร์ฟ)
    WalkStop = 9,            -- ระยะหยุดหน้า station (ต้อง < UseDistance 12)
    StationWait = 0.8,       -- รอหลัง station ก่อนยิง minigame
    AdvanceTimeout = 2.5,    -- รอสูงสุดให้ CookStep เปลี่ยน
    ServeScore = 3,          -- คะแนน mini-game
    AntiAfk = true,          -- กัน AFK
    AntiAfkInterval = 12,    -- วินาที ถ้าว่างเกินนี้จะขยับตัว
    LoopWait = 0.25,
}
for k, v in pairs(DEFAULTS) do
    if S[k] == nil then
        S[k] = v
    end
end

local USE_DIST = (Config.Cooking and Config.Cooking.UseDistance) or 12
local MOVE_ID = "cook_" .. tostring(MY_GEN)

-- ===== move lock (กัน auto_collect แย่งเดิน) =====
local function acquireMove(timeout): boolean
    timeout = timeout or 6
    local t0 = os.clock()
    while os.clock() - t0 < timeout do
        if _G.AC_MOVE_OWNER == nil or _G.AC_MOVE_OWNER == MOVE_ID then
            _G.AC_MOVE_OWNER = MOVE_ID
            _G.AC_MOVE_TIME = os.clock()
            return true
        end
        if os.clock() - (_G.AC_MOVE_TIME or 0) > 8 then
            _G.AC_MOVE_OWNER = MOVE_ID
            _G.AC_MOVE_TIME = os.clock()
            return true
        end
        task.wait(0.1)
    end
    return false
end

local function releaseMove()
    if _G.AC_MOVE_OWNER == MOVE_ID then
        _G.AC_MOVE_OWNER = nil
    end
end

-- ===== สถิติ =====
local cooked = 0
local served = 0
local taken = 0
local pickupFail = 0
local serveBlacklist = {} -- tableNum -> os.clock() expire
local lastActivity = os.clock()

_G.AC_STATS = _G.AC_STATS or {}
local STATS = _G.AC_STATS

local function alive(): boolean
    if STATE and STATE.alive then
        return STATE.alive()
    end
    return _G.AutoCookGen == MY_GEN
end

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

-- เดินไปใกล้ part (ใช้ pathfinding + fallback MoveTo + PivotTo เป็นทางสุดท้าย)
local function walkToRaw(part, stopDist, timeout): boolean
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

    -- ถ้าไม่ต้องการเดิน (ปิด Walk) ใช้ PivotTo ตรงๆ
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

    -- 1) ลอง pathfinding ก่อน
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

    -- 2) fallback: เดินตรง
    if not usedPath then
        hum:MoveTo(target)
    end

    -- 3) รอจนใกล้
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

    -- 4) ทางสุดท้าย: PivotTo (อาจชนของดันกลับ)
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

-- wrapper: จอง move lock ก่อนเดิน (กัน auto_collect แย่งเดิน)
local function walkTo(part, stopDist, timeout): boolean
    local hrp = getHRP()
    local pos = partPos(part)
    if not pos or not hrp then
        return false
    end
    if (hrp.Position - pos).Magnitude <= (stopDist or S.WalkStop or 9) then
        return true
    end
    if not acquireMove(6) then
        return false
    end
    local ok = walkToRaw(part, stopDist, timeout)
    releaseMove()
    return ok
end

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

-- เลือกเนื้อที่มี stock และ MeatValue สูงสุด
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

-- หา ServePrompt ที่เกมเปิดให้ (พร้อมเสิร์ฟ) -> คืน tableNo, model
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
                    return num, t -- เสิร์ฟเครื่องดื่ม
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

-- เดินไปโต๊ะ (ใช้ตำแหน่งลูกค้า/โต๊ะ)
local function walkToTable(tableNo)
    local plot = getPlot()
    local dining = plot and plot:FindFirstChild("Dining", true)
    local model = dining and dining:FindFirstChild("Table_" .. tostring(tableNo))
    if model then
        return walkTo(model, S.WalkStop or 9, 20)
    end
    return false
end

-- Anti-AFK: กัน Roblox kick 20 นาที + ขยับตัวเมื่อว่างนาน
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
        task.wait(0.15)
        pcall(function()
            hum.Jump = true
        end)
    end
end

-- ทำ 1 cooking step (ไม่ใช่ serve)
local function doCookStep(id: string, st): boolean
    -- เติมหม้อก่อน ถ้า step ใช้ Rice/Soup และของหมด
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

    -- เดินไปให้ใกล้ station (server ตรวจ UseDistance)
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

    -- รอให้ CookStep เปลี่ยน (สำเร็จ) หรือ timeout
    -- step แบบ scoop/pour อาจต้องยิง mini-game หลายครั้ง (RiceScoops=2)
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

-- จัดการขั้น Serve
local function doServeStep()
    local pp, passPart = passPickupPrompt()
    if pp then
        status("pickup plate")
        walkTo(passPart, S.WalkStop or 9, 20)
        pcall(function()
            Cooking:FireServer("pickup")
        end)
        task.wait(0.8)
        return
    end

    local tray = LP:GetAttribute("TrayCount") or 0
    if tray > 0 then
        local tableNo, tableModel = findServeableTable()
        if tableNo then
            status("serve table " .. tableNo)
            if tableModel then
                walkTo(tableModel, S.WalkStop or 9, 20)
            end
            pcall(function()
                Cooking:FireServer("serve", tableNo)
            end)
            task.wait(1.0)
            if (LP:GetAttribute("TrayCount") or 0) < tray then
                served = served + 1
                STATS.served = served
                status(("served %d (total %d)"):format(tableNo, served))
            end
            return
        end
    end
    status("serve: waiting dish")
    task.wait(0.4)
end

if STATE and STATE.onCleanup then
    STATE.onCleanup(function()
        if idledConn then
            idledConn:Disconnect()
        end
        print(("[AutoCook] stopped | cooked=%d served=%d taken=%d"):format(cooked, served, taken))
    end)
end

task.spawn(function()
    print("[AutoCook] started | plot=" .. MY_PLOT)
    while alive() do
        local okRun, err = pcall(function()
            if not S.CookEnabled then
                status("paused (UI)")
                antiAfkTick()
                task.wait(0.4)
                return
            end

            local tray = LP:GetAttribute("TrayCount") or 0
            local trayMax = LP:GetAttribute("TrayMax") or 2

            if not S.CookOnly then
                -- 1) เสิร์ฟ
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
                    return
                end

                -- 2) หยิบจานจาก Pass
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
                    return
                end
                if passCount == 0 then
                    pickupFail = 0
                end
            end

            -- 3) ทำอาหารตาม CookStep
            local ids = stepIds()
            local cookStep = LP:GetAttribute("CookStep") or 1

            if #ids == 0 then
                local tableNo, cust = findOrderingCustomer()
                if tableNo then
                    status("take order table " .. tableNo)
                    if cust then
                        walkTo(cust, S.WalkStop or 9, 20)
                    else
                        walkToTable(tableNo)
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
        end)

        if not okRun then
            fail("loop error: " .. tostring(err))
            task.wait(0.5)
        end

        task.wait(S.LoopWait or 0.25)
    end
end)

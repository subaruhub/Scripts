--[[
    Auto Collect Money v3 (Chicken Rice Shop)
    -------------------------------------------
    - เดินไปเก็บเงินจากจานสกปรก (DirtyPlate ที่มี Pay ~= 0) เหมือนคนจริง
    - Anti-AFK
    - เปิด/ปิด/ปรับค่าผ่าน _G.ACS (ให้ UI ควบคุมได้)

    กลไก:
      1. หา DirtyPlate ที่ Pay ~= 0 ใน plot ของเรา
      2. เดินไปใกล้จาน (CollectPrompt ต้องอยู่ในระยะ MaxActivationDistance)
      3. fireproximityprompt(CollectPrompt) -> server โอนเงินเข้า LB_Money
      4. รอให้จานหาย แล้วไปจานถัดไป

    ใช้ผ่าน Real live-reload (label: auto_collect_money)
]]

local Players = game:GetService("Players")
local PathfindingService = game:GetService("PathfindingService")
local VirtualUser = game:GetService("VirtualUser")

local LP = Players.LocalPlayer
local MY_PLOT = "Plot_" .. tostring(LP.UserId)

local STATE: any = _G.STATE

_G.AutoCollectMoneyGen = (_G.AutoCollectMoneyGen or 0) + 1
local MY_GEN: number = _G.AutoCollectMoneyGen
local MOVE_ID = "collect_" .. tostring(MY_GEN)

-- ===== shared settings (UI ปรับได้สดๆ) =====
local S = _G.ACS
if type(S) ~= "table" then
    S = {}
    _G.ACS = S
end
local DEFAULTS = {
    CollectEnabled = true,
    Walk = true,
    WalkStop = 7,
    CollectScan = 1.0,
    CollectWait = 1.0,
    AntiAfk = true,
    AntiAfkInterval = 12,
}
for k, v in pairs(DEFAULTS) do
    if S[k] == nil then
        S[k] = v
    end
end

_G.ACS_STATS = _G.ACS_STATS or {}
local STATS = _G.ACS_STATS

local totalCollected = 0
local totalMoney = 0
local lastActivity = os.clock()

local function alive(): boolean
    if STATE and STATE.alive then
        return STATE.alive()
    end
    return _G.AutoCollectMoneyGen == MY_GEN
end

local function status(s: string)
    STATS.collectStatus = s
    if LP then
        pcall(function()
            LP:SetAttribute("AC_COLLECT_STATUS", s)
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

-- ===== move lock (กัน auto_cook แย่งเดิน) =====
local function acquireMove(timeout): boolean
    timeout = timeout or 6
    local t0 = os.clock()
    while os.clock() - t0 < timeout do
        if _G.AC_MOVE_OWNER == nil or _G.AC_MOVE_OWNER == MOVE_ID then
            _G.AC_MOVE_OWNER = MOVE_ID
            _G.AC_MOVE_TIME = os.clock()
            return true
        end
        -- ยึด lock ที่ค้างเกิน 8 วิ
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

-- เดินไปใกล้ part
local function walkTo(part, stopDist, timeout): boolean
    local hrp, hum = getHRP(), getHum()
    if not part or not hrp or not hum then
        return false
    end
    stopDist = stopDist or S.WalkStop or 7
    timeout = timeout or 20
    local pos
    if part:IsA("BasePart") then
        pos = part.Position
    else
        pos = part.PrimaryPart and part.PrimaryPart.Position or part:GetPivot().Position
    end
    local function distTo()
        return (hrp.Position - pos).Magnitude
    end
    if distTo() <= stopDist then
        return true
    end

    if not acquireMove(6) then
        return false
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
        releaseMove()
        return distTo() <= stopDist + 3
    end

    local target = Vector3.new(pos.X, hrp.Position.Y, pos.Z + 2.5)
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
            releaseMove()
            return false
        end
        if distTo() <= stopDist then
            hum:MoveTo(hrp.Position)
            releaseMove()
            return true
        end
    end
    hum:MoveTo(hrp.Position)
    releaseMove()
    return distTo() <= stopDist + 3
end

-- Anti-AFK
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

-- หาจานสกปรกที่มีเงินรอ (คืน list)
local function findDirtyPlates()
    local plots = workspace:FindFirstChild("Plots")
    local plot = plots and plots:FindFirstChild(MY_PLOT)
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

-- เก็บทีละจาน
local function collectOne(item): boolean
    local obj = item.obj
    if not obj.Parent then
        totalCollected = totalCollected + 1
        totalMoney = totalMoney + item.pay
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
    task.wait(S.CollectWait or 1.0)
    if not obj.Parent then
        totalCollected = totalCollected + 1
        totalMoney = totalMoney + item.pay
        STATS.collected = totalCollected
        STATS.collectedMoney = totalMoney
        status(("collected +%d (total %d)"):format(item.pay, totalMoney))
        return true
    end
    return false
end

if STATE and STATE.onCleanup then
    STATE.onCleanup(function()
        if idledConn then
            idledConn:Disconnect()
        end
        releaseMove()
        print(("[AutoCollectMoney] stopped | plates=%d money=%d"):format(totalCollected, totalMoney))
    end)
end

task.spawn(function()
    print("[AutoCollectMoney v3] started | plot=" .. MY_PLOT)
    while alive() do
        if not S.CollectEnabled then
            status("paused (UI)")
            antiAfkTick()
            task.wait(0.5)
            continue
        end
        local list = findDirtyPlates()
        if #list == 0 then
            status("idle: no dirty plate")
            antiAfkTick()
            task.wait(S.CollectScan or 1.0)
            continue
        end
        for _, item in list do
            if not alive() or not S.CollectEnabled then
                break
            end
            collectOne(item)
            task.wait(0.2)
        end
        task.wait(S.CollectScan or 1.0)
    end
end)

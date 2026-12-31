--[[
    Chicken Rice Shop - ALL IN ONE
    ==============================
    ไฟล์เดียวจบ: Auto Cook + Auto Collect + Auto Serve + Anti-AFK
    + ระบบเดิน/วาร์ป + ซ่อนมินิเกม + เมนู Maclib

    วิธีใช้: รันไฟล์นี้ไฟล์เดียว
      - ถ้ารันซ้ำผ่าน live-reload ใช้ label: auto_shop
      - เปิด/ปิด/ปรับค่าทั้งหมดได้จากเมนู (RightCtrl เปิด/ปิดหน้าต่าง)
]]
-- ===== PART 1: ENGINE =====
do
--[[
    Chicken Rice Shop - Auto Engine
    ================================
    เอนจินรวม: Auto Cook (เดินไป station) + Auto Collect (เดินไปเก็บเงิน)
    + Auto Serve/Pickup (ถ้าเปิด) + Anti-AFK

    เปิด/ปิด/ปรับค่าผ่าน _G.ACS (เมนู auto_ui เป็นตัวตั้งค่า)
    ใช้ผ่าน Real live-reload (label: auto_engine)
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

_G.AutoEngineGen = (_G.AutoEngineGen or 0) + 1
local MY_GEN: number = _G.AutoEngineGen

local function alive(): boolean
    if STATE and STATE.alive then
        return STATE.alive()
    end
    return _G.AutoEngineGen == MY_GEN
end

-- ===== settings =====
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

-- ===== stats =====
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
STATS.cooked = STATS.cooked or 0
STATS.served = STATS.served or 0
STATS.taken = STATS.taken or 0
STATS.collected = STATS.collected or 0
STATS.collectedMoney = STATS.collectedMoney or 0
STATS.fail = nil
STATS.version = "v4-walkwarp"
cooked = STATS.cooked
served = STATS.served
taken = STATS.taken
collected = STATS.collected
collectedMoney = STATS.collectedMoney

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

-- ===== ระบบเดินอัจฉริยะ + วาร์ป =====

-- ความสูงพื้นจริงของร้าน (cache ไว้)
local _floorY
local function plotFloorY()
    if _floorY then
        return _floorY
    end
    local plot = getPlot()
    if plot then
        local f = plot:FindFirstChild("Shop2_Floor", true)
        if f and f:IsA("BasePart") then
            _floorY = f.Position.Y + f.Size.Y * 0.5
            return _floorY
        end
    end
    return nil
end

-- หาจุดยืนบนพื้นจริงรอบ ๆ จุดหมาย (คืนตำแหน่ง HRP ไม่ใช่ผิวดิน)
local function floorSpotNear(target, hrp)
    local p = (typeof(target) == "Vector3") and target or partPos(target)
    if not p or not hrp then
        return nil
    end
    local params = RaycastParams.new()
    params.FilterType = Enum.RaycastFilterType.Exclude
    params.FilterDescendantsInstances = { LP.Character }
    local floorY = plotFloorY()
    local best, bestScore
    for r = 2.5, 6.5, 0.5 do
        for angle = 0, math.pi * 2 - 0.01, math.pi / 8 do
            local dir = Vector3.new(math.cos(angle), 0, math.sin(angle))
            local fx = p.X + dir.X * r
            local fz = p.Z + dir.Z * r
            local hit = workspace:Raycast(
                Vector3.new(fx, p.Y + 1.5, fz),
                Vector3.new(0, -9, 0),
                params
            )
            if hit and hit.Normal.Y > 0.85 then
                local okY
                if floorY then
                    okY = math.abs(hit.Position.Y - floorY) <= 1.0
                else
                    local dy = hrp.Position.Y - hit.Position.Y
                    okY = dy > 1.0 and dy < 6
                end
                if okY then
                    local cand = Vector3.new(fx, hit.Position.Y + 3, fz)
                    local score = (cand - hrp.Position).Magnitude + r * 0.5
                    if not bestScore or score < bestScore then
                        bestScore = score
                        best = cand
                    end
                end
            end
        end
    end
    return best
end

local function applyWalkSpeed()
    local hum = getHum()
    if not hum then
        return
    end
    local sp = tonumber(S.WalkSpeed)
    if sp and sp >= 8 then
        hum.WalkSpeed = sp
    end
end

-- กันตัวละครไปปีนเคาน์เตอร์/หม้อแล้วค้าง (HumanoidState = Climbing)
local function ensureNotClimbing()
    local hum = getHum()
    if not hum then
        return
    end
    local st = hum:GetState()
    if st == Enum.HumanoidStateType.Climbing or st == Enum.HumanoidStateType.PlatformStanding then
        pcall(function()
            hum:ChangeState(Enum.HumanoidStateType.GettingUp)
        end)
        task.wait(0.15)
    end
end

do
    local hum = getHum()
    if hum then
        pcall(function()
            hum:SetStateEnabled(Enum.HumanoidStateType.Climbing, false)
        end)
    end
end

-- วาร์ปไปจุดที่ปลอดภัย แล้วหันหน้าเข้าจุดหมาย
local function warpTo(pos, lookAt): boolean
    local char = LP.Character
    local hrp = getHRP()
    local hum = getHum()
    if not char or not hrp or not hum then
        return false
    end
    hum:MoveTo(hrp.Position)
    local cf
    if lookAt then
        local flat = Vector3.new(lookAt.X, pos.Y, lookAt.Z)
        local okc, res = pcall(function()
            return CFrame.lookAt(pos, flat)
        end)
        cf = okc and res or CFrame.new(pos)
    else
        cf = CFrame.new(pos)
    end
    pcall(function()
        char:PivotTo(cf)
    end)
    task.wait(0.25)
    pcall(function()
        hum:ChangeState(Enum.HumanoidStateType.GettingUp)
    end)
    return (hrp.Position - pos).Magnitude < 7
end

-- PathfindingService.ComputeAsync เคยค้างได้: ถ้าค้างให้พักการคำนวณ path สักพัก
local _pathBlockedUntil = 0

-- เดินตรงเข้าหาจุดหมาย (ไม่ใช้ pathfinding) — เร็วและไม่ค้าง
local function directWalk(targetPos, stopDist, budget: number): boolean
    local hrp, hum = getHRP(), getHum()
    if not hrp or not hum then
        return false
    end
    local flat = Vector3.new(targetPos.X - hrp.Position.X, 0, targetPos.Z - hrp.Position.Z)
    if flat.Magnitude < 0.2 then
        return false
    end
    local params = RaycastParams.new()
    params.FilterType = Enum.RaycastFilterType.Exclude
    params.FilterDescendantsInstances = { LP.Character }
    local hit = workspace:Raycast(hrp.Position + Vector3.new(0, 0.5, 0), flat, params)
    if hit and (flat.Magnitude - hit.Distance) > 2.5 then
        return false -- มีกำแพง/ของกั้นกลางทาง ให้ใช้ pathfinding แทน
    end
    local deadline = os.clock() + budget
    local lastPos = hrp.Position
    local stuckAt = os.clock()
    while os.clock() < deadline do
        if not alive() then
            return false
        end
        if (hrp.Position - targetPos).Magnitude <= stopDist then
            hum:MoveTo(hrp.Position)
            return true
        end
        hum:MoveTo(targetPos)
        task.wait(0.1)
        if (hrp.Position - lastPos).Magnitude > 0.5 then
            lastPos = hrp.Position
            stuckAt = os.clock()
        elseif os.clock() - stuckAt > 1.2 then
            hum.Jump = true
            task.wait(0.25)
            if os.clock() - stuckAt > 2.2 then
                hum:MoveTo(hrp.Position)
                return false
            end
        end
        if hum:GetState() == Enum.HumanoidStateType.Climbing then
            ensureNotClimbing()
        end
    end
    hum:MoveTo(hrp.Position)
    return (hrp.Position - targetPos).Magnitude <= stopDist + 2.5
end

-- เดินตาม path หนึ่งรอบ (คืน true ถ้าถึงจุดหมาย)
local function followPath(targetPos, stopDist, budget: number): boolean
    local hrp, hum = getHRP(), getHum()
    if not hrp or not hum then
        return false
    end
    if os.clock() < _pathBlockedUntil then
        return false
    end
    local path = PathfindingService:CreatePath({
        AgentRadius = 2.2,
        AgentHeight = 5,
        AgentCanJump = true,
        WaypointSpacing = 4,
    })
    local blocked = false
    local conn = path.Blocked:Connect(function()
        blocked = true
    end)
    -- ComputeAsync อาจค้างได้ถ้าจุดหมายอยู่ใน geometry: ใส่ timeout กันทั้ง loop แช่แข็ง
    local done = false
    task.spawn(function()
        pcall(function()
            path:ComputeAsync(hrp.Position, targetPos)
        end)
        done = true
    end)
    local tc0 = os.clock()
    while not done and os.clock() - tc0 < 3 do
        task.wait(0.05)
    end
    conn:Disconnect()
    if not done then
        _pathBlockedUntil = os.clock() + 6
        return false
    end
    if path.Status ~= Enum.PathStatus.Success then
        return false
    end

    local deadline = os.clock() + budget
    local wps = path:GetWaypoints()
    for i = 2, #wps do
        if not alive() or blocked or os.clock() > deadline then
            return (hrp.Position - targetPos).Magnitude <= stopDist + 1
        end
        local wp = wps[i]
        hum:MoveTo(wp.Position)
        if wp.Action == Enum.PathWaypointAction.Jump then
            hum.Jump = true
        end

        local t0 = os.clock()
        local lastPos = hrp.Position
        local stuckAt = os.clock()
        while os.clock() - t0 < 6 do
            task.wait(0.1)
            if not alive() then
                return false
            end
            if (hrp.Position - targetPos).Magnitude <= stopDist then
                return true
            end
            if blocked then
                return (hrp.Position - targetPos).Magnitude <= stopDist + 1
            end
            if (hrp.Position - wp.Position).Magnitude < 2.2 then
                break
            end
            -- ตรวจจับการติด (ไม่ขยับเกิน 0.5 studs ใน 1.4 วิ)
            if (hrp.Position - lastPos).Magnitude > 0.5 then
                lastPos = hrp.Position
                stuckAt = os.clock()
            elseif os.clock() - stuckAt > 1.4 then
                ensureNotClimbing()
                hum.Jump = true
                return false
            end
            if hum:GetState() == Enum.HumanoidStateType.Climbing then
                ensureNotClimbing()
                return false
            end
        end
    end
    return (hrp.Position - targetPos).Magnitude <= stopDist + 1
end

-- ขยับออกข้างเมื่อติด เพื่อหาทางใหม่
local function sidestep()
    local hrp, hum = getHRP(), getHum()
    if not hrp or not hum then
        return
    end
    local right = hrp.CFrame.RightVector
    local side = (math.random() < 0.5) and right or -right
    local spot = hrp.Position + side * 3
    local t0 = os.clock()
    while os.clock() - t0 < 0.7 and (hrp.Position - spot).Magnitude > 0.8 do
        hum:MoveTo(spot)
        task.wait(0.1)
    end
    hum:MoveTo(hrp.Position)
    task.wait(0.15)
end

local function walkTo(target, stopDist, timeout): boolean
    local hrp, hum = getHRP(), getHum()
    local pos = (typeof(target) == "Vector3") and target or partPos(target)
    if not pos or not hrp or not hum then
        return false
    end
    stopDist = stopDist or S.WalkStop or 4.5
    timeout = timeout or 25
    local function dist(): number
        return (hrp.Position - pos).Magnitude
    end
    if dist() <= stopDist then
        return true
    end
    lastActivity = os.clock()

    -- กันค้างจากการปีนเคาน์เตอร์
    ensureNotClimbing()
    if hum:GetState() ~= Enum.HumanoidStateType.Climbing then
        pcall(function()
            hum:SetStateEnabled(Enum.HumanoidStateType.Climbing, false)
        end)
    end

    local mode = tostring(S.MoveMode or "hybrid")

    -- โหมดวาร์ป
    if mode == "warp" then
        local spot = floorSpotNear(pos, hrp) or (pos + Vector3.new(0, 3, 3))
        if warpTo(spot, pos) then
            return true
        end
    end

    -- ไกลมาก + โหมดไฮบริด: วาร์ปก่อนเลย ไม่ต้องเดินข้ามแมพ
    if mode == "hybrid" and dist() > 18 then
        local spot = floorSpotNear(pos, hrp) or (pos + Vector3.new(0, 3, 3))
        if warpTo(spot, pos) then
            return true
        end
    end

    -- โหมดเดิน (walk / hybrid)
    if S.Walk ~= false and mode ~= "warp" then
        applyWalkSpeed()
        local t0 = os.clock()
        local targetPos = Vector3.new(pos.X, hrp.Position.Y, pos.Z)
        -- 1) เดินตรงก่อน — เร็วและไม่แตะ PathfindingService
        if directWalk(targetPos, stopDist, math.min(8, timeout)) then
            return true
        end
        -- 2) เดินอ้อมด้วย pathfinding
        local tries = 0
        while alive() and os.clock() - t0 < timeout and dist() > stopDist do
            tries = tries + 1
            local remaining = math.min(10, timeout - (os.clock() - t0))
            if remaining <= 0.2 then
                break
            end
            followPath(targetPos, stopDist, remaining)
            if dist() <= stopDist then
                hum:MoveTo(hrp.Position)
                return true
            end
            if tries >= 2 then
                break
            end
            sidestep()
        end
        hum:MoveTo(hrp.Position)
        if dist() <= stopDist then
            return true
        end
    end

    -- สำรอง: วาร์ปเมื่อเดินไม่ถึง (โหมด hybrid)
    if mode == "hybrid" then
        local spot = floorSpotNear(pos, getHRP()) or (pos + Vector3.new(0, 3, 3))
        if warpTo(spot, pos) then
            return true
        end
    end

    return dist() <= stopDist + 2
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

-- เดินประชิด station (server รับเฉพาะระยะใกล้ ~4 studs)
local function creepClose(part, want: number)
    local hrp, hum = getHRP(), getHum()
    local p = partPos(part)
    if not p or not hrp or not hum then
        return
    end
    local function d(): number
        return (hrp.Position - p).Magnitude
    end
    if d() <= want then
        return
    end

    -- ไปจุดยืนที่พิสูจน์แล้วว่ามีพื้นจริงก่อน
    local spot = floorSpotNear(part, hrp)
    if spot then
        if tostring(S.MoveMode or "hybrid") == "warp" then
            warpTo(spot, p)
        else
            local ts = os.clock()
            while os.clock() - ts < 4.0 and (hrp.Position - spot).Magnitude > 2 do
                if not alive() then
                    return
                end
                hum:MoveTo(spot)
                task.wait(0.12)
            end
        end
    end

    if tostring(S.MoveMode or "hybrid") == "warp" then
        if d() > want then
            warpTo(spot or (p + Vector3.new(0, 0, want)), p)
        end
        return
    end

    local t0 = os.clock()
    while os.clock() - t0 < 3.0 and d() > want do
        if not alive() then
            return
        end
        hum:MoveTo(Vector3.new(p.X, hrp.Position.Y, p.Z))
        task.wait(0.12)
    end
    hum:MoveTo(hrp.Position)
end

local function doCookStep(id: string, st): boolean
    status(("cook %s @ %s"):format(tostring(id), tostring(st.Station)))
    if st.Uses and Config.Cooking.Pots[st.Uses] then
        local potVal = LP:GetAttribute("Pot_" .. st.Uses) or 0
        if potVal <= 0 then
            status("refill " .. st.Uses)
            local potPart = getPart(st.Uses .. "Pot")
            if potPart then
                walkTo(potPart, S.WalkStop or 4.5, 20)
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

    local stand = floorSpotNear(part, getHRP())
    local reached = false
    if stand and (stand - partPos(part)).Magnitude <= 7 then
        reached = walkTo(stand, 2.5, 14)
    end
    if not reached then
        reached = walkTo(part, S.WalkStop or 4.5, 14)
    end
    creepClose(part, S.WalkStop or 4.5)
    if not reached then
        local pNow = partPos(part)
        local hrpNow = getHRP()
        local distNow = (pNow and hrpNow) and (hrpNow.Position - pNow).Magnitude or 999
        if distNow > 7 then
            fail("cannot reach station: " .. tostring(st.Station) .. " (" .. string.format("%.1f", distNow) .. ")")
            return false
        end
    end
    task.wait(0.15)

    -- กันกรณียิง step เก่าหลัง step เปลี่ยนไปแล้ว
    local idsNow = stepIds()
    local curIdNow = idsNow[LP:GetAttribute("CookStep") or 1]
    if curIdNow ~= id then
        return true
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

    local function fireOnce()
        lastActivity = os.clock()
        pcall(function()
            Cooking:FireServer("station", st.Station)
        end)
        task.wait(S.StationWait or 0.8)
        pcall(function()
            Cooking:FireServer("minigame", id, true, S.ServeScore)
        end)
    end

    local function waitAdvance(limit): boolean
        local t0 = os.clock()
        local nextShot = t0 + 0.75
        local shots = 0
        while os.clock() - t0 < limit do
            task.wait(0.08)
            if not alive() then
                return false
            end
            local now = LP:GetAttribute("CookStep")
            if now and now ~= beforeStep then
                return true
            end
            local ids = stepIds()
            local cur = now or 1
            local sc = ids[cur] and getStepConfig(ids[cur])
            if sc and sc.Id ~= id then
                return true
            end
            -- ยิง minigame ซ้ำเป็นจังหวะ (step ที่ต้องทำหลายจังหวะ เช่น Rice 2 สกูป)
            if os.clock() >= nextShot then
                nextShot = os.clock() + 0.75
                shots = shots + 1
                if shots % 3 == 0 then
                    pcall(function()
                        Cooking:FireServer("station", st.Station)
                    end)
                    task.wait(S.StationWait or 0.8)
                end
                pcall(function()
                    Cooking:FireServer("minigame", id, true, S.ServeScore)
                end)
            end
        end
        return false
    end

    fireOnce()
    local advanced = waitAdvance(S.AdvanceTimeout or 2.5)

    -- ถ้ายังไม่เดินหน้า: เช็กระยะแล้วยิงซ้ำอีกรอบ (server เช็ก UseDistance)
    if not advanced and alive() then
        walkTo(part, S.WalkStop or 4.5, 10)
        if st.UsesMeat then
            local meat = bestMeat()
            if meat then
                pcall(function()
                    Coop:FireServer("choose", meat)
                end)
                task.wait(0.1)
            end
        end
        fireOnce()
        advanced = waitAdvance(S.AdvanceTimeout or 2.5)
    end

    if advanced then
        cooked = cooked + 1
        STATS.cooked = cooked
        STATS.fail = nil
        status(("cooked %s (%d)"):format(id, cooked))
        return true
    end

    fail("step not advanced: " .. tostring(id))
    return false
end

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
        STATS.collected = collected
        STATS.collectedMoney = collectedMoney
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
    walkTo(part, S.CollectStop or 7, 20)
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

local function doServeOrPickup(): boolean
    local tray = LP:GetAttribute("TrayCount") or 0
    local trayMax = LP:GetAttribute("TrayMax") or 4

    local tableNo, model = findServeableTable()
    if tableNo then
        status("serve table " .. tableNo)
        if model then
            walkTo(model, S.WalkStop or 4.5, 20)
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
            walkTo(passPart, S.WalkStop or 4.5, 20)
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

if STATE and STATE.onCleanup then
    STATE.onCleanup(function()
        if idledConn then
            idledConn:Disconnect()
        end
        print(("[AutoEngine] stopped | cooked=%d collected=%d money=%d"):format(cooked, collected, collectedMoney))
    end)
end

-- ===== ซ่อน UI มินิเกม / WorkBar =====
-- remote ยิงตรงอยู่แล้ว UI จึงไม่จำเป็น; ซ่อนเพื่อไม่ให้บังจอ
local HIDE_TARGETS = { "WorkBar", "MiniGame", "MiniGameDim", "MiniGameFlash", "MeatPicker" }
task.spawn(function()
    local conns = {}
    while alive() do
        local pg = LP:FindFirstChild("PlayerGui")
        local cui = pg and pg:FindFirstChild("CookingUI")
        if cui then
            for _, n in ipairs(HIDE_TARGETS) do
                local o = cui:FindFirstChild(n)
                if o and o:IsA("GuiObject") then
                    if S.HideMinigame and o.Visible then
                        o.Visible = false
                    end
                    if not conns[o] then
                        local c
                        c = o:GetPropertyChangedSignal("Visible"):Connect(function()
                            if S.HideMinigame and o.Visible then
                                o.Visible = false
                            end
                        end)
                        conns[o] = c
                    end
                end
            end
        end
        task.wait(0.12)
    end
    for _, c in pairs(conns) do
        pcall(function()
            c:Disconnect()
        end)
    end
end)

task.spawn(function()
    print("[AutoEngine] started | plot=" .. MY_PLOT)
    while alive() do
        local okRun, err = pcall(function()
            ensureNotClimbing()
            pcall(function()
                LP:SetAttribute("AC_LOOP", os.clock())
            end)
            if not (S.CookEnabled or S.CollectEnabled or S.ServeEnabled) then
                status("paused (ทุกอย่างปิด)")
                antiAfkTick()
                task.wait(0.4)
                return
            end

            if S.ServeEnabled and doServeOrPickup() then
                return
            end

            if S.CollectEnabled and os.clock() - lastCollect >= (S.CollectEvery or 20) then
                local plates = findDirtyPlates()
                if #plates > 0 then
                    lastCollect = os.clock()
                    collectOne(plates[1])
                    return
                end
            end

            if S.CookEnabled then
                local ids = stepIds()
                local cookStep = LP:GetAttribute("CookStep") or 1
                if #ids == 0 then
                    local tableNo, cust = findOrderingCustomer()
                    if tableNo then
                        status("take order table " .. tableNo)
                        if cust then
                            walkTo(cust, S.WalkStop or 4.5, 20)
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

end

-- ===== PART 2: UI (Maclib) =====
do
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


end

return "auto_shop_ready"

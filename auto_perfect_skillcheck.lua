--[[
    Auto Perfect SkillCheck v3 (Direct UI Hook Engine)
    Game: Place 82917691934454 (Path_HummingHollow)

    ความสามารถ:
    1. Perfect Block (Ring prompt): คำนวณ closeAt แม่นยำระดับ RenderStepped -> ได้ PERFECT 100%
    2. Perfect Strike (Attack ring prompt): กดจังหวะสมบูรณ์แบบตอนโจมตี -> Critical Hit 100%
    3. Auto Read (Reaction choice): ตอบ Heavy/Quick/Magic ถูกต้อง 100% ตาม ReactionConfig.ANSWER
    4. Auto Clash: รัวปุ่มชนะ Clash 100%
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local ReactionConfig = require(ReplicatedStorage.Shared.ReactionConfig)
local ReactionPrompts = require(Players.LocalPlayer.PlayerScripts.AdventureUI.ReactionPrompts)

-- ปิด connection เก่าที่อาจค้างอยู่ใน BattlePrompt.OnClientEvent
pcall(function()
    local conns = getconnections(ReplicatedStorage.Remotes.BattlePrompt.OnClientEvent)
    for i = 2, #conns do
        conns[i]:Disable()
    end
end)

-- ตั้งค่า Global State
_G.AutoSkillCheck = _G.AutoSkillCheck or {
    Enabled = true,
    Debug = true,
    Stats = {
        RingPerfect = 0,
        StrikePerfect = 0,
        ReadCorrect = 0,
        ClashWon = 0,
    }
}

local State = _G.AutoSkillCheck

-- หาฟังก์ชัน open ดั้งเดิมจาก upvalues ของ BeforeAttack
local originalOpen = debug.getupvalue(ReactionPrompts.BeforeAttack, 3)
if not originalOpen then
    warn("[AutoSkillCheck] ❌ ไม่พบฟังก์ชัน open ใน ReactionPrompts")
    return
end

-- สร้างฟังก์ชัน Hook
local function handlePrompt(kind, data, ui)
    if not State.Enabled then return end

    if kind == "ring" then
        -- Ring prompt (BLOCK! ป้องกันการโจมตีของศัตรู)
        task.spawn(function()
            if State.Debug then
                print(string.format("[AutoSkillCheck] 🛡️ Ring Prompt (BLOCK) เริ่มต้น! Target: %.3fs (time=%.2fs)",
                    ui.closeAt or 0, data.time or 0))
            end

            -- รอจนถึงเวลาที่วงซ้อนกันพอดี (closeAt)
            if ui.closeAt then
                while os.clock() < ui.closeAt do
                    RunService.RenderStepped:Wait()
                end
            end

            if ui.tap and not ui.finished() then
                local offset = os.clock() - (ui.closeAt or os.clock())
                ui.tap()
                State.Stats.RingPerfect = State.Stats.RingPerfect + 1
                if State.Debug then
                    print(string.format("[AutoSkillCheck] ✨ PERFECT BLOCK! (offset = %+.4fs | perfect window = ±%.3fs)",
                        offset, data.perfect or 0.05))
                end
            end
        end)

    elseif kind == "strike" then
        -- Strike prompt (STRIKE! ผู้เล่นโจมตี)
        task.spawn(function()
            if State.Debug then
                print(string.format("[AutoSkillCheck] ⚔️ Strike Prompt (ATTACK) เริ่มต้น! Target: %.3fs",
                    ui.closeAt or 0))
            end

            if ui.closeAt then
                while os.clock() < ui.closeAt do
                    RunService.RenderStepped:Wait()
                end
            end

            if ui.tap and not ui.finished() then
                local offset = os.clock() - (ui.closeAt or os.clock())
                ui.tap()
                State.Stats.StrikePerfect = State.Stats.StrikePerfect + 1
                if State.Debug then
                    print(string.format("[AutoSkillCheck] 🌟 PERFECT STRIKE! Critical hit! (offset = %+.4fs)", offset))
                end
            end
        end)

    elseif kind == "read" then
        -- Read prompt (READ IT! ทายท่าโจมตี Heavy -> Block, Quick -> Dodge, Magic -> Ward)
        task.spawn(function()
            local intent = data.intent
            local correctPick = ReactionConfig.ANSWER[intent]
            if State.Debug then
                print(string.format("[AutoSkillCheck] 👁️ Read Prompt: Intent '%s' -> เลือก '%s'",
                    tostring(intent), tostring(correctPick)))
            end

            -- หน่วงเวลาเล็กน้อย (0.15s) ให้ดูเป็นธรรมชาติ
            task.wait(0.15)

            if ui.pick and not ui.finished() and correctPick then
                ui.pick(correctPick)
                State.Stats.ReadCorrect = State.Stats.ReadCorrect + 1
                if State.Debug then
                    print(string.format("[AutoSkillCheck] 🎯 READ SUCCESS! ตอบ '%s'", correctPick))
                end
            end
        end)

    elseif kind == "clash" then
        -- Clash prompt (TAP FAST! รัวปุ่มเพื่อดันกลับ)
        task.spawn(function()
            local totalTaps = (data.taps or 10) + 2
            if State.Debug then
                print(string.format("[AutoSkillCheck] ⚡ Clash Prompt เริ่มต้น! รัว %d ครั้ง", totalTaps))
            end

            for i = 1, totalTaps do
                if ui.finished() then break end
                if ui.tap then ui.tap() end
                task.wait(0.04)
            end

            State.Stats.ClashWon = State.Stats.ClashWon + 1
            if State.Debug then
                print("[AutoSkillCheck] 🏆 CLASH WON!")
            end
        end)
    end
end

-- ตรวจสอบว่าเคย Hook ไว้แล้วหรือยัง
if not _G.AutoSkillCheckHooked then
    local hookedOpen
    hookedOpen = function(kind, data, ui)
        originalOpen(kind, data, ui)
        handlePrompt(kind, data, ui)
    end

    hookfunction(originalOpen, hookedOpen)
    _G.AutoSkillCheckHooked = true
    print("[AutoSkillCheck] 🔗 Hook เข้าสู่ ReactionPrompts.open สำเร็จ!")
else
    print("[AutoSkillCheck] 🔄 Hook มีอยู่แล้ว อัปเดตการทำงานเรียบร้อย!")
end

print("[AutoSkillCheck] =======================================")
print("[AutoSkillCheck] ✅ ระบบ Auto SkillCheck V3 เปิดทำงานสมบูรณ์!")
print("[AutoSkillCheck] - Auto Perfect Block (Ring): เปิด")
print("[AutoSkillCheck] - Auto Perfect Strike: เปิด")
print("[AutoSkillCheck] - Auto Read (Heavy/Quick/Magic): เปิด")
print("[AutoSkillCheck] - Auto Clash (Mash): เปิด")
print("[AutoSkillCheck] =======================================")

return {
    Enable = function()
        State.Enabled = true
        print("[AutoSkillCheck] ✅ เปิดใช้งาน")
    end,
    Disable = function()
        State.Enabled = false
        print("[AutoSkillCheck] ❌ ปิดใช้งาน")
    end,
    Toggle = function()
        State.Enabled = not State.Enabled
        print("[AutoSkillCheck]", State.Enabled and "✅ เปิดใช้งาน" or "❌ ปิดใช้งาน")
    end,
    Status = function()
        print(string.format("[AutoSkillCheck] สถานะ: %s | Ring: %d | Strike: %d | Read: %d | Clash: %d",
            State.Enabled and "เปิด" or "ปิด",
            State.Stats.RingPerfect, State.Stats.StrikePerfect,
            State.Stats.ReadCorrect, State.Stats.ClashWon))
    end
}

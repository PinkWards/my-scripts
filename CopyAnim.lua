local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local LP = Players.LocalPlayer

-- CONFIG
local TOGGLE_KEY = Enum.KeyCode.G
local MAX_DIST = 150

-- STATE
local copying = false
local target = nil
local hasTarget = false

-- CACHE
local char, hum, animator, root = nil, nil, nil, nil
local targetChar, targetHum, targetAnimator, targetRoot = nil, nil, nil, nil

-- ANIMATION STORAGE
local tracks = {}

-- ═══════════════════════════════════════════════════════════════════
-- CACHE FUNCTIONS
-- ═══════════════════════════════════════════════════════════════════

local function cacheLocal()
    local c = LP.Character
    if not c then
        char, hum, animator, root = nil, nil, nil, nil
        return false
    end

    char = c
    hum = c:FindFirstChildOfClass("Humanoid")
    root = c:FindFirstChild("HumanoidRootPart")

    if hum then
        animator = hum:FindFirstChildOfClass("Animator")
        if not animator then
            animator = Instance.new("Animator")
            animator.Parent = hum
        end
    end

    return hum ~= nil and root ~= nil and animator ~= nil
end

local function cacheTarget()
    if not target then
        targetChar, targetHum, targetAnimator, targetRoot = nil, nil, nil, nil
        return false
    end

    local tc = target.Character
    if not tc then
        targetChar, targetHum, targetAnimator, targetRoot = nil, nil, nil, nil
        return false
    end

    targetChar = tc
    targetHum = tc:FindFirstChildOfClass("Humanoid")
    targetRoot = tc:FindFirstChild("HumanoidRootPart")

    if targetHum then
        targetAnimator = targetHum:FindFirstChildOfClass("Animator")
    end

    return targetHum ~= nil and targetAnimator ~= nil and targetRoot ~= nil
end

-- ═══════════════════════════════════════════════════════════════════
-- ANIMATE SCRIPT CONTROL
-- ═══════════════════════════════════════════════════════════════════

local function isOurs(track)
    for _, mine in pairs(tracks) do
        if mine == track then return true end
    end
    return false
end

local function disableAnimate()
    if not char then return end

    local animate = char:FindFirstChild("Animate")
    if animate and animate:IsA("LocalScript") then
        animate.Disabled = true
    end

    if animator then
        for _, track in animator:GetPlayingAnimationTracks() do
            if not isOurs(track) then
                track:Stop(0.1)
            end
        end
    end
end

local function enableAnimate()
    if not char then return end

    local animate = char:FindFirstChild("Animate")
    if animate and animate:IsA("LocalScript") then
        animate.Disabled = false
    end
end

-- Vanilla locomotion is only surrendered once a copy is provably playing.
-- Disabling it up front is what froze the character when the target's
-- assets were refused.
local vanillaOff = false
local copyClock = 0

local function setVanilla(off)
    if vanillaOff == off then return end
    vanillaOff = off
    if off then
        disableAnimate()
    else
        enableAnimate()
    end
end

-- ═══════════════════════════════════════════════════════════════════
-- ANIMATION SYNC
-- ═══════════════════════════════════════════════════════════════════

local function cleanSync()
    if not copying or not hasTarget then return end
    if not animator or not targetAnimator then return end

    local ok, targetTracks = pcall(targetAnimator.GetPlayingAnimationTracks, targetAnimator)
    if not ok or not targetTracks then return end

    local currentActive = {}
    local live = 0

    -- Get all currently playing animations from target
    for _, targetTrack in targetTracks do
        if targetTrack.IsPlaying and targetTrack.Animation then
            local animId = targetTrack.Animation.AnimationId
            if animId and animId ~= "" then
                currentActive[animId] = targetTrack
            end
        end
    end

    -- Stop animations that target stopped
    for animId, myTrack in pairs(tracks) do
        if not currentActive[animId] then
            myTrack:Stop(0.1)
            myTrack:Destroy()
            tracks[animId] = nil
        end
    end

    -- Play/sync animations
    for animId, targetTrack in pairs(currentActive) do
        local myTrack = tracks[animId]

        -- Create new track if needed
        if not myTrack then
            local anim = Instance.new("Animation")
            anim.AnimationId = animId

            local success, newTrack = pcall(animator.LoadAnimation, animator, anim)
            if success and newTrack then
                -- mirror the target's layer instead of flattening everything
                -- to Action4, where multiple tracks fight at equal rank
                pcall(function()
                    newTrack.Priority = targetTrack.Priority
                end)
                myTrack = newTrack
                tracks[animId] = myTrack
                myTrack:Play(0.1, targetTrack.WeightCurrent, targetTrack.Speed)
            end

            anim:Destroy()
        end

        -- Sync existing track
        if myTrack then
            -- Ride the drift out with speed. Hard-seeking TimePosition every
            -- time it passed 50ms teleported you inside the loop each frame,
            -- which is the jitter. Seek only on a real desync.
            local length = 0
            pcall(function() length = myTrack.Length end)

            local drift = myTrack.TimePosition - targetTrack.TimePosition
            if length > 0 then
                local half = length * 0.5
                if drift > half then
                    drift -= length
                elseif drift < -half then
                    drift += length
                end
            end

            if math.abs(drift) > 0.25 then
                myTrack.TimePosition = targetTrack.TimePosition
                pcall(function() myTrack:AdjustSpeed(targetTrack.Speed) end)
            else
                local gain = math.clamp(drift * 4, -0.5, 0.5)
                pcall(function() myTrack:AdjustSpeed(targetTrack.Speed * (1 + gain)) end)
            end

            local weightDiff = math.abs(myTrack.WeightCurrent - targetTrack.WeightCurrent)
            if weightDiff > 0.05 then
                myTrack:AdjustWeight(targetTrack.WeightCurrent, 0.1)
            end

            if not myTrack.IsPlaying then
                myTrack:Play(0.1, targetTrack.WeightCurrent, targetTrack.Speed)
            end

            live += 1
        end
    end

    if live > 0 then
        copyClock += 1
        if copyClock > 10 and not vanillaOff then
            setVanilla(true)
        end
    else
        copyClock = 0
        if vanillaOff then
            setVanilla(false)
        end
    end
end

-- ═══════════════════════════════════════════════════════════════════
-- STOP ALL ANIMATIONS
-- ═══════════════════════════════════════════════════════════════════

local function stopAllTracks()
    for animId, track in pairs(tracks) do
        if track then
            track:Stop(0.1)
            track:Destroy()
        end
    end
    table.clear(tracks)

    if animator then
        for _, track in animator:GetPlayingAnimationTracks() do
            track:Stop(0.1)
        end
    end
end

-- ═══════════════════════════════════════════════════════════════════
-- FIND NEAREST PLAYER
-- ═══════════════════════════════════════════════════════════════════

local function findNearest()
    if not root then return nil end

    local myPos = root.Position
    local bestPlayer, bestDist = nil, MAX_DIST

    for _, player in Players:GetPlayers() do
        if player ~= LP and player.Character then
            local playerRoot = player.Character:FindFirstChild("HumanoidRootPart")
            if playerRoot then
                local dist = (myPos - playerRoot.Position).Magnitude
                if dist < bestDist then
                    bestPlayer = player
                    bestDist = dist
                end
            end
        end
    end

    return bestPlayer
end

-- ═══════════════════════════════════════════════════════════════════
-- MAIN LOOP
-- ═══════════════════════════════════════════════════════════════════

RunService.RenderStepped:Connect(function()
    if copying and hasTarget then
        cleanSync()
    end
end)

-- Check if target still valid
local cacheTimer = 0
RunService.Heartbeat:Connect(function(dt)
    if not copying then return end

    cacheTimer += dt
    if cacheTimer < 1 then return end
    cacheTimer = 0

    if hasTarget and target then
        if not target.Parent then
            print("⚠️ Target left")
            hasTarget = false
            target = nil
            stopAllTracks()
            setVanilla(false)
        elseif target.Character ~= targetChar then
            cacheTarget()
        end
    end
end)

-- ═══════════════════════════════════════════════════════════════════
-- TARGET HANDLING
-- ═══════════════════════════════════════════════════════════════════

local targetConnections = {}

local function cleanupTargetConnections()
    for _, conn in pairs(targetConnections) do
        if conn then conn:Disconnect() end
    end
    table.clear(targetConnections)
end

local function setupTargetConnections()
    cleanupTargetConnections()

    if not target then return end

    targetConnections.charAdded = target.CharacterAdded:Connect(function()
        task.wait(0.5)
        cacheTarget()
        if copying and hasTarget then
            vanillaOff = false
            copyClock = 0
        end
    end)

    if target.Character then
        local targetHumanoid = target.Character:FindFirstChildOfClass("Humanoid")
        if targetHumanoid then
            targetConnections.died = targetHumanoid.Died:Connect(function()
                stopAllTracks()
            end)
        end
    end
end

-- ═══════════════════════════════════════════════════════════════════
-- START / STOP
-- ═══════════════════════════════════════════════════════════════════

local function start()
    if copying then return end

    if not cacheLocal() then
        print("❌ No character")
        return
    end

    local nearest = findNearest()
    if not nearest then
        print("❌ No player nearby")
        return
    end

    target = nearest

    if not cacheTarget() then
        print("❌ Target has no animator")
        target = nil
        return
    end

    copying = true
    hasTarget = true

    stopAllTracks()
    vanillaOff = false
    copyClock = 0
    setupTargetConnections()

    print("✅ Copying: " .. target.Name)
end

local function stop()
    if not copying then return end

    copying = false
    hasTarget = false

    cleanupTargetConnections()
    stopAllTracks()
    setVanilla(false)

    target = nil
    targetChar = nil
    targetHum = nil
    targetAnimator = nil
    targetRoot = nil

    print("❌ Stopped")
end

-- ═══════════════════════════════════════════════════════════════════
-- INPUT
-- ═══════════════════════════════════════════════════════════════════

UserInputService.InputBegan:Connect(function(input, processed)
    if processed then return end
    if input.KeyCode == TOGGLE_KEY then
        if copying then stop() else start() end
    end
end)

-- ═══════════════════════════════════════════════════════════════════
-- PLAYER LEFT
-- ═══════════════════════════════════════════════════════════════════

Players.PlayerRemoving:Connect(function(player)
    if player == target then
        stop()
    end
end)

-- ═══════════════════════════════════════════════════════════════════
-- CHARACTER RESPAWN
-- ═══════════════════════════════════════════════════════════════════

LP.CharacterAdded:Connect(function(newChar)
    table.clear(tracks)
    char, hum, animator, root = nil, nil, nil, nil

    local newHum = newChar:WaitForChild("Humanoid", 10)
    local newRoot = newChar:WaitForChild("HumanoidRootPart", 10)
    if not newHum or not newRoot then return end

    char = newChar
    hum = newHum
    root = newRoot

    animator = newHum:FindFirstChildOfClass("Animator")
    if not animator then
        animator = Instance.new("Animator")
        animator.Parent = newHum
    end

    task.wait(0.2)
    if copying and hasTarget then
        cacheTarget()
        vanillaOff = false
        copyClock = 0
    end
end)

-- ═══════════════════════════════════════════════════════════════════
-- INIT
-- ═══════════════════════════════════════════════════════════════════

cacheLocal()

print("════════════════════════════════")
print("  Animation Copy - Press [G]")
print("════════════════════════════════")

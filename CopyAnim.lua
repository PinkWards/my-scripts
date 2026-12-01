--=====================================================================
--  CopyAnim — exact pose mirror on another player
--
--  G          toggle on/off
--
--  How it works, and why it is exact:
--    Loading the target's Animation assets requires you to own them, so a
--    track-based copy always loses private emotes and freezes the rig.
--    Motor6D.Transform, however, is evaluated client-side for every
--    character and replicates to you as plain state. So this does not
--    copy animations at all — it copies the resulting joint poses,
--    after the Animator has written them, at render-priority Character+1.
--
--    Per joint, the target's world-relative socket is:
--        their.C0 * their.Transform * their.C1
--    Solving for the value your joint needs:
--        mine.Transform = mine.C0:Inverse() * their.C0
--                       * their.Transform
--                       * their.C1 * mine.C1:Inverse()
--    The two constant terms are precomputed once per joint pair, so the
--    per-frame cost is two CFrame multiplies per joint (~15). This is
--    also why different Rthro scales still line up.
--=====================================================================
local Players    = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInput  = game:GetService("UserInputService")

local LP = Players.LocalPlayer

local CONFIG = {
    TOGGLE_KEY = Enum.KeyCode.G,
    MAX_DIST   = 150,   -- studs to acquire a target
    DROP_DIST  = 260,   -- studs before we let go
    BIND_NAME  = "CopyAnimPose",
}

-- state ---------------------------------------------------------------
local copying = false
local target  = nil

local char, hum, root = nil, nil, nil
local targetChar, targetHum, targetRoot = nil, nil, nil

local posePairs = {}       -- { mine = Motor6D, a = CFrame, b = CFrame, their = Motor6D }
local animateDisabled = false

-- helpers -------------------------------------------------------------
local function say(fmt, ...)
    print(("[CopyAnim] " .. fmt):format(...))
end

local function jointMap(character)
    local map = {}
    for _, d in character:GetDescendants() do
        if d:IsA("Motor6D") then
            -- tool grips exist only while holding a tool and are not body
            if d.Name ~= "RightGrip" and d.Name ~= "LeftGrip" then
                map[d.Name] = d
            end
        end
    end
    return map
end

local function cacheLocal()
    local c = LP.Character
    if not c then
        char, hum, root = nil, nil, nil
        return false
    end
    char = c
    hum  = c:FindFirstChildOfClass("Humanoid")
    root = c:FindFirstChild("HumanoidRootPart")
    return hum ~= nil and root ~= nil
end

local function cacheTarget()
    if not target or not target.Character then
        targetChar, targetHum, targetRoot = nil, nil, nil
        return false
    end
    targetChar = target.Character
    targetHum  = targetChar:FindFirstChildOfClass("Humanoid")
    targetRoot = targetChar:FindFirstChild("HumanoidRootPart")
    return targetHum ~= nil and targetRoot ~= nil
end

-- pair table ----------------------------------------------------------
local function buildPairs()
    posePairs = {}
    if not char or not targetChar then
        return false
    end

    local mineMap  = jointMap(char)
    local theirMap = jointMap(targetChar)

    local missing = {}
    local built   = 0

    for name, mine in pairs(mineMap) do
        local their = theirMap[name]
        if their then
            local ok, a, b = pcall(function()
                return mine.C0:Inverse() * their.C0,
                       their.C1 * mine.C1:Inverse()
            end)
            if ok and a and b then
                posePairs[#posePairs + 1] = {
                    mine = mine,
                    their = their,
                    a = a,
                    b = b,
                }
                built += 1
            end
        end
    end

    for name in pairs(theirMap) do
        if not mineMap[name] then
            missing[#missing + 1] = name
        end
    end

    if #missing > 0 then
        say("rig mismatch, %d joints the target has and you do not: %s",
            #missing, table.concat(missing, ", "))
    end

    say("pose pairs: %d", built)
    return built > 0
end

-- vanilla locomotion --------------------------------------------------
local function setVanillaDisabled(state)
    if animateDisabled == state or not char then
        return
    end
    animateDisabled = state

    local animate = char:FindFirstChild("Animate")
    if animate and animate:IsA("LocalScript") then
        animate.Disabled = state
    end
end

-- the actual mirror, bound above the Animator's own write -------------
local function applyPose()
    if not copying or #posePairs == 0 then
        return
    end

    for _, p in ipairs(posePairs) do
        local ok = pcall(function()
            p.mine.Transform = p.a * p.their.Transform * p.b
        end)
        if not ok then
            return
        end
    end
end

-- acquisition ---------------------------------------------------------
local function findNearest()
    if not root or not root.Parent then
        cacheLocal()
    end
    if not root then
        return nil
    end

    local myPos = root.Position
    local best, bestDist = nil, CONFIG.MAX_DIST

    for _, player in Players:GetPlayers() do
        if player ~= LP and player.Character then
            local pRoot = player.Character:FindFirstChild("HumanoidRootPart")
            if pRoot then
                local d = (myPos - pRoot.Position).Magnitude
                if d < bestDist then
                    best, bestDist = player, d
                end
            end
        end
    end

    return best, bestDist
end

local function attach()
    if not buildPairs() then
        return false
    end
    setVanillaDisabled(true)
    return true
end

local function start()
    if copying then
        return
    end
    if not cacheLocal() then
        say("no character")
        return
    end

    local nearest = findNearest()
    if not nearest then
        say("nobody within %d studs", CONFIG.MAX_DIST)
        return
    end

    target = nearest
    if not cacheTarget() then
        say("target has no humanoid")
        target = nil
        return
    end

    copying = true
    if not attach() then
        say("nothing to mirror on %s", target.Name)
        copying = false
        target = nil
        return
    end

    say("mirroring %s", target.Name)
end

local function stop()
    if not copying then
        return
    end
    copying = false
    setVanillaDisabled(false)

    posePairs = {}
    target = nil
    targetChar, targetHum, targetRoot = nil, nil, nil

    say("stopped")
end

-- loops ---------------------------------------------------------------
-- Bind above RenderPriority.Character so the write lands after the Animator
-- evaluates, otherwise our pose is one frame stale and visibly jitters.
RunService:BindToRenderStep(CONFIG.BIND_NAME, Enum.RenderPriority.Character.Value + 1, applyPose)

RunService.Heartbeat:Connect(function()
    if not copying then
        return
    end

    if not target or not target.Parent then
        say("target left")
        stop()
        return
    end

    if not char or char ~= LP.Character then
        cacheLocal()
        if not char then
            return
        end
        if not attach() then
            say("character reset, no pairs")
            return
        end
    end

    if target.Character ~= targetChar then
        cacheTarget()
        if targetChar and not attach() then
            say("target respawned, no pairs")
        end
        return
    end

    if not targetRoot or not root then
        cacheTarget()
        cacheLocal()
        if not targetRoot or not root then
            return
        end
    end

    if (root.Position - targetRoot.Position).Magnitude > CONFIG.DROP_DIST then
        local nxt = findNearest()
        if not nxt then
            say("target out of range")
            stop()
            return
        end
        target = nxt
        cacheTarget()
        if attach() then
            say("retargeted %s", nxt.Name)
        end
    end
end)

-- inputs and lifecycle ------------------------------------------------
UserInput.InputBegan:Connect(function(input, processed)
    if processed then
        return
    end
    if input.KeyCode == CONFIG.TOGGLE_KEY then
        if copying then
            stop()
        else
            start()
        end
    end
end)

Players.PlayerRemoving:Connect(function(player)
    if player == target then
        say("target disconnected")
        stop()
    end
end)

LP.CharacterAdded:Connect(function(newChar)
    posePairs = {}
    char, hum, root = nil, nil, nil
    animateDisabled = false

    local newHum  = newChar:WaitForChild("Humanoid", 10)
    local newRoot = newChar:WaitForChild("HumanoidRootPart", 10)
    if not newHum or not newRoot then
        return
    end

    char = newChar
    hum  = newHum
    root = newRoot

    task.wait(0.2)

    if copying then
        cacheTarget()
        if not attach() then
            say("no pairs after respawn")
        end
    end
end)

cacheLocal()

print("════════════════════════════════")
print("  CopyAnim — press [G]")
print("════════════════════════════════")

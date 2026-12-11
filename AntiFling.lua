-- AntiFling - client-side fling protection that leaves normal physics alone.
-- No Anchored, no PlatformStand, no velocity fighting at walking/falling/
-- disaster speeds. Other *players* ghost through you (their character parts
-- get CanCollide/CanTouch = false on your client only; world and disaster
-- parts are never touched). The velocity guard only acts on spike frames:
--   1. hard caps far above anything Natural Disaster Survival hands out
--      legitimately (explosions, tornado lift, long falls), and
--   2. tighter caps that arm only while a fast-moving foreign character is
--      near you (the touch/spin fling setup), taking the one-frame position
--      back to your last safe frame.
-- Your root is network-owned by you, so the rollback is what the server sees.
--
-- Toggle: F9. Manual test: getgenv().AntiFling.selfTest()
-- Stats: getgenv().AntiFling.stats()

local CONFIG = {
    Enabled = true,
    ToggleKey = Enum.KeyCode.F9,

    -- unarmed hard caps: above legit disaster physics, below a real fling
    MaxHorizontalSpeed = 220,
    MaxUpSpeed = 220,
    MaxDownSpeed = 420,
    MaxAngularSpeed = 30,
    HardSpikeDelta = 320,        -- one-heartbeat velocity jump that always blocks

    -- armed caps: only while a fast foreign character is near/in contact
    ArmedHorizontalSpeed = 75,
    ArmedUpSpeed = 85,
    ArmedDownSpeed = 260,
    ArmedAngularSpeed = 12,
    ArmedSpikeDelta = 90,        -- one-heartbeat velocity jump that blocks while armed

    -- foreign-player detection
    DetectRadius = 18,           -- studs from your root
    ContactRadius = 9,           -- touching another character arms protection
    ForeignSpeedThreshold = 90,  -- foreign root surface speed that arms
    ForeignLimbSpeedThreshold = 120,
    AngularRadiusFactor = 4,     -- approx limb offset (studs) for surface-speed estimate
    ArmedDuration = 0.8,         -- seconds protection stays armed after last sighting

    -- players-only ghost: you and other players pass through each other.
    -- World/disaster/debris parts are never modified, so your own physics
    -- against the map stays completely normal.
    GhostPlayers = true,
    GhostSweepInterval = 0.25,   -- seconds between re-applying to new spawns/accessories

    Verbose = true,
}

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local player = Players.LocalPlayer

local G = getgenv()
if type(G.__AntiFlingShutdown) == "function" then
    pcall(G.__AntiFlingShutdown)
end

local Runtime = {
    alive = true,
    connections = {},
}

local function trackConn(conn)
    if conn then table.insert(Runtime.connections, conn) end
    return conn
end

local stats = {
    blocks = 0,
    lastBlockAt = 0,
    lastBlockKind = "none",
    lastBlockVel = Vector3.zero,
    lastWarnAt = 0,
}

local cached = {char = nil, hum = nil, root = nil}
local lastSafe = nil -- {cframe, vel, ang} from the last non-spike frame
local prevVel = nil
local armedUntil = 0

-- ============ PLAYERS-ONLY GHOST ============ --
-- Collision groups cannot be created from the client (server-only API), so
-- ghosting is done by setting CanCollide/CanTouch false on other players'
-- character parts. Those parts are not network-owned by us, so the change
-- only exists on our client: we pass through them, map physics untouched.
-- Original values are remembered per part and restored on toggle-off/shutdown.
local ghosted = setmetatable({}, {__mode = "k"}) -- part -> {collide=, touch=}
local lastGhostSweep = 0

local function ghostPart(part)
    if not part:IsA("BasePart") then return end
    if ghosted[part] and not part.CanCollide and not part.CanTouch then return end
    if not ghosted[part] then
        ghosted[part] = {collide = part.CanCollide, touch = part.CanTouch}
    end
    pcall(function()
        part.CanCollide = false
        part.CanTouch = false
    end)
end

local function restoreGhosted()
    for part, rec in pairs(ghosted) do
        pcall(function()
            if part.Parent then
                part.CanCollide = rec.collide
                part.CanTouch = rec.touch
            end
        end)
        ghosted[part] = nil
    end
end

local function sweepGhostPlayers()
    if not CONFIG.Enabled or not CONFIG.GhostPlayers then return end
    for _, other in ipairs(Players:GetPlayers()) do
        if other ~= player and other.Character then
            for _, desc in ipairs(other.Character:GetDescendants()) do
                ghostPart(desc)
            end
        end
    end
end

local function ghostedCount()
    local n = 0
    for _ in pairs(ghosted) do n = n + 1 end
    return n
end

local function getLocal()
    local char = player.Character
    if char ~= cached.char then
        cached.char = char
        cached.hum = char and char:FindFirstChildOfClass("Humanoid")
        cached.root = char and char:FindFirstChild("HumanoidRootPart")
        lastSafe = nil
        prevVel = nil
        armedUntil = 0
    end
    if not cached.root and char then
        cached.hum = char:FindFirstChildOfClass("Humanoid")
        cached.root = char:FindFirstChild("HumanoidRootPart")
    end
    return cached.char, cached.hum, cached.root
end

local function surfaceSpeed(part)
    local vel = part.AssemblyLinearVelocity.Magnitude
    local ang = part.AssemblyAngularVelocity.Magnitude
    return vel + ang * CONFIG.AngularRadiusFactor
end

local function updateArmed(myRoot)
    local myPos = myRoot.Position
    for _, other in ipairs(Players:GetPlayers()) do
        if other ~= player and other.Character then
            local oRoot = other.Character:FindFirstChild("HumanoidRootPart")
            if oRoot and oRoot.Parent then
                local dist = (oRoot.Position - myPos).Magnitude
                if dist < CONFIG.ContactRadius then
                    armedUntil = math.max(armedUntil, os.clock() + CONFIG.ArmedDuration)
                elseif dist < CONFIG.DetectRadius then
                    if surfaceSpeed(oRoot) > CONFIG.ForeignSpeedThreshold then
                        armedUntil = math.max(armedUntil, os.clock() + CONFIG.ArmedDuration)
                    else
                        for _, part in ipairs(other.Character:GetChildren()) do
                            if part:IsA("BasePart") and part ~= oRoot and part.Parent then
                                if (part.Position - myPos).Magnitude < CONFIG.ContactRadius + 4 then
                                    if surfaceSpeed(part) > CONFIG.ForeignLimbSpeedThreshold then
                                        armedUntil = math.max(armedUntil, os.clock() + CONFIG.ArmedDuration)
                                        break
                                    end
                                end
                            end
                        end
                    end
                end
            end
        end
    end
end

local function clampVelocity(vel, capH, capU, capD)
    local horiz = Vector3.new(vel.X, 0, vel.Z)
    local mag = horiz.Magnitude
    if mag > capH and mag > 0 then
        horiz = horiz.Unit * capH
    end
    return Vector3.new(horiz.X, math.clamp(vel.Y, -capD, capU), horiz.Z)
end

local function clampAngular(ang, cap)
    local mag = ang.Magnitude
    if mag > cap and mag > 0 then
        return ang.Unit * cap
    end
    return ang
end

local function onHeartbeat()
    if not Runtime.alive or not CONFIG.Enabled then return end

    if CONFIG.GhostPlayers and (os.clock() - lastGhostSweep) >= CONFIG.GhostSweepInterval then
        lastGhostSweep = os.clock()
        sweepGhostPlayers()
    end

    local _, hum, root = getLocal()
    if not root or not root.Parent or not hum or hum.Health <= 0 then
        lastSafe = nil
        prevVel = nil
        armedUntil = 0
        return
    end
    if hum.Sit then
        -- seated physics (vehicles etc.) is legitimately fast; just resync
        lastSafe = {cframe = root.CFrame, vel = root.AssemblyLinearVelocity, ang = root.AssemblyAngularVelocity}
        prevVel = root.AssemblyLinearVelocity
        return
    end

    updateArmed(root)
    local armed = os.clock() <= armedUntil

    local vel = root.AssemblyLinearVelocity
    local ang = root.AssemblyAngularVelocity
    local horizSpeed = Vector3.new(vel.X, 0, vel.Z).Magnitude
    local angSpeed = ang.Magnitude
    local delta = prevVel and (vel - prevVel).Magnitude or 0

    local capH = armed and CONFIG.ArmedHorizontalSpeed or CONFIG.MaxHorizontalSpeed
    local capU = armed and CONFIG.ArmedUpSpeed or CONFIG.MaxUpSpeed
    local capD = armed and CONFIG.ArmedDownSpeed or CONFIG.MaxDownSpeed
    local capA = armed and CONFIG.ArmedAngularSpeed or CONFIG.MaxAngularSpeed

    local kind = nil
    if horizSpeed > capH then
        kind = "horizontal"
    elseif vel.Y > capU then
        kind = "up"
    elseif vel.Y < -capD then
        kind = "down"
    elseif angSpeed > capA then
        kind = "spin"
    elseif armed and delta > CONFIG.ArmedSpikeDelta then
        kind = "armed-delta"
    elseif delta > CONFIG.HardSpikeDelta then
        kind = "delta"
    end

    if kind and lastSafe then
        stats.blocks = stats.blocks + 1
        stats.lastBlockAt = os.clock()
        stats.lastBlockKind = kind
        stats.lastBlockVel = vel

        local safeVel = clampVelocity(lastSafe.vel, capH, capU, capD)
        root.AssemblyLinearVelocity = safeVel
        root.AssemblyAngularVelocity = clampAngular(lastSafe.ang, capA)
        -- take back the displacement this frame already made; 1 frame at
        -- fling speed is a teleport otherwise
        root.CFrame = lastSafe.cframe
        prevVel = safeVel
        -- lastSafe deliberately not updated: stay anchored to the safe frame
        -- while the contact/fling input persists

        if CONFIG.Verbose and (os.clock() - stats.lastWarnAt) > 1 then
            stats.lastWarnAt = os.clock()
            warn(string.format("[AntiFling] blocked %s spike vel=%s armed=%s blocks=%d",
                kind, tostring(vel), tostring(armed), stats.blocks))
        end
        return
    end

    -- normal frame: becomes the safe anchor (also resyncs after a legit
    -- game/own-script teleport, since a pure CFrame move has no spike)
    lastSafe = {cframe = root.CFrame, vel = vel, ang = ang}
    prevVel = vel
end

local function shutdown()
    if not Runtime.alive then return end
    Runtime.alive = false
    restoreGhosted()
    for _, conn in ipairs(Runtime.connections) do
        pcall(function() conn:Disconnect() end)
    end
    Runtime.connections = {}
    if G.AntiFling and G.AntiFling.shutdown == shutdown then
        G.AntiFling = nil
    end
    if G.__AntiFlingShutdown == shutdown then
        G.__AntiFlingShutdown = nil
    end
end

local API = {
    config = CONFIG,
    shutdown = shutdown,
    enabled = function() return CONFIG.Enabled end,
    toggle = function(force)
        if force ~= nil then
            CONFIG.Enabled = force and true or false
        else
            CONFIG.Enabled = not CONFIG.Enabled
        end
        lastSafe = nil
        prevVel = nil
        if not CONFIG.Enabled then restoreGhosted() end
        print("[AntiFling] " .. (CONFIG.Enabled and "ON" or "OFF"))
        return CONFIG.Enabled
    end,
    setGhost = function(on)
        CONFIG.GhostPlayers = on and true or false
        if CONFIG.GhostPlayers and CONFIG.Enabled then
            sweepGhostPlayers()
        else
            restoreGhosted()
        end
        print("[AntiFling] player ghost " .. (CONFIG.GhostPlayers and "ON" or "OFF"))
        return CONFIG.GhostPlayers
    end,
    stats = function()
        return string.format(
            "enabled=%s blocks=%d lastKind=%s lastBlockVel=%s armed=%s ghost=%s ghostedParts=%d",
            tostring(CONFIG.Enabled), stats.blocks, stats.lastBlockKind,
            tostring(stats.lastBlockVel), tostring(os.clock() <= armedUntil),
            tostring(CONFIG.GhostPlayers and CONFIG.Enabled), ghostedCount())
    end,
    -- injects a fake fling spike into your own root; the next heartbeat
    -- should roll it back and bump the block counter
    selfTest = function()
        local _, _, root = getLocal()
        if not root then print("[AntiFling] self-test: no character"); return end
        print("[AntiFling] self-test: injecting 600 stud/s spike, watching for rollback")
        root.AssemblyLinearVelocity = Vector3.new(600, 250, 0)
        root.AssemblyAngularVelocity = Vector3.new(0, 40, 0)
    end,
}

G.__AntiFlingShutdown = shutdown
G.AntiFling = API

trackConn(RunService.Heartbeat:Connect(onHeartbeat))

trackConn(UserInputService.InputBegan:Connect(function(input, gameProcessed)
    if gameProcessed then return end
    if input.KeyCode == CONFIG.ToggleKey then
        API.toggle()
    end
end))

trackConn(player.CharacterAdded:Connect(function()
    cached.char, cached.hum, cached.root = nil, nil, nil
    lastSafe = nil
    prevVel = nil
    armedUntil = 0
end))

-- live-reload (Real MCP) teardown, when running under it
local liveState = nil
pcall(function() liveState = STATE end)
if type(liveState) == "table" then
    liveState.onCleanup(shutdown)
end

sweepGhostPlayers()
print("[AntiFling] loaded - spikes blocked, players ghosted, world physics untouched | F9 toggle | getgenv().AntiFling.stats()")

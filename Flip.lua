-- Flip - replaces the Spacebar jump with a frontflip or backflip.
-- Compact draggable bar: FRONT / BACK mode, FLIP button, K hides/shows it.
-- Re-executing shuts the previous copy down cleanly (unbinds Space, removes UI).
-- Load: loadstring(game:HttpGet("https://raw.githubusercontent.com/PinkWards/my-scripts/main/Flip.lua"))()

local CONFIG = {
    Enabled = true,
    Mode = "Backflip",          -- "Backflip" or "Frontflip"
    FlipDuration = 0.5,         -- seconds for the full 360-degree rotation
    Cooldown = 0.15,            -- pause after a flip so spam never stacks rotations
    JumpKey = Enum.KeyCode.Space,
    ToggleGuiKey = Enum.KeyCode.K,
    GuiEnabled = true,
}

local Players = game:GetService("Players")
local ContextActionService = game:GetService("ContextActionService")
local UserInputService = game:GetService("UserInputService")
local RunService = game:GetService("RunService")

local localPlayer = Players.LocalPlayer
if not localPlayer then
    return
end

local G = getgenv()
if type(G.__FlipShutdown) == "function" then
    pcall(G.__FlipShutdown)
end

local Runtime = {
    alive = true,
    flipping = false,
    lastFlipEnd = 0,
    spaceHeld = false,
    connections = {},
    screenGui = nil,
    refreshMode = nil,
}

local function track(conn)
    if conn then table.insert(Runtime.connections, conn) end
    return conn
end

local ACTION_NAME = "FlipSpaceJump"

local function getCharacterParts()
    local character = localPlayer.Character
    if not character then return nil end
    local humanoid = character:FindFirstChildOfClass("Humanoid")
    local hrp = character:FindFirstChild("HumanoidRootPart")
    if not humanoid or not hrp then return nil end
    return character, humanoid, hrp
end

-- FallAnim carries root motion that twists the torso back relative to the
-- root, which cancels the spin visually from the apex onward. Stop it while
-- the flip runs so the rig stays rigid to the rotated root.
local function stopFallAnim(animator)
    if not animator then return end
    for _, track in ipairs(animator:GetPlayingAnimationTracks()) do
        if track.Name == "FallAnim" then
            pcall(function() track:Stop(0) end)
        end
    end
end

-- The original flip spun the character in the default sit pose. Play that
-- same pose as a track on top of the spin instead of setting Humanoid.Sit,
-- which Seated-locked the character after landing and on balloon jumps.
local function getSitAnimation(character)
    local animate = character:FindFirstChild("Animate")
    local sit = animate and animate:FindFirstChild("sit")
    local anim = sit and sit:FindFirstChild("SitAnim")
    if anim and anim:IsA("Animation") then
        return anim
    end
    return nil
end

local function stopOtherTracks(animator, keep)
    if not animator then return end
    for _, track in ipairs(animator:GetPlayingAnimationTracks()) do
        if track ~= keep then
            pcall(function() track:Stop(0) end)
        end
    end
end

-- Full 360-degree rotation around the root's X axis. The root CFrame is
-- rewritten to an absolute orientation every frame (base yaw * pitch) rather
-- than stepped, because the Humanoid's uprighting cancels incremental pitch
-- between frames. Writing absolute keeps the rendered orientation exact and
-- preserves Position and velocity, so gravity and balloon momentum carry
-- through normally. No PlatformStand and no Sit: the jump animation keeps
-- playing and the Humanoid state machine stays live the whole time.
local function doFlip(direction)
    if not CONFIG.Enabled or Runtime.flipping or not Runtime.alive then return end
    if os.clock() - Runtime.lastFlipEnd < CONFIG.Cooldown then return end
    local _, humanoid, hrp = getCharacterParts()
    if not humanoid or not hrp then return end
    if humanoid.Health <= 0 or humanoid:GetState() == Enum.HumanoidStateType.Dead then return end
    if humanoid.Sit or humanoid.PlatformStand then return end

    Runtime.flipping = true
    local sign = (direction == "Frontflip") and -1 or 1
    local total = math.pi * 2
    local rate = total / math.max(CONFIG.FlipDuration, 0.1)
    local angle = 0
    local lastAt = os.clock()
    local oldAutoRotate = humanoid.AutoRotate
    local animator = humanoid:FindFirstChildOfClass("Animator")
    local character = localPlayer.Character
    local sitTrack = nil

    local base = hrp.CFrame
    local flat = Vector3.new(base.LookVector.X, 0, base.LookVector.Z)
    if flat.Magnitude < 0.001 then flat = Vector3.new(0, 0, -1) end
    local yaw = CFrame.lookAt(Vector3.zero, flat.Unit)

    pcall(function()
        humanoid.AutoRotate = false
        humanoid:ChangeState(Enum.HumanoidStateType.Jumping)

        if animator and character then
            local sitAnim = getSitAnimation(character)
            if sitAnim then
                sitTrack = animator:LoadAnimation(sitAnim)
                sitTrack.Priority = Enum.AnimationPriority.Action
                sitTrack.Looped = true
                sitTrack:Play(0, 1, 1)
            end
        end

        -- Hold FallAnim off from launch until touchdown. It can restart at any
        -- point in the descent; once it plays, its root motion twists the torso
        -- off the root, so the stop has to stay live past the last rotation frame.
        local spinStart = os.clock()
        local landed = false
        while not landed and Runtime.alive and humanoid.Parent and hrp.Parent
            and humanoid.Health > 0 and os.clock() - spinStart < 6 do
            local now = os.clock()
            local dt = math.clamp(now - lastAt, 0, 0.1)
            lastAt = now
            local step = math.min(total - angle, rate * dt)
            if step > 0 then
                angle = angle + step
                hrp.CFrame = CFrame.new(hrp.Position) * (yaw * CFrame.Angles(sign * angle, 0, 0))
            end
            if sitTrack then
                if sitTrack.IsPlaying then
                    stopOtherTracks(animator, sitTrack)
                else
                    pcall(function() sitTrack:Play(0, 1, 1) end)
                end
            else
                stopFallAnim(animator)
            end
            local state = humanoid:GetState()
            if angle >= total and humanoid.FloorMaterial ~= Enum.Material.Air
                and state ~= Enum.HumanoidStateType.Jumping
                and state ~= Enum.HumanoidStateType.Freefall then
                landed = true
            end
            RunService.RenderStepped:Wait()
        end
    end)

    -- Normal completion ends at yaw * 2pi (same as yaw). Aborted mid-flip
    -- (unload, death, respawn) also snaps upright so the rig is never left tilted.
    if hrp.Parent then
        pcall(function()
            hrp.CFrame = CFrame.new(hrp.Position) * yaw
        end)
    end
    if sitTrack then
        pcall(function() sitTrack:Stop(0) end)
    end
    if humanoid.Parent then
        pcall(function() humanoid.AutoRotate = oldAutoRotate end)
    end
    -- FallAnim is not replayed after the spin: its root motion is what unwinds
    -- the torso, and Animate brings fresh locomotion tracks once on the ground.
    Runtime.flipping = false
    Runtime.lastFlipEnd = os.clock()
end

local function triggerFlip()
    if Runtime.flipping then return end
    if os.clock() - Runtime.lastFlipEnd < CONFIG.Cooldown then return end
    task.spawn(doFlip, CONFIG.Mode)
end

-- High-priority CAS bind sinks the default Space jump; when the flip runs,
-- its own ChangeState("Jumping") is the only jump animation that plays.
-- Holding Space keeps spaceHeld set, and the RenderStepped watcher below
-- re-triggers on every touchdown so hold-jump chains flips like vanilla jump.
local function onSpaceAction(actionName, inputState, inputObject)
    if UserInputService:GetFocusedTextBox() then
        Runtime.spaceHeld = false
        return Enum.ContextActionResult.Pass
    end
    if not CONFIG.Enabled then
        Runtime.spaceHeld = false
        return Enum.ContextActionResult.Pass
    end
    if inputState == Enum.UserInputState.Begin then
        Runtime.spaceHeld = true
        triggerFlip()
    else
        Runtime.spaceHeld = false
    end
    return Enum.ContextActionResult.Sink
end

local function holdJumpStep()
    if not Runtime.spaceHeld or not CONFIG.Enabled or Runtime.flipping then return end
    if os.clock() - Runtime.lastFlipEnd < CONFIG.Cooldown then return end
    local _, humanoid, hrp = getCharacterParts()
    if not humanoid or not hrp then return end
    if humanoid.Health <= 0 then return end
    if humanoid:GetState() ~= Enum.HumanoidStateType.Running then return end
    if humanoid.FloorMaterial == Enum.Material.Air then return end
    if humanoid.Sit or humanoid.PlatformStand then return end
    triggerFlip()
end

track(RunService.RenderStepped:Connect(holdJumpStep))

local function bindSpace()
    ContextActionService:BindActionAtPriority(
        ACTION_NAME,
        onSpaceAction,
        false,
        Enum.ContextActionPriority.High.Value,
        CONFIG.JumpKey
    )
end

local function unbindSpace()
    pcall(function()
        ContextActionService:UnbindAction(ACTION_NAME)
    end)
end

local function buildGui()
    local existing = localPlayer:FindFirstChild("PlayerGui")
        and localPlayer.PlayerGui:FindFirstChild("FlipUI")
    if existing then
        existing:Destroy()
    end

    local colors = {
        base = Color3.fromRGB(11, 11, 13),
        outline = Color3.fromRGB(255, 255, 255),
        text = Color3.fromRGB(236, 236, 240),
        muted = Color3.fromRGB(128, 128, 136),
        activeBg = Color3.fromRGB(240, 240, 243),
        activeText = Color3.fromRGB(10, 10, 12),
    }

    local panelWidth = 156
    local panelHeight = 28

    local screenGui = Instance.new("ScreenGui")
    screenGui.Name = "FlipUI"
    screenGui.Parent = localPlayer:WaitForChild("PlayerGui")
    screenGui.ResetOnSpawn = false
    screenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
    screenGui.DisplayOrder = 999999999
    Runtime.screenGui = screenGui

    local bar = Instance.new("Frame")
    bar.Name = "FlipBar"
    bar.Size = UDim2.new(0, panelWidth, 0, panelHeight)
    bar.Position = UDim2.new(0.5, -panelWidth / 2, 0, 44)
    bar.BackgroundColor3 = colors.base
    bar.BackgroundTransparency = 0.08
    bar.BorderSizePixel = 0
    bar.Active = true
    bar.Parent = screenGui

    local barCorner = Instance.new("UICorner")
    barCorner.CornerRadius = UDim.new(0, 4)
    barCorner.Parent = bar

    local barStroke = Instance.new("UIStroke")
    barStroke.Color = colors.outline
    barStroke.Transparency = 0.84
    barStroke.Thickness = 1
    barStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
    barStroke.Parent = bar

    local padding = Instance.new("UIPadding")
    padding.PaddingLeft = UDim.new(0, 4)
    padding.PaddingRight = UDim.new(0, 4)
    padding.PaddingTop = UDim.new(0, 3)
    padding.PaddingBottom = UDim.new(0, 3)
    padding.Parent = bar

    local layout = Instance.new("UIListLayout")
    layout.FillDirection = Enum.FillDirection.Horizontal
    layout.SortOrder = Enum.SortOrder.LayoutOrder
    layout.VerticalAlignment = Enum.VerticalAlignment.Center
    layout.Padding = UDim.new(0, 3)
    layout.Parent = bar

    -- Tiny 2-column grip on the left; the whole bar is also draggable.
    local grip = Instance.new("Frame")
    grip.Name = "Grip"
    grip.LayoutOrder = 1
    grip.Size = UDim2.new(0, 6, 0, 22)
    grip.BackgroundTransparency = 1
    grip.Parent = bar
    for col = 0, 1 do
        for row = 0, 2 do
            local dot = Instance.new("Frame")
            dot.Name = "Dot"
            dot.Size = UDim2.new(0, 2, 0, 2)
            dot.Position = UDim2.new(0, col * 4, 0, 3 + row * 6)
            dot.BackgroundColor3 = colors.muted
            dot.BackgroundTransparency = 0.35
            dot.BorderSizePixel = 0
            dot.Parent = grip
        end
    end

    local modeButtons = {}
    local hovered = {}

    local function styleModeButton(button, isActive)
        if isActive then
            button.BackgroundTransparency = 0
            button.BackgroundColor3 = colors.activeBg
            button.TextColor3 = colors.activeText
        elseif hovered[button] then
            button.BackgroundTransparency = 0.88
            button.BackgroundColor3 = colors.outline
            button.TextColor3 = colors.text
        else
            button.BackgroundTransparency = 1
            button.TextColor3 = colors.muted
        end
    end

    local function makeModeButton(name, text, order, width, modeValue)
        local button = Instance.new("TextButton")
        button.Name = name
        button.LayoutOrder = order
        button.Size = UDim2.new(0, width, 0, 22)
        button.BackgroundTransparency = 1
        button.BorderSizePixel = 0
        button.Text = text
        button.TextColor3 = colors.muted
        button.TextSize = 10
        button.Font = Enum.Font.RobotoMono
        button.AutoButtonColor = false
        button.Parent = bar

        local corner = Instance.new("UICorner")
        corner.CornerRadius = UDim.new(0, 3)
        corner.Parent = button

        track(button.MouseButton1Click:Connect(function()
            CONFIG.Mode = modeValue
            if Runtime.refreshMode then Runtime.refreshMode() end
        end))
        track(button.MouseEnter:Connect(function()
            hovered[button] = true
            styleModeButton(button, CONFIG.Mode == modeValue)
        end))
        track(button.MouseLeave:Connect(function()
            hovered[button] = nil
            styleModeButton(button, CONFIG.Mode == modeValue)
        end))

        modeButtons[modeValue] = button
        return button
    end

    makeModeButton("FrontflipButton", "FRONT", 2, 42, "Frontflip")
    makeModeButton("BackflipButton", "BACK", 3, 40, "Backflip")

    local actionButton = Instance.new("TextButton")
    actionButton.Name = "FlipNowButton"
    actionButton.LayoutOrder = 4
    actionButton.Size = UDim2.new(0, 38, 0, 22)
    actionButton.BackgroundTransparency = 1
    actionButton.BorderSizePixel = 0
    actionButton.Text = "FLIP"
    actionButton.TextColor3 = colors.text
    actionButton.TextSize = 10
    actionButton.Font = Enum.Font.RobotoMono
    actionButton.AutoButtonColor = false
    actionButton.Parent = bar

    local actionCorner = Instance.new("UICorner")
    actionCorner.CornerRadius = UDim.new(0, 3)
    actionCorner.Parent = actionButton

    local actionHovered = false
    local function styleActionButton()
        if actionHovered then
            actionButton.BackgroundTransparency = 0.88
            actionButton.BackgroundColor3 = colors.outline
        else
            actionButton.BackgroundTransparency = 1
        end
    end
    track(actionButton.MouseButton1Click:Connect(function()
        triggerFlip()
    end))
    track(actionButton.MouseEnter:Connect(function()
        actionHovered = true
        styleActionButton()
    end))
    track(actionButton.MouseLeave:Connect(function()
        actionHovered = false
        styleActionButton()
    end))

    local hideHint = Instance.new("TextLabel")
    hideHint.Name = "HideHint"
    hideHint.LayoutOrder = 5
    hideHint.Size = UDim2.new(0, 8, 0, 22)
    hideHint.BackgroundTransparency = 1
    hideHint.Text = "K"
    hideHint.TextColor3 = colors.muted
    hideHint.TextTransparency = 0.25
    hideHint.TextSize = 9
    hideHint.Font = Enum.Font.RobotoMono
    hideHint.Parent = bar

    Runtime.refreshMode = function()
        for value, button in pairs(modeButtons) do
            styleModeButton(button, CONFIG.Mode == value)
        end
    end
    Runtime.refreshMode()

    local isDragging = false
    local dragStart, startPos

    track(bar.InputBegan:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1
            or input.UserInputType == Enum.UserInputType.Touch then
            isDragging = true
            dragStart = input.Position
            startPos = bar.AbsolutePosition
        end
    end))

    track(UserInputService.InputChanged:Connect(function(input)
        if isDragging and (input.UserInputType == Enum.UserInputType.MouseMovement
            or input.UserInputType == Enum.UserInputType.Touch) then
            local delta = input.Position - dragStart
            bar.Position = UDim2.fromOffset(startPos.X + delta.X, startPos.Y + delta.Y)
        end
    end))

    track(UserInputService.InputEnded:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1
            or input.UserInputType == Enum.UserInputType.Touch then
            isDragging = false
        end
    end))

    return screenGui
end

local function toggleGui()
    if Runtime.screenGui and Runtime.screenGui.Parent then
        Runtime.screenGui.Enabled = not Runtime.screenGui.Enabled
    end
end

if CONFIG.GuiEnabled then
    buildGui()
end

track(UserInputService.InputBegan:Connect(function(input, gameProcessedEvent)
    if gameProcessedEvent then return end
    if input.KeyCode == CONFIG.ToggleGuiKey then
        toggleGui()
    end
end))

bindSpace()

local function shutdown()
    if not Runtime.alive then return end
    Runtime.alive = false
    Runtime.spaceHeld = false
    unbindSpace()
    for _, conn in ipairs(Runtime.connections) do
        pcall(function() conn:Disconnect() end)
    end
    Runtime.connections = {}
    if Runtime.screenGui then
        pcall(function() Runtime.screenGui:Destroy() end)
        Runtime.screenGui = nil
    end
    if G.Flip and G.Flip.shutdown == shutdown then
        G.Flip = nil
    end
    if G.__FlipShutdown == shutdown then
        G.__FlipShutdown = nil
    end
end

local API = {
    config = CONFIG,
    shutdown = shutdown,
    enabled = function() return CONFIG.Enabled end,
    mode = function() return CONFIG.Mode end,
    setMode = function(mode)
        if mode == "Frontflip" or mode == "Backflip" then
            CONFIG.Mode = mode
            if Runtime.refreshMode then Runtime.refreshMode() end
        end
        return CONFIG.Mode
    end,
    flip = triggerFlip,
    toggleGui = toggleGui,
    setEnabled = function(on)
        CONFIG.Enabled = on and true or false
        if not CONFIG.Enabled then
            Runtime.spaceHeld = false
        end
        if CONFIG.Enabled then
            bindSpace()
        else
            unbindSpace()
        end
        return CONFIG.Enabled
    end,
}

G.Flip = API
G.__FlipShutdown = shutdown

print("[Flip] loaded - Space = " .. CONFIG.Mode .. " | K hides GUI | getgenv().Flip.setMode('Frontflip'/'Backflip')")

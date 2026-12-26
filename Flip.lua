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

-- Full 360-degree rotation around the root's X axis. AlignOrientation spins
-- the root while the Humanoid stays in normal Jumping/Freefall, so default
-- animations keep playing (PlatformStand left the character stiff, and Sit
-- froze balloon jumps mid-air). Direct CFrame writes get corrected by the
-- Humanoid to ~9 deg, so the aligner is doing the actual work here.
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

    local look = hrp.CFrame.LookVector
    local flat = Vector3.new(look.X, 0, look.Z)
    if flat.Magnitude < 0.001 then flat = Vector3.new(0, 0, -1) end
    local yaw = CFrame.lookAt(Vector3.zero, flat.Unit)

    local anchor = Instance.new("Attachment")
    anchor.Name = "FlipAnchor"
    anchor.Parent = hrp

    local align = Instance.new("AlignOrientation")
    align.Name = "FlipAlign"
    align.Mode = Enum.OrientationAlignmentMode.OneAttachment
    align.Attachment0 = anchor
    align.RigidityEnabled = true
    align.Responsiveness = 200
    align.MaxTorque = math.huge
    align.MaxAngularVelocity = math.huge
    align.Parent = hrp

    pcall(function()
        humanoid.AutoRotate = false
        humanoid:ChangeState(Enum.HumanoidStateType.Jumping)

        while angle < total and Runtime.alive and humanoid.Parent and hrp.Parent
            and humanoid.Health > 0 do
            local now = os.clock()
            local dt = math.clamp(now - lastAt, 0, 0.1)
            lastAt = now
            local step = math.min(total - angle, rate * dt)
            if step > 0 then
                angle = angle + step
                align.CFrame = yaw * CFrame.Angles(sign * angle, 0, 0)
            end
            RunService.RenderStepped:Wait()
        end
    end)

    -- Aborted mid-flip (unload, death, respawn): aim upright for a couple of
    -- frames before the aligner is removed so the rig is never left tilted.
    if angle < total and hrp.Parent and align.Parent then
        pcall(function()
            align.CFrame = yaw
            RunService.RenderStepped:Wait()
            RunService.RenderStepped:Wait()
        end)
    end

    align.Enabled = false
    if align.Parent then align:Destroy() end
    if anchor.Parent then anchor:Destroy() end
    if humanoid.Parent then
        pcall(function() humanoid.AutoRotate = oldAutoRotate end)
    end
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
local function onSpaceAction(actionName, inputState, inputObject)
    if UserInputService:GetFocusedTextBox() then
        return Enum.ContextActionResult.Pass
    end
    if not CONFIG.Enabled then
        return Enum.ContextActionResult.Pass
    end
    if inputState == Enum.UserInputState.Begin then
        triggerFlip()
    end
    return Enum.ContextActionResult.Sink
end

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

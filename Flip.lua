-- Flip - replaces the Spacebar jump with a frontflip or backflip.
-- Small draggable GUI toggles Frontflip / Backflip. K hides/shows the GUI.
-- Re-executing shuts the previous copy down cleanly (unbinds Space, removes UI).
-- Load: loadstring(game:HttpGet("https://raw.githubusercontent.com/PinkWards/my-scripts/main/Flip.lua"))()

local CONFIG = {
    Enabled = true,
    Mode = "Backflip",          -- "Backflip" or "Frontflip"
    FlipDuration = 0.5,         -- seconds for the full 360-degree rotation
    JumpKey = Enum.KeyCode.Space,
    ToggleGuiKey = Enum.KeyCode.K,
    GuiEnabled = true,
}

local Players = game:GetService("Players")
local ContextActionService = game:GetService("ContextActionService")
local UserInputService = game:GetService("UserInputService")
local TweenService = game:GetService("TweenService")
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

-- Full 360-degree rotation around the root's X axis. Sit holds the rig still
-- while the root CFrame turns; the original 360 delayed writes are replaced
-- by one frame-paced loop so no tick is lost on lag and the cleanup always
-- unsits the humanoid.
local function doFlip(direction)
    if not CONFIG.Enabled or Runtime.flipping or not Runtime.alive then return end
    local _, humanoid, hrp = getCharacterParts()
    if not humanoid or not hrp then return end
    if humanoid.Health <= 0 or humanoid:GetState() == Enum.HumanoidStateType.Dead then return end
    if humanoid.Sit then return end -- already seated in a chair/vehicle

    Runtime.flipping = true
    local sat = false
    pcall(function()
        humanoid:ChangeState(Enum.HumanoidStateType.Jumping)
        task.wait()
        if not Runtime.alive or not humanoid.Parent or not hrp.Parent then return end
        if humanoid.Health <= 0 or humanoid:GetState() == Enum.HumanoidStateType.Dead then return end

        humanoid.Sit = true
        sat = true

        local sign = (direction == "Frontflip") and -1 or 1
        local total = math.pi * 2
        local rate = total / math.max(CONFIG.FlipDuration, 0.1)
        local remaining = total
        local lastAt = os.clock()

        while remaining > 0 and Runtime.alive and humanoid.Parent and hrp.Parent
            and humanoid.Health > 0 do
            local now = os.clock()
            local dt = math.clamp(now - lastAt, 0, 0.1)
            lastAt = now
            local step = math.min(remaining, rate * dt)
            remaining = remaining - step
            humanoid.Sit = true
            hrp.CFrame = hrp.CFrame * CFrame.Angles(sign * step, 0, 0)
            RunService.RenderStepped:Wait()
        end
        task.wait(0.05)
    end)

    if sat and humanoid and humanoid.Parent then
        pcall(function() humanoid.Sit = false end)
    end
    Runtime.flipping = false
end

local function triggerFlip()
    if Runtime.flipping then return end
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
        base = Color3.fromHex("181825"),
        mantle = Color3.fromHex("13131a"),
        outline = Color3.fromHex("1e1e2e"),
        text = Color3.fromHex("cdd6f4"),
        surface0 = Color3.fromHex("313244"),
        subtext1 = Color3.fromRGB(186, 194, 222),
        overlay2 = Color3.fromRGB(108, 112, 134),
        red = Color3.fromRGB(243, 139, 168),
        green = Color3.fromRGB(166, 227, 161),
    }

    local isCollapsed = false
    local expandedHeight = 178

    local screenGui = Instance.new("ScreenGui")
    screenGui.Name = "FlipUI"
    screenGui.Parent = localPlayer:WaitForChild("PlayerGui")
    screenGui.ResetOnSpawn = false
    screenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
    screenGui.DisplayOrder = 999999999
    Runtime.screenGui = screenGui

    local mainFrame = Instance.new("Frame")
    mainFrame.Name = "MainFrame"
    mainFrame.Size = UDim2.new(0, 220, 0, expandedHeight)
    mainFrame.Position = UDim2.new(0.5, -110, 0.5, -89)
    mainFrame.BackgroundColor3 = colors.base
    mainFrame.BorderSizePixel = 0
    mainFrame.ClipsDescendants = true
    mainFrame.Parent = screenGui

    local mainCorner = Instance.new("UICorner")
    mainCorner.CornerRadius = UDim.new(0, 10)
    mainCorner.Parent = mainFrame

    local mainStroke = Instance.new("UIStroke")
    mainStroke.Color = colors.outline
    mainStroke.Thickness = 2
    mainStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
    mainStroke.Parent = mainFrame

    local titleBarFrame = Instance.new("Frame")
    titleBarFrame.Name = "TitleBarFrame"
    titleBarFrame.Size = UDim2.new(1, 0, 0, 35)
    titleBarFrame.BackgroundColor3 = colors.mantle
    titleBarFrame.BorderSizePixel = 0
    titleBarFrame.Active = true
    titleBarFrame.ClipsDescendants = true
    titleBarFrame.Parent = mainFrame

    local titleBarCorner = Instance.new("UICorner")
    titleBarCorner.CornerRadius = UDim.new(0, 10)
    titleBarCorner.Parent = titleBarFrame

    local bottomCornerRectifier = Instance.new("Frame")
    bottomCornerRectifier.Name = "BottomCornerRectifier"
    bottomCornerRectifier.Parent = titleBarFrame
    bottomCornerRectifier.BackgroundColor3 = colors.mantle
    bottomCornerRectifier.BorderSizePixel = 0
    bottomCornerRectifier.ZIndex = 2
    bottomCornerRectifier.Size = UDim2.new(1, 0, 0.5, 0)
    bottomCornerRectifier.Position = UDim2.new(0, 0, 0.5, 0)

    local titleLabel = Instance.new("TextLabel")
    titleLabel.Name = "TitleLabel"
    titleLabel.Size = UDim2.new(1, -45, 1, 0)
    titleLabel.Position = UDim2.new(0, 12, 0, 0)
    titleLabel.BackgroundTransparency = 1
    titleLabel.Text = "Flip"
    titleLabel.TextColor3 = colors.text
    titleLabel.Font = Enum.Font.GothamBold
    titleLabel.TextSize = 22
    titleLabel.TextXAlignment = Enum.TextXAlignment.Left
    titleLabel.ZIndex = 3
    titleLabel.Parent = titleBarFrame

    local collapseButton = Instance.new("TextButton")
    collapseButton.Name = "CollapseButton"
    collapseButton.Size = UDim2.new(0, 22, 0, 22)
    collapseButton.Position = UDim2.new(1, -28, 0.5, -11)
    collapseButton.BackgroundTransparency = 1
    collapseButton.Text = "-"
    collapseButton.TextColor3 = colors.subtext1
    collapseButton.Font = Enum.Font.GothamBold
    collapseButton.TextSize = 20
    collapseButton.ZIndex = 3
    collapseButton.Parent = titleBarFrame

    local divider = Instance.new("Frame")
    divider.Name = "DividerLine"
    divider.Parent = mainFrame
    divider.BackgroundColor3 = colors.outline
    divider.BorderSizePixel = 0
    divider.Size = UDim2.new(1, 0, 0, 2)
    divider.Position = UDim2.new(0, 0, 0, 35)
    divider.ZIndex = 2

    local content = Instance.new("Frame")
    content.Name = "Content"
    content.Position = UDim2.new(0, 10, 0, 45)
    content.Size = UDim2.new(1, -20, 0, expandedHeight - 55)
    content.BackgroundTransparency = 1
    content.Parent = mainFrame

    local modeRow = Instance.new("Frame")
    modeRow.Name = "ModeRow"
    modeRow.Size = UDim2.new(1, 0, 0, 34)
    modeRow.BackgroundTransparency = 1
    modeRow.Parent = content

    local modeLayout = Instance.new("UIListLayout")
    modeLayout.FillDirection = Enum.FillDirection.Horizontal
    modeLayout.SortOrder = Enum.SortOrder.LayoutOrder
    modeLayout.Padding = UDim.new(0, 8)
    modeLayout.Parent = modeRow

    local function makeModeButton(name, text, order, modeValue)
        local button = Instance.new("TextButton")
        button.Name = name
        button.LayoutOrder = order
        button.Size = UDim2.new(0.5, -4, 1, 0)
        button.BackgroundColor3 = colors.surface0
        button.Text = text
        button.TextColor3 = colors.text
        button.TextSize = 15
        button.Font = Enum.Font.GothamBold
        button.AutoButtonColor = false
        button.Parent = modeRow

        local corner = Instance.new("UICorner")
        corner.CornerRadius = UDim.new(0, 8)
        corner.Parent = button

        track(button.MouseButton1Click:Connect(function()
            CONFIG.Mode = modeValue
            if Runtime.refreshMode then Runtime.refreshMode() end
        end))
        track(button.MouseEnter:Connect(function()
            if CONFIG.Mode ~= modeValue then
                TweenService:Create(button, TweenInfo.new(0.15), {BackgroundColor3 = colors.overlay2}):Play()
            end
        end))
        track(button.MouseLeave:Connect(function()
            if CONFIG.Mode ~= modeValue then
                TweenService:Create(button, TweenInfo.new(0.15), {BackgroundColor3 = colors.surface0}):Play()
            end
        end))
        return button
    end

    local frontButton = makeModeButton("FrontflipButton", "Frontflip", 1, "Frontflip")
    local backButton = makeModeButton("BackflipButton", "Backflip", 2, "Backflip")

    local hintLabel = Instance.new("TextLabel")
    hintLabel.Name = "HintLabel"
    hintLabel.Size = UDim2.new(1, 0, 0, 22)
    hintLabel.Position = UDim2.new(0, 0, 0, 44)
    hintLabel.BackgroundTransparency = 1
    hintLabel.Text = "Space = selected flip   |   K = hide GUI"
    hintLabel.TextColor3 = colors.subtext1
    hintLabel.Font = Enum.Font.Gotham
    hintLabel.TextSize = 12
    hintLabel.TextXAlignment = Enum.TextXAlignment.Left
    hintLabel.Parent = content

    local actionButton = Instance.new("TextButton")
    actionButton.Name = "FlipNowButton"
    actionButton.Size = UDim2.new(1, 0, 0, 30)
    actionButton.Position = UDim2.new(0, 0, 0, 74)
    actionButton.BackgroundColor3 = colors.surface0
    actionButton.Text = "Flip now"
    actionButton.TextColor3 = colors.text
    actionButton.TextSize = 15
    actionButton.Font = Enum.Font.Gotham
    actionButton.AutoButtonColor = false
    actionButton.Parent = content

    local actionCorner = Instance.new("UICorner")
    actionCorner.CornerRadius = UDim.new(0, 8)
    actionCorner.Parent = actionButton

    track(actionButton.MouseButton1Click:Connect(function()
        triggerFlip()
    end))
    track(actionButton.MouseEnter:Connect(function()
        TweenService:Create(actionButton, TweenInfo.new(0.15), {BackgroundColor3 = colors.overlay2}):Play()
    end))
    track(actionButton.MouseLeave:Connect(function()
        TweenService:Create(actionButton, TweenInfo.new(0.15), {BackgroundColor3 = colors.surface0}):Play()
    end))

    Runtime.refreshMode = function()
        local frontOn = CONFIG.Mode == "Frontflip"
        frontButton.BackgroundColor3 = frontOn and colors.green or colors.surface0
        frontButton.TextColor3 = frontOn and colors.mantle or colors.text
        backButton.BackgroundColor3 = (not frontOn) and colors.red or colors.surface0
        backButton.TextColor3 = (not frontOn) and colors.mantle or colors.text
        actionButton.Text = "Flip now (" .. CONFIG.Mode .. ")"
    end
    Runtime.refreshMode()

    local isDragging = false
    local dragStart, startPos

    track(titleBarFrame.InputBegan:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1
            or input.UserInputType == Enum.UserInputType.Touch then
            isDragging = true
            dragStart = input.Position
            startPos = mainFrame.AbsolutePosition
        end
    end))

    track(UserInputService.InputChanged:Connect(function(input)
        if isDragging and (input.UserInputType == Enum.UserInputType.MouseMovement
            or input.UserInputType == Enum.UserInputType.Touch) then
            local delta = input.Position - dragStart
            mainFrame.Position = UDim2.fromOffset(startPos.X + delta.X, startPos.Y + delta.Y)
        end
    end))

    track(UserInputService.InputEnded:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1
            or input.UserInputType == Enum.UserInputType.Touch then
            isDragging = false
        end
    end))

    local function toggleCollapse()
        isDragging = false
        isCollapsed = not isCollapsed
        local targetSize
        if isCollapsed then
            targetSize = UDim2.new(0, 220, 0, 35)
            divider.Visible = false
            content.Visible = false
            bottomCornerRectifier.Visible = false
            collapseButton.Text = "+"
        else
            targetSize = UDim2.new(0, 220, 0, expandedHeight)
            divider.Visible = true
            content.Visible = true
            bottomCornerRectifier.Visible = true
            collapseButton.Text = "-"
        end
        TweenService:Create(mainFrame, TweenInfo.new(0.25, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
            {Size = targetSize}):Play()
    end

    track(collapseButton.MouseButton1Click:Connect(toggleCollapse))
    track(collapseButton.MouseEnter:Connect(function()
        collapseButton.TextColor3 = colors.red
    end))
    track(collapseButton.MouseLeave:Connect(function()
        collapseButton.TextColor3 = colors.subtext1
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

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
    flipToken = nil,
    standOffset = 3.2,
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

-- Same mechanics as the original flip script: Jumping, one frame, Sit=true
-- (which puts the rig in the default sit pose and holds it upright relative to
-- the root), 360 degrees of root rotation over FlipDuration, then unsit.
-- Three corrections keep the flip from slipping or tripping on stairs, slopes
-- and uneven ground:
--   * Seated state must not kill horizontal motion: the launch momentum is
--     kept through the spin and restored on unsit, so a running flip carries
--     across the step or up the slope instead of stalling at its edge.
--   * The rotation is advanced on RenderStepped from the clock and accelerates
--     to finish before touchdown, so the seated pose is never still pitched
--     when the feet hit a step or slope.
--   * After the spin the root is held upright to the launch yaw until the feet
--     touch down.
-- Sit is cleared on every exit path so the character can never be left stuck.
local FULL_CIRCLE = math.pi * 2
local DOWN = Vector3.new(0, -1, 0)

local function doFlip(direction)
    if not CONFIG.Enabled or Runtime.flipping or not Runtime.alive then return end
    if os.clock() - Runtime.lastFlipEnd < CONFIG.Cooldown then return end
    local character = localPlayer.Character
    if not character then return end
    local humanoid = character:FindFirstChildOfClass("Humanoid")
    local hrp = character:FindFirstChild("HumanoidRootPart")
    if not humanoid or not hrp then return end
    if humanoid.Health <= 0 or humanoid:GetState() == Enum.HumanoidStateType.Dead then return end
    if humanoid.Sit then return end

    Runtime.flipping = true
    local token = {}
    Runtime.flipToken = token
    local sign = (direction == "Frontflip") and -1 or 1
    local sat = false
    local duration = math.max(CONFIG.FlipDuration, 0.1)

    local base = hrp.CFrame
    local flat = Vector3.new(base.LookVector.X, 0, base.LookVector.Z)
    if flat.Magnitude < 0.001 then
        flat = Vector3.new(0, 0, -1)
    end
    local yaw = CFrame.lookAt(Vector3.zero, flat.Unit)

    local castParams = RaycastParams.new()
    castParams.FilterType = Enum.RaycastFilterType.Exclude
    castParams.FilterDescendantsInstances = { character }

    -- Another player's character is not a static floor: its top moves, so
    -- predicting touchdown against it snaps the spin to the minimum window and
    -- pinning our root upright to it fights their motion. Treat those hits as
    -- air and let the full FlipDuration play out before settling.
    local function isDynamicFloor(hit)
        if not hit or not hit.Instance then return false end
        local model = hit.Instance:FindFirstAncestorOfClass("Model")
        while model do
            if model ~= character and model:FindFirstChildOfClass("Humanoid") then
                return true
            end
            model = model.Parent and model.Parent:FindFirstAncestorOfClass("Model")
        end
        return false
    end

    local startHit = workspace:Raycast(hrp.Position, DOWN * 14, castParams)
    if humanoid.FloorMaterial ~= Enum.Material.Air and startHit then
        Runtime.standOffset = hrp.Position.Y - startHit.Position.Y
    end
    local floorOffset = Runtime.standOffset

    pcall(function()
        humanoid:ChangeState(Enum.HumanoidStateType.Jumping)
        task.wait()
        if not Runtime.alive or Runtime.flipToken ~= token then return end
        if not humanoid.Parent or not hrp.Parent then return end
        if humanoid.Health <= 0 or humanoid:GetState() == Enum.HumanoidStateType.Dead then return end

        local launchVelocity = hrp.AssemblyLinearVelocity
        local moveVelocity = Vector3.new(launchVelocity.X, 0, launchVelocity.Z)
        humanoid.Sit = true
        sat = true
        local spinStart = os.clock()
        local applied = 0
        local grounded = false

        while Runtime.alive and Runtime.flipToken == token and humanoid.Parent and hrp.Parent
            and humanoid.Health > 0 do
            local now = os.clock()
            local elapsed = now - spinStart
            if elapsed > 6 then
                break
            end

            -- The launch frame still reports the floor under the feet. Ignore
            -- ground contact until the character has actually left it, or the
            -- spin is cancelled on frame one and the jump reads as a plain jump.
            local minSpin = math.min(0.18, duration * 0.5)
            local airborne = elapsed > 0.08

            local floorHit = workspace:Raycast(hrp.Position, DOWN * 14, castParams)
            local dynamicFloor = isDynamicFloor(floorHit)
            local predictedTouch = nil
            if airborne and floorHit and not dynamicFloor then
                local gap = hrp.Position.Y - floorHit.Position.Y - floorOffset
                if gap <= 0.05 then
                    predictedTouch = 0
                else
                    local gravity = math.max(workspace.Gravity, 1)
                    local vy = hrp.AssemblyLinearVelocity.Y
                    predictedTouch = (vy + math.sqrt(math.max(vy * vy + 2 * gravity * gap, 0))) / gravity
                end
            end

            local spinDeadline = spinStart + duration
            if predictedTouch and not dynamicFloor then
                spinDeadline = math.min(spinDeadline, spinStart + math.max(elapsed + predictedTouch, minSpin))
            end
            local spinWindow = math.max(spinDeadline - spinStart, minSpin)
            local progress = math.clamp(elapsed / spinWindow, 0, 1)
            local step = progress * FULL_CIRCLE
            if step > applied then
                applied = step
            end
            local touching
            if dynamicFloor then
                touching = elapsed >= duration
            else
                touching = elapsed >= minSpin and (
                    predictedTouch == 0
                    or (airborne and humanoid.FloorMaterial ~= Enum.Material.Air)
                )
            end
            if touching then
                applied = FULL_CIRCLE
            end

            if applied < FULL_CIRCLE then
                humanoid.Sit = true
                hrp.CFrame = CFrame.new(hrp.Position) * (yaw * CFrame.Angles(sign * applied, 0, 0))
            else
                if sat then
                    sat = false
                    pcall(function() humanoid.Sit = false end)
                    local current = hrp.AssemblyLinearVelocity
                    hrp.AssemblyLinearVelocity = Vector3.new(moveVelocity.X, current.Y, moveVelocity.Z)
                    hrp.AssemblyAngularVelocity = Vector3.zero
                end
                hrp.CFrame = CFrame.new(hrp.Position) * yaw
                local state = humanoid:GetState()
                if humanoid.FloorMaterial ~= Enum.Material.Air
                    and state ~= Enum.HumanoidStateType.Jumping
                    and state ~= Enum.HumanoidStateType.Freefall
                    and state ~= Enum.HumanoidStateType.Seated then
                    grounded = true
                    break
                end
            end

            RunService.RenderStepped:Wait()
        end

        -- Timeout or aborted while airborne: settle upright rather than leaving
        -- a pitched root behind.
        if not grounded and hrp.Parent then
            pcall(function()
                hrp.AssemblyAngularVelocity = Vector3.zero
                hrp.CFrame = CFrame.new(hrp.Position) * yaw
            end)
        end
    end)

    if sat and humanoid.Parent then
        pcall(function() humanoid.Sit = false end)
    end
    if Runtime.flipToken == token then
        Runtime.flipToken = nil
    end
    Runtime.flipping = false
    Runtime.lastFlipEnd = os.clock()
end

local function triggerFlip(modeOverride)
    if Runtime.flipping then return end
    if os.clock() - Runtime.lastFlipEnd < CONFIG.Cooldown then return end
    task.spawn(doFlip, modeOverride or CONFIG.Mode)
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
        local _, humanoid = getCharacterParts()
        if humanoid then
            humanoid.Jump = false
        end
        triggerFlip()
    else
        Runtime.spaceHeld = false
    end
    return Enum.ContextActionResult.Sink
end

local function holdJumpStep()
    local _, humanoid, hrp = getCharacterParts()
    -- Clear any jump the engine queued for us even when the bind is inactive.
    if humanoid and humanoid.Jump and (Runtime.flipping or Runtime.spaceHeld) then
        humanoid.Jump = false
    end
    if not Runtime.spaceHeld or not CONFIG.Enabled or Runtime.flipping then return end
    if os.clock() - Runtime.lastFlipEnd < CONFIG.Cooldown then return end
    if not humanoid or not hrp then return end
    if humanoid.Health <= 0 then return end
    if humanoid:GetState() ~= Enum.HumanoidStateType.Running then return end
    if humanoid.FloorMaterial == Enum.Material.Air then return end
    if humanoid.Sit or humanoid.PlatformStand then return end
    triggerFlip()
end

track(RunService.RenderStepped:Connect(holdJumpStep))

local KEY_ACTIONS = {
    FlipFrontKey = Enum.KeyCode.Z,
    FlipBackKey = Enum.KeyCode.X,
}

local function onKeyAction(actionName, inputState, inputObject)
    if inputState ~= Enum.UserInputState.Begin then
        return Enum.ContextActionResult.Sink
    end
    if UserInputService:GetFocusedTextBox() or not CONFIG.Enabled then
        return Enum.ContextActionResult.Pass
    end
    if actionName == "FlipFrontKey" then
        triggerFlip("Frontflip")
    elseif actionName == "FlipBackKey" then
        triggerFlip("Backflip")
    end
    return Enum.ContextActionResult.Sink
end

-- Roblox's default jump is bound at priority 3000 (High). Tie it and the
-- engine occasionally wins the race and plays a vanilla jump, so bind above it.
local ACTION_PRIORITY = Enum.ContextActionPriority.High.Value + 1000

local function bindSpace()
    ContextActionService:BindActionAtPriority(
        ACTION_NAME,
        onSpaceAction,
        false,
        ACTION_PRIORITY,
        CONFIG.JumpKey
    )
    for actionName, keyCode in pairs(KEY_ACTIONS) do
        ContextActionService:BindActionAtPriority(
            actionName,
            onKeyAction,
            false,
            ACTION_PRIORITY,
            keyCode
        )
    end
end

local function unbindSpace()
    pcall(function()
        ContextActionService:UnbindAction(ACTION_NAME)
    end)
    for actionName in pairs(KEY_ACTIONS) do
        pcall(function()
            ContextActionService:UnbindAction(actionName)
        end)
    end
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
    Runtime.flipToken = nil
    unbindSpace()
    local character = localPlayer.Character
    local humanoid = character and character:FindFirstChildOfClass("Humanoid")
    if humanoid then
        pcall(function() humanoid.Sit = false end)
    end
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

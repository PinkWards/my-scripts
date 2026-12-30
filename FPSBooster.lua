-- KarpiWare | Universal FPS Booster
-- Client-side only: graphics quality, shadows, post-processing, particles and fps cap.
-- Everything it changes is remembered and restored when toggled off (F8) or unloaded.
--
-- Keys: F8 = booster on/off, RightAlt = hide/show the mini box.
-- API: getgenv().FPSBooster.stats() / .toggle() / .shutdown()

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local CoreGui = game:GetService("CoreGui")
local Lighting = game:GetService("Lighting")
local UserInputService = game:GetService("UserInputService")

local player = Players.LocalPlayer

if type(getgenv().__FPSBoosterUnload) == "function" then
	pcall(getgenv().__FPSBoosterUnload)
end

local CONFIG = {
	FpsCap = 120,             -- 0 = leave the current cap alone
	QualityLevel = 1,         -- 1..10; 0 = leave Roblox's graphics quality alone
	DisableShadows = true,    -- Lighting.GlobalShadows = false
	DisablePostFx = true,     -- Bloom / Blur / DepthOfField / SunRays
	DisableParticles = true,  -- ParticleEmitter / Smoke / Fire / Sparkles
	ToggleKey = Enum.KeyCode.F8,
	HideBoxKey = Enum.KeyCode.RightAlt,
}

local EMITTER_CLASSES = {
	ParticleEmitter = true,
	Smoke = true,
	Fire = true,
	Sparkles = true,
}

local POSTFX_CLASSES = {
	BloomEffect = true,
	BlurEffect = true,
	DepthOfFieldEffect = true,
	SunRaysEffect = true,
}

local Active = true
local savedEnabled = setmetatable({}, { __mode = "k" }) -- instance -> original Enabled
local savedQuality, savedShadows, savedCap = nil, nil, nil
local connections = {}

local function track(conn)
	connections[#connections + 1] = conn
	return conn
end

local function hasSettings()
	local ok, s = pcall(settings)
	if not ok or s == nil then
		return false
	end
	local ok2, r = pcall(function()
		return s.Rendering
	end)
	return ok2 and r ~= nil
end

local function isEmitter(inst)
	return EMITTER_CLASSES[inst.ClassName] == true
end

local function isPostFx(inst)
	return POSTFX_CLASSES[inst.ClassName] == true
end

local function disableOne(inst)
	if savedEnabled[inst] == nil then
		local ok, cur = pcall(function()
			return inst.Enabled
		end)
		if not ok then
			return
		end
		savedEnabled[inst] = cur
	end
	if savedEnabled[inst] ~= false then
		pcall(function()
			inst.Enabled = false
		end)
	end
end

local function scanContainer(root)
	for _, d in ipairs(root:GetDescendants()) do
		local cn = d.ClassName
		if (CONFIG.DisableParticles and EMITTER_CLASSES[cn])
			or (CONFIG.DisablePostFx and POSTFX_CLASSES[cn])
		then
			disableOne(d)
		end
	end
end

local function apply()
	if CONFIG.DisableParticles or CONFIG.DisablePostFx then
		scanContainer(workspace)
		scanContainer(Lighting)
	end
	if CONFIG.DisableShadows then
		if savedShadows == nil then
			savedShadows = Lighting.GlobalShadows
		end
		pcall(function()
			Lighting.GlobalShadows = false
		end)
	end
	if CONFIG.QualityLevel > 0 and hasSettings() then
		pcall(function()
			local r = settings().Rendering
			if savedQuality == nil then
				savedQuality = r.QualityLevel
			end
			-- enum names are Level01..Level10 (Automatic is a separate item and
			-- sits first in GetEnumItems, so indexing the list would pick it)
			local want = Enum.QualityLevel[string.format("Level%02d", math.clamp(CONFIG.QualityLevel, 1, 10))]
			if want then
				r.QualityLevel = want
			end
		end)
	end
	if CONFIG.FpsCap > 0 and type(setfpscap) == "function" then
		if savedCap == nil then
			if type(getfpscap) == "function" then
				local ok, c = pcall(getfpscap)
				savedCap = ok and c or 60
			else
				savedCap = 60
			end
		end
		pcall(setfpscap, CONFIG.FpsCap)
	end
end

local function restore()
	for inst, original in pairs(savedEnabled) do
		if inst.Parent ~= nil then
			pcall(function()
				inst.Enabled = original
			end)
		end
	end
	savedEnabled = setmetatable({}, { __mode = "k" })
	if savedShadows ~= nil then
		pcall(function()
			Lighting.GlobalShadows = savedShadows
		end)
		savedShadows = nil
	end
	if savedQuality ~= nil and hasSettings() then
		pcall(function()
			settings().Rendering.QualityLevel = savedQuality
		end)
		savedQuality = nil
	end
	if savedCap ~= nil and type(setfpscap) == "function" then
		pcall(setfpscap, savedCap)
		savedCap = nil
	end
end

-- new emitters / effects added while active get disabled as they appear
local function onDescendantAdded(inst)
	if not Active then
		return
	end
	local cn = inst.ClassName
	if CONFIG.DisableParticles and EMITTER_CLASSES[cn] then
		disableOne(inst)
	elseif CONFIG.DisablePostFx and POSTFX_CLASSES[cn] then
		disableOne(inst)
	end
end

-- // Mini box UI (KarpiWare palette / xsx font)

local ACCENT = Color3.fromRGB(159, 115, 255)

local gui = Instance.new("ScreenGui")
gui.Name = "KarpiFPSMini"
gui.ResetOnSpawn = false
gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
gui.DisplayOrder = 1000
gui.Parent = CoreGui

local box = Instance.new("Frame")
box.Name = "Box"
box.Size = UDim2.new(0, 190, 0, 30)
box.Position = UDim2.new(0, 12, 0, 128)
box.BackgroundColor3 = Color3.fromRGB(30, 30, 30)
box.BorderSizePixel = 0
box.Active = true
box.Parent = gui

local boxCorner = Instance.new("UICorner")
boxCorner.CornerRadius = UDim.new(0, 3)
boxCorner.Parent = box

local boxStroke = Instance.new("UIStroke")
boxStroke.Color = Color3.fromRGB(52, 52, 52)
boxStroke.Thickness = 1
boxStroke.Parent = box

local boxGradient = Instance.new("UIGradient")
boxGradient.Rotation = 90
boxGradient.Color = ColorSequence.new({
	ColorSequenceKeypoint.new(0, Color3.fromRGB(36, 36, 36)),
	ColorSequenceKeypoint.new(1, Color3.fromRGB(27, 27, 27)),
})
boxGradient.Parent = box

local accentBar = Instance.new("Frame")
accentBar.Name = "Accent"
accentBar.Size = UDim2.new(0, 2, 1, -8)
accentBar.Position = UDim2.new(0, 7, 0, 4)
accentBar.BackgroundColor3 = ACCENT
accentBar.BorderSizePixel = 0
accentBar.Parent = box

-- drag by the top strip
do
	local dragging = false
	local dragStart = Vector2.zero
	local startPos = UDim2.new()
	local dragArea = Instance.new("TextButton")
	dragArea.Name = "DragArea"
	dragArea.BackgroundTransparency = 1
	dragArea.Text = ""
	dragArea.Size = UDim2.new(1, 0, 0, 10)
	dragArea.AutoButtonColor = false
	dragArea.Parent = box

	track(dragArea.InputBegan:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1
			or input.UserInputType == Enum.UserInputType.Touch
		then
			dragging = true
			dragStart = input.Position
			startPos = box.Position
		end
	end))
	track(UserInputService.InputEnded:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1
			or input.UserInputType == Enum.UserInputType.Touch
		then
			dragging = false
		end
	end))
	track(UserInputService.InputChanged:Connect(function(input)
		if not dragging then
			return
		end
		if input.UserInputType == Enum.UserInputType.MouseMovement
			or input.UserInputType == Enum.UserInputType.Touch
		then
			local delta = input.Position - dragStart
			box.Position = UDim2.new(
				startPos.X.Scale,
				startPos.X.Offset + delta.X,
				startPos.Y.Scale,
				startPos.Y.Offset + delta.Y
			)
		end
	end))
end

local fpsLabel = Instance.new("TextLabel")
fpsLabel.Name = "FPS"
fpsLabel.BackgroundTransparency = 1
fpsLabel.Position = UDim2.new(0, 14, 0, 0)
fpsLabel.Size = UDim2.new(1, -20, 1, 0)
fpsLabel.Font = Enum.Font.Code
fpsLabel.Text = "FPS --"
fpsLabel.TextColor3 = Color3.fromRGB(190, 190, 190)
fpsLabel.TextSize = 11
fpsLabel.TextXAlignment = Enum.TextXAlignment.Left
fpsLabel.Parent = box

local stateLabel = Instance.new("TextLabel")
stateLabel.Name = "State"
stateLabel.BackgroundTransparency = 1
stateLabel.AnchorPoint = Vector2.new(1, 0.5)
stateLabel.Position = UDim2.new(1, -8, 0.5, 0)
stateLabel.Size = UDim2.new(0, 70, 1, 0)
stateLabel.Font = Enum.Font.Code
stateLabel.Text = "ON"
stateLabel.TextColor3 = ACCENT
stateLabel.TextSize = 11
stateLabel.TextXAlignment = Enum.TextXAlignment.Right
stateLabel.Parent = box

-- // FPS meter

local frames = 0
local windowStart = os.clock()
local fpsNow, fpsAvg, fpsMin = 0, 0, math.huge

track(RunService.Heartbeat:Connect(function()
	frames = frames + 1
	local now = os.clock()
	local elapsed = now - windowStart
	if elapsed >= 0.5 then
		fpsNow = frames / elapsed
		frames = 0
		windowStart = now
		if fpsNow > 0 then
			if fpsAvg <= 0 then
				fpsAvg = fpsNow
			else
				fpsAvg = fpsAvg * 0.8 + fpsNow * 0.2
			end
			if fpsNow < fpsMin then
				fpsMin = fpsNow
			end
		end
		local text = string.format("FPS %d  avg %d  low %d", math.floor(fpsNow + 0.5), math.floor(fpsAvg + 0.5), math.floor(fpsMin + 0.5))
		fpsLabel.Text = text
		if Active then
			fpsLabel.TextColor3 = fpsNow >= 50 and Color3.fromRGB(225, 225, 225)
				or (fpsNow >= 30 and Color3.fromRGB(210, 190, 140) or Color3.fromRGB(210, 130, 130))
		end
	end
end))

track(workspace.DescendantAdded:Connect(onDescendantAdded))
track(Lighting.DescendantAdded:Connect(onDescendantAdded))

-- // Toggle / lifecycle

local function refreshState()
	stateLabel.Text = Active and "ON" or "OFF"
	stateLabel.TextColor3 = Active and ACCENT or Color3.fromRGB(110, 110, 110)
	if not Active then
		fpsLabel.TextColor3 = Color3.fromRGB(150, 150, 150)
	end
end

local function setActive(on)
	on = on and true or false
	if Active == on then
		return Active
	end
	Active = on
	if Active then
		apply()
	else
		restore()
	end
	refreshState()
	print("[FPSBooster] " .. (Active and "ON" or "OFF"))
	return Active
end

track(UserInputService.InputBegan:Connect(function(input, gameProcessed)
	if gameProcessed then
		return
	end
	if input.KeyCode == CONFIG.ToggleKey then
		setActive(not Active)
	elseif input.KeyCode == CONFIG.HideBoxKey then
		box.Visible = not box.Visible
	end
end))

local function shutdown()
	restore()
	for _, conn in ipairs(connections) do
		pcall(function()
			conn:Disconnect()
		end)
	end
	connections = {}
	gui:Destroy()
	local g = getgenv()
	if g.FPSBooster and g.FPSBooster.shutdown == shutdown then
		g.FPSBooster = nil
	end
	if g.__FPSBoosterUnload == shutdown then
		g.__FPSBoosterUnload = nil
	end
end

local API = {
	config = CONFIG,
	shutdown = shutdown,
	toggle = setActive,
	enabled = function()
		return Active
	end,
	stats = function()
		return string.format("active=%s fps=%.1f avg=%.1f low=%.1f cap=%s quality=%s",
			tostring(Active), fpsNow, fpsAvg, fpsMin == math.huge and 0 or fpsMin,
			type(getfpscap) == "function" and tostring(math.floor(getfpscap() + 0.5)) or "?",
			hasSettings() and tostring(settings().Rendering.QualityLevel.Name) or "?")
	end,
}

getgenv().__FPSBoosterUnload = shutdown
getgenv().FPSBooster = API

apply()
refreshState()
print("[FPSBooster] loaded - F8 toggle, RightAlt hide box, getgenv().FPSBooster.stats()")

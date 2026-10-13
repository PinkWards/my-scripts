--=====================================================================
--  EVADE v8 — natural bhop + OP air strafe (fling-proof) + bounce + GUI
--
--  SPACE      hold = natural bhop chain (always on, vanilla physics)
--             tap  = jump with OP air strafe
--  LSHIFT     hold = bounce (speed keep + trimp)
--  RIGHTCTRL  show/hide panel (drag title bar to move it)
--=====================================================================
local Players    = game:GetService("Players")
local RepStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInput  = game:GetService("UserInputService")

getgenv().AirStrafe = getgenv().AirStrafe or {}
local cfg = getgenv().AirStrafe
cfg.power           = cfg.power or 500
cfg.enableBhopStat  = (cfg.enableBhopStat == nil) or cfg.enableBhopStat
cfg.emoteSafe       = (cfg.emoteSafe == nil) or cfg.emoteSafe
cfg.bhopEnabled     = (cfg.bhopEnabled == nil) or cfg.bhopEnabled
cfg.bounceEnabled   = (cfg.bounceEnabled == nil) or cfg.bounceEnabled
cfg.groundCheck     = cfg.groundCheck or 3.5
cfg.hopLock         = cfg.hopLock or 0.05
cfg.jumpYMin        = cfg.jumpYMin or 20 -- min upward speed at arc start = "real jump"
cfg.bounceMinSpeed  = cfg.bounceMinSpeed or 140
cfg.bounceHeight    = cfg.bounceHeight or 90
cfg.trimpThreshold  = cfg.trimpThreshold or 69
cfg.trimpMultiplier = cfg.trimpMultiplier or 5
cfg.scale           = cfg.scale or 90

local lp = Players.LocalPlayer

if getgenv().EvadeAirStrafeHooked then
	if type(getgenv().EvadeAirStrafeUnhook) == "function" then
		getgenv().EvadeAirStrafeUnhook()
	else
		return warn("[v8] old version still hooked — rejoin, then run this")
	end
end
getgenv().EvadeAirStrafeHooked = true

local funcs
do
	local ok, err = pcall(function()
		funcs = require(RepStorage:WaitForChild("Objects", 10)
			:WaitForChild("Game", 10):WaitForChild("Character", 10)
			:WaitForChild("Client", 10):WaitForChild("Movement", 10)
			:WaitForChild("MoveFunction", 10):WaitForChild("Functions", 10))
	end)
	if not ok or type(funcs) ~= "table" or type(funcs.Air) ~= "function" then
		getgenv().EvadeAirStrafeHooked = nil
		return warn("[v8] movement module missing (game updated?) — " .. tostring(err))
	end
end
local origAir = funcs.Air

local isEmoting, vanillaLogged = false, false
local spaceHeld, shiftHeld = false, false
local wasAir, hopLock, bounceLock = false, 0, 0
local airPhase, arcBoostOk, jumpFlag = false, false, false
local lastSpaceTap = 0
local conns, panelConns = {}, {}
local panelGui
local curMover, curState, curData
local scaleSamples, scale, scaleLocked = {}, cfg.scale, false
local writeMode

--========== data-store writer (bounce momentum sync) ==========
local function writeDataVel(data, v3)
	if not data or writeMode == "none" then return end
	if not writeMode then
		local tries = {
			{ "Set",     function() data:Set("Velocity", v3) end },
			{ "Set+rep", function() data:Set("Velocity", v3, true) end },
			{ "raw",     function() data.Data.Velocity = v3 end },
			{ "Update",  function() data:Update("Velocity", v3) end },
		}
		for _, t in ipairs(tries) do
			if pcall(t[2]) then
				local ok, got = pcall(data.Get, data, "Velocity")
				if ok and typeof(got) == "Vector3" and (got - v3).Magnitude < 5 then
					writeMode = t[1]
					print("[v8] data write mode: " .. writeMode)
					return
				end
			end
		end
		writeMode = "none"
		warn("[v8] data write unavailable — bounce still works via mover/physics")
		return
	end
	pcall(function()
		if writeMode == "Set" then data:Set("Velocity", v3)
		elseif writeMode == "Set+rep" then data:Set("Velocity", v3, true)
		elseif writeMode == "raw" then data.Data.Velocity = v3
		elseif writeMode == "Update" then data:Update("Velocity", v3) end
	end)
end

--========== capture refs + live unit calibration (read-only) ==========
local function capture(data, char, mover, state)
	curData, curMover, curState = data, mover, state
	if scaleLocked or #scaleSamples >= 31 then return end
	local hrp = char and char:FindFirstChild("HumanoidRootPart")
	if not hrp then return end
	local okV, dv = pcall(data.Get, data, "Velocity")
	if not okV or typeof(dv) ~= "Vector3" then return end
	local w = hrp.AssemblyLinearVelocity
	local real = math.sqrt(w.X * w.X + w.Z * w.Z)
	local imag = math.sqrt(dv.X * dv.X + dv.Z * dv.Z)
	if real < 8 or imag < 400 then return end
	local r = imag / real
	if r < 30 or r > 300 then return end
	scaleSamples[#scaleSamples + 1] = r
	table.sort(scaleSamples)
	scale = scaleSamples[math.ceil(#scaleSamples / 2)]
	if #scaleSamples >= 15 then
		scaleLocked = true
		print(("[v8] velocity unit locked: %.1f"):format(scale))
	end
end

--=====================================================================
--  AIR HOOK — boost ONLY on arcs that started as a real jump.
--  Slide airtime / ledges / slope bumps = pure vanilla (NO FLING).
--=====================================================================
funcs.Air = function(dt, m, data, char, stats)
	local hrp = char and char:FindFirstChild("HumanoidRootPart")
	local vy = hrp and hrp.AssemblyLinearVelocity.Y or 0

	if not airPhase then -- new air arc: decide if the boost may run
		airPhase = true
		local st = string.lower(char and char:GetAttribute("State") or "")
		local sliding = string.find(st, "slide") ~= nil
		arcBoostOk = (not sliding) and (
			jumpFlag                              -- game/our jump state fired
			or vy > cfg.jumpYMin                  -- launched upward = real jump
			or (tick() - lastSpaceTap) < 0.35     -- space was just tapped
		)
		jumpFlag = false
	end

	local boosted, oA, oS, oB = false
	if arcBoostOk and type(stats) == "table" and cfg.power > 0
		and not spaceHeld and not shiftHeld
		and not (cfg.emoteSafe and isEmoting) then
		if not vanillaLogged then
			vanillaLogged = true
			print(("[v8] vanilla Air stats → AirAccel %s | AirStrafe %s | BhopEnabled %s")
				:format(tostring(rawget(stats, "AirAcceleration")),
					tostring(rawget(stats, "AirStrafeAcceleration")),
					tostring(rawget(stats, "BhopEnabled"))))
		end
		oA, oS, oB = rawget(stats, "AirAcceleration"),
			rawget(stats, "AirStrafeAcceleration"), rawget(stats, "BhopEnabled")
		pcall(function()
			stats.AirAcceleration = cfg.power
			stats.AirStrafeAcceleration = cfg.power
			if cfg.enableBhopStat then stats.BhopEnabled = true end
		end)
		boosted = true
	end
	local r1, r2 = origAir(dt, m, data, char, stats)
	if boosted then
		pcall(function()
			stats.AirAcceleration = oA
			stats.AirStrafeAcceleration = oS
			if cfg.enableBhopStat then stats.BhopEnabled = oB end
		end)
	end
	pcall(capture, data, char, r1, r2)
	return r1, r2
end

--=====================================================================
--  GROUND RAYCAST (shared by bhop + bounce)
--=====================================================================
local rayParams = RaycastParams.new()
rayParams.FilterType = Enum.RaycastFilterType.Exclude
rayParams.IgnoreWater = true

local function rebuildBlacklist()
	local list = { lp.Character }
	for _, p in ipairs(Players:GetPlayers()) do
		if p ~= lp and p.Character then list[#list + 1] = p.Character end
	end
	rayParams.FilterDescendantsInstances = list
end

local function groundRay(hrp)
	local hit = workspace:Raycast(hrp.Position, Vector3.new(0, -cfg.groundCheck, 0), rayParams)
	if not hit or not hit.Instance.CanCollide then return false end
	return math.deg(math.acos(math.clamp(hit.Normal.Y, -1, 1))) <= 45
end

--=====================================================================
--  BOUNCE (LShift)
--=====================================================================
local function doBounce(hrp, hum, v)
	local h = Vector2.new(v.X, v.Z)
	local hs = h.Magnitude
	local newVy = (v.Y < -cfg.trimpThreshold)
		and math.abs(v.Y) * cfg.trimpMultiplier
		or cfg.bounceHeight
	local preserved = math.max(hs, cfg.bounceMinSpeed)
	local hv = hs > 1 and (h / hs) * preserved or Vector2.zero

	hrp.AssemblyLinearVelocity = Vector3.new(hv.X, newVy, hv.Y)
	hum:ChangeState(Enum.HumanoidStateType.Jumping)

	local iv = Vector3.new(hv.X * scale, 0, hv.Y * scale)
	pcall(function()
		if curMover and curMover.BaseMover then
			curMover.BaseMover.PlaneVelocity = Vector2.new(iv.X, iv.Z)
		end
		if curState then curState.Velocity = iv end
	end)
	writeDataVel(curData, iv)
end

--=====================================================================
--  MAIN LOOP — responsive pre-land bhop + bounce (slide-safe)
--=====================================================================
conns.loop = RunService.Heartbeat:Connect(function(dt)
	hopLock = math.max(0, hopLock - dt)
	bounceLock = math.max(0, bounceLock - dt)

	local char = lp.Character
	local hrp = char and char:FindFirstChild("HumanoidRootPart")
	local hum = char and char:FindFirstChild("Humanoid")
	if not (hrp and hum) then return end
	if hum.Health <= 0 or char:GetAttribute("Downed") then return end
	if cfg.emoteSafe and isEmoting then return end

	local v = hrp.AssemblyLinearVelocity
	local descending = v.Y <= 0.5
	local grounded = groundRay(hrp)

	if grounded and descending then airPhase = false end -- arc over
	if not grounded then wasAir = true end

	local sliding = string.find(string.lower(char:GetAttribute("State") or ""), "slide") ~= nil

	if cfg.bounceEnabled and shiftHeld and grounded and descending
		and wasAir and bounceLock <= 0 then
		doBounce(hrp, hum, v)
		bounceLock, wasAir = 0.1, false
	elseif cfg.bhopEnabled and spaceHeld and not shiftHeld and not sliding
		and grounded and descending and hopLock <= 0 then
		hum:ChangeState(Enum.HumanoidStateType.Jumping)
		hopLock, wasAir = cfg.hopLock, false
	end
end)

--=====================================================================
--  INPUT
--=====================================================================
conns.keyDown = UserInput.InputBegan:Connect(function(input, gp)
	if gp then return end
	if input.KeyCode == Enum.KeyCode.Space then
		spaceHeld = true
		lastSpaceTap = tick()
	elseif input.KeyCode == Enum.KeyCode.LeftShift then
		shiftHeld = true
	end
end)
conns.keyUp = UserInput.InputEnded:Connect(function(input)
	if input.KeyCode == Enum.KeyCode.Space then spaceHeld = false
	elseif input.KeyCode == Enum.KeyCode.LeftShift then shiftHeld = false end
end)

--=====================================================================
--  CHARACTER WATCHER — jump detection + emote safety + Landed backup
--=====================================================================
local function watchCharacter(char)
	if conns.emote then conns.emote:Disconnect() conns.emote = nil end
	if conns.state then conns.state:Disconnect() conns.state = nil end
	isEmoting, wasAir, hopLock, bounceLock = false, false, 0, 0
	airPhase, arcBoostOk, jumpFlag = false, false, false
	rebuildBlacklist()
	if not char then return end

	conns.emote = char:GetAttributeChangedSignal("State"):Connect(function()
		isEmoting = string.find(char:GetAttribute("State") or "", "Emoting") ~= nil
	end)

	local hum = char:WaitForChild("Humanoid", 5)
	if not hum then return end
	conns.state = hum.StateChanged:Connect(function(_, new)
		if new == Enum.HumanoidStateType.Jumping then
			jumpFlag = true
		elseif new == Enum.HumanoidStateType.Landed
			or new == Enum.HumanoidStateType.Running
			or new == Enum.HumanoidStateType.Climbing
			or new == Enum.HumanoidStateType.Seated
			or new == Enum.HumanoidStateType.Dead then
			jumpFlag, airPhase = false, false
		end

		if new ~= Enum.HumanoidStateType.Landed then return end -- instant backup hop
		if cfg.emoteSafe and isEmoting then return end
		local c = lp.Character
		local h = c and c:FindFirstChild("Humanoid")
		local r = c and c:FindFirstChild("HumanoidRootPart")
		if not (h and r) or h.Health <= 0 or c:GetAttribute("Downed") then return end
		if cfg.bounceEnabled and shiftHeld and bounceLock <= 0 then
			doBounce(r, h, r.AssemblyLinearVelocity)
			bounceLock, wasAir = 0.1, false
		elseif cfg.bhopEnabled and spaceHeld and not shiftHeld and hopLock <= 0
			and not string.find(string.lower(c:GetAttribute("State") or ""), "slide") then
			h:ChangeState(Enum.HumanoidStateType.Jumping)
			hopLock, wasAir = cfg.hopLock, false
		end
	end)
end

conns.charAdded = lp.CharacterAdded:Connect(watchCharacter)

task.spawn(function()
	while getgenv().EvadeAirStrafeHooked do
		task.wait(10)
		if not getgenv().EvadeAirStrafeHooked then break end
		rebuildBlacklist()
	end
end)

--=====================================================================
--  GUI PANEL — RightCtrl show/hide, drag title bar to move
--=====================================================================
do
	local pg = lp:WaitForChild("PlayerGui")
	local old = pg:FindFirstChild("EvadePanel")
	if old then old:Destroy() end

	panelGui = Instance.new("ScreenGui")
	panelGui.Name = "EvadePanel"
	panelGui.ResetOnSpawn = false
	panelGui.DisplayOrder = 9999
	panelGui.Parent = pg

	local panel = Instance.new("Frame")
	panel.AnchorPoint = Vector2.new(1, 0)
	panel.Position = UDim2.new(1, -10, 0, 10)
	panel.Size = UDim2.fromOffset(212, 170)
	panel.BackgroundColor3 = Color3.fromRGB(18, 18, 24)
	panel.BorderSizePixel = 0
	panel.Active = true
	panel.Parent = panelGui
	Instance.new("UICorner", panel).CornerRadius = UDim.new(0, 8)
	local stroke = Instance.new("UIStroke", panel)
	stroke.Color = Color3.fromRGB(45, 45, 65)

	local bar = Instance.new("Frame")
	bar.Size = UDim2.new(1, 0, 0, 28)
	bar.BackgroundColor3 = Color3.fromRGB(24, 24, 34)
	bar.BorderSizePixel = 0
	bar.Active = true
	bar.Parent = panel
	Instance.new("UICorner", bar).CornerRadius = UDim.new(0, 8)
	local barFix = Instance.new("Frame")
	barFix.Size = UDim2.new(1, 0, 0, 8)
	barFix.Position = UDim2.new(0, 0, 1, -8)
	barFix.BackgroundColor3 = bar.BackgroundColor3
	barFix.BorderSizePixel = 0
	barFix.Parent = bar

	local title = Instance.new("TextLabel")
	title.BackgroundTransparency = 1
	title.Size = UDim2.new(1, -16, 1, 0)
	title.Position = UDim2.fromOffset(10, 0)
	title.Text = "EVADE STRAFE"
	title.TextColor3 = Color3.fromRGB(130, 200, 255)
	title.Font = Enum.Font.GothamBold
	title.TextSize = 12
	title.TextXAlignment = Enum.TextXAlignment.Left
	title.Parent = bar

	-- drag
	local dragging, dragStart, startPos
	bar.InputBegan:Connect(function(io)
		if io.UserInputType == Enum.UserInputType.MouseButton1 then
			dragging, dragStart, startPos = true, io.Position, panel.Position
		end
	end)
	table.insert(panelConns, UserInput.InputEnded:Connect(function(io)
		if io.UserInputType == Enum.UserInputType.MouseButton1 then dragging = false end
	end))
	table.insert(panelConns, UserInput.InputChanged:Connect(function(io)
		if dragging and io.UserInputType == Enum.UserInputType.MouseMovement then
			local d = io.Position - dragStart
			panel.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + d.X,
				startPos.Y.Scale, startPos.Y.Offset + d.Y)
		end
	end))

	-- slider factory
	local function slider(y, labelText, min, max, getValue, setValue)
		local lab = Instance.new("TextLabel")
		lab.BackgroundTransparency = 1
		lab.Size = UDim2.new(1, -80, 0, 14)
		lab.Position = UDim2.fromOffset(10, y)
		lab.Text = labelText
		lab.TextColor3 = Color3.fromRGB(160, 165, 185)
		lab.Font = Enum.Font.Gotham
		lab.TextSize = 10
		lab.TextXAlignment = Enum.TextXAlignment.Left
		lab.Parent = panel

		local val = Instance.new("TextLabel")
		val.BackgroundTransparency = 1
		val.Size = UDim2.new(0, 60, 0, 14)
		val.Position = UDim2.new(1, -70, 0, y)
		val.TextColor3 = Color3.fromRGB(130, 200, 255)
		val.Font = Enum.Font.Code
		val.TextSize = 10
		val.TextXAlignment = Enum.TextXAlignment.Right
		val.Parent = panel

		local track = Instance.new("Frame")
		track.Size = UDim2.new(1, -20, 0, 6)
		track.Position = UDim2.fromOffset(10, y + 17)
		track.BackgroundColor3 = Color3.fromRGB(38, 38, 52)
		track.BorderSizePixel = 0
		track.Parent = panel
		Instance.new("UICorner", track).CornerRadius = UDim.new(1, 0)

		local fill = Instance.new("Frame")
		fill.Size = UDim2.new(0, 0, 1, 0)
		fill.BackgroundColor3 = Color3.fromRGB(88, 130, 235)
		fill.BorderSizePixel = 0
		fill.Parent = track
		Instance.new("UICorner", fill).CornerRadius = UDim.new(1, 0)

		local function refresh()
			local a = math.clamp((getValue() - min) / (max - min), 0, 1)
			fill.Size = UDim2.new(a, 0, 1, 0)
			val.Text = ("%.0f"):format(getValue())
		end

		local slidingSlider = false
		local function apply(x)
			local rel = x - track.AbsolutePosition.X
			setValue(min + (max - min) * math.clamp(rel / math.max(track.AbsoluteSize.X, 1), 0, 1))
			refresh()
		end
		track.InputBegan:Connect(function(io)
			if io.UserInputType == Enum.UserInputType.MouseButton1 then
				slidingSlider = true
				apply(io.Position.X)
			end
		end)
		table.insert(panelConns, UserInput.InputEnded:Connect(function(io)
			if io.UserInputType == Enum.UserInputType.MouseButton1 then slidingSlider = false end
		end))
		table.insert(panelConns, UserInput.InputChanged:Connect(function(io)
			if slidingSlider and io.UserInputType == Enum.UserInputType.MouseMovement then
				apply(io.Position.X)
			end
		end))

		refresh()
		return y + 36
	end

	local y = 38
	y = slider(y, "Air Strafe Power", 0, 1000,
		function() return cfg.power end,
		function(v) cfg.power = math.floor(v + 0.5) end)
	y = slider(y, "Bounce Height", 0, 200,
		function() return cfg.bounceHeight end,
		function(v) cfg.bounceHeight = math.floor(v + 0.5) end)
	y = slider(y, "Bounce Min Speed", 0, 300,
		function() return cfg.bounceMinSpeed end,
		function(v) cfg.bounceMinSpeed = math.floor(v + 0.5) end)

	local hint = Instance.new("TextLabel")
	hint.BackgroundTransparency = 1
	hint.Size = UDim2.new(1, -20, 0, 12)
	hint.Position = UDim2.fromOffset(10, y)
	hint.Text = "SPACE bhop · SHIFT bounce · RCtrl hide"
	hint.TextColor3 = Color3.fromRGB(95, 100, 120)
	hint.Font = Enum.Font.Gotham
	hint.TextSize = 9
	hint.Parent = panel
	panel.Size = UDim2.fromOffset(212, y + 22)

	conns.guiToggle = UserInput.InputBegan:Connect(function(input, gp)
		if gp then return end
		if input.KeyCode == Enum.KeyCode.RightControl then
			panelGui.Enabled = not panelGui.Enabled
		end
	end)
end

--=====================================================================
--  UNHOOK
--=====================================================================
getgenv().EvadeAirStrafeUnhook = function()
	pcall(function() funcs.Air = origAir end)
	for _, c in pairs(conns) do pcall(function() c:Disconnect() end) end
	table.clear(conns)
	for _, c in ipairs(panelConns) do pcall(function() c:Disconnect() end) end
	table.clear(panelConns)
	if panelGui then pcall(function() panelGui:Destroy() end) panelGui = nil end
	spaceHeld, shiftHeld = false, false
	getgenv().EvadeAirStrafeHooked = nil
	getgenv().EvadeAirStrafeUnhook = nil
	print("[v8] unhooked — vanilla restored")
end

-- boot
if lp.Character then task.spawn(watchCharacter, lp.Character) end
rebuildBlacklist()
print(("[v8] ready — power %d. HOLD space = natural bhop | TAP space = OP strafe jump | HOLD shift = bounce | RIGHTCTRL = panel. Backslides are fling-proof now.")
	:format(cfg.power))

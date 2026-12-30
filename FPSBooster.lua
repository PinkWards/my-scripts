-- KarpiWare | Universal FPS Booster (headless - no on-screen box)
-- Client-side only: graphics quality, shadows, post-processing, particles and fps cap.
-- Everything it changes is remembered and restored when toggled off (F8) or unloaded.
-- No ScreenGui, no labels, no drag box. Nothing is hidden or deleted from rendering:
-- parts, players, terrain, tools and characters render normally.
--
-- Keys: F8 = booster on/off (silent).
-- API: getgenv().FPSBooster.stats() / .toggle(bool) / .config / .shutdown()

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local Lighting = game:GetService("Lighting")
local UserInputService = game:GetService("UserInputService")

local player = Players.LocalPlayer

if type(getgenv().__FPSBoosterUnload) == "function" then
	pcall(getgenv().__FPSBoosterUnload)
end

local CONFIG = {
	FpsCap = 120,             -- 0 = leave the current cap alone
	QualityLevel = 1,         -- 1..10; 0 = leave Roblox's graphics quality alone
	MeshDetail = "Level00",   -- MeshPartDetailLevel name; "" = leave alone
	DisableShadows = true,    -- Lighting.GlobalShadows = false
	DisablePostFx = true,     -- Bloom / Blur / DepthOfField / SunRays
	DisableParticles = true,  -- ParticleEmitter / Smoke / Fire / Sparkles
	DisableReflections = true, -- Lighting environment diffuse/specular scales -> 0
	ToggleKey = Enum.KeyCode.F8,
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
local savedQuality, savedMeshDetail, savedShadows, savedCap = nil, nil, nil, nil
local savedEnvDiffuse, savedEnvSpecular = nil, nil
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
	if not root then
		return
	end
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
	if CONFIG.DisableReflections then
		if savedEnvDiffuse == nil then
			savedEnvDiffuse = Lighting.EnvironmentDiffuseScale
		end
		if savedEnvSpecular == nil then
			savedEnvSpecular = Lighting.EnvironmentSpecularScale
		end
		pcall(function()
			Lighting.EnvironmentDiffuseScale = 0
			Lighting.EnvironmentSpecularScale = 0
		end)
	end
	if hasSettings() then
		if CONFIG.QualityLevel > 0 then
			pcall(function()
				local r = settings().Rendering
				if savedQuality == nil then
					savedQuality = r.QualityLevel
				end
				-- enum names are Level01..Level20 (Automatic is a separate item and
				-- sits first in GetEnumItems, so indexing the list would pick it)
				local want = Enum.QualityLevel[string.format("Level%02d", math.clamp(CONFIG.QualityLevel, 1, 20))]
				if want then
					r.QualityLevel = want
				end
			end)
		end
		if CONFIG.MeshDetail ~= "" then
			pcall(function()
				local r = settings().Rendering
				if savedMeshDetail == nil then
					savedMeshDetail = r.MeshPartDetailLevel
				end
				local want = Enum.MeshPartDetailLevel[CONFIG.MeshDetail]
				if want then
					r.MeshPartDetailLevel = want
				end
			end)
		end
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
	if savedEnvDiffuse ~= nil then
		pcall(function()
			Lighting.EnvironmentDiffuseScale = savedEnvDiffuse
		end)
		savedEnvDiffuse = nil
	end
	if savedEnvSpecular ~= nil then
		pcall(function()
			Lighting.EnvironmentSpecularScale = savedEnvSpecular
		end)
		savedEnvSpecular = nil
	end
	if savedQuality ~= nil and hasSettings() then
		pcall(function()
			settings().Rendering.QualityLevel = savedQuality
		end)
		savedQuality = nil
	end
	if savedMeshDetail ~= nil and hasSettings() then
		pcall(function()
			settings().Rendering.MeshPartDetailLevel = savedMeshDetail
		end)
		savedMeshDetail = nil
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

-- // Lightweight FPS meter for stats() only - no UI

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
	end
end))

track(workspace.DescendantAdded:Connect(onDescendantAdded))
track(Lighting.DescendantAdded:Connect(onDescendantAdded))

-- // Toggle / lifecycle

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
	return Active
end

track(UserInputService.InputBegan:Connect(function(input, gameProcessed)
	if gameProcessed then
		return
	end
	if input.KeyCode == CONFIG.ToggleKey then
		setActive(not Active)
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
		return string.format("active=%s fps=%.1f avg=%.1f low=%.1f cap=%s quality=%s meshDetail=%s",
			tostring(Active), fpsNow, fpsAvg, fpsMin == math.huge and 0 or fpsMin,
			type(getfpscap) == "function" and tostring(math.floor(getfpscap() + 0.5)) or "?",
			hasSettings() and tostring(settings().Rendering.QualityLevel.Name) or "?",
			hasSettings() and tostring(settings().Rendering.MeshPartDetailLevel.Name) or "?")
	end,
}

getgenv().__FPSBoosterUnload = shutdown
getgenv().FPSBooster = API

apply()
print("[FPSBooster] loaded headless - F8 toggle, getgenv().FPSBooster.stats()")

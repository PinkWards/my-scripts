-- KarpiWare | Universal Headless + Korblox Deathspeaker (R15 & R6)
-- Client-side visual only. No replication, no server calls.
--
-- Headless is always on while the script is loaded.
-- Mini box toggles: Korblox Right Leg, Korblox Left Leg.
--
-- Authentic Deathspeaker leg layout (Korblox bundle 192):
--   Right leg: asset 139607718 -> RightUpperLeg ONLY (short teal blade).
--              RightLowerLeg + RightFoot are Transparency=1 in the bundle and stay hidden.
--   Left leg:  asset 139607673 -> LeftUpperLeg + LeftLowerLeg (ornate bone + ball + teal tip).
--              LeftFoot is Transparency=1 in the bundle and stays hidden.
--   R6: RightLeg mesh 101851696, LeftLeg mesh 101851582, texture 101851254.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local CoreGui = game:GetService("CoreGui")
local Workspace = game:GetService("Workspace")
local UserInputService = game:GetService("UserInputService")
local TweenService = game:GetService("TweenService")

local player = Players.LocalPlayer

-- Autoexec runs before the game creates its LocalPlayer. Indexing nil at
-- Player.CharacterAdded used to kill the script after the GUI was built:
-- the box showed up but nothing ever applied to the character. Sleep until
-- the runtime hands us a real player, then build and bind everything.
while not player do
	task.wait(0.2)
	player = Players.LocalPlayer
end

if type(_G.__KarpiKorbloxUnload) == "function" then
	pcall(_G.__KarpiKorbloxUnload)
end

local KORBLOX_R15_RIGHT_ASSET = 139607718
local KORBLOX_R15_LEFT_ASSET = 139607673
local R6_RIGHT_MESH = "rbxassetid://101851696"
local R6_LEFT_MESH = "rbxassetid://101851582"
local R6_TEXTURE = "rbxassetid://101851254"

local Enabled = { Headless = true, RightLeg = true, LeftLeg = false }
local Applied = { char = nil, Headless = nil, RightLeg = nil, LeftLeg = nil }
local FEATURES = { "Headless", "RightLeg", "LeftLeg" }
local CONFIG_FILE = "KarpiKorblox_config.json"

local function loadConfig()
	if type(isfile) ~= "function" or type(readfile) ~= "function" then
		return
	end
	local okExists, exists = pcall(isfile, CONFIG_FILE)
	if not okExists or not exists then
		return
	end
	local ok, data = pcall(readfile, CONFIG_FILE)
	if not ok or type(data) ~= "string" then
		return
	end
	local r = string.match(data, '"RightLeg"%s*:%s*(%a+)')
	local l = string.match(data, '"LeftLeg"%s*:%s*(%a+)')
	if r == "true" or r == "false" then
		Enabled.RightLeg = (r == "true")
	end
	if l == "true" or l == "false" then
		Enabled.LeftLeg = (l == "true")
	end
end

local function saveConfig()
	if type(writefile) ~= "function" then
		return
	end
	local data = string.format(
		'{"RightLeg":%s,"LeftLeg":%s}',
		Enabled.RightLeg and "true" or "false",
		Enabled.LeftLeg and "true" or "false"
	)
	pcall(writefile, CONFIG_FILE, data)
end

loadConfig()

-- // Asset templates (R15 MeshParts pulled from the bundle assets)

local AssetTemplates = {}
local AssetFailAt = {}

local function findMeshPartInAsset(assetId, partName)
	local ok, objects = pcall(function()
		return game:GetObjects("rbxassetid://" .. tostring(assetId))
	end)
	if not ok or type(objects) ~= "table" then
		return nil, objects
	end
	for _, obj in ipairs(objects) do
		if typeof(obj) == "Instance" then
			if obj:IsA("MeshPart") and obj.Name == partName then
				return obj
			end
			for _, d in ipairs(obj:GetDescendants()) do
				if d:IsA("MeshPart") and d.Name == partName then
					return d
				end
			end
		end
	end
	return nil
end

local function getAssetPart(assetId, partName)
	local cache = AssetTemplates[assetId]
	if not cache then
		cache = {}
		AssetTemplates[assetId] = cache
	end
	if cache[partName] ~= nil then
		return cache[partName] or nil
	end
	local key = tostring(assetId) .. ":" .. partName
	local lastFail = AssetFailAt[key]
	if lastFail and (os.clock() - lastFail) < 10 then
		return nil
	end
	local part, err = findMeshPartInAsset(assetId, partName)
	if part then
		cache[partName] = part
		AssetFailAt[key] = nil
		return part
	end
	AssetFailAt[key] = os.clock()
	warn("[KarpiWare] asset part missing: " .. key .. " (" .. tostring(err) .. ")")
	return nil
end

-- // Helpers

local function findFirstNamed(parent, names)
	for _, name in ipairs(names) do
		local inst = parent:FindFirstChild(name)
		if inst then
			return inst
		end
	end
	return nil
end

local function stripExtras(part)
	for _, c in ipairs(part:GetDescendants()) do
		if c:IsA("Attachment")
			or c:IsA("WrapTarget")
			or c:IsA("WrapLayer")
			or c:IsA("Vector3Value")
			or c:IsA("StringValue")
			or c:IsA("Script")
			or c:IsA("LocalScript")
			or c:IsA("ModuleScript")
		then
			c:Destroy()
		end
	end
end

local function newRecord(feature)
	return {
		feature = feature,
		hidden = {},
		conns = {},
		parts = {},
		follows = {},
		host = nil,
	}
end

local function hidePart(record, part)
	if not part or not part:IsA("BasePart") then
		return
	end
	local orig = part.Transparency
	record.hidden[#record.hidden + 1] = { part = part, orig = orig }
	part.Transparency = 1
	local conn = part:GetPropertyChangedSignal("Transparency"):Connect(function()
		if part.Parent and part.Transparency ~= 1 then
			part.Transparency = 1
		end
	end)
	record.conns[#record.conns + 1] = conn
end

-- No welds: a dead Humanoid's joints get stripped (and the engine/game keeps
-- stripping any new WeldConstraint on the corpse), which used to make the
-- heartbeat tear down and rebuild the overlay every tick. Following the host
-- part's CFrame rigidly each rendered frame keeps the mesh glued to the rig
-- both alive and dead, with no joint for BreakJoints to take away.
local function addFollow(record, host, part)
	if not (record and host and part) then
		return
	end
	record.follows[#record.follows + 1] = {
		part = part,
		host = host,
		rel = host.CFrame:Inverse() * part.CFrame,
	}
end

local function removeRecord(record)
	if not record then
		return
	end
	for _, conn in ipairs(record.conns) do
		pcall(function()
			conn:Disconnect()
		end)
	end
	for _, h in ipairs(record.hidden) do
		if h.part and h.part.Parent then
			pcall(function()
				h.part.Transparency = h.orig
			end)
		end
	end
	if record.folder and record.folder.Parent then
		pcall(function()
			record.folder:Destroy()
		end)
	end
	for _, p in ipairs(record.parts) do
		if p and p.Parent then
			pcall(function()
				p:Destroy()
			end)
		end
	end
end

local function newFolder(name, parent)
	local folder = Instance.new("Folder")
	folder.Name = name
	folder.Parent = parent or Workspace
	return folder
end

-- Humanoid body scales (R15). Missing values fall back to 1 (blocky default).
local function getBodyScale(char)
	local scale = Vector3.new(1, 1, 1)
	if not char then
		return scale
	end
	local hum = char:FindFirstChildOfClass("Humanoid")
	if not hum then
		return scale
	end
	local function read(name)
		local v = hum:FindFirstChild(name)
		if v and v:IsA("NumberValue") then
			local n = tonumber(v.Value)
			if n and n > 0 then
				return math.clamp(n, 0.25, 3)
			end
		end
		return 1
	end
	return Vector3.new(read("BodyWidthScale"), read("BodyHeightScale"), read("BodyDepthScale"))
end

local function scaleEquals(a, b)
	if not (a and b) then
		return false
	end
	return math.abs(a.X - b.X) < 0.0005
		and math.abs(a.Y - b.Y) < 0.0005
		and math.abs(a.Z - b.Z) < 0.0005
end

local function scaleCFrame(cf, s)
	local p = cf.Position
	return CFrame.new(p.X * s.X, p.Y * s.Y, p.Z * s.Z) * cf.Rotation
end

-- Clone an R15 bundle MeshPart and pin one of its rig attachments to anchorWorld.
-- The mesh is scaled by the character's body scale factors around that anchor.
local function createOverlay(template, attachmentName, anchorWorld, name, folder, scale)
	local att = template:FindFirstChild(attachmentName)
	if not att or not att:IsA("Attachment") or not anchorWorld then
		return nil
	end
	local s = scale or Vector3.new(1, 1, 1)
	local relCF = scaleCFrame(att.CFrame, s)
	local nativeSize = template.Size
	local part = template:Clone()
	part.Name = name
	stripExtras(part)
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.Massless = true
	part.Transparency = 0
	part.Size = Vector3.new(nativeSize.X * s.X, nativeSize.Y * s.Y, nativeSize.Z * s.Z)
	part.CFrame = anchorWorld * relCF:Inverse()
	part.Parent = folder
	return part
end

local function anchorFromRig(host, attachmentName)
	if not host then
		return nil
	end
	local att = host:FindFirstChild(attachmentName)
	if att and att:IsA("Attachment") then
		return att.WorldCFrame
	end
	return host.CFrame * CFrame.new(0, host.Size.Y * 0.5, 0)
end

-- // R6 overlay (native R6 mesh coordinates, same placement CharacterMesh gives)

local function createR6Overlay(host, meshId, name, folder, scale)
	local s = scale or Vector3.new(1, 1, 1)
	local part = Instance.new("Part")
	part.Name = name
	part.Size = Vector3.new(1, 1, 1)
	part.CFrame = host.CFrame
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.Massless = true
	part.Transparency = 0
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth

	local mesh = Instance.new("SpecialMesh")
	mesh.MeshType = Enum.MeshType.FileMesh
	mesh.MeshId = meshId
	mesh.TextureId = R6_TEXTURE
	mesh.Scale = s
	mesh.Parent = part

	part.Parent = folder
	return part
end

-- // Feature appliers

local function applyHeadless(char)
	local head = char:FindFirstChild("Head")
	if not head or not head:IsA("BasePart") then
		return nil
	end
	local rec = newRecord("Headless")
	hidePart(rec, head)
	return rec
end

local function applyRightLegR15(char, scale)
	local upper = char:FindFirstChild("RightUpperLeg")
	if not upper or not upper:IsA("BasePart") then
		return nil
	end
	local template = getAssetPart(KORBLOX_R15_RIGHT_ASSET, "RightUpperLeg")
	if not template then
		return nil
	end
	local folder = newFolder("Karpi_RightLeg", char)
	local rec = newRecord("RightLeg")
	rec.folder = folder
	rec.host = upper

	local overlay = createOverlay(
		template,
		"RightHipRigAttachment",
		anchorFromRig(upper, "RightHipRigAttachment"),
		"Karpi_RightLeg_Overlay",
		folder,
		scale
	)
	if not overlay then
		removeRecord(rec)
		return nil
	end
	rec.parts[#rec.parts + 1] = overlay

	-- Right leg is the short single upper blade; lower + foot stay hidden.
	hidePart(rec, upper)
	hidePart(rec, char:FindFirstChild("RightLowerLeg"))
	hidePart(rec, char:FindFirstChild("RightFoot"))
	addFollow(rec, upper, overlay)
	return rec
end

local function applyRightLegR6(char, scale)
	local host = findFirstNamed(char, { "Right Leg", "RightLeg" })
	if not host or not host:IsA("BasePart") then
		return nil
	end
	local folder = newFolder("Karpi_RightLeg", char)
	local rec = newRecord("RightLeg")
	rec.folder = folder
	rec.host = host
	local overlay = createR6Overlay(host, R6_RIGHT_MESH, "Karpi_RightLeg_Overlay", folder, scale)
	rec.parts[#rec.parts + 1] = overlay
	hidePart(rec, host)
	addFollow(rec, host, overlay)
	return rec
end

local function applyRightLeg(char, scale)
	if char:FindFirstChild("RightUpperLeg") then
		return applyRightLegR15(char, scale)
	end
	return applyRightLegR6(char, scale)
end

local function applyLeftLegR15(char, scale)
	local upper = char:FindFirstChild("LeftUpperLeg")
	if not upper or not upper:IsA("BasePart") then
		return nil
	end
	local s = scale or Vector3.new(1, 1, 1)
	local upperTemplate = getAssetPart(KORBLOX_R15_LEFT_ASSET, "LeftUpperLeg")
	local lowerTemplate = getAssetPart(KORBLOX_R15_LEFT_ASSET, "LeftLowerLeg")
	if not (upperTemplate and lowerTemplate) then
		return nil
	end
	local upperKnee = upperTemplate:FindFirstChild("LeftKneeRigAttachment")
	if not upperKnee or not upperKnee:IsA("Attachment") then
		return nil
	end

	local folder = newFolder("Karpi_LeftLeg", char)
	local rec = newRecord("LeftLeg")
	rec.folder = folder
	rec.host = upper

	local upperOverlay = createOverlay(
		upperTemplate,
		"LeftHipRigAttachment",
		anchorFromRig(upper, "LeftHipRigAttachment"),
		"Karpi_LeftLeg_Upper",
		folder,
		s
	)
	if not upperOverlay then
		removeRecord(rec)
		return nil
	end
	rec.parts[#rec.parts + 1] = upperOverlay

	local lowerHost = char:FindFirstChild("LeftLowerLeg")
	local lowerAnchor = (lowerHost and lowerHost:IsA("BasePart"))
		and anchorFromRig(lowerHost, "LeftKneeRigAttachment")
		or nil
	if not lowerAnchor then
		lowerAnchor = upperOverlay.CFrame * scaleCFrame(upperKnee.CFrame, s)
	end
	local lowerOverlay = createOverlay(
		lowerTemplate,
		"LeftKneeRigAttachment",
		lowerAnchor,
		"Karpi_LeftLeg_Lower",
		folder,
		s
	)
	if not lowerOverlay then
		removeRecord(rec)
		return nil
	end
	rec.parts[#rec.parts + 1] = lowerOverlay

	hidePart(rec, upper)
	hidePart(rec, lowerHost)
	hidePart(rec, char:FindFirstChild("LeftFoot"))
	addFollow(rec, upper, upperOverlay)
	addFollow(rec, (lowerHost and lowerHost:IsA("BasePart")) and lowerHost or upper, lowerOverlay)
	return rec
end

local function applyLeftLegR6(char, scale)
	local host = findFirstNamed(char, { "Left Leg", "LeftLeg" })
	if not host or not host:IsA("BasePart") then
		return nil
	end
	local folder = newFolder("Karpi_LeftLeg", char)
	local rec = newRecord("LeftLeg")
	rec.folder = folder
	rec.host = host
	local overlay = createR6Overlay(host, R6_LEFT_MESH, "Karpi_LeftLeg_Overlay", folder, scale)
	rec.parts[#rec.parts + 1] = overlay
	hidePart(rec, host)
	addFollow(rec, host, overlay)
	return rec
end

local function applyLeftLeg(char, scale)
	if char:FindFirstChild("LeftUpperLeg") then
		return applyLeftLegR15(char, scale)
	end
	return applyLeftLegR6(char, scale)
end

local function applyFeature(char, key, scale)
	if key == "Headless" then
		return applyHeadless(char)
	elseif key == "RightLeg" then
		return applyRightLeg(char, scale)
	elseif key == "LeftLeg" then
		return applyLeftLeg(char, scale)
	end
	return nil
end

-- // Reconcile desired state against the live character (re-applies after every respawn)

local function clearApplied()
	for _, key in ipairs(FEATURES) do
		if Applied[key] then
			removeRecord(Applied[key])
			Applied[key] = nil
		end
	end
	Applied.char = nil
end

local AppliedScale = { char = nil, scale = nil }

-- A record is only alive when every piece it owns is still attached to the
-- current character: the hidden parts, the overlay folder/parts and the
-- follow hosts. Games that rebuild or clean the rig can drop any one of those
-- while the old record still exists; without this check the original leg
-- stayed hidden and the Korblox mesh never came back.
local function recordAlive(rec, char)
	if not rec or not char then
		return false
	end
	if rec.hidden[1] == nil then
		return false
	end
	for _, h in ipairs(rec.hidden) do
		local part = h.part
		if not part or not part.Parent or not part:IsDescendantOf(char) then
			return false
		end
		if part.Transparency ~= 1 then
			return false
		end
	end
	if rec.folder then
		if rec.folder.Parent == nil or not rec.folder:IsDescendantOf(char) then
			return false
		end
		if rec.parts[1] == nil then
			return false
		end
		for _, p in ipairs(rec.parts) do
			if not p or p.Parent == nil or not p:IsDescendantOf(char) then
				return false
			end
		end
		if rec.host and (rec.host.Parent == nil or not rec.host:IsDescendantOf(char)) then
			return false
		end
		for _, f in ipairs(rec.follows) do
			if not f.part or not f.host or f.part.Parent == nil or f.host.Parent == nil then
				return false
			end
		end
	end
	return true
end

local function reconcile()
	local char = player.Character
	local scale = getBodyScale(char)
	local scaleChanged = not scaleEquals(scale, AppliedScale.scale)

	if char ~= Applied.char then
		for _, key in ipairs(FEATURES) do
			if Applied[key] then
				removeRecord(Applied[key])
				Applied[key] = nil
			end
		end
		Applied.char = char
		AppliedScale.scale = scale
		scaleChanged = false
	elseif scaleChanged then
		AppliedScale.scale = scale
	end
	if not char then
		return
	end

	for _, key in ipairs(FEATURES) do
		if Enabled[key] then
			local rec = Applied[key]
			local alive = recordAlive(rec, char)
			local stale = scaleChanged and key ~= "Headless"
			if not alive or stale then
				if rec then
					removeRecord(rec)
					Applied[key] = nil
				end
				Applied[key] = applyFeature(char, key, scale)
			end
		elseif Applied[key] then
			removeRecord(Applied[key])
			Applied[key] = nil
		end
	end
end

-- // Mini box UI (KarpiWare palette / xsx font)

local ACCENT = Color3.fromRGB(159, 115, 255)

local uiConnections = {}
local function uiConnect(signal, fn)
	local conn = signal:Connect(fn)
	uiConnections[#uiConnections + 1] = conn
	return conn
end

local gui = Instance.new("ScreenGui")
gui.Name = "KarpiKorbloxMini"
gui.ResetOnSpawn = false
gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
gui.DisplayOrder = 1000
gui.Parent = CoreGui

local box = Instance.new("Frame")
box.Name = "Box"
box.Size = UDim2.new(0, 190, 0, 66)
box.Position = UDim2.new(0, 12, 0, 58)
box.BackgroundColor3 = Color3.fromRGB(30, 30, 30)
box.BorderSizePixel = 0
box.Active = true
box.Visible = false -- no box on join; RightAlt shows it if needed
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

-- Drag by slim top strip
do
	local dragging = false
	local dragStart = Vector2.zero
	local startPos = UDim2.new()
	local dragArea = Instance.new("TextButton")
	dragArea.Name = "DragArea"
	dragArea.BackgroundTransparency = 1
	dragArea.Text = ""
	dragArea.Size = UDim2.new(1, 0, 0, 12)
	dragArea.AutoButtonColor = false
	dragArea.Parent = box

	uiConnect(dragArea.InputBegan, function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1
			or input.UserInputType == Enum.UserInputType.Touch
		then
			dragging = true
			dragStart = input.Position
			startPos = box.Position
		end
	end)
	uiConnect(UserInputService.InputEnded, function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1
			or input.UserInputType == Enum.UserInputType.Touch
		then
			dragging = false
		end
	end)
	uiConnect(UserInputService.InputChanged, function(input)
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
	end)
end

local Toggles = {}

local function addToggle(key, labelText, y)
	local row = Instance.new("TextButton")
	row.Name = key .. "Row"
	row.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
	row.BackgroundTransparency = 1
	row.BorderSizePixel = 0
	row.AutoButtonColor = false
	row.Position = UDim2.new(0, 10, 0, y)
	row.Size = UDim2.new(1, -20, 0, 26)
	row.Text = ""
	row.Parent = box

	local label = Instance.new("TextLabel")
	label.Name = "Label"
	label.BackgroundTransparency = 1
	label.Position = UDim2.new(0, 6, 0, 0)
	label.Size = UDim2.new(1, -48, 1, 0)
	label.Font = Enum.Font.Code
	label.Text = labelText
	label.TextColor3 = Color3.fromRGB(190, 190, 190)
	label.TextSize = 11
	label.TextXAlignment = Enum.TextXAlignment.Left
	label.Parent = row

	local track = Instance.new("Frame")
	track.Name = "Track"
	track.AnchorPoint = Vector2.new(1, 0.5)
	track.Position = UDim2.new(1, -2, 0.5, 0)
	track.Size = UDim2.new(0, 32, 0, 16)
	track.BackgroundColor3 = Color3.fromRGB(58, 58, 58)
	track.BorderSizePixel = 0
	track.Parent = row
	local trackCorner = Instance.new("UICorner")
	trackCorner.CornerRadius = UDim.new(1, 0)
	trackCorner.Parent = track

	local knob = Instance.new("Frame")
	knob.Name = "Knob"
	knob.AnchorPoint = Vector2.new(0, 0.5)
	knob.Position = UDim2.new(0, 2, 0.5, 0)
	knob.Size = UDim2.new(0, 12, 0, 12)
	knob.BackgroundColor3 = Color3.fromRGB(110, 110, 110)
	knob.BorderSizePixel = 0
	knob.Parent = track
	local knobCorner = Instance.new("UICorner")
	knobCorner.CornerRadius = UDim.new(1, 0)
	knobCorner.Parent = knob

	local toggle = { state = false }
	local info = TweenInfo.new(0.13, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut)

	local function refresh(instant)
		local on = toggle.state
		local knobPos = on and UDim2.new(1, -14, 0.5, 0) or UDim2.new(0, 2, 0.5, 0)
		local knobColor = on and ACCENT or Color3.fromRGB(110, 110, 110)
		local trackColor = on and Color3.fromRGB(64, 48, 96) or Color3.fromRGB(58, 58, 58)
		if instant then
			knob.Position = knobPos
			knob.BackgroundColor3 = knobColor
			track.BackgroundColor3 = trackColor
		else
			TweenService:Create(knob, info, { Position = knobPos, BackgroundColor3 = knobColor }):Play()
			TweenService:Create(track, info, { BackgroundColor3 = trackColor }):Play()
		end
		label.TextColor3 = on and Color3.fromRGB(225, 225, 225) or Color3.fromRGB(190, 190, 190)
	end

	function toggle:Set(value)
		local on = value == true
		if self.state == on then
			return
		end
		self.state = on
		refresh(false)
		Enabled[key] = on
		saveConfig()
		reconcile()
	end

	uiConnect(row.MouseButton1Click, function()
		toggle:Set(not toggle.state)
	end)

	toggle.state = Enabled[key] == true
	refresh(true)
	Toggles[key] = toggle
end

addToggle("RightLeg", "Korblox Right Leg", 13)
addToggle("LeftLeg", "Korblox Left Leg", 39)

-- RightAlt shows / hides the box (hidden by default, nothing on join)
uiConnect(UserInputService.InputBegan, function(input, gameProcessed)
	if gameProcessed then
		return
	end
	if input.KeyCode == Enum.KeyCode.RightAlt then
		box.Visible = not box.Visible
	end
end)

-- // Lifecycle

local connections = {}
local function track(conn)
	connections[#connections + 1] = conn
	return conn
end

track(player.CharacterAdded:Connect(function()
	task.delay(0.15, reconcile)
	task.delay(0.8, reconcile)
end))

track(player.CharacterAppearanceLoaded:Connect(function()
	task.defer(reconcile)
	task.delay(0.3, reconcile)
end))

track(player.CharacterRemoving:Connect(function()
	clearApplied()
end))

-- Overlay parts are anchored visual clones tracked to their rig host every
-- rendered frame. Nothing for a death joint-strip or rig rebuild to break.
track(RunService.RenderStepped:Connect(function()
	for _, key in ipairs(FEATURES) do
		local rec = Applied[key]
		if rec and rec.follows then
			for _, f in ipairs(rec.follows) do
				if f.part and f.host and f.part.Parent and f.host.Parent then
					f.part.CFrame = f.host.CFrame * f.rel
				end
			end
		end
	end
end))

local lastHeartbeat = 0
track(RunService.Heartbeat:Connect(function()
	local now = os.clock()
	if now - lastHeartbeat < 0.25 then
		return
	end
	lastHeartbeat = now
	if player.Character ~= Applied.char then
		reconcile()
		return
	end
	if not scaleEquals(getBodyScale(player.Character), AppliedScale.scale) then
		reconcile()
		return
	end
	for _, key in ipairs(FEATURES) do
		if Enabled[key] then
			local rec = Applied[key]
			if rec and not recordAlive(rec, player.Character) then
				removeRecord(rec)
				Applied[key] = nil
			end
			if Applied[key] == nil then
				reconcile()
				break
			end
		elseif Applied[key] then
			reconcile()
			break
		end
	end
end))

local function unload()
	for _, conn in ipairs(connections) do
		pcall(function()
			conn:Disconnect()
		end)
	end
	connections = {}
	for _, conn in ipairs(uiConnections) do
		pcall(function()
			conn:Disconnect()
		end)
	end
	uiConnections = {}
	clearApplied()
	if gui and gui.Parent then
		pcall(function()
			gui:Destroy()
		end)
	end
	_G.__KarpiKorbloxUnload = nil
	_G.__KarpiKorblox = nil
end

_G.__KarpiKorbloxUnload = unload
_G.__KarpiKorblox = {
	set = function(key, value)
		local toggle = Toggles[key]
		if toggle then
			toggle:Set(value == true)
		else
			Enabled[key] = value == true
			reconcile()
		end
	end,
	getState = function()
		return Enabled, Applied
	end,
	reconcile = reconcile,
	unload = unload,
	_apply = applyFeature,
	_remove = removeRecord,
}

-- Headless is always on; apply any enabled state immediately. If autoexec
-- beat the initial load, wait for game.Loaded first so the character rig and
-- bundle assets exist; the Heartbeat poll also catches late spawns.
if not game:IsLoaded() then
	game.Loaded:Wait()
end
reconcile()

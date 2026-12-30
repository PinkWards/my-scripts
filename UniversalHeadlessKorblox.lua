-- KarpiWare | Universal Headless + Korblox Deathspeaker (R15 & R6)
-- Client-side visual only. No replication, no server calls.
--
-- Authentic Deathspeaker leg layout (Korblox bundle 192):
--   Right leg: asset 139607718 -> RightUpperLeg ONLY (short teal blade).
--              RightLowerLeg + RightFoot are Transparency=1 in the bundle and stay hidden.
--   Left leg:  asset 139607673 -> LeftUpperLeg + LeftLowerLeg (ornate bone + ball + teal tip).
--              LeftFoot is Transparency=1 in the bundle and stays hidden.
--   R6: RightLeg CharacterMesh mesh 101851696, LeftLeg mesh 101851582, texture 101851254.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local CoreGui = game:GetService("CoreGui")
local Workspace = game:GetService("Workspace")

local player = Players.LocalPlayer
local XSX_URL = "https://raw.githubusercontent.com/Consistt/Ui/main/UnLeaked"

if type(_G.__KarpiKorbloxUnload) == "function" then
	pcall(_G.__KarpiKorbloxUnload)
end

local KORBLOX_R15_RIGHT_ASSET = 139607718
local KORBLOX_R15_LEFT_ASSET = 139607673
local R6_RIGHT_MESH = "rbxassetid://101851696"
local R6_LEFT_MESH = "rbxassetid://101851582"
local R6_TEXTURE = "rbxassetid://101851254"

local Enabled = { Headless = false, RightLeg = false, LeftLeg = false }
local Applied = { char = nil, Headless = nil, RightLeg = nil, LeftLeg = nil }

local FEATURES = { "Headless", "RightLeg", "LeftLeg" }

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

local function weldTo(host, part)
	local weld = Instance.new("WeldConstraint")
	weld.Part0 = host
	weld.Part1 = part
	weld.Parent = part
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

local function newFolder(name)
	local folder = Instance.new("Folder")
	folder.Name = name
	folder.Parent = Workspace
	return folder
end

-- Clone an R15 bundle MeshPart and pin one of its rig attachments to anchorWorld.
local function createOverlay(template, attachmentName, anchorWorld, name, folder)
	local att = template:FindFirstChild(attachmentName)
	if not att or not att:IsA("Attachment") or not anchorWorld then
		return nil
	end
	local relCF = att.CFrame
	local part = template:Clone()
	part.Name = name
	stripExtras(part)
	part.Anchored = false
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.Massless = true
	part.Transparency = 0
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

local function createR6Overlay(host, meshId, name, folder)
	local part = Instance.new("Part")
	part.Name = name
	part.Size = Vector3.new(1, 1, 1)
	part.CFrame = host.CFrame
	part.Anchored = false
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
	mesh.Scale = Vector3.new(1, 1, 1)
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

local function applyRightLegR15(char)
	local upper = char:FindFirstChild("RightUpperLeg")
	if not upper or not upper:IsA("BasePart") then
		return nil
	end
	local template = getAssetPart(KORBLOX_R15_RIGHT_ASSET, "RightUpperLeg")
	if not template then
		return nil
	end
	local folder = newFolder("Karpi_RightLeg")
	local rec = newRecord("RightLeg")
	rec.folder = folder

	local overlay = createOverlay(
		template,
		"RightHipRigAttachment",
		anchorFromRig(upper, "RightHipRigAttachment"),
		"Karpi_RightLeg_Overlay",
		folder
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
	weldTo(upper, overlay)
	return rec
end

local function applyRightLegR6(char)
	local host = findFirstNamed(char, { "Right Leg", "RightLeg" })
	if not host or not host:IsA("BasePart") then
		return nil
	end
	local folder = newFolder("Karpi_RightLeg")
	local rec = newRecord("RightLeg")
	rec.folder = folder
	local overlay = createR6Overlay(host, R6_RIGHT_MESH, "Karpi_RightLeg_Overlay", folder)
	rec.parts[#rec.parts + 1] = overlay
	hidePart(rec, host)
	weldTo(host, overlay)
	return rec
end

local function applyRightLeg(char)
	if char:FindFirstChild("RightUpperLeg") then
		return applyRightLegR15(char)
	end
	return applyRightLegR6(char)
end

local function applyLeftLegR15(char)
	local upper = char:FindFirstChild("LeftUpperLeg")
	if not upper or not upper:IsA("BasePart") then
		return nil
	end
	local upperTemplate = getAssetPart(KORBLOX_R15_LEFT_ASSET, "LeftUpperLeg")
	local lowerTemplate = getAssetPart(KORBLOX_R15_LEFT_ASSET, "LeftLowerLeg")
	if not (upperTemplate and lowerTemplate) then
		return nil
	end
	local upperKnee = upperTemplate:FindFirstChild("LeftKneeRigAttachment")
	if not upperKnee or not upperKnee:IsA("Attachment") then
		return nil
	end

	local folder = newFolder("Karpi_LeftLeg")
	local rec = newRecord("LeftLeg")
	rec.folder = folder

	local upperOverlay = createOverlay(
		upperTemplate,
		"LeftHipRigAttachment",
		anchorFromRig(upper, "LeftHipRigAttachment"),
		"Karpi_LeftLeg_Upper",
		folder
	)
	if not upperOverlay then
		removeRecord(rec)
		return nil
	end
	rec.parts[#rec.parts + 1] = upperOverlay

	local kneeWorld = upperOverlay.CFrame * upperKnee.CFrame
	local lowerOverlay = createOverlay(
		lowerTemplate,
		"LeftKneeRigAttachment",
		kneeWorld,
		"Karpi_LeftLeg_Lower",
		folder
	)
	if not lowerOverlay then
		removeRecord(rec)
		return nil
	end
	rec.parts[#rec.parts + 1] = lowerOverlay

	local lowerHost = char:FindFirstChild("LeftLowerLeg")
	hidePart(rec, upper)
	hidePart(rec, lowerHost)
	hidePart(rec, char:FindFirstChild("LeftFoot"))
	weldTo(upper, upperOverlay)
	weldTo((lowerHost and lowerHost:IsA("BasePart")) and lowerHost or upper, lowerOverlay)
	return rec
end

local function applyLeftLegR6(char)
	local host = findFirstNamed(char, { "Left Leg", "LeftLeg" })
	if not host or not host:IsA("BasePart") then
		return nil
	end
	local folder = newFolder("Karpi_LeftLeg")
	local rec = newRecord("LeftLeg")
	rec.folder = folder
	local overlay = createR6Overlay(host, R6_LEFT_MESH, "Karpi_LeftLeg_Overlay", folder)
	rec.parts[#rec.parts + 1] = overlay
	hidePart(rec, host)
	weldTo(host, overlay)
	return rec
end

local function applyLeftLeg(char)
	if char:FindFirstChild("LeftUpperLeg") then
		return applyLeftLegR15(char)
	end
	return applyLeftLegR6(char)
end

local function applyFeature(char, key)
	if key == "Headless" then
		return applyHeadless(char)
	elseif key == "RightLeg" then
		return applyRightLeg(char)
	elseif key == "LeftLeg" then
		return applyLeftLeg(char)
	end
	return nil
end

-- // Reconcile desired toggle state against the live character

local function clearApplied()
	for _, key in ipairs(FEATURES) do
		if Applied[key] then
			removeRecord(Applied[key])
			Applied[key] = nil
		end
	end
	Applied.char = nil
end

local function reconcile()
	local char = player.Character
	if char ~= Applied.char then
		for _, key in ipairs(FEATURES) do
			if Applied[key] then
				removeRecord(Applied[key])
				Applied[key] = nil
			end
		end
		Applied.char = char
	end
	if not char then
		return
	end

	for _, key in ipairs(FEATURES) do
		if Enabled[key] then
			local rec = Applied[key]
			local alive = rec ~= nil and (rec.folder == nil or rec.folder.Parent ~= nil)
			if not alive then
				if rec then
					removeRecord(rec)
					Applied[key] = nil
				end
				Applied[key] = applyFeature(char, key)
			end
		elseif Applied[key] then
			removeRecord(Applied[key])
			Applied[key] = nil
		end
	end
end

-- // UI (KarpiWare / xsx Lib)

local loaded, library = pcall(function()
	return loadstring(game:HttpGet(XSX_URL))()
end)
if not loaded or type(library) ~= "table" then
	warn("[KarpiWare] failed to load xsx lib: " .. tostring(library))
	return
end

library.rank = "developer"
library.title = "KarpiWare | Headless & Korblox"

local Window = library:Init()
local Tab = Window:NewTab("Visuals")
Tab:NewSection("Character")
Tab:NewLabel("R15 / R6 auto-detected. Menu key: RightAlt", "left")

local Toggles = {}
local function addToggle(key, label)
	Toggles[key] = Tab:NewToggle(label, false, function(state)
		Enabled[key] = state == true
		reconcile()
	end)
end
addToggle("Headless", "Headless Head")
addToggle("RightLeg", "Korblox Right Leg")
addToggle("LeftLeg", "Korblox Left Leg")

Tab:NewSection("Info")
Tab:NewLabel("Deathspeaker legs: right = short blade, left = ornate bone.", "left")
Tab:NewLabel("Toggles restore your original character parts when off.", "left")

-- // Lifecycle

local connections = {}
local function track(conn)
	connections[#connections + 1] = conn
	return conn
end

track(player.CharacterAdded:Connect(function()
	task.delay(0.15, reconcile)
end))

track(player.CharacterRemoving:Connect(function()
	-- Old character is going away; drop references so the next one reapplies clean.
	clearApplied()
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
	for _, key in ipairs(FEATURES) do
		if Enabled[key] then
			local rec = Applied[key]
			if rec and rec.folder and rec.folder.Parent == nil then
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
	clearApplied()
	local screen = CoreGui:FindFirstChild("screen")
	if screen then
		pcall(function()
			screen:Destroy()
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

-- Apply any state that was set before the UI existed.
reconcile()

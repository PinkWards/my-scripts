-- KarpiWare Velo Hub — client-side helper for Velo (PlaceId 140143617091915)
-- Load: loadstring(game:HttpGet("https://raw.githubusercontent.com/PinkWards/my-scripts/main/Velo.lua"))()

local PLACE_ID = 140143617091915
local VERSION = "1.0"
local G = getgenv()

-- Re-execution: restore stock bike config, remove drawings, close previous UI.
if type(G.__VeloHubCleanup) == "function" then
    pcall(G.__VeloHubCleanup)
end

if game.PlaceId ~= PLACE_ID then
    warn("[KarpiWare Velo] Wrong place (" .. tostring(game.PlaceId) .. "), expected " .. PLACE_ID)
    return
end

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local CoreGui = game:GetService("CoreGui")
local LocalPlayer = Players.LocalPlayer

-- KarpiWare V5 UI stack (xsx Lib). Original biggaboy212 host is dead; fall back to mirror.
local LIBRARY_URLS = {
    "https://raw.githubusercontent.com/biggaboy212/Libraries/main/newproj2/xsx%20Lib%20Source.lua",
    "https://raw.githubusercontent.com/wuhaz/xsx-Library/main/Arsenal%20s",
}

local library
for _, url in ipairs(LIBRARY_URLS) do
    local ok, result = pcall(function()
        return loadstring(game:HttpGet(url))()
    end)
    if ok and type(result) == "table" and type(result.Init) == "function" then
        library = result
        break
    end
end
if not library then
    warn("[KarpiWare Velo] KarpiWare UI library load failed")
    return
end

library.title = "KarpiWare | Velo  v" .. VERSION
library.headerColor = Color3.fromRGB(159, 115, 255)
library.companyColor = Color3.fromRGB(198, 198, 198)
library.acientColor = Color3.fromRGB(159, 115, 255)

local Notif = library:InitNotifications()
local Init = library:Init()
Init:UpdateKeybind(Enum.KeyCode.End)

local function notify(text, kind)
    pcall(function()
        Notif:Notify(text, 3, kind or "information")
    end)
end

local Watermark = library:Watermark("KarpiWare | Velo  v" .. VERSION)
pcall(function()
    Watermark:Text("KarpiWare | Velo  v" .. VERSION)
end)

-- Shared game module. Ride/Dynamics/Drivetrain read these fields every step.
local Velo = ReplicatedStorage:WaitForChild("Velo", 15)
local BikeConfig
if Velo then
    local ok, mod = pcall(require, Velo:WaitForChild("BikeConfig", 10))
    if ok and type(mod) == "table" then BikeConfig = mod end
end

local CONFIG_KEYS = {
    "MaxSpeed", "SprintPower", "CruisePower", "SprintForce", "CruiseForce",
    "Drag", "TuckDrag", "SuperDrag", "Rolling", "RailDrag", "OffRoadDrag",
    "NoFalls", "Drain", "ClimbDrain", "WindCost", "JumpCost", "Recover", "EasyRecover",
}
local originals = {}
if BikeConfig then
    for _, key in ipairs(CONFIG_KEYS) do
        if BikeConfig[key] ~= nil then originals[key] = BikeConfig[key] end
    end
end

local SCALE = (BikeConfig and BikeConfig.Scale) or 3.25

local state = {
    speedEnabled = false,
    speedMultiplier = 2,
    noFalls = false,
    infiniteStamina = false,
    esp = true,
    tracers = false,
    espDistance = 600,
}

local function setConfig(key, value)
    if BikeConfig and originals[key] ~= nil then
        BikeConfig[key] = value
    end
end

local function applyConfig()
    if not BikeConfig then return end

    local mult = 1
    if state.speedEnabled then
        mult = state.speedMultiplier
        if mult < 1 then mult = 1 end
    end

    -- Equilibrium speed scales as (power / drag)^(1/3). Power * mult and
    -- drag / mult^2 gives roughly mult-times top speed.
    setConfig("MaxSpeed", originals.MaxSpeed and originals.MaxSpeed * mult)
    local powerScale = 1 + (mult - 1) * 0.9
    if originals.SprintPower then setConfig("SprintPower", originals.SprintPower * powerScale) end
    if originals.CruisePower then setConfig("CruisePower", originals.CruisePower * powerScale) end
    local forceScale = 1 + (mult - 1) * 0.25
    if originals.SprintForce then setConfig("SprintForce", originals.SprintForce * forceScale) end
    if originals.CruiseForce then setConfig("CruiseForce", originals.CruiseForce * forceScale) end

    local dragScale = 1 / (mult * mult)
    for _, key in ipairs({ "Drag", "TuckDrag", "SuperDrag", "Rolling", "RailDrag", "OffRoadDrag" }) do
        if originals[key] then setConfig(key, originals[key] * dragScale) end
    end

    setConfig("NoFalls", state.noFalls or originals.NoFalls == true)

    if state.infiniteStamina then
        setConfig("Drain", 0)
        setConfig("ClimbDrain", 0)
        setConfig("WindCost", 0)
        setConfig("JumpCost", 0)
        if originals.Recover then setConfig("Recover", math.max(originals.Recover, 80)) end
        if originals.EasyRecover then setConfig("EasyRecover", math.max(originals.EasyRecover, 80)) end
    else
        setConfig("Drain", originals.Drain)
        setConfig("ClimbDrain", originals.ClimbDrain)
        setConfig("WindCost", originals.WindCost)
        setConfig("JumpCost", originals.JumpCost)
        setConfig("Recover", originals.Recover)
        setConfig("EasyRecover", originals.EasyRecover)
    end
end

local function restoreConfig()
    if not BikeConfig then return end
    for key, value in pairs(originals) do
        pcall(function() BikeConfig[key] = value end)
    end
end

applyConfig()

-- ESP ------------------------------------------------------------------------
local espCache = {}
local MAX_ESP_RIDERS = 64

local function removeEspObject(obj)
    if not obj then return end
    for _, drawing in pairs(obj) do
        if drawing and drawing.Remove then
            pcall(function() drawing:Remove() end)
        end
    end
end

local function isLocalModel(model)
    if model.Name == LocalPlayer.Name or model.Name == LocalPlayer.DisplayName then
        return true
    end
    local char = LocalPlayer.Character
    return char ~= nil and (model == char or model:IsDescendantOf(char))
end

local function createEspObjects()
    local box = Drawing.new("Square")
    box.Filled = false
    box.Thickness = 1
    box.Color = Color3.fromRGB(255, 92, 92)
    box.Transparency = 1
    box.Visible = false

    local name = Drawing.new("Text")
    name.Center = true
    name.Size = 14
    name.Color = Color3.fromRGB(255, 255, 255)
    name.Outline = true
    name.OutlineColor = Color3.fromRGB(0, 0, 0)
    name.Visible = false

    local dist = Drawing.new("Text")
    dist.Center = true
    dist.Size = 12
    dist.Color = Color3.fromRGB(255, 220, 120)
    dist.Outline = true
    dist.OutlineColor = Color3.fromRGB(0, 0, 0)
    dist.Visible = false

    local tracer = Drawing.new("Line")
    tracer.Thickness = 1
    tracer.Color = Color3.fromRGB(255, 92, 92)
    tracer.Transparency = 0.6
    tracer.Visible = false

    return { box = box, name = name, dist = dist, tracer = tracer }
end

local BOX_CORNERS = {
    Vector3.new(-1, -1, -1), Vector3.new(1, -1, -1),
    Vector3.new(-1, 1, -1),  Vector3.new(1, 1, -1),
    Vector3.new(-1, -1, 1),  Vector3.new(1, -1, 1),
    Vector3.new(-1, 1, 1),   Vector3.new(1, 1, 1),
}

local function updateEsp()
    local cam = workspace.CurrentCamera
    if not cam then return end

    local viewport = cam.ViewportSize
    local active = {}

    if state.esp and viewport.X > 0 and viewport.Y > 0 then
        local camPos = cam.CFrame.Position
        local shown = 0

        for _, model in ipairs(workspace:GetChildren()) do
            if shown >= MAX_ESP_RIDERS then break end
            if model:IsA("Model") and not isLocalModel(model) then
                local frame = model:FindFirstChild("Frame")
                local rider = model:FindFirstChild("Rider")
                if frame and frame:IsA("BasePart") and rider then
                    local delta = frame.Position - camPos
                    local distance = delta.Magnitude
                    if distance <= state.espDistance then
                        local ok, cf, size = pcall(function()
                            local c, s = model:GetBoundingBox()
                            return c, s
                        end)
                        if ok and cf and size then
                            local half = size * 0.5
                            local minX, minY = math.huge, math.huge
                            local maxX, maxY = -math.huge, -math.huge
                            local projected = 0

                            for i = 1, 8 do
                                local corner = cf * Vector3.new(
                                    BOX_CORNERS[i].X * half.X,
                                    BOX_CORNERS[i].Y * half.Y,
                                    BOX_CORNERS[i].Z * half.Z
                                )
                                local screen = cam:WorldToViewportPoint(corner)
                                if screen.Z > 0 then
                                    projected = projected + 1
                                    if screen.X < minX then minX = screen.X end
                                    if screen.X > maxX then maxX = screen.X end
                                    if screen.Y < minY then minY = screen.Y end
                                    if screen.Y > maxY then maxY = screen.Y end
                                end
                            end

                            if projected > 0
                                and maxX > 0 and maxY > 0
                                and minX < viewport.X and minY < viewport.Y
                                and maxX > minX and maxY > minY then
                                shown = shown + 1
                                active[model] = true

                                local obj = espCache[model]
                                if not obj then
                                    obj = createEspObjects()
                                    espCache[model] = obj
                                end

                                local width = maxX - minX
                                local height = maxY - minY
                                local centerX = (minX + maxX) * 0.5

                                obj.box.Position = Vector2.new(minX, minY)
                                obj.box.Size = Vector2.new(width, height)
                                obj.box.Visible = true

                                obj.name.Text = model.Name
                                obj.name.Position = Vector2.new(centerX, minY - 16)
                                obj.name.Visible = true

                                obj.dist.Text = string.format("%dm", math.max(0, math.floor(distance / SCALE + 0.5)))
                                obj.dist.Position = Vector2.new(centerX, maxY + 2)
                                obj.dist.Visible = true

                                if state.tracers then
                                    obj.tracer.From = Vector2.new(viewport.X * 0.5, viewport.Y)
                                    obj.tracer.To = Vector2.new(centerX, maxY)
                                    obj.tracer.Visible = true
                                else
                                    obj.tracer.Visible = false
                                end
                            end
                        end
                    end
                end
            end
        end
    end

    for model, obj in pairs(espCache) do
        if not active[model] then
            removeEspObject(obj)
            espCache[model] = nil
        end
    end
end

-- UI -------------------------------------------------------------------------
local RidingTab = Init:NewTab("Riding")
local EspTab = Init:NewTab("ESP")

RidingTab:NewSection("Bike Config")

RidingTab:NewToggle("Speed Boost", state.speedEnabled, function(value)
    state.speedEnabled = value
    applyConfig()
    notify(value and "Speed Boost ON" or "Speed Boost OFF", value and "success" or "information")
end)

RidingTab:NewSlider("Speed Multiplier", "x", false, "/", { min = 1, max = 5, default = state.speedMultiplier }, function(value)
    state.speedMultiplier = math.clamp(value, 1, 5)
    applyConfig()
end)

RidingTab:NewToggle("No Falls", state.noFalls, function(value)
    state.noFalls = value
    applyConfig()
    notify(value and "No Falls ON" or "No Falls OFF", value and "success" or "information")
end)

RidingTab:NewToggle("Infinite Stamina", state.infiniteStamina, function(value)
    state.infiniteStamina = value
    applyConfig()
    notify(value and "Infinite Stamina ON" or "Infinite Stamina OFF", value and "success" or "information")
end)

RidingTab:NewSection("Rider ESP")

RidingTab:NewSlider("ESP Distance", " studs", false, "/", { min = 100, max = 1500, default = state.espDistance }, function(value)
    state.espDistance = value
end)

EspTab:NewSection("Player ESP")

EspTab:NewToggle("Rider ESP", state.esp, function(value)
    state.esp = value
    notify(value and "Rider ESP ON" or "Rider ESP OFF", value and "success" or "information")
end)

EspTab:NewToggle("Tracers", state.tracers, function(value)
    state.tracers = value
end)

-- Public API and cleanup -----------------------------------------------------
local api = {
    state = state,
    config = BikeConfig,
    originals = originals,
    apply = applyConfig,
    restore = restoreConfig,
}

function api.setSpeed(enabled, multiplier)
    if multiplier ~= nil then
        state.speedMultiplier = math.clamp(multiplier, 1, 5)
    end
    state.speedEnabled = enabled == true
    applyConfig()
end

function api.setNoFalls(enabled)
    state.noFalls = enabled == true
    applyConfig()
end

function api.setInfiniteStamina(enabled)
    state.infiniteStamina = enabled == true
    applyConfig()
end

function api.setEsp(enabled)
    state.esp = enabled == true
end

function api.stats()
    local count = 0
    for _ in pairs(espCache) do count = count + 1 end
    return {
        speedEnabled = state.speedEnabled,
        speedMultiplier = state.speedMultiplier,
        noFalls = state.noFalls,
        infiniteStamina = state.infiniteStamina,
        esp = state.esp,
        tracers = state.tracers,
        espDistance = state.espDistance,
        espDrawn = count,
        maxSpeed = BikeConfig and BikeConfig.MaxSpeed or nil,
        stockMaxSpeed = originals.MaxSpeed,
        stockNoFalls = originals.NoFalls,
    }
end

function api.dump()
    if not BikeConfig then return {} end
    local out = {}
    for _, key in ipairs(CONFIG_KEYS) do
        out[key] = BikeConfig[key]
    end
    return out
end

G.VeloHub = api

local renderConn = RunService.RenderStepped:Connect(updateEsp)

local cleaned = false
local function cleanup()
    if cleaned then return end
    cleaned = true
    if renderConn then
        pcall(function() renderConn:Disconnect() end)
        renderConn = nil
    end
    for model, obj in pairs(espCache) do
        removeEspObject(obj)
        espCache[model] = nil
    end
    restoreConfig()
    pcall(function() Init:Remove() end)
    for _, name in ipairs({ "watermark", "Notifications" }) do
        local gui = CoreGui:FindFirstChild(name)
        if gui then pcall(function() gui:Destroy() end) end
    end
    if G.__VeloHubCleanup == cleanup then G.__VeloHubCleanup = nil end
    if G.VeloHub == api then G.VeloHub = nil end
end

G.__VeloHubCleanup = cleanup

notify("KarpiWare Velo loaded — End toggles the menu", "success")
print("[KarpiWare Velo] loaded | speed, no falls, stamina, rider ESP | End toggles the menu")

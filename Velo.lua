-- KarpiWare Velo Hub — client-side helper for Velo (PlaceId 140143617091915)
-- Load: loadstring(game:HttpGet("https://raw.githubusercontent.com/PinkWards/my-scripts/main/Velo.lua"))()

local PLACE_ID = 140143617091915
local VERSION = "1.6"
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

-- Shared game modules. Ride/Dynamics/Drivetrain read BikeConfig every step.
local Velo = ReplicatedStorage:WaitForChild("Velo", 15)
local BikeConfig
local Dynamics
if Velo then
    local ok, mod = pcall(require, Velo:WaitForChild("BikeConfig", 10))
    if ok and type(mod) == "table" then BikeConfig = mod end

    local ok2, dyn = pcall(require, Velo:WaitForChild("Dynamics", 10))
    if ok2 and type(dyn) == "table" then Dynamics = dyn end
end

local CONFIG_KEYS = {
    "MaxSpeed", "SprintPower", "CruisePower", "SprintForce", "CruiseForce",
    "SuperDrive", "Drag", "TuckDrag", "SuperDrag", "Rolling", "RailDrag", "OffRoadDrag",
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

-- Speed cap scales to 2x stock at 5x (~230 km/h). Thrust is fed into the
-- simulation before Dynamics.step so course progress, collisions and the
-- speedometer all read the same real speed.
local function capMultiplier(mult)
    mult = math.clamp(mult or 1, 1, 5)
    return 1 + (mult - 1) * 0.25
end

local function speedCap(mult)
    local stock = originals.MaxSpeed or 32
    return stock * capMultiplier(mult)
end

local function setConfig(key, value)
    if BikeConfig and originals[key] ~= nil then
        BikeConfig[key] = value
    end
end

local function applyConfig()
    if not BikeConfig then return end

    local mult = 1
    if state.speedEnabled then
        mult = math.clamp(state.speedMultiplier, 1, 5)
    end

    local capMult = capMultiplier(mult)
    setConfig("MaxSpeed", originals.MaxSpeed and originals.MaxSpeed * capMult)

    local powerScale = mult
    if originals.SprintPower then setConfig("SprintPower", originals.SprintPower * powerScale) end
    if originals.CruisePower then setConfig("CruisePower", originals.CruisePower * powerScale) end

    local forceScale = 1 + (mult - 1) * 0.5
    if originals.SprintForce then setConfig("SprintForce", originals.SprintForce * forceScale) end
    if originals.CruiseForce then setConfig("CruiseForce", originals.CruiseForce * forceScale) end

    -- Dynamics.speed force multiplies sprint thrust by SuperDrive once above
    -- ~6 m/s (0.22 stock = 22% thrust). Lift it toward 1.0 with the multiplier.
    if originals.SuperDrive then
        local superDrive = originals.SuperDrive
        if mult > 1 then
            superDrive = superDrive + (1 - superDrive) * (mult - 1) / 4
        end
        setConfig("SuperDrive", superDrive)
    end

    -- Lower aero/rolling resistance with the cap so stock physics also
    -- reaches the raised ceiling instead of fighting the multiplier.
    local dragScale = 1 / (capMult * capMult)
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

-- Gameplay hooks. NoFalls only guards two wipeout paths in the stock module;
-- other paths (missed jumps, traffic, contact) can still write the crash state.
-- Wrap the module functions and scrub the state after every step.
local dynamicsOriginals = {}
local dynamicsInstalled = false
local lastBoostApplied = 0
local lastStepSpeed = nil
local lastRestored = 0

local function clearCrashState(a1)
    a1.down = 0
    a1.crash = 0
    a1.cooldown = 0
    a1.crushed = 0
    a1.rebound = 0
    a1.exposure = 0
    a1.reason = nil
end

local function installDynamicsHooks()
    if not Dynamics or dynamicsInstalled then return end
    dynamicsInstalled = true

    for _, name in ipairs({ "step", "fall", "crash", "wobble", "struck" }) do
        local orig = Dynamics[name]
        if type(orig) == "function" then
            dynamicsOriginals[name] = orig

            if name == "step" then
                Dynamics.step = function(a1, a2, a3)
                    local dt = tonumber(a3) or (BikeConfig and BikeConfig.Step) or 0.016
                    local braking = type(a2) == "table" and a2.brake == true

                    -- No-falls guard: tune.god disables crash/wobble/struck, and
                    -- a temporary ghost flag makes the traffic/peer contact block
                    -- skip (that block rewrites speed to the car's along-speed).
                    local prevGhost = nil
                    local forcedGhost = false
                    if type(a1) == "table" and state.noFalls then
                        a1.tune = a1.tune or {}
                        a1.tune.god = true
                        local currentGhost = tonumber(a1.ghost) or 0
                        if currentGhost <= 0 then
                            prevGhost = a1.ghost
                            a1.ghost = 1
                            forcedGhost = true
                        end
                    end

                    -- Thrust is injected BEFORE the stock step so Dynamics
                    -- integrates that speed into s, x, collisions and the HUD.
                    if type(a1) == "table" and state.speedEnabled and not braking then
                        local mult = math.clamp(state.speedMultiplier, 1, 5)
                        local cap = speedCap(mult)
                        local current = tonumber(a1.speed) or 0

                        -- Ride.rideClub scrubs ~10% of speed once per rendered
                        -- frame while pedaling (outside Dynamics.step). Undo that
                        -- drop so the thrust actually accumulates across frames.
                        local pedaling = type(a2) == "table"
                            and (a2.pedal == true or a2.sprint == true)
                        if state.noFalls and pedaling and lastStepSpeed
                            and current > 0.3 and current < lastStepSpeed - 0.03
                            and current >= lastStepSpeed * 0.5 then
                            lastRestored = lastRestored + (lastStepSpeed - current)
                            current = lastStepSpeed
                            a1.speed = current
                        end

                        if mult > 1 and current > 0.3 then
                            -- (mult - 1) * 5 m/s^2: 5x adds 20 m/s per second,
                            -- reaching the 64 m/s cap in ~3 seconds.
                            local pushed = math.min(cap, current + (mult - 1) * 5.0 * dt)
                            lastBoostApplied = lastBoostApplied + (pushed - current)
                            a1.speed = pushed
                        end
                    end

                    local results = table.pack(orig(a1, a2, a3))

                    if type(a1) == "table" then
                        if forcedGhost then
                            a1.ghost = prevGhost
                        end

                        if state.noFalls then
                            clearCrashState(a1)
                        end

                        if state.speedEnabled then
                            lastStepSpeed = tonumber(a1.speed)
                        else
                            lastStepSpeed = nil
                        end

                        if state.infiniteStamina then
                            a1.energy = (BikeConfig and BikeConfig.Energy) or 100
                            a1.tired = false
                            a1.load = 0
                        end
                    end

                    return table.unpack(results, 1, results.n)
                end
            else
                Dynamics[name] = function(a1, ...)
                    if state.noFalls then
                        if name == "struck" then return false end
                        return nil
                    end
                    return orig(a1, ...)
                end
            end
        end
    end
end

local function restoreDynamicsHooks()
    if not Dynamics or not dynamicsInstalled then return end
    for name, orig in pairs(dynamicsOriginals) do
        pcall(function() Dynamics[name] = orig end)
    end
    table.clear(dynamicsOriginals)
    dynamicsInstalled = false
end

installDynamicsHooks()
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
    box.Thickness = 2
    box.Color = Color3.fromRGB(255, 72, 72)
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
    tracer.Thickness = 1.5
    tracer.Color = Color3.fromRGB(255, 72, 72)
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

-- Racer rigs live either directly under Workspace or inside a lobby/race
-- Folder. Rebuild a bounded container list once a second; never walk the
-- whole map's parts on the render path.
local containerCache = { workspace }
local nextContainerScan = 0

local function refreshContainers(now)
    if now < nextContainerScan then return end
    nextContainerScan = now + 1.0

    table.clear(containerCache)
    containerCache[1] = workspace

    local budget = 300
    local visited = 0
    local queue = { { workspace, 0 } }
    local head = 1
    while head <= #queue and visited < budget do
        local entry = queue[head]
        head = head + 1
        local parent, depth = entry[1], entry[2]
        if depth < 3 then
            local ok, children = pcall(function() return parent:GetChildren() end)
            if ok and children then
                for _, child in ipairs(children) do
                    visited = visited + 1
                    if visited >= budget then break end
                    if child:IsA("Folder") then
                        containerCache[#containerCache + 1] = child
                        queue[#queue + 1] = { child, depth + 1 }
                    elseif child:IsA("Model") then
                        -- Only descend into small grouping models, not map geometry.
                        local okCount, count = pcall(function() return #child:GetChildren() end)
                        if okCount and count <= 16 and not child:FindFirstChild("Frame") then
                            queue[#queue + 1] = { child, depth + 1 }
                        end
                    end
                end
            end
        end
    end
end

local function findRacerModels(now)
    refreshContainers(now)
    local models = {}
    local seen = {}

    local function consider(child)
        if seen[child] or not child:IsA("Model") or isLocalModel(child) then return end
        local frame = child:FindFirstChild("Frame")
        local rider = child:FindFirstChild("Rider")
        if frame and frame:IsA("BasePart") and rider then
            seen[child] = true
            models[#models + 1] = child
        end
    end

    for _, container in ipairs(containerCache) do
        if container and container.Parent ~= nil then
            local ok, children = pcall(function() return container:GetChildren() end)
            if ok and children then
                for _, child in ipairs(children) do
                    if #models >= MAX_ESP_RIDERS then return models end
                    consider(child)
                end
            end
        end
    end
    return models
end

local function updateEsp()
    local cam = workspace.CurrentCamera
    if not cam then return end

    local viewport = cam.ViewportSize
    local active = {}
    local now = os.clock()

    if state.esp and viewport.X > 0 and viewport.Y > 0 then
        local camPos = cam.CFrame.Position
        local shown = 0

        for _, model in ipairs(findRacerModels(now)) do
            if shown >= MAX_ESP_RIDERS then break end
            local frame = model:FindFirstChild("Frame")
            if frame and frame:IsA("BasePart") then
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
    state.speedMultiplier = math.clamp(math.floor(value), 1, 5)
    applyConfig()
end)

RidingTab:NewToggle("No Falls / No Crash", state.noFalls, function(value)
    state.noFalls = value
    applyConfig()
    notify(value and "No Falls / No Crash ON" or "No Falls / No Crash OFF", value and "success" or "information")
end)

RidingTab:NewToggle("Infinite Stamina", state.infiniteStamina, function(value)
    state.infiniteStamina = value
    applyConfig()
    notify(value and "Infinite Stamina ON" or "Infinite Stamina OFF", value and "success" or "information")
end)

EspTab:NewSection("Player ESP")

EspTab:NewToggle("Rider ESP", state.esp, function(value)
    state.esp = value
    notify(value and "Rider ESP ON" or "Rider ESP OFF", value and "success" or "information")
end)

EspTab:NewToggle("Tracers", state.tracers, function(value)
    state.tracers = value
end)

EspTab:NewSlider("ESP Distance", " studs", false, "/", { min = 100, max = 2000, default = state.espDistance }, function(value)
    state.espDistance = math.clamp(math.floor(value), 100, 2000)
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
        state.speedMultiplier = math.clamp(math.floor(multiplier), 1, 5)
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

function api.setEspDistance(value)
    state.espDistance = math.clamp(math.floor(value), 100, 2000)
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
        boostCap = speedCap(state.speedEnabled and state.speedMultiplier or 1),
        boostAdded = lastBoostApplied,
        scrubRestored = lastRestored,
        stockNoFalls = originals.NoFalls,
        dynamicsHooked = dynamicsInstalled,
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
    restoreDynamicsHooks()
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

notify("KarpiWare Velo v" .. VERSION .. " loaded — End toggles the menu", "success")
print("[KarpiWare Velo] v" .. VERSION .. " loaded | speed, no falls/crash, stamina, rider ESP | End toggles the menu")

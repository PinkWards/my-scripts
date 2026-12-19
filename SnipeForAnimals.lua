-- Snipe For Animals (place 134649509355224): animal/flyer/player/station ESP,
-- silent shot via the game's own ShotFx + HerdShoot remotes, auto hunt,
-- auto AFK farm (boost + upgrade), auto claim (trails / event / free chest),
-- scope aim helper, Lucky Snipe switch, status HUD, WindUI menu.
-- Toggle menu: RightShift. Hold the Shoot Bind to fire the nearest target.
-- Console: getgenv().SnipeAnimals.stats() / .shootNearest() / .scopeAim() /
--          .standOnLine() / .goToStation() / .claim() / .redeem("code") /
--          .shutdown()

local SNIPE_PLACE = 134649509355224
if game.PlaceId ~= SNIPE_PLACE then
    warn("[SnipeAnimals] place " .. tostring(game.PlaceId) .. " is not Snipe For Animals - refusing to load")
    return
end

-- Re-run guard: a second copy would stack ESP drawings, two WindUI windows
-- and two shot loops firing the same remotes. Every run tears the old one down.
local G = getgenv()
if type(G.__SnipeAnimalsShutdown) == "function" then
    pcall(G.__SnipeAnimalsShutdown)
    task.wait(0.15)
end

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UIS = game:GetService("UserInputService")
local HS = game:GetService("HttpService")
local CollectionService = game:GetService("CollectionService")
local RS = game:GetService("ReplicatedStorage")
local LP = Players.LocalPlayer

local CONFIG = {
    -- ESP. Drawing labels: animal name, tier, distance. Flyers are the
    -- ShotTarget-tagged FrostWeather balls; stations are the AFK pads.
    Enabled = true,
    EspAnimals = true,
    EspOnlyShootable = false,   -- hide animals outside the open scope range
    EspFlyers = true,
    EspPlayers = true,
    EspStations = true,
    EspTracers = false,
    EspHud = true,
    EspMaxDist = 1200,
    EspTiers = {},              -- filled below: every tier on by default

    -- Shooting. Shots go out as the game's own pair: ShotFx:FireServer(hitPos)
    -- then HerdShoot:FireServer(herdId, lucky, seq). The server still does the
    -- line / range / kill-lock checks, so this fires real, normal shots.
    AutoHunt = false,           -- leave training, stand on the scope line, fire
    AutoShoot = false,          -- fire only, no repositioning
    AutoShootBind = "E",        -- hold this key to fire the nearest target
    ShootRange = 450,           -- studs from the camera
    ShotGap = 4.2,              -- seconds between accepted shots
    WaitBackoff = 3.5,          -- first backoff after a "Wait" refusal
    MaxWaitBackoff = 12,        -- cap; the server kill lock tops out at 12s
    LuckySnipe = false,         -- mirrors the game's LuckySnipeSwitch state

    -- AFK farm.
    AutoAfk = false,            -- leave training, walk back onto your station pad
    AutoBoost = false,          -- tap the boost prompt while training
    AutoUpgrade = false,        -- buys the station upgrade (spends cash)
    BoostInterval = 0.25,
    AfkUpgradeInterval = 2.0,

    -- Auto claim.
    AutoClaim = false,
    ClaimInterval = 20,         -- seconds between claim sweeps

    ConfigVersion = 2,
}

local TIER_ORDER = {
    "Common", "Uncommon", "Rare", "Epic", "Legendary", "Mythic", "Humanoid",
    "Secret", "Ancient", "Divine", "Ethereal", "Cosmic", "Eternal", "Infinite",
    "Mystery", "Scaled", "Event",
}
local TIER_COLOR = {
    Common    = Color3.fromRGB(176, 184, 192),
    Uncommon  = Color3.fromRGB(108, 209, 108),
    Rare      = Color3.fromRGB(90, 169, 255),
    Epic      = Color3.fromRGB(182, 108, 255),
    Legendary = Color3.fromRGB(255, 178, 77),
    Mythic    = Color3.fromRGB(255, 92, 122),
    Humanoid  = Color3.fromRGB(255, 211, 108),
    Secret    = Color3.fromRGB(255, 77, 77),
    Ancient   = Color3.fromRGB(77, 255, 176),
    Divine    = Color3.fromRGB(255, 224, 102),
    Ethereal  = Color3.fromRGB(184, 240, 255),
    Cosmic    = Color3.fromRGB(255, 122, 217),
    Eternal   = Color3.fromRGB(255, 255, 255),
    Infinite  = Color3.fromRGB(255, 61, 203),
    Mystery   = Color3.fromRGB(154, 140, 255),
    Scaled    = Color3.fromRGB(255, 158, 68),
    Event     = Color3.fromRGB(0, 229, 255),
}
for _, tier in ipairs(TIER_ORDER) do CONFIG.EspTiers[tier] = true end

local ConfigPath = "SnipeAnimals/Ollie.json"
local function saveConfig()
    if not writefile then return end
    pcall(function()
        if isfolder and not isfolder("SnipeAnimals") then makefolder("SnipeAnimals") end
        writefile(ConfigPath, HS:JSONEncode(CONFIG))
    end)
end

local function loadConfig()
    local has = false
    pcall(function() has = isfile and isfile(ConfigPath) end)
    if not has or not readfile then return end
    local ok, data = pcall(function() return HS:JSONDecode(readfile(ConfigPath)) end)
    if not ok or type(data) ~= "table" then return end
    for k, v in pairs(data) do
        if CONFIG[k] ~= nil and type(v) == type(CONFIG[k]) then
            if k == "EspTiers" then
                local set = {}
                for tier in pairs(v) do
                    if TIER_COLOR[tier] then set[tier] = true end
                end
                CONFIG.EspTiers = set
            else
                CONFIG[k] = v
            end
        end
    end
    CONFIG.ConfigVersion = 2
end
loadConfig()
saveConfig()

local Runtime = {alive = true, connections = {}}
local function trackConn(c)
    if c then table.insert(Runtime.connections, c) end
    return c
end
local spawnTask = task.spawn

local function rootOf(plr)
    local c = plr and plr.Character
    return c and c:FindFirstChild("HumanoidRootPart")
end

local function bigNum(n)
    n = tonumber(n) or 0
    if n >= 1e12 then return string.format("%.2fT", n / 1e12) end
    if n >= 1e9 then return string.format("%.2fB", n / 1e9) end
    if n >= 1e6 then return string.format("%.2fM", n / 1e6) end
    if n >= 1e3 then return string.format("%.1fK", n / 1e3) end
    return tostring(math.floor(n))
end

-- ============ GAME MODULES / REMOTES ============
local Remotes = RS:WaitForChild("Remotes", 10)
local Shared = RS:WaitForChild("Shared", 10)
local Client = LP:WaitForChild("PlayerScripts"):WaitForChild("Client", 10)

local function tryRequire(mod, label)
    if not mod then
        warn("[SnipeAnimals] missing module: " .. label)
        return nil
    end
    local ok, result = pcall(require, mod)
    if not ok then
        warn("[SnipeAnimals] require failed: " .. label .. " (" .. tostring(result) .. ")")
        return nil
    end
    return result
end

local Scope = tryRequire(Client and Client:FindFirstChild("Scope"), "Client.Scope")
local Travel = tryRequire(Client and Client:FindFirstChild("Travel"), "Client.Travel")
local LuckySwitch = tryRequire(Client and Client:FindFirstChild("LuckySnipeSwitch"), "Client.LuckySnipeSwitch")
local ScopeReach = tryRequire(Shared and Shared:FindFirstChild("ScopeReach"), "Shared.ScopeReach")
local Eggs = tryRequire(Shared and Shared:FindFirstChild("Eggs"), "Shared.Eggs")
local Lucky = tryRequire(Shared and Shared:FindFirstChild("LuckySnipe"), "Shared.LuckySnipe")
local AnimalIndex = tryRequire(Shared and Shared:FindFirstChild("AnimalIndex"), "Shared.AnimalIndex")

local function remote(name)
    if not Remotes then return nil end
    local r = Remotes:FindFirstChild(name)
    if r and (r:IsA("RemoteEvent") or r:IsA("RemoteFunction")) then return r end
    return nil
end

local R = {
    ShotFx = remote("ShotFx"),
    HerdShoot = remote("HerdShoot"),
    HerdKill = remote("HerdKill"),
    HerdRefused = remote("HerdRefused"),
    ShotTarget = remote("ShotTarget"),
    FrostFlyerCaught = remote("FrostFlyerCaught"),
    AfkLeave = remote("AfkLeave"),
    AfkBoost = remote("AfkBoost"),
    AfkUpgrade = remote("AfkUpgrade"),
    FreeChestClaim = remote("FreeChestClaim"),
    ClaimTrail = remote("ClaimTrail"),
    EventRsvpAsk = remote("EventRsvpAsk"),
    EventClaim = remote("EventClaim"),
    RedeemCode = remote("RedeemCode"),
}

local Stats = {
    kills = 0,
    refuses = 0,
    flyers = 0,
    lastKillName = "-",
    lastKillTier = "-",
    lastRefuse = "-",
    lastShotAt = 0,
    lastKillAt = 0,
    waitUntil = 0,
    waitStreak = 0,
    killed = {},
}

local shotSeq = 0

local function luckyOn()
    if LuckySwitch and type(LuckySwitch.isOn) == "function" then
        local ok, v = pcall(LuckySwitch.isOn)
        if ok then return v == true end
    end
    if Lucky and type(Lucky.isOn) == "function" then
        local ok, v = pcall(Lucky.isOn, LP)
        if ok then return v == true end
    end
    return false
end

local function tierOf(animalName)
    if Eggs and type(Eggs.tierOf) == "function" then
        local ok, tier = pcall(Eggs.tierOf, animalName)
        if ok and type(tier) == "string" and TIER_COLOR[tier] then return tier end
    end
    return "Common"
end

local function canShootZ(z)
    if ScopeReach and type(ScopeReach.canShoot) == "function" then
        local ok, allowed = pcall(ScopeReach.canShoot, LP, z)
        if ok then return allowed == true end
    end
    return true
end

local function headOf(model)
    local head = model:FindFirstChild("Head")
    if head and head:IsA("BasePart") then return head end
    local best, bestSize = nil, nil
    for _, d in ipairs(model:GetDescendants()) do
        if d:IsA("BasePart") and d.Name ~= "Hitbox" and d.Transparency < 1 then
            local s = d.Size.X * d.Size.Y * d.Size.Z
            if not bestSize or s > bestSize then best, bestSize = d, s end
        end
    end
    return best
end

local function nearestAnimal(maxDist, shootableOnly)
    local hv = workspace:FindFirstChild("HerdView")
    local cam = workspace.CurrentCamera
    if not hv or not cam then return nil end
    local best, bestPart, bestDist, bestId
    for _, model in ipairs(hv:GetChildren()) do
        local id = model:GetAttribute("HerdId")
        if id and not Stats.killed[id] then
            local part = headOf(model)
            if part then
                local dist = (part.Position - cam.CFrame.Position).Magnitude
                local allowed = dist <= maxDist and (not shootableOnly or canShootZ(part.Position.Z))
                if allowed and (not bestDist or dist < bestDist) then
                    best, bestPart, bestDist, bestId = model, part, dist, id
                end
            end
        end
    end
    return best, bestPart, bestDist, bestId
end

local function nearestFlyer(maxDist)
    local cam = workspace.CurrentCamera
    if not cam then return nil end
    local best, bestDist
    for _, part in ipairs(CollectionService:GetTagged("ShotTarget")) do
        if part:IsA("BasePart") and part:IsDescendantOf(workspace) and part.Transparency < 1 then
            local dist = (part.Position - cam.CFrame.Position).Magnitude
            if dist <= maxDist and (not bestDist or dist < bestDist) then
                best, bestDist = part, dist
            end
        end
    end
    return best, bestDist
end

local function shootAnimal(model, part)
    if not model or not part or not R.ShotFx or not R.HerdShoot then return false end
    local id = model:GetAttribute("HerdId")
    if not id then return false end
    shotSeq = shotSeq + 1
    Stats.lastShotAt = os.clock()
    pcall(function() R.ShotFx:FireServer(part.Position) end)
    task.wait(0.05)
    pcall(function() R.HerdShoot:FireServer(id, luckyOn(), shotSeq) end)
    return true
end

local function shootFlyer(part)
    if not part or not R.ShotTarget then return false end
    Stats.lastShotAt = os.clock()
    pcall(function() R.ShotTarget:FireServer(part, part.Position) end)
    return true
end

-- ============ SCOPE LINE / STATION ============
local function lineInfo()
    if not ScopeReach then return nil end
    local ok, lines = pcall(ScopeReach.lines)
    if not ok or type(lines) ~= "table" or not lines[1] then return nil end
    local ok2, pos, facing = pcall(ScopeReach.lineOf, lines[1])
    if not ok2 or not pos or not facing then return nil end
    return pos, facing
end

local function nearLine(tolerance)
    local pos = lineInfo()
    local root = rootOf(LP)
    if not pos or not root then return false end
    return (root.Position - pos).Magnitude <= (tolerance or 14)
end

local function standOnLine()
    if not Travel or type(Travel.stand) ~= "function" then return false end
    local pos, facing = lineInfo()
    if not pos or not facing then return false end
    local ok = pcall(Travel.stand, CFrame.lookAt(pos, pos + facing))
    return ok
end

local function myStation()
    local afk = workspace:FindFirstChild("AfkStations")
    if not afk then return nil end
    local byName = afk:FindFirstChild(tostring(LP.UserId))
    if byName then return byName end
    for _, m in ipairs(afk:GetChildren()) do
        if m:IsA("Model") and m:GetAttribute("Owner") == LP.UserId then return m end
    end
    return nil
end

local function goToStation()
    if not Travel or type(Travel.stand) ~= "function" then return false end
    local st = myStation()
    if not st then return false end
    local origin = st:GetAttribute("Origin")
    local cf = typeof(origin) == "CFrame" and origin or CFrame.new(st:GetPivot().Position)
    return pcall(Travel.stand, cf)
end

local function leaveTraining()
    if not LP:GetAttribute("AfkTraining") then return true end
    if not R.AfkLeave then return false end
    pcall(function() R.AfkLeave:FireServer() end)
    local t0 = os.clock()
    while Runtime.alive and LP:GetAttribute("AfkTraining") and os.clock() - t0 < 2 do
        task.wait(0.1)
    end
    return not LP:GetAttribute("AfkTraining")
end

local function aimAngles(worldPos)
    local cam = workspace.CurrentCamera
    if not cam then return nil end
    local dir = (worldPos - cam.CFrame.Position)
    if dir.Magnitude < 1e-4 then return nil end
    dir = dir.Unit
    return math.atan2(-dir.X, -dir.Z), math.asin(math.clamp(dir.Y, -1, 1))
end

-- ============ REMOTE SIGNALS ============
if R.HerdKill then
    trackConn(R.HerdKill.OnClientEvent:Connect(function(herdId, userId, animalName, size, mutation)
        if userId ~= LP.UserId then return end
        Stats.kills = Stats.kills + 1
        Stats.lastKillAt = os.clock()
        Stats.waitStreak = 0
        Stats.killed[herdId] = os.clock()
        Stats.lastKillName = tostring(animalName or "?")
        Stats.lastKillTier = tierOf(Stats.lastKillName)
        if type(mutation) == "string" and mutation ~= "" then
            Stats.lastKillTier = Stats.lastKillTier .. "/" .. mutation
        end
    end))
end

if R.HerdRefused then
    trackConn(R.HerdRefused.OnClientEvent:Connect(function(herdId, reason)
        Stats.refuses = Stats.refuses + 1
        Stats.lastRefuse = tostring(reason)
        if reason == "Wait" then
            Stats.waitStreak = Stats.waitStreak + 1
            local wait = math.min(CONFIG.MaxWaitBackoff, CONFIG.WaitBackoff * Stats.waitStreak)
            Stats.waitUntil = os.clock() + wait
        elseif reason == "Line" then
            Stats.waitUntil = os.clock() + 0.5
        elseif reason == "Far" then
            Stats.waitUntil = os.clock() + 1.0
        end
    end))
end

if R.FrostFlyerCaught then
    trackConn(R.FrostFlyerCaught.OnClientEvent:Connect(function()
        Stats.flyers = Stats.flyers + 1
    end))
end

if R.FreeChestClaim then
    trackConn(R.FreeChestClaim.OnClientEvent:Connect(function(reply)
        if reply == "join" then
            print("[SnipeAnimals] free chest needs the group join prompt - claim it in the game UI")
        elseif reply == "claimed" then
            print("[SnipeAnimals] free chest claimed")
        end
    end))
end

-- ============ ESP DRAWINGS ============
local hasDrawing = type(Drawing) == "table" and type(Drawing.new) == "function"
if not hasDrawing then
    warn("[SnipeAnimals] Drawing library missing - ESP disabled, HUD and shot loops continue")
end

local esp = {animals = {}, flyers = {}, players = {}, stations = {}}

local function newText(color)
    if not hasDrawing then return nil end
    local ok, d = pcall(function()
        local t = Drawing.new("Text")
        t.Size = 14
        t.Center = true
        t.Outline = true
        t.OutlineColor = Color3.fromRGB(0, 0, 0)
        t.Color = color or Color3.fromRGB(255, 255, 255)
        t.Visible = false
        return t
    end)
    return ok and d or nil
end

local function newLine()
    if not hasDrawing then return nil end
    local ok, d = pcall(function()
        local l = Drawing.new("Line")
        l.Thickness = 1
        l.Color = Color3.fromRGB(255, 255, 255)
        l.Visible = false
        return l
    end)
    return ok and d or nil
end

local function dropEntry(e)
    if not e then return end
    if e.text then pcall(function() e.text:Remove() end) end
    if e.line then pcall(function() e.line:Remove() end) end
end

local function makeEntry()
    return {text = newText(), line = newLine()}
end

local function scanAnimals(stamp)
    local hv = workspace:FindFirstChild("HerdView")
    if not hv then return end
    for _, model in ipairs(hv:GetChildren()) do
        if model:IsA("Model") and model:GetAttribute("HerdId") then
            local e = esp.animals[model]
            if not e then
                e = makeEntry()
                esp.animals[model] = e
            end
            e.seen = stamp
        end
    end
    for model, e in pairs(esp.animals) do
        if e.seen ~= stamp or not model.Parent then
            dropEntry(e)
            esp.animals[model] = nil
        end
    end
end

local function scanFlyers(stamp)
    for _, part in ipairs(CollectionService:GetTagged("ShotTarget")) do
        if part:IsA("BasePart") and part:IsDescendantOf(workspace) then
            local e = esp.flyers[part]
            if not e then
                e = makeEntry()
                esp.flyers[part] = e
            end
            e.seen = stamp
        end
    end
    for part, e in pairs(esp.flyers) do
        if e.seen ~= stamp or not part.Parent then
            dropEntry(e)
            esp.flyers[part] = nil
        end
    end
end

local function scanPlayers(stamp)
    for _, plr in ipairs(Players:GetPlayers()) do
        if plr ~= LP then
            local e = esp.players[plr]
            if not e then
                e = makeEntry()
                esp.players[plr] = e
            end
            e.seen = stamp
        end
    end
    for plr, e in pairs(esp.players) do
        if e.seen ~= stamp or not plr.Parent then
            dropEntry(e)
            esp.players[plr] = nil
        end
    end
end

local function scanStations(stamp)
    local afk = workspace:FindFirstChild("AfkStations")
    if not afk then return end
    for _, model in ipairs(afk:GetChildren()) do
        if model:IsA("Model") then
            local e = esp.stations[model]
            if not e then
                e = makeEntry()
                esp.stations[model] = e
            end
            e.seen = stamp
        end
    end
    for model, e in pairs(esp.stations) do
        if e.seen ~= stamp or not model.Parent then
            dropEntry(e)
            esp.stations[model] = nil
        end
    end
end

local scanStamp = 0
local lastScanAt = 0

local function scanEsp()
    local now = os.clock()
    if now - lastScanAt < 0.25 then return end
    lastScanAt = now
    scanStamp = scanStamp + 1
    pcall(scanAnimals, scanStamp)
    pcall(scanFlyers, scanStamp)
    pcall(scanPlayers, scanStamp)
    pcall(scanStations, scanStamp)
end

local function drawLabel(e, worldPos, color, label, maxDist, tracerColor)
    local cam = workspace.CurrentCamera
    if not e or not e.text or not cam then return end
    local vp = cam.ViewportSize
    local sp, onScreen = cam:WorldToViewportPoint(worldPos)
    local dist = (worldPos - cam.CFrame.Position).Magnitude
    local visible = onScreen and sp.Z > 0 and dist <= maxDist
    e.text.Text = label
    e.text.Color = color
    e.text.Position = Vector2.new(sp.X, sp.Y - 16)
    e.text.Visible = visible
    if e.line then
        e.line.From = Vector2.new(vp.X / 2, vp.Y)
        e.line.To = Vector2.new(sp.X, sp.Y)
        e.line.Color = tracerColor or color
        e.line.Visible = visible and CONFIG.EspTracers
    end
end

local function renderEsp()
    if not hasDrawing then return end
    if not CONFIG.Enabled then
        for _, map in pairs(esp) do
            for _, e in pairs(map) do
                if e.text then e.text.Visible = false end
                if e.line then e.line.Visible = false end
            end
        end
        return
    end
    local cam = workspace.CurrentCamera
    if not cam then return end

    if CONFIG.EspAnimals then
        for model, e in pairs(esp.animals) do
            local part = headOf(model)
            local id = model:GetAttribute("HerdId")
            local tier = tierOf(model.Name)
            local allowed = CONFIG.EspTiers[tier] ~= false
            if CONFIG.EspOnlyShootable and part then
                allowed = allowed and canShootZ(part.Position.Z)
            end
            if part and id and allowed then
                local dist = (part.Position - cam.CFrame.Position).Magnitude
                local label = string.format("%s [%s] %dm", model.Name, tier, math.floor(dist))
                drawLabel(e, part.Position + Vector3.new(0, 1.2, 0), TIER_COLOR[tier] or Color3.new(1, 1, 1),
                    label, CONFIG.EspMaxDist)
            else
                if e.text then e.text.Visible = false end
                if e.line then e.line.Visible = false end
            end
        end
    else
        for _, e in pairs(esp.animals) do
            if e.text then e.text.Visible = false end
            if e.line then e.line.Visible = false end
        end
    end

    if CONFIG.EspFlyers then
        for part, e in pairs(esp.flyers) do
            local dist = (part.Position - cam.CFrame.Position).Magnitude
            drawLabel(e, part.Position, Color3.fromRGB(0, 229, 255),
                string.format("Flyer %dm", math.floor(dist)), CONFIG.EspMaxDist)
        end
    else
        for _, e in pairs(esp.flyers) do
            if e.text then e.text.Visible = false end
            if e.line then e.line.Visible = false end
        end
    end

    if CONFIG.EspPlayers then
        for plr, e in pairs(esp.players) do
            local char = plr.Character
            local head = char and char:FindFirstChild("Head")
            if head and head:IsA("BasePart") then
                local dist = (head.Position - cam.CFrame.Position).Magnitude
                drawLabel(e, head.Position + Vector3.new(0, 1.2, 0), Color3.fromRGB(255, 255, 255),
                    string.format("%s %dm", plr.Name, math.floor(dist)), CONFIG.EspMaxDist)
            else
                if e.text then e.text.Visible = false end
                if e.line then e.line.Visible = false end
            end
        end
    else
        for _, e in pairs(esp.players) do
            if e.text then e.text.Visible = false end
            if e.line then e.line.Visible = false end
        end
    end

    if CONFIG.EspStations then
        for model, e in pairs(esp.stations) do
            local owner = model:GetAttribute("Owner")
            local display = model:GetAttribute("DisplayName") or model.Name
            local level = model:GetAttribute("Level")
            local active = model:GetAttribute("Active")
            local mine = owner == LP.UserId
            local color = mine and Color3.fromRGB(255, 214, 64)
                or (active and Color3.fromRGB(120, 255, 160) or Color3.fromRGB(210, 210, 220))
            local label = tostring(display)
            if level then label = label .. " Lv" .. tostring(level) end
            if mine then label = label .. " (you)" end
            local pos = model:GetPivot().Position + Vector3.new(0, 6, 0)
            drawLabel(e, pos, color, label, CONFIG.EspMaxDist)
        end
    else
        for _, e in pairs(esp.stations) do
            if e.text then e.text.Visible = false end
            if e.line then e.line.Visible = false end
        end
    end
end

trackConn(RunService.RenderStepped:Connect(function()
    if not Runtime.alive then return end
    pcall(scanEsp)
    pcall(renderEsp)
end))

-- ============ STATUS HUD ============
local hudGui, hudLabel = nil, nil
local hudFps, hudLastFrame = 0, os.clock()

trackConn(RunService.RenderStepped:Connect(function()
    local now = os.clock()
    local dt = now - hudLastFrame
    hudLastFrame = now
    if dt > 0 then hudFps = hudFps * 0.9 + (1 / dt) * 0.1 end
end))

local function hudParent()
    return LP:FindFirstChild("PlayerGui")
end

local function ensureHud()
    if hudGui and hudGui.Parent then return true end
    local parent = hudParent()
    if not parent then return false end
    local existing = parent:FindFirstChild("SnipeAnimalsHud")
    if existing then existing:Destroy() end
    local sg = Instance.new("ScreenGui")
    sg.Name = "SnipeAnimalsHud"
    sg.ResetOnSpawn = false
    sg.IgnoreGuiInset = true
    sg.DisplayOrder = 999999
    local lbl = Instance.new("TextLabel")
    lbl.Name = "Readout"
    lbl.Position = UDim2.fromOffset(10, 44)
    lbl.Size = UDim2.fromOffset(520, 62)
    lbl.BackgroundColor3 = Color3.fromRGB(12, 12, 16)
    lbl.BackgroundTransparency = 0.2
    lbl.BorderSizePixel = 0
    lbl.Font = Enum.Font.Code
    lbl.TextSize = 14
    lbl.TextXAlignment = Enum.TextXAlignment.Left
    lbl.TextYAlignment = Enum.TextYAlignment.Top
    lbl.TextColor3 = Color3.fromRGB(228, 228, 238)
    lbl.TextWrapped = false
    lbl.Text = "Snipe For Animals starting"
    lbl.Parent = sg
    sg.Parent = parent
    hudGui, hudLabel = sg, lbl
    return true
end

local function refreshHud()
    if not CONFIG.EspHud then
        if hudGui then hudGui.Enabled = false end
        return
    end
    if not ensureHud() then return end
    hudGui.Enabled = true
    local waitLeft = math.max(0, Stats.waitUntil - os.clock())
    local root = rootOf(LP)
    local lineState = nearLine(14) and "on" or "off"
    local caught = LP:GetAttribute("Caught")
    local best = LP:GetAttribute("BestCatch")
    local money = LP:GetAttribute("Money") or LP:GetAttribute("Earned")
    local text = string.format(
        "Snipe For Animals  kills %d  refused %d  wait %.1fs  flyers %d\n" ..
        "line %s  afk %s  caught %s  best %s  money %s\n" ..
        "hunt %s  shoot %s  farm %s  claim %s  fps %.0f",
        Stats.kills, Stats.refuses, waitLeft, Stats.flyers,
        lineState, tostring(LP:GetAttribute("AfkTraining") == true),
        tostring(caught or "-"), best and bigNum(best) or "-", money and bigNum(money) or "-",
        CONFIG.AutoHunt and "on" or "off", CONFIG.AutoShoot and "on" or "off",
        CONFIG.AutoAfk and "on" or "off", CONFIG.AutoClaim and "on" or "off",
        hudFps)
    if hudLabel.Text ~= text then hudLabel.Text = text end
    if not root then hudLabel.TextColor3 = Color3.fromRGB(255, 140, 140) end
end

-- ============ AUTO SHOOT / AUTO HUNT ============
local function shootHeld()
    local ok, key = pcall(function() return Enum.KeyCode[CONFIG.AutoShootBind] end)
    if not ok or not key then return false end
    local down = false
    pcall(function() down = UIS:IsKeyDown(key) end)
    return down
end

local function tryShootOnce()
    local now = os.clock()
    if now < Stats.waitUntil then return false end
    if now - Stats.lastShotAt < CONFIG.ShotGap then return false end
    local flyer = nearestFlyer(CONFIG.ShootRange)
    if flyer then
        shootFlyer(flyer)
        return true
    end
    local model, part = nearestAnimal(CONFIG.ShootRange, true)
    if not model or not part then return false end
    shootAnimal(model, part)
    return true
end

spawnTask(function()
    local lastLeaveAt, lastStandAt = 0, 0
    while Runtime.alive do
        local now = os.clock()
        if CONFIG.AutoHunt then
            if LP:GetAttribute("AfkTraining") then
                if now - lastLeaveAt >= 2 then
                    lastLeaveAt = now
                    leaveTraining()
                end
            elseif not nearLine(14) and now - lastStandAt >= 1.5 then
                lastStandAt = now
                standOnLine()
            end
        end
        if now - Stats.lastKillAt > 20 and Stats.waitStreak > 0 then
            Stats.waitStreak = 0
        end
        local wantsShot = CONFIG.AutoHunt or CONFIG.AutoShoot or shootHeld()
        if wantsShot and (not CONFIG.AutoHunt or nearLine(14)) then
            pcall(tryShootOnce)
        end
        task.wait(0.1)
    end
end)

-- ============ AFK FARM ============
spawnTask(function()
    local lastGo, lastBoost, lastUpgrade = 0, 0, 0
    local boostSeq = 0
    while Runtime.alive do
        local now = os.clock()
        if CONFIG.AutoAfk and not LP:GetAttribute("AfkTraining") then
            if now - lastGo >= 2 then
                lastGo = now
                goToStation()
            end
        end
        local training = LP:GetAttribute("AfkTraining") == true
        if CONFIG.AutoBoost and training and now - lastBoost >= CONFIG.BoostInterval then
            lastBoost = now
            boostSeq = boostSeq + 1
            if R.AfkBoost then pcall(function() R.AfkBoost:FireServer(boostSeq) end) end
        end
        if CONFIG.AutoUpgrade and training and now - lastUpgrade >= CONFIG.AfkUpgradeInterval then
            lastUpgrade = now
            if R.AfkUpgrade then pcall(function() R.AfkUpgrade:FireServer() end) end
        end
        task.wait(0.1)
    end
end)

-- ============ AUTO CLAIM ============
local claimStats = {last = "never", trails = 0, event = "none", chest = "none"}

local function claimOnce()
    local out = {}
    -- Trail claims: only stages the game itself marks claimable.
    if AnimalIndex and type(AnimalIndex.claimable) == "function" and R.ClaimTrail then
        local ok, map = pcall(AnimalIndex.claimable, LP)
        if ok and type(map) == "table" then
            local claimed = 0
            for stageName, can in pairs(map) do
                if can and claimed < 20 then
                    claimed = claimed + 1
                    pcall(function() R.ClaimTrail:FireServer(stageName) end)
                    task.wait(0.2)
                end
            end
            claimStats.trails = claimed
            out[#out + 1] = "trails=" .. tostring(claimed)
        end
    end
    -- Event claim: the game's own gate is the EventRsvpReady attribute.
    if R.EventRsvpAsk and R.EventClaim then
        local ok = pcall(function() return R.EventRsvpAsk:InvokeServer() end)
        if ok and LP:GetAttribute("EventRsvpReady") == true then
            local ok2, res = pcall(function() return R.EventClaim:InvokeServer() end)
            claimStats.event = ok2 and tostring(res) or "error"
            out[#out + 1] = "event=" .. claimStats.event
        else
            claimStats.event = "not ready"
            out[#out + 1] = "event=not ready"
        end
    end
    -- Free chest: the server checks proximity, so only fire when near it.
    local spawnFolder = workspace:FindFirstChild("Spawn")
    local chest = spawnFolder and spawnFolder:FindFirstChild("FreeChest")
    local root = rootOf(LP)
    if chest and root and R.FreeChestClaim then
        local chestPos
        pcall(function() chestPos = chest:GetPivot().Position end)
        if chestPos and (chestPos - root.Position).Magnitude <= 30 then
            pcall(function() R.FreeChestClaim:FireServer() end)
            claimStats.chest = "fired"
            out[#out + 1] = "chest=fired"
        else
            claimStats.chest = "far"
        end
    end
    claimStats.last = table.concat(out, " ")
    return claimStats.last
end

spawnTask(function()
    local lastClaim = 0
    while Runtime.alive do
        if CONFIG.AutoClaim and os.clock() - lastClaim >= CONFIG.ClaimInterval then
            lastClaim = os.clock()
            pcall(claimOnce)
        end
        task.wait(1)
    end
end)

-- ============ API ============
local API = {}

function API.stats()
    return string.format(
        "kills=%d refuses=%d flyers=%d lastKill=%s lastRefuse=%s wait=%.1fs hunt=%s shoot=%s afk=%s",
        Stats.kills, Stats.refuses, Stats.flyers, Stats.lastKillName, Stats.lastRefuse,
        math.max(0, Stats.waitUntil - os.clock()), tostring(CONFIG.AutoHunt),
        tostring(CONFIG.AutoShoot), tostring(CONFIG.AutoAfk))
end

function API.shootNearest()
    local model, part, dist = nearestAnimal(CONFIG.ShootRange, true)
    if not model then return false, "no target" end
    return shootAnimal(model, part), model.Name, dist
end

function API.scopeAim()
    if not Scope or type(Scope.enter) ~= "function" then return false, "no Scope module" end
    local model, part = nearestAnimal(CONFIG.ShootRange, true)
    if not part then return false, "no target" end
    local yaw, pitch = aimAngles(part.Position)
    if not yaw then return false, "no camera" end
    local ok, entered, reason = pcall(function()
        return Scope.enter({yaw = yaw, pitch = pitch, introDelay = 0})
    end)
    if not ok then return false, tostring(entered) end
    return entered == true, reason or model.Name
end

function API.exitScope()
    if Scope and type(Scope.exit) == "function" then
        pcall(function() Scope.exit() end)
        return true
    end
    return false
end

function API.standOnLine()
    local ok = standOnLine()
    return ok
end

function API.goToStation()
    return goToStation()
end

function API.leaveTraining()
    return leaveTraining()
end

function API.claim()
    return claimOnce()
end

function API.redeem(code)
    if type(code) ~= "string" or code == "" then return false, "empty code" end
    if not R.RedeemCode then return false, "no RedeemCode remote" end
    local ok, res = pcall(function() return R.RedeemCode:InvokeServer(code) end)
    print("[SnipeAnimals] redeem " .. code .. " -> " .. tostring(ok and res or "error"))
    return ok, res
end

function API.toggleLucky(state)
    local target = state
    if target == nil then target = not luckyOn() end
    if LuckySwitch and type(LuckySwitch.set) == "function" then
        local ok = pcall(LuckySwitch.set, target == true)
        if ok then
            CONFIG.LuckySnipe = target == true
            saveConfig()
            return true, CONFIG.LuckySnipe
        end
    end
    return false, "LuckySnipeSwitch module missing"
end

-- ============ SHUTDOWN ============
local guiWindow, guiVisible = nil, true
local lastGuiToggleAt = -10
local guiTabs = {}
local shootStatusLabel, farmStatusLabel = nil, nil

local function toggleGuiWindow()
    if not guiWindow then return guiVisible end
    local now = os.clock()
    if (now - lastGuiToggleAt) < 0.25 then return guiVisible end
    lastGuiToggleAt = now
    local closed = guiWindow.Closed
    if type(closed) ~= "boolean" then closed = not guiVisible end
    if closed then
        local ok = pcall(function() guiWindow:Open() end)
        if ok then guiVisible = true end
    else
        local ok = pcall(function() guiWindow:Close() end)
        if ok then guiVisible = false end
    end
    return guiVisible
end

local function shutdown()
    if not Runtime.alive then return end
    Runtime.alive = false
    for _, c in ipairs(Runtime.connections) do
        pcall(function() c:Disconnect() end)
    end
    Runtime.connections = {}
    for _, map in pairs(esp) do
        for _, e in pairs(map) do dropEntry(e) end
        for key in pairs(map) do map[key] = nil end
    end
    if hudGui then pcall(function() hudGui:Destroy() end); hudGui, hudLabel = nil, nil end
    if guiWindow then pcall(function() guiWindow:Destroy() end); guiWindow = nil end
    if G.SnipeAnimals and G.SnipeAnimals.shutdown == shutdown then G.SnipeAnimals = nil end
    if G.__SnipeAnimalsShutdown == shutdown then G.__SnipeAnimalsShutdown = nil end
    print("[SnipeAnimals] unloaded")
end
G.__SnipeAnimalsShutdown = shutdown

API.save = saveConfig
API.shutdown = shutdown
API.config = CONFIG
API.statsTable = Stats

-- ============ GUI (WindUI) ============
local GUI_CONTAINER_ORDERS = {
    ["WindUI"] = 100,
    ["WindUI/Dropdowns"] = 110,
    ["WindUI/Notifications"] = 115,
    ["WindUI/Tooltips"] = 120,
}

local function styleGuiContainers()
    local pg = LP:FindFirstChild("PlayerGui")
    if not pg then return 0 end
    local styled = 0
    for _, sg in ipairs(pg:GetChildren()) do
        local order = sg:IsA("ScreenGui") and GUI_CONTAINER_ORDERS[sg.Name] or nil
        if order then
            pcall(function()
                sg.DisplayOrder = order
                sg.IgnoreGuiInset = true
                sg.ResetOnSpawn = false
            end)
            styled = styled + 1
        end
    end
    return styled
end

local function buildGui()
    local urls = {
        "https://github.com/Footagesus/WindUI/releases/latest/download/main.lua",
        "https://raw.githubusercontent.com/Footagesus/WindUI/main/dist/main.lua",
    }
    local pg = LP:FindFirstChild("PlayerGui")
    if pg then
        for _, old in ipairs(pg:GetChildren()) do
            if old:IsA("ScreenGui") and (old.Name == "WindUI" or old.Name:sub(1, 7) == "WindUI/") then
                pcall(function() old:Destroy() end)
            end
        end
    end
    -- This executor's gethui() is a ScreenGui inside CoreGui; a ScreenGui nested
    -- in a ScreenGui is never drawn. Swap the global while the library builds
    -- so its containers start life inside PlayerGui.
    local realGethui = G.gethui
    local swapped = false
    if pg and type(realGethui) == "function" then
        pcall(function() G.gethui = function() return pg end end)
        swapped = G.gethui ~= realGethui
    end
    local WindUI, lastErr = nil, nil
    for _, url in ipairs(urls) do
        local okLib, lib = pcall(function() return loadstring(game:HttpGet(url))() end)
        if okLib and type(lib) == "table" then
            WindUI = lib
            break
        end
        lastErr = lib
        task.wait(2)
    end
    if swapped then pcall(function() G.gethui = realGethui end) end
    if not WindUI then
        warn("[SnipeAnimals] WindUI failed to load (" .. tostring(lastErr) .. ") - ESP continues; use getgenv().SnipeAnimals")
        return
    end
    local window = WindUI:CreateWindow({
        Title = "Snipe For Animals",
        Icon = "crosshair",
        Folder = "SnipeAnimals",
        Size = UDim2.fromOffset(540, 430),
        MinSize = Vector2.new(420, 320),
        Theme = "Dark",
    })
    pcall(function() window.UIElements.Main.Active = false end)
    styleGuiContainers()
    guiWindow = window
    guiVisible = true
    pcall(function()
        window:OnOpen(function() guiVisible = true end)
        window:OnClose(function() guiVisible = false end)
    end)

    -- ---------- ESP tab ----------
    local espTab = window:Tab({Title = "ESP", Icon = "eye"})
    guiTabs[#guiTabs + 1] = espTab

    espTab:Toggle({
        Title = "ESP Enabled",
        Desc = "Master switch for every label and tracer",
        Value = CONFIG.Enabled,
        Callback = function(state) CONFIG.Enabled = state; saveConfig() end,
    })
    espTab:Toggle({
        Title = "Animals",
        Desc = "Name, tier and distance over every HerdView animal",
        Value = CONFIG.EspAnimals,
        Callback = function(state) CONFIG.EspAnimals = state; saveConfig() end,
    })
    espTab:Toggle({
        Title = "Only Shootable",
        Desc = "Hide animals outside the open scope range",
        Value = CONFIG.EspOnlyShootable,
        Callback = function(state) CONFIG.EspOnlyShootable = state; saveConfig() end,
    })
    espTab:Toggle({
        Title = "Flyers",
        Desc = "ShotTarget-tagged event flyers",
        Value = CONFIG.EspFlyers,
        Callback = function(state) CONFIG.EspFlyers = state; saveConfig() end,
    })
    espTab:Toggle({
        Title = "Players",
        Desc = "Player name and distance",
        Value = CONFIG.EspPlayers,
        Callback = function(state) CONFIG.EspPlayers = state; saveConfig() end,
    })
    espTab:Toggle({
        Title = "Stations",
        Desc = "AFK station owner, level and active state",
        Value = CONFIG.EspStations,
        Callback = function(state) CONFIG.EspStations = state; saveConfig() end,
    })
    espTab:Toggle({
        Title = "Tracers",
        Desc = "Lines from screen centre to each target",
        Value = CONFIG.EspTracers,
        Callback = function(state) CONFIG.EspTracers = state; saveConfig() end,
    })
    espTab:Toggle({
        Title = "Status HUD",
        Desc = "On-screen readout: kills, refusals, line, AFK, catch stats",
        Value = CONFIG.EspHud,
        Callback = function(state)
            CONFIG.EspHud = state
            if hudGui and not state then hudGui.Enabled = false end
            saveConfig()
        end,
    })
    espTab:Slider({
        Title = "Max ESP Distance",
        Value = {Min = 100, Max = 2500, Default = CONFIG.EspMaxDist},
        Step = 50,
        Callback = function(v) CONFIG.EspMaxDist = v; saveConfig() end,
    })
    local suppressTierInit = true
    local tierDropdown = espTab:Dropdown({
        Title = "Tiers Shown",
        Desc = "Only the ticked tiers get an animal label",
        Values = TIER_ORDER,
        Multi = true,
        AllowNone = true,
        Callback = function(selected)
            if suppressTierInit then return end
            local set = {}
            if type(selected) == "table" then
                for k, v in pairs(selected) do
                    if type(v) == "string" and TIER_COLOR[v] then set[v] = true end
                    if type(k) == "string" and v and TIER_COLOR[k] then set[k] = true end
                end
            elseif type(selected) == "string" and TIER_COLOR[selected] then
                set[selected] = true
            end
            CONFIG.EspTiers = set
            saveConfig()
        end,
    })
    do
        local initial = {}
        for _, tier in ipairs(TIER_ORDER) do
            if CONFIG.EspTiers[tier] then initial[#initial + 1] = tier end
        end
        pcall(function() tierDropdown:Select(initial) end)
        suppressTierInit = false
    end

    -- ---------- Shoot tab ----------
    local shootTab = window:Tab({Title = "Shoot", Icon = "crosshair"})
    guiTabs[#guiTabs + 1] = shootTab

    shootTab:Toggle({
        Title = "Auto Hunt",
        Desc = "Leave AFK training, stand on the scope line, fire the nearest animal",
        Value = CONFIG.AutoHunt,
        Callback = function(state)
            CONFIG.AutoHunt = state
            saveConfig()
            print("[SnipeAnimals] auto hunt " .. (state and "ON" or "OFF"))
        end,
    })
    shootTab:Toggle({
        Title = "Auto Shoot",
        Desc = "Fire the nearest shootable animal without moving",
        Value = CONFIG.AutoShoot,
        Callback = function(state)
            CONFIG.AutoShoot = state
            saveConfig()
            print("[SnipeAnimals] auto shoot " .. (state and "ON" or "OFF"))
        end,
    })
    shootTab:Dropdown({
        Title = "Shoot Bind",
        Desc = "Hold this key to fire the nearest target",
        Values = {"E", "R", "F", "Q", "G", "C", "V", "LeftAlt"},
        Value = CONFIG.AutoShootBind,
        Callback = function(v) CONFIG.AutoShootBind = v; saveConfig() end,
    })
    shootTab:Slider({
        Title = "Shoot Range",
        Desc = "Studs from the camera; the server still checks the line",
        Value = {Min = 50, Max = 1200, Default = CONFIG.ShootRange},
        Step = 10,
        Callback = function(v) CONFIG.ShootRange = v; saveConfig() end,
    })
    shootTab:Slider({
        Title = "Shot Gap",
        Desc = "Seconds between shots; the server kill lock is 4-12s",
        Value = {Min = 0.4, Max = 15, Default = CONFIG.ShotGap},
        Step = 0.2,
        Callback = function(v) CONFIG.ShotGap = v; saveConfig() end,
    })
    shootTab:Slider({
        Title = "Wait Backoff",
        Desc = "First pause after a Wait refusal, doubles per refusal",
        Value = {Min = 1, Max = 12, Default = CONFIG.WaitBackoff},
        Step = 0.5,
        Callback = function(v) CONFIG.WaitBackoff = v; saveConfig() end,
    })
    shootTab:Toggle({
        Title = "Lucky Snipe",
        Desc = "Mirrors the game's LuckySnipeSwitch toggle",
        Value = luckyOn(),
        Callback = function(state)
            CONFIG.LuckySnipe = state
            saveConfig()
            if LuckySwitch and type(LuckySwitch.set) == "function" then
                pcall(LuckySwitch.set, state)
            end
        end,
    })
    shootTab:Button({
        Title = "Scope Aim Nearest",
        Icon = "focus",
        Callback = function()
            local ok, info = API.scopeAim()
            print("[SnipeAnimals] scope aim -> " .. tostring(ok) .. " " .. tostring(info))
        end,
    })
    shootTab:Button({
        Title = "Exit Scope",
        Icon = "x",
        Callback = function() API.exitScope() end,
    })
    shootStatusLabel = shootTab:Paragraph({
        Title = "Status",
        Desc = "Reading...",
    })

    -- ---------- Farm tab ----------
    local farmTab = window:Tab({Title = "Farm", Icon = "moon"})
    guiTabs[#guiTabs + 1] = farmTab

    farmTab:Toggle({
        Title = "Auto AFK",
        Desc = "Leave training and stand back on your own station pad",
        Value = CONFIG.AutoAfk,
        Callback = function(state)
            CONFIG.AutoAfk = state
            saveConfig()
            print("[SnipeAnimals] auto AFK " .. (state and "ON" or "OFF"))
        end,
    })
    farmTab:Toggle({
        Title = "Auto Boost",
        Desc = "Taps the station boost while training",
        Value = CONFIG.AutoBoost,
        Callback = function(state) CONFIG.AutoBoost = state; saveConfig() end,
    })
    farmTab:Toggle({
        Title = "Auto Upgrade",
        Desc = "Buys the station upgrade while training (spends cash)",
        Value = CONFIG.AutoUpgrade,
        Callback = function(state) CONFIG.AutoUpgrade = state; saveConfig() end,
    })
    farmTab:Toggle({
        Title = "Auto Claim",
        Desc = "Claimable trails, event reward, free chest when nearby",
        Value = CONFIG.AutoClaim,
        Callback = function(state)
            CONFIG.AutoClaim = state
            saveConfig()
            print("[SnipeAnimals] auto claim " .. (state and "ON" or "OFF"))
        end,
    })
    farmTab:Slider({
        Title = "Claim Interval",
        Value = {Min = 5, Max = 120, Default = CONFIG.ClaimInterval},
        Step = 5,
        Callback = function(v) CONFIG.ClaimInterval = v; saveConfig() end,
    })
    farmTab:Button({
        Title = "Stand on Scope Line",
        Icon = "navigation",
        Callback = function() API.standOnLine() end,
    })
    farmTab:Button({
        Title = "Go to My Station",
        Icon = "home",
        Callback = function() API.goToStation() end,
    })
    farmTab:Button({
        Title = "Leave AFK Training",
        Icon = "log-out",
        Callback = function() API.leaveTraining() end,
    })
    farmTab:Button({
        Title = "Claim Now",
        Icon = "gift",
        Callback = function()
            local result = API.claim()
            print("[SnipeAnimals] claim: " .. tostring(result))
        end,
    })
    farmStatusLabel = farmTab:Paragraph({
        Title = "Status",
        Desc = "Reading...",
    })

    -- ---------- Config tab ----------
    local cfgTab = window:Tab({Title = "Config", Icon = "settings"})
    guiTabs[#guiTabs + 1] = cfgTab
    cfgTab:Button({
        Title = "Save Config Now",
        Icon = "save",
        Callback = function() saveConfig(); print("[SnipeAnimals] config saved") end,
    })
    cfgTab:Button({
        Title = "Unload Script",
        Icon = "trash-2",
        Callback = function() shutdown() end,
    })
    cfgTab:Paragraph({
        Title = "Console",
        Desc = "getgenv().SnipeAnimals.stats() / .shootNearest() / .scopeAim() / " ..
            ".standOnLine() / .goToStation() / .claim() / .redeem(\"code\") / .toggleLucky() / .shutdown()",
    })

    print("[SnipeAnimals] GUI loaded (WindUI)")
end

buildGui()

-- RightShift show/hide, debounced, ignored while typing.
trackConn(UIS.InputBegan:Connect(function(input)
    if input.KeyCode ~= Enum.KeyCode.RightShift then return end
    if input.UserInputState ~= Enum.UserInputState.Begin then return end
    if UIS:GetFocusedTextBox() then return end
    toggleGuiWindow()
end))

-- HUD + status paragraphs.
spawnTask(function()
    while Runtime.alive do
        local ok, err = pcall(refreshHud)
        if not ok then
            -- one line per source per 10s, not a burst
            if not refreshHud.last or os.clock() - refreshHud.last > 10 then
                refreshHud.last = os.clock()
                warn("[SnipeAnimals] hud: " .. tostring(err))
            end
        end
        if shootStatusLabel then
            local text = string.format("hunt %s | shoot %s | wait %.1fs | last kill %s | refused %d",
                CONFIG.AutoHunt and "on" or "off", CONFIG.AutoShoot and "on" or "off",
                math.max(0, Stats.waitUntil - os.clock()), Stats.lastKillName, Stats.refuses)
            pcall(function() shootStatusLabel:SetDesc(text) end)
        end
        if farmStatusLabel then
            local text = string.format("afk %s | boost %s | upgrade %s | claim %s | %s",
                CONFIG.AutoAfk and "on" or "off", CONFIG.AutoBoost and "on" or "off",
                CONFIG.AutoUpgrade and "on" or "off", CONFIG.AutoClaim and "on" or "off",
                claimStats.last)
            pcall(function() farmStatusLabel:SetDesc(text) end)
        end
        task.wait(0.25)
    end
end)

G.SnipeAnimals = API

print("[SnipeAnimals] loaded - ESP " .. (CONFIG.Enabled and "on" or "off") ..
    " | auto hunt " .. (CONFIG.AutoHunt and "on" or "off") ..
    " | RightShift menu | getgenv().SnipeAnimals.stats()")

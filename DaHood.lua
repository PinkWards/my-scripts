-- Da Hood: silent aim (hit redirect, every pellet converges) + auto reload +
-- ESP + fake macro movement + animation packs + shop wishlist buyer.
-- Slim build, WindUI GUI. Toggle GUI: RightShift. Shop: press B at a counter.
-- Console: getgenv().DaHood.stats() / .buy() / .setSilent(true) / .shutdown()

-- Da Hood family places (orig + customs/modded variants). Unknown place
-- -> refuse to load (second lock after the autoexec loader guard).
local DAHOOD_PLACES = {
    [2788229376] = true,  -- Da Hood (main)
    [9825515356] = true,  -- Hood Customs
    [5602055394] = true,  -- Hood Modded
    [7951883376] = true,  -- Hood Modded
    [12927359803] = true, -- Dah Aim Trainer
}
if not DAHOOD_PLACES[game.PlaceId] then
    warn("[DaHood] place " .. tostring(game.PlaceId) .. " is not a known Da Hood place - refusing to load")
    return
end

-- Re-run guard, and it is not optional: a second live copy means two WindUI
-- windows, two shoot hooks wrapping each other, two ESP loops drawing the same
-- boxes and two auto-buy loops clicking. That is the white screen / frozen
-- client. Every run tears the previous one down first.
local G = getgenv()
if type(G.__DaHoodShutdown) == "function" then
    pcall(G.__DaHoodShutdown)
    task.wait(0.15)
end

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UIS = game:GetService("UserInputService")
local HS = game:GetService("HttpService")
local LP = Players.LocalPlayer

local CONFIG = {
    -- Silent aim (hit redirect). No camera movement: GunHandler.shoot takes the
    -- aim point as an argument, so the module is wrapped and every pellet of a
    -- shot is told to land on the same point on the target. A shotgun blast
    -- that normally spreads over four studs converges on one torso.
    SilentAim = true,
    SilentPart = "Head",
    SilentPriority = "Cursor",  -- Cursor | Distance | Health
    SilentFov = 450,            -- px radius around the cursor (Cursor mode)
    SilentPrediction = 0.11,    -- velocity * seconds of lead
    SilentAdaptiveLead = true,  -- add the measured network trip to the lead
    SilentMaxLead = 45,         -- studs; cap on how far ahead the aim may go
    SilentSticky = true,        -- keep the picked player while they stay in FOV
    SilentWallCheck = false,    -- only pick targets with line of sight
    SilentThroughWalls = true,  -- hand the module a Hit directly: skips raycast + Range
    SilentRange = 450,          -- studs, 0 = unlimited
    SilentShowCircle = true,

    -- Whitelist: players silent aim must never pick. Stored per entry as
    -- {id=UserId, name=username, display=DisplayName}; UserId is what matches,
    -- so a name change does not slip someone through.
    WhitelistEnabled = true,
    Whitelist = {},
    WhitelistEsp = true,
    EspAllyColor = "#FFE066",   -- allies: yellow
    EspEnemyColor = "#FF4040",  -- enemies: red

    -- Auto reload: the game's own AutoReload script calls
    -- MainEvent:FireServer("Reload", tool) when a magazine empties; same call,
    -- same gate, so the server treats it as a normal reload.
    AutoReload = true,
    AutoReloadCooldown = 0.75,  -- the game's own client uses 0.75s

    -- Shop: stands at the counter and buys the wishlist. The shelf is a
    -- server-side ClickDetector, so the click has to reach the engine: real
    -- cursor input first, fireclickdetector as a fallback.
    BuyEnabled = false,
    BuyKey = "B",
    BuyList = "Medium Armor,Shotgun Ammo,Hamburger,Taco",
    BuyMaxPrice = 5000,         -- never buy an item priced above this
    BuyRange = 9,               -- studs; the detector allows 9
    BuyDelay = 0.28,            -- seconds between clicks
    BuyAuto = false,            -- re-buy whenever a wishlist shelf is in range

    -- Shop ESP: marks where to buy. "Buildings" glows the store itself (the
    -- shelves are the clickable bits, not what you need to find); "Shelves"
    -- glows each named shelf instead. Guns and ammo green, food light pink.
    ShopEsp = true,
    ShopEspMode = "Buildings",  -- Buildings | Shelves
    ShopBuildingRadius = 40,    -- studs around a shelf cluster to survey
    ShopBuildingMaxSize = 400,  -- ignore any model bigger than this (diagonal)
    ShopEspGuns = true,
    ShopEspAmmo = true,
    ShopEspFood = true,
    ShopEspArmor = false,
    ShopEspOther = false,
    ShopEspLabels = true,
    ShopEspLabelDist = 200,     -- studs for the name/price tag
    ShopEspMaxHighlights = 28,  -- engine cap is ~31 simultaneous highlights
    ShopEspGunColor = "#00FF78",
    ShopEspAmmoColor = "#00FF78",
    ShopEspFoodColor = "#FF9AC8",
    ShopEspArmorColor = "#8AB4FF",
    ShopEspOtherColor = "#FFFFFF",

    -- ESP
    EspEnabled = true,
    EspBoxes = true,
    EspNames = true,
    EspHealth = true,
    EspDistance = true,
    EspTool = true,
    EspTracers = false,
    EspTracerThickness = 2,     -- pixels; 1 is hairline, 3 is chunky
    EspChams = false,
    EspMaxDist = 2000,

    -- Fake macro movement: hold bind -> root velocity pushed along
    -- MoveDirection at macro speed (velocity-based, bypasses WalkSpeed)
    MacroSpeedEnabled = false,
    MacroBind = "Q",
    MacroSpeedValue = 310,

    -- Animations
    CurrentPack = "Default",   -- pack name or "Default"
}

-- Config lives under our own name: DaHood/Config.json is shared by every
-- "Da Hood" script on this machine (a foreign killaura/silent-aim build writes
-- the same path and overwrites our keys). Only harmless UI prefs are carried
-- over from that file the first time.
local ConfigPath = "DaHood/Ollie.json"
local LegacyConfigPath = "DaHood/Config.json"
local KEEP_FROM_LEGACY = {
    EspEnabled = true, EspBoxes = true, EspNames = true, EspHealth = true,
    EspDistance = true, EspTool = true, EspTracers = true, EspChams = true,
    EspMaxDist = true, BuyEnabled = true, BuyKey = true, BuyList = true,
    BuyMaxPrice = true, BuyDelay = true, BuyAuto = true,
    MacroSpeedEnabled = true, MacroBind = true, MacroSpeedValue = true,
    CurrentPack = true,
}
local function saveConfig()
    if not writefile then return end
    pcall(function()
        if isfolder and not isfolder("DaHood") then makefolder("DaHood") end
        writefile(ConfigPath, HS:JSONEncode(CONFIG))
    end)
end
-- v4 dropped the camera-lock aimlock and moved silent aim to priority target
-- picking. Old configs carry Aimlock* and a stale buy range (8 -> 9).
-- v5 is the OP aim profile: head, cursor with a wide ring, adaptive lead so
-- moving / jumping / macro-speed targets are led by their own velocity plus
-- the measured network trip.
local CONFIG_VERSION = 5
local OBSOLETE_KEYS = {
    "SilentHitChance", "TargetRange", "TeamCheck",
    "AimlockEnabled", "AimlockBind", "AimlockPart", "AimlockSmoothness",
    "AimlockPrediction", "AimlockWallCheck", "AimlockRange", "AimlockShowCircle",
    "AutoReloadDelay",
}
-- Applied once, when a config from an older build is first loaded. The user's
-- own values take over from the next save on.
local OP_PROFILE = {
    SilentAim = true,
    SilentPart = "Head",
    SilentPriority = "Cursor",
    SilentFov = 450,
    SilentPrediction = 0.11,
    SilentAdaptiveLead = true,
    SilentMaxLead = 45,
    SilentSticky = true,
    SilentWallCheck = false,
    SilentThroughWalls = true,
    SilentRange = 450,
    SilentShowCircle = true,
}
local function loadConfig()
    local function readTable(path)
        if isfile and isfile(path) then
            local ok, data = pcall(function() return HS:JSONDecode(readfile(path)) end)
            if ok and type(data) == "table" then return data end
        end
        return nil
    end
    local own = readTable(ConfigPath)
    if own then
        local version = tonumber(own.ConfigVersion) or 1
        if version < CONFIG_VERSION then
            for _, k in ipairs(OBSOLETE_KEYS) do own[k] = nil end
        end
        if version < 5 then
            for k, v in pairs(OP_PROFILE) do own[k] = v end
        end
        -- Only keys this build declares; a foreign script's KillAura/Fly/Noclip
        -- leftovers must never leak into CONFIG.
        for k, v in pairs(own) do
            if CONFIG[k] ~= nil then CONFIG[k] = v end
        end
    else
        local legacy = readTable(LegacyConfigPath)
        if legacy then
            for k in pairs(KEEP_FROM_LEGACY) do
                if legacy[k] ~= nil and CONFIG[k] ~= nil then CONFIG[k] = legacy[k] end
            end
        end
    end
    CONFIG.ConfigVersion = CONFIG_VERSION
end
loadConfig()
saveConfig()

local Runtime = {alive = true, connections = {}}
local function trackConn(c)
    if c then table.insert(Runtime.connections, c) end
    return c
end
local spawnTask = task.spawn

-- ============ CHARACTER HELPERS ============
local function rootOf(plr)
    local c = plr and plr.Character
    return c and c:FindFirstChild("HumanoidRootPart")
end
local function humOf(plr)
    local c = plr and plr.Character
    return c and c:FindFirstChildOfClass("Humanoid")
end
local function isKO(plr)
    local c = plr and plr.Character
    if not c then return false end
    local be = c:FindFirstChild("BodyEffects")
    local ko = be and be:FindFirstChild("K.O")
    return ko ~= nil and ko.Value == true
end
local function isEnemy(plr)
    -- Da Hood has no crew/team data client-side: every other player is hostile.
    return plr ~= nil and plr ~= LP
end

-- ============ WHITELIST ============
-- Entries are {id=UserId, name=username, display=DisplayName}. UserId is what
-- matches at runtime, so a display-name change cannot slip someone through;
-- the display name is only what the menu shows.
local wlSet = {}
local function wlKeyId(id) return "id:" .. tostring(id) end
local function wlKeyName(name) return "name:" .. tostring(name or ""):lower() end
local function wlRebuild()
    wlSet = {}
    local list = CONFIG.Whitelist
    if type(list) ~= "table" then return end
    for _, e in ipairs(list) do
        if type(e) == "table" then
            if e.id then wlSet[wlKeyId(e.id)] = true end
            if e.name then wlSet[wlKeyName(e.name)] = true end
        elseif type(e) == "string" then
            -- a v5 config stored bare usernames
            wlSet[wlKeyName(e)] = true
        end
    end
end
local function wlHas(plr)
    if not plr then return false end
    if wlSet[wlKeyId(plr.UserId)] then return true end
    return wlSet[wlKeyName(plr.Name)] == true
end
-- Aim block, separate from colouring: turning the whole whitelist off should
-- still leave your friends yellow in the ESP.
local function wlBlocksAim(plr)
    return CONFIG.WhitelistEnabled == true and wlHas(plr)
end
wlRebuild()
local function aliveCharPart(plr, partName)
    local c = plr and plr.Character
    if not c then return nil end
    local hum = c:FindFirstChildOfClass("Humanoid")
    if not hum or hum.Health <= 0 then return nil end
    return c:FindFirstChild(partName)
end

-- ============ SILENT AIM (hit redirect) ============
-- Ground truth, from ReplicatedStorage.Modules.GunHandler: shoot() takes an
-- AimPosition, raycasts from the muzzle towards it inside the gun's Range,
-- and returns (Position, Instance, Normal), which GunClient puts on the wire
-- as MainEvent:FireServer("ShootGun", Handle, Muzzle, pos, inst, normal, ...).
-- The client decides the hit point, so wrapping shoot and handing it the
-- target's position is a real hit redirect - no camera, no Mouse hook.
-- Shotguns call shoot() once per pellet with a spread offset added to the
-- aim direction; overwriting AimPosition drops that offset, so every pellet
-- of a blast converges on one point. Priority decides whose point it is:
--   Cursor   - nearest to the mouse inside SilentFov pixels
--   Distance - nearest in studs, FOV ignored (the OP mode)
--   Health   - lowest health, FOV ignored
local function selectTarget(partName, mode, fovPx, maxRange, needLOS)
    local myRoot = rootOf(LP)
    local camera = workspace.CurrentCamera
    if not myRoot or not camera then return nil end
    local mousePos = UIS:GetMouseLocation()
    local cap = (maxRange and maxRange > 0) and maxRange or math.huge
    local best, bestScore = nil, math.huge
    for _, plr in ipairs(Players:GetPlayers()) do
        if isEnemy(plr) and not isKO(plr) and not wlBlocksAim(plr) then
            local char = plr.Character
            local hum = char and char:FindFirstChildOfClass("Humanoid")
            local part = aliveCharPart(plr, partName) or aliveCharPart(plr, "HumanoidRootPart")
            if part and hum then
                local dist3d = (part.Position - myRoot.Position).Magnitude
                if dist3d <= cap then
                    local score = nil
                    if mode == "Health" then
                        score = hum.Health
                    elseif mode == "Distance" then
                        score = dist3d
                    else
                        local okV, sp = pcall(function() return camera:WorldToViewportPoint(part.Position) end)
                        if okV and sp and sp.Z > 0 then
                            local screenDist = (Vector2.new(sp.X, sp.Y) - mousePos).Magnitude
                            if screenDist <= fovPx then score = screenDist end
                        end
                    end
                    if score and score < bestScore then
                        if not needLOS or #camera:GetPartsObscuringTarget(
                            {camera.CFrame.Position, part.Position}, {LP.Character, char}) == 0 then
                            bestScore = score
                            best = {player = plr, part = part, screen = score, studs = dist3d}
                        end
                    end
                end
            end
        end
    end
    return best
end
local GunHandler = nil
local gunShootOriginal = nil
local gunShootHook = nil
local silentTarget = nil
local silentLastScan = 0
-- Last redirect the hook actually exercised: what it aimed at and what the
-- gun's own raycast answered. Proves the path without watching the network.
local silentLastHit = nil

-- Lead. The server applies the hit when the packet arrives, not when you fire,
-- so a moving / jumping / macro-speed target has already moved by then. The
-- lead is the part's own velocity over (configured prediction + measured trip),
-- which covers jumps because AssemblyLinearVelocity carries the vertical.
local function leadSeconds()
    local lead = tonumber(CONFIG.SilentPrediction) or 0
    if CONFIG.SilentAdaptiveLead then
        local ok, ping = pcall(function() return LP:GetNetworkPing() end)
        if ok and type(ping) == "number" and ping > 0 then
            lead = lead + math.min(ping * 0.5, 0.25)
        end
    end
    return math.clamp(lead, 0, 0.45)
end

local function aimPointOf(part)
    local base = part.Position
    local lead = leadSeconds()
    if lead <= 0 then return base end
    local point = base + (part.AssemblyLinearVelocity * lead)
    local cap = tonumber(CONFIG.SilentMaxLead) or 0
    local delta = point - base
    if cap > 0 and delta.Magnitude > cap then
        point = base + delta.Unit * cap
    end
    return point
end

-- Sticky lock. In Cursor mode a target that is still on screen and still inside
-- 1.5x the ring keeps the lock even if the cursor drifts; that is what stops a
-- jump or a macro strafe from shaking the pick off mid-spray. It expires after
-- 1.25s so you can always move to another player.
local stickySince = 0
local function stickyValid(t, now)
    if not t or not CONFIG.SilentSticky then return false end
    if now - stickySince > 1.25 then return false end
    local char = t.player and t.player.Character
    local hum = char and char:FindFirstChildOfClass("Humanoid")
    if not (char and hum and hum.Health > 0 and t.part and t.part.Parent) then return false end
    if wlBlocksAim(t.player) then return false end
    if not t.part:IsDescendantOf(char) then return false end
    local myRoot = rootOf(LP)
    if not myRoot then return false end
    local cap = (CONFIG.SilentRange and CONFIG.SilentRange > 0) and CONFIG.SilentRange or math.huge
    if (t.part.Position - myRoot.Position).Magnitude > cap then return false end
    if CONFIG.SilentPriority == "Cursor" then
        local cam = workspace.CurrentCamera
        if not cam then return false end
        local okV, sp = pcall(function() return cam:WorldToViewportPoint(t.part.Position) end)
        if not (okV and sp and sp.Z > 0) then return false end
        local mousePos = UIS:GetMouseLocation()
        local ring = (tonumber(CONFIG.SilentFov) or 450) * 1.5
        if (Vector2.new(sp.X, sp.Y) - mousePos).Magnitude > ring then return false end
    end
    return true
end

local function refreshSilentTarget()
    if not (CONFIG.SilentAim and Runtime.alive) then
        silentTarget = nil
        return nil
    end
    local now = os.clock()
    if now - silentLastScan >= 0.05 then
        silentLastScan = now
        local pick = selectTarget(CONFIG.SilentPart, CONFIG.SilentPriority,
            CONFIG.SilentFov, CONFIG.SilentRange, CONFIG.SilentWallCheck)
        local keep = stickyValid(silentTarget, now)
        -- A new pick has to be convincingly better than the held one, or the
        -- lock bounces between two players every 50ms in a crowd.
        local better = pick and (not keep or (pick.screen or math.huge) < (silentTarget.screen or math.huge) * 0.65)
        if better then
            silentTarget = pick
            stickySince = now
        elseif not keep then
            silentTarget = nil
        end
    end
    local t = silentTarget
    if t then
        local char = t.player and t.player.Character
        if not t.part or not t.part.Parent or not char or not t.part:IsDescendantOf(char) then
            silentTarget = nil
            return nil
        end
    end
    return silentTarget
end

-- One shot, one body. Shotguns call shoot() once per pellet in the same
-- instant; re-picking per pellet would spread the blast across whoever is
-- nearest at that microsecond. The pick is pinned for 0.22s (or until the
-- target dies) - long enough to cover a blast and an auto burst, short enough
-- that a macro-speed fight still re-targets on the next trigger pull.
local lockedTarget, lockedAt = nil, 0
local function targetForShot()
    local now = os.clock()
    local lt = lockedTarget
    if lt and now - lockedAt < 0.22 then
        local char = lt.player and lt.player.Character
        local hum = char and char:FindFirstChildOfClass("Humanoid")
        if lt.part and lt.part.Parent and hum and hum.Health > 0 then return lt end
    end
    local t = refreshSilentTarget()
    if t then lockedTarget, lockedAt = t, now end
    return t
end

local function installShootHook()
    local ok, mod = pcall(require, game:GetService("ReplicatedStorage").Modules.GunHandler)
    if not ok or type(mod) ~= "table" or type(mod.shoot) ~= "function" then return false end
    GunHandler = mod
    if mod.shoot == gunShootHook then return true end
    -- The module is cached by require, so this is the same table every gun
    -- reads. Keep the first original: a re-run of this script must not wrap
    -- the wrapper.
    gunShootOriginal = mod.shoot
    gunShootHook = function(args)
        local t = targetForShot()
        if not t or not gunShootOriginal then return gunShootOriginal(args) end
        local copy = {}
        for k, v in pairs(args) do copy[k] = v end
        local aim = aimPointOf(t.part)
        copy.AimPosition = aim
        if CONFIG.SilentThroughWalls then
            -- A Hit makes shoot() skip its raycast: Position = AimPosition,
            -- Instance = Hit. No geometry, no Range cap, every pellet lands.
            local dir = aim - (copy.ForcedOrigin or aim)
            copy.Hit = t.part
            copy.Normal = dir.Magnitude > 1e-4 and dir.Unit or Vector3.new(0, 1, 0)
        else
            copy.Hit = nil
            copy.Normal = nil
        end
        local packed = table.pack(pcall(gunShootOriginal, copy))
        if packed[1] then
            silentLastHit = {
                target = t.player.Name,
                aimAt = aim,
                pos = packed[2],
                inst = packed[3],
                at = os.clock(),
            }
            return table.unpack(packed, 2, packed.n)
        end
        -- The engine refused the redirect: shoot where the player aimed.
        return gunShootOriginal(args)
    end
    mod.shoot = gunShootHook
    return true
end

-- ============ FAKE MACRO (velocity hold) ============
local keysDown = {}
trackConn(UIS.InputBegan:Connect(function(input, gp)
    if input.UserInputType == Enum.UserInputType.Keyboard then
        keysDown[input.KeyCode] = true
    end
end))
trackConn(UIS.InputEnded:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.Keyboard then
        keysDown[input.KeyCode] = false
    end
end))
local function keyDown(name)
    local ok, kc = pcall(function() return Enum.KeyCode[name] end)
    return ok and keysDown[kc] == true
end

trackConn(RunService.RenderStepped:Connect(function()
    if not Runtime.alive or not CONFIG.MacroSpeedEnabled then return end
    if not keyDown(CONFIG.MacroBind) then return end
    local char = LP.Character
    local root = char and char:FindFirstChild("HumanoidRootPart")
    local hum = char and char:FindFirstChildOfClass("Humanoid")
    if not root or not hum or hum.Health <= 0 then return end
    local md = hum.MoveDirection
    if md.Magnitude < 0.1 then return end
    local flat = Vector3.new(md.X, 0, md.Z)
    if flat.Magnitude < 0.01 then return end
    local cur = root.AssemblyLinearVelocity
    local goal = Vector3.new(flat.Unit.X * CONFIG.MacroSpeedValue, cur.Y, flat.Unit.Z * CONFIG.MacroSpeedValue)
    pcall(function() root.AssemblyLinearVelocity = cur:Lerp(goal, 0.5) end)
end))

-- ============ AUTO RELOAD ============
-- The game ships its own AutoReload LocalScript: when a magazine hits 0 it
-- calls MainEvent:FireServer("Reload", tool), throttled to 0.75s and gated on
-- BodyEffects.Reload being false. Same call, same gate, so the server sees a
-- normal reload - no invented remote, nothing to reject.
local lastReloadAt = 0
local function reloadTool(tool)
    local now = os.clock()
    if now - lastReloadAt < (tonumber(CONFIG.AutoReloadCooldown) or 0.75) then return false end
    local char = LP.Character
    local be = char and char:FindFirstChild("BodyEffects")
    local busy = be and be:FindFirstChild("Reload")
    if busy and busy.Value == true then return false end
    local mainEvent = game:GetService("ReplicatedStorage"):FindFirstChild("MainEvent")
    if not mainEvent then return false end
    lastReloadAt = now
    pcall(function() mainEvent:FireServer("Reload", tool) end)
    return true
end

spawnTask(function()
    while Runtime.alive do
        if CONFIG.AutoReload then
            local char = LP.Character
            local tool = char and char:FindFirstChildWhichIsA("Tool")
            local ammo = tool and tool:FindFirstChild("Ammo")
            if ammo and tonumber(ammo.Value) == 0 then
                if reloadTool(tool) then
                    print("[DaHood] auto reload: " .. tostring(tool.Name))
                end
            end
        end
        task.wait(0.1)
    end
end)

-- ============ SHOP (auto buy) ============
-- Da Hood's shelves are server-side ClickDetectors inside Workspace.Ignored.Shop,
-- named "[Item] - $price" or "20 [Ammo] - $price". The click has to reach the
-- engine, so it goes out as real cursor input (native, window must be focused);
-- if the money does not move, fireclickdetector is tried as a fallback. The item
-- also has to be inside the 9-stud activation range. Nothing is teleported.
local BUY_KEY_FALLBACK = "B"
local function parseShopName(name)
    local item, price = name:match("^(.-)%s*%-%s*%$(%d+)$")
    if not item then return nil end
    item = item:gsub("%[", ""):gsub("%]", "")
    local qty, rest = item:match("^(%d+)%s+(.+)$")
    if qty then item, qty = rest, tonumber(qty) end
    return item, tonumber(price), qty or 1
end

local function shopRoot()
    local ig = workspace:FindFirstChild("Ignored")
    return ig and ig:FindFirstChild("Shop")
end

local function anchorOf(model)
    local head = model:FindFirstChild("Head")
    if head and head:IsA("BasePart") then return head end
    for _, d in ipairs(model:GetChildren()) do
        if d:IsA("BasePart") then return d end
    end
    return nil
end

local function cashValue()
    local df = LP:FindFirstChild("DataFolder")
    local cur = df and (df:FindFirstChild("Currency") or df:FindFirstChild("Cash") or df:FindFirstChild("Money"))
    return cur and tonumber(cur.Value) or nil
end

local function atShop()
    local char = LP.Character
    local be = char and char:FindFirstChild("BodyEffects")
    local flag = be and be:FindFirstChild("Shop")
    return flag ~= nil and flag.Value == true
end

local function screenPosOf(part)
    local camera = workspace.CurrentCamera
    if not camera or not part then return nil end
    local ok, sp = pcall(function() return camera:WorldToViewportPoint(part.Position) end)
    if not ok or not sp or sp.Z <= 0 then return nil end
    local vp = camera.ViewportSize
    if sp.X < 0 or sp.Y < 0 or sp.X >= vp.X or sp.Y >= vp.Y then return nil end
    return Vector2.new(sp.X, sp.Y)
end

-- Absolute mouse moves assume the window client area and the viewport share an
-- origin and a scale; they usually do not (topbar inset, DPI). Move, read where
-- the in-game cursor actually landed, then correct against that error.
local function moveCursorTo(target)
    if not mousemoveabs then return false end
    local delta = target - UIS:GetMouseLocation()
    if mousemoverel then
        pcall(function() mousemoverel(delta.X, delta.Y) end)
        task.wait(0.03)
    end
    for _ = 1, 2 do
        local now = UIS:GetMouseLocation()
        local err = target - now
        if err.Magnitude <= 2 then return true end
        pcall(function() mousemoveabs(now.X + err.X, now.Y + err.Y) end)
        task.wait(0.03)
    end
    local final = UIS:GetMouseLocation()
    return (final - target).Magnitude <= 6
end

local BuyStats = {last = "never run", clicks = 0, bought = 0}

-- Returns true when the cash value moved, i.e. the server accepted a purchase.
local function purchaseAt(item, anchor)
    local before = cashValue()
    local sp = screenPosOf(anchor)
    if sp then
        moveCursorTo(sp)
        if mouse1click then pcall(mouse1click) end
        task.wait(0.45)
        local now = cashValue()
        if before and now and now ~= before then return true end
    end
    local cd = item:FindFirstChildOfClass("ClickDetector")
    if cd and fireclickdetector then
        local ok = pcall(fireclickdetector, cd)
        task.wait(0.45)
        local now = cashValue()
        if ok and before and now and now ~= before then return true end
    end
    return false
end

local function buyOnce()
    local shop = shopRoot()
    if not shop then BuyStats.last = "no Workspace.Ignored.Shop" return 0 end
    local myRoot = rootOf(LP)
    if not myRoot then BuyStats.last = "no character" return 0 end
    local tokens = {}
    for tok in string.gmatch(tostring(CONFIG.BuyList or ""), "[^,]+") do
        tok = tok:match("^%s*(.-)%s*$"):lower()
        if #tok > 0 then tokens[#tokens + 1] = tok end
    end
    if #tokens == 0 then BuyStats.last = "buy list is empty" return 0 end
    local maxPrice = tonumber(CONFIG.BuyMaxPrice) or 0
    local range = tonumber(CONFIG.BuyRange) or 9
    local delay = tonumber(CONFIG.BuyDelay) or 0.28

    -- Wanted shelves inside the activation range, nearest first so the click
    -- order matches what is actually on screen in front of the player.
    local picks, far = {}, 0
    for _, item in ipairs(shop:GetChildren()) do
        local name, price = parseShopName(item.Name)
        local anchor = anchorOf(item)
        if name and anchor and price and price <= maxPrice then
            local lower = name:lower()
            local wanted = false
            for _, tok in ipairs(tokens) do
                if lower:find(tok, 1, true) then wanted = true break end
            end
            if wanted then
                local dist = (anchor.Position - myRoot.Position).Magnitude
                if dist > range then
                    far = far + 1
                else
                    picks[#picks + 1] = {item = item, anchor = anchor, dist = dist, name = name}
                end
            end
        end
    end
    table.sort(picks, function(a, b) return a.dist < b.dist end)

    local before = cashValue()
    local bought, tried = 0, 0
    for _, p in ipairs(picks) do
        if not Runtime.alive then break end
        tried = tried + 1
        if purchaseAt(p.item, p.anchor) then
            bought = bought + 1
            BuyStats.bought = BuyStats.bought + 1
            task.wait(delay)
        end
    end
    local after = cashValue()
    local money = (before and after) and string.format(" $%d->$%d", before, after) or ""
    BuyStats.clicks = BuyStats.clicks + tried
    if #picks == 0 then
        BuyStats.last = string.format("nothing in range (outOfRange=%d, shop=%s)", far, tostring(atShop()))
    else
        BuyStats.last = string.format("bought=%d tried=%d outOfRange=%d%s", bought, tried, far, money)
    end
    return bought, BuyStats.last
end

local function buyKeyHit(input)
    local want = CONFIG.BuyKey or BUY_KEY_FALLBACK
    local ok, kc = pcall(function() return Enum.KeyCode[want] end)
    return ok and input.KeyCode == kc
end

trackConn(UIS.InputBegan:Connect(function(input, gp)
    if gp or input.UserInputType ~= Enum.UserInputType.Keyboard then return end
    if not CONFIG.BuyEnabled or not Runtime.alive then return end
    if buyKeyHit(input) then spawnTask(function()
        local n, msg = buyOnce()
        print("[DaHood] buy: " .. tostring(msg))
    end) end
end))

-- BuyAuto: at a counter, keep buying whatever on the wishlist is in range.
-- Two-second cycle: a purchase round already spends about a second clicking.
spawnTask(function()
    while Runtime.alive do
        if CONFIG.BuyEnabled and CONFIG.BuyAuto and atShop() then
            local n, msg = buyOnce()
            if n == 0 then task.wait(1.5) end
        end
        task.wait(0.5)
    end
end)

-- ============ SHOP ESP (where to buy) ============
-- Every shelf model gets a Highlight in its category colour, nearest first.
-- Roblox draws at most ~31 Highlights at once, so only the closest N are kept
-- lit; the rest are cleared every cycle. Tags carry name, price and distance.
local SHOP_GUNS = {
    AK47 = true, AR = true, AUG = true, Deagle = true, ["Double-Barrel SG"] = true,
    ["Drum-Shotgun"] = true, DrumGun = true, Flamethrower = true, Flintlock = true,
    Glock = true, GrenadeLauncher = true, LMG = true, P90 = true, RPG = true,
    Revolver = true, Rifle = true, Shotgun = true, SilencerAR = true, Silencer = true,
    SMG = true, TacticalShotgun = true, ["Money Gun"] = true,
}
local SHOP_FOOD = {
    Chicken = true, Cranberry = true, ["Da Milk"] = true, Donut = true, Hamburger = true,
    HotDog = true, IceCream = true, Lemonade = true, Lettuce = true, Meat = true,
    Pizza = true, Popcorn = true, Popsicle = true, ["Starblox Latte"] = true,
    BloxyCola = true, FoodsCart = true, Taco = true,
}
local function shopCategory(name)
    local lower = name:lower()
    if lower:find("ammo", 1, true) then return "ammo" end
    if SHOP_GUNS[name] or lower:find("gun", 1, true) then return "gun" end
    if SHOP_FOOD[name] or lower:find("burger", 1, true) or lower:find("donut", 1, true)
        or lower:find("taco", 1, true) then return "food" end
    if lower:find("armor", 1, true) then return "armor" end
    return "other"
end
local function colorFromHex(hex, fallback)
    hex = tostring(hex or ""):gsub("#", "")
    if #hex < 6 then return fallback end
    local r = tonumber(hex:sub(1, 2), 16)
    local g = tonumber(hex:sub(3, 4), 16)
    local b = tonumber(hex:sub(5, 6), 16)
    if not (r and g and b) then return fallback end
    return Color3.fromRGB(r, g, b)
end
local function shopCategoryOn(cat)
    if cat == "gun" then return CONFIG.ShopEspGuns
    elseif cat == "ammo" then return CONFIG.ShopEspAmmo
    elseif cat == "food" then return CONFIG.ShopEspFood
    elseif cat == "armor" then return CONFIG.ShopEspArmor end
    return CONFIG.ShopEspOther
end
local function shopCategoryColor(cat)
    if cat == "gun" then return colorFromHex(CONFIG.ShopEspGunColor, Color3.fromRGB(0, 255, 120))
    elseif cat == "ammo" then return colorFromHex(CONFIG.ShopEspAmmoColor, Color3.fromRGB(0, 255, 120))
    elseif cat == "food" then return colorFromHex(CONFIG.ShopEspFoodColor, Color3.fromRGB(255, 154, 200))
    elseif cat == "armor" then return colorFromHex(CONFIG.ShopEspArmorColor, Color3.fromRGB(138, 180, 255)) end
    return colorFromHex(CONFIG.ShopEspOtherColor, Color3.fromRGB(255, 255, 255))
end
local function shopCatLabel(cat)
    if cat == "food" then return "FOOD SHOP" end
    if cat == "gun" or cat == "ammo" then return "GUN SHOP" end
    if cat == "armor" then return "ARMOR" end
    return "SHOP"
end

-- A fixed pool. Highlights and Drawing texts are built once and reassigned;
-- nothing is created or destroyed while the loop runs. Rebuilding per tick was
-- why the tags lagged behind you: a macro-speed run crosses 50+ studs in the
-- 0.3s between ticks, so every shelf that came into the nearest list had to
-- wait for a fresh Drawing to be allocated, and every shelf that left kept a
-- stale tag lit until the next pass.
local SHOP_SLOT_MAX = 31           -- engine only draws ~31 Highlights at once
local shopEspFolder = nil
local shopSlots = {}               -- fixed pool: {highlight=, label=}
local shopActive = {}              -- slot index -> target
local shopIndex = {}               -- cached shelf list, rebuilt every 2s
local shopIndexAt = 0
local shopTargets = {}             -- resolved targets for the current mode
local shopTargetsAt = 0
local buildingCache = {}           -- quantised cluster centre -> {at=, models={}}
local BUILDING_TTL = 10

local function shopFolder()
    local f = shopEspFolder
    if f and f.Parent then return f end
    local ok, made = pcall(function()
        local folder = Instance.new("Folder")
        folder.Name = "__DaHoodShopEsp"
        folder.Parent = workspace
        return folder
    end)
    shopEspFolder = ok and made or nil
    return shopEspFolder
end

local function shopSlot(i)
    local s = shopSlots[i]
    if s then return s end
    local folder = shopFolder()
    if not folder then return nil end
    local h = Instance.new("Highlight")
    h.Name = "ShopGlow" .. i
    h.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
    h.FillTransparency = 0.62
    h.OutlineTransparency = 0.05
    h.Enabled = false
    h.Parent = folder
    local label
    if Drawing and Drawing.new then
        local ok, t = pcall(function()
            local d = Drawing.new("Text")
            d.Size = 14
            d.Center = true
            d.Outline = true
            d.Visible = false
            return d
        end)
        if ok then label = t end
    end
    s = {highlight = h, label = label}
    shopSlots[i] = s
    return s
end

local function shopEspTeardown()
    for i = 1, #shopSlots do
        local s = shopSlots[i]
        if s then
            if s.highlight then pcall(function() s.highlight:Destroy() end) end
            if s.label then pcall(function() s.label:Remove() end) end
        end
    end
    shopSlots = {}
    shopActive = {}
    shopIndex = {}
    shopIndexAt = 0
    shopTargets = {}
    shopTargetsAt = 0
    buildingCache = {}
    if shopEspFolder then pcall(function() shopEspFolder:Destroy() end) end
    shopEspFolder = nil
end

local function shopRebuildIndex()
    shopIndex = {}
    local shop = shopRoot()
    if not shop then return end
    for _, model in ipairs(shop:GetChildren()) do
        local name, price = parseShopName(model.Name)
        if name then
            local cat = shopCategory(name)
            if shopCategoryOn(cat) then
                local anchor = anchorOf(model)
                if anchor then
                    table.insert(shopIndex, {
                        model = model, anchor = anchor, name = name, price = price, cat = cat,
                    })
                end
            end
        end
    end
end

local function shopClearSlots()
    for i = 1, #shopSlots do
        local s = shopSlots[i]
        if s then
            if s.highlight then s.highlight.Enabled = false end
            if s.label then s.label.Visible = false end
        end
    end
    shopActive = {}
end

-- Shelves to clusters. Each store is a tight knot of shelves; 45 studs of slack
-- keeps a shop with two aisles together and separates it from the next block.
local function shopClusters()
    local clusters = {}
    for _, e in ipairs(shopIndex) do
        local anchor = e.anchor
        if anchor.Parent then
            local p = anchor.Position
            local hit
            for _, c in ipairs(clusters) do
                if (c.pos - p).Magnitude <= 45 then hit = c break end
            end
            if hit then
                hit.n = hit.n + 1
                hit.pos = hit.pos + (p - hit.pos) / hit.n
                hit.cats[e.cat] = (hit.cats[e.cat] or 0) + 1
            else
                clusters[#clusters + 1] = {pos = p, n = 1, cats = {[e.cat] = 1}}
            end
        end
    end
    for _, c in ipairs(clusters) do
        local bestCat, bestN = "other", -1
        for cat, n in pairs(c.cats) do
            if n > bestN then bestCat, bestN = cat, n end
        end
        c.cat = bestCat
    end
    return clusters
end

-- The store around a cluster. Parts in a radius are counted against every
-- ancestor Model; the fullest models under a size cap win. Nested chains are
-- counted at each level, so the list is pruned to keep one model per region and
-- a store split into shell + interior still lights whole.
local function shopBuildingsAt(centre)
    local ignore = {}
    local ig = workspace:FindFirstChild("Ignored")
    if ig then ignore[#ignore + 1] = ig end
    local plrs = workspace:FindFirstChild("Players")
    if plrs then ignore[#ignore + 1] = plrs end
    if LP.Character then ignore[#ignore + 1] = LP.Character end
    local params = OverlapParams.new()
    params.FilterType = Enum.RaycastFilterType.Exclude
    params.FilterDescendantsInstances = ignore
    params.MaxParts = 500
    local radius = tonumber(CONFIG.ShopBuildingRadius) or 40
    local ok, parts = pcall(function()
        return workspace:GetPartBoundsInRadius(centre + Vector3.new(0, 8, 0), radius, params)
    end)
    if not ok or not parts then return {} end
    local counts = {}
    for _, p in ipairs(parts) do
        local node, depth = p.Parent, 0
        while node and node ~= workspace and depth < 8 do
            if node:IsA("Model") then counts[node] = (counts[node] or 0) + 1 end
            node = node.Parent
            depth = depth + 1
        end
    end
    local sizeCap = tonumber(CONFIG.ShopBuildingMaxSize) or 400
    local ranked = {}
    for m, c in pairs(counts) do
        local okB, _, size = pcall(function() return m:GetBoundingBox() end)
        if okB and size and size.Magnitude <= sizeCap then
            ranked[#ranked + 1] = {model = m, count = c, size = size.Magnitude}
        end
    end
    table.sort(ranked, function(a, b)
        if a.count ~= b.count then return a.count > b.count end
        return a.size < b.size
    end)
    local out, top = {}, ranked[1]
    if not top then return out end
    local function covered(m)
        for _, c in ipairs(out) do
            if m == c or m:IsDescendantOf(c) then return true end
        end
        return false
    end
    for _, r in ipairs(ranked) do
        if r.count >= top.count * 0.35 and not covered(r.model) then
            out[#out + 1] = r.model
            if #out >= 3 then break end
        end
    end
    return out
end

local function shopBuildTargets()
    local now = os.clock()
    -- 5s floor even when nothing was found: GetPartBoundsInRadius per cluster
    -- is the expensive part and must not run on every 0.2s pass.
    if now - shopTargetsAt < 5 then return shopTargets end
    shopTargetsAt = now
    local out = {}
    for _, c in ipairs(shopClusters()) do
        local key = string.format("%d_%d_%d",
            math.floor(c.pos.X / 20), math.floor(c.pos.Y / 20), math.floor(c.pos.Z / 20))
        local cache = buildingCache[key]
        if not cache or now - cache.at > BUILDING_TTL then
            cache = {at = now, models = shopBuildingsAt(c.pos)}
            buildingCache[key] = cache
        end
        local labelled = false
        for _, m in ipairs(cache.models) do
            if m.Parent then
                local ok, cf, size = pcall(function() return m:GetBoundingBox() end)
                if ok and cf and size then
                    out[#out + 1] = {
                        model = m, cat = c.cat,
                        name = shopCatLabel(c.cat),
                        price = nil,
                        showLabel = not labelled,
                        pos = cf.Position + Vector3.new(0, size.Y / 2 + 2, 0),
                    }
                    labelled = true
                end
            end
        end
    end
    shopTargets = out
    return shopTargets
end

local function shopShelfTargets()
    local out = {}
    for _, e in ipairs(shopIndex) do
        if e.model.Parent and e.anchor.Parent then
            out[#out + 1] = {
                model = e.model, cat = e.cat, name = e.name, price = e.price,
                showLabel = true, pos = e.anchor.Position + Vector3.new(0, 1.9, 0),
            }
        end
    end
    return out
end

-- Selection + highlight assignment. Runs at 5 Hz; the labels are positioned
-- per frame further down, so the tags track your camera even mid-macro.
spawnTask(function()
    while Runtime.alive do
        local now = os.clock()
        if now - shopIndexAt > 2 then
            shopIndexAt = now
            shopRebuildIndex()
        end
        local myRoot = rootOf(LP)
        local cap = math.max(1, math.min(tonumber(CONFIG.ShopEspMaxHighlights) or 28, SHOP_SLOT_MAX))
        local raw
        if CONFIG.ShopEspMode == "Shelves" then
            raw = shopShelfTargets()
        else
            raw = shopBuildTargets()
        end
        if not CONFIG.ShopEsp or not myRoot or #raw == 0 then
            if #shopActive > 0 then shopClearSlots() end
        else
            local here = myRoot.Position
            local cands = {}
            for _, t in ipairs(raw) do
                cands[#cands + 1] = {
                    model = t.model, cat = t.cat, name = t.name, price = t.price,
                    showLabel = t.showLabel, pos = t.pos,
                    dist = (t.pos - here).Magnitude,
                }
            end
            table.sort(cands, function(a, b) return a.dist < b.dist end)
            -- Hysteresis: a target already lit keeps its slot while it stays
            -- within 1.25x the cutoff. Without it the boundary flickers at
            -- macro speed and every flicker is a visible on/off pop.
            local prev = {}
            for i = 1, #shopActive do
                local a = shopActive[i]
                if a then prev[a.model] = i end
            end
            local chosen = {}
            for i = 1, math.min(cap, #cands) do chosen[i] = cands[i] end
            local cutoff = chosen[#chosen] and chosen[#chosen].dist or math.huge
            for i = cap + 1, #cands do
                local c = cands[i]
                if c.dist > cutoff * 1.25 then break end
                if prev[c.model] then
                    -- swap out the farthest chosen target that is not itself
                    -- already lit, so the set stays stable while stationary
                    local victim
                    for j = #chosen, 1, -1 do
                        if not prev[chosen[j].model] then victim = j break end
                    end
                    if victim then chosen[victim] = c end
                end
            end

            local nextActive = {}
            for i, c in ipairs(chosen) do
                local s = shopSlot(i)
                if s then
                    local col = shopCategoryColor(c.cat)
                    local h = s.highlight
                    if h then
                        -- Adornee assignment re-commits the highlight; only
                        -- touch it when the target actually changed.
                        if h.Adornee ~= c.model then h.Adornee = c.model end
                        h.FillColor = col
                        h.OutlineColor = col
                        if not h.Enabled then h.Enabled = true end
                    end
                    local label = s.label
                    if label then
                        label.Color = col
                        label.Text = c.name
                    end
                    nextActive[i] = c
                end
            end
            -- free the slots the new set does not use
            for i = #chosen + 1, #shopSlots do
                local s = shopSlots[i]
                if s then
                    if s.highlight then s.highlight.Enabled = false end
                    if s.label then s.label.Visible = false end
                end
            end
            shopActive = nextActive
        end
        task.wait(0.2)
    end
end)

-- Tag placement, every frame. This is the part that made the names feel slow:
-- it used to run on the 0.3s shelf tick, so at macro speed the text was drawn
-- where the shelf was five meters ago and only appeared once that tick landed.
trackConn(RunService.RenderStepped:Connect(function()
    if not Runtime.alive then return end
    local camera = workspace.CurrentCamera
    if not camera then return end
    local labelOn = CONFIG.ShopEspLabels
    local maxDist = tonumber(CONFIG.ShopEspLabelDist) or 200
    for i = 1, #shopSlots do
        local s = shopSlots[i]
        local label = s and s.label
        if label then
            local a = shopActive[i]
            if a and a.showLabel and labelOn and a.dist <= maxDist then
                local sp = camera:WorldToViewportPoint(a.pos)
                if sp.Z > 0 then
                    label.Position = Vector2.new(sp.X, sp.Y)
                    label.Text = string.format("%s  [%d]", a.name, math.floor(a.dist))
                    label.Visible = true
                elseif label.Visible then
                    label.Visible = false
                end
            elseif label.Visible then
                label.Visible = false
            end
        end
    end
end))

-- Keep the hit-redirect hook installed. require caches the module table, but a
-- respawn or a game update can hand a fresh table out; re-checking is one
-- table compare per second.
spawnTask(function()
    while Runtime.alive do
        if CONFIG.SilentAim and (not GunHandler or GunHandler.shoot ~= gunShootHook) then
            installShootHook()
        end
        task.wait(1)
    end
end)

-- ============ ESP ============
local espSets = setmetatable({}, {__mode = "k"})
local function espSetFor(plr)
    local s = espSets[plr]
    if s then return s end
    local function td(kind)
        local d = Drawing.new(kind)
        d.Visible = false
        return d
    end
    s = {
        box = td("Square"), name = td("Text"), tool = td("Text"),
        dist = td("Text"), tracer = td("Line"), hpBg = td("Square"), hpFg = td("Square"),
        chams = nil,
    }
    espSets[plr] = s
    return s
end
local function removeEsp(plr)
    local s = espSets[plr]
    if s then
        for _, d in pairs(s) do
            if typeof(d) == "Instance" then pcall(function() d:Destroy() end)
            elseif d and d.Remove then pcall(function() d:Remove() end) end
        end
        espSets[plr] = nil
    end
end
-- Silent-aim ring: green while a target is held, red while the picker is empty.
local silentRing = nil
if Drawing and Drawing.new then
    local ok, ring = pcall(function() return Drawing.new("Circle") end)
    if ok and ring then silentRing = ring end
end

-- Cached hex parse: the ESP reads these every frame per visible player.
local colMemo = {}
local function espColor(hex, fallback)
    local key = tostring(hex or "")
    local c = colMemo[key]
    if not c then
        c = colorFromHex(hex, fallback)
        colMemo[key] = c
    end
    return c
end

trackConn(RunService.RenderStepped:Connect(function()
    refreshSilentTarget()
    if silentRing then
        local mode = CONFIG.SilentPriority or "Cursor"
        silentRing.Visible = CONFIG.SilentAim and CONFIG.SilentShowCircle and Runtime.alive and mode == "Cursor"
        if silentRing.Visible then
            silentRing.Position = UIS:GetMouseLocation()
            silentRing.Radius = CONFIG.SilentFov
            silentRing.Thickness = 1
            silentRing.Filled = false
            silentRing.Transparency = 0.55
            silentRing.Color = silentTarget and Color3.fromRGB(0, 255, 140) or Color3.fromRGB(255, 90, 90)
        end
    end
    local myRoot = rootOf(LP)
    local camera = workspace.CurrentCamera
    if not myRoot or not camera then return end
    local vp = camera.ViewportSize
    local seen = {}
    for _, plr in ipairs(Players:GetPlayers()) do
        if plr ~= LP then
            local c = plr.Character
            local root = c and c:FindFirstChild("HumanoidRootPart")
            local hum = c and c:FindFirstChildOfClass("Humanoid")
            if c and root and hum and hum.Health > 0 then
                local dist = (root.Position - myRoot.Position).Magnitude
                if CONFIG.EspEnabled and dist <= CONFIG.EspMaxDist then
                    seen[plr] = true
                    local s = espSetFor(plr)
                    local head = c:FindFirstChild("Head")
                    local topPos = head and (head.Position + Vector3.new(0, 1.2, 0)) or (root.Position + Vector3.new(0, 3, 0))
                    local botPos = root.Position + Vector3.new(0, -3, 0)
                    local okT, vt = pcall(function() return camera:WorldToViewportPoint(topPos) end)
                    local okB, vb = pcall(function() return camera:WorldToViewportPoint(botPos) end)
                    local onScreen = okT and okB and vt.Z > 0 and vb.Z > 0
                        and vt.X > -100 and vt.X < vp.X + 100 and vt.Y > -100 and vt.Y < vp.Y + 100
                    if onScreen then
                        local x1, y1 = math.min(vt.X, vb.X), math.min(vt.Y, vb.Y)
                        local x2, y2 = math.max(vt.X, vb.X), math.max(vt.Y, vb.Y)
                        local w = math.max((x2 - x1) * 0.9, 8)
                        local cx = (x1 + x2) / 2
                        local isFoe = not (CONFIG.WhitelistEsp and wlHas(plr))
                        local col = isFoe
                            and espColor(CONFIG.EspEnemyColor, Color3.fromRGB(255, 64, 64))
                            or espColor(CONFIG.EspAllyColor, Color3.fromRGB(255, 224, 102))
                        if CONFIG.EspBoxes then
                            s.box.Visible = true
                            s.box.Color = col
                            s.box.Thickness = 1
                            s.box.Filled = false
                            s.box.Position = Vector2.new(cx - w / 2, y1)
                            s.box.Size = Vector2.new(w, math.max(y2 - y1, 6))
                        else
                            s.box.Visible = false
                        end
                        local cursorY = y1
                        if CONFIG.EspNames then
                            s.name.Visible = true
                            s.name.Text = plr.Name .. (isKO(plr) and " [KO]" or "")
                            s.name.Size = 14
                            s.name.Center = true
                            s.name.Color = col
                            s.name.Position = Vector2.new(cx, cursorY - 18)
                        else
                            s.name.Visible = false
                        end
                        cursorY = cursorY - 18
                        if CONFIG.EspTool then
                            local tool = c:FindFirstChildOfClass("Tool")
                            if tool then
                                cursorY = cursorY + 16
                                s.tool.Visible = true
                                s.tool.Text = tool.Name
                                s.tool.Size = 12
                                s.tool.Center = true
                                s.tool.Color = Color3.fromRGB(235, 235, 235)
                                s.tool.Position = Vector2.new(cx, cursorY)
                            else
                                s.tool.Visible = false
                            end
                        else
                            s.tool.Visible = false
                        end
                        if CONFIG.EspDistance then
                            s.dist.Visible = true
                            s.dist.Text = string.format("[%d]", math.floor(dist))
                            s.dist.Size = 13
                            s.dist.Center = true
                            s.dist.Color = Color3.fromRGB(200, 200, 200)
                            s.dist.Position = Vector2.new(cx, y2 + 4)
                        else
                            s.dist.Visible = false
                        end
                        if CONFIG.EspHealth then
                            local frac = math.clamp(hum.Health / math.max(hum.MaxHealth, 1), 0, 1)
                            local hgt = math.max(y2 - y1, 6)
                            s.hpBg.Visible = true
                            s.hpBg.Color = Color3.fromRGB(30, 30, 30)
                            s.hpBg.Filled = true
                            s.hpBg.Position = Vector2.new(cx - w / 2 - 6, y1)
                            s.hpBg.Size = Vector2.new(3, hgt)
                            s.hpFg.Visible = true
                            s.hpFg.Color = Color3.fromRGB(80, 255, 120)
                            s.hpFg.Filled = true
                            s.hpFg.Position = Vector2.new(cx - w / 2 - 6, y1 + hgt * (1 - frac))
                            s.hpFg.Size = Vector2.new(3, hgt * frac)
                        else
                            s.hpBg.Visible = false
                            s.hpFg.Visible = false
                        end
                        if CONFIG.EspTracers then
                            s.tracer.Visible = true
                            s.tracer.Color = col
                            s.tracer.Thickness = math.clamp(tonumber(CONFIG.EspTracerThickness) or 2, 1, 6)
                            s.tracer.Transparency = 0.7
                            s.tracer.From = Vector2.new(vp.X / 2, vp.Y)
                            s.tracer.To = Vector2.new(cx, (y1 + y2) / 2)
                        else
                            s.tracer.Visible = false
                        end
                        if CONFIG.EspChams then
                            if not s.chams or not s.chams.Parent then
                                local h = Instance.new("Highlight")
                                h.FillTransparency = 0.55
                                h.OutlineTransparency = 0.1
                                h.Parent = c
                                s.chams = h
                            end
                            s.chams.FillColor = col
                        end
                    else
                        for _, k in ipairs({"box", "name", "tool", "dist", "tracer", "hpBg", "hpFg"}) do
                            if s[k] then s[k].Visible = false end
                        end
                    end
                end
            end
        end
    end
    for plr in pairs(espSets) do
        if not seen[plr] then removeEsp(plr) end
    end
end))

-- ============ ANIMATIONS (pack swap + emote player) ============
-- Pack technique (from public perm-animation scripts): write the pack's
-- animation IDs straight into the character's Animate folders; the game
-- controller picks them up with no ownership check on read.
local PACKS = {
    Perm = {
        idle = {782841498, 782841498},
        walk = {616168032},
        run = {616163682},
        jump = {1083218792},
        climb = {1083439238},
        fall = {707829716},
        swim = {616165109},
        swimidle = {616166655},
    },
}
local SLOT_CHILD_NAMES = {
    idle = {"Animation1", "Animation2"},
    walk = {"WalkAnim"}, run = {"RunAnim"}, jump = {"JumpAnim"},
    climb = {"ClimbAnim"}, fall = {"FallAnim"}, swim = {"Swim"}, swimidle = {"SwimIdle"},
}
local EMOTES = {
    Wave = 507770239, Point = 507770453, Cheer = 507770677, Laugh = 507770818,
    Dance = 507771019, Dance2 = 507776043, Dance3 = 507777268,
}
local originalsByChar = setmetatable({}, {__mode = "k"}) -- char -> {slot = {ids...}}
local currentEmoteTrack = nil

local function slotFolder(anim, slot)
    for _, c in ipairs(anim:GetChildren()) do
        if c.Name:lower() == slot:lower() then return c end
    end
    return nil
end
local function slotAnims(folder)
    local t = {}
    if folder then
        for _, c in ipairs(folder:GetChildren()) do
            if c:IsA("Animation") then table.insert(t, c) end
        end
    end
    return t
end
local function captureOriginals(char, anim)
    if originalsByChar[char] then return end
    local single = {}
    for slot in pairs(PACKS.Perm) do
        local folder = slotFolder(anim, slot)
        local ids = {}
        for _, a in ipairs(slotAnims(folder)) do table.insert(ids, a.AnimationId) end
        if #ids > 0 then single[slot] = ids end
    end
    originalsByChar[char] = single
end
local function writeSlotIds(anim, slot, ids)
    local folder = slotFolder(anim, slot)
    if not folder then return end
    local existing = slotAnims(folder)
    for i, id in ipairs(ids) do
        local target = existing[i]
        if not target then
            target = Instance.new("Animation")
            local names = SLOT_CHILD_NAMES[slot] or {}
            target.Name = names[i] or ("Animation" .. i)
            target.Parent = folder
        end
        pcall(function() target.AnimationId = "rbxassetid://" .. tostring(id) end)
    end
end
local function applyPack(packName)
    local char = LP.Character
    local anim = char and char:FindFirstChild("Animate")
    local hum = char and char:FindFirstChildOfClass("Humanoid")
    if not anim or not hum then return false end
    captureOriginals(char, anim)
    local pack = nil
    if packName and packName ~= "Default" then pack = PACKS[packName] end
    local source = pack or originalsByChar[char]
    if not source then return false end
    -- No root anchoring here. Anchoring the character for a second locked the
    -- client in place when a reload landed mid-swap; writing the ids and
    -- restarting the tracks does the job without touching physics.
    spawnTask(function()
        for slot, ids in pairs(source) do
            -- originals are full rbxassetid strings; pack ids are numbers
            local norm = {}
            for _, id in ipairs(ids) do
                if type(id) == "string" then
                    table.insert(norm, id:match("id=(%d+)") or id)
                else
                    table.insert(norm, id)
                end
            end
            writeSlotIds(anim, slot, norm)
        end
        -- stop loaded tracks so the controller reloads with new ids
        local animator = hum:FindFirstChildOfClass("Animator")
        if animator then
            local ok, tracks = pcall(function() return animator:GetPlayingAnimationTracks() end)
            if ok and tracks then
                for _, t in ipairs(tracks) do pcall(function() t:Stop() end) end
            end
        end
    end)
    CONFIG.CurrentPack = packName or "Default"
    saveConfig()
    print("[DaHood] animation pack: " .. CONFIG.CurrentPack)
    return true
end
local function playEmote(idOrName)
    local char = LP.Character
    local hum = char and char:FindFirstChildOfClass("Humanoid")
    if not hum then return false end
    local id = EMOTES[idOrName] or tonumber(idOrName)
    if not id then return false end
    if currentEmoteTrack then pcall(function() currentEmoteTrack:Stop() end) currentEmoteTrack = nil end
    local animator = hum:FindFirstChildOfClass("Animator") or hum
    local animObj = Instance.new("Animation")
    animObj.AnimationId = "rbxassetid://" .. tostring(id)
    local ok, track = pcall(function() return animator:LoadAnimation(animObj) end)
    if not ok or not track then
        warn("[DaHood] emote load failed for id " .. tostring(id) .. " (asset may be restricted)")
        pcall(function() animObj:Destroy() end)
        return false
    end
    pcall(function() track:Play() end)
    currentEmoteTrack = track
    track.Destroyed:Connect(function()
        if currentEmoteTrack == track then currentEmoteTrack = nil end
    end)
    return true
end
local function stopEmote()
    if currentEmoteTrack then
        pcall(function() currentEmoteTrack:Stop() end)
        currentEmoteTrack = nil
    end
    return true
end

-- ============ SHUTDOWN / API ============
local guiWindow = nil
local guiVisible = true
local toggleGuiWindow

local function shutdown()
    if not Runtime.alive then return end
    Runtime.alive = false
    stopEmote()
    -- restore stock animations if a pack is applied
    local char = LP.Character
    local anim = char and char:FindFirstChild("Animate")
    local orig = char and originalsByChar[char]
    if anim and orig and CONFIG.CurrentPack ~= "Default" then
        for slot, ids in pairs(orig) do
            writeSlotIds(anim, slot, ids)
        end
    end
    if guiWindow then pcall(function() guiWindow:Destroy() end) guiWindow = nil end
    for plr in pairs(espSets) do removeEsp(plr) end
    if silentRing then pcall(function() silentRing:Remove() end) silentRing = nil end
    pcall(shopEspTeardown)
    -- Put the gun module back the way it was found.
    if GunHandler and gunShootHook and gunShootOriginal and GunHandler.shoot == gunShootHook then
        pcall(function() GunHandler.shoot = gunShootOriginal end)
    end
    GunHandler, gunShootHook, gunShootOriginal = nil, nil, nil
    for _, c in ipairs(Runtime.connections) do pcall(function() c:Disconnect() end) end
    Runtime.connections = {}
    if G.DaHood and G.DaHood.shutdown == shutdown then G.DaHood = nil end
    if G.__DaHoodShutdown == shutdown then G.__DaHoodShutdown = nil end
end

local API = {
    config = CONFIG,
    shutdown = shutdown,
    stats = function()
        local st = "nil"
        local s = silentTarget
        if s and s.player and s.player.Parent then
            st = string.format("%s@%.0fst", s.player.Name, s.studs or 0)
        end
        local be = LP.Character and LP.Character:FindFirstChild("BodyEffects")
        local armor = be and be:FindFirstChild("Armor")
        local reloading = be and be:FindFirstChild("Reload")
        local tool = LP.Character and LP.Character:FindFirstChildWhichIsA("Tool")
        local ammo = tool and tool:FindFirstChild("Ammo")
        local lead = leadSeconds()
        return string.format(
            "silent=%s hooked=%s mode=%s part=%s fov=%s lead=%.2fs wl=%d target=%s | reload=%s busy=%s | gun=%s ammo=%s | buy=%s %s | pack=%s",
            tostring(CONFIG.SilentAim), tostring(GunHandler ~= nil and GunHandler.shoot == gunShootHook),
            tostring(CONFIG.SilentPriority), tostring(CONFIG.SilentPart), tostring(CONFIG.SilentFov),
            lead, #(CONFIG.Whitelist or {}), st,
            tostring(CONFIG.AutoReload), tostring(reloading ~= nil and reloading.Value == true),
            tostring(tool and tool.Name), tostring(ammo and ammo.Value),
            tostring(CONFIG.BuyEnabled), BuyStats.last,
            tostring(CONFIG.CurrentPack))
    end,
    setSilent = function(on)
        CONFIG.SilentAim = on and true or false
        saveConfig()
        if CONFIG.SilentAim then installShootHook() end
        return CONFIG.SilentAim
    end,
    setPriority = function(mode)
        if mode == "Cursor" or mode == "Distance" or mode == "Health" then
            CONFIG.SilentPriority = mode
            saveConfig()
        end
        return CONFIG.SilentPriority
    end,
    buy = function() return buyOnce() end,
    installShootHook = function() return installShootHook() end,
    reload = function()
        local tool = LP.Character and LP.Character:FindFirstChildWhichIsA("Tool")
        return tool ~= nil and reloadTool(tool)
    end,
    lastHit = function()
        local h = silentLastHit
        if not h then return nil end
        return string.format("target=%s aim=%s hitInst=%s hitPos=%s age=%.1fs",
            tostring(h.target), tostring(h.aimAt),
            tostring(typeof(h.inst) == "Instance" and h.inst:GetFullName() or h.inst),
            tostring(h.pos), os.clock() - (h.at or 0))
    end,
    findTarget = function()
        return selectTarget(CONFIG.SilentPart, CONFIG.SilentPriority, CONFIG.SilentFov,
            CONFIG.SilentRange, CONFIG.SilentWallCheck)
    end,
    wlAdd = function(name)
        local key = tostring(name or ""):lower()
        if key == "" then return false end
        local target = Players:FindFirstChild(tostring(name))
        if not target then
            for _, p in ipairs(Players:GetPlayers()) do
                if p.DisplayName:lower() == key then target = p break end
            end
        end
        if not target then return false end
        for _, e in ipairs(CONFIG.Whitelist) do
            if type(e) == "table" and e.id == target.UserId then return false end
        end
        table.insert(CONFIG.Whitelist, { id = target.UserId, name = target.Name, display = target.DisplayName })
        wlRebuild()
        saveConfig()
        return true
    end,
    wlRemove = function(name)
        local key = tostring(name or ""):lower()
        for i = #CONFIG.Whitelist, 1, -1 do
            local e = CONFIG.Whitelist[i]
            local hit = false
            if type(e) == "table" then
                hit = (e.name and e.name:lower() == key) or (e.display and e.display:lower() == key)
            elseif type(e) == "string" then
                hit = e:lower() == key
            end
            if hit then
                table.remove(CONFIG.Whitelist, i)
                wlRebuild()
                saveConfig()
                return true
            end
        end
        return false
    end,
    wlList = function()
        local out = {}
        for _, e in ipairs(CONFIG.Whitelist) do
            if type(e) == "table" then
                out[#out + 1] = e.display or e.name or tostring(e.id)
            else
                out[#out + 1] = tostring(e)
            end
        end
        return table.concat(out, ", ")
    end,
    toggleGui = function() return toggleGuiWindow and toggleGuiWindow() end,
    applyPack = function(name) return applyPack(name) end,
    playEmote = function(id) return playEmote(id) end,
    stopEmote = function() return stopEmote() end,
}
G.__DaHoodShutdown = shutdown
G.DaHood = API

do
    local liveState = nil
    pcall(function() liveState = STATE end)
    if type(liveState) == "table" and liveState.onCleanup then
        pcall(function() liveState.onCleanup(shutdown) end)
    end
end

-- ============ GUI (WindUI) ============
local function buildGui()
    local urls = {
        "https://github.com/Footagesus/WindUI/releases/latest/download/main.lua",
        "https://raw.githubusercontent.com/Footagesus/WindUI/main/dist/main.lua",
    }
    local WindUI, lastErr = nil, nil
    for _, url in ipairs(urls) do
        local okLib, lib = pcall(function() return loadstring(game:HttpGet(url))() end)
        if okLib and type(lib) == "table" then WindUI = lib break end
        lastErr = lib
        task.wait(2)
    end
    if not WindUI then
        warn("[DaHood] WindUI failed to load (" .. tostring(lastErr) .. ") - API only: getgenv().DaHood")
        return
    end
    local window = WindUI:CreateWindow({
        Title = "Da Hood",
        Icon = "crosshair",
        Folder = "DaHood",
        Size = UDim2.fromOffset(440, 380),
        MinSize = Vector2.new(360, 280),
        Theme = "Dark",
    })
    guiWindow = window

    local combat = window:Tab({Title = "Combat", Icon = "crosshair"})
    combat:Section({Title = "Silent Aim (hit redirect)"})
    combat:Toggle({
        Title = "Silent Aim",
        Desc = "Every bullet and every shotgun pellet is told to land on the picked player - no camera movement",
        Value = CONFIG.SilentAim,
        Callback = function(s)
            CONFIG.SilentAim = s
            saveConfig()
            if s then installShootHook() end
        end,
    })
    combat:Dropdown({
        Title = "Target Priority", Values = {"Distance", "Cursor", "Health"},
        Value = CONFIG.SilentPriority,
        Callback = function(v) CONFIG.SilentPriority = v saveConfig() end,
    })
    combat:Dropdown({
        Title = "Silent Part", Values = {"Head", "UpperTorso", "HumanoidRootPart", "LowerTorso"},
        Value = CONFIG.SilentPart,
        Callback = function(v) CONFIG.SilentPart = v saveConfig() end,
    })
    combat:Slider({
        Title = "Silent FOV (px)", Desc = "Cursor mode only: pixel radius around the mouse",
        Value = {Min = 20, Max = 2000, Default = CONFIG.SilentFov}, Step = 10,
        Callback = function(v) CONFIG.SilentFov = v saveConfig() end,
    })
    combat:Slider({
        Title = "Silent Prediction", Desc = "Seconds of lead on the target's own velocity",
        Value = {Min = 0, Max = 0.4, Default = CONFIG.SilentPrediction}, Step = 0.005,
        Callback = function(v) CONFIG.SilentPrediction = v saveConfig() end,
    })
    combat:Toggle({
        Title = "Adaptive Lead",
        Desc = "Add the measured network trip to the lead (half the round trip), capped at 0.25s",
        Value = CONFIG.SilentAdaptiveLead,
        Callback = function(s) CONFIG.SilentAdaptiveLead = s saveConfig() end,
    })
    combat:Slider({
        Title = "Max Lead (studs)", Desc = "Cap on how far ahead the aim point may be placed",
        Value = {Min = 0, Max = 120, Default = CONFIG.SilentMaxLead}, Step = 5,
        Callback = function(v) CONFIG.SilentMaxLead = v saveConfig() end,
    })
    combat:Toggle({
        Title = "Sticky Target",
        Desc = "Keep the locked player while they stay inside 1.5x the ring, even if the cursor drifts",
        Value = CONFIG.SilentSticky,
        Callback = function(s) CONFIG.SilentSticky = s saveConfig() end,
    })
    combat:Slider({
        Title = "Silent Range (studs)", Desc = "0 = unlimited, but the gun's own Range still caps the raycast",
        Value = {Min = 0, Max = 1000, Default = CONFIG.SilentRange}, Step = 10,
        Callback = function(v) CONFIG.SilentRange = v saveConfig() end,
    })
    combat:Toggle({
        Title = "Silent Wall Check", Desc = "Only pick targets with line of sight",
        Value = CONFIG.SilentWallCheck,
        Callback = function(s) CONFIG.SilentWallCheck = s saveConfig() end,
    })
    combat:Toggle({
        Title = "Through Walls", Desc = "Hand the gun a Hit directly: no raycast, no Range cap (off = walls stay honest)",
        Value = CONFIG.SilentThroughWalls,
        Callback = function(s) CONFIG.SilentThroughWalls = s saveConfig() end,
    })
    combat:Toggle({
        Title = "Show Silent FOV", Desc = "Ring at the cursor in Cursor mode (green = target held)",
        Value = CONFIG.SilentShowCircle,
        Callback = function(s) CONFIG.SilentShowCircle = s saveConfig() end,
    })
    combat:Section({Title = "Auto Reload"})
    combat:Toggle({
        Title = "Auto Reload",
        Desc = "Magazine hits 0 -> MainEvent Reload, the same call the game's own reload uses",
        Value = CONFIG.AutoReload,
        Callback = function(s) CONFIG.AutoReload = s saveConfig() end,
    })
    combat:Slider({
        Title = "Reload Cooldown (s)", Value = {Min = 0.2, Max = 3, Default = CONFIG.AutoReloadCooldown}, Step = 0.05,
        Callback = function(v) CONFIG.AutoReloadCooldown = v saveConfig() end,
    })

    -- ---- Whitelist tab ----
    -- WindUI's dropdown is multi-select and carries its own search bar, so the
    -- whole list is one widget: open it, type to filter, click to tick or untick.
    -- Labels are DisplayNames; the entry behind each label carries the UserId,
    -- which is what the runtime actually matches on.
    local wlByLabel = {}

    local function wlEntryFor(plr)
        return { id = plr.UserId, name = plr.Name, display = plr.DisplayName }
    end

    local function whitelistValues()
        wlByLabel = {}
        local labels, used = {}, {}
        local function push(label, entry)
            if used[label] then label = label .. " (@" .. tostring(entry.name or entry.id) .. ")" end
            used[label] = true
            labels[#labels + 1] = label
            wlByLabel[label] = entry
        end
        for _, p in ipairs(Players:GetPlayers()) do
            if p ~= LP then
                local e = wlEntryFor(p)
                push((e.display and e.display ~= "") and e.display or e.name, e)
            end
        end
        -- entries ticked but not in the server keep their saved display name
        for _, e in ipairs(CONFIG.Whitelist or {}) do
            if type(e) == "table" and e.id then
                local here = false
                for _, p in ipairs(Players:GetPlayers()) do
                    if p.UserId == e.id then here = true break end
                end
                if not here then
                    push((e.display and e.display ~= "") and e.display or tostring(e.name or e.id), e)
                end
            elseif type(e) == "string" then
                push(e, { name = e, display = e })
            end
        end
        table.sort(labels, function(a, b) return a:lower() < b:lower() end)
        return labels
    end

    -- Labels that are currently ticked, recomputed from the union of stored
    -- entries and the label map just built.
    local function wlCurrentLabels()
        local out = {}
        for label, e in pairs(wlByLabel) do
            for _, s in ipairs(CONFIG.Whitelist or {}) do
                if type(s) == "table" then
                    if (s.id and e.id and s.id == e.id)
                        or (not s.id and s.name and e.name and s.name:lower() == e.name:lower()) then
                        out[#out + 1] = label
                        break
                    end
                elseif type(s) == "string" and e.name and s:lower() == e.name:lower() then
                    out[#out + 1] = label
                    break
                end
            end
        end
        return out
    end

    local wl = window:Tab({Title = "Whitelist", Icon = "users"})
    wl:Section({Title = "Silent aim whitelist"})
    wl:Toggle({
        Title = "Respect Whitelist",
        Desc = "Silent aim never picks a ticked player - no lock, no redirect, no pellet",
        Value = CONFIG.WhitelistEnabled,
        Callback = function(s) CONFIG.WhitelistEnabled = s saveConfig() end,
    })
    local wlDrop = wl:Dropdown({
        Title = "Players",
        Desc = "Tick several. The menu has its own search box once open",
        Values = whitelistValues(),
        Multi = true,
        SearchBarEnabled = true,
        Value = wlCurrentLabels(),
        Callback = function(v)
            local list, seen = {}, {}
            if type(v) == "table" then
                for _, label in ipairs(v) do
                    local e = wlByLabel[label]
                    if e then
                        local key = e.id and wlKeyId(e.id) or wlKeyName(e.name)
                        if not seen[key] then
                            seen[key] = true
                            list[#list + 1] = { id = e.id, name = e.name, display = e.display }
                        end
                    end
                end
            end
            CONFIG.Whitelist = list
            wlRebuild()
            saveConfig()
        end,
    })
    wl:Button({
        Title = "Refresh Player List",
        Desc = "Re-reads everyone in the server, keeps your ticks",
        Callback = function()
            local values = whitelistValues()
            wlDrop.Values = values
            wlDrop:Refresh(values)
            pcall(function() wlDrop:Select(wlCurrentLabels()) end)
            print(string.format("[DaHood] whitelist: %d ticked, %d names listed",
                #(CONFIG.Whitelist or {}), #values))
        end,
    })
    wl:Button({
        Title = "Clear Whitelist",
        Callback = function()
            CONFIG.Whitelist = {}
            wlRebuild()
            saveConfig()
            local values = whitelistValues()
            wlDrop.Values = values
            wlDrop:Refresh(values)
            pcall(function() wlDrop:Select({}) end)
            print("[DaHood] whitelist cleared")
        end,
    })
    wl:Section({Title = "ESP colours"})
    wl:Toggle({
        Title = "Colour Whitelisted Players",
        Desc = "Ticked players draw yellow; everyone else draws red",
        Value = CONFIG.WhitelistEsp,
        Callback = function(s) CONFIG.WhitelistEsp = s saveConfig() end,
    })
    wl:Colorpicker({
        Title = "Ally Colour", Desc = "Default yellow",
        Default = espColor(CONFIG.EspAllyColor, Color3.fromRGB(255, 224, 102)),
        Callback = function(c) CONFIG.EspAllyColor = "#" .. c:ToHex() saveConfig() end,
    })
    wl:Colorpicker({
        Title = "Enemy Colour", Desc = "Default red",
        Default = espColor(CONFIG.EspEnemyColor, Color3.fromRGB(255, 64, 64)),
        Callback = function(c) CONFIG.EspEnemyColor = "#" .. c:ToHex() saveConfig() end,
    })

    local shop = window:Tab({Title = "Shop", Icon = "shopping-cart"})
    shop:Toggle({
        Title = "Auto Buy",
        Desc = "Press the buy key at a counter: buys every wishlist item in range",
        Value = CONFIG.BuyEnabled,
        Callback = function(s) CONFIG.BuyEnabled = s saveConfig() end,
    })
    shop:Toggle({
        Title = "Buy Loop",
        Desc = "Keep buying while you stand at a counter (wishlist + price cap apply)",
        Value = CONFIG.BuyAuto,
        Callback = function(s) CONFIG.BuyAuto = s saveConfig() end,
    })
    shop:Dropdown({
        Title = "Buy Key", Values = {"B", "G", "H", "J", "K", "L", "N", "M"},
        Value = CONFIG.BuyKey,
        Callback = function(v) CONFIG.BuyKey = v saveConfig() end,
    })
    shop:Input({
        Title = "Wishlist", Desc = "Comma separated, matches part of the shelf name",
        Value = CONFIG.BuyList, Placeholder = "Medium Armor,Shotgun Ammo,Hamburger",
        Callback = function(v) CONFIG.BuyList = v saveConfig() end,
    })
    shop:Slider({
        Title = "Max Price", Desc = "Never buy an item priced above this",
        Value = {Min = 0, Max = 50000, Default = CONFIG.BuyMaxPrice}, Step = 100,
        Callback = function(v) CONFIG.BuyMaxPrice = v saveConfig() end,
    })
    shop:Slider({
        Title = "Buy Range (studs)", Desc = "Shelves activate at 9 studs; stay under that",
        Value = {Min = 2, Max = 9, Default = CONFIG.BuyRange}, Step = 1,
        Callback = function(v) CONFIG.BuyRange = v saveConfig() end,
    })
    shop:Slider({
        Title = "Click Delay (s)", Value = {Min = 0.1, Max = 1, Default = CONFIG.BuyDelay}, Step = 0.02,
        Callback = function(v) CONFIG.BuyDelay = v saveConfig() end,
    })
    shop:Button({
        Title = "Buy Now",
        Callback = function()
            local n, msg = buyOnce()
            print("[DaHood] buy: " .. tostring(msg))
        end,
    })

    shop:Section({Title = "Shop ESP (where to buy)"})
    shop:Toggle({
        Title = "Shop ESP",
        Desc = "Glow the shop through walls, nearest first",
        Value = CONFIG.ShopEsp,
        Callback = function(s) CONFIG.ShopEsp = s saveConfig() end,
    })
    shop:Dropdown({
        Title = "What Glows",
        Desc = "Buildings = the store itself. Shelves = the individual buyable stand",
        Values = {"Buildings", "Shelves"},
        Value = CONFIG.ShopEspMode,
        Callback = function(v) CONFIG.ShopEspMode = v shopTargetsAt = 0 saveConfig() end,
    })
    shop:Slider({
        Title = "Building Survey Radius",
        Desc = "Studs around a shelf cluster that get searched for the store model",
        Value = {Min = 15, Max = 100, Default = CONFIG.ShopBuildingRadius}, Step = 5,
        Callback = function(v) CONFIG.ShopBuildingRadius = v buildingCache = {} saveConfig() end,
    })
    shop:Slider({
        Title = "Max Building Size",
        Desc = "Diagonal in studs. Anything bigger is map, not a store",
        Value = {Min = 100, Max = 1200, Default = CONFIG.ShopBuildingMaxSize}, Step = 25,
        Callback = function(v) CONFIG.ShopBuildingMaxSize = v buildingCache = {} saveConfig() end,
    })
    shop:Toggle({Title = "Guns (green)", Value = CONFIG.ShopEspGuns,
        Callback = function(s) CONFIG.ShopEspGuns = s saveConfig() end})
    shop:Toggle({Title = "Ammo (green)", Value = CONFIG.ShopEspAmmo,
        Callback = function(s) CONFIG.ShopEspAmmo = s saveConfig() end})
    shop:Toggle({Title = "Food (pink)", Value = CONFIG.ShopEspFood,
        Callback = function(s) CONFIG.ShopEspFood = s saveConfig() end})
    shop:Toggle({Title = "Armor", Value = CONFIG.ShopEspArmor,
        Callback = function(s) CONFIG.ShopEspArmor = s saveConfig() end})
    shop:Toggle({Title = "Everything Else", Value = CONFIG.ShopEspOther,
        Callback = function(s) CONFIG.ShopEspOther = s saveConfig() end})
    shop:Toggle({
        Title = "Name Tag",
        Desc = "GUN SHOP / FOOD SHOP over the building inside the tag distance",
        Value = CONFIG.ShopEspLabels,
        Callback = function(s) CONFIG.ShopEspLabels = s saveConfig() end,
    })
    shop:Slider({
        Title = "Tag Distance (studs)",
        Value = {Min = 20, Max = 600, Default = CONFIG.ShopEspLabelDist}, Step = 10,
        Callback = function(v) CONFIG.ShopEspLabelDist = v saveConfig() end,
    })
    shop:Slider({
        Title = "Max Lit Targets", Desc = "Roblox draws ~31 Highlights at once",
        Value = {Min = 5, Max = 31, Default = CONFIG.ShopEspMaxHighlights}, Step = 1,
        Callback = function(v) CONFIG.ShopEspMaxHighlights = v saveConfig() end,
    })
    shop:Colorpicker({
        Title = "Gun Colour", Default = colorFromHex(CONFIG.ShopEspGunColor, Color3.fromRGB(0, 255, 120)),
        Callback = function(c) CONFIG.ShopEspGunColor = "#" .. c:ToHex() saveConfig() end,
    })
    shop:Colorpicker({
        Title = "Ammo Colour", Default = colorFromHex(CONFIG.ShopEspAmmoColor, Color3.fromRGB(0, 255, 120)),
        Callback = function(c) CONFIG.ShopEspAmmoColor = "#" .. c:ToHex() saveConfig() end,
    })
    shop:Colorpicker({
        Title = "Food Colour", Desc = "Default is light pink",
        Default = colorFromHex(CONFIG.ShopEspFoodColor, Color3.fromRGB(255, 154, 200)),
        Callback = function(c) CONFIG.ShopEspFoodColor = "#" .. c:ToHex() saveConfig() end,
    })
    shop:Colorpicker({
        Title = "Armor Colour", Default = colorFromHex(CONFIG.ShopEspArmorColor, Color3.fromRGB(138, 180, 255)),
        Callback = function(c) CONFIG.ShopEspArmorColor = "#" .. c:ToHex() saveConfig() end,
    })
    shop:Colorpicker({
        Title = "Other Colour", Default = colorFromHex(CONFIG.ShopEspOtherColor, Color3.fromRGB(255, 255, 255)),
        Callback = function(c) CONFIG.ShopEspOtherColor = "#" .. c:ToHex() saveConfig() end,
    })

    local move = window:Tab({Title = "Movement", Icon = "wind"})
    move:Toggle({
        Title = "Fake Macro (hold bind = velocity speed)",
        Desc = "Velocity burst along move direction (bypasses WalkSpeed caps); high values risk kicks",
        Value = CONFIG.MacroSpeedEnabled,
        Callback = function(s) CONFIG.MacroSpeedEnabled = s saveConfig() end,
    })
    move:Dropdown({
        Title = "Macro Bind", Values = {"Q", "V", "E", "X", "Z", "C", "LeftAlt"},
        Value = CONFIG.MacroBind,
        Callback = function(v) CONFIG.MacroBind = v saveConfig() end,
    })
    move:Slider({
        Title = "Macro Speed", Value = {Min = 20, Max = 400, Default = CONFIG.MacroSpeedValue}, Step = 1,
        Callback = function(v) CONFIG.MacroSpeedValue = v saveConfig() end,
    })

    local vis = window:Tab({Title = "Visuals", Icon = "eye"})
    vis:Toggle({Title = "ESP Enabled", Value = CONFIG.EspEnabled,
        Callback = function(s) CONFIG.EspEnabled = s saveConfig() end})
    vis:Toggle({Title = "Boxes", Value = CONFIG.EspBoxes,
        Callback = function(s) CONFIG.EspBoxes = s saveConfig() end})
    vis:Toggle({Title = "Names", Value = CONFIG.EspNames,
        Callback = function(s) CONFIG.EspNames = s saveConfig() end})
    vis:Toggle({Title = "Health Bars", Value = CONFIG.EspHealth,
        Callback = function(s) CONFIG.EspHealth = s saveConfig() end})
    vis:Toggle({Title = "Distance", Value = CONFIG.EspDistance,
        Callback = function(s) CONFIG.EspDistance = s saveConfig() end})
    vis:Toggle({Title = "Held Tool", Value = CONFIG.EspTool,
        Callback = function(s) CONFIG.EspTool = s saveConfig() end})
    vis:Toggle({Title = "Tracers", Value = CONFIG.EspTracers,
        Callback = function(s) CONFIG.EspTracers = s saveConfig() end})
    vis:Slider({
        Title = "Tracer Thickness", Value = {Min = 1, Max = 6, Default = CONFIG.EspTracerThickness}, Step = 1,
        Callback = function(v) CONFIG.EspTracerThickness = v saveConfig() end,
    })
    vis:Toggle({Title = "Chams (Highlight)", Value = CONFIG.EspChams,
        Callback = function(s) CONFIG.EspChams = s saveConfig() end})
    vis:Slider({
        Title = "ESP Max Distance", Value = {Min = 200, Max = 5000, Default = CONFIG.EspMaxDist}, Step = 100,
        Callback = function(v) CONFIG.EspMaxDist = v saveConfig() end,
    })

    local anims = window:Tab({Title = "Animations", Icon = "sparkles"})
    anims:Dropdown({
        Title = "Animation Pack", Desc = "Gamepass pack animations without owning the pass (applies instantly)",
        Values = {"Default", "Perm"},
        Value = CONFIG.CurrentPack,
        Callback = function(v) applyPack(v) end,
    })
    anims:Button({
        Title = "Reapply Pack",
        Callback = function() applyPack(CONFIG.CurrentPack) end,
    })
    local emoteSel = "Dance"
    anims:Dropdown({
        Title = "Emote", Values = {"Wave", "Point", "Cheer", "Laugh", "Dance", "Dance2", "Dance3"},
        Value = emoteSel,
        Callback = function(v) emoteSel = v end,
    })
    anims:Button({
        Title = "Play Emote",
        Callback = function() playEmote(emoteSel) end,
    })
    anims:Button({
        Title = "Stop Emote",
        Callback = function() stopEmote() end,
    })
    local customId = ""
    anims:Input({
        Title = "Custom Animation Asset ID",
        Value = "",
        Placeholder = "rbxassetid or digits",
        Callback = function(v) customId = v end,
    })
    anims:Button({
        Title = "Play Custom ID",
        Callback = function() playEmote(customId) end,
    })
end

task.spawn(function()
    local ok, err = pcall(buildGui)
    if not ok then warn("[DaHood] GUI build failed: " .. tostring(err)) end
end)

-- RightShift show/hide (Window:Toggle primary, Close/Open fallbacks,
-- rebuild if destroyed -- the pattern proven in SunlitMeadowESP)
local lastGuiToggleAt = 0
toggleGuiWindow = function()
    if not guiWindow then
        task.spawn(function() buildGui() end)
        return guiVisible
    end
    local now = os.clock()
    if (now - lastGuiToggleAt) < 0.25 then return guiVisible end
    lastGuiToggleAt = now
    local ok = pcall(function() guiWindow:Toggle() end)
    if ok then
        guiVisible = not guiVisible
    elseif guiVisible then
        pcall(function() guiWindow:Close() end)
        guiVisible = false
    else
        pcall(function() guiWindow:Open() end)
        guiVisible = true
    end
    return guiVisible
end

trackConn(UIS.InputBegan:Connect(function(input, gp)
    if input.KeyCode == Enum.KeyCode.RightShift and input.UserInputState == Enum.UserInputState.Begin then
        if UIS:GetFocusedTextBox() then return end
        toggleGuiWindow()
    end
end))

trackConn(LP.CharacterAdded:Connect(function(char)
    currentEmoteTrack = nil
    -- fresh Animate: capture originals, then re-apply the saved pack
    task.wait(0.6)
    if not Runtime.alive then return end
    local anim = char:FindFirstChild("Animate")
    if anim then
        captureOriginals(char, anim)
        if CONFIG.CurrentPack and CONFIG.CurrentPack ~= "Default" then
            applyPack(CONFIG.CurrentPack)
        end
    end
end))

print("[DaHood] loaded (slim) - silent=" .. tostring(CONFIG.SilentPriority) .. " | getgenv().DaHood.stats()")

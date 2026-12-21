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
local RS = game:GetService("ReplicatedStorage")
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
    SilentJitter = 0.12,        -- studs; random offset around the target point (0 = exact center)
    TeamCheck = true,           -- skip crew / fellow officers / ranked teammates (MainModule.CheckTeam)

    -- Whitelist: players silent aim must never pick. Stored per entry as
    -- {id=UserId, name=username, display=DisplayName}; UserId is what matches,
    -- so a name change does not slip someone through.
    WhitelistEnabled = true,
    Whitelist = {},

    -- Auto reload: the game's own AutoReload script calls
    -- MainEvent:FireServer("Reload", tool) when a magazine empties; same call,
    -- same gate, so the server treats it as a normal reload.
    AutoReload = true,
    AutoReloadCooldown = 0.75,  -- the game's own client uses 0.75s
    AutoReloadAt = 0,           -- also reload when Ammo <= this (0 = only when empty)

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

    -- Shop ESP: glows the buyable shelves, guns/ammo green and food pink.
    ShopEsp = true,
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

    -- ESP: names only. White text with black outline above each player.
    EspEnabled = true,
    EspMaxDist = 2000,

    -- Fake macro movement: hold bind -> root velocity pushed along
    -- MoveDirection at macro speed (velocity-based, bypasses WalkSpeed)
    MacroSpeedEnabled = false,
    MacroBind = "Q",
    MacroSpeedValue = 310,
    MacroGroundedOnly = true,  -- push only while on the ground (avoids the airborne speed check)

    -- Triggerbot: fires the equipped gun while the silent-aim target sits inside
    -- TriggerbotFov pixels of the cursor. Uses the gun's own Activated path.
    Triggerbot = false,
    TriggerbotFov = 45,         -- px around cursor; 0 = any picked target

    -- Auto Stomp: the game's own Stomp remote on a KO'd enemy in range, plus
    -- the grab-break stomp its E handler uses.
    AutoStomp = true,
    AutoStompRange = 8,         -- studs
    AutoStompCooldown = 1.15,   -- seconds between stomps (the game's own E stomp is ~1.15s)

    -- Auto Block: hold block while reloading or out of ammo with an enemy near.
    AutoBlock = false,
    AutoBlockRange = 80,        -- studs

    -- Visual: clear the map fog locally (same effect as the game's MapFog off).
    ClearFog = true,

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
    EspEnabled = true, EspMaxDist = true, BuyEnabled = true, BuyKey = true, BuyList = true,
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
-- v6 drops the building-glow experiment. Its keys go away and the shelf
-- highlight comes back off; the shop buyer is untouched. v7 strips the full
-- ESP - names only now, so box/health/tracer/cham keys and the ally/enemy
-- colour keys are gone. v8 adds legit/OP combat tools: aim jitter, team check,
-- triggerbot, auto stomp, auto block, clear fog, early reload, grounded-only macro.
local CONFIG_VERSION = 8
local OBSOLETE_KEYS = {
    "SilentHitChance", "TargetRange",
    "AimlockEnabled", "AimlockBind", "AimlockPart", "AimlockSmoothness",
    "AimlockPrediction", "AimlockWallCheck", "AimlockRange", "AimlockShowCircle",
    "AutoReloadDelay",
    "ShopEspMode", "ShopBuildingRadius", "ShopBuildingMaxSize",
    "EspBoxes", "EspNames", "EspHealth", "EspDistance", "EspTool",
    "EspTracers", "EspTracerThickness", "EspChams",
    "WhitelistEsp", "EspAllyColor", "EspEnemyColor",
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
        -- v6 only strips the building-mode keys (handled above); the shelf
        -- highlight and the buyer are untouched.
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

-- MainModule (the game's own shared module) exposes CheckTeam: same crew,
-- fellow officer, or same ranked team. Require lazily so a cold client still
-- loads the script; the module table is cached by require.
local MainModule = nil
local function getMainModule()
    if MainModule then return MainModule end
    local ok, mod = pcall(require, RS:FindFirstChild("MainModule"))
    if ok and type(mod) == "table" then MainModule = mod return mod end
    return nil
end
local function isTeammate(plr)
    if not CONFIG.TeamCheck or not plr or plr == LP then return false end
    local mm = getMainModule()
    if not mm or type(mm.CheckTeam) ~= "function" then return false end
    local ok, same = pcall(mm.CheckTeam, LP, plr)
    return ok and same == true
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
        if isEnemy(plr) and not isKO(plr) and not wlBlocksAim(plr) and not isTeammate(plr) then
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
    local point = base
    if lead > 0 then
        point = base + (part.AssemblyLinearVelocity * lead)
        local cap = tonumber(CONFIG.SilentMaxLead) or 0
        local delta = point - base
        if cap > 0 and delta.Magnitude > cap then
            point = base + delta.Unit * cap
        end
    end
    -- Humanised jitter: a random offset inside a small sphere around the aim
    -- point. Every shot/pellet gets its own offset, so hit patterns are not
    -- pixel-identical and a shotgun blast still lands but not all on one point.
    local jitter = tonumber(CONFIG.SilentJitter) or 0
    if jitter > 0 then
        local u = math.random() * 2 - 1
        local a = math.random() * math.pi * 2
        local s = math.sqrt(math.max(0, 1 - u * u))
        point = point + Vector3.new(s * math.cos(a), u, s * math.sin(a)) * (jitter * math.random())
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
    if isTeammate(t.player) then return false end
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
    if CONFIG.MacroGroundedOnly and hum.FloorMaterial == Enum.Material.Air then return end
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
            local threshold = tonumber(CONFIG.AutoReloadAt) or 0
            if ammo and tonumber(ammo.Value) <= threshold then
                if reloadTool(tool) then
                    print("[DaHood] auto reload: " .. tostring(tool.Name))
                end
            end
        end
        task.wait(0.1)
    end
end)

-- ============ TRIGGERBOT (auto shoot) ============
-- The equipped gun's own client listens to Tool.Activated and runs the full
-- normal shot path (getCanShoot, shotgunSpread, shoot, ShootGun remote). We
-- only pull the trigger: when the silent-aim target sits inside the trigger
-- radius of the cursor, call Activate() on the gun. Semi-auto guns fire once
-- per Activated, so we re-pull at the gun's ShootingCooldown; automatic guns
-- (GunClientAutomaticShotgun) loop from one Activated until Deactivated, so
-- there we press once and hold until the target leaves. The gun client still
-- enforces its own cooldown, ammo and state gates, so nothing is bypassed -
-- this is auto-click, not a custom shot packet.
local triggerHeldTool = nil
local triggerLastPull = 0
local function isAutomaticTool(tool)
    if not tool then return false end
    for _, d in ipairs(tool:GetChildren()) do
        if d:IsA("LocalScript") and d.Name:find("Automatic") then return true end
    end
    return false
end
spawnTask(function()
    while Runtime.alive do
        local want = false
        local tool = nil
        if CONFIG.Triggerbot and CONFIG.SilentAim then
            local char = LP.Character
            tool = char and char:FindFirstChildWhichIsA("Tool")
            local ammo = tool and tool:FindFirstChild("Ammo")
            local be = char and char:FindFirstChild("BodyEffects")
            local target = refreshSilentTarget()
            if tool and ammo and target and target.part and target.part.Parent
                and tonumber(ammo.Value) > 0 then
                local stateOk = true
                if be then
                    local ko = be:FindFirstChild("K.O")
                    local dead = be:FindFirstChild("Dead")
                    if (ko and ko.Value == true) or (dead and dead.Value == true) then stateOk = false end
                end
                if stateOk then
                    local fov = tonumber(CONFIG.TriggerbotFov) or 45
                    if fov <= 0 then
                        want = true
                    else
                        local camera = workspace.CurrentCamera
                        if camera then
                            local okV, sp = pcall(function() return camera:WorldToViewportPoint(target.part.Position) end)
                            if okV and sp and sp.Z > 0 then
                                local mousePos = UIS:GetMouseLocation()
                                want = (Vector2.new(sp.X, sp.Y) - mousePos).Magnitude <= fov
                            end
                        end
                    end
                end
            end
        end
        if want and tool and tool:FindFirstChild("Ammo") then
            if triggerHeldTool ~= tool then
                -- target acquired (or weapon swapped): press once
                if triggerHeldTool then pcall(function() triggerHeldTool:Deactivate() end) end
                pcall(function() tool:Activate() end)
                triggerHeldTool = tool
                triggerLastPull = os.clock()
            elseif not isAutomaticTool(tool) then
                local cdVal = tool:FindFirstChild("ShootingCooldown")
                local cd = tonumber(cdVal and cdVal.Value) or 0.1
                if os.clock() - triggerLastPull >= cd then
                    pcall(function() tool:Activate() end)
                    triggerLastPull = os.clock()
                end
            end
        elseif triggerHeldTool then
            pcall(function() triggerHeldTool:Deactivate() end)
            triggerHeldTool = nil
        end
        task.wait(0.03)
    end
end)

-- ============ AUTO STOMP ============
-- Same remote the game's own E stomp uses: MainEvent:FireServer("Stomp").
-- Ground stomp: only when our BodyEffects passes MainModule.Activate (not
-- cuff/attacking/KO/grabbed/reload/forcefield) and a KO'd enemy is in range.
-- Grab break: Grabbed.Value with GRABBING_CONSTRAINT.BindableE, no Activate
-- gate - that is exactly the game's own escape branch.
local lastStompAt = 0
local lastGrabBreakAt = 0
local autoStompLast = "none"
local function grabBreakable(be)
    local grabbed = be and be:FindFirstChild("Grabbed")
    local v = grabbed and grabbed.Value
    if v and v:FindFirstChild("GRABBING_CONSTRAINT") then
        return v.GRABBING_CONSTRAINT:FindFirstChild("BindableE") ~= nil
    end
    return false
end
local function findKoEnemyNear(range)
    local myRoot = rootOf(LP)
    if not myRoot then return nil end
    local best, bestD = nil, math.huge
    for _, plr in ipairs(Players:GetPlayers()) do
        if isEnemy(plr) and isKO(plr) and not isTeammate(plr) then
            local char = plr.Character
            local be = char and char:FindFirstChild("BodyEffects")
            local dead = be and be:FindFirstChild("Dead")
            local root = char and char:FindFirstChild("HumanoidRootPart")
            if root and not (dead and dead.Value == true) then
                -- the game's own stomp is a downward ray from our feet, so a
                -- target on a roof or balcony is not stompable: same floor only
                local d = (root.Position - myRoot.Position).Magnitude
                if d <= range and math.abs(root.Position.Y - myRoot.Position.Y) <= 6 and d < bestD then
                    best, bestD = plr, d
                end
            end
        end
    end
    return best, bestD
end
spawnTask(function()
    while Runtime.alive do
        if CONFIG.AutoStomp then
            local now = os.clock()
            local char = LP.Character
            local be = char and char:FindFirstChild("BodyEffects")
            if be then
                local ko = be:FindFirstChild("K.O")
                local dead = be:FindFirstChild("Dead")
                if not (ko and ko.Value == true) and not (dead and dead.Value == true) then
                    local mainEvent = RS:FindFirstChild("MainEvent")
                    if mainEvent then
                        -- Grab break first: the game's own E handler fires at
                        -- once (no windup) when GRABBING_CONSTRAINT.BindableE is
                        -- present, so it must not wait behind the stomp cooldown.
                        if grabBreakable(be) then
                            if now - lastGrabBreakAt >= 0.5 then
                                pcall(function() mainEvent:FireServer("Stomp") end)
                                lastGrabBreakAt = now
                                autoStompLast = "grab-break"
                            end
                        else
                            local cooldown = tonumber(CONFIG.AutoStompCooldown) or 1.15
                            if now - lastStompAt >= cooldown then
                                local target, dist = findKoEnemyNear(tonumber(CONFIG.AutoStompRange) or 8)
                                if target then
                                    local mm = getMainModule()
                                    local canAct = true
                                    if mm and type(mm.Activate) == "function" then
                                        local ok, res = pcall(mm.Activate, be)
                                        canAct = ok and res == true
                                    end
                                    if canAct then
                                        pcall(function() mainEvent:FireServer("Stomp") end)
                                        lastStompAt = now
                                        autoStompLast = string.format("ko:%s@%.0f", target.Name, dist or 0)
                                    end
                                end
                            end
                        end
                    end
                end
            end
        end
        task.wait(0.12)
    end
end)

-- ============ AUTO BLOCK ============
-- Same remote the F key uses: MainEvent:FireServer("Block", true/false). Only
-- holds block while reloading or out of ammo with an enemy inside the trigger
-- range, and only releases the block it started itself.
local autoBlocking = false
local function sendBlock(on)
    local mainEvent = RS:FindFirstChild("MainEvent")
    if not mainEvent then return false end
    local ok = pcall(function() mainEvent:FireServer("Block", on and true or false) end)
    return ok
end
spawnTask(function()
    while Runtime.alive do
        local want = false
        if CONFIG.AutoBlock then
            local char = LP.Character
            local be = char and char:FindFirstChild("BodyEffects")
            local tool = char and char:FindFirstChildWhichIsA("Tool")
            local ammo = tool and tool:FindFirstChild("Ammo")
            if be then
                local ko = be:FindFirstChild("K.O")
                local dead = be:FindFirstChild("Dead")
                if not (ko and ko.Value == true) and not (dead and dead.Value == true) then
                    local reloading = be:FindFirstChild("Reload") and be.Reload.Value == true
                    local empty = ammo ~= nil and tonumber(ammo.Value) <= 0
                    if reloading or empty then
                        local myRoot = rootOf(LP)
                        local range = tonumber(CONFIG.AutoBlockRange) or 80
                        if myRoot then
                            for _, plr in ipairs(Players:GetPlayers()) do
                                if plr ~= LP and not isTeammate(plr) then
                                    local r = rootOf(plr)
                                    local hum = humOf(plr)
                                    if r and hum and hum.Health > 0 and not isKO(plr)
                                        and (r.Position - myRoot.Position).Magnitude <= range then
                                        want = true
                                        break
                                    end
                                end
                            end
                        end
                    end
                end
            end
        end
        if want and not autoBlocking then
            local char = LP.Character
            local be = char and char:FindFirstChild("BodyEffects")
            -- if the player is already blocking with F, leave their block alone
            if be and not be:FindFirstChild("Block") then
                if sendBlock(true) then autoBlocking = true end
            end
        elseif not want and autoBlocking then
            sendBlock(false)
            autoBlocking = false
        end
        task.wait(0.15)
    end
end)

-- ============ CLEAR FOG ============
-- Local-only override, the same Lighting values the game's own MapFog off uses
-- (FogEnd 100000 + Atmosphere density/haze/glare 0). Restored on toggle off
-- and on shutdown; re-applied each second in case the map resets it. The
-- original values are parked on getgenv() so a reload reuses the real originals
-- instead of capturing our own cleared 100000 as the "original".
local fogSaved = nil
local function restoreFog()
    local saved = G.__DaHoodFogOrig or fogSaved
    if not saved then return end
    local lighting = game:GetService("Lighting")
    pcall(function()
        lighting.FogEnd = saved.fogEnd
        lighting.FogStart = saved.fogStart
        local atmo = saved.atmo
        if atmo and atmo.Parent then
            atmo.Density = saved.density
            atmo.Haze = saved.haze
            atmo.Glare = saved.glare
        end
    end)
    fogSaved = nil
    if G.__DaHoodFogOrig == saved then G.__DaHoodFogOrig = nil end
end
local function applyClearFog()
    if not CONFIG.ClearFog then
        restoreFog()
        return
    end
    local lighting = game:GetService("Lighting")
    if not fogSaved then
        if type(G.__DaHoodFogOrig) ~= "table" then
            local atmo = lighting:FindFirstChildOfClass("Atmosphere")
            G.__DaHoodFogOrig = {
                fogEnd = lighting.FogEnd, fogStart = lighting.FogStart,
                atmo = atmo,
                density = atmo and atmo.Density, haze = atmo and atmo.Haze, glare = atmo and atmo.Glare,
            }
        end
        fogSaved = G.__DaHoodFogOrig
    end
    pcall(function()
        if lighting.FogEnd < 100000 then lighting.FogEnd = 100000 end
        local atmo = lighting:FindFirstChildOfClass("Atmosphere")
        if atmo then
            if atmo.Density ~= 0 then atmo.Density = 0 end
            if atmo.Haze ~= 0 then atmo.Haze = 0 end
            if atmo.Glare ~= 0 then atmo.Glare = 0 end
        end
    end)
end
applyClearFog()
spawnTask(function()
    while Runtime.alive do
        if CONFIG.ClearFog then applyClearFog() end
        task.wait(1)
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
        if not CONFIG.ShopEsp or not myRoot or #shopIndex == 0 then
            if #shopActive > 0 then shopClearSlots() end
        else
            local here = myRoot.Position
            local cands = {}
            for _, e in ipairs(shopIndex) do
                if e.model.Parent and e.anchor.Parent then
                    table.insert(cands, {
                        model = e.model, anchor = e.anchor, name = e.name,
                        price = e.price, cat = e.cat,
                        dist = (e.anchor.Position - here).Magnitude,
                    })
                end
            end
            table.sort(cands, function(a, b) return a.dist < b.dist end)
            -- Hysteresis: a shelf already lit keeps its slot while it stays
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
                    -- swap out the farthest chosen shelf that is not itself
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
                        -- touch it when the shelf actually changed.
                        if h.Adornee ~= c.model then h.Adornee = c.model end
                        h.FillColor = col
                        h.OutlineColor = col
                        if not h.Enabled then h.Enabled = true end
                    end
                    local label = s.label
                    if label then
                        label.Color = col
                        -- text is built in the per-frame placement pass, which
                        -- knows the live distance; only the colour changes here
                        s.text = nil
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
    local now = os.clock()
    for i = 1, #shopSlots do
        local s = shopSlots[i]
        local label = s and s.label
        if label then
            local a = shopActive[i]
            if a and labelOn and a.dist <= maxDist and a.anchor.Parent then
                local sp = camera:WorldToViewportPoint(a.anchor.Position + Vector3.new(0, 1.9, 0))
                if sp.Z > 0 then
                    label.Position = Vector2.new(sp.X, sp.Y)
                    -- the distance in the tag only needs 10 Hz; formatting that
                    -- string per slot per frame was 31 allocations a frame
                    if (now - (s.textAt or 0)) >= 0.1 then
                        s.textAt = now
                        s.text = string.format("%s  $%d  [%d]", a.name, math.floor(a.price or 0), math.floor(a.dist))
                    end
                    if s.text and label.Text ~= s.text then label.Text = s.text end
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

-- ============ ESP (names only) ============ --
-- One Drawing.Text per player: white name, black executor outline, parked
-- above the head. No boxes, bars, tracers, chams or distance tags. The text
-- is rebuilt at 10 Hz so a KO tag lands quickly without a string.format per
-- player per frame; position follows the camera every frame.
local ESP_NAME_COLOR = Color3.fromRGB(255, 255, 255)
local ESP_TEXT_HZ = 0.1

local espSets = setmetatable({}, {__mode = "k"})

local function espSetFor(plr)
    local s = espSets[plr]
    if s then return s end
    local d = Drawing.new("Text")
    d.Visible = false
    d.Size = 14
    d.Center = true
    d.Outline = true
    d.Color = ESP_NAME_COLOR
    s = {name = d, nameText = nil, textAt = -1}
    espSets[plr] = s
    return s
end

local function removeEsp(plr)
    local s = espSets[plr]
    if not s then return end
    if s.name and s.name.Remove then pcall(function() s.name:Remove() end) end
    espSets[plr] = nil
end

-- Silent-aim ring: thick, fully opaque, hue cycles with the wall clock.
local silentRing = nil
if Drawing and Drawing.new then
    local ok, ring = pcall(function() return Drawing.new("Circle") end)
    if ok and ring then silentRing = ring end
end

-- Reused across frames instead of a fresh table per frame; the value is the
-- frame id that last saw that player, so anything older is gone.
local espSeen = {}
local espFrame = 0

trackConn(RunService.RenderStepped:Connect(function()
    refreshSilentTarget()
    local now = os.clock()
    if silentRing then
        local mode = CONFIG.SilentPriority or "Cursor"
        silentRing.Visible = CONFIG.SilentAim and CONFIG.SilentShowCircle and Runtime.alive and mode == "Cursor"
        if silentRing.Visible then
            silentRing.Position = UIS:GetMouseLocation()
            silentRing.Radius = CONFIG.SilentFov
            silentRing.Thickness = 3
            silentRing.Filled = false
            silentRing.Transparency = 1
            silentRing.Color = Color3.fromHSV((now * 0.12) % 1, 0.85, 1)
        end
    end
    local myRoot = rootOf(LP)
    local camera = workspace.CurrentCamera
    if not myRoot or not camera then return end
    local vp = camera.ViewportSize
    local espOn = CONFIG.EspEnabled
    local maxDist = CONFIG.EspMaxDist
    local myPos = myRoot.Position
    espFrame = espFrame + 1
    local frameId = espFrame

    for _, plr in ipairs(Players:GetPlayers()) do
        if plr ~= LP then
            local c = plr.Character
            local root = c and c:FindFirstChild("HumanoidRootPart")
            local hum = c and c:FindFirstChildOfClass("Humanoid")
            if c and root and hum and hum.Health > 0 then
                local dist = (root.Position - myPos).Magnitude
                if espOn and dist <= maxDist then
                    espSeen[plr] = frameId
                    local head = c:FindFirstChild("Head")
                    local topPos = head and (head.Position + Vector3.new(0, 2.2, 0))
                        or (root.Position + Vector3.new(0, 3.4, 0))
                    local vt = camera:WorldToViewportPoint(topPos)
                    local s = espSetFor(plr)
                    if vt.Z > 0 and vt.X > -80 and vt.X < vp.X + 80
                        and vt.Y > -80 and vt.Y < vp.Y + 80 then
                        if (now - s.textAt) >= ESP_TEXT_HZ then
                            s.textAt = now
                            local nm = plr.Name
                            if isKO(plr) then nm = nm .. " [KO]" end
                            s.nameText = nm
                        end
                        if s.name.Text ~= s.nameText then s.name.Text = s.nameText end
                        s.name.Visible = true
                        s.name.Position = Vector2.new(vt.X, vt.Y)
                    elseif s.name.Visible then
                        s.name.Visible = false
                    end
                end
            end
        end
    end
    for plr, id in pairs(espSeen) do
        if id ~= frameId then
            removeEsp(plr)
            espSeen[plr] = nil
        end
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
    if triggerHeldTool then pcall(function() triggerHeldTool:Deactivate() end) triggerHeldTool = nil end
    if autoBlocking then sendBlock(false) autoBlocking = false end
    restoreFog()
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
            "silent=%s hooked=%s mode=%s part=%s fov=%s lead=%.2fs wl=%d target=%s | reload=%s busy=%s | gun=%s ammo=%s | buy=%s %s | pack=%s | tb=%s stomp=%s block=%s team=%s jitter=%s fog=%s",
            tostring(CONFIG.SilentAim), tostring(GunHandler ~= nil and GunHandler.shoot == gunShootHook),
            tostring(CONFIG.SilentPriority), tostring(CONFIG.SilentPart), tostring(CONFIG.SilentFov),
            lead, #(CONFIG.Whitelist or {}), st,
            tostring(CONFIG.AutoReload), tostring(reloading ~= nil and reloading.Value == true),
            tostring(tool and tool.Name), tostring(ammo and ammo.Value),
            tostring(CONFIG.BuyEnabled), BuyStats.last,
            tostring(CONFIG.CurrentPack),
            tostring(CONFIG.Triggerbot), tostring(CONFIG.AutoStomp), tostring(CONFIG.AutoBlock),
            tostring(CONFIG.TeamCheck), tostring(CONFIG.SilentJitter), tostring(CONFIG.ClearFog))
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
    stomp = function()
        local mainEvent = RS:FindFirstChild("MainEvent")
        if not mainEvent then return false end
        local ok = pcall(function() mainEvent:FireServer("Stomp") end)
        return ok
    end,
    block = function(on) return sendBlock(on and true or false) end,
    setTriggerbot = function(on) CONFIG.Triggerbot = on and true or false saveConfig() return CONFIG.Triggerbot end,
    setAutoBlock = function(on) CONFIG.AutoBlock = on and true or false saveConfig() return CONFIG.AutoBlock end,
    setTeamCheck = function(on) CONFIG.TeamCheck = on and true or false saveConfig() return CONFIG.TeamCheck end,
    setClearFog = function(on) CONFIG.ClearFog = on and true or false saveConfig() applyClearFog() return CONFIG.ClearFog end,
    isTeammate = function(plr) return isTeammate(plr) end,
    autoStompLast = function() return autoStompLast end,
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
    combat:Slider({
        Title = "Aim Jitter (studs)", Desc = "Random offset around the target point; 0 = exact center",
        Value = {Min = 0, Max = 0.6, Default = CONFIG.SilentJitter}, Step = 0.02,
        Callback = function(v) CONFIG.SilentJitter = v saveConfig() end,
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
        Title = "Team Check", Desc = "Never pick crewmates, fellow officers or ranked teammates (MainModule.CheckTeam)",
        Value = CONFIG.TeamCheck,
        Callback = function(s) CONFIG.TeamCheck = s saveConfig() end,
    })
    combat:Toggle({
        Title = "Show Silent FOV", Desc = "Thick rainbow ring at the cursor in Cursor mode",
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
    combat:Slider({
        Title = "Reload At (rounds)", Desc = "0 = only when empty; N = reload when Ammo <= N",
        Value = {Min = 0, Max = 8, Default = CONFIG.AutoReloadAt}, Step = 1,
        Callback = function(v) CONFIG.AutoReloadAt = v saveConfig() end,
    })
    combat:Section({Title = "Triggerbot (auto shoot)"})
    combat:Toggle({
        Title = "Triggerbot",
        Desc = "Pulls the trigger while the silent-aim target sits inside the trigger radius",
        Value = CONFIG.Triggerbot,
        Callback = function(s) CONFIG.Triggerbot = s saveConfig() end,
    })
    combat:Slider({
        Title = "Trigger Radius (px)", Desc = "Cursor distance to target; 0 = any picked target",
        Value = {Min = 0, Max = 400, Default = CONFIG.TriggerbotFov}, Step = 5,
        Callback = function(v) CONFIG.TriggerbotFov = v saveConfig() end,
    })
    combat:Section({Title = "Auto Stomp"})
    combat:Toggle({
        Title = "Auto Stomp",
        Desc = "Stomps KO'd enemies in range and breaks grabs with the game's own Stomp remote",
        Value = CONFIG.AutoStomp,
        Callback = function(s) CONFIG.AutoStomp = s saveConfig() end,
    })
    combat:Slider({
        Title = "Stomp Range (studs)", Value = {Min = 3, Max = 15, Default = CONFIG.AutoStompRange}, Step = 1,
        Callback = function(v) CONFIG.AutoStompRange = v saveConfig() end,
    })
    combat:Slider({
        Title = "Stomp Cooldown (s)", Value = {Min = 0.4, Max = 2.5, Default = CONFIG.AutoStompCooldown}, Step = 0.05,
        Callback = function(v) CONFIG.AutoStompCooldown = v saveConfig() end,
    })
    combat:Section({Title = "Auto Block"})
    combat:Toggle({
        Title = "Auto Block",
        Desc = "Holds block while reloading or empty with an enemy nearby; releases when ready",
        Value = CONFIG.AutoBlock,
        Callback = function(s) CONFIG.AutoBlock = s saveConfig() end,
    })
    combat:Slider({
        Title = "Block Trigger Range (studs)", Value = {Min = 20, Max = 200, Default = CONFIG.AutoBlockRange}, Step = 5,
        Callback = function(v) CONFIG.AutoBlockRange = v saveConfig() end,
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
        Title = "Highlight Shelves",
        Desc = "Glow the buyable shelves through walls, nearest first",
        Value = CONFIG.ShopEsp,
        Callback = function(s) CONFIG.ShopEsp = s saveConfig() end,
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
        Title = "Name / Price / Distance Tag",
        Desc = "Text above each lit shelf inside the tag distance",
        Value = CONFIG.ShopEspLabels,
        Callback = function(s) CONFIG.ShopEspLabels = s saveConfig() end,
    })
    shop:Slider({
        Title = "Tag Distance (studs)",
        Value = {Min = 20, Max = 600, Default = CONFIG.ShopEspLabelDist}, Step = 10,
        Callback = function(v) CONFIG.ShopEspLabelDist = v saveConfig() end,
    })
    shop:Slider({
        Title = "Max Lit Shelves", Desc = "Roblox draws ~31 Highlights at once",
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
    move:Toggle({
        Title = "Grounded Only",
        Desc = "Only push while on the ground - avoids the airborne speed check",
        Value = CONFIG.MacroGroundedOnly,
        Callback = function(s) CONFIG.MacroGroundedOnly = s saveConfig() end,
    })

    local vis = window:Tab({Title = "Visuals", Icon = "eye"})
    vis:Toggle({Title = "ESP Enabled",
        Desc = "Player names only: white text, black outline, over each head",
        Value = CONFIG.EspEnabled,
        Callback = function(s) CONFIG.EspEnabled = s saveConfig() end})
    vis:Slider({
        Title = "ESP Max Distance", Desc = "Studs; names beyond this are not drawn",
        Value = {Min = 200, Max = 5000, Default = CONFIG.EspMaxDist}, Step = 100,
        Callback = function(v) CONFIG.EspMaxDist = v saveConfig() end,
    })
    vis:Toggle({
        Title = "Clear Fog",
        Desc = "Clears the map fog locally (same values as the game's MapFog off); restored on toggle off",
        Value = CONFIG.ClearFog,
        Callback = function(s) CONFIG.ClearFog = s saveConfig() applyClearFog() end,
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

print("[DaHood] loaded (slim) - silent=" .. tostring(CONFIG.SilentPriority) .. " jitter=" .. tostring(CONFIG.SilentJitter) .. " | getgenv().DaHood.stats()")

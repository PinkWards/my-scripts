-- Da Hood: aimlock (camera lock) + silent aim (hit redirect) + ESP + fake macro
-- movement + animation packs + shop wishlist buyer.
-- Slim build, WindUI GUI. Toggle GUI: RightShift. Aimlock: hold Right Mouse.
-- Shop: press B at a counter.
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

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UIS = game:GetService("UserInputService")
local HS = game:GetService("HttpService")
local LP = Players.LocalPlayer

local CONFIG = {
    -- Aimlock (camera lock). Hold --AimlockBind to swing the camera onto the
    -- player nearest your cursor. A camera lock aims by turning your view:
    -- Mouse.Hit is a ray from the camera through the cursor, so the gun follows.
    AimlockEnabled = true,
    AimlockBind = "RightMouse",
    AimlockPart = "HumanoidRootPart",
    AimlockSmoothness = 0.60,   -- 1 = snap, lower = smoother swing
    AimlockPrediction = 0.085,  -- velocity * prediction
    AimlockWallCheck = true,    -- skip targets with geometry in the way
    AimlockRange = 400,         -- studs, 0 = unlimited
    AimlockShowCircle = true,   -- faint ring marking the lock area

    -- Silent aim (hit redirect). No camera movement: GunHandler.shoot takes the
    -- aim point as an argument, so the module is wrapped and the bullet is told
    -- to land on the target. The gun's own Range and wall raycast still apply.
    SilentAim = false,
    SilentPart = "UpperTorso",
    SilentFov = 300,            -- px radius around the cursor
    SilentPrediction = 0.09,    -- velocity * prediction
    SilentWallCheck = true,
    SilentRange = 400,          -- studs, 0 = unlimited
    SilentShowCircle = true,

    -- Shop: stands at the counter and buys the wishlist with real mouse
    -- clicks. Da Hood's shop is a server-side ClickDetector, so the click has
    -- to come from real input; the item also has to be within 9 studs.
    BuyEnabled = false,
    BuyKey = "B",
    BuyList = "Medium Armor,Shotgun Ammo,Hamburger,Taco",
    BuyMaxPrice = 5000,         -- never buy an item priced above this
    BuyRange = 8,               -- studs; the detector allows 9
    BuyDelay = 0.28,            -- seconds between clicks

    -- ESP
    EspEnabled = true,
    EspBoxes = true,
    EspNames = true,
    EspHealth = true,
    EspDistance = true,
    EspTool = true,
    EspTracers = false,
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

local ConfigPath = "DaHood/Config.json"
local function saveConfig()
    if not writefile then return end
    pcall(function()
        if isfolder and not isfolder("DaHood") then makefolder("DaHood") end
        writefile(ConfigPath, HS:JSONEncode(CONFIG))
    end)
end
-- v2 replaced silent aim with aimlock; old configs carry Silent* keys and an
-- E keybind that would silently override the new Right Click default.
local CONFIG_VERSION = 2
local OBSOLETE_KEYS = {
    "SilentAim", "SilentPart", "SilentFov", "SilentPrediction",
    "SilentHitChance", "SilentWallCheck", "TargetRange", "TeamCheck",
}
local function loadConfig()
    if isfile and isfile(ConfigPath) then
        local ok, data = pcall(function() return HS:JSONDecode(readfile(ConfigPath)) end)
        if ok and type(data) == "table" then
            if (tonumber(data.ConfigVersion) or 1) < CONFIG_VERSION then
                for _, k in ipairs(OBSOLETE_KEYS) do data[k] = nil end
                data.AimlockBind = "RightMouse"
                data.AimlockEnabled = true
            end
            for k, v in pairs(data) do CONFIG[k] = v end
        end
    end
    CONFIG.ConfigVersion = CONFIG_VERSION
end
loadConfig()

local G = getgenv()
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
local function aliveCharPart(plr, partName)
    local c = plr and plr.Character
    if not c then return nil end
    local hum = c:FindFirstChildOfClass("Humanoid")
    if not hum or hum.Health <= 0 then return nil end
    return c:FindFirstChild(partName)
end

-- ============ AIMLOCK (camera lock) ============
-- Hold the bind and the real camera swings onto the player nearest the cursor.
-- A camera lock aims by turning the view: Mouse.Hit is a ray from the camera
-- through the cursor, so whatever the camera looks at is what the gun reads.
local aimlockHeld = false
local aimlockTarget = nil
local aimlockLastScan = 0

local BIND_MOUSE = {
    RightMouse = Enum.UserInputType.MouseButton2,
    LeftMouse = Enum.UserInputType.MouseButton1,
    MiddleMouse = Enum.UserInputType.MouseButton3,
}
local BINDS = {"RightMouse", "LeftMouse", "MiddleMouse", "E", "Q", "F", "R", "V", "C", "LeftAlt", "LeftShift"}
local BIND_LABEL = {
    RightMouse = "Right Click", LeftMouse = "Left Click", MiddleMouse = "Middle Click",
}
for _, n in ipairs({"E", "Q", "F", "R", "V", "C", "LeftAlt", "LeftShift"}) do BIND_LABEL[n] = n end

-- The bind is either a mouse button or a key; match whichever the input is.
local function bindHit(input)
    local want = CONFIG.AimlockBind
    local mouse = BIND_MOUSE[want]
    if mouse then return input.UserInputType == mouse end
    local ok, kc = pcall(function() return Enum.KeyCode[want] end)
    return ok and input.KeyCode == kc
end

-- Nearest player to the cursor, measured in screen space. Behind-camera and
-- (optionally) wall-blocked players are skipped.
local function computeAimlockTarget()
    local myRoot = rootOf(LP)
    local camera = workspace.CurrentCamera
    if not myRoot or not camera then return nil end
    local mousePos = UIS:GetMouseLocation()
    local maxRange = (CONFIG.AimlockRange and CONFIG.AimlockRange > 0) and CONFIG.AimlockRange or math.huge
    local best, bestScreen = nil, math.huge
    for _, plr in ipairs(Players:GetPlayers()) do
        if plr ~= LP and not isKO(plr) then
            local part = aliveCharPart(plr, CONFIG.AimlockPart) or aliveCharPart(plr, "HumanoidRootPart")
            if part then
                local dist3d = (part.Position - myRoot.Position).Magnitude
                if dist3d <= maxRange then
                    local okV, sp = pcall(function() return camera:WorldToViewportPoint(part.Position) end)
                    if okV and sp and sp.Z > 0 then
                        local screenDist = (Vector2.new(sp.X, sp.Y) - mousePos).Magnitude
                        if screenDist < bestScreen then
                            if not CONFIG.AimlockWallCheck
                                or #camera:GetPartsObscuringTarget(
                                    {camera.CFrame.Position, part.Position},
                                    {LP.Character, plr.Character}) == 0 then
                                bestScreen = screenDist
                                best = {player = plr, part = part, screen = screenDist, studs = dist3d}
                            end
                        end
                    end
                end
            end
        end
    end
    return best
end

-- Same screen-space pick, but for the hit redirect: FOV is a pixel radius
-- around the cursor and there is no camera movement at all.
local function selectOnScreen(partName, fovPx, maxRange, needLOS)
    local myRoot = rootOf(LP)
    local camera = workspace.CurrentCamera
    if not myRoot or not camera then return nil end
    local mousePos = UIS:GetMouseLocation()
    local cap = (maxRange and maxRange > 0) and maxRange or math.huge
    local best, bestScreen = nil, math.huge
    for _, plr in ipairs(Players:GetPlayers()) do
        if isEnemy(plr) and not isKO(plr) then
            local part = aliveCharPart(plr, partName) or aliveCharPart(plr, "HumanoidRootPart")
            if part then
                local dist3d = (part.Position - myRoot.Position).Magnitude
                if dist3d <= cap then
                    local okV, sp = pcall(function() return camera:WorldToViewportPoint(part.Position) end)
                    if okV and sp and sp.Z > 0 then
                        local screenDist = (Vector2.new(sp.X, sp.Y) - mousePos).Magnitude
                        if screenDist <= fovPx and screenDist < bestScreen then
                            if not needLOS or #camera:GetPartsObscuringTarget(
                                {camera.CFrame.Position, part.Position},
                                {LP.Character, plr.Character}) == 0 then
                                bestScreen = screenDist
                                best = {player = plr, part = part, screen = screenDist, studs = dist3d}
                            end
                        end
                    end
                end
            end
        end
    end
    return best
end

-- ============ SILENT AIM (hit redirect) ============
-- Ground truth, from ReplicatedStorage.Modules.GunHandler: shoot() takes an
-- AimPosition, raycasts from the muzzle towards it inside the gun's Range,
-- and returns (Position, Instance, Normal), which GunClient then puts on the
-- wire as MainEvent:FireServer("ShootGun", Handle, Muzzle, pos, inst, normal, ...).
-- The client decides the hit point, so wrapping shoot and handing it the
-- target's position is a real hit redirect - no camera, no Mouse hook. A wall
-- still stops the raycast, so line of sight stays honest.
local GunHandler = nil
local gunShootOriginal = nil
local gunShootHook = nil
local silentTarget = nil
local silentLastScan = 0

local function refreshSilentTarget()
    if not (CONFIG.SilentAim and Runtime.alive) then
        silentTarget = nil
        return nil
    end
    local now = os.clock()
    if now - silentLastScan >= 0.10 then
        silentLastScan = now
        silentTarget = selectOnScreen(CONFIG.SilentPart, CONFIG.SilentFov,
            CONFIG.SilentRange, CONFIG.SilentWallCheck)
    end
    local t = silentTarget
    if t and (not t.part or not t.part.Parent) then silentTarget = nil return nil end
    return silentTarget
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
        local t = refreshSilentTarget()
        if not t or not gunShootOriginal then return gunShootOriginal(args) end
        local copy = {}
        for k, v in pairs(args) do copy[k] = v end
        copy.AimPosition = t.part.Position
            + (t.part.AssemblyLinearVelocity * (tonumber(CONFIG.SilentPrediction) or 0))
        copy.Hit = nil
        copy.Normal = nil
        local packed = table.pack(pcall(gunShootOriginal, copy))
        if packed[1] then return table.unpack(packed, 2, packed.n) end
        -- The engine refused the redirect: shoot where the player aimed.
        return gunShootOriginal(args)
    end
    mod.shoot = gunShootHook
    return true
end

trackConn(UIS.InputBegan:Connect(function(input, gp)
    if gp then return end
    if bindHit(input) then
        aimlockHeld = true
        aimlockTarget = nil          -- fresh acquisition on every press
    end
end))
trackConn(UIS.InputEnded:Connect(function(input)
    if bindHit(input) then
        aimlockHeld = false
        aimlockTarget = nil
    end
end))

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

-- ============ SHOP (auto buy) ============
-- Da Hood's shelves are server-side ClickDetectors inside Workspace.Ignored.Shop,
-- named "[Item] - $price" or "20 [Ammo] - $price". fireclickdetector does not
-- reach the server here, so the purchase goes out as a real cursor move plus a
-- real left click, which is why the item has to be inside the 9-stud activation
-- range and on screen. Nothing is teleported.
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

-- One real click on a shop item. Needs the Roblox window focused: the executor's
-- mouse move and click are native OS input.
local function clickShopItem(anchor)
    local camera = workspace.CurrentCamera
    if not camera or not anchor then return false end
    local ok, sp = pcall(function() return camera:WorldToViewportPoint(anchor.Position) end)
    if not ok or not sp or sp.Z <= 0 then return false end
    local vp = camera.ViewportSize
    if sp.X < 0 or sp.Y < 0 or sp.X > vp.X or sp.Y > vp.Y then return false end
    if not mousemoveabs or not mouse1click then return false end
    pcall(function() mousemoveabs(sp.X, sp.Y) end)
    task.wait(0.04)
    pcall(function() mouse1click() end)
    return true
end

local BuyStats = {last = "never run", clicks = 0}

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
    local range = tonumber(CONFIG.BuyRange) or 8
    local delay = tonumber(CONFIG.BuyDelay) or 0.28
    local clicked, offscreen, far = 0, 0, 0
    for _, item in ipairs(shop:GetChildren()) do
        local name, price = parseShopName(item.Name)
        local anchor = anchorOf(item)
        if name and anchor and price and price <= maxPrice then
            local lower = name:lower()
            local wanted = false
            for _, tok in ipairs(tokens) do
                if lower:find(tok, 1, true) then wanted = true break end
            end
            if wanted and Runtime.alive then
                if (anchor.Position - myRoot.Position).Magnitude > range then
                    far = far + 1
                elseif clickShopItem(anchor) then
                    clicked = clicked + 1
                    task.wait(delay)
                else
                    offscreen = offscreen + 1
                end
            end
        end
    end
    BuyStats.clicks = BuyStats.clicks + clicked
    BuyStats.last = string.format("clicked=%d offscreen=%d outOfRange=%d", clicked, offscreen, far)
    return clicked, BuyStats.last
end

local function buyKeyHit(input)
    local want = CONFIG.BuyKey or BUY_KEY_FALLBACK
    local ok, kc = pcall(function() return Enum.KeyCode[want] end)
    return ok and input.KeyCode == kc
end

trackConn(UIS.InputBegan:Connect(function(input, gp)
    if gp or input.UserInputType ~= Enum.UserInputType.Keyboard then return end
    if not CONFIG.BuyEnabled or not Runtime.alive then return end
    if buyKeyHit(input) then spawnTask(function() buyOnce() end) end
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
-- Crosshair dot drawn while aimlock is held: marks the point the lock measures
-- from, so it is obvious which player will be picked.
local crosshair = nil
local silentRing = nil
if Drawing and Drawing.new then
    local ok, dot = pcall(function() return Drawing.new("Circle") end)
    if ok and dot then crosshair = dot end
    local ok2, ring = pcall(function() return Drawing.new("Circle") end)
    if ok2 and ring then silentRing = ring end
end

trackConn(RunService.RenderStepped:Connect(function()
    -- Aimlock: acquire once on press, keep the camera Lerping onto the part.
    -- Reacquisition is throttled: the scan is 30 players plus an occlusion
    -- raycast each, which is too much to run at frame rate.
    local aiming = CONFIG.AimlockEnabled and aimlockHeld and Runtime.alive
    if aiming then
        local now = os.clock()
        if not aimlockTarget or not aimlockTarget.part or not aimlockTarget.part.Parent then
            if now - (aimlockLastScan or 0) >= 0.20 then
                aimlockLastScan = now
                aimlockTarget = computeAimlockTarget()
            end
        else
            local tgtChar = aimlockTarget.player and aimlockTarget.player.Character
            local hum = tgtChar and tgtChar:FindFirstChildOfClass("Humanoid")
            local state = hum and hum:GetState()
            local degraded = (not tgtChar) or (not hum) or hum.Health <= 0
                or isKO(aimlockTarget.player)
                or state == Enum.HumanoidStateType.Dead
                or state == Enum.HumanoidStateType.Physics
            if degraded then aimlockTarget = nil end
        end
        local camera = workspace.CurrentCamera
        local t = aimlockTarget
        if camera and t and t.part and t.part.Parent then
            local aimAt = t.part.Position + (t.part.AssemblyLinearVelocity * CONFIG.AimlockPrediction)
            local want = CFrame.lookAt(camera.CFrame.Position, aimAt)
            -- A smoothness of 1 must be a hard snap; Lerp at 1 is already exact.
            workspace.CurrentCamera.CFrame = camera.CFrame:Lerp(want, CONFIG.AimlockSmoothness)
        end
    end
    if crosshair then
        crosshair.Visible = aiming and CONFIG.AimlockShowCircle and true or false
        if crosshair.Visible then
            crosshair.Position = UIS:GetMouseLocation()
            crosshair.Radius = 3
            crosshair.Thickness = 1
            crosshair.Filled = true
            crosshair.Transparency = 0.35
            crosshair.Color = aimlockTarget and Color3.fromRGB(0, 255, 140) or Color3.fromRGB(230, 230, 230)
        end
    end
    refreshSilentTarget()
    if silentRing then
        silentRing.Visible = CONFIG.SilentAim and CONFIG.SilentShowCircle and Runtime.alive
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
                        local isFoe = isEnemy(plr)
                        local col = isFoe and Color3.fromRGB(255, 70, 70) or Color3.fromRGB(90, 200, 255)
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
                            s.tracer.Thickness = 1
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
    local root = char and char:FindFirstChild("HumanoidRootPart")
    if not anim or not hum then return false end
    captureOriginals(char, anim)
    local pack = nil
    if packName and packName ~= "Default" then pack = PACKS[packName] end
    local source = pack or originalsByChar[char]
    if not source then return false end
    spawnTask(function()
        if root then pcall(function() root.Anchored = true end) end
        pcall(function() hum.Jump = false end)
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
        task.wait(1)
        if root then pcall(function() root.Anchored = false end) end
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
    if crosshair then pcall(function() crosshair:Remove() end) crosshair = nil end
    if silentRing then pcall(function() silentRing:Remove() end) silentRing = nil end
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
        local tgt = "nil"
        local t = aimlockTarget
        if t and t.player and t.player.Parent then
            tgt = string.format("%s@%.0fst/%.0fpx", t.player.Name, t.studs or 0, t.screen or 0)
        end
        local st = "nil"
        local s = silentTarget
        if s and s.player and s.player.Parent then
            st = string.format("%s@%.0fst/%.0fpx", s.player.Name, s.studs or 0, s.screen or 0)
        end
        return string.format(
            "aimlock=%s held=%s target=%s | silent=%s hooked=%s hit=%s fov=%s | buy=%s %s | pack=%s",
            tostring(CONFIG.AimlockEnabled), tostring(aimlockHeld), tgt,
            tostring(CONFIG.SilentAim), tostring(GunHandler ~= nil and GunHandler.shoot == gunShootHook),
            st, tostring(CONFIG.SilentFov),
            tostring(CONFIG.BuyEnabled), BuyStats.last,
            tostring(CONFIG.CurrentPack))
    end,
    setAimlock = function(on) CONFIG.AimlockEnabled = on and true or false saveConfig() return CONFIG.AimlockEnabled end,
    setSilent = function(on)
        CONFIG.SilentAim = on and true or false
        saveConfig()
        if CONFIG.SilentAim then installShootHook() end
        return CONFIG.SilentAim
    end,
    buy = function() return buyOnce() end,
    installShootHook = function() return installShootHook() end,
    -- Manual arm, for testing the bind without touching the mouse.
    armLock = function(on)
        aimlockHeld = on and true or false
        aimlockTarget = nil
        aimlockLastScan = 0
        return aimlockHeld
    end,
    findTarget = function() return computeAimlockTarget() end,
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
    combat:Toggle({
        Title = "Aimlock",
        Desc = "Hold " .. tostring(BIND_LABEL[CONFIG.AimlockBind] or CONFIG.AimlockBind) .. " and the camera swings onto the player nearest your cursor",
        Value = CONFIG.AimlockEnabled,
        Callback = function(s) CONFIG.AimlockEnabled = s saveConfig() end,
    })
    combat:Dropdown({
        Title = "Aimlock Bind", Values = BINDS,
        Value = BIND_LABEL[CONFIG.AimlockBind],
        Callback = function(v)
            for key, label in pairs(BIND_LABEL) do
                if label == v then CONFIG.AimlockBind = key saveConfig() return end
            end
        end,
    })
    combat:Dropdown({
        Title = "Aimlock Part", Values = {"HumanoidRootPart", "Head", "UpperTorso", "LowerTorso"},
        Value = CONFIG.AimlockPart,
        Callback = function(v) CONFIG.AimlockPart = v saveConfig() end,
    })
    combat:Slider({
        Title = "Aimlock Smoothness", Desc = "1 = instant snap, lower = smoother swing",
        Value = {Min = 0.01, Max = 1, Default = CONFIG.AimlockSmoothness}, Step = 0.01,
        Callback = function(v) CONFIG.AimlockSmoothness = v saveConfig() end,
    })
    combat:Slider({
        Title = "Aimlock Prediction", Value = {Min = 0, Max = 0.4, Default = CONFIG.AimlockPrediction}, Step = 0.005,
        Callback = function(v) CONFIG.AimlockPrediction = v saveConfig() end,
    })
    combat:Slider({
        Title = "Aimlock Range (studs)", Value = {Min = 50, Max = 1000, Default = CONFIG.AimlockRange}, Step = 10,
        Callback = function(v) CONFIG.AimlockRange = v saveConfig() end,
    })
    combat:Toggle({
        Title = "Aimlock Wall Check", Desc = "Skip targets with geometry in the way (camera ray test)",
        Value = CONFIG.AimlockWallCheck,
        Callback = function(s) CONFIG.AimlockWallCheck = s saveConfig() end,
    })
    combat:Toggle({
        Title = "Show Lock Dot", Desc = "Crosshair dot at the cursor while the lock is armed (green = target held)",
        Value = CONFIG.AimlockShowCircle,
        Callback = function(s) CONFIG.AimlockShowCircle = s saveConfig() end,
    })
    combat:Section({Title = "Silent Aim (hit redirect)"})
    combat:Toggle({
        Title = "Silent Aim",
        Desc = "Bullets land on the player nearest the cursor - no camera movement. Honest walls and gun Range still apply",
        Value = CONFIG.SilentAim,
        Callback = function(s)
            CONFIG.SilentAim = s
            saveConfig()
            if s then installShootHook() end
        end,
    })
    combat:Dropdown({
        Title = "Silent Part", Values = {"Head", "UpperTorso", "HumanoidRootPart", "LowerTorso"},
        Value = CONFIG.SilentPart,
        Callback = function(v) CONFIG.SilentPart = v saveConfig() end,
    })
    combat:Slider({
        Title = "Silent FOV (px)", Desc = "Pixel radius around the cursor that counts as a target",
        Value = {Min = 20, Max = 800, Default = CONFIG.SilentFov}, Step = 5,
        Callback = function(v) CONFIG.SilentFov = v saveConfig() end,
    })
    combat:Slider({
        Title = "Silent Prediction", Value = {Min = 0, Max = 0.4, Default = CONFIG.SilentPrediction}, Step = 0.005,
        Callback = function(v) CONFIG.SilentPrediction = v saveConfig() end,
    })
    combat:Slider({
        Title = "Silent Range (studs)", Desc = "0 = unlimited, but the gun's own Range still caps the bullet",
        Value = {Min = 0, Max = 1000, Default = CONFIG.SilentRange}, Step = 10,
        Callback = function(v) CONFIG.SilentRange = v saveConfig() end,
    })
    combat:Toggle({
        Title = "Silent Wall Check", Desc = "Only redirect when the target is visible",
        Value = CONFIG.SilentWallCheck,
        Callback = function(s) CONFIG.SilentWallCheck = s saveConfig() end,
    })
    combat:Toggle({
        Title = "Show Silent FOV", Desc = "Ring at the cursor showing the silent-aim radius (green = target held)",
        Value = CONFIG.SilentShowCircle,
        Callback = function(s) CONFIG.SilentShowCircle = s saveConfig() end,
    })

    local shop = window:Tab({Title = "Shop", Icon = "shopping-cart"})
    shop:Toggle({
        Title = "Auto Buy",
        Desc = "Press the buy key at a counter: clicks every wishlist item within range",
        Value = CONFIG.BuyEnabled,
        Callback = function(s) CONFIG.BuyEnabled = s saveConfig() end,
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

print("[DaHood] loaded (slim) - aimlock bind=" .. tostring(CONFIG.AimlockBind) .. " | getgenv().DaHood.stats()")

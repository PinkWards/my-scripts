-- Da Hood: silent aim + aimlock + ESP + movement, WindUI mini GUI.
-- Mechanics researched from public Super Ring / aimlock scripts:
--  silent aim = __index hook on Mouse.Hit/Target returning the target
--  part's predicted CFrame; aimlock = camera snap while key held.
-- Toggle GUI: RightShift. Console: getgenv().DaHood.stats() / .shutdown()

-- Da Hood family places (orig + customs/modded variants seen in public
-- scripts). Unknown place -> refuse to load (second lock after the
-- autoexec loader guard, same pattern as SunlitMeadowESP).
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
local RS = game:GetService("ReplicatedStorage")
local HS = game:GetService("HttpService")
local LP = Players.LocalPlayer
local Mouse = LP:GetMouse()
local Camera = workspace.CurrentCamera

local CONFIG = {
    -- Silent aim
    SilentAim = false,         -- OFF by default: enable + tune it into your gameplay yourself
    SilentPart = "Head",       -- Head | UpperTorso | HumanoidRootPart | LowerTorso
    SilentFov = 90,            -- px from cursor
    SilentPrediction = 0.10,   -- velocity * prediction
    SilentHitChance = 60,      -- % (mild default; 100 = every shot redirects)
    SilentWallCheck = false,   -- require line of sight
    TargetRange = 1500,        -- studs
    TeamCheck = true,          -- skip same crew/team

    -- Aimlock (camera)
    Aimlock = false,
    AimlockBind = "RightAlt",  -- hold to lock
    AimlockSmoothing = 0.35,   -- camera lerp 0..1 (1 = snap)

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

    -- Movement
    SpeedEnabled = false,
    SpeedValue = 60,
    MacroSpeedEnabled = false, -- hold bind for a speed burst (like pros' MacroSpeed), release restores
    MacroBind = "V",
    MacroSpeedValue = 65,
    FlyEnabled = false,
    FlyBind = "X",
    FlySpeed = 60,
    InfiniteJump = false,
    Noclip = false,
    ClickTpBind = "F",

    -- Combat automation
    AutoClick = false,         -- hold bind to rapid-fire the equipped tool
    AutoClickBind = "LeftAlt",
    AutoClickCps = 10,
    KillAura = false,          -- auto-fire equipped tool at enemies in radius
    KillAuraRadius = 40,
    AutoStomp = false,
    AntiStomp = false,
    AutoReload = false,
    InfiniteStamina = false,
    CashAura = false,
}

local ConfigPath = "DaHood/Config.json"
local function saveConfig()
    if not writefile then return end
    pcall(function()
        if isfolder and not isfolder("DaHood") then makefolder("DaHood") end
        writefile(ConfigPath, HS:JSONEncode(CONFIG))
    end)
end
local function loadConfig()
    if isfile and isfile(ConfigPath) then
        local ok, data = pcall(function() return HS:JSONDecode(readfile(ConfigPath)) end)
        if ok and type(data) == "table" then
            for k, v in pairs(data) do CONFIG[k] = v end
        end
    end
end
loadConfig()

local G = getgenv()
local Runtime = {alive = true, connections = {}}
local function trackConn(c)
    if c then table.insert(Runtime.connections, c) end
    return c
end
local stats = {silentRedirects = 0, auraShots = 0, stomps = 0, pins = 0}

local function warnOnce(msg)
    if (os.clock() - (stats._wAt or 0)) > 2 then
        stats._wAt = os.clock()
        warn("[DaHood] " .. msg)
    end
end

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
    if not plr or plr == LP then return false end
    if CONFIG.TeamCheck then
        local myCrew = LP:GetAttribute("Crew")
        local theirCrew = plr:GetAttribute("Crew")
        if myCrew ~= nil and theirCrew ~= nil and myCrew == theirCrew then return false end
        if LP.TeamColor and plr.TeamColor and LP.TeamColor ~= plr.TeamColor then
            return true
        end
        -- equal team colours (or neutral) fall through: Da Hood is FFA
        -- by default; crew attribute above is the real check when present
        if LP.TeamColor == plr.TeamColor and LP.TeamColor ~= BrickColor.new("White") then
            return false
        end
    end
    return true
end
local function aliveCharPart(plr, partName)
    local c = plr and plr.Character
    if not c then return nil end
    local hum = c:FindFirstChildOfClass("Humanoid")
    if not hum or hum.Health <= 0 then return nil end
    return c:FindFirstChild(partName)
end

-- ============ TARGET SELECTION (shared silent/aimlock/aura) ============
local currentSilentPart = nil
local currentTargetPlayer = nil

local function hasLOS(fromPos, toPos, targetChar)
    local params = RaycastParams.new()
    params.FilterType = Enum.RaycastFilterType.Exclude
    local excl = {LP.Character, targetChar}
    params.FilterDescendantsInstances = excl
    local dir = toPos - fromPos
    local ok, hit = pcall(function() return workspace:Raycast(fromPos, dir, params) end)
    if not ok or not hit then return true end
    return (hit.Position - toPos).Magnitude < 4
end

local function computeTarget()
    currentSilentPart = nil
    currentTargetPlayer = nil
    if isKO(LP) then return end
    local myRoot = rootOf(LP)
    if not myRoot or not Camera then return end
    local mousePos = UIS:GetMouseLocation()
    local best, bestScreen = nil, CONFIG.SilentFov
    for _, plr in ipairs(Players:GetPlayers()) do
        if plr ~= LP and isEnemy(plr) and not isKO(plr) then
            local part = aliveCharPart(plr, CONFIG.SilentPart) or aliveCharPart(plr, "HumanoidRootPart")
            if part then
                local dist3d = (part.Position - myRoot.Position).Magnitude
                if dist3d <= CONFIG.TargetRange then
                    local okV, sp = pcall(function() return Camera:WorldToViewportPoint(part.Position) end)
                    if okV and sp and sp.Z > 0 then
                        local screenDist = (Vector2.new(sp.X, sp.Y) - mousePos).Magnitude
                        if screenDist < bestScreen then
                            if CONFIG.SilentWallCheck and not hasLOS(Camera.CFrame.Position, part.Position, plr.Character) then
                                -- wallblocked: skip
                            else
                                bestScreen = screenDist
                                best = {player = plr, part = part}
                            end
                        end
                    end
                end
            end
        end
    end
    if best then
        currentTargetPlayer = best.player
        currentSilentPart = best.part
    end
end

local function aimPoint(part)
    return part.CFrame + (part.AssemblyLinearVelocity * CONFIG.SilentPrediction)
end

-- ============ SILENT AIM HOOK ============
local silentHookOn = false
if hookmetamethod then
    local oldIndex
    oldIndex = hookmetamethod(game, "__index", function(t, k)
        if Runtime.alive and CONFIG.SilentAim and currentSilentPart
            and (k == "Hit" or k == "Target") and t == Mouse then
            local sp = currentSilentPart
            if sp.Parent then
                if CONFIG.SilentHitChance < 100 and math.random(1, 100) > CONFIG.SilentHitChance then
                    return oldIndex(t, k)
                end
                stats.silentRedirects = stats.silentRedirects + 1
                if k == "Hit" then
                    return aimPoint(sp)
                else
                    return sp
                end
            end
        end
        return oldIndex(t, k)
    end)
    silentHookOn = true
else
    warn("[DaHood] hookmetamethod unavailable - silent aim disabled (aimlock/ESP still work)")
end

-- ============ AIMLOCK (camera) ============
local function aimlockStep()
    computeTarget()
    if not CONFIG.Aimlock then return end
    local bindOk, bindKey = pcall(function() return Enum.KeyCode[CONFIG.AimlockBind] end)
    if not bindOk or not UIS:IsKeyDown(bindKey) then return end
    local part = currentSilentPart
    if not part or not Camera then return end
    local targetPos = aimPoint(part).Position
    local goal = CFrame.lookAt(Camera.CFrame.Position, targetPos)
    local smooth = math.clamp(CONFIG.AimlockSmoothing, 0.01, 1)
    Camera.CFrame = Camera.CFrame:Lerp(goal, smooth)
end
trackConn(RunService.RenderStepped:Connect(aimlockStep))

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
local fovCircle = nil
if Drawing and Drawing.new then
    local ok, circ = pcall(function() return Drawing.new("Circle") end)
    if ok and circ then fovCircle = circ end
end

local function updateESP()
    if fovCircle then
        local show = CONFIG.EspEnabled and (CONFIG.SilentAim or CONFIG.Aimlock)
        if show then
            local mp = UIS:GetMouseLocation()
            fovCircle.Visible = true
            fovCircle.Position = mp
            fovCircle.Radius = CONFIG.SilentFov
            fovCircle.Filled = false
            fovCircle.Thickness = 1
            fovCircle.Transparency = 0.6
            fovCircle.Color = Color3.fromRGB(255, 80, 80)
        else
            fovCircle.Visible = false
        end
    end
    local myRoot = rootOf(LP)
    if not myRoot or not Camera then return end
    local vp = Camera.ViewportSize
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
                    local okT, vt = pcall(function() return Camera:WorldToViewportPoint(topPos) end)
                    local okB, vb = pcall(function() return Camera:WorldToViewportPoint(botPos) end)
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
end
trackConn(RunService.RenderStepped:Connect(updateESP))

-- ============ MOVEMENT ============
local origWalkSpeed = nil
local flyVel = nil
local flyActive = false
local macroWasActive = false
local keysDown = {}

trackConn(UIS.InputBegan:Connect(function(input, gp)
    if input.UserInputType == Enum.UserInputType.Keyboard then
        keysDown[input.KeyCode] = true
        local flyOk, flyKey = pcall(function() return Enum.KeyCode[CONFIG.FlyBind] end)
        local tpOk, tpKey = pcall(function() return Enum.KeyCode[CONFIG.ClickTpBind] end)
        if flyOk and input.KeyCode == flyKey then
            CONFIG.FlyEnabled = not CONFIG.FlyEnabled
            print("[DaHood] fly " .. (CONFIG.FlyEnabled and "ON" or "OFF"))
        end
        if tpOk and input.KeyCode == tpKey then
            local myRoot = rootOf(LP)
            local hit = Mouse.Hit
            if myRoot and hit and typeof(hit.Position) == "Vector3" then
                local dest = hit.Position + Vector3.new(0, 3, 0)
                pcall(function() myRoot.CFrame = CFrame.new(dest, dest + myRoot.CFrame.LookVector) end)
                pcall(function() myRoot.AssemblyLinearVelocity = Vector3.zero end)
            end
        end
    end
end))
trackConn(UIS.InputEnded:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.Keyboard then
        keysDown[input.KeyCode] = false
    end
end))

trackConn(UIS.JumpRequest:Connect(function()
    if CONFIG.InfiniteJump then
        local hum = humOf(LP)
        if hum and hum.Health > 0 then
            pcall(function() hum:ChangeState(Enum.HumanoidStateType.Jumping) end)
        end
    end
end))

local function keyDown(name)
    local ok, kc = pcall(function() return Enum.KeyCode[name] end)
    return ok and keysDown[kc] == true
end

trackConn(RunService.Heartbeat:Connect(function()
    if not Runtime.alive then return end
    local hum = humOf(LP)
    local root = rootOf(LP)
    if not hum or not root or hum.Health <= 0 then return end
    if origWalkSpeed == nil then origWalkSpeed = hum.WalkSpeed end

    -- speed + macro: macro (hold bind) overrides base speed while held,
    -- restores once on release (never forces a value otherwise -- that
    -- would fight the game's own sprint mechanics)
    if CONFIG.SpeedEnabled then
        if hum.WalkSpeed ~= CONFIG.SpeedValue then
            pcall(function() hum.WalkSpeed = CONFIG.SpeedValue end)
        end
    end
    if CONFIG.MacroSpeedEnabled and keyDown(CONFIG.MacroBind) then
        macroWasActive = true
        if hum.WalkSpeed ~= CONFIG.MacroSpeedValue then
            pcall(function() hum.WalkSpeed = CONFIG.MacroSpeedValue end)
        end
    elseif macroWasActive then
        macroWasActive = false
        local restoreSpeed = CONFIG.SpeedEnabled and CONFIG.SpeedValue or origWalkSpeed
        if restoreSpeed ~= nil then
            pcall(function() hum.WalkSpeed = restoreSpeed end)
        end
    end

    -- fly
    if CONFIG.FlyEnabled and not flyActive then
        flyVel = Instance.new("BodyVelocity")
        flyVel.MaxForce = Vector3.new(1e5, 1e5, 1e5)
        flyVel.P = 1250
        flyVel.Velocity = Vector3.zero
        flyVel.Parent = root
        flyActive = true
        pcall(function() hum.PlatformStand = true end)
    elseif flyActive then
        local move = Vector3.zero
        local cf = root.CFrame
        if keysDown[Enum.KeyCode.W] then move = move + cf.LookVector end
        if keysDown[Enum.KeyCode.S] then move = move - cf.LookVector end
        if keysDown[Enum.KeyCode.A] then move = move - cf.RightVector end
        if keysDown[Enum.KeyCode.D] then move = move + cf.RightVector end
        if keysDown[Enum.KeyCode.Space] then move = move + Vector3.new(0, 1, 0) end
        if keysDown[Enum.KeyCode.LeftControl] then move = move - Vector3.new(0, 1, 0) end
        if move.Magnitude > 0.01 then move = move.Unit end
        pcall(function() flyVel.Velocity = move * CONFIG.FlySpeed end)
        if not CONFIG.FlyEnabled then
            pcall(function() flyVel:Destroy() end)
            flyVel = nil
            flyActive = false
            pcall(function() hum.PlatformStand = false end)
        end
    end

    -- noclip
    if CONFIG.Noclip then
        local c = LP.Character
        if c then
            for _, d in ipairs(c:GetDescendants()) do
                if d:IsA("BasePart") and d.CanCollide then
                    pcall(function() d.CanCollide = false end)
                end
            end
        end
    end

    -- anti-stomp: while KO'd, keep jumping state so stomps miss
    if CONFIG.AntiStomp and isKO(LP) then
        pcall(function() hum.Sit = false end)
        pcall(function() hum:ChangeState(Enum.HumanoidStateType.Jumping) end)
    end
end))

-- ============ COMBAT AUTOMATION ============
local lastAuraAt, lastAutoClickAt, lastReloadAt = 0, 0, 0
local stompCooldowns = {}

local function firePromptLocal(prompt)
    if not prompt then return false end
    if fireproximityprompt then
        local ok = pcall(function() fireproximityprompt(prompt) end)
        if ok then return true end
    end
    local ok = pcall(function()
        prompt:InputHoldBegin()
        task.wait((tonumber(prompt.HoldDuration) or 0) + 0.15)
        prompt:InputHoldEnd()
    end)
    return ok
end

local function equippedTool()
    local c = LP.Character
    return c and c:FindFirstChildOfClass("Tool")
end

trackConn(RunService.Heartbeat:Connect(function()
    if not Runtime.alive then return end
    local now = os.clock()
    local tool = equippedTool()

    -- auto-click macro (hold bind, fire equipped tool at CPS)
    if CONFIG.AutoClick and tool and keyDown(CONFIG.AutoClickBind)
        and (now - lastAutoClickAt) >= (1 / math.max(CONFIG.AutoClickCps, 1)) then
        lastAutoClickAt = now
        if mouse1click then
            pcall(mouse1click)
        else
            pcall(function() tool:Activate() end)
        end
    end

    -- kill aura / auto-fire: equipped tool at nearest enemy in radius
    if CONFIG.KillAura and tool and (now - lastAuraAt) >= 0.15 and currentTargetPlayer then
        local tp = currentTargetPlayer
        local tr = rootOf(tp)
        local mr = rootOf(LP)
        if tr and mr and (tr.Position - mr.Position).Magnitude <= CONFIG.KillAuraRadius then
            lastAuraAt = now
            stats.auraShots = stats.auraShots + 1
            pcall(function() tool:Activate() end)
        end
    end

    -- auto reload when the equipped tool reports empty ammo
    if CONFIG.AutoReload and tool and (now - lastReloadAt) >= 1 then
        local ammo = tool:FindFirstChild("Ammo", true)
        if ammo and typeof(ammo.Value) == "number" and ammo.Value <= 0 then
            local prompt = nil
            for _, d in ipairs(tool:GetDescendants()) do
                if d:IsA("ProximityPrompt") then
                    local hay = (d.Name .. " " .. (d.ActionText or "") .. " " .. (d.ObjectText or "")):lower()
                    if hay:find("reload", 1, true) then prompt = d break end
                end
            end
            if prompt then
                lastReloadAt = now
                firePromptLocal(prompt)
            end
        end
    end

    -- infinite stamina: feature-detect a stamina value on the character
    if CONFIG.InfiniteStamina then
        local c = LP.Character
        local st = c and (c:FindFirstChild("Stamina", true) or (c:FindFirstChild("BodyEffects") and c.BodyEffects:FindFirstChild("Stamina")))
        if st and typeof(st.Value) == "number" then
            local mx = st.Parent and st.Parent:FindFirstChild("MaxStamina")
            pcall(function() st.Value = mx and mx.Value or 100 end)
        end
    end
end))

-- auto-stomp KO'd players nearby (separate slower cadence)
trackConn(RunService.Heartbeat:Connect(function()
    if not Runtime.alive or not CONFIG.AutoStomp then return end
    local mr = rootOf(LP)
    if not mr then return end
    local now = os.clock()
    for _, plr in ipairs(Players:GetPlayers()) do
        if plr ~= LP and isKO(plr) then
            local r = rootOf(plr)
            if r and (r.Position - mr.Position).Magnitude < 12 and (now - (stompCooldowns[plr] or 0)) > 1 then
                local prompt = nil
                for _, d in ipairs(plr.Character:GetDescendants()) do
                    if d:IsA("ProximityPrompt") and d.Enabled then
                        local hay = (d.Name .. " " .. (d.ActionText or "") .. " " .. (d.ObjectText or "")):lower()
                        if hay:find("stomp", 1, true) then prompt = d break end
                    end
                end
                if prompt then
                    stompCooldowns[plr] = now
                    stats.stomps = stats.stomps + 1
                    firePromptLocal(prompt)
                end
            end
        end
    end
end))

-- cash aura: glide to nearby cash/money drops
trackConn(RunService.Heartbeat:Connect(function()
    if not Runtime.alive or not CONFIG.CashAura then return end
    local mr = rootOf(LP)
    if not mr then return end
    local params = OverlapParams.new()
    params.FilterType = Enum.RaycastFilterType.Exclude
    params.FilterDescendantsInstances = {LP.Character}
    params.MaxParts = 256
    local ok, parts = pcall(function()
        return workspace:GetPartBoundsInBox(mr.CFrame, Vector3.new(240, 80, 240), params)
    end)
    if not ok or not parts then return end
    local best, bestD = nil, 120
    for _, p in ipairs(parts) do
        local nm = p.Name:lower()
        if nm:find("cash", 1, true) or nm:find("money", 1, true) then
            local d = (p.Position - mr.Position).Magnitude
            if d < bestD then bestD, best = d, p end
        end
    end
    if best then
        local dest = best.Position + Vector3.new(0, 3, 0)
        pcall(function()
            mr.CFrame = CFrame.new(dest, dest + mr.CFrame.LookVector)
        end)
    end
end))

-- ============ SHUTDOWN / API ============
local guiWindow = nil
local toggleGuiWindow
local guiVisible = true

local function shutdown()
    if not Runtime.alive then return end
    Runtime.alive = false
    CONFIG.SilentAim = false
    if flyVel then pcall(function() flyVel:Destroy() end) flyVel = nil end
    flyActive = false
    local hum = humOf(LP)
    if hum then
        if origWalkSpeed ~= nil then pcall(function() hum.WalkSpeed = origWalkSpeed end) end
        pcall(function() hum.PlatformStand = false end)
    end
    if guiWindow then pcall(function() guiWindow:Destroy() end) guiWindow = nil end
    for plr in pairs(espSets) do removeEsp(plr) end
    if fovCircle then pcall(function() fovCircle:Remove() end) end
    for _, c in ipairs(Runtime.connections) do pcall(function() c:Disconnect() end) end
    Runtime.connections = {}
    if G.DaHood and G.DaHood.shutdown == shutdown then G.DaHood = nil end
    if G.__DaHoodShutdown == shutdown then G.__DaHoodShutdown = nil end
end

local API = {
    config = CONFIG,
    shutdown = shutdown,
    stats = function()
        return string.format("silent=%s redirects=%d | aura shots=%d | stomps=%d | target=%s hook=%s",
            tostring(CONFIG.SilentAim), stats.silentRedirects, stats.auraShots, stats.stomps,
            tostring(currentTargetPlayer and currentTargetPlayer.Name), tostring(silentHookOn))
    end,
    setSilent = function(on) CONFIG.SilentAim = on and true or false saveConfig() return CONFIG.SilentAim end,
    toggleGui = function() return toggleGuiWindow and toggleGuiWindow() end,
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
        Title = "Silent Aim", Desc = "Always on while enabled - no key needed: just shoot with an enemy inside the red FOV circle (Mouse.Hit hook)",
        Value = CONFIG.SilentAim,
        Callback = function(s) CONFIG.SilentAim = s saveConfig() end,
    })
    combat:Dropdown({
        Title = "Target Part", Values = {"Head", "UpperTorso", "HumanoidRootPart", "LowerTorso"},
        Value = CONFIG.SilentPart,
        Callback = function(v) CONFIG.SilentPart = v saveConfig() end,
    })
    combat:Slider({
        Title = "Silent FOV (px)", Value = {Min = 20, Max = 600, Default = CONFIG.SilentFov}, Step = 5,
        Callback = function(v) CONFIG.SilentFov = v saveConfig() end,
    })
    combat:Slider({
        Title = "Prediction", Value = {Min = 0, Max = 0.4, Default = CONFIG.SilentPrediction}, Step = 0.005,
        Callback = function(v) CONFIG.SilentPrediction = v saveConfig() end,
    })
    combat:Slider({
        Title = "Hit Chance %", Value = {Min = 1, Max = 100, Default = CONFIG.SilentHitChance}, Step = 1,
        Callback = function(v) CONFIG.SilentHitChance = v saveConfig() end,
    })
    combat:Toggle({
        Title = "Wall Check", Desc = "Silent aim only with line of sight",
        Value = CONFIG.SilentWallCheck,
        Callback = function(s) CONFIG.SilentWallCheck = s saveConfig() end,
    })
    combat:Toggle({
        Title = "Team/Crew Check", Desc = "Never target same crew/team",
        Value = CONFIG.TeamCheck,
        Callback = function(s) CONFIG.TeamCheck = s saveConfig() end,
    })
    combat:Toggle({
        Title = "Aimlock (camera)", Desc = "Hold bind to snap camera to target",
        Value = CONFIG.Aimlock,
        Callback = function(s) CONFIG.Aimlock = s saveConfig() end,
    })
    combat:Dropdown({
        Title = "Aimlock Bind", Values = {"RightAlt", "LeftAlt", "E", "Q", "F"},
        Value = CONFIG.AimlockBind,
        Callback = function(v) CONFIG.AimlockBind = v saveConfig() end,
    })
    combat:Slider({
        Title = "Aimlock Smoothness", Value = {Min = 0.05, Max = 1, Default = CONFIG.AimlockSmoothing}, Step = 0.05,
        Callback = function(v) CONFIG.AimlockSmoothing = v saveConfig() end,
    })
    combat:Toggle({
        Title = "Kill Aura (auto-fire in radius)", Value = CONFIG.KillAura,
        Callback = function(s) CONFIG.KillAura = s saveConfig() end,
    })
    combat:Slider({
        Title = "Kill Aura Radius", Value = {Min = 5, Max = 120, Default = CONFIG.KillAuraRadius}, Step = 5,
        Callback = function(v) CONFIG.KillAuraRadius = v saveConfig() end,
    })

    local move = window:Tab({Title = "Movement", Icon = "wind"})
    move:Toggle({
        Title = "Speed", Desc = "Over ~150 risks kicks in Da Hood",
        Value = CONFIG.SpeedEnabled,
        Callback = function(s)
            CONFIG.SpeedEnabled = s
            saveConfig()
            local hum = humOf(LP)
            if hum then
                if s then pcall(function() hum.WalkSpeed = CONFIG.SpeedValue end)
                elseif origWalkSpeed ~= nil then pcall(function() hum.WalkSpeed = origWalkSpeed end) end
            end
        end,
    })
    move:Slider({
        Title = "Walk Speed", Value = {Min = 16, Max = 300, Default = CONFIG.SpeedValue}, Step = 2,
        Callback = function(v)
            CONFIG.SpeedValue = v
            saveConfig()
            local hum = humOf(LP)
            if hum and CONFIG.SpeedEnabled then pcall(function() hum.WalkSpeed = v end) end
        end,
    })
    move:Toggle({
        Title = "Speed Macro (hold bind = burst)", Desc = "Hold the bind for macro speed (like pros' MacroSpeed), release restores",
        Value = CONFIG.MacroSpeedEnabled,
        Callback = function(s) CONFIG.MacroSpeedEnabled = s saveConfig() end,
    })
    move:Dropdown({
        Title = "Macro Bind", Values = {"V", "Q", "E", "X", "Z", "C", "LeftAlt"},
        Value = CONFIG.MacroBind,
        Callback = function(v) CONFIG.MacroBind = v saveConfig() end,
    })
    move:Slider({
        Title = "Macro Speed", Value = {Min = 20, Max = 200, Default = CONFIG.MacroSpeedValue}, Step = 1,
        Callback = function(v) CONFIG.MacroSpeedValue = v saveConfig() end,
    })
    move:Toggle({
        Title = "Fly (press bind to toggle in-game)", Value = CONFIG.FlyEnabled,
        Callback = function(s) CONFIG.FlyEnabled = s saveConfig() end,
    })
    move:Dropdown({
        Title = "Fly Bind", Values = {"X", "Z", "C", "F", "E", "Q"},
        Value = CONFIG.FlyBind,
        Callback = function(v) CONFIG.FlyBind = v saveConfig() end,
    })
    move:Slider({
        Title = "Fly Speed", Value = {Min = 10, Max = 250, Default = CONFIG.FlySpeed}, Step = 5,
        Callback = function(v) CONFIG.FlySpeed = v saveConfig() end,
    })
    move:Toggle({
        Title = "Infinite Jump", Value = CONFIG.InfiniteJump,
        Callback = function(s) CONFIG.InfiniteJump = s saveConfig() end,
    })
    move:Toggle({
        Title = "Noclip", Value = CONFIG.Noclip,
        Callback = function(s)
            CONFIG.Noclip = s
            saveConfig()
            if not s then
                local c = LP.Character
                if c then
                    for _, d in ipairs(c:GetDescendants()) do
                        if d:IsA("BasePart") then pcall(function() d.CanCollide = true end) end
                    end
                end
            end
        end,
    })
    move:Dropdown({
        Title = "Click TP Bind (teleport to mouse point)", Values = {"F", "C", "X", "Z", "E", "Q"},
        Value = CONFIG.ClickTpBind,
        Callback = function(v) CONFIG.ClickTpBind = v saveConfig() end,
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

    local misc = window:Tab({Title = "Misc", Icon = "settings"})
    misc:Toggle({Title = "Auto-Click Macro (hold bind = rapid fire)", Value = CONFIG.AutoClick,
        Callback = function(s) CONFIG.AutoClick = s saveConfig() end})
    misc:Dropdown({Title = "AutoClick Bind", Values = {"LeftAlt", "RightAlt", "E", "Q", "F"},
        Value = CONFIG.AutoClickBind,
        Callback = function(v) CONFIG.AutoClickBind = v saveConfig() end})
    misc:Slider({Title = "AutoClick CPS", Value = {Min = 1, Max = 30, Default = CONFIG.AutoClickCps}, Step = 1,
        Callback = function(v) CONFIG.AutoClickCps = v saveConfig() end})
    misc:Toggle({Title = "Auto Stomp (KO'd nearby)", Value = CONFIG.AutoStomp,
        Callback = function(s) CONFIG.AutoStomp = s saveConfig() end})
    misc:Toggle({Title = "Anti-Stomp (jump while KO'd)", Value = CONFIG.AntiStomp,
        Callback = function(s) CONFIG.AntiStomp = s saveConfig() end})
    misc:Toggle({Title = "Auto Reload (empty mag)", Value = CONFIG.AutoReload,
        Callback = function(s) CONFIG.AutoReload = s saveConfig() end})
    misc:Toggle({Title = "Infinite Stamina (if value found)", Value = CONFIG.InfiniteStamina,
        Callback = function(s) CONFIG.InfiniteStamina = s saveConfig() end})
    misc:Toggle({Title = "Cash Aura (glide to nearby cash)", Value = CONFIG.CashAura,
        Callback = function(s) CONFIG.CashAura = s saveConfig() end})
end

task.spawn(function()
    local ok, err = pcall(buildGui)
    if not ok then warn("[DaHood] GUI build failed: " .. tostring(err)) end
end)

-- RightShift show/hide (own handler; WindUI ToggleKey unreliable).
-- Uses Window:Toggle() with Close/Open fallbacks (SetVisibility does not
-- exist on WindUI windows -- that was the stuck-hidden bug), and rebuilds
-- the GUI if the window was closed/destroyed.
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

trackConn(LP.CharacterAdded:Connect(function()
    origWalkSpeed = nil
    flyActive = false
    if flyVel then pcall(function() flyVel:Destroy() end) flyVel = nil end
end))

print("[DaHood] loaded - silent=" .. tostring(silentHookOn) .. " | getgenv().DaHood.stats()")

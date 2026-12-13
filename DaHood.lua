-- Da Hood: silent aim + ESP + fake macro movement + animation packs.
-- Slim build (4 features only), WindUI GUI. Toggle GUI: RightShift.
-- Console: getgenv().DaHood.stats() / .applyPack(name) / .playEmote(id) / .shutdown()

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
local Mouse = LP:GetMouse()

local CONFIG = {
    -- Silent aim (always on while enabled - no keybind needed, just shoot
    -- with an enemy inside the red FOV circle around your cursor)
    SilentAim = false,         -- mild default: user tunes it in themselves
    SilentPart = "Head",       -- Head | UpperTorso | HumanoidRootPart | LowerTorso
    SilentFov = 320,            -- px from cursor (subtract from 768-wide screens: 160 is tiny)
    SilentPrediction = 0.10,   -- velocity * prediction
    SilentHitChance = 60,      -- %
    SilentWallCheck = false,   -- require line of sight
    TargetRange = 1500,        -- studs
    TeamCheck = true,          -- skip same crew/team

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

    -- Aimlock (camera-lock): hold the bind and the camera Lerps onto the
    -- nearest enemy in view. Visible movement, unlike silent aim - use it when
    -- you want the shot to look aimed.
    AimlockEnabled = false,
    AimlockBind = "E",
    AimlockPart = "HumanoidRootPart",
    AimlockSmoothness = 0.60,   -- 0.01 slow ... 1 instant
    AimlockPrediction = 0.085,  -- velocity * prediction
    AimlockWallCheck = true,
    AimlockRange = 400,         -- studs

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
local function spawnTask(fn) return task.spawn(fn) end
local stats = {silentRedirects = 0}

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

-- ============ TARGET SELECTION ============
local currentSilentPart = nil
local currentTargetPlayer = nil

local function hasLOS(fromPos, toPos, targetChar)
    local params = RaycastParams.new()
    params.FilterType = Enum.RaycastFilterType.Exclude
    params.FilterDescendantsInstances = {LP.Character, targetChar}
    local ok, hit = pcall(function() return workspace:Raycast(fromPos, toPos - fromPos, params) end)
    if not ok or not hit then return true end
    return (hit.Position - toPos).Magnitude < 4
end

-- Equipped gun's own Range value: shots past it are discarded by the server,
-- so locking onto someone beyond it is a wasted redirect.
local function heldGunRange()
    local ch = LP.Character
    if not ch then return nil end
    for _, t in ipairs(ch:GetChildren()) do
        if t:IsA("Tool") then
            local rv = t:FindFirstChild("Range")
            if rv and rv:IsA("ValueBase") and typeof(rv.Value) == "number" then return rv.Value end
        end
    end
    return nil
end

local function computeTarget()
    currentSilentPart = nil
    currentTargetPlayer = nil
    if isKO(LP) then return end
    local myRoot = rootOf(LP)
    local camera = workspace.CurrentCamera
    if not myRoot or not camera then return end
    local mousePos = UIS:GetMouseLocation()
    local maxRange = CONFIG.TargetRange
    local gunRange = heldGunRange()
    -- Preferred pass: inside the equipped gun's Range (server discards past it).
    -- Fallback pass: inside TargetRange, so a lock is still offered when the
    -- only enemy in the circle is further than the gun reaches.
    local passes = gunRange and {gunRange, maxRange} or {maxRange}
    if gunRange and gunRange >= maxRange then passes = {maxRange} end
    local best, bestScreen = nil, CONFIG.SilentFov
    for _, maxRange in ipairs(passes) do
        for _, plr in ipairs(Players:GetPlayers()) do
            if plr ~= LP and isEnemy(plr) and not isKO(plr) then
                local part = aliveCharPart(plr, CONFIG.SilentPart) or aliveCharPart(plr, "HumanoidRootPart")
                if part then
                    local dist3d = (part.Position - myRoot.Position).Magnitude
                    if dist3d <= maxRange then
                        local okV, sp = pcall(function() return camera:WorldToViewportPoint(part.Position) end)
                        if okV and sp and sp.Z > 0 then
                            local screenDist = (Vector2.new(sp.X, sp.Y) - mousePos).Magnitude
                            if screenDist < bestScreen then
                                if not (CONFIG.SilentWallCheck and not hasLOS(camera.CFrame.Position, part.Position, plr.Character)) then
                                    bestScreen = screenDist
                                    best = {player = plr, part = part, inRange = dist3d <= maxRange}
                                end
                            end
                        end
                    end
                end
            end
        end
        if best then break end
    end
    if best then
        currentTargetPlayer = best.player
        currentSilentPart = best.part
    end
end

local function aimPoint(part)
    return part.CFrame + (part.AssemblyLinearVelocity * CONFIG.SilentPrediction)
end

-- ============ AIMLOCK (camera lock) ============
-- Rotates the real camera onto the target so Mouse.Hit lands on it naturally.
-- Visible by design: the shot looks aimed instead of silent.
local aimlockHeld = false
local aimlockTarget = nil

local function aimlockKey()
    local ok, kc = pcall(function() return Enum.KeyCode[CONFIG.AimlockBind] end)
    return ok and kc or Enum.KeyCode.E
end

-- Nearest enemy in view, by screen distance to the cursor, using AimlockPart.
local function computeAimlockTarget()
    local myRoot = rootOf(LP)
    local camera = workspace.CurrentCamera
    if not myRoot or not camera then return nil end
    local mousePos = UIS:GetMouseLocation()
    local best, bestScreen = nil, math.huge
    for _, plr in ipairs(Players:GetPlayers()) do
        if plr ~= LP and isEnemy(plr) and not isKO(plr) then
            local part = aliveCharPart(plr, CONFIG.AimlockPart) or aliveCharPart(plr, "HumanoidRootPart")
            if part then
                local dist3d = (part.Position - myRoot.Position).Magnitude
                if dist3d <= CONFIG.AimlockRange then
                    local okV, sp = pcall(function() return camera:WorldToViewportPoint(part.Position) end)
                    if okV and sp and sp.Z > 0 then
                        local screenDist = (Vector2.new(sp.X, sp.Y) - mousePos).Magnitude
                        if screenDist < bestScreen then
                            if not CONFIG.AimlockWallCheck
                                or #camera:GetPartsObscuringTarget(
                                    {camera.CFrame.Position, part.Position},
                                    {LP.Character, plr.Character}) == 0 then
                                bestScreen = screenDist
                                best = {player = plr, part = part}
                            end
                        end
                    end
                end
            end
        end
    end
    return best
end

trackConn(UIS.InputBegan:Connect(function(input, gp)
    if gp then return end
    if input.KeyCode == aimlockKey() then
        aimlockHeld = true
    end
end))
trackConn(UIS.InputEnded:Connect(function(input)
    if input.KeyCode == aimlockKey() then
        aimlockHeld = false
        aimlockTarget = nil
    end
end))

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
    warn("[DaHood] hookmetamethod unavailable - silent aim disabled")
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

trackConn(RunService.RenderStepped:Connect(function()
    computeTarget()
    -- Aimlock: reacquire on press, then keep the camera Lerping onto the part
    if CONFIG.AimlockEnabled and aimlockHeld then
        if not aimlockTarget or not aimlockTarget.part.Parent then
            aimlockTarget = computeAimlockTarget()
        else
            local tgtChar = aimlockTarget.player and aimlockTarget.player.Character
            local hum = tgtChar and tgtChar:FindFirstChildOfClass("Humanoid")
            local degraded = (not tgtChar) or (not hum) or hum.Health <= 0 or isKO(aimlockTarget.player)
                or (hum:GetState() == Enum.HumanoidStateType.Dead)
                or (hum:GetState() == Enum.HumanoidStateType.Physics)
            if degraded then aimlockTarget = nil end
        end
        local camera = workspace.CurrentCamera
        local t = aimlockTarget
        if camera and t and t.part.Parent then
            local aimAt = t.part.Position + (t.part.AssemblyLinearVelocity * CONFIG.AimlockPrediction)
            local want = CFrame.lookAt(camera.CFrame.Position, aimAt)
            workspace.CurrentCamera.CFrame = camera.CFrame:Lerp(want, CONFIG.AimlockSmoothness)
        end
    end
    if fovCircle then
        if CONFIG.EspEnabled and CONFIG.SilentAim then
            fovCircle.Visible = true
            fovCircle.Position = UIS:GetMouseLocation()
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
    CONFIG.SilentAim = false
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
        local tgt = "nil"
        if currentTargetPlayer and currentTargetPlayer.Parent then
            local myRoot = rootOf(LP)
            local part = currentSilentPart
            if myRoot and part and part.Parent then
                tgt = string.format("%s@%.0fst", currentTargetPlayer.Name,
                    (part.Position - myRoot.Position).Magnitude)
            else
                tgt = currentTargetPlayer.Name
            end
        end
        return string.format("silent=%s redirects=%d | target=%s | fov=%d wall=%s | hook=%s pack=%s | aimlock=%s held=%s",
            tostring(CONFIG.SilentAim), stats.silentRedirects, tgt, CONFIG.SilentFov,
            tostring(CONFIG.SilentWallCheck), tostring(silentHookOn), tostring(CONFIG.CurrentPack),
            tostring(CONFIG.AimlockEnabled), tostring(aimlockHeld))
    end,
    setSilent = function(on) CONFIG.SilentAim = on and true or false saveConfig() return CONFIG.SilentAim end,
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
        Title = "Silent Aim", Desc = "Always on while enabled - no key needed: just shoot with an enemy inside the red FOV circle",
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
    combat:Section({Title = "Aimlock (camera lock)"})
    combat:Toggle({
        Title = "Aimlock", Desc = "Hold the bind: the camera Lerps onto the nearest enemy in view (visible movement, unlike silent aim)",
        Value = CONFIG.AimlockEnabled,
        Callback = function(s) CONFIG.AimlockEnabled = s saveConfig() end,
    })
    combat:Dropdown({
        Title = "Aimlock Bind", Values = {"E", "Q", "F", "R", "V", "C", "LeftAlt", "LeftShift"},
        Value = CONFIG.AimlockBind,
        Callback = function(v) CONFIG.AimlockBind = v saveConfig() end,
    })
    combat:Dropdown({
        Title = "Aimlock Part", Values = {"HumanoidRootPart", "Head", "UpperTorso", "LowerTorso"},
        Value = CONFIG.AimlockPart,
        Callback = function(v) CONFIG.AimlockPart = v saveConfig() end,
    })
    combat:Slider({
        Title = "Aimlock Smoothness", Value = {Min = 0.01, Max = 1, Default = CONFIG.AimlockSmoothness}, Step = 0.01,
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

print("[DaHood] loaded (slim) - silent hook=" .. tostring(silentHookOn) .. " | getgenv().DaHood.stats()")

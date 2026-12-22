--[[
    Face Kiss v2 - client-side pose toy
    ------------------------------------
    Z          toggle (rebindable in the panel)
    RightShift show / hide the WindUI panel
    API        getgenv().FaceKiss  (start, stop, toggle, status, config, save, cleanup)

    Re-executing the file tears the previous instance down first.
    Settings persist to FaceKiss/Config.json when the executor has file IO.
]]

-- ============ CONFIG ============ --
local CONFIG_VERSION = 2
local CONFIG_PATH    = "FaceKiss/Config.json"

local CONFIG = {
    -- Pose
    FaceOffset   = -0.7,      -- studs in front of the head at rest (negative = forward)
    HeightOffset = 1.0,       -- studs above the head centre
    ThrustDist   = 2.0,       -- extra pull-back at the peak of the thrust wave
    ThrustFreq   = 25.0,      -- radians/sec (25 ~= 4 thrusts per second)
    LerpSpeed    = 40.0,      -- follow stiffness (higher = snappier)
    -- Motion
    Motion       = "cframe",  -- "cframe" | "velocity"
    -- Behaviour
    Noclip       = true,
    Pick         = "nearest", -- "nearest" | <player name>
    MaxRange     = 0,         -- studs, 0 = unlimited
    SkipFriends  = true,
    SkipTeam     = false,
    Retarget     = false,     -- nearest mode: switch to a closer player when one appears
    -- Controls / UI
    ToggleKey    = "Z",
    ShowHud      = true,
}
local DEFAULTS = {}
for k, v in pairs(CONFIG) do DEFAULTS[k] = v end

-- ============ SERVICES ============ --
local Players          = game:GetService("Players")
local RunService       = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local HttpService      = game:GetService("HttpService")
local LocalPlayer      = Players.LocalPlayer
local G                = (getgenv and getgenv()) or _G

-- Tear down the previous instance before taking over its globals.
if type(G._fk_cleanup) == "function" then pcall(G._fk_cleanup) end

-- ============ STATE ============ --
local STATE = {
    alive = true,
    active = false,
    target = nil,
    targetHead = nil,
    thrustClock = 0,
    loopConn = nil,
    noclipConn = nil,
    savedCanCollide = {},
    disabledScripts = {},
    nextScanAt = 0,
}
local conns = {}
local function track(c)
    conns[#conns + 1] = c
    return c
end

local guiWindow = nil
local guiVisible = true
local lastGuiToggleAt = -10
local WindUIRef = nil
local targetDrop = nil
local statusLabel = nil
local hudGui = nil
local hudLabel = nil

-- ============ CONFIG IO ============ --
local HAS_FILE_IO = type(readfile) == "function" and type(writefile) == "function"
if not HAS_FILE_IO then
    print("[FaceKiss] readfile/writefile not available - settings will not persist")
end

local function snapshotConfig()
    local out = {}
    for k in pairs(DEFAULTS) do out[k] = CONFIG[k] end
    return out
end

local function saveConfig()
    if type(writefile) ~= "function" then return false end
    return pcall(function()
        if type(isfolder) == "function" and type(makefolder) == "function" then
            if not isfolder("FaceKiss") then makefolder("FaceKiss") end
        end
        writefile(CONFIG_PATH, HttpService:JSONEncode({
            version = CONFIG_VERSION,
            cfg = snapshotConfig(),
        }))
    end)
end

local function loadConfig()
    if not HAS_FILE_IO or type(isfile) ~= "function" then return false end
    local ok, data = pcall(function()
        if not isfile(CONFIG_PATH) then return nil end
        return HttpService:JSONDecode(readfile(CONFIG_PATH))
    end)
    if not ok or type(data) ~= "table" then return false end
    if data.version ~= CONFIG_VERSION or type(data.cfg) ~= "table" then return false end
    for k, default in pairs(DEFAULTS) do
        local v = data.cfg[k]
        if type(v) == type(default) then CONFIG[k] = v end
    end
    if CONFIG.Motion ~= "cframe" and CONFIG.Motion ~= "velocity" then CONFIG.Motion = "cframe" end
    local okKey = pcall(function() return Enum.KeyCode[CONFIG.ToggleKey] end)
    if not okKey then CONFIG.ToggleKey = "Z" end
    CONFIG.ThrustFreq = math.clamp(CONFIG.ThrustFreq, 0, 60)
    CONFIG.LerpSpeed = math.clamp(CONFIG.LerpSpeed, 5, 120)
    CONFIG.MaxRange = math.clamp(CONFIG.MaxRange, 0, 500)
    return true
end

-- ============ UTILS ============ --
local function getHRP()
    local ch = LocalPlayer.Character
    return ch and ch:FindFirstChild("HumanoidRootPart")
end

local function smoothAlpha(speed, dt)
    return 1 - math.exp(-speed * dt)
end

local function toggleKeyCode()
    local ok, kc = pcall(function() return Enum.KeyCode[CONFIG.ToggleKey] end)
    if ok and kc then return kc end
    return Enum.KeyCode.Z
end

local function notify(title, content)
    local line = "[FaceKiss] " .. tostring(title)
    if content and content ~= "" then line = line .. " - " .. tostring(content) end
    print(line)
    if WindUIRef and type(WindUIRef.Notify) == "function" then
        pcall(function()
            WindUIRef:Notify({
                Title = tostring(title),
                Content = tostring(content or ""),
                Icon = "heart",
                Duration = 3,
            })
        end)
    end
end

-- ============ NOCLIP ============ --
-- Save-on-touch: any part the game adds mid-session (streamed accessories,
-- tools) gets its original CanCollide recorded before it is zeroed, so stop
-- restores exactly what the game had instead of leaving late parts false.
local function startNoclip()
    if STATE.noclipConn then
        STATE.noclipConn:Disconnect()
        STATE.noclipConn = nil
    end
    table.clear(STATE.savedCanCollide)

    STATE.noclipConn = RunService.Stepped:Connect(function()
        local char = LocalPlayer.Character
        if not char then return end
        local saved = STATE.savedCanCollide
        for _, part in ipairs(char:GetDescendants()) do
            if part:IsA("BasePart") then
                if saved[part] == nil then
                    saved[part] = part.CanCollide
                end
                if part.CanCollide then
                    part.CanCollide = false
                end
            end
        end
    end)
end

local function stopNoclip()
    if STATE.noclipConn then
        STATE.noclipConn:Disconnect()
        STATE.noclipConn = nil
    end
    for part, wasCollidable in pairs(STATE.savedCanCollide) do
        if part and part.Parent then
            pcall(function() part.CanCollide = wasCollidable end)
        end
    end
    table.clear(STATE.savedCanCollide)
end

-- ============ CHARACTER LOCK ============ --
-- Full pass: stop tracks, ragdoll-lock, disable the game's control scripts.
-- Called on activate, respawn, and the 1s watchdog - not every frame.
local function fullLock(char)
    if not char then return end
    local a = char:FindFirstChild("Animate")
    if a and a:IsA("LocalScript") and not a.Disabled then
        a.Disabled = true
    end
    local h = char:FindFirstChildOfClass("Humanoid")
    if h then
        for _, t in ipairs(h:GetPlayingAnimationTracks()) do
            pcall(function() t:Stop(0) end)
        end
        pcall(function()
            h.PlatformStand = true
            h.AutoRotate = false
            h:ChangeState(Enum.HumanoidStateType.Physics)
        end)
    end
    for _, c in ipairs(char:GetChildren()) do
        if c:IsA("LocalScript") and c.Name:lower():find("control") and not c.Disabled then
            c.Disabled = true
            STATE.disabledScripts[c] = true
        end
    end
end

-- Cheap per-frame guard: no allocations, re-asserts only what slipped.
local function keepLocked(char)
    if not char then return end
    local h = char:FindFirstChildOfClass("Humanoid")
    if not h then return end
    if not h.PlatformStand then h.PlatformStand = true end
    if h.AutoRotate then h.AutoRotate = false end
    local ok, state = pcall(function() return h:GetState() end)
    if ok and state ~= Enum.HumanoidStateType.Physics then
        pcall(function() h:ChangeState(Enum.HumanoidStateType.Physics) end)
    end
end

local function unlock(char)
    if not char then return end
    local a = char:FindFirstChild("Animate")
    if a and a:IsA("LocalScript") then
        a.Disabled = false
    end
    local h = char:FindFirstChildOfClass("Humanoid")
    if h then
        pcall(function()
            h.PlatformStand = false
            h.AutoRotate = true
        end)
        if h.Health > 0 then
            pcall(function() h:ChangeState(Enum.HumanoidStateType.GettingUp) end)
        end
    end
    for c in pairs(STATE.disabledScripts) do
        if c and c.Parent then
            pcall(function() c.Disabled = false end)
        end
    end
    table.clear(STATE.disabledScripts)
end

-- ============ TARGETING ============ --
local friendCache = {}
local friendPending = {}

-- IsFriendsWith yields, so it is resolved once per user id on a side thread
-- and never called from the render loop.
local function isFriend(plr)
    local uid = plr.UserId
    local cached = friendCache[uid]
    if cached ~= nil then return cached end
    if not friendPending[uid] then
        friendPending[uid] = true
        task.spawn(function()
            local ok, res = pcall(function() return LocalPlayer:IsFriendsWith(uid) end)
            friendCache[uid] = (ok and res == true)
            friendPending[uid] = nil
        end)
    end
    return false
end

local function isAlive(plr)
    local ch = plr and plr.Character
    if not ch then return false end
    local hum = ch:FindFirstChildOfClass("Humanoid")
    return hum ~= nil and hum.Health > 0
end

local function headOf(plr)
    local ch = plr and plr.Character
    if not ch then return nil end
    return ch:FindFirstChild("Head")
end

local function isSameTeam(plr)
    local myTeam = LocalPlayer.Team
    return myTeam ~= nil and plr.Team == myTeam
end

-- returns ok, distance, head
local function eligible(plr)
    if plr == LocalPlayer or not isAlive(plr) then return false end
    if CONFIG.SkipTeam and isSameTeam(plr) then return false end
    if CONFIG.SkipFriends and isFriend(plr) then return false end
    local head = headOf(plr)
    local hrp = getHRP()
    if not head or not hrp then return false end
    local d = (hrp.Position - head.Position).Magnitude
    if CONFIG.MaxRange > 0 and d > CONFIG.MaxRange then return false end
    return true, d, head
end

local function nearestPlayer()
    local best, bestDist, bestHead = nil, math.huge, nil
    for _, p in ipairs(Players:GetPlayers()) do
        local ok, d, head = eligible(p)
        if ok and d < bestDist then
            best, bestDist, bestHead = p, d, head
        end
    end
    return best, bestDist, bestHead
end

local function resolveTarget()
    if CONFIG.Pick ~= "nearest" then
        local plr = Players:FindFirstChild(CONFIG.Pick)
        if not plr then return nil end
        local ok, d, head = eligible(plr)
        if not ok then return nil end
        return plr, d, head
    end
    return nearestPlayer()
end

-- ============ POSE / LOOP ============ --
local function poseAt(head, z)
    return head.CFrame
        * CFrame.new(0, CONFIG.HeightOffset, z)
        * CFrame.Angles(0, math.rad(180), 0)
end

local function statusText()
    local key = CONFIG.ToggleKey
    if STATE.active and STATE.target then
        local hrp = getHRP()
        local head = STATE.targetHead
        local d = 0
        if hrp and head and head.Parent then
            d = (hrp.Position - head.Position).Magnitude
        end
        return string.format("ON   %s   %.1f studs   [%s] stop   motion=%s", STATE.target.Name, d, key, CONFIG.Motion)
    end
    local pick = CONFIG.Pick == "nearest" and "nearest" or ("locked:" .. tostring(CONFIG.Pick))
    return string.format("OFF   [%s] start   target=%s", key, pick)
end

local startLoop -- forward declaration (deactivate is referenced from inside)

local function deactivate(silent)
    if not STATE.active then return end
    STATE.active = false
    G.facekissactive = false
    STATE.target = nil
    STATE.targetHead = nil
    if STATE.loopConn then
        STATE.loopConn:Disconnect()
        STATE.loopConn = nil
    end
    stopNoclip()
    unlock(LocalPlayer.Character)
    if not silent then
        print("[FaceKiss] OFF")
    end
end

startLoop = function()
    if STATE.loopConn then
        STATE.loopConn:Disconnect()
        STATE.loopConn = nil
    end
    STATE.thrustClock = 0
    STATE.nextScanAt = 0

    STATE.loopConn = RunService.RenderStepped:Connect(function(dt)
        if not STATE.active then return end

        local char = LocalPlayer.Character
        local hrp = getHRP()
        if not char or not hrp then return end

        -- target died / left while active
        if not isAlive(STATE.target) then
            deactivate()
            return
        end

        if not STATE.targetHead or not STATE.targetHead:IsDescendantOf(workspace) then
            STATE.targetHead = headOf(STATE.target)
            if not STATE.targetHead then
                deactivate()
                return
            end
        end

        -- optional retarget in nearest mode (checked twice a second, with hysteresis)
        if CONFIG.Pick == "nearest" and CONFIG.Retarget then
            local now = os.clock()
            if now >= STATE.nextScanAt then
                STATE.nextScanAt = now + 0.5
                local curHead = STATE.targetHead
                local curDist = curHead and (hrp.Position - curHead.Position).Magnitude or math.huge
                local plr, d, head = nearestPlayer()
                if plr and plr ~= STATE.target and d and d < curDist - 2 then
                    STATE.target = plr
                    STATE.targetHead = head
                end
            end
        end

        keepLocked(char)

        STATE.thrustClock = STATE.thrustClock + dt
        local t = math.sin(STATE.thrustClock * CONFIG.ThrustFreq) * 0.5 + 0.5
        local z = CONFIG.FaceOffset - (t * CONFIG.ThrustDist)
        local goal = poseAt(STATE.targetHead, z)

        if CONFIG.Motion == "velocity" then
            -- Physics-driven: let the engine's mover carry us there, rotate in
            -- place only. Survives games that revert position writes.
            local delta = goal.Position - hrp.Position
            local want = delta * 14
            local speed = want.Magnitude
            if speed > 220 then
                want = want.Unit * 220
            end
            hrp.AssemblyLinearVelocity = want
            hrp.AssemblyAngularVelocity = Vector3.zero
            hrp.CFrame = CFrame.new(hrp.Position) * goal.Rotation
        else
            -- Original v1 behaviour: lerp the CFrame and kill physics.
            hrp.CFrame = hrp.CFrame:Lerp(goal, smoothAlpha(CONFIG.LerpSpeed, dt))
            hrp.AssemblyLinearVelocity = Vector3.zero
            hrp.AssemblyAngularVelocity = Vector3.zero
        end
    end)
end

-- ============ ACTIVATE / TOGGLE ============ --
local function activate()
    if STATE.active then return true end
    local plr, dist, head = resolveTarget()
    if not plr or not head then
        notify("Face Kiss", "No eligible target" .. (CONFIG.MaxRange > 0 and (" within " .. CONFIG.MaxRange .. " studs") or ""))
        return false
    end
    local hrp = getHRP()
    if not hrp then
        notify("Face Kiss", "No character yet")
        return false
    end

    STATE.active = true
    STATE.target = plr
    STATE.targetHead = head
    STATE.thrustClock = 0
    STATE.nextScanAt = 0
    G.facekissactive = true

    fullLock(LocalPlayer.Character)
    if CONFIG.Noclip then startNoclip() end

    -- snap into place at rest offset (same as v1)
    hrp.CFrame = poseAt(head, CONFIG.FaceOffset)
    hrp.AssemblyLinearVelocity = Vector3.zero
    hrp.AssemblyAngularVelocity = Vector3.zero

    startLoop()
    print(string.format("[FaceKiss] ON - targeting %s (%.1f studs)", plr.Name, dist or 0))
    return true
end

local function toggle()
    if STATE.active then
        deactivate()
    else
        activate()
    end
end

-- ============ HUD ============ --
local function ensureHud()
    local pg = LocalPlayer:FindFirstChild("PlayerGui")
    if not pg then return end
    local old = pg:FindFirstChild("FaceKissHud")
    if old then old:Destroy() end
    local sg = Instance.new("ScreenGui")
    sg.Name = "FaceKissHud"
    sg.ResetOnSpawn = false
    sg.IgnoreGuiInset = true
    sg.DisplayOrder = 999
    local lbl = Instance.new("TextLabel")
    lbl.Name = "Readout"
    lbl.Position = UDim2.fromOffset(10, 44)
    lbl.Size = UDim2.fromOffset(430, 26)
    lbl.BackgroundColor3 = Color3.fromRGB(12, 12, 16)
    lbl.BackgroundTransparency = 0.25
    lbl.BorderSizePixel = 0
    lbl.Font = Enum.Font.Code
    lbl.TextSize = 14
    lbl.TextXAlignment = Enum.TextXAlignment.Left
    lbl.TextColor3 = Color3.fromRGB(228, 228, 238)
    lbl.Text = statusText()
    lbl.Parent = sg
    sg.Parent = pg
    hudGui, hudLabel = sg, lbl
end

-- ============ GUI (WindUI) ============ --
-- WindUI's four ScreenGuis. Matching by these exact names is the only safe way
-- to tell our own containers from Roblox's: some executors' gethui() is a
-- private ScreenGui holding only what scripts put there, others return CoreGui
-- itself, whose children include RobloxGui. Reparenting unknown ScreenGuis out
-- of CoreGui rips the core input/menu/chat out of CoreGui and the client stops
-- answering clicks (GUI and game alike).
local GUI_CONTAINER_ORDERS = {
    ["WindUI"] = 100,
    ["WindUI/Dropdowns"] = 110,
    ["WindUI/Notifications"] = 115,
    ["WindUI/Tooltips"] = 120,
}

local function styleGuiContainers()
    local pg = LocalPlayer:FindFirstChild("PlayerGui")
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

local function rehomeGuis()
    local pg = LocalPlayer:FindFirstChild("PlayerGui")
    if not pg or type(gethui) ~= "function" then return 0 end
    local ok, src = pcall(gethui)
    if not ok or not src or src == pg then return 0 end
    local moved = 0
    for _, child in ipairs(src:GetChildren()) do
        if child:IsA("ScreenGui") and GUI_CONTAINER_ORDERS[child.Name]
            and not child:IsDescendantOf(pg) then
            if pcall(function() child.Parent = pg end) then
                moved = moved + 1
            end
        end
    end
    if moved > 0 then styleGuiContainers() end
    return moved
end

local function toggleGuiWindow()
    if not guiWindow then return guiVisible end
    local now = os.clock()
    if (now - lastGuiToggleAt) < 0.25 then return guiVisible end
    lastGuiToggleAt = now
    -- Ask the window which state it is in instead of flipping our own flag;
    -- WindUI keeps its own `Closed` (its X button sets it without telling us).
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

local function pickValues()
    local list = {"Nearest"}
    for _, p in ipairs(Players:GetPlayers()) do
        if p ~= LocalPlayer then
            list[#list + 1] = p.Name
        end
    end
    return list
end

local function pickLabel()
    if CONFIG.Pick == "nearest" then return "Nearest" end
    return CONFIG.Pick
end

local function refreshPickList()
    if not targetDrop then return end
    local vals = pickValues()
    local stillThere = CONFIG.Pick == "nearest"
    for _, n in ipairs(vals) do
        if n == CONFIG.Pick then stillThere = true break end
    end
    if not stillThere then CONFIG.Pick = "nearest" end
    pcall(function() targetDrop:Refresh(vals) end)
    pcall(function() targetDrop:Select(pickLabel()) end)
end

local function buildGui()
    if type(loadstring) ~= "function" then
        print("[FaceKiss] loadstring missing - GUI unavailable, use getgenv().FaceKiss")
        return
    end
    local urls = {
        "https://github.com/Footagesus/WindUI/releases/latest/download/main.lua",
        "https://raw.githubusercontent.com/Footagesus/WindUI/main/dist/main.lua",
        "https://github.com/Footagesus/WindUI/releases/latest/download/main.lua",
    }
    local pg = LocalPlayer:FindFirstChild("PlayerGui")
    -- A previous run leaves its ScreenGui behind when the window object is
    -- destroyed but the container is not; two copies stack and the dead one
    -- still answers FindFirstChild.
    if pg then
        for _, old in ipairs(pg:GetChildren()) do
            if old:IsA("ScreenGui") and (old.Name == "WindUI" or old.Name:sub(1, 7) == "WindUI/") then
                pcall(function() old:Destroy() end)
            end
        end
    end
    -- WindUI resolves gethui() once, while its chunk runs, and parents its
    -- ScreenGuis there. On this executor gethui() is a ScreenGui inside
    -- CoreGui, and a ScreenGui nested in a ScreenGui is never drawn. Swapping
    -- the global for the duration of the load makes the library build into
    -- PlayerGui from the first instruction.
    local realGethui = G.gethui
    local swapped = false
    if pg and type(realGethui) == "function" then
        pcall(function() G.gethui = function() return pg end end)
        swapped = G.gethui ~= realGethui
    end
    local WindUI, lastErr = nil, nil
    for _, url in ipairs(urls) do
        local okLib, lib = pcall(function()
            return loadstring(game:HttpGet(url))()
        end)
        if okLib and type(lib) == "table" then
            WindUI = lib
            break
        end
        lastErr = lib
        task.wait(2)
    end
    if swapped then pcall(function() G.gethui = realGethui end) end
    if not WindUI then
        print("[FaceKiss] WindUI failed to load (" .. tostring(lastErr) .. ") - API only: getgenv().FaceKiss")
        return
    end
    WindUIRef = WindUI

    local window = WindUI:CreateWindow({
        Title = "Face Kiss",
        Icon = "heart",
        Folder = "FaceKiss",
        Size = UDim2.fromOffset(500, 470),
        MinSize = Vector2.new(400, 360),
        Theme = "Dark",
        -- no ToggleKey here: RightShift show/hide is handled by our own
        -- InputBegan handler below (WindUI's built-in toggle proved unreliable)
    })
    pcall(function() window.UIElements.Main.Active = false end)
    styleGuiContainers()
    rehomeGuis()
    guiWindow = window
    guiVisible = true
    pcall(function()
        window:OnOpen(function() guiVisible = true end)
        window:OnClose(function() guiVisible = false end)
    end)

    -- ===== Pose tab =====
    local poseTab = window:Tab({Title = "Pose", Icon = "heart"})
    poseTab:Section({Title = "Body placement"})

    poseTab:Slider({
        Title = "Face Offset (studs)",
        Desc = "Resting distance in front of the target's head; negative is forward",
        Value = {Min = -3, Max = 3, Default = CONFIG.FaceOffset},
        Step = 0.05,
        Callback = function(v)
            CONFIG.FaceOffset = v
            saveConfig()
        end,
    })
    poseTab:Slider({
        Title = "Height Offset (studs)",
        Desc = "How far above the head centre your root sits",
        Value = {Min = -2, Max = 4, Default = CONFIG.HeightOffset},
        Step = 0.05,
        Callback = function(v)
            CONFIG.HeightOffset = v
            saveConfig()
        end,
    })
    poseTab:Slider({
        Title = "Thrust Distance (studs)",
        Desc = "Extra pull-back at the peak of each wave",
        Value = {Min = 0, Max = 6, Default = CONFIG.ThrustDist},
        Step = 0.1,
        Callback = function(v)
            CONFIG.ThrustDist = v
            saveConfig()
        end,
    })
    poseTab:Slider({
        Title = "Thrust Speed (rad/s)",
        Desc = "Wave frequency; 25 is about 4 thrusts per second",
        Value = {Min = 0, Max = 60, Default = CONFIG.ThrustFreq},
        Step = 1,
        Callback = function(v)
            CONFIG.ThrustFreq = v
            saveConfig()
        end,
    })
    poseTab:Slider({
        Title = "Follow Speed",
        Desc = "Lerp / spring stiffness; higher snaps to the target faster",
        Value = {Min = 5, Max = 120, Default = CONFIG.LerpSpeed},
        Step = 1,
        Callback = function(v)
            CONFIG.LerpSpeed = v
            saveConfig()
        end,
    })
    poseTab:Button({
        Title = "Reset Pose",
        Icon = "rotate-ccw",
        Desc = "Back to the v1 numbers: -0.7 / 1 / 2 / 25 / 40",
        Callback = function()
            CONFIG.FaceOffset = DEFAULTS.FaceOffset
            CONFIG.HeightOffset = DEFAULTS.HeightOffset
            CONFIG.ThrustDist = DEFAULTS.ThrustDist
            CONFIG.ThrustFreq = DEFAULTS.ThrustFreq
            CONFIG.LerpSpeed = DEFAULTS.LerpSpeed
            saveConfig()
            notify("Face Kiss", "Pose reset - re-execute to refresh the sliders")
        end,
    })

    -- ===== Target tab =====
    local targetTab = window:Tab({Title = "Target", Icon = "crosshair"})
    targetTab:Section({Title = "Who to kiss"})

    local vals = pickValues()
    local initialPick = pickLabel()
    local found = false
    for _, n in ipairs(vals) do
        if n == initialPick then found = true break end
    end
    if not found then
        CONFIG.Pick = "nearest"
        initialPick = "Nearest"
    end
    local suppressPickInit = true
    targetDrop = targetTab:Dropdown({
        Title = "Target",
        Desc = "Nearest = closest eligible player. A name = locked onto that player",
        Values = vals,
        Value = initialPick,
        Callback = function(v)
            if suppressPickInit then return end
            if type(v) ~= "string" or v == "" then return end
            if v == "Nearest" then
                CONFIG.Pick = "nearest"
            else
                CONFIG.Pick = v
            end
            saveConfig()
        end,
    })
    suppressPickInit = false

    targetTab:Button({
        Title = "Refresh Player List",
        Icon = "refresh-cw",
        Desc = "Rebuild the Target dropdown from the players in this server",
        Callback = function()
            refreshPickList()
        end,
    })
    targetTab:Button({
        Title = "Lock Nearest Now",
        Icon = "lock",
        Desc = "Pin the Target dropdown to whoever is closest right now",
        Callback = function()
            local plr = nearestPlayer()
            if not plr then
                notify("Face Kiss", "No eligible player")
                return
            end
            CONFIG.Pick = plr.Name
            saveConfig()
            refreshPickList()
            notify("Face Kiss", "Locked on " .. plr.Name)
        end,
    })
    targetTab:Button({
        Title = "Clear Lock",
        Icon = "lock-open",
        Desc = "Back to Nearest",
        Callback = function()
            CONFIG.Pick = "nearest"
            saveConfig()
            refreshPickList()
        end,
    })

    targetTab:Section({Title = "Filters"})
    targetTab:Slider({
        Title = "Max Range (studs)",
        Desc = "0 = unlimited; otherwise ignore anyone farther than this",
        Value = {Min = 0, Max = 500, Default = CONFIG.MaxRange},
        Step = 5,
        Callback = function(v)
            CONFIG.MaxRange = v
            saveConfig()
        end,
    })
    targetTab:Toggle({
        Title = "Skip Friends",
        Desc = "Ignore players on your friends list",
        Value = CONFIG.SkipFriends,
        Callback = function(s)
            CONFIG.SkipFriends = s
            saveConfig()
        end,
    })
    targetTab:Toggle({
        Title = "Skip Teammates",
        Desc = "Ignore players on the same Roblox Team as you",
        Value = CONFIG.SkipTeam,
        Callback = function(s)
            CONFIG.SkipTeam = s
            saveConfig()
        end,
    })
    targetTab:Toggle({
        Title = "Auto Retarget (nearest mode)",
        Desc = "Switch to a closer eligible player if one appears while active",
        Value = CONFIG.Retarget,
        Callback = function(s)
            CONFIG.Retarget = s
            saveConfig()
        end,
    })

    -- ===== Motion & controls tab =====
    local motionTab = window:Tab({Title = "Motion", Icon = "move"})
    motionTab:Section({Title = "Movement"})
    motionTab:Dropdown({
        Title = "Motion Mode",
        Desc = "cframe = v1 teleport-lerp. velocity = physics-driven, survives position reverts",
        Values = {"cframe", "velocity"},
        Value = CONFIG.Motion,
        Callback = function(v)
            if type(v) ~= "string" or v == "" then return end
            CONFIG.Motion = v
            saveConfig()
        end,
    })
    motionTab:Toggle({
        Title = "Noclip While Active",
        Desc = "CanCollide off on your character, originals restored on stop",
        Value = CONFIG.Noclip,
        Callback = function(s)
            CONFIG.Noclip = s
            saveConfig()
            if STATE.active then
                if s then startNoclip() else stopNoclip() end
            end
        end,
    })

    motionTab:Section({Title = "Controls"})
    motionTab:Dropdown({
        Title = "Toggle Key",
        Desc = "Key that starts / stops Face Kiss",
        Values = {"Z", "X", "C", "V", "B", "G", "H", "J", "K", "N", "M"},
        Value = CONFIG.ToggleKey,
        Callback = function(v)
            if type(v) ~= "string" or v == "" then return end
            CONFIG.ToggleKey = v
            saveConfig()
        end,
    })
    motionTab:Toggle({
        Title = "HUD Readout",
        Desc = "One-line status strip at the top left",
        Value = CONFIG.ShowHud,
        Callback = function(s)
            CONFIG.ShowHud = s
            saveConfig()
        end,
    })
    motionTab:Button({
        Title = "Start Now",
        Icon = "play",
        Desc = "Same as the toggle key",
        Callback = function() activate() end,
    })
    motionTab:Button({
        Title = "Stop Now",
        Icon = "square",
        Desc = "Clean stop: noclip restored, character unlocked",
        Callback = function() deactivate() end,
    })
    statusLabel = motionTab:Paragraph({
        Title = "Status",
        Desc = statusText(),
    })
end

-- ============ HUD / STATUS THREAD ============ --
task.spawn(function()
    while STATE.alive do
        if not hudGui or not hudGui.Parent then
            pcall(ensureHud)
        end
        local text = statusText()
        if hudLabel and hudGui and hudGui.Parent then
            pcall(function()
                hudLabel.Text = text
                hudGui.Enabled = CONFIG.ShowHud == true
            end)
        end
        if statusLabel then
            pcall(function() statusLabel:SetDesc(text) end)
        end
        task.wait(0.25)
    end
end)

-- ============ WATCHDOG ============ --
-- Re-asserts the full lock once a second (tracks / control scripts / Animate)
-- without paying the cost inside the render loop.
task.spawn(function()
    while STATE.alive do
        if STATE.active then
            pcall(function() fullLock(LocalPlayer.Character) end)
        end
        task.wait(1)
    end
end)

-- ============ EVENTS ============ --
track(Players.PlayerRemoving:Connect(function(plr)
    if STATE.active and STATE.target == plr then
        deactivate()
        notify("Face Kiss", plr.Name .. " left")
    end
    if plr.Name == CONFIG.Pick then
        CONFIG.Pick = "nearest"
    end
    task.defer(refreshPickList)
end))

track(Players.PlayerAdded:Connect(function()
    task.defer(refreshPickList)
end))

track(LocalPlayer.CharacterAdded:Connect(function(newChar)
    if not STATE.active then return end
    newChar:WaitForChild("HumanoidRootPart", 10)
    if not STATE.active then return end
    task.wait(0.2)
    if not STATE.active then return end
    table.clear(STATE.disabledScripts)
    fullLock(newChar)
    if CONFIG.Noclip then startNoclip() end
    if isAlive(STATE.target) then
        STATE.targetHead = headOf(STATE.target)
        if STATE.targetHead then
            STATE.thrustClock = 0
            startLoop()
            return
        end
    end
    deactivate()
end))

-- Toggle key (rebindable) - skipped while typing in chat / a text box.
track(UserInputService.InputBegan:Connect(function(input, gameProcessed)
    if gameProcessed then return end
    if input.KeyCode == Enum.KeyCode.RightShift then return end
    if UserInputService:GetFocusedTextBox() then return end
    if input.KeyCode == toggleKeyCode() then
        toggle()
    end
end))

-- RightShift show/hide: press-begin only, debounced in toggleGuiWindow.
-- No gameProcessed bail: if the game sinks RightShift for its own binding the
-- toggle must still fire; typing is covered by the text box check.
track(UserInputService.InputBegan:Connect(function(input)
    if input.KeyCode ~= Enum.KeyCode.RightShift then return end
    if input.UserInputState ~= Enum.UserInputState.Begin then return end
    if UserInputService:GetFocusedTextBox() then return end
    toggleGuiWindow()
end))

-- ============ CLEANUP ============ --
local function cleanup()
    STATE.alive = false
    STATE.active = false
    G.facekissactive = false
    STATE.target = nil
    STATE.targetHead = nil
    if STATE.loopConn then
        STATE.loopConn:Disconnect()
        STATE.loopConn = nil
    end
    for _, c in ipairs(conns) do
        pcall(function() c:Disconnect() end)
    end
    table.clear(conns)
    stopNoclip()
    unlock(LocalPlayer.Character)
    if guiWindow then
        pcall(function() guiWindow:Destroy() end)
        guiWindow = nil
    end
    if hudGui then
        pcall(function() hudGui:Destroy() end)
        hudGui, hudLabel = nil, nil
    end
    local pg = LocalPlayer:FindFirstChild("PlayerGui")
    if pg then
        local old = pg:FindFirstChild("FaceKissHud")
        if old then pcall(function() old:Destroy() end) end
    end
    if G.FaceKiss and G.FaceKiss.cleanup == cleanup then
        G.FaceKiss = nil
    end
    if G._fk_cleanup == cleanup then
        G._fk_cleanup = nil
    end
end
G._fk_cleanup = cleanup

-- ============ PUBLIC API ============ --
G.FaceKiss = {
    version = CONFIG_VERSION,
    config = CONFIG,
    state = STATE,
    start = activate,
    stop = function() deactivate() end,
    toggle = toggle,
    status = statusText,
    target = function() return STATE.target and STATE.target.Name or nil end,
    refreshPickList = refreshPickList,
    toggleGui = toggleGuiWindow,
    save = saveConfig,
    cleanup = cleanup,
}

-- ============ START ============ --
loadConfig()
ensureHud()

task.spawn(function()
    local ok, err = pcall(buildGui)
    if not ok then
        print("[FaceKiss] GUI build failed: " .. tostring(err))
    end
end)

print(string.format("[FaceKiss v%d] Ready - press %s to toggle, RightShift for panel", CONFIG_VERSION, CONFIG.ToggleKey))

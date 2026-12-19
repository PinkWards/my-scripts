-- Snipe For Animals (place 134649509355224) - OP build.
-- Auto Hunt aims the camera at the nearest shootable animal/flyer and presses
-- the game's own Hunt Fire button. The game populates its own shot record,
-- runs the cutscene and exits scope cleanly; no direct ShotFx / HerdShoot /
-- ShotTarget calls anywhere in this file.
-- Also: Auto AFK (walks onto my station pad), Auto Boost (fires AfkBoost at
-- each published tap window while training), Auto Upgrade, Auto Claim
-- (Christmas Pass free tiers + hourly/daily quest slots, trails, event, free
-- chest), gun shop teleport / equip best owned / buy best affordable, aim
-- assist, Lucky Snipe keep-on, status HUD, WindUI menu.
-- Toggle menu: RightShift. Hold the Shoot Bind to aim and fire the nearest target.
-- Console: getgenv().SnipeAnimals.stats() / .fireNearest() / .standOnLine() /
--          .goToStation() / .leaveTraining() / .exitScope() / .claim() /
--          .claimPass() / .freeChest() / .gotoGunShop() / .equipBestGun() /
--          .buyBestGun() / .redeem("code") / .toggleLucky(true) / .toggleMenu() /
--          .save() / .shutdown()

local SNIPE_PLACE = 134649509355224
if game.PlaceId ~= SNIPE_PLACE then
    warn("[SnipeAnimals] place " .. tostring(game.PlaceId) .. " is not Snipe For Animals - refusing to load")
    return
end

-- Re-run guard: a second copy would open a second WindUI window and stack
-- duplicates of every loop. Every run tears the old one down first.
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
    -- HUD
    Hud = true,

    -- Hunt (every shot goes through the game's own Fire button)
    AutoHunt = false,          -- leave training, stand on the line, aim, fire
    AutoAim = false,           -- hold the camera on the nearest shootable target while scoped
    BindEnabled = true,        -- hold ShootBind to aim + fire the nearest target
    ShootBind = "E",
    ShootRange = 500,          -- studs from the camera
    ShotGap = 4.2,             -- seconds between shots; server kill lock is 4-12s
    WaitBackoff = 3.5,         -- first pause after a "Wait" refusal, doubles per refusal
    MaxWaitBackoff = 12,       -- cap; server kill lock tops out at 12s
    LuckySnipe = false,
    AutoLucky = false,         -- keep the game's Lucky Snipe switched on

    -- AFK farm
    AutoAfk = false,           -- teleport onto my station pad (off, then back on)
    AutoBoost = false,         -- fire AfkBoost in each published tap window while training
    AutoUpgrade = false,       -- fire AfkUpgrade while training when affordable
    AfkUpgradeInterval = 2.0,

    -- Auto claim
    AutoClaim = false,
    ClaimInterval = 15,        -- seconds between claim sweeps

    ConfigVersion = 3,
}

local ConfigPath = "SnipeAnimals/Ollie.json"
local function saveConfig()
    if type(writefile) ~= "function" then return end
    pcall(function()
        if type(isfolder) == "function" and type(makefolder) == "function" and not isfolder("SnipeAnimals") then
            makefolder("SnipeAnimals")
        end
        writefile(ConfigPath, HS:JSONEncode(CONFIG))
    end)
end

local function loadConfig()
    if type(isfile) ~= "function" or type(readfile) ~= "function" then return end
    local has = false
    pcall(function() has = isfile(ConfigPath) end)
    if not has then return end
    local ok, data = pcall(function() return HS:JSONDecode(readfile(ConfigPath)) end)
    if not ok or type(data) ~= "table" then return end
    for k, v in pairs(data) do
        if CONFIG[k] ~= nil and type(v) == type(CONFIG[k]) then
            CONFIG[k] = v
        end
    end
    if CONFIG.MaxWaitBackoff < CONFIG.WaitBackoff then CONFIG.WaitBackoff = CONFIG.MaxWaitBackoff end
    CONFIG.ConfigVersion = 3
end
loadConfig()
saveConfig()

if type(firesignal) ~= "function" then
    warn("[SnipeAnimals] firesignal missing - Fire button and auto hunt disabled")
end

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

local function optRequire(mod)
    if not mod then return nil end
    local ok, result = pcall(require, mod)
    return ok and result or nil
end

local Scope = tryRequire(Client and Client:FindFirstChild("Scope"), "Client.Scope")
local Travel = tryRequire(Client and Client:FindFirstChild("Travel"), "Client.Travel")
local ScopeReach = tryRequire(Shared and Shared:FindFirstChild("ScopeReach"), "Shared.ScopeReach")
local AnimalIndex = tryRequire(Shared and Shared:FindFirstChild("AnimalIndex"), "Shared.AnimalIndex")
local Eggs = optRequire(Shared and Shared:FindFirstChild("Eggs"))
local LuckySwitch = optRequire(Client and Client:FindFirstChild("LuckySnipeSwitch"))
local ShotCutscene = optRequire(Client and Client:FindFirstChild("ShotCutscene"))
local AfkShared = optRequire(Shared and Shared:FindFirstChild("AfkStation"))
local GunShopShared = optRequire(Shared and Shared:FindFirstChild("GunShop"))
local Private = optRequire(Client and Client:FindFirstChild("Private"))

local function remote(name)
    if not Remotes then return nil end
    local r = Remotes:FindFirstChild(name)
    if r and (r:IsA("RemoteEvent") or r:IsA("RemoteFunction")) then return r end
    return nil
end

local R = {
    HerdKill = remote("HerdKill"),
    HerdRefused = remote("HerdRefused"),
    FrostFlyerCaught = remote("FrostFlyerCaught"),
    AfkLeave = remote("AfkLeave"),
    AfkUpgrade = remote("AfkUpgrade"),
    AfkBoost = remote("AfkBoost"),
    FreeChestClaim = remote("FreeChestClaim"),
    ClaimTrail = remote("ClaimTrail"),
    EventRsvpAsk = remote("EventRsvpAsk"),
    EventClaim = remote("EventClaim"),
    RedeemCode = remote("RedeemCode"),
    ChristmasPass = remote("ChristmasPass"),
    GunShopEquip = remote("GunShopEquip"),
    GunShopBuy = remote("GunShopBuy"),
    GunShopResult = remote("GunShopResult"),
}

-- ============ STATE ============
local Stats = {
    kills = 0,
    refuses = 0,
    flyers = 0,
    lastKillName = "-",
    lastKillTier = "-",
    lastRefuse = "-",
    lastShotAt = -1000,
    lastKillAt = -1000,
    waitUntil = -1000,
    waitStreak = 0,
    killed = {},
}

local Hunt = {
    target = nil,
    aimSince = 0,
    lastFireAt = -1000,
    pendingUntil = -1000,
    request = false,
    requestUntil = 0,
    lastLeaveAt = -1000,
    lastStandAt = -1000,
    lastNoBtnLog = -1000,
    lastPrune = -1000,
    inCutscene = false,
    cutsceneSince = 0,
    lastContinueAt = -1000,
    settleUntil = -1000,
}

local aim = {target = nil}

local claimStats = {
    last = "never",
    trails = 0,
    event = "none",
    chest = "none",
    pass = 0,
    passTier = 0,
    passSlots = 0,
}

local gunStats = {last = "-"}
local chestJoinLogged = false

-- ============ GAME HELPERS ============
local function tierOf(animalName)
    if Eggs and type(Eggs.tierOf) == "function" then
        local ok, tier = pcall(Eggs.tierOf, animalName)
        if ok and type(tier) == "string" then return tier end
    end
    return "?"
end

local function luckyOn()
    if LuckySwitch and type(LuckySwitch.isOn) == "function" then
        local ok, v = pcall(LuckySwitch.isOn)
        if ok then return v == true end
    end
    return false
end

local function scopeActive()
    if not Scope or type(Scope.isActive) ~= "function" then return false end
    local ok, v = pcall(Scope.isActive)
    return ok and v == true
end

local function cutscenePlaying()
    if ShotCutscene and type(ShotCutscene.isPlaying) == "function" then
        local ok, v = pcall(ShotCutscene.isPlaying)
        if ok and v == true then return true end
    end
    if Scope and type(Scope.inScene) == "function" then
        local ok, v = pcall(Scope.inScene)
        if ok and v == true then return true end
    end
    return false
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
        if model:IsA("Model") then
            local id = model:GetAttribute("HerdId")
            if id and not Stats.killed[id] then
                local part = headOf(model)
                if part then
                    local dist = (part.Position - cam.CFrame.Position).Magnitude
                    if dist <= maxDist and (not shootableOnly or canShootZ(part.Position.Z)) then
                        if not bestDist or dist < bestDist then
                            best, bestPart, bestDist, bestId = model, part, dist, id
                        end
                    end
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
            if dist <= maxDist and canShootZ(part.Position.Z) and (not bestDist or dist < bestDist) then
                best, bestDist = part, dist
            end
        end
    end
    return best, bestDist
end

local function pickTarget(maxDist)
    local model, part, adist, id = nearestAnimal(maxDist, true)
    local flyer, fdist = nearestFlyer(maxDist)
    if flyer and (not model or fdist < adist) then
        return {kind = "flyer", part = flyer, dist = fdist}
    end
    if model and part then
        return {kind = "animal", model = model, part = part, id = id, dist = adist}
    end
    return nil
end

local function targetValid(target)
    if not target then return false end
    if target.kind == "flyer" then
        return target.part ~= nil and target.part.Parent ~= nil and target.part:IsDescendantOf(workspace)
    end
    local model, part, id = target.model, target.part, target.id
    if not model or not model.Parent or not part or not part.Parent then return false end
    if Stats.killed[id] then return false end
    if not canShootZ(part.Position.Z) then return false end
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
    return (root.Position - pos).Magnitude <= (tolerance or 16)
end

local function standOnLine()
    if not Travel or type(Travel.stand) ~= "function" then return false end
    local pos, facing = lineInfo()
    if not pos or not facing then return false end
    local ok = pcall(Travel.stand, CFrame.lookAt(pos, pos + facing))
    return ok
end

local function openScope()
    if not Scope or type(Scope.enter) ~= "function" then return false end
    if LP:GetAttribute("AfkTraining") then return false end
    local root = rootOf(LP)
    local look = root and root.CFrame.LookVector
    local yaw = look and math.atan2(-look.X, -look.Z) or 0
    local ok, res = pcall(function()
        return Scope.enter({yaw = yaw, pitch = 0, introDelay = 0})
    end)
    return ok and res == true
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
    -- Standing exactly on the pad does not re-trigger the prompt, so step off
    -- the pad edge first and then land back on the origin.
    pcall(Travel.stand, cf * CFrame.new(0, 0, 14))
    task.wait(0.35)
    if not Runtime.alive then return false end
    local ok, res = pcall(Travel.stand, cf)
    return ok and res ~= false
end

local function leaveTraining(wait)
    if not LP:GetAttribute("AfkTraining") then return true end
    if not R.AfkLeave then return false end
    pcall(function() R.AfkLeave:FireServer() end)
    if wait == false then return true end
    local t0 = os.clock()
    while Runtime.alive and LP:GetAttribute("AfkTraining") and os.clock() - t0 < 2 do
        task.wait(0.1)
    end
    return not LP:GetAttribute("AfkTraining")
end

-- ============ INPUT / FIRE BUTTON ============
local function shootHeld()
    if not CONFIG.BindEnabled then return false end
    if UIS:GetFocusedTextBox() then return false end
    local ok, key = pcall(function() return Enum.KeyCode[CONFIG.ShootBind] end)
    if not ok or not key then return false end
    local ok2, down = pcall(function() return UIS:IsKeyDown(key) end)
    return ok2 and down == true
end

local function huntFireButton()
    local pg = LP:FindFirstChild("PlayerGui")
    if not pg then return nil end
    local huntGui = pg:FindFirstChild("Hunt", true)
    if not huntGui then return nil end
    local btn = huntGui:FindFirstChild("Fire", true)
    if btn and btn:IsA("GuiButton") then return btn end
    return nil
end

-- ============ AFK UPGRADE ============
local function nextUpgrade()
    if not AfkShared or type(AfkShared.level) ~= "function" then return nil end
    local ok, lvl = pcall(AfkShared.level, LP)
    if not ok or type(lvl) ~= "number" then return nil end
    if type(AfkShared.after) ~= "function" then return nil end
    local ok2, info = pcall(AfkShared.after, lvl)
    if ok2 and type(info) == "table" then return info end
    return nil
end

local function canAffordUpgrade()
    local info = nextUpgrade()
    if not info then return true end
    local price = tonumber(info.Price)
    if not price then return true end
    local money = tonumber(LP:GetAttribute("Money")) or 0
    return money >= price
end

-- ============ CLAIM ============
local function claimChristmasPass()
    if not R.ChristmasPass then return 0, "no remote" end
    local raw = LP:GetAttribute("ChristmasPass")
    if type(raw) ~= "string" then return 0, "no pass data" end
    local ok, cp = pcall(function() return HS:JSONDecode(raw) end)
    if not ok or type(cp) ~= "table" then return 0, "bad pass data" end
    local claimed, tiers, slots = 0, 0, 0
    local xp = tonumber(cp.XP) or 0
    local tier = math.clamp(math.floor(xp / 500), 0, 50)
    local free = type(cp.Free) == "string" and cp.Free or ""
    for i = 1, tier do
        if claimed >= 16 then break end
        if free:sub(i, i) ~= "1" then
            pcall(function() R.ChristmasPass:FireServer("Tier", "Free", i) end)
            claimed = claimed + 1
            tiers = tiers + 1
            task.wait(0.22)
        end
    end
    if type(cp.Slots) == "table" then
        for i, slot in ipairs(cp.Slots) do
            if claimed >= 24 then break end
            if type(slot) == "table" and not slot.Claimed
                and (tonumber(slot.Got) or 0) >= (tonumber(slot.Goal) or 1) then
                pcall(function() R.ChristmasPass:FireServer("Quest", i) end)
                claimed = claimed + 1
                slots = slots + 1
                task.wait(0.22)
            end
        end
    end
    if type(cp.Daily) == "table" and type(cp.Daily.Slots) == "table" then
        for i, slot in ipairs(cp.Daily.Slots) do
            if claimed >= 32 then break end
            if type(slot) == "table" and not slot.Claimed
                and (tonumber(slot.Got) or 0) >= (tonumber(slot.Goal) or 1) then
                pcall(function() R.ChristmasPass:FireServer("Daily", i) end)
                claimed = claimed + 1
                slots = slots + 1
                task.wait(0.22)
            end
        end
    end
    claimStats.pass = claimed
    claimStats.passTier = tiers
    claimStats.passSlots = slots
    return claimed, string.format("tiers=%d slots=%d", tiers, slots)
end

local function chestPos()
    local spawnFolder = workspace:FindFirstChild("Spawn")
    local chest = spawnFolder and spawnFolder:FindFirstChild("FreeChest")
    if not chest then return nil end
    local ok, pos = pcall(function() return chest:GetPivot().Position end)
    if ok and typeof(pos) == "Vector3" then return pos end
    return nil
end

local function gotoFreeChest()
    if not Travel or type(Travel.stand) ~= "function" then return false end
    local pos = chestPos()
    if not pos then return false end
    local ok = pcall(Travel.stand, CFrame.new(pos + Vector3.new(0, 3.5, 0)))
    return ok
end

local function claimOnce()
    local out = {}
    if R.ChristmasPass then
        local ok, n, info = pcall(claimChristmasPass)
        if ok then
            out[#out + 1] = "pass=" .. tostring(n) .. "(" .. tostring(info) .. ")"
        else
            out[#out + 1] = "pass=err"
        end
    end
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
            out[#out + 1] = "trails=" .. claimed
        end
    end
    if R.EventRsvpAsk and R.EventClaim then
        local ok = pcall(function() return R.EventRsvpAsk:InvokeServer() end)
        if ok and LP:GetAttribute("EventRsvpReady") == true then
            local ok2, res = pcall(function() return R.EventClaim:InvokeServer() end)
            claimStats.event = ok2 and tostring(res) or "error"
        else
            claimStats.event = "not ready"
        end
        out[#out + 1] = "event=" .. claimStats.event
    end
    local pos = chestPos()
    local root = rootOf(LP)
    if pos and root and R.FreeChestClaim then
        if (pos - root.Position).Magnitude <= 30 then
            pcall(function() R.FreeChestClaim:FireServer() end)
            claimStats.chest = "fired"
            out[#out + 1] = "chest=fired"
        else
            out[#out + 1] = "chest=far"
        end
    end
    claimStats.last = table.concat(out, " ")
    return claimStats.last
end

-- ============ GUN SHOP ============
local function findGunPad()
    local tagged = CollectionService:GetTagged("GunShopPad")
    for _, part in ipairs(tagged) do
        if part:IsA("BasePart") then return part end
    end
    return nil
end

local function gotoGunShop()
    if not Travel or type(Travel.stand) ~= "function" then return false end
    local pad = findGunPad()
    if not pad then return false end
    local ok = pcall(Travel.stand, CFrame.new(pad.Position + Vector3.new(0, 3, 0)))
    return ok
end

local function ownedGunSet()
    local set = {}
    local v = LP:GetAttribute("OwnedGuns")
    if type(v) == "string" then
        for n in string.gmatch(v, "%d+") do
            local id = tonumber(n)
            if id then set[id] = true end
        end
    elseif type(v) == "table" then
        for k, x in pairs(v) do
            if type(x) == "number" then
                set[x] = true
            elseif type(k) == "number" and x == true then
                set[k] = true
            end
        end
    end
    return set
end

local function bestOwnedGun()
    local best = 0
    for id in pairs(ownedGunSet()) do
        if id > best then best = id end
    end
    if best <= 0 then return nil end
    return best
end

local function shopEquipBest()
    if not gotoGunShop() then return false, "no gun shop pad" end
    task.wait(0.75)
    local best = bestOwnedGun()
    if not best then return false, "no owned guns" end
    if not R.GunShopEquip then return false, "no GunShopEquip remote" end
    pcall(function() R.GunShopEquip:FireServer(best) end)
    task.wait(0.55)
    return true, best, LP:GetAttribute("GunId")
end

local function shopBuyBest()
    if not gotoGunShop() then return false, "no gun shop pad" end
    task.wait(0.75)
    if not GunShopShared or type(GunShopShared.ById) ~= "table" then return false, "no GunShop module" end
    local money = tonumber(LP:GetAttribute("Money")) or 0
    local owned = ownedGunSet()
    local pickId, pickPrice = nil, nil
    for id, info in pairs(GunShopShared.ById) do
        if type(id) == "number" and type(info) == "table" and not owned[id] then
            local price = tonumber(info.Price) or math.huge
            if price <= money and (not pickPrice or price > pickPrice or (price == pickPrice and id > pickId)) then
                pickId, pickPrice = id, price
            end
        end
    end
    if not pickId then return false, "no unowned gun affordable" end
    if not R.GunShopBuy then return false, "no GunShopBuy remote" end
    pcall(function() R.GunShopBuy:FireServer(pickId) end)
    local t0 = os.clock()
    while os.clock() - t0 < 1.5 and not ownedGunSet()[pickId] do task.wait(0.1) end
    local nowOwned = ownedGunSet()[pickId] == true
    if nowOwned and R.GunShopEquip then
        -- The server auto-equips the newly bought gun after the purchase
        -- reply; wait it out, then put the best owned gun back on top.
        task.wait(0.45)
        local best = bestOwnedGun() or pickId
        for _ = 1, 2 do
            if tonumber(LP:GetAttribute("GunId")) == best then break end
            pcall(function() R.GunShopEquip:FireServer(best) end)
            task.wait(0.45)
        end
    end
    return nowOwned, pickId, pickPrice, LP:GetAttribute("GunId"), gunStats.last
end

-- ============ AIM CALLBACK ============
local AIM_BIND_NAME = "SnipeAnimalsAim"
local aimBound = false

local function aimStep()
    local target = aim.target
    if not target then return end
    local part = target.part
    if not part or not part.Parent then return end
    if not scopeActive() or cutscenePlaying() then return end
    local cam = workspace.CurrentCamera
    if not cam then return end
    local origin = cam.CFrame.Position
    local d = part.Position - origin
    local len = d.Magnitude
    if len < 1e-3 then return end
    local yaw = math.atan2(-d.X, -d.Z)
    local pitch = math.asin(math.clamp(d.Y / len, -1, 1))
    cam.CFrame = CFrame.new(origin) * CFrame.fromOrientation(pitch, yaw, 0)
end

pcall(function()
    RunService:BindToRenderStep(AIM_BIND_NAME, Enum.RenderPriority.Camera.Value + 10, function()
        if Runtime.alive then pcall(aimStep) end
    end)
    aimBound = true
end)

-- ============ REMOTE SIGNALS ============
if R.HerdKill then
    trackConn(R.HerdKill.OnClientEvent:Connect(function(herdId, userId, animalName, size, mutation)
        if userId ~= LP.UserId then return end
        Stats.kills = Stats.kills + 1
        Stats.lastKillAt = os.clock()
        Stats.waitStreak = 0
        if herdId ~= nil then Stats.killed[herdId] = os.clock() end
        Stats.lastKillName = tostring(animalName or "?")
        Stats.lastKillTier = tierOf(Stats.lastKillName)
        if type(mutation) == "string" and mutation ~= "" then
            Stats.lastKillTier = Stats.lastKillTier .. "/" .. mutation
        end
        Hunt.target = nil
        aim.target = nil
    end))
end

if R.HerdRefused then
    trackConn(R.HerdRefused.OnClientEvent:Connect(function(herdId, reason)
        Stats.refuses = Stats.refuses + 1
        Stats.lastRefuse = tostring(reason)
        Hunt.target = nil
        aim.target = nil
        local now = os.clock()
        if reason == "Wait" then
            Stats.waitStreak = Stats.waitStreak + 1
            local wait = math.min(CONFIG.MaxWaitBackoff, CONFIG.WaitBackoff * Stats.waitStreak)
            Stats.waitUntil = now + wait
        elseif reason == "Line" then
            Stats.waitUntil = now + 0.6
        elseif reason == "Far" then
            Stats.waitUntil = now + 1.0
        elseif reason == "Gone" or reason == "Yours" then
            if herdId ~= nil then Stats.killed[herdId] = now end
            Stats.waitUntil = now + 0.25
        elseif reason == "Loading" then
            Stats.waitUntil = now + 0.8
        elseif reason == "Event" then
            Stats.waitUntil = now + 2.0
        else
            Stats.waitUntil = now + 0.5
        end
    end))
end

if R.FrostFlyerCaught then
    trackConn(R.FrostFlyerCaught.OnClientEvent:Connect(function()
        Stats.flyers = Stats.flyers + 1
        Stats.lastKillAt = os.clock()
    end))
end

if R.FreeChestClaim then
    trackConn(R.FreeChestClaim.OnClientEvent:Connect(function(reply)
        claimStats.chest = tostring(reply)
        if reply == "join" then
            if not chestJoinLogged then
                chestJoinLogged = true
                print("[SnipeAnimals] free chest needs the group join prompt - claim it in the game UI")
            end
        elseif reply == "claimed" then
            print("[SnipeAnimals] free chest claimed")
        end
    end))
end

if R.GunShopResult then
    trackConn(R.GunShopResult.OnClientEvent:Connect(function(res)
        if type(res) == "table" then
            gunStats.last = string.format("Ok=%s Text=%s", tostring(res.Ok), tostring(res.Text))
        else
            gunStats.last = tostring(res)
        end
    end))
end

-- ============ HUNT CONTROLLER ============
local function controllerStep()
    local now = os.clock()
    if now - Hunt.lastPrune > 2 then
        Hunt.lastPrune = now
        for id, t in pairs(Stats.killed) do
            if now - t > 20 then Stats.killed[id] = nil end
        end
    end
    if Stats.waitStreak > 0 and now - Stats.lastKillAt > 20 then
        Stats.waitStreak = 0
    end

    -- Auto Lucky Snipe keep-on (cheap, once per second).
    if CONFIG.AutoLucky then
        if now - (Hunt.lastLuckyAt or -1000) >= 1 then
            Hunt.lastLuckyAt = now
            if not luckyOn() and LuckySwitch and type(LuckySwitch.set) == "function" then
                pcall(LuckySwitch.set, true)
            end
        end
    end

    local hold = shootHeld()
    local requestActive = Hunt.request
    if requestActive and now > Hunt.requestUntil then
        Hunt.request = false
        requestActive = false
    end
    local wantPosition = CONFIG.AutoHunt or hold or requestActive
    local canAim = wantPosition or CONFIG.AutoAim

    local inCutscene = cutscenePlaying()
    local scoped = scopeActive()
    if inCutscene then
        if not Hunt.inCutscene then
            Hunt.inCutscene = true
            Hunt.cutsceneSince = now
        end
    elseif Hunt.inCutscene then
        Hunt.inCutscene = false
        -- ShotCutscene.play returns just before Hunt.travelHome runs (fade,
        -- stand at the farm, holdPet wait up to 1.5s). Don't teleport against
        -- it; let it land first.
        Hunt.settleUntil = now + 2.2
        Hunt.cutsceneSince = 0
    end

    -- Auto Hunt and the hold bind keep the catch cutscene moving: its
    -- "TO CONTINUE" prompt waits for Return/Space/mouse forever otherwise,
    -- and the next kill never happens while it is up. Return via the
    -- executor's keypress when present, ShotCutscene.cancel as fallback.
    if inCutscene and wantPosition then
        local canPress = (type(keypress) == "function" and type(keyrelease) == "function")
            and not UIS:GetFocusedTextBox()
        if canPress then
            if now - Hunt.lastContinueAt >= 0.55 then
                Hunt.lastContinueAt = now
                pcall(function()
                    keypress(13)
                    task.wait(0.03)
                    keyrelease(13)
                end)
            end
        end
        if (not canPress and now - Hunt.cutsceneSince >= 0.9)
            or (now - Hunt.cutsceneSince >= 12) then
            if ShotCutscene and type(ShotCutscene.cancel) == "function" then
                pcall(function() ShotCutscene.cancel() end)
            end
        end
    end

    -- Positioning: leave AFK training and stand on the scope line; the game
    -- opens the scope by itself when the character is on the line.
    if wantPosition and not inCutscene and not scoped and now >= Hunt.settleUntil then
        if LP:GetAttribute("AfkTraining") then
            if now - Hunt.lastLeaveAt >= 1.5 then
                Hunt.lastLeaveAt = now
                leaveTraining(false)
            end
        elseif not nearLine(16) then
            if now - Hunt.lastStandAt >= 1.6 then
                Hunt.lastStandAt = now
                standOnLine()
            end
        elseif now - Hunt.lastStandAt >= 0.55 then
            -- On the line and still not scoped: re-stand and open the scope
            -- directly. The zone's Touched enter does not fire again when the
            -- character is already standing on the line.
            Hunt.lastStandAt = now
            standOnLine()
            openScope()
        end
    end

    if not canAim then
        Hunt.target = nil
        aim.target = nil
    elseif Hunt.target and not targetValid(Hunt.target) then
        Hunt.target = nil
        aim.target = nil
    end

    local blocked = inCutscene or (not scoped) or now < Stats.waitUntil or now < Hunt.pendingUntil
    if blocked then
        aim.target = Hunt.target
        return
    end

    if canAim and not Hunt.target then
        local t = pickTarget(CONFIG.ShootRange)
        if t then
            Hunt.target = t
            Hunt.aimSince = now
        end
    end
    local target = Hunt.target
    aim.target = target
    if not target then return end

    local aimReady = (now - Hunt.aimSince) >= 0.22
    if wantPosition and aimReady and (now - Hunt.lastFireAt) >= CONFIG.ShotGap then
        if not targetValid(target) then
            Hunt.target = nil
            aim.target = nil
            return
        end
        local btn = huntFireButton()
        if not btn then
            if now - Hunt.lastNoBtnLog > 5 then
                Hunt.lastNoBtnLog = now
                print("[SnipeAnimals] Hunt Fire button not found - holding aim")
            end
            return
        end
        if type(firesignal) ~= "function" then return end
        local ok = pcall(firesignal, btn.Activated)
        if ok then
            Hunt.lastFireAt = now
            Stats.lastShotAt = now
            Hunt.pendingUntil = now + 0.5
            Hunt.target = nil
            aim.target = nil
            if Hunt.request then
                Hunt.request = false
                Hunt.requestUntil = 0
            end
        end
    end
end

spawnTask(function()
    while Runtime.alive do
        local ok, err = pcall(controllerStep)
        if not ok then
            if not controllerStep.lastWarn or os.clock() - controllerStep.lastWarn > 10 then
                controllerStep.lastWarn = os.clock()
                warn("[SnipeAnimals] hunt loop: " .. tostring(err))
            end
        end
        task.wait(0.05)
    end
end)

-- ============ AFK FARM LOOP ============
spawnTask(function()
    local lastGo, lastUpgrade = -1000, -1000
    local firedTapAt, boostSeq = nil, 0
    while Runtime.alive do
        local now = os.clock()
        local training = LP:GetAttribute("AfkTraining") == true
        local huntBusy = CONFIG.AutoHunt or Hunt.request or shootHeld()
        if CONFIG.AutoAfk and not training and not huntBusy
            and not cutscenePlaying() and now >= Hunt.settleUntil
            and now - lastGo >= 2.5 then
            lastGo = now
            goToStation()
        end
        if CONFIG.AutoBoost and training then
            -- The server publishes the next boost window on the Private
            -- module as AfkTapAt (server clock). Firing AfkBoost at or before
            -- tapAt+0.4 is ignored; +0.4 to the end of the window is accepted.
            -- The real UI Tap only exists when AfkStation.Enabled is on, which
            -- direct Travel.stand never turns on, so drive the remote itself.
            local tapAt = nil
            if Private and type(Private.get) == "function" then
                local ok, v = pcall(Private.get, "AfkTapAt")
                if ok and type(v) == "number" then tapAt = v end
            end
            if tapAt and tapAt ~= firedTapAt and workspace:GetServerTimeNow() >= tapAt + 0.45 then
                firedTapAt = tapAt
                boostSeq = boostSeq + 1
                if R.AfkBoost then
                    local seq = boostSeq
                    pcall(function() R.AfkBoost:FireServer(seq) end)
                end
            end
        else
            firedTapAt = nil
        end
        if CONFIG.AutoUpgrade and training and now - lastUpgrade >= CONFIG.AfkUpgradeInterval then
            lastUpgrade = now
            if R.AfkUpgrade and canAffordUpgrade() then
                pcall(function() R.AfkUpgrade:FireServer() end)
            end
        end
        task.wait(0.08)
    end
end)

-- ============ AUTO CLAIM LOOP ============
spawnTask(function()
    local lastClaim = -1000
    while Runtime.alive do
        if CONFIG.AutoClaim and os.clock() - lastClaim >= CONFIG.ClaimInterval then
            lastClaim = os.clock()
            pcall(claimOnce)
        end
        task.wait(1)
    end
end)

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
    -- Keep Client.UiState from disabling the overlay on state changes.
    sg:SetAttribute("UiRole", "Always")
    local lbl = Instance.new("TextLabel")
    lbl.Name = "Readout"
    lbl.Position = UDim2.fromOffset(10, 44)
    lbl.Size = UDim2.fromOffset(560, 62)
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
    if not CONFIG.Hud then
        if hudGui then hudGui.Enabled = false end
        return
    end
    if not ensureHud() then return end
    hudGui.Enabled = true
    local waitLeft = math.max(0, Stats.waitUntil - os.clock())
    local root = rootOf(LP)
    local lineState = nearLine(16) and "on" or "off"
    local caught = LP:GetAttribute("Caught")
    local money = LP:GetAttribute("Money") or LP:GetAttribute("Earned")
    local gunId = LP:GetAttribute("GunId")
    local text = string.format(
        "Snipe For Animals  OP  kills %d  refused %d  wait %.1fs  flyers %d\n" ..
        "line %s  scope %s  afk %s  caught %s  money %s  gun %s\n" ..
        "hunt %s  aim %s  farm %s/%s  claim %s  fps %.0f",
        Stats.kills, Stats.refuses, waitLeft, Stats.flyers,
        lineState, scopeActive() and "on" or "off",
        tostring(LP:GetAttribute("AfkTraining") == true),
        tostring(caught or "-"), money and bigNum(money) or "-", tostring(gunId or "-"),
        CONFIG.AutoHunt and "on" or "off", CONFIG.AutoAim and "on" or "off",
        CONFIG.AutoBoost and "on" or "off", CONFIG.AutoUpgrade and "on" or "off",
        CONFIG.AutoClaim and "on" or "off", hudFps)
    if hudLabel.Text ~= text then hudLabel.Text = text end
    if not root then hudLabel.TextColor3 = Color3.fromRGB(255, 140, 140) end
end

spawnTask(function()
    while Runtime.alive do
        local ok, err = pcall(refreshHud)
        if not ok then
            if not refreshHud.last or os.clock() - refreshHud.last > 10 then
                refreshHud.last = os.clock()
                warn("[SnipeAnimals] hud: " .. tostring(err))
            end
        end
        task.wait(0.15)
    end
end)

-- ============ API ============
local API = {}

function API.stats()
    return string.format(
        "kills=%d refuses=%d flyers=%d lastKill=%s(%s) lastRefuse=%s wait=%.1fs hunt=%s aim=%s afk=%s boost=%s upgrade=%s claim=%s gun=%s",
        Stats.kills, Stats.refuses, Stats.flyers, Stats.lastKillName, Stats.lastKillTier,
        Stats.lastRefuse, math.max(0, Stats.waitUntil - os.clock()),
        tostring(CONFIG.AutoHunt), tostring(CONFIG.AutoAim), tostring(CONFIG.AutoAfk),
        tostring(CONFIG.AutoBoost), tostring(CONFIG.AutoUpgrade), tostring(CONFIG.AutoClaim),
        tostring(LP:GetAttribute("GunId")))
end

function API.fireNearest()
    Hunt.request = true
    Hunt.requestUntil = os.clock() + 5
    return true
end

function API.exitScope()
    local did = false
    if ShotCutscene and type(ShotCutscene.isPlaying) == "function"
        and type(ShotCutscene.cancel) == "function" then
        local playing = false
        pcall(function() playing = ShotCutscene.isPlaying() == true end)
        if playing then
            pcall(function() ShotCutscene.cancel() end)
            did = true
        end
    end
    if Scope and type(Scope.exit) == "function" then
        pcall(function() Scope.exit() end)
        did = true
    end
    return did
end

function API.standOnLine()
    local ok = standOnLine()
    if ok then openScope() end
    return ok
end

function API.goToStation()
    return goToStation()
end

function API.leaveTraining()
    return leaveTraining(true)
end

function API.claim()
    return claimOnce()
end

function API.claimPass()
    return claimChristmasPass()
end

function API.gotoGunShop()
    local ok = gotoGunShop()
    return ok
end

function API.equipBestGun()
    return shopEquipBest()
end

function API.buyBestGun()
    return shopBuyBest()
end

function API.freeChest()
    if not gotoFreeChest() then return false, "no free chest" end
    task.wait(0.75)
    if not R.FreeChestClaim then return false, "no FreeChestClaim remote" end
    claimStats.chest = "sent"
    pcall(function() R.FreeChestClaim:FireServer() end)
    task.wait(0.7)
    return true, claimStats.chest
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
local farmStatusLabel, opStatusLabel = nil, nil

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

function API.toggleMenu()
    return toggleGuiWindow()
end

function API.window()
    return guiWindow
end

local function shutdown()
    if not Runtime.alive then return end
    Runtime.alive = false
    if aimBound then
        pcall(function() RunService:UnbindFromRenderStep(AIM_BIND_NAME) end)
        aimBound = false
    end
    aim.target = nil
    Hunt.target = nil
    for _, c in ipairs(Runtime.connections) do
        pcall(function() c:Disconnect() end)
    end
    Runtime.connections = {}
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
API.claimStats = claimStats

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
                -- Client.UiState (PlayerGui.ChildAdded) force-disables any
                -- ScreenGui whose UiRole attribute is not "Always" while the
                -- game switches UI states. Role "Always" is the game's own
                -- whitelist for overlays that must stay drawn.
                sg:SetAttribute("UiRole", "Always")
                sg.Enabled = true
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
    -- gethui() here is a ScreenGui inside CoreGui; a ScreenGui nested inside
    -- a ScreenGui is never drawn. Swap the global while WindUI loads so its
    -- containers start life inside PlayerGui.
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
        warn("[SnipeAnimals] WindUI failed to load (" .. tostring(lastErr) .. ") - HUD and console API still work")
        return
    end
    local window = WindUI:CreateWindow({
        Title = "Snipe For Animals - OP",
        Icon = "crosshair",
        Folder = "SnipeAnimals",
        Size = UDim2.fromOffset(560, 470),
        MinSize = Vector2.new(440, 340),
        Theme = "Dark",
        -- no ToggleKeybind here: RightShift show/hide is handled by our own
        -- InputBegan handler below (WindUI's built-in toggle would double-fire)
    })
    pcall(function() window.UIElements.Main.Active = false end)
    styleGuiContainers()
    guiWindow = window
    guiVisible = true
    pcall(function()
        window:OnOpen(function() guiVisible = true end)
        window:OnClose(function() guiVisible = false end)
    end)

    -- ---------- Farm tab (hunt + AFK + claims) ----------
    local farmTab = window:Tab({Title = "Farm", Icon = "moon"})

    farmTab:Toggle({
        Title = "Auto Hunt",
        Desc = "Leave training, stand on the line, aim at the nearest animal or flyer and press the game's own Fire button",
        Value = CONFIG.AutoHunt,
        Callback = function(state)
            CONFIG.AutoHunt = state
            saveConfig()
            print("[SnipeAnimals] auto hunt " .. (state and "ON" or "OFF"))
        end,
    })
    farmTab:Toggle({
        Title = "Hold Key Fire",
        Desc = "Hold the bind to aim and fire the nearest target (takes over positioning like Auto Hunt)",
        Value = CONFIG.BindEnabled,
        Callback = function(state) CONFIG.BindEnabled = state; saveConfig() end,
    })
    farmTab:Dropdown({
        Title = "Shoot Bind",
        Desc = "Hold this key to aim and fire the nearest target",
        Values = {"E", "R", "F", "Q", "G", "C", "V", "T", "X", "Z", "LeftAlt", "LeftCtrl"},
        Value = CONFIG.ShootBind,
        Callback = function(v) CONFIG.ShootBind = v; saveConfig() end,
    })
    farmTab:Slider({
        Title = "Shoot Range",
        Desc = "Studs from the camera; the server still checks the line",
        Value = {Min = 50, Max = 1200, Default = CONFIG.ShootRange},
        Step = 10,
        Callback = function(v) CONFIG.ShootRange = v; saveConfig() end,
    })
    farmTab:Slider({
        Title = "Shot Gap",
        Desc = "Seconds between shots; the server kill lock is 4-12s",
        Value = {Min = 0.5, Max = 15, Default = CONFIG.ShotGap},
        Step = 0.2,
        Callback = function(v) CONFIG.ShotGap = v; saveConfig() end,
    })
    farmTab:Slider({
        Title = "Wait Backoff",
        Desc = "First pause after a Wait refusal, doubles per refusal up to 12s",
        Value = {Min = 1, Max = 12, Default = CONFIG.WaitBackoff},
        Step = 0.5,
        Callback = function(v)
            CONFIG.WaitBackoff = math.min(v, CONFIG.MaxWaitBackoff)
            saveConfig()
        end,
    })
    farmTab:Toggle({
        Title = "Auto AFK",
        Desc = "Teleport onto my station pad (steps off and back on so training starts); paused while Auto Hunt runs",
        Value = CONFIG.AutoAfk,
        Callback = function(state)
            CONFIG.AutoAfk = state
            saveConfig()
            print("[SnipeAnimals] auto AFK " .. (state and "ON" or "OFF"))
        end,
    })
    farmTab:Toggle({
        Title = "Auto Boost",
        Desc = "Fires AfkBoost once per tap window while training (x2 boost uptime kept rolling)",
        Value = CONFIG.AutoBoost,
        Callback = function(state) CONFIG.AutoBoost = state; saveConfig() end,
    })
    farmTab:Toggle({
        Title = "Auto Upgrade",
        Desc = "Fires the station upgrade while training once the price is covered (spends cash)",
        Value = CONFIG.AutoUpgrade,
        Callback = function(state) CONFIG.AutoUpgrade = state; saveConfig() end,
    })
    farmTab:Slider({
        Title = "Upgrade Interval",
        Desc = "Seconds between upgrade attempts while training",
        Value = {Min = 1, Max = 10, Default = CONFIG.AfkUpgradeInterval},
        Step = 0.5,
        Callback = function(v) CONFIG.AfkUpgradeInterval = v; saveConfig() end,
    })
    farmTab:Toggle({
        Title = "Auto Claim",
        Desc = "Christmas Pass tiers/quests, claimable trails, event reward, free chest when nearby",
        Value = CONFIG.AutoClaim,
        Callback = function(state)
            CONFIG.AutoClaim = state
            saveConfig()
            print("[SnipeAnimals] auto claim " .. (state and "ON" or "OFF"))
        end,
    })
    farmTab:Slider({
        Title = "Claim Interval",
        Desc = "Seconds between claim sweeps",
        Value = {Min = 5, Max = 120, Default = CONFIG.ClaimInterval},
        Step = 5,
        Callback = function(v) CONFIG.ClaimInterval = v; saveConfig() end,
    })
    farmTab:Button({
        Title = "Fire Nearest Now",
        Icon = "crosshair",
        Callback = function() API.fireNearest(); print("[SnipeAnimals] aiming and firing nearest") end,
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

    -- ---------- OP tab ----------
    local opTab = window:Tab({Title = "OP", Icon = "crosshair"})

    opTab:Toggle({
        Title = "Auto Aim Assist",
        Desc = "While scoped, holds the camera on the nearest shootable animal or flyer; press Fire yourself",
        Value = CONFIG.AutoAim,
        Callback = function(state)
            CONFIG.AutoAim = state
            saveConfig()
            print("[SnipeAnimals] aim assist " .. (state and "ON" or "OFF"))
        end,
    })
    opTab:Toggle({
        Title = "Auto Lucky Snipe",
        Desc = "Keeps the game's Lucky Snipe switch on",
        Value = CONFIG.AutoLucky,
        Callback = function(state) CONFIG.AutoLucky = state; saveConfig() end,
    })
    opTab:Toggle({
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
    opTab:Button({
        Title = "Claim Christmas Pass",
        Icon = "gift",
        Desc = "Claims every reachable Free tier and completed hourly/daily quest slot",
        Callback = function()
            local n, info = API.claimPass()
            print("[SnipeAnimals] christmas pass claim: " .. tostring(n) .. " (" .. tostring(info) .. ")")
        end,
    })
    opTab:Button({
        Title = "Claim Trails",
        Icon = "gift",
        Desc = "Claims every stage the game marks claimable",
        Callback = function()
            local ok, map = pcall(function() return AnimalIndex and AnimalIndex.claimable(LP) end)
            local n = 0
            if ok and type(map) == "table" then
                for stageName, can in pairs(map) do
                    if can and n < 20 and R.ClaimTrail then
                        n = n + 1
                        pcall(function() R.ClaimTrail:FireServer(stageName) end)
                        task.wait(0.2)
                    end
                end
            end
            print("[SnipeAnimals] trails claimed: " .. n)
        end,
    })
    opTab:Button({
        Title = "Claim Event Reward",
        Icon = "gift",
        Desc = "Asks the event RSVP then claims if the game says ready",
        Callback = function()
            if R.EventRsvpAsk and R.EventClaim then
                pcall(function() return R.EventRsvpAsk:InvokeServer() end)
                if LP:GetAttribute("EventRsvpReady") == true then
                    local ok, res = pcall(function() return R.EventClaim:InvokeServer() end)
                    print("[SnipeAnimals] event claim: " .. tostring(ok and res or "error"))
                else
                    print("[SnipeAnimals] event claim: not ready")
                end
            end
        end,
    })
    opTab:Button({
        Title = "Free Chest: Teleport & Claim",
        Icon = "gift",
        Desc = "Teleports onto the free chest and fires the claim (needs group join if it asks)",
        Callback = function()
            local ok, reply = API.freeChest()
            print("[SnipeAnimals] free chest: " .. tostring(ok) .. " " .. tostring(reply))
        end,
    })
    opTab:Button({
        Title = "Teleport to Gun Shop",
        Icon = "navigation",
        Callback = function()
            local ok = API.gotoGunShop()
            print("[SnipeAnimals] gun shop tp: " .. tostring(ok))
        end,
    })
    opTab:Button({
        Title = "Gun Shop: Equip Best Owned",
        Icon = "focus",
        Desc = "Teleports to the pad and equips the highest-id owned gun",
        Callback = function()
            local ok, best, cur = API.equipBestGun()
            print("[SnipeAnimals] equip best: " .. tostring(ok) .. " best=" .. tostring(best) .. " gun=" .. tostring(cur))
        end,
    })
    opTab:Button({
        Title = "Gun Shop: Buy Best Affordable + Equip",
        Icon = "focus",
        Desc = "Teleports to the pad, buys the most expensive unowned gun the cash covers and equips it",
        Callback = function()
            local ok, id, price, cur, res = API.buyBestGun()
            print("[SnipeAnimals] buy best: " .. tostring(ok) .. " id=" .. tostring(id) ..
                " price=" .. (price and bigNum(price) or "-") .. " gun=" .. tostring(cur) ..
                " result=" .. tostring(res))
        end,
    })
    opTab:Button({
        Title = "Exit Scope (Unstuck)",
        Icon = "x",
        Desc = "Full scope teardown if you ever get stuck in scope or a scene",
        Callback = function() API.exitScope(); print("[SnipeAnimals] scope exit fired") end,
    })
    opStatusLabel = opTab:Paragraph({
        Title = "Status",
        Desc = "Reading...",
    })

    -- ---------- Config tab ----------
    local cfgTab = window:Tab({Title = "Config", Icon = "settings"})
    cfgTab:Toggle({
        Title = "Status HUD",
        Desc = "On-screen readout: kills, refusals, line, scope, AFK, cash, gun",
        Value = CONFIG.Hud,
        Callback = function(state)
            CONFIG.Hud = state
            if hudGui and not state then hudGui.Enabled = false end
            saveConfig()
        end,
    })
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
        Desc = "getgenv().SnipeAnimals.stats() / .fireNearest() / .standOnLine() / " ..
            ".goToStation() / .leaveTraining() / .exitScope() / .claim() / .claimPass() / " ..
            ".freeChest() / .gotoGunShop() / .equipBestGun() / .buyBestGun() / " ..
            ".redeem(\"code\") / .toggleLucky(true) / .toggleMenu() / .save() / .shutdown()",
    })

    print("[SnipeAnimals] GUI loaded (WindUI)")
end

buildGui()

-- RightShift show/hide: press-begin only, debounced in toggleGuiWindow, and
-- ignored while typing in chat/a search box so capitals never flicker the GUI.
trackConn(UIS.InputBegan:Connect(function(input)
    if input.KeyCode ~= Enum.KeyCode.RightShift then return end
    if input.UserInputState ~= Enum.UserInputState.Begin then return end
    if UIS:GetFocusedTextBox() then return end
    toggleGuiWindow()
end))

-- Status paragraphs.
spawnTask(function()
    while Runtime.alive do
        if farmStatusLabel then
            local training = LP:GetAttribute("AfkTraining") == true
            local up = nextUpgrade()
            local upText = up and (tostring(up.Name) .. " " .. bigNum(up.Price)) or "-"
            local text = string.format(
                "kills %d | refuses %d | wait %.1fs | last %s | afk %s | next upgrade %s | claim %s",
                Stats.kills, Stats.refuses, math.max(0, Stats.waitUntil - os.clock()),
                Stats.lastKillName, training and "training" or "idle", upText, claimStats.last)
            pcall(function() farmStatusLabel:SetDesc(text) end)
        end
        if opStatusLabel then
            local text = string.format(
                "aim %s | lucky %s | pass %d (%dT/%dS) | trails %d | event %s | chest %s | gunShop %s | gun %s",
                CONFIG.AutoAim and "on" or "off",
                luckyOn() and "on" or "off",
                claimStats.pass, claimStats.passTier, claimStats.passSlots,
                claimStats.trails, claimStats.event, claimStats.chest, gunStats.last,
                tostring(LP:GetAttribute("GunId") or "-"))
            pcall(function() opStatusLabel:SetDesc(text) end)
        end
        task.wait(0.4)
    end
end)

G.SnipeAnimals = API

print("[SnipeAnimals] OP loaded - auto hunt " .. (CONFIG.AutoHunt and "on" or "off") ..
    " | aim assist " .. (CONFIG.AutoAim and "on" or "off") ..
    " | bind " .. tostring(CONFIG.ShootBind) ..
    " | RightShift menu | getgenv().SnipeAnimals.stats()")

-- Sunlit Meadow Stables: horse ESP + teleport.
-- Wild horses (Workspace.World.WildMounts) and equipped mounts (models with a
-- MountId attribute under player characters) are labelled with the game's own
-- rarity classification (Shared.Genetics.rarity) and rarity colour.
-- Keys: F6 ESP on/off | F7 TP nearest qualifying horse | F8 TP best horse.
-- Console: getgenv().SunlitESP.list() / .tpNearest() / .tpBest() / .stats()

local CONFIG = {
    Enabled = true,
    ToggleKey = Enum.KeyCode.F6,
    TpNearestKey = Enum.KeyCode.F7,
    TpBestKey = Enum.KeyCode.F8,

    MinRarity = "Mythic",      -- wild/other horses below this index are hidden
    MaxDistance = 6000,        -- studs (streaming still limits what exists)
    ShowWild = true,
    ShowOwned = true,          -- your equipped mount (always shown)
    ShowOtherMounts = true,    -- other players' equipped mounts (rarity-filtered)
    ScanInterval = 1,          -- seconds between world rescans (wilds rotate)
    OwnedRefreshInterval = 5,  -- seconds between GetState refreshes
}

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local player = Players.LocalPlayer

local G = getgenv()
if type(G.__SunlitESPShutdown) == "function" then
    pcall(G.__SunlitESPShutdown)
end

if typeof(Drawing) ~= "table" or type(Drawing.new) ~= "function" then
    print("[SunlitESP] Drawing library unavailable in this executor - ESP disabled")
    return
end

local Genetics, GameConfig
pcall(function() Genetics = require(ReplicatedStorage.Shared.Genetics) end)
pcall(function() GameConfig = require(ReplicatedStorage.Shared.Config) end)

local FALLBACK_INDEX = {
    Common = 1, Uncommon = 2, Rare = 3, Epic = 4, Legendary = 5,
    Mythic = 6, Divine = 7, Secret = 8, Luminous = 9, Event = 10,
    Exclusive = 11, Developer = 12,
}
local FALLBACK_COLORS = {
    Common = "#BDB7AB", Uncommon = "#8FBF7A", Rare = "#6FA8DC",
    Epic = "#B066F0", Legendary = "#F5B342", Mythic = "#F0527A",
    Divine = "#A98BFF", Secret = "#5FE3D6",
}

local Runtime = {alive = true, connections = {}, scanThread = nil}

local function trackConn(conn)
    if conn then table.insert(Runtime.connections, conn) end
    return conn
end

local function rarityIndexOf(id)
    if GameConfig and type(GameConfig.RarityIndex) == "table" and GameConfig.RarityIndex[id] then
        return GameConfig.RarityIndex[id]
    end
    return FALLBACK_INDEX[id] or 1
end

local function rarityColorOf(id, hex)
    local h = hex or FALLBACK_COLORS[id] or FALLBACK_COLORS.Common
    local ok, col = pcall(function() return Color3.fromHex(h) end)
    if ok and col then return col end
    return Color3.new(1, 1, 1)
end

-- Build the mount-data shape Shared.Genetics expects from a world model's
-- flattened attributes (Genetics.rarity reads species + dominant gene alleles).
local function classifyFromAttributes(at)
    local info = {
        id = "Common",
        breed = at.Breed or "?",
        coat = at.Coat or "?",
        pattern = at.Pattern or at.Appaloosa,
    }
    if Genetics then
        local cand = {
            species = "Horse",
            breed = at.Breed,
            eyes = at.Eyes,
            genes = {
                Base = {at.Coat},
                Pattern = {at.Pattern or at.Appaloosa or "None"},
                Marking = {at.Markings or "None"},
                Shade = {"None"},
                White = {"None"},
            },
        }
        local ok, r = pcall(function() return Genetics.rarity(cand) end)
        if ok and type(r) == "table" and r.id then
            info.id = r.id
            info.hex = r.color
        end
        local function flag(fn)
            local okF, v = pcall(function() return Genetics[fn](cand) end)
            return okF and v == true
        end
        if flag("isLuminous") and rarityIndexOf(info.id) < 9 then
            info.id = "Luminous"
        elseif (flag("isSecretCoat") or flag("isChimera")) and rarityIndexOf(info.id) < 8 then
            info.id = "Secret"
        end
        if flag("isAlbino") then info.albino = true end
    end
    info.index = rarityIndexOf(info.id)
    info.color = rarityColorOf(info.id, info.hex)
    return info
end

local function classifyOwnedData(data)
    local info = {id = "Common", breed = data.breed or "?", coat = "?", name = data.name}
    if Genetics then
        local ok, r = pcall(function() return Genetics.rarity(data) end)
        if ok and type(r) == "table" and r.id then
            info.id = r.id
            info.hex = r.color
        end
    end
    info.index = rarityIndexOf(info.id)
    info.color = rarityColorOf(info.id, info.hex)
    return info
end

-- ============ DRAWINGS ============ --
local setsByModel = {}

local function newDrawing(kind)
    local d = Drawing.new(kind)
    d.Visible = false
    return d
end

local function setFor(model)
    local s = setsByModel[model]
    if not s then
        s = {
            box = newDrawing("Square"),
            rarity = newDrawing("Text"),
            info = newDrawing("Text"),
            dist = newDrawing("Text"),
        }
        setsByModel[model] = s
    end
    return s
end

local function hideSet(s)
    for _, d in pairs(s) do d.Visible = false end
end

local function removeSet(model)
    local s = setsByModel[model]
    if s then
        for _, d in pairs(s) do pcall(function() d:Remove() end) end
        setsByModel[model] = nil
    end
end

local function hideAll()
    for _, s in pairs(setsByModel) do hideSet(s) end
end

-- ============ SCAN ============ --
local entries = {}
local ownedByMountId = {}
local lastOwnedRefresh = -10

local function refreshOwned()
    local remote = ReplicatedStorage:FindFirstChild("Remotes")
        and ReplicatedStorage.Remotes:FindFirstChild("GetState")
    if not remote or not remote:IsA("RemoteFunction") then return end
    local ok, st = pcall(function() return remote:InvokeServer() end)
    if not ok or type(st) ~= "table" or type(st.mounts) ~= "table" then return end
    local fresh = {}
    for id, data in pairs(st.mounts) do
        if type(data) == "table" then
            fresh[tostring(data.id or id)] = data
        end
    end
    ownedByMountId = fresh
end

local function modelHeight(model)
    local ok, _, size = pcall(function() return model:GetBoundingBox() end)
    if ok and size and size.Y > 0 then return size.Y end
    return 8
end

local function collectEntries(includeBelowMin)
    local minIndex = rarityIndexOf(CONFIG.MinRarity)
    local out = {}

    if CONFIG.ShowWild then
        local wild = workspace:FindFirstChild("World") and workspace.World:FindFirstChild("WildMounts")
        if wild then
            for _, model in ipairs(wild:GetChildren()) do
                if model:IsA("Model") then
                    local info = classifyFromAttributes(model:GetAttributes())
                    if includeBelowMin or info.index >= minIndex then
                        out[#out + 1] = {model = model, kind = "wild", info = info, height = modelHeight(model)}
                    end
                end
            end
        end
    end

    for _, other in ipairs(Players:GetPlayers()) do
        local char = other.Character
        if char then
            for _, child in ipairs(char:GetChildren()) do
                if child:IsA("Model") and child:GetAttribute("MountId") then
                    local mid = tostring(child:GetAttribute("MountId"))
                    local isMine = other == player
                    if (isMine and CONFIG.ShowOwned) or (not isMine and CONFIG.ShowOtherMounts) then
                        local info
                        local data = ownedByMountId[mid]
                        if isMine and data then
                            info = classifyOwnedData(data)
                            info.name = data.name or child.Name
                        else
                            info = classifyFromAttributes(child:GetAttributes())
                            info.name = child.Name
                        end
                        if includeBelowMin or info.index >= minIndex or isMine then
                            out[#out + 1] = {
                                model = child, kind = isMine and "owned" or "other",
                                info = info, height = modelHeight(child),
                            }
                        end
                    end
                end
            end
        end
    end
    return out
end

local function rescan(includeBelowMin)
    if (os.clock() - lastOwnedRefresh) >= CONFIG.OwnedRefreshInterval then
        lastOwnedRefresh = os.clock()
        refreshOwned()
    end
    entries = collectEntries(includeBelowMin or false)

    local alive = {}
    for _, e in ipairs(entries) do alive[e.model] = true end
    local stale = {}
    for model in pairs(setsByModel) do
        if not alive[model] then table.insert(stale, model) end
    end
    for _, model in ipairs(stale) do removeSet(model) end
end

-- ============ TELEPORT ============ --
local function tpToEntry(entry)
    local char = player.Character
    local root = char and char:FindFirstChild("HumanoidRootPart")
    local hum = char and char:FindFirstChildOfClass("Humanoid")
    if not root or not hum or hum.Health <= 0 then
        print("[SunlitESP] TP failed: no living character")
        return false
    end
    local ok, pivot = pcall(function() return entry.model:GetPivot() end)
    if not ok or not pivot then
        print("[SunlitESP] TP failed: horse model gone")
        return false
    end
    local target = pivot.Position
    local away = root.Position - target
    away = Vector3.new(away.X, 0, away.Z)
    local dir = away.Magnitude > 0.1 and away.Unit or root.CFrame.LookVector
    local dest = target - dir * 7 + Vector3.new(0, 3.5, 0)
    root.CFrame = CFrame.lookAt(dest, Vector3.new(target.X, dest.Y, target.Z))
    print(string.format("[SunlitESP] TP -> %s (%s) %s", entry.kind,
        tostring(entry.info.id), tostring(entry.info.name or entry.model.Name)))
    return true
end

local function pickEntry(bestMode)
    rescan(false)
    local best, bestDist = nil, math.huge
    for _, e in ipairs(entries) do
        local ok, pivot = pcall(function() return e.model:GetPivot() end)
        if ok and pivot then
            local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart")
            local dist = root and (pivot.Position - root.Position).Magnitude or math.huge
            e._dist = dist
            if bestMode == "best" then
                if not best or e.info.index > best.info.index
                    or (e.info.index == best.info.index and dist < bestDist) then
                    best, bestDist = e, dist
                end
            else
                if dist < bestDist then best, bestDist = e, dist end
            end
        end
    end
    return best
end

-- ============ RENDER ============ --
local function project(camera, position)
    local point, onScreen = camera:WorldToViewportPoint(position)
    if not onScreen or point.Z <= 0 then return nil end
    return Vector2.new(point.X, point.Y)
end

trackConn(RunService.RenderStepped:Connect(function()
    if not Runtime.alive then return end
    local camera = workspace.CurrentCamera
    if not camera or not CONFIG.Enabled then return end

    for _, entry in ipairs(entries) do
        local s = setsByModel[entry.model]
        if not s or not entry.model.Parent then
            if s then hideSet(s) end
        else
            local ok, pivot = pcall(function() return entry.model:GetPivot() end)
            local camPos = camera.CFrame.Position
            if not ok or not pivot or (pivot.Position - camPos).Magnitude > CONFIG.MaxDistance then
                hideSet(s)
            else
                local center = project(camera, pivot.Position)
                local top = project(camera, pivot.Position + Vector3.new(0, entry.height * 0.5, 0))
                local bottom = project(camera, pivot.Position - Vector3.new(0, entry.height * 0.5, 0))
                if not center or not top or not bottom then
                    hideSet(s)
                else
                    local h = math.abs(bottom.Y - top.Y)
                    local w = math.max(h * 0.9, 6)
                    local x = top.X - w / 2
                    local y = math.min(top.Y, bottom.Y)
                    local dist = (pivot.Position - camPos).Magnitude

                    if h >= 8 then
                        s.box.Visible = true
                        s.box.Color = entry.info.color
                        s.box.Thickness = 2
                        s.box.Position = Vector2.new(x, y)
                        s.box.Size = Vector2.new(w, h)
                        s.box.Filled = false
                    else
                        s.box.Visible = false
                    end

                    local labelX = center.X
                    s.rarity.Visible = true
                    s.rarity.Text = entry.info.id .. (entry.info.albino and " ALBINO" or "")
                    s.rarity.Size = 15
                    s.rarity.Center = true
                    s.rarity.Color = entry.info.color
                    s.rarity.Position = Vector2.new(labelX, y - 34)

                    local second = entry.info.name or (tostring(entry.info.breed) .. " " .. tostring(entry.info.coat))
                    s.info.Visible = true
                    s.info.Text = second
                    s.info.Size = 12
                    s.info.Center = true
                    s.info.Color = Color3.new(0.92, 0.92, 0.92)
                    s.info.Position = Vector2.new(labelX, y - 18)

                    s.dist.Visible = true
                    s.dist.Text = string.format("[%s] %d studs", entry.kind, math.floor(dist))
                    s.dist.Size = 12
                    s.dist.Center = true
                    s.dist.Color = Color3.new(0.85, 0.85, 0.85)
                    s.dist.Position = Vector2.new(labelX, y + h + 2)
                end
            end
        end
    end
end))

trackConn(UserInputService.InputBegan:Connect(function(input, gameProcessed)
    if gameProcessed then return end
    if input.KeyCode == CONFIG.ToggleKey then
        CONFIG.Enabled = not CONFIG.Enabled
        if not CONFIG.Enabled then hideAll() end
        print("[SunlitESP] ESP " .. (CONFIG.Enabled and "ON" or "OFF"))
    elseif input.KeyCode == CONFIG.TpNearestKey then
        local best = pickEntry("nearest")
        if best then tpToEntry(best) else print("[SunlitESP] TP: no qualifying horse in scan") end
    elseif input.KeyCode == CONFIG.TpBestKey then
        local best = pickEntry("best")
        if best then tpToEntry(best) else print("[SunlitESP] TP: no qualifying horse in scan") end
    end
end))

-- ============ SHUTDOWN / API ============ --
local function shutdown()
    if not Runtime.alive then return end
    Runtime.alive = false
    if Runtime.scanThread then pcall(function() task.cancel(Runtime.scanThread) end) end
    for _, conn in ipairs(Runtime.connections) do pcall(function() conn:Disconnect() end) end
    Runtime.connections = {}
    local models = {}
    for model in pairs(setsByModel) do table.insert(models, model) end
    for _, model in ipairs(models) do removeSet(model) end
    if G.SunlitESP and G.SunlitESP.shutdown == shutdown then G.SunlitESP = nil end
    if G.__SunlitESPShutdown == shutdown then G.__SunlitESPShutdown = nil end
end

local API = {
    config = CONFIG,
    shutdown = shutdown,
    toggle = function()
        CONFIG.Enabled = not CONFIG.Enabled
        if not CONFIG.Enabled then hideAll() end
        return CONFIG.Enabled
    end,
    list = function()
        rescan(true)
        local rows = {}
        for _, e in ipairs(entries) do
            local ok, pivot = pcall(function() return e.model:GetPivot() end)
            local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart")
            local dist = (ok and root) and math.floor((pivot.Position - root.Position).Magnitude) or -1
            rows[#rows + 1] = {
                index = e.info.index,
                text = string.format("%s %-10s %-4s %-16s %-12s dist=%d", e.kind,
                    tostring(e.info.id), "", tostring(e.info.name or (tostring(e.info.breed) .. "/" .. tostring(e.info.coat))),
                    tostring(e.info.breed), dist),
            }
        end
        table.sort(rows, function(a, b) return a.index > b.index end)
        for _, r in ipairs(rows) do print("[SunlitESP] " .. r.text) end
        print(string.format("[SunlitESP] %d horses tracked (all rarities)", #rows))
        return #rows
    end,
    tpNearest = function()
        local best = pickEntry("nearest")
        return best and tpToEntry(best) or false
    end,
    tpBest = function()
        local best = pickEntry("best")
        return best and tpToEntry(best) or false
    end,
    stats = function()
        local wild, owned, other = 0, 0, 0
        for _, e in ipairs(entries) do
            if e.kind == "wild" then wild = wild + 1
            elseif e.kind == "owned" then owned = owned + 1
            else other = other + 1 end
        end
        return string.format("enabled=%s tracked wild=%d owned=%d other=%d minRarity=%s",
            tostring(CONFIG.Enabled), wild, owned, other, CONFIG.MinRarity)
    end,
}

G.__SunlitESPShutdown = shutdown
G.SunlitESP = API

Runtime.scanThread = task.spawn(function()
    while Runtime.alive do
        pcall(function() rescan(false) end)
        task.wait(CONFIG.ScanInterval)
    end
end)
pcall(function() rescan(false) end)

print("[SunlitESP] loaded - F6 toggle | F7 TP nearest | F8 TP best | getgenv().SunlitESP.list()")

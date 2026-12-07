--=====================================================================
--  PinkEmotes v4 - one panel for emotes, animations and R15 slots
--
--  5 palettes - 71,368 emotes - 2,853 animation bundles - 8 custom slots
--  Recycling tile pool: instance count is fixed, scrolling the whole
--  database costs nothing extra.
--
--  Keys:  RightControl   open / close
--         /              focus search
--         Escape         release search
--
--  Left click a tile        play emote / apply full animation bundle
--  Right click a tile       favorite
--  Slots tab -> click row   pick a slot, then click any animation to bind
--  Slots tab -> x           revert that slot to the original animation
--=====================================================================
local Players    = game:GetService("Players")
local UIS        = game:GetService("UserInputService")
local HttpService= game:GetService("HttpService")
local CoreGui    = game:GetService("CoreGui")
local InsertService = game:GetService("InsertService")

local LP = Players.LocalPlayer

local EMOTE_URL = "https://raw.githubusercontent.com/PinkWards/emote-sniper/refs/heads/main/EmoteSniper.json"
local ANIM_URL  = "https://raw.githubusercontent.com/PinkWards/emote-sniper/refs/heads/main/AnimationSniper.json"
local CONFIG_FILE = "PinkEmotesV4.json"

local ANIM_SLOT_NAMES = {"idle", "walk", "run", "jump", "fall", "climb", "swim", "swimidle"}

-- ===================================================================
--  PALETTES
-- ===================================================================
local THEMES = {
    pink = {
        name   = "Neon Pink",
        panel  = Color3.fromRGB(16, 14, 23),
        header = Color3.fromRGB(26, 22, 38),
        tile   = Color3.fromRGB(33, 28, 48),
        tileOn = Color3.fromRGB(58, 30, 46),
        stroke = Color3.fromRGB(48, 42, 68),
        accent = Color3.fromRGB(255, 79, 163),
        text   = Color3.fromRGB(240, 236, 250),
        dim    = Color3.fromRGB(140, 132, 168),
        star   = Color3.fromRGB(255, 206, 79),
    },
    uv = {
        name   = "Ultraviolet",
        panel  = Color3.fromRGB(14, 12, 26),
        header = Color3.fromRGB(23, 20, 40),
        tile   = Color3.fromRGB(30, 26, 52),
        tileOn = Color3.fromRGB(44, 32, 70),
        stroke = Color3.fromRGB(46, 40, 78),
        accent = Color3.fromRGB(139, 92, 246),
        text   = Color3.fromRGB(236, 234, 252),
        dim    = Color3.fromRGB(150, 142, 184),
        star   = Color3.fromRGB(120, 200, 255),
    },
    ember = {
        name   = "Ember",
        panel  = Color3.fromRGB(22, 14, 11),
        header = Color3.fromRGB(34, 22, 17),
        tile   = Color3.fromRGB(44, 28, 21),
        tileOn = Color3.fromRGB(64, 34, 24),
        stroke = Color3.fromRGB(66, 42, 32),
        accent = Color3.fromRGB(255, 122, 69),
        text   = Color3.fromRGB(252, 240, 232),
        dim    = Color3.fromRGB(176, 142, 124),
        star   = Color3.fromRGB(255, 205, 120),
    },
    mint = {
        name   = "Toxic Mint",
        panel  = Color3.fromRGB(8, 20, 18),
        header = Color3.fromRGB(14, 32, 28),
        tile   = Color3.fromRGB(18, 42, 36),
        tileOn = Color3.fromRGB(20, 58, 46),
        stroke = Color3.fromRGB(28, 66, 56),
        accent = Color3.fromRGB(46, 230, 168),
        text   = Color3.fromRGB(226, 252, 244),
        dim    = Color3.fromRGB(120, 170, 156),
        star   = Color3.fromRGB(255, 224, 130),
    },
    ice = {
        name   = "Ice",
        panel  = Color3.fromRGB(9, 16, 24),
        header = Color3.fromRGB(15, 26, 38),
        tile   = Color3.fromRGB(20, 34, 48),
        tileOn = Color3.fromRGB(26, 46, 64),
        stroke = Color3.fromRGB(32, 54, 74),
        accent = Color3.fromRGB(91, 200, 255),
        text   = Color3.fromRGB(230, 244, 252),
        dim    = Color3.fromRGB(126, 158, 180),
        star   = Color3.fromRGB(255, 214, 110),
    },
}

local THEME_ORDER = {"pink", "uv", "ember", "mint", "ice"}

-- ===================================================================
--  CONFIG / STATE
-- ===================================================================
local CONFIG = {
    TOGGLE_KEY = Enum.KeyCode.RightControl,
    PANEL_W    = 680,
    PANEL_H    = 440,
    TILE       = 32,
    GAP        = 4,
    PAD        = 8,
    EXTRA_ROWS = 4,       -- rows kept alive beyond the visible window
    PREWARM    = 220,     -- tiles built up front so the first scroll is smooth
}

local State = {
    open        = false,
    theme       = "mint",
    tab         = "emotes",   -- emotes | anims | slots
    query       = "",
    pendingSlot = nil,
    emotes      = {},
    anims       = {},
    view        = {},
    viewMode    = nil,
    currentId   = nil,
    applying    = false,
    dragging    = false,
    config = {
        AutoReapply = false,
        CustomAnimSlots = {},   -- [slot] = {id = number, name = string}
        LastAnim = nil,
        FavEmotes = {},
        FavAnims = {},
    },
}

local theme = THEMES[State.theme]
local UI = {}
local themed = {}          -- {inst, prop, key}
local pool = {}            -- recycled tiles
local conns = {}
local originalAnimData = nil

-- ===================================================================
--  UTIL
-- ===================================================================
local function connect(signal, fn)
    local c = signal:Connect(fn)
    conns[#conns + 1] = c
    return c
end

local function corner(inst, px)
    local c = Instance.new("UICorner")
    c.CornerRadius = UDim.new(0, px)
    c.Parent = inst
    return c
end

local function pack(inst, prop, key)
    themed[#themed + 1] = {inst = inst, prop = prop, key = key}
    inst[prop] = theme[key]
    return inst
end

local refreshSlots          -- forward
local layoutTiles           -- forward

local function applyTheme(key)
    if not THEMES[key] then key = "pink" end
    State.theme = key
    theme = THEMES[key]

    for _, t in ipairs(themed) do
        if t.inst and t.inst.Parent then
            pcall(function() t.inst[t.prop] = theme[t.key] end)
        else
            t.inst = nil
        end
    end

    if UI.border then UI.border.Color = theme.accent end
    if refreshSlots then refreshSlots() end
    if layoutTiles then layoutTiles() end
end

-- file io that degrades to memory when the executor has no filesystem
local function canWrite()
    return type(writefile) == "function" and type(isfile) == "function"
end

local function saveConfig()
    if not canWrite() then return end
    local favE, favA = {}, {}
    for id in pairs(State.config.FavEmotes) do favE[#favE + 1] = id end
    for id in pairs(State.config.FavAnims) do favA[#favA + 1] = id end

    local blob = {
        theme       = State.theme,
        autoReapply = State.config.AutoReapply,
        customSlots = State.config.CustomAnimSlots,
        lastAnim    = State.config.LastAnim,
        favEmotes   = favE,
        favAnims    = favA,
    }
    pcall(function() writefile(CONFIG_FILE, HttpService:JSONEncode(blob)) end)
end

local function loadConfig()
    if not canWrite() or not isfile(CONFIG_FILE) then return end
    local ok, data = pcall(function() return HttpService:JSONDecode(readfile(CONFIG_FILE)) end)
    if not ok or type(data) ~= "table" then return end

    local function collect(source)
        local set = {}
        if type(source) == "table" then
            for _, id in ipairs(source) do set[tostring(id)] = true end
        end
        return set
    end

    State.config.FavEmotes = collect(data.favEmotes)
    State.config.FavAnims  = collect(data.favAnims)

    if type(data.customSlots) == "table" then
        State.config.CustomAnimSlots = data.customSlots
    end
    if type(data.lastAnim) == "table" and data.lastAnim.id then
        State.config.LastAnim = data.lastAnim
        pcall(function() getgenv().lastAnim = data.lastAnim end)
    end
    State.config.AutoReapply = data.autoReapply == true
    if type(data.theme) == "string" and THEMES[data.theme] then
        State.theme = data.theme
        theme = THEMES[data.theme]
    end
end

-- ===================================================================
--  CHARACTER PRIMITIVES  (same approach as the wheel version)
-- ===================================================================
local function getChar()
    local char = LP.Character
    if not char then return nil, nil end
    return char, char:FindFirstChildOfClass("Humanoid")
end

local function freezeCharacter()
    local char = LP.Character
    if not char then return end
    local hum = char:FindFirstChildOfClass("Humanoid")
    if hum then hum.PlatformStand = true end
    task.spawn(function()
        for _, part in ipairs(char:GetDescendants()) do
            if part:IsA("BasePart") and not part.Anchored then part.Anchored = true end
        end
    end)
end

local function unfreezeCharacter()
    local char = LP.Character
    if not char then return end
    local hum = char:FindFirstChildOfClass("Humanoid")
    if hum then hum.PlatformStand = false end
    task.spawn(function()
        for _, part in ipairs(char:GetDescendants()) do
            if part:IsA("BasePart") and part.Anchored then part.Anchored = false end
        end
    end)
end

local function stopAllTracks()
    local _, hum = getChar()
    if not hum then return end
    pcall(function()
        for _, track in ipairs(hum:GetPlayingAnimationTracks()) do track:Stop(0) end
    end)
end

-- ===================================================================
--  EMOTE PLAYBACK
-- ===================================================================
local loadedTracks = {}
local currentLoadId = 0

local function stopCurrentEmote()
    currentLoadId = currentLoadId + 1
    for i = #loadedTracks, 1, -1 do
        local track = loadedTracks[i]
        pcall(function() track:Stop(0); track:Destroy() end)
        loadedTracks[i] = nil
    end
end

local function playEmote(id)
    local _, hum = getChar()
    if not hum then return false, "no character" end

    stopCurrentEmote()
    currentLoadId = currentLoadId + 1
    local myLoadId = currentLoadId

    local animator = hum:FindFirstChildOfClass("Animator")
    if not animator then
        animator = Instance.new("Animator")
        animator.Parent = hum
    end

    pcall(function()
        for _, track in ipairs(animator:GetPlayingAnimationTracks()) do
            if track.Priority == Enum.AnimationPriority.Action then track:Stop(0) end
        end
    end)

    local anim = Instance.new("Animation")
    anim.AnimationId = "rbxassetid://" .. tostring(id)
    local ok, track = pcall(function() return animator:LoadAnimation(anim) end)
    anim:Destroy()

    if myLoadId ~= currentLoadId then
        if ok and track then pcall(function() track:Stop(0); track:Destroy() end) end
        return false, "superseded"
    end
    if not ok or not track then return false, "asset refused" end

    track.Priority = Enum.AnimationPriority.Action
    track.Looped = true
    local played = pcall(function() track:Play(0.1) end)
    if not played then
        pcall(function() track:Stop(0); track:Destroy() end)
        return false, "playback refused"
    end

    loadedTracks[#loadedTracks + 1] = track
    return true
end

-- ===================================================================
--  ANIMATION BUNDLES
-- ===================================================================
local validSlotLookup = {}
for _, name in ipairs(ANIM_SLOT_NAMES) do validSlotLookup[name:lower()] = name end

local function captureOriginalAnims()
    local char = LP.Character
    if not char or originalAnimData then return end
    local animate = char:FindFirstChild("Animate")
    if not animate then return end

    originalAnimData = {}
    for _, child in ipairs(animate:GetChildren()) do
        local slotName = validSlotLookup[child.Name:lower()]
        if slotName then
            originalAnimData[slotName] = {}
            for _, anim in ipairs(child:GetChildren()) do
                if anim:IsA("Animation") then
                    local weight = 1
                    local wObj = anim:FindFirstChild("Weight")
                    if wObj and wObj:IsA("NumberValue") then weight = wObj.Value end
                    table.insert(originalAnimData[slotName], {
                        id = anim.AnimationId, name = anim.Name, weight = weight,
                    })
                end
            end
        end
    end
end

local function loadAssetObjects(assetId)
    local ok, objs = pcall(function() return game:GetObjects("rbxassetid://" .. tostring(assetId)) end)
    if ok and objs and #objs > 0 then return objs end

    ok, objs = pcall(function()
        return { InsertService:LoadAsset(tonumber(assetId)) }
    end)
    if ok and objs and #objs > 0 then return objs end
    return nil
end

local function extractAnimDataFromObject(obj)
    local result = {}

    local function scanContainer(parent)
        for _, child in ipairs(parent:GetChildren()) do
            local slotName = validSlotLookup[child.Name:lower()]
            if slotName then
                result[slotName] = result[slotName] or {}
                for _, anim in ipairs(child:GetChildren()) do
                    if anim:IsA("Animation") and anim.AnimationId ~= "" then
                        local weight = 1
                        local wObj = anim:FindFirstChild("Weight")
                        if wObj and wObj:IsA("NumberValue") then weight = wObj.Value end
                        table.insert(result[slotName], {
                            id = anim.AnimationId, name = anim.Name, weight = weight,
                        })
                    end
                end
            elseif not child:IsA("Animation") and #child:GetChildren() > 0 then
                scanContainer(child)
            end
        end
    end

    scanContainer(obj)
    return result
end

local function setSlotAnimations(animate, slotName, anims)
    local folder = nil
    for _, child in ipairs(animate:GetChildren()) do
        if child.Name:lower() == slotName:lower() then folder = child; break end
    end
    if not folder then return 0 end

    local existing = {}
    for _, child in ipairs(folder:GetChildren()) do
        if child:IsA("Animation") then existing[#existing + 1] = child end
    end

    local applied = 0
    for i, aData in ipairs(anims) do
        if i <= #existing then
            existing[i].AnimationId = aData.id
            local wObj = existing[i]:FindFirstChild("Weight")
            if wObj and wObj:IsA("NumberValue") then
                wObj.Value = aData.weight
            elseif aData.weight ~= 1 then
                local w = Instance.new("NumberValue")
                w.Name = "Weight"; w.Value = aData.weight; w.Parent = existing[i]
            end
        else
            local newAnim = Instance.new("Animation")
            newAnim.Name = aData.name or slotName
            newAnim.AnimationId = aData.id
            if aData.weight ~= 1 then
                local w = Instance.new("NumberValue")
                w.Name = "Weight"; w.Value = aData.weight; w.Parent = newAnim
            end
            newAnim.Parent = folder
        end
        applied = applied + 1
    end

    return applied
end

local function applySlotWithFreeze(animate, slotName, anims)
    local char, hum = getChar()
    if not char or not hum then return 0 end

    freezeCharacter()
    task.wait(0.1)
    stopAllTracks()

    local applied = setSlotAnimations(animate, slotName, anims)
    hum:ChangeState(Enum.HumanoidStateType.Freefall)
    task.wait(0.1)
    unfreezeCharacter()
    return applied
end

local function applyAllSlotsWithFreeze(animate, allAnimData)
    local char, hum = getChar()
    if not char or not hum then return 0 end

    freezeCharacter()
    task.wait(0.1)
    stopAllTracks()

    local total = 0
    for slotName, anims in pairs(allAnimData) do
        total = total + setSlotAnimations(animate, slotName, anims)
    end

    hum:ChangeState(Enum.HumanoidStateType.Freefall)
    task.wait(0.1)
    unfreezeCharacter()
    return total
end

local function revertSlot(slotName)
    local char = LP.Character
    if not char or not originalAnimData or not originalAnimData[slotName] then return false end
    local animate = char:FindFirstChild("Animate")
    if not animate then return false end

    local folder = nil
    for _, child in ipairs(animate:GetChildren()) do
        if child.Name:lower() == slotName:lower() then folder = child; break end
    end
    if not folder then return false end

    local existing = {}
    for _, child in ipairs(folder:GetChildren()) do
        if child:IsA("Animation") then existing[#existing + 1] = child end
    end

    local orig = originalAnimData[slotName]
    for i, aData in ipairs(orig) do
        if existing[i] then
            existing[i].AnimationId = aData.id
            local wObj = existing[i]:FindFirstChild("Weight")
            if wObj and wObj:IsA("NumberValue") then wObj.Value = aData.weight end
        end
    end
    for i = #orig + 1, #existing do
        pcall(function() existing[i]:Destroy() end)
    end
    return true
end

-- bundledItems is { key = { assetId, ... } }; flatten every entry
local function collectBundled(bundled, callback)
    for _, assetIds in pairs(bundled) do
        if type(assetIds) == "table" then
            for _, assetId in pairs(assetIds) do
                local loopOk = callback(assetId)
                if loopOk == false then return end
            end
        else
            if callback(assetIds) == false then return end
        end
    end
end

local function extractSlotAnims(bundled, slotName)
    local found = nil
    collectBundled(bundled, function(assetId)
        local objs = loadAssetObjects(assetId)
        if objs then
            for _, obj in ipairs(objs) do
                local extracted = extractAnimDataFromObject(obj)
                for sn, anims in pairs(extracted) do
                    if sn:lower() == slotName:lower() and #anims > 0 and not found then
                        found = anims
                    end
                end
                pcall(function() obj:Destroy() end)
            end
        end
    end)
    return found
end

local function extractAllAnims(bundled)
    local all = {}
    collectBundled(bundled, function(assetId)
        local objs = loadAssetObjects(assetId)
        if objs then
            for _, obj in ipairs(objs) do
                local extracted = extractAnimDataFromObject(obj)
                for sn, anims in pairs(extracted) do
                    if not all[sn] or #all[sn] == 0 then all[sn] = anims end
                end
                pcall(function() obj:Destroy() end)
            end
        end
    end)
    return all
end

local function resolveBundled(item)
    if type(item.bundledItems) == "table" and next(item.bundledItems) then
        return item.bundledItems
    end
    for _, a in ipairs(State.anims) do
        if tostring(a.id) == tostring(item.id) and a.bundledItems then return a.bundledItems end
    end
    return nil
end

local function setStatus(text)
    if UI.status then UI.status.Text = tostring(text) end
end

local applyFullBundle   -- forward, used by the tile click handler

local function bindSlot(slotName, item)
    if State.applying then setStatus("busy - finish the current apply first"); return end
    local bundled = resolveBundled(item)
    if not bundled then setStatus("no animation data for " .. tostring(item.name)); return end

    State.applying = true
    setStatus("binding " .. slotName .. "...")

    task.spawn(function()
        local char = LP.Character
        local animate = char and char:FindFirstChild("Animate")
        if not animate then
            State.applying = false
            setStatus("no Animate folder - respawn and retry")
            return
        end

        captureOriginalAnims()
        local anims = extractSlotAnims(bundled, slotName)
        if not anims then
            State.applying = false
            setStatus("bundle has no " .. slotName .. " animation")
            return
        end

        local applied = applySlotWithFreeze(animate, slotName, anims)
        State.applying = false

        if applied > 0 then
            State.config.CustomAnimSlots[slotName] = {id = item.id, name = item.name}
            saveConfig()
            refreshSlots()
            if State.tab ~= "slots" then
                State.tab = "slots"
                if UI.setTab then UI.setTab("slots") end
            end
            setStatus(slotName .. " <- " .. tostring(item.name))
        else
            setStatus("apply failed for " .. slotName)
        end
    end)
end

function applyFullBundle(item)
    if State.applying then setStatus("busy - finish the current apply first"); return end
    local bundled = resolveBundled(item)
    if not bundled then setStatus("no animation data for " .. tostring(item.name)); return end

    State.applying = true
    setStatus("loading " .. tostring(item.name) .. "...")

    task.spawn(function()
        local char = LP.Character
        local animate = char and char:FindFirstChild("Animate")
        if not animate then
            State.applying = false
            setStatus("no Animate folder - respawn and retry")
            return
        end

        captureOriginalAnims()
        local all = extractAllAnims(bundled)
        local total = applyAllSlotsWithFreeze(animate, all)
        State.applying = false

        State.config.LastAnim = {id = item.id, name = item.name}
        pcall(function() getgenv().lastAnim = State.config.LastAnim end)
        saveConfig()

        setStatus(("%s applied - %d slots"):format(tostring(item.name), total))
    end)
end

local function applyAllCustomSlots()
    local slots = State.config.CustomAnimSlots
    if not next(slots) then return 0 end

    local char = LP.Character
    local animate = char and char:FindFirstChild("Animate")
    if not animate then return 0 end

    captureOriginalAnims()

    local all = {}
    local applied = 0
    for slotName, info in pairs(slots) do
        if type(info) == "table" and info.id then
            local bundled = resolveBundled({id = info.id})
            if bundled then
                local anims = extractSlotAnims(bundled, slotName)
                if anims then
                    all[slotName] = anims
                end
            end
        end
    end

    if not next(all) then return 0 end
    applied = applyAllSlotsWithFreeze(animate, all)
    return applied
end

local function reapplyAfterSpawn()
    if State.applying then return end
    State.applying = true

    -- Animate does not exist on the first frame after a respawn
    for _ = 1, 40 do
        local char = LP.Character
        if char and char:FindFirstChild("Animate") and char:FindFirstChildOfClass("Humanoid") then break end
        task.wait(0.1)
    end
    task.wait(0.4)

    originalAnimData = nil
    captureOriginalAnims()

    if next(State.config.CustomAnimSlots) then
        local applied = applyAllCustomSlots()
        setStatus(("re-applied %d custom slots"):format(applied))
    elseif State.config.LastAnim then
        State.applying = false
        applyFullBundle(State.config.LastAnim)
        return
    end

    State.applying = false
end

-- ===================================================================
--  DATA
-- ===================================================================
local function favSet()
    return State.tab == "anims" and State.config.FavAnims or State.config.FavEmotes
end

local function rebuildView()
    local src = State.tab == "anims" and State.anims or State.emotes
    local favs = favSet()
    local q = State.query:lower()
    local out = {}

    for _, item in ipairs(src) do
        local idText = tostring(item.id)
        if q == "" or item.name:lower():find(q, 1, true) or idText:find(q, 1, true) then
            out[#out + 1] = item
        end
    end

    table.sort(out, function(a, b)
        local fa = favs[tostring(a.id)] and 0 or 1
        local fb = favs[tostring(b.id)] and 0 or 1
        if fa ~= fb then return fa < fb end
        return a.id < b.id
    end)

    State.view = out
    State.viewMode = State.tab
end

local function fetchList(url, label, callback)
    task.spawn(function()
        setStatus("fetching " .. label .. "...")
        local ok, body = pcall(function() return HttpService:JSONDecode(game:HttpGet(url)) end)
        if not ok or not body then
            setStatus("fetch failed - " .. label)
            return
        end

        local raw = body.data or body
        local list = {}
        for i = 1, #raw do
            local item = raw[i]
            local id = tonumber(item.id)
            if id and id > 0 then
                list[#list + 1] = {
                    id = id,
                    name = item.name or (label .. " " .. id),
                    bundledItems = item.bundledItems,
                }
            end
        end

        callback(list)
        setStatus(("%s loaded - %d entries"):format(label, #list))
    end)
end

local function currentSource()
    return State.tab == "anims" and State.anims or State.emotes
end

-- ===================================================================
--  TILE POOL
-- ===================================================================
local onTileClick         -- forward
local onTileRightClick    -- forward

local function makeTile()
    local frame = Instance.new("TextButton")
    frame.Name = "Tile"
    frame.AutoButtonColor = false
    frame.Text = ""
    frame.BorderSizePixel = 0
    frame.Size = UDim2.fromOffset(CONFIG.TILE, CONFIG.TILE)
    frame.BackgroundColor3 = theme.tile
    frame.ClipsDescendants = true
    frame.Parent = UI.scroll
    corner(frame, 6)

    local label = Instance.new("TextLabel")
    label.BackgroundTransparency = 1
    label.Size = UDim2.fromScale(1, 1)
    label.Font = Enum.Font.GothamBold
    label.TextSize = 11
    label.Text = ""
    label.Parent = frame
    pack(label, "TextColor3", "text")

    local star = Instance.new("TextLabel")
    star.BackgroundTransparency = 1
    star.Size = UDim2.fromOffset(10, 10)
    star.Position = UDim2.new(1, -11, 0, 0)
    star.Font = Enum.Font.GothamBold
    star.TextSize = 8
    star.Text = "*"
    star.TextTransparency = 1
    star.Parent = frame
    pack(star, "TextColor3", "star")

    local tile = {frame = frame, label = label, star = star, data = nil, index = 0}

    connect(frame.MouseButton1Click, function()
        if tile.data then onTileClick(tile) end
    end)
    connect(frame.MouseButton2Click, function()
        if tile.data then onTileRightClick(tile) end
    end)

    return tile
end

local function poolSize()
    return #pool
end

local function ensurePool(count)
    while #pool < count do
        local tile = makeTile()
        pool[#pool + 1] = tile
        tile.frame.Visible = false
    end
end

function layoutTiles()
    if not UI.scroll or State.tab == "slots" then return end

    local canvasW = UI.scroll.AbsoluteSize.X - CONFIG.PAD * 2
    if canvasW <= 0 then return end

    local step = CONFIG.TILE + CONFIG.GAP
    local cols = math.max(1, math.floor((canvasW + CONFIG.GAP) / step))
    UI.cols = cols

    local count = #State.view
    local rows = math.ceil(count / cols)
    local totalH = CONFIG.PAD * 2 + rows * step
    UI.scroll.CanvasSize = UDim2.fromOffset(0, math.max(totalH, UI.scroll.AbsoluteSize.Y))

    local scrollY = math.max(0, UI.scroll.CanvasPosition.Y)
    local startRow = math.max(0, math.floor((scrollY - CONFIG.PAD) / step))
    local visibleRows = math.ceil(UI.scroll.AbsoluteSize.Y / step) + 1
    local needRows = visibleRows + CONFIG.EXTRA_ROWS
    local need = needRows * cols
    local first = startRow * cols + 1

    ensurePool(math.min(need, math.max(count, 1)))

    for i = 1, need do
        local index = first + i - 1
        local item = State.view[index]
        local tile = pool[i]
        if not tile then break end

        if item then
            local col = (i - 1) % cols
            local row = math.floor((i - 1) / cols)
            local isCurrent = State.currentId ~= nil and tostring(State.currentId) == tostring(item.id)
            local fav = favSet()[tostring(item.id)]

            tile.frame.Visible = true
            tile.frame.Position = UDim2.fromOffset(
                CONFIG.PAD + col * step,
                CONFIG.PAD + (startRow + row) * step
            )
            tile.frame.BackgroundColor3 = isCurrent and theme.tileOn or theme.tile
            tile.label.Text = string.upper(string.sub(item.name, 1, 2))
            tile.star.TextTransparency = fav and 0 or 1
            tile.data = item
            tile.index = index
        else
            tile.frame.Visible = false
            tile.data = nil
        end
    end

    for i = need + 1, #pool do
        pool[i].frame.Visible = false
        pool[i].data = nil
    end
end

-- numeric helper (kept separate so the count stays readable)
local function formatNumber(n)
    local s = tostring(math.floor(n))
    local out = s:reverse():gsub("(%d%d%d)", "%1,"):reverse()
    if out:sub(1, 1) == "," then out = out:sub(2) end
    return out
end

local function updateCount()
    if not UI.count then return end
    local src = currentSource()
    if #State.view == #src then
        UI.count.Text = formatNumber(#src)
    else
        UI.count.Text = ("%s of %s"):format(formatNumber(#State.view), formatNumber(#src))
    end
end

-- ===================================================================
--  SLOTS UI
-- ===================================================================
local slotRows = {}

function refreshSlots()
    for _, slotName in ipairs(ANIM_SLOT_NAMES) do
        local row = slotRows[slotName]
        if row then
            local info = State.config.CustomAnimSlots[slotName]
            local global = (State.config.LastAnim and State.config.LastAnim.name) or "-"
            row.value.Text = info and info.name or global
            row.value.TextColor3 = info and theme.text or theme.dim
            row.dot.BackgroundColor3 = info and theme.accent or theme.stroke
            row.revert.Visible = info ~= nil
            if State.pendingSlot == slotName then
                row.frame.BackgroundColor3 = theme.tileOn
            else
                row.frame.BackgroundColor3 = theme.tile
            end
        end
    end
end

local function buildSlots()
    local holder = Instance.new("Frame")
    holder.Name = "Slots"
    holder.Position = UDim2.fromOffset(0, UI.BODY_Y)
    holder.Size = UDim2.new(1, 0, 1, -(UI.BODY_Y + 26))
    holder.BackgroundTransparency = 1
    holder.Visible = false
    holder.Parent = UI.root
    UI.slots = holder

    local hint = Instance.new("TextLabel")
    hint.BackgroundTransparency = 1
    hint.Position = UDim2.fromOffset(10, 4)
    hint.Size = UDim2.new(1, -20, 0, 16)
    hint.Font = Enum.Font.Gotham
    hint.TextSize = 10
    hint.TextXAlignment = Enum.TextXAlignment.Left
    hint.Text = "click a slot, then pick any animation to bind it"
    hint.Parent = holder
    pack(hint, "TextColor3", "dim")

    local y = 22
    for _, slotName in ipairs(ANIM_SLOT_NAMES) do
        local row = Instance.new("TextButton")
        row.Name = slotName
        row.AutoButtonColor = false
        row.Text = ""
        row.BorderSizePixel = 0
        row.Position = UDim2.fromOffset(CONFIG.PAD, y)
        row.Size = UDim2.new(1, -CONFIG.PAD * 2, 0, 34)
        row.BackgroundColor3 = theme.tile
        row.Parent = holder
        corner(row, 7)

        local dot = Instance.new("Frame")
        dot.Size = UDim2.fromOffset(8, 8)
        dot.Position = UDim2.fromOffset(10, 13)
        dot.BackgroundColor3 = theme.stroke
        dot.Parent = row
        corner(dot, 4)

        local name = Instance.new("TextLabel")
        name.BackgroundTransparency = 1
        name.Position = UDim2.fromOffset(26, 0)
        name.Size = UDim2.fromOffset(96, 34)
        name.Font = Enum.Font.GothamBold
        name.TextSize = 11
        name.TextXAlignment = Enum.TextXAlignment.Left
        name.Text = string.upper(slotName)
        name.Parent = row
        pack(name, "TextColor3", "text")

        local value = Instance.new("TextLabel")
        value.BackgroundTransparency = 1
        value.Position = UDim2.fromOffset(126, 0)
        value.Size = UDim2.new(1, -170, 0, 34)
        value.Font = Enum.Font.Gotham
        value.TextSize = 11
        value.TextXAlignment = Enum.TextXAlignment.Left
        value.TextTruncate = Enum.TextTruncate.AtEnd
        value.Text = "-"
        value.Parent = row
        pack(value, "TextColor3", "text")

        local revert = Instance.new("TextButton")
        revert.Name = "Revert"
        revert.AutoButtonColor = false
        revert.Text = "x"
        revert.Font = Enum.Font.GothamBold
        revert.TextSize = 14
        revert.Size = UDim2.fromOffset(22, 22)
        revert.Position = UDim2.new(1, -28, 0, 6)
        revert.BackgroundColor3 = theme.header
        revert.BorderSizePixel = 0
        revert.Visible = false
        revert.Parent = row
        corner(revert, 6)
        pack(revert, "TextColor3", "dim")

        slotRows[slotName] = {frame = row, value = value, dot = dot, revert = revert}

        connect(row.MouseButton1Click, function()
            State.pendingSlot = slotName
            setStatus("pick an animation for " .. slotName)
            refreshSlots()
            if UI.setTab then UI.setTab("anims") end
        end)

        connect(revert.MouseButton1Click, function()
            State.config.CustomAnimSlots[slotName] = nil
            saveConfig()
            revertSlot(slotName)
            refreshSlots()
            setStatus(slotName .. " reverted")
        end)

        y = y + 38
    end
end

-- ===================================================================
--  TILE ACTIONS
-- ===================================================================
function onTileClick(tile)
    local item = tile.data
    if not item then return end

    State.currentId = item.id

    if State.tab == "anims" and State.pendingSlot then
        local slotName = State.pendingSlot
        State.pendingSlot = nil
        bindSlot(slotName, item)
        return
    end

    if State.tab == "anims" then
        applyFullBundle(item)
        layoutTiles()
        return
    end

    local ok, err = playEmote(item.id)
    if ok then
        setStatus("playing " .. tostring(item.name))
    else
        setStatus("could not play - " .. tostring(err))
    end
    layoutTiles()
end

function onTileRightClick(tile)
    local item = tile.data
    if not item then return end

    local key = tostring(item.id)
    local favs = favSet()
    favs[key] = not favs[key] or nil

    saveConfig()
    rebuildView()
    UI.scroll.CanvasPosition = Vector2.new(0, 0)
    layoutTiles()
    updateCount()
    setStatus(favs[key] and ("favorited " .. tostring(item.name)) or ("unfavorited " .. tostring(item.name)))
end

-- ===================================================================
--  GUI
-- ===================================================================
local function buildPanel()
    local gui = Instance.new("ScreenGui")
    gui.Name = "PinkEmotesV4"
    gui.ResetOnSpawn = false
    gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
    gui.DisplayOrder = 999
    gui.IgnoreGuiInset = true
    pcall(function() gui.Parent = CoreGui end)
    if not gui.Parent then gui.Parent = LP:WaitForChild("PlayerGui") end
    UI.gui = gui

    local root = Instance.new("Frame")
    root.Name = "Root"
    root.AnchorPoint = Vector2.new(0.5, 0.5)
    root.Position = UDim2.fromScale(0.5, 0.5)
    root.Size = UDim2.fromOffset(CONFIG.PANEL_W, CONFIG.PANEL_H)
    root.BorderSizePixel = 0
    root.ClipsDescendants = true
    root.Parent = gui
    corner(root, 12)
    pack(root, "BackgroundColor3", "panel")
    UI.root = root

    local stroke = Instance.new("UIStroke")
    stroke.Thickness = 1
    stroke.Transparency = 0.72
    stroke.Parent = root
    pack(stroke, "Color", "stroke")
    UI.border = stroke

    -- header -------------------------------------------------------
    local head = Instance.new("Frame")
    head.Name = "Header"
    head.Size = UDim2.new(1, 0, 0, 38)
    head.BorderSizePixel = 0
    head.Parent = root
    pack(head, "BackgroundColor3", "header")
    UI.header = head

    local close = Instance.new("TextButton")
    close.Name = "Close"
    close.AutoButtonColor = false
    close.Size = UDim2.fromOffset(26, 26)
    close.Position = UDim2.fromOffset(8, 6)
    close.BackgroundColor3 = theme.panel
    close.Text = "x"
    close.TextSize = 13
    close.Font = Enum.Font.GothamBold
    close.BorderSizePixel = 0
    close.Parent = head
    corner(close, 7)
    pack(close, "TextColor3", "dim")
    UI.close = close

    -- tab pills ----------------------------------------------------
    local tabsFrame = Instance.new("Frame")
    tabsFrame.Name = "Tabs"
    tabsFrame.BackgroundTransparency = 1
    tabsFrame.Position = UDim2.fromOffset(42, 5)
    tabsFrame.Size = UDim2.fromOffset(276, 28)
    tabsFrame.Parent = head
    UI.tabsFrame = tabsFrame

    UI.tabs = {}
    local tabDefs = {
        {key = "emotes", label = "Emotes"},
        {key = "anims",  label = "Animations"},
        {key = "slots",  label = "Slots"},
    }

    local function paintTabs()
        for key, btn in pairs(UI.tabs) do
            local active = State.tab == key
            btn.BackgroundColor3 = active and theme.tileOn or theme.header
            btn.TextColor3 = active and theme.accent or theme.dim
        end
    end

    local function setTab(key)
        if key ~= "anims" and State.pendingSlot then
            State.pendingSlot = nil
        end
        State.tab = key
        paintTabs()

        if UI.search then
            UI.search.PlaceholderText = key == "anims"
                and "Search animations - name or id"
                or "Search emotes - name or id"
        end

        UI.scroll.Visible = key ~= "slots"
        UI.slots.Visible = key == "slots"

        if key ~= "slots" then
            rebuildView()
            UI.scroll.CanvasPosition = Vector2.new(0, 0)
            layoutTiles()
            updateCount()
        else
            refreshSlots()
            setStatus("custom slots - click one to bind an animation")
        end
    end
    UI.setTab = setTab
    UI.paintTabs = paintTabs

    for i, def in ipairs(tabDefs) do
        local btn = Instance.new("TextButton")
        btn.Name = def.key
        btn.AutoButtonColor = false
        btn.Text = def.label
        btn.Font = Enum.Font.GothamMedium
        btn.TextSize = 11
        btn.BorderSizePixel = 0
        btn.Position = UDim2.fromOffset((i - 1) * 92, 0)
        btn.Size = UDim2.fromOffset(88, 28)
        btn.Parent = tabsFrame
        corner(btn, 7)
        UI.tabs[def.key] = btn
        connect(btn.MouseButton1Click, function() setTab(def.key) end)
    end

    -- palette dots -------------------------------------------------
    local dots = Instance.new("Frame")
    dots.Name = "Palettes"
    dots.BackgroundTransparency = 1
    dots.Size = UDim2.fromOffset(#THEME_ORDER * 22, 20)
    dots.Position = UDim2.new(1, -(#THEME_ORDER * 22) - 10, 0, 9)
    dots.Parent = head

    for i, key in ipairs(THEME_ORDER) do
        local dot = Instance.new("TextButton")
        dot.Name = key
        dot.AutoButtonColor = false
        dot.Text = ""
        dot.BorderSizePixel = 0
        dot.Size = UDim2.fromOffset(16, 16)
        dot.Position = UDim2.fromOffset((i - 1) * 22, 2)
        dot.BackgroundColor3 = THEMES[key].accent
        dot.Parent = dots
        corner(dot, 8)

        local ring = Instance.new("UIStroke")
        ring.Thickness = 2
        ring.Transparency = 1
        ring.Color = THEMES[key].accent
        ring.Parent = dot

        UI[key .. "Dot"] = ring

        connect(dot.MouseButton1Click, function()
            applyTheme(key)
            saveConfig()
            for _, k in ipairs(THEME_ORDER) do
                if UI[k .. "Dot"] then UI[k .. "Dot"].Transparency = (k == key) and 0.35 or 1 end
            end
        end)
    end

    -- search row ---------------------------------------------------
    local searchRow = Instance.new("Frame")
    searchRow.Name = "SearchRow"
    searchRow.Position = UDim2.fromOffset(0, 38)
    searchRow.Size = UDim2.new(1, 0, 0, 34)
    searchRow.BackgroundTransparency = 1
    searchRow.Parent = root

    local search = Instance.new("TextBox")
    search.Name = "Search"
    search.Position = UDim2.fromOffset(CONFIG.PAD, 4)
    search.Size = UDim2.new(1, -(CONFIG.PAD * 2 + 96), 0, 26)
    search.BackgroundColor3 = theme.header
    search.BorderSizePixel = 0
    search.Font = Enum.Font.Gotham
    search.TextSize = 12
    search.PlaceholderText = "Search emotes - name or id"
    search.Text = ""
    search.ClearTextOnFocus = false
    search.TextXAlignment = Enum.TextXAlignment.Left
    search.Parent = searchRow
    corner(search, 7)
    pack(search, "TextColor3", "text")
    pack(search, "PlaceholderColor3", "dim")
    UI.search = search

    local count = Instance.new("TextLabel")
    count.Name = "Count"
    count.BackgroundTransparency = 1
    count.Position = UDim2.new(1, -(CONFIG.PAD + 90), 0, 4)
    count.Size = UDim2.fromOffset(90, 26)
    count.Font = Enum.Font.Gotham
    count.TextSize = 10
    count.TextXAlignment = Enum.TextXAlignment.Right
    count.Text = "0"
    count.Parent = searchRow
    pack(count, "TextColor3", "dim")
    UI.count = count

    UI.BODY_Y = 72

    -- body ---------------------------------------------------------
    local scroll = Instance.new("ScrollingFrame")
    scroll.Name = "Scroll"
    scroll.Position = UDim2.fromOffset(0, UI.BODY_Y)
    scroll.Size = UDim2.new(1, 0, 1, -(UI.BODY_Y + 26))
    scroll.BackgroundTransparency = 1
    scroll.BorderSizePixel = 0
    scroll.ScrollBarThickness = 3
    scroll.ScrollBarImageTransparency = 0.5
    scroll.CanvasSize = UDim2.fromOffset(0, 0)
    scroll.ClipsDescendants = true
    scroll.ScrollingDirection = Enum.ScrollingDirection.Y
    scroll.Parent = root
    pack(scroll, "ScrollBarImageColor3", "stroke")
    UI.scroll = scroll

    -- footer -------------------------------------------------------
    local foot = Instance.new("Frame")
    foot.Name = "Footer"
    foot.Size = UDim2.new(1, 0, 0, 26)
    foot.Position = UDim2.new(0, 0, 1, -26)
    foot.BorderSizePixel = 0
    foot.Parent = root
    pack(foot, "BackgroundColor3", "header")

    local status = Instance.new("TextLabel")
    status.Name = "Status"
    status.BackgroundTransparency = 1
    status.Position = UDim2.fromOffset(10, 0)
    status.Size = UDim2.new(1, -140, 1, 0)
    status.Font = Enum.Font.Gotham
    status.TextSize = 10
    status.TextXAlignment = Enum.TextXAlignment.Left
    status.TextTruncate = Enum.TextTruncate.AtEnd
    status.Text = "right-click a tile to favorite"
    status.Parent = foot
    pack(status, "TextColor3", "dim")
    UI.status = status

    local auto = Instance.new("TextButton")
    auto.Name = "AutoReapply"
    auto.AutoButtonColor = false
    auto.Text = "AUTO REAPPLY"
    auto.Font = Enum.Font.GothamBold
    auto.TextSize = 9
    auto.BorderSizePixel = 0
    auto.Size = UDim2.fromOffset(118, 18)
    auto.Position = UDim2.new(1, -126, 0, 4)
    auto.BackgroundColor3 = theme.panel
    auto.Parent = foot
    corner(auto, 6)
    pack(auto, "TextColor3", "dim")
    UI.autoBtn = auto

    local function paintAuto()
        auto.BackgroundColor3 = State.config.AutoReapply and theme.accent or theme.panel
        auto.TextColor3 = State.config.AutoReapply and theme.panel or theme.dim
    end
    UI.paintAuto = paintAuto

    connect(auto.MouseButton1Click, function()
        State.config.AutoReapply = not State.config.AutoReapply
        paintAuto()
        saveConfig()
        if State.config.AutoReapply then
            setStatus("auto reapply on")
            if next(State.config.CustomAnimSlots) or State.config.LastAnim then
                task.spawn(reapplyAfterSpawn)
            end
        else
            setStatus("auto reapply off")
        end
    end)

    paintAuto()

    -- drag by header ----------------------------------------------
    local dragStart, startPos
    connect(head.InputBegan, function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1 and input.Target == head then
            State.dragging = true
            dragStart = input.Position
            startPos = UI.root.Position
        end
    end)
    connect(UIS.InputChanged, function(input)
        if State.dragging and input.UserInputType == Enum.UserInputType.MouseMovement and dragStart then
            local delta = input.Position - dragStart
            UI.root.Position = UDim2.new(
                startPos.X.Scale, startPos.X.Offset + delta.X,
                startPos.Y.Scale, startPos.Y.Offset + delta.Y
            )
        end
    end)
    connect(UIS.InputEnded, function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1 then State.dragging = false end
    end)
end

-- ===================================================================
--  OPEN / CLOSE / INPUT
-- ===================================================================
local function setOpen(open)
    State.open = open
    if UI.root then UI.root.Visible = open end
end

local function bindUI()
    connect(UI.close.MouseButton1Click, function() setOpen(false) end)

    local debounce = nil
    connect(UI.search:GetPropertyChangedSignal("Text"), function()
        if debounce then pcall(function() task.cancel(debounce) end) end
        debounce = task.delay(0.18, function()
            State.query = UI.search.Text
            rebuildView()
            UI.scroll.CanvasPosition = Vector2.new(0, 0)
            layoutTiles()
            updateCount()
        end)
    end)

    connect(UI.scroll:GetPropertyChangedSignal("CanvasPosition"), layoutTiles)
    connect(UI.scroll:GetPropertyChangedSignal("AbsoluteSize"), layoutTiles)

    connect(UIS.InputBegan, function(input, processed)
        if processed then return end
        local key = input.KeyCode
        if key == CONFIG.TOGGLE_KEY then
            setOpen(not State.open)
        elseif key == Enum.KeyCode.Slash and State.open then
            UI.search:CaptureFocus()
        elseif key == Enum.KeyCode.Escape and State.open then
            UI.search:ReleaseFocus()
        end
    end)

    connect(LP.CharacterAdded, function()
        loadedTracks = {}
        currentLoadId = currentLoadId + 1
        State.currentId = nil
        originalAnimData = nil
        State.applying = false
        layoutTiles()
        refreshSlots()

        if State.config.AutoReapply then
            task.spawn(reapplyAfterSpawn)
        end
    end)
end

local function destroy()
    for _, c in ipairs(conns) do pcall(function() c:Disconnect() end) end
    conns = {}
    if UI.gui then pcall(function() UI.gui:Destroy() end) end
    UI = {}
end

-- ===================================================================
--  BOOT
-- ===================================================================
if _G.PinkEmotesV4 then
    pcall(function() _G.PinkEmotesV4() end)
end
_G.PinkEmotesV4 = function() destroy() end

loadConfig()

buildPanel()
buildSlots()
ensurePool(CONFIG.PREWARM)
bindUI()
applyTheme(State.theme)

for _, key in ipairs(THEME_ORDER) do
    if UI[key .. "Dot"] then
        UI[key .. "Dot"].Transparency = (key == State.theme) and 0.35 or 1
    end
end

setOpen(true)
UI.setTab("emotes")
refreshSlots()

-- the panel has no size until it renders once; lay out after that
task.spawn(function()
    for _ = 1, 30 do
        task.wait(0.1)
        if UI.scroll and UI.scroll.AbsoluteSize.X > 0 then break end
    end
    layoutTiles()
    updateCount()
end)

fetchList(EMOTE_URL, "emotes", function(list)
    State.emotes = list
    if State.tab == "emotes" then
        rebuildView()
        layoutTiles()
        updateCount()
    end
end)

fetchList(ANIM_URL, "animations", function(list)
    State.anims = list
    if State.tab == "anims" then
        rebuildView()
        layoutTiles()
        updateCount()
    end
end)

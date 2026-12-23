-- PinkEmotes (grid edition) - PinkWards backend, OGemotes look, tabbed + paged
-- Re-executing this file used to leave the previous copy alive: its Humanoid.StateChanged
-- handler, its CharacterAdded handler, its comma bind and its watchdog loop all kept
-- running. Two copies fight over the humanoid and no fix in the new copy can win.
-- Every instance now registers a shutdown, and the next run calls it before building.
if type(_G.__PinkEmotesShutdown) == "function" then
    pcall(_G.__PinkEmotesShutdown)
end

local Players = game:GetService("Players")
local HttpService = game:GetService("HttpService")
local UserInputService = game:GetService("UserInputService")
local CoreGui = game:GetService("CoreGui")
local StarterGui = game:GetService("StarterGui")
local GuiService = game:GetService("GuiService")
local ContextActionService = game:GetService("ContextActionService")

-- ============ RUNTIME REGISTRY ============ --
-- Everything this instance installs lives here so shutdown can take all of it back.
local Runtime = {
    alive = true,
    connections = {},
    threads = {},
    gui = nil,
    frozen = nil,
    unbind = {},
}

local function trackConn(conn)
    if conn then table.insert(Runtime.connections, conn) end
    return conn
end

local function spawnTask(fn)
    local thread = task.spawn(function()
        local ok, err = pcall(fn)
        if not ok and Runtime.alive then
            warn("[PinkEmotes] task error: " .. tostring(err))
        end
    end)
    table.insert(Runtime.threads, thread)
    return thread
end

local function shutdown()
    if not Runtime.alive then return end
    Runtime.alive = false

    for _, conn in ipairs(Runtime.connections) do
        pcall(function() conn:Disconnect() end)
    end
    Runtime.connections = {}

    for _, thread in ipairs(Runtime.threads) do
        pcall(function() task.cancel(thread) end)
    end
    Runtime.threads = {}

    for _, name in ipairs(Runtime.unbind) do
        pcall(function()
            ContextActionService:UnbindAction(name)
            ContextActionService:UnbindCoreAction(name)
        end)
    end
    Runtime.unbind = {}

    -- hand the body back before the GUI goes, otherwise a frozen character outlives the menu
    pcall(function()
        local char = Players.LocalPlayer.Character
        local hum = char and char:FindFirstChildOfClass("Humanoid")
        if hum then
            local snap = Runtime.frozen
            hum.PlatformStand = false
            hum.WalkSpeed = snap and snap.walk or 16
            hum.JumpPower = snap and snap.jump or 50
        end
    end)
    Runtime.frozen = nil

    if Runtime.gui then pcall(function() Runtime.gui:Destroy() end) end
    Runtime.gui = nil
end

_G.__PinkEmotesShutdown = shutdown

_G.EmotesGUIRunning = true
_G.PinkEmotesRunning = true

local player = Players.LocalPlayer
local EMOTE_URL = "https://raw.githubusercontent.com/PinkWards/emote-sniper/refs/heads/main/EmoteSniper.json"
local ANIM_URL = "https://raw.githubusercontent.com/PinkWards/emote-sniper/refs/heads/main/AnimationSniper.json"

-- catalog refresh/cache knobs live on one table so the main chunk stays under
-- the local-variable limit (Luau stops at 200 locals per function/chunk)
local Catalog = {
    robloxEmoteUrl = "https://raw.githubusercontent.com/PinkWards/emote-sniper/refs/heads/main/RobloxEmotes.json",
    animOffUrl = "https://raw.githubusercontent.com/PinkWards/emote-sniper/refs/heads/main/AnimationSniperoffsale.json",
    emoteCache = "EmoteSniperCache.json",
    robloxEmoteCache = "RobloxEmotesCache.json",
    animCache = "AnimationSniperCache.json",
    animOffCache = "AnimationSniperOffsaleCache.json",
}

-- favorite pages + cleanup helpers; Default stays backed by the legacy files
local Fav = {
    file = "FavoritePages.json",
    cleanConfirm = false,
}

-- ============ STATE ============ --
local State = {
    tab = "emote",          -- "emote" | "animation" | "custom"
    mode = "emote",         -- drives favorites bucket + active grid list
    currentPage = 1,
    totalPages = 1,
    itemsPerPage = 60,
    emotesData = {},
    animsData = {},
    filteredEmotes = {},
    filteredAnims = {},
    favEmotes = {},
    favAnims = {},
    favPages = {
        emote = { Sets = { Default = {} }, Order = {"Default"}, Selected = "Default" },
        animation = { Sets = { Default = {} }, Order = {"Default"}, Selected = "Default" },
    },
    emoteMainData = {},
    emoteRobloxData = {},
    animPublicData = {},
    animOffsaleData = {},
    isLoadingEmotes = false,
    isLoadingAnims = false,
    emoteFetchRunning = false,
    animFetchRunning = false,
    cleaningFavorites = false,
    favSetVersion = 0,
    favFileName = "FavoriteEmotes.json",
    favAnimFileName = "FavoriteAnimation.json",
    favLookupEmote = {},
    favLookupAnim = {},
    normalListCache = nil,
    normalListCacheVersion = -1,
    normalListCacheMode = "",
    applyingAnim = false,
    lastSearchTerm = "",
    searchToken = 0,
    cacheDirty = true,
    combinedCache = {},
    pickerSlot = "",
    pickerApplying = false,
    config = {
        NotifyEnabled = true,
        AutoReapplyEnabled = false,
        ActiveAnimMode = "both",
        CustomAnimSlots = {},
        SortOrder = "favfirst",
    }
}

getgenv().lastAnim = getgenv().lastAnim or nil
local ConfigPath = "PinkWards/Config.json"

local function SaveConfig()
    if not isfolder then return end
    if not isfolder("PinkWards") then pcall(function() makefolder("PinkWards") end) end
    pcall(function() writefile(ConfigPath, HttpService:JSONEncode(State.config)) end)
end

local function LoadConfig()
    if isfile and isfile(ConfigPath) then
        local ok, data = pcall(function() return HttpService:JSONDecode(readfile(ConfigPath)) end)
        if ok and data then for k, v in pairs(data) do State.config[k] = v end end
    end
    if not State.config.CustomAnimSlots then State.config.CustomAnimSlots = {} end
    if not State.config.SortOrder then State.config.SortOrder = "favfirst" end
    local mode = State.config.ActiveAnimMode
    if mode ~= "pack" and mode ~= "custom" and mode ~= "both" then State.config.ActiveAnimMode = "both" end
end

local function notify(title, content, duration)
    if not State.config.NotifyEnabled then return end
    pcall(function()
        StarterGui:SetCore("SendNotification", {
            Title = title or "PinkWards",
            Text = content or "",
            Duration = duration or 4
        })
    end)
end

local function getChar()
    local c = player.Character
    return c, c and c:FindFirstChildOfClass("Humanoid")
end

-- ============ TRIP INTERLOCK ============ --
-- A trip belongs to the humanoid. Every write path below checks this first, so nothing in
-- this file can cancel IY's tripov while FallingDown / Ragdoll / GettingUp is active.
local TRIP_STATES = {
    [Enum.HumanoidStateType.FallingDown] = true,
    [Enum.HumanoidStateType.Ragdoll] = true,
    [Enum.HumanoidStateType.GettingUp] = true,
}

local function isTripping(hum)
    if not hum then return true end
    local ok, state = pcall(function() return hum:GetState() end)
    if not ok then return true end
    return TRIP_STATES[state] == true
end

local function waitForTripToEnd(hum, maxSeconds)
    local deadline = os.clock() + (maxSeconds or 6)
    while hum.Parent and os.clock() < deadline and isTripping(hum) do
        task.wait(0.1)
    end
    return not isTripping(hum)
end


-- ============ PERSISTENCE ============ --
local function saveFile(name, data)
    if not writefile then return end
    pcall(function()
        if isfolder and not isfolder("PinkWards") then makefolder("PinkWards") end
        writefile("PinkWards/" .. name, HttpService:JSONEncode(data))
    end)
end

local function loadFile(name)
    local paths = {"PinkWards/" .. name, name}
    for _, path in ipairs(paths) do
        if readfile and isfile then
            local exists = false
            pcall(function() exists = isfile(path) end)
            if exists then
                local ok, res = pcall(function() return HttpService:JSONDecode(readfile(path)) end)
                if ok and res and type(res) == "table" then
                    if res.data and type(res.data) == "table" then return res.data end
                    if res.favorites and type(res.favorites) == "table" then return res.favorites end
                    return res
                end
            end
        end
    end
    return {}
end

local function saveRawFile(name, text)
    if not writefile then return end
    pcall(function()
        if isfolder and not isfolder("PinkWards") then makefolder("PinkWards") end
        writefile("PinkWards/" .. name, text)
    end)
end

local function loadRawFile(name)
    if not (readfile and isfile) then return nil end
    local paths = {"PinkWards/" .. name, name}
    for _, path in ipairs(paths) do
        local exists = false
        pcall(function() exists = isfile(path) end)
        if exists then
            local ok, body = pcall(readfile, path)
            if ok and type(body) == "string" and body ~= "" then return body end
        end
    end
    return nil
end

local function saveLastAnim()
    if getgenv().lastAnim then saveFile("LastAnimation.json", getgenv().lastAnim) end
end

local function loadLastAnim()
    local data = loadFile("LastAnimation.json")
    if data and data.id then getgenv().lastAnim = data end
end

-- ============ FAVORITES ============ --
local function rebuildFavLookup()
    State.favLookupEmote = {}
    for _, v in ipairs(State.favEmotes) do State.favLookupEmote[tostring(v.id)] = true end
    State.favLookupAnim = {}
    for _, v in ipairs(State.favAnims) do State.favLookupAnim[tostring(v.id)] = true end
    State.normalListCacheVersion = -1
    State.cacheDirty = true
    State.favSetVersion = State.favSetVersion + 1
end

local function isInFav(id)
    local lookup = State.mode == "animation" and State.favLookupAnim or State.favLookupEmote
    return lookup[tostring(id)] == true
end

local function getBundled(id)
    for _, src in ipairs({State.filteredAnims, State.animsData, State.favAnims}) do
        for _, a in ipairs(src) do
            if tostring(a.id) == tostring(id) and a.bundledItems then return a.bundledItems end
        end
    end
    return nil
end

local function getNormalList()
    local list = State.mode == "animation" and State.filteredAnims or State.filteredEmotes
    local version = State.favSetVersion
    if State.normalListCache and State.normalListCacheVersion == version and State.normalListCacheMode == State.mode then
        return State.normalListCache
    end
    local result = {}
    local lookup = State.mode == "animation" and State.favLookupAnim or State.favLookupEmote
    for i = 1, #list do
        if not lookup[tostring(list[i].id)] then result[#result + 1] = list[i] end
    end
    State.normalListCache = result
    State.normalListCacheVersion = version
    State.normalListCacheMode = State.mode
    return result
end

-- ============ FAVORITE PAGES (profiles) ============ --
-- Default stays backed by FavoriteEmotes.json / FavoriteAnimation.json so old
-- versions and manual edits still read it; extra named pages live in
-- FavoritePages.json. Each mode (emote / animation) has its own page list.
Fav.normalizeEntries = function(list, mode)
    local out = {}
    if type(list) ~= "table" then return out end
    for _, v in ipairs(list) do
        if type(v) == "table" and v.id then
            local entry = {
                id = v.id,
                name = v.name or ((mode == "animation" and "Anim_" or "Emote_") .. tostring(v.id)),
            }
            if mode == "animation" then entry.bundledItems = v.bundledItems end
            out[#out + 1] = entry
        end
    end
    return out
end

Fav.loadPages = function(mode, legacyFile)
    local defaultList = Fav.normalizeEntries(loadFile(legacyFile), mode)
    local pages = { Sets = { Default = defaultList }, Order = {"Default"}, Selected = "Default" }
    local root = loadFile(Fav.file)
    local saved = type(root) == "table" and root[mode == "animation" and "Anim" or "Emote"] or nil
    if type(saved) == "table" then
        local sets = saved.Sets
        if type(sets) == "table" then
            for name, data in pairs(sets) do
                if type(name) == "string" and name ~= "" and name ~= "Default" and type(data) == "table" then
                    pages.Sets[name] = Fav.normalizeEntries(data, mode)
                end
            end
        end
        if type(saved.Order) == "table" then
            local order = {"Default"}
            local seen = {Default = true}
            for _, name in ipairs(saved.Order) do
                if type(name) == "string" and name ~= "Default" and pages.Sets[name] and not seen[name] then
                    seen[name] = true
                    order[#order + 1] = name
                end
            end
            local extra = {}
            for name in pairs(pages.Sets) do
                if not seen[name] then extra[#extra + 1] = name end
            end
            table.sort(extra, function(a, b) return a:lower() < b:lower() end)
            for _, name in ipairs(extra) do order[#order + 1] = name end
            pages.Order = order
        else
            local extra = {}
            for name in pairs(pages.Sets) do
                if name ~= "Default" then extra[#extra + 1] = name end
            end
            table.sort(extra, function(a, b) return a:lower() < b:lower() end)
            for _, name in ipairs(extra) do pages.Order[#pages.Order + 1] = name end
        end
        if type(saved.Selected) == "string" and pages.Sets[saved.Selected] then
            pages.Selected = saved.Selected
        end
    end
    return pages
end

Fav.saveMode = function(mode)
    local pages = State.favPages[mode]
    if not pages then return end
    local legacyFile = mode == "animation" and State.favAnimFileName or State.favFileName
    saveFile(legacyFile, pages.Sets.Default or {})
    local root = loadFile(Fav.file)
    if type(root) ~= "table" then root = {} end
    local extraSets = {}
    for name, list in pairs(pages.Sets) do
        if name ~= "Default" then extraSets[name] = list end
    end
    root[mode == "animation" and "Anim" or "Emote"] = {
        Order = pages.Order,
        Selected = pages.Selected,
        Sets = extraSets,
    }
    saveFile(Fav.file, root)
end

-- ============ EMOTE PLAYBACK ============ --
-- Emotes are HumanoidDescription entries, not raw animations: LoadAnimation on one
-- yields a zero-length track. PlayEmoteAndGetAnimTrackById is the only path that works.
local loadedTracks = {}
local currentLoadId = 0
local lastEmoteAt = 0

local function cleanupAllTracks()
    for i = #loadedTracks, 1, -1 do
        pcall(function() loadedTracks[i]:Stop(0); loadedTracks[i]:Destroy() end)
    end
    loadedTracks = {}
end

local function forceResetAnimator()
    local _, hum = getChar()
    if not hum then return end
    pcall(function()
        local animator = hum:FindFirstChild("Animator")
        if animator then
            for _, track in pairs(animator:GetPlayingAnimationTracks()) do track:Stop(0) end
        end
    end)
end

local function playEmote(name, id)
    local char, hum = getChar()
    if not hum then return false end
    -- an emote at Action priority outranks the get-up animation; if the body is mid-trip,
    -- queue instead of stacking a second animation on top of it
    if isTripping(hum) then
        if not waitForTripToEnd(hum, 6) then return false end
    end
    local desc = hum:FindFirstChildOfClass("HumanoidDescription")
    if not desc then return false end

    if hum.RigType == Enum.HumanoidRigType.R6 then
        notify("R6?", "You gotta be R15 dude", 3)
        return false
    end

    local numericId = tonumber(id) or id
    -- Register under a name derived from the id, never the display name: adding the
    -- same asset twice under different names makes the emote API fail silently.
    local emoteName = "Pink_" .. tostring(numericId)

    pcall(function() desc:AddEmote(emoteName, numericId) end)

    -- Emotes are not loadable with Animator:LoadAnimation (zero-length track).
    -- This is the only call that yields a real, weighted track.
    local ok, played = pcall(function() return hum:PlayEmoteAndGetAnimTrackById(numericId) end)
    if ok and played then return true end

    -- A first-time emote streams its animation and reports false while it loads;
    -- the same call succeeds a moment later.
    task.wait(0.25)
    local ok2, played2 = pcall(function() return hum:PlayEmoteAndGetAnimTrackById(numericId) end)
    return ok2 and played2 == true
end


-- Forward declarations: defined in the recovery section below, called by withFreeze
local reloadAnimate
local stopFallback
local revertAllSlotsWithFreeze

-- ============ FREEZE / UNFREEZE ============ --
-- Never anchor the character. Anchored set from a LocalScript does not replicate, so the
-- server keeps simulating you while your client holds the part still: the character reads
-- as heavy, rubber-bands, and the humanoid gets stuck between states. PlatformStand plus
-- zeroed locomotion is server-legal and always comes back.
local frozenSnapshot = nil

local function freezeCharacter()
    local char = player.Character
    if not char then return false end
    local hum = char:FindFirstChildOfClass("Humanoid")
    if not hum then return false end
    -- PlatformStand cancels FallingDown outright. Never take the body away mid-trip.
    if isTripping(hum) then return false end
    if not frozenSnapshot then
        frozenSnapshot = {walk = hum.WalkSpeed, jump = hum.JumpPower}
        Runtime.frozen = frozenSnapshot
    end
    pcall(function() hum.WalkSpeed = 0 end)
    pcall(function() hum.JumpPower = 0 end)
    pcall(function() hum.PlatformStand = true end)
    return true
end

local function unfreezeCharacter()
    local char = player.Character
    if not char then return end
    local hum = char:FindFirstChildOfClass("Humanoid")
    if not hum then return end
    if isTripping(hum) then
        -- restore locomotion, but leave the state machine alone: ChangeState here is what
        -- cuts a trip short
        local snap = frozenSnapshot
        frozenSnapshot = nil
        if snap then
            pcall(function() hum.WalkSpeed = snap.walk end)
            pcall(function() hum.JumpPower = snap.jump end)
        end
        return
    end
    pcall(function() hum.PlatformStand = false end)
    local snap = frozenSnapshot
    frozenSnapshot = nil
    Runtime.frozen = nil
    if snap then
        pcall(function() hum.WalkSpeed = snap.walk end)
        pcall(function() hum.JumpPower = snap.jump end)
    end
    -- Freefall is not a grounded state. Pushing it while standing leaves the humanoid
    -- playing no idle and crawling around on the fall animation.
    pcall(function() hum:ChangeState(Enum.HumanoidStateType.Running) end)
end

local function resumeGrounded(hum)
    if not hum or isTripping(hum) then return end
    pcall(function() hum:ChangeState(Enum.HumanoidStateType.Running) end)
end

local function stopAllTracks()
    local char = player.Character
    if not char then return end
    local hum = char:FindFirstChildOfClass("Humanoid")
    if not hum then return end
    pcall(function()
        for _, track in ipairs(hum:GetPlayingAnimationTracks()) do track:Stop(0) end
    end)
end

-- ============ ANIMATION ENGINE ============ --
local ANIM_SLOT_NAMES = {"idle", "walk", "run", "jump", "climb", "fall", "swim", "swimidle"}
local validSlotLookup = {}
for _, name in ipairs(ANIM_SLOT_NAMES) do validSlotLookup[name:lower()] = name end

local originalAnimData = nil

local function captureOriginalAnims()
    local char = player.Character
    if not char then return end
    local animate = char:FindFirstChild("Animate")
    if not animate then return end
    if originalAnimData then return end

    originalAnimData = {}
    for _, child in pairs(animate:GetChildren()) do
        local slotName = validSlotLookup[child.Name:lower()]
        if slotName then
            originalAnimData[slotName] = {}
            for _, anim in pairs(child:GetChildren()) do
                if anim:IsA("Animation") then
                    local weight = 1
                    local wObj = anim:FindFirstChild("Weight")
                    if wObj and wObj:IsA("NumberValue") then weight = wObj.Value end
                    table.insert(originalAnimData[slotName], {id = anim.AnimationId, name = anim.Name, weight = weight})
                end
            end
        end
    end
end

local function revertSlot(slotName)
    local char = player.Character
    if not char then return false end
    local animate = char:FindFirstChild("Animate")
    if not animate then return false end
    if not originalAnimData or not originalAnimData[slotName] then return false end

    local folder = nil
    for _, child in pairs(animate:GetChildren()) do
        if child.Name:lower() == slotName:lower() then folder = child; break end
    end
    if not folder then return false end

    local existingAnims = {}
    for _, child in pairs(folder:GetChildren()) do
        if child:IsA("Animation") then table.insert(existingAnims, child) end
    end

    local origAnims = originalAnimData[slotName]
    for i, aData in ipairs(origAnims) do
        if i <= #existingAnims then
            existingAnims[i].AnimationId = aData.id
            local wObj = existingAnims[i]:FindFirstChild("Weight")
            if wObj and wObj:IsA("NumberValue") then wObj.Value = aData.weight end
        end
    end
    for i = #origAnims + 1, #existingAnims do
        pcall(function() existingAnims[i]:Destroy() end)
    end
    return true
end

local function loadAssetObjects(assetId)
    local ok, objs = pcall(function() return game:GetObjects("rbxassetid://" .. tostring(assetId)) end)
    if ok and objs and #objs > 0 then return objs end
    ok, objs = pcall(function()
        local model = game:GetService("InsertService"):LoadAsset(tonumber(assetId))
        return {model}
    end)
    if ok and objs and #objs > 0 then return objs end
    return nil
end

local function extractAnimDataFromObject(obj)
    local result = {}
    local function scanContainer(parent)
        for _, child in pairs(parent:GetChildren()) do
            local slotName = validSlotLookup[child.Name:lower()]
            if slotName then
                if not result[slotName] then result[slotName] = {} end
                for _, anim in pairs(child:GetChildren()) do
                    if anim:IsA("Animation") and anim.AnimationId ~= "" then
                        local weight = 1
                        local wObj = anim:FindFirstChild("Weight")
                        if wObj and wObj:IsA("NumberValue") then weight = wObj.Value end
                        table.insert(result[slotName], {id = anim.AnimationId, name = anim.Name, weight = weight})
                    end
                end
            else
                if not child:IsA("Animation") and #child:GetChildren() > 0 then scanContainer(child) end
            end
        end
    end
    scanContainer(obj)
    return result
end

local function setSlotAnimations(animate, slotName, anims)
    local folder = nil
    for _, child in pairs(animate:GetChildren()) do
        if child.Name:lower() == slotName:lower() then folder = child; break end
    end
    if not folder then return 0 end

    local existingAnims = {}
    for _, child in pairs(folder:GetChildren()) do
        if child:IsA("Animation") then table.insert(existingAnims, child) end
    end

    local applied = 0
    for i, aData in ipairs(anims) do
        if i <= #existingAnims then
            existingAnims[i].AnimationId = aData.id
            local wObj = existingAnims[i]:FindFirstChild("Weight")
            if wObj and wObj:IsA("NumberValue") then
                wObj.Value = aData.weight
            elseif aData.weight ~= 1 then
                local w = Instance.new("NumberValue")
                w.Name = "Weight"; w.Value = aData.weight; w.Parent = existingAnims[i]
            end
        else
            local newAnim = Instance.new("Animation")
            newAnim.Name = aData.name; newAnim.AnimationId = aData.id
            if aData.weight ~= 1 then
                local w = Instance.new("NumberValue")
                w.Name = "Weight"; w.Value = aData.weight; w.Parent = newAnim
            end
            newAnim.Parent = folder
        end
        applied = applied + 1
    end
    -- destroy surplus animations from the previous bundle. Left in the folder,
    -- Animate picks its idle/walk/etc. randomly among them, so the previous
    -- bundle's idle kept randomly showing after switching to a new one.
    for i = #anims + 1, #existingAnims do
        pcall(function() existingAnims[i]:Destroy() end)
    end
    return applied
end

-- Freeze, do the slot work, always unfreeze. A throw between the two used to leave
-- PlatformStand on and locomotion at zero, which is the heavy, stiff character.
local function withFreeze(hum, work)
    -- clicking an animation while you are on the floor waits for the trip instead of
    -- cancelling it. Six seconds is past any real trip, so a wedge does not block forever.
    if isTripping(hum) then
        if not waitForTripToEnd(hum, 6) then
            notify("Animation", "Trip in progress - not applying", 2)
            return nil
        end
    end
    if not freezeCharacter() then
        notify("Animation", "Character busy - not applying", 2)
        return nil
    end
    task.wait(0.1)
    pcall(stopAllTracks)
    -- fallback locomotion holds tracks loaded from the old folder contents;
    -- drop them or the previous bundle's idle keeps playing under the new one
    if stopFallback then pcall(stopFallback) end
    local ok, result = pcall(work)
    if not ok then
        warn("[PinkEmotes] slot apply failed: " .. tostring(result))
    end
    -- Animate caches the folder's Animation objects and its loaded tracks at
    -- startup, so mutated IDs alone don't take effect and destroyed surplus
    -- objects can linger in its cache. Restart it while still frozen so the
    -- next idle/walk/run comes from exactly the folders we just wrote.
    if reloadAnimate then pcall(reloadAnimate, player.Character, true) end
    unfreezeCharacter()
    task.wait(0.05)
    resumeGrounded(hum)
    return ok and result or nil
end

local function applySlotWithFreeze(animate, slotName, anims)
    local char = player.Character
    if not char then return 0 end
    local hum = char:FindFirstChildOfClass("Humanoid")
    if not hum then return 0 end

    return withFreeze(hum, function()
        return setSlotAnimations(animate, slotName, anims)
    end) or 0
end

local function applyAllSlotsWithFreeze(animate, allAnimData)
    local char = player.Character
    if not char then return 0 end
    local hum = char:FindFirstChildOfClass("Humanoid")
    if not hum then return 0 end

    return withFreeze(hum, function()
        local totalApplied = 0
        for slotName, anims in pairs(allAnimData) do
            totalApplied = totalApplied + setSlotAnimations(animate, slotName, anims)
        end
        return totalApplied
    end) or 0
end

local function collectBundleAnimData(bundled, slotFilter)
    local allAnimData = {}
    for _, assetIds in pairs(bundled) do
        for _, assetId in pairs(assetIds) do
            local objs = loadAssetObjects(assetId)
            if objs then
                for _, obj in pairs(objs) do
                    local extracted = extractAnimDataFromObject(obj)
                    for sn, anims in pairs(extracted) do
                        if not slotFilter or sn:lower() == slotFilter:lower() then
                            if not allAnimData[sn] or #allAnimData[sn] == 0 then allAnimData[sn] = anims end
                        end
                    end
                    pcall(function() obj:Destroy() end)
                end
            end
        end
    end
    return allAnimData
end

-- The layering rule: a whole pack (Animation tab) is the base layer, and the
-- Custom-tab picks are an override layer that always wins for their slots.
-- Every pack apply and every respawn reapply goes through this, so choosing a
-- pack never clobbers a customized idle, and customizations survive death.
local function overlayCustomSlots(allAnimData)
    local slots = State.config.CustomAnimSlots
    if not slots or not next(slots) then return allAnimData end
    for slotName, info in pairs(slots) do
        if type(info) == "table" and info.id then
            local bundled = info.bundledItems or getBundled(info.id)
            if bundled then
                for sn, anims in pairs(collectBundleAnimData(bundled, slotName)) do
                    if sn:lower() == slotName:lower() then
                        local existingKey = nil
                        for existing in pairs(allAnimData) do
                            if existing:lower() == sn:lower() then existingKey = existing; break end
                        end
                        if existingKey and existingKey ~= sn then allAnimData[existingKey] = nil end
                        allAnimData[sn] = anims
                    end
                end
            end
        end
    end
    return allAnimData
end

local function applyAnim(data)
    if not data then return end
    if State.applyingAnim then notify("Animation", "Already applying, wait...", 3); return end
    State.applyingAnim = true

    spawnTask(function()
        local char = player.Character
        if not char then State.applyingAnim = false; return end
        local hum = char:FindFirstChild("Humanoid")
        local animate = char:FindFirstChild("Animate")
        if not animate or not hum then State.applyingAnim = false; return end

        captureOriginalAnims()
        local bundled = data.bundledItems or getBundled(data.id)
        if not bundled then State.applyingAnim = false; notify("Animation", "No bundle data", 3); return end

        getgenv().lastAnim = {id = data.id, name = data.name, bundledItems = bundled}
        saveLastAnim()
        notify("Animation", "Loading: " .. tostring(data.name or "Animation") .. "...", 2)

        -- CUSTOM mode pauses the pack layer: saved above, applied on mode switch
        if State.config.ActiveAnimMode == "custom" then
            notify("Animation", "Pack saved - switch mode to PACK or BOTH to preview", 3)
            State.applyingAnim = false
            return
        end

        -- pack as base, then the custom override layer on top in BOTH mode
        local allAnimData = collectBundleAnimData(bundled, nil)
        if State.config.ActiveAnimMode == "both" then overlayCustomSlots(allAnimData) end
        if player.Character ~= char then State.applyingAnim = false; return end
        local totalApplied = applyAllSlotsWithFreeze(animate, allAnimData)

        notify("Animation", "Applied: " .. tostring(data.name or "Animation") .. " (" .. totalApplied .. " slots)", 3)
        State.applyingAnim = false
    end)
end

local function applySlotFromBundle(slotName, bundleData)
    if not bundleData then return false end
    local char = player.Character
    if not char then return false end
    local animate = char:FindFirstChild("Animate")
    local hum = char:FindFirstChild("Humanoid")
    if not animate or not hum then return false end

    captureOriginalAnims()
    local bundled = bundleData.bundledItems or getBundled(bundleData.id)
    if not bundled then return false end

    local extracted = collectBundleAnimData(bundled, slotName)
    local targetAnims = nil
    for sn, anims in pairs(extracted) do
        if sn:lower() == slotName:lower() then targetAnims = anims; break end
    end
    if not targetAnims or #targetAnims == 0 then return false end

    -- PACK mode pauses the custom layer: saved, applied on mode switch.
    -- bundledItems are stored with the slot so execute/respawn restores never
    -- depend on the in-memory anims cache being populated yet.
    if State.config.ActiveAnimMode == "pack" then
        State.config.CustomAnimSlots[slotName] = {id = bundleData.id, name = bundleData.name, bundledItems = bundled}
        SaveConfig()
        return true
    end

    local applied = applySlotWithFreeze(animate, slotName, targetAnims)
    if applied > 0 then
        State.config.CustomAnimSlots[slotName] = {id = bundleData.id, name = bundleData.name, bundledItems = bundled}
        SaveConfig()
        return true
    end
    return false
end

local function applyAllCustomSlots()
    if State.config.ActiveAnimMode == "pack" then
        notify("Custom Anim", "Custom layer paused in PACK mode - switch mode to apply", 3); return
    end
    if not State.config.CustomAnimSlots or not next(State.config.CustomAnimSlots) then
        notify("Custom Anim", "No custom slots configured", 3); return
    end
    if State.applyingAnim then notify("Custom Anim", "Already applying, please wait...", 3); return end
    State.applyingAnim = true

    spawnTask(function()
        local char = player.Character
        if not char then State.applyingAnim = false; return end
        local animate = char:FindFirstChild("Animate")
        local hum = char:FindFirstChild("Humanoid")
        if not animate or not hum then State.applyingAnim = false; return end

        captureOriginalAnims()
        notify("Custom Anim", "Applying all custom slots...", 2)

        local allAnimData = {}
        for slotName, info in pairs(State.config.CustomAnimSlots) do
            if type(info) == "table" and info.id then
                local bundled = info.bundledItems or getBundled(info.id)
                if bundled then
                    for sn, anims in pairs(collectBundleAnimData(bundled, slotName)) do
                        if not allAnimData[sn] or #allAnimData[sn] == 0 then allAnimData[sn] = anims end
                    end
                end
            end
        end

        local totalApplied = applyAllSlotsWithFreeze(animate, allAnimData)
        local slotCount = 0
        for _ in pairs(State.config.CustomAnimSlots) do slotCount = slotCount + 1 end
        notify("Custom Anim", "Applied " .. slotCount .. " slots (" .. totalApplied .. " anims)", 3)
        State.applyingAnim = false
    end)
end

-- Restores BOTH saved layers onto a fresh character: the Animation-tab pack
-- (getgenv().lastAnim, persisted in LastAnimation.json) as the base layer, and
-- the Custom-tab slot picks (State.config.CustomAnimSlots) as overrides that
-- always win for their slots. No pack = stock base; no custom slots = pure
-- pack. Clearing custom slots drops back to the pack alone on the next respawn.
local function reapplySavedAnimations()
    local char = player.Character
    if not char or State.applyingAnim then return false end
    local animate = char:WaitForChild("Animate", 10)
    local hum = char:FindFirstChildOfClass("Humanoid")
    if not animate or not hum then return false end

    local last = getgenv().lastAnim
    local hasLast = last and last.id
    local customSlots = State.config.CustomAnimSlots
    local hasCustom = customSlots and next(customSlots)
    if not hasLast and not hasCustom then return false end

    originalAnimData = nil
    captureOriginalAnims()

    -- base layer: every slot the Animation-tab pick provides
    local merged = {}
    local mergedByLower = {}
    local function putSlot(slotName, anims)
        local lower = slotName:lower()
        local existing = mergedByLower[lower]
        if existing and existing ~= slotName then merged[existing] = nil end
        merged[slotName] = anims
        mergedByLower[lower] = slotName
    end

    -- ActiveAnimMode picks which saved layers are live; the other layer stays
    -- saved in config/files and comes back when the mode switches to it
    local mode = State.config.ActiveAnimMode or "both"
    if mode ~= "custom" and hasLast then
        local bundled = last.bundledItems or getBundled(last.id)
        if bundled then
            for sn, anims in pairs(collectBundleAnimData(bundled, nil)) do
                putSlot(sn, anims)
            end
        end
    end

    -- custom layer always overrides the pack base for its slots (BOTH/CUSTOM)
    if mode ~= "pack" and hasCustom then overlayCustomSlots(merged) end

    if mode ~= "pack" and hasCustom then
        for slotName, info in pairs(customSlots) do
            if type(info) == "table" and info.id and not (info.bundledItems or getBundled(info.id)) then
                warn(string.format("[PinkEmotes] reapply: custom slot %s (%s) has no bundle data - skipped", slotName, tostring(info.name or info.id)))
            end
        end
    end

    local slotCount = 0
    for _ in pairs(merged) do slotCount = slotCount + 1 end
    print(string.format("[PinkEmotes] reapply mode=%s pack=%s custom=%s slots=%d",
        mode, tostring(hasLast and last.id or "none"), tostring(hasCustom), slotCount))
    if not next(merged) then
        warn("[PinkEmotes] reapply: saved data exists but no bundle data resolved (cache/network?)")
        return false
    end
    if player.Character ~= char then return false end

    State.applyingAnim = true
    local totalApplied = applyAllSlotsWithFreeze(animate, merged)
    State.applyingAnim = false
    return (totalApplied or 0) > 0
end

-- Legacy saved slots/pack picks written before bundledItems were stored at
-- pick time: resolve them from the loaded catalog once and persist them, so
-- execute/respawn restores never depend on cache timing again. Slots whose
-- ids are no longer in the catalog stay unresolved and are named in a warn.
local function healSavedBundles()
    local healed = 0
    local slots = State.config.CustomAnimSlots
    if slots then
        for slotName, info in pairs(slots) do
            if type(info) == "table" and info.id and not info.bundledItems then
                local bundled = getBundled(info.id)
                if bundled then
                    info.bundledItems = bundled
                    healed = healed + 1
                else
                    warn(string.format("[PinkEmotes] saved custom slot %s (%s) not in catalog - re-pick it in the Custom tab", slotName, tostring(info.name or info.id)))
                end
            end
        end
    end
    local last = getgenv().lastAnim
    if last and last.id and not last.bundledItems then
        local bundled = getBundled(last.id)
        if bundled then
            last.bundledItems = bundled
            saveLastAnim()
            healed = healed + 1
        end
    end
    if healed > 0 then
        SaveConfig()
        print(string.format("[PinkEmotes] healed %d saved bundle(s) into persistent storage", healed))
    end
end

-- Runs the restore on its own thread and waits out any manual apply already in
-- flight, instead of stacking a second freeze pass on top of it.
-- restoredOnce/lastReapply* stop the execute-time restore (INIT) and the
-- character handler from applying the same saved state twice to the same body.
local restoredOnce = false
local lastReapplyChar, lastReapplyAt = nil, -10

local function queueReapplySavedAnimations(force, rebuild)
    spawnTask(function()
        local allowed = force or State.config.AutoReapplyEnabled
        local deadline = os.clock() + 10
        while allowed and State.applyingAnim and os.clock() < deadline do
            task.wait(0.1)
        end
        if allowed then
            if not rebuild and player.Character == lastReapplyChar and (os.clock() - lastReapplyAt) < 5 then
                return
            end
            -- mode switches rebuild from stock first, so slots belonging to a
            -- now-paused layer fall back instead of lingering from before
            if rebuild then
                captureOriginalAnims()
                pcall(revertAllSlotsWithFreeze)
            end
            if reapplySavedAnimations() then
                restoredOnce = true
                lastReapplyChar = player.Character
                lastReapplyAt = os.clock()
            end
        end
    end)
end

local function revertSlotWithFreeze(slotName)
    local char = player.Character
    if not char then return false end
    local hum = char:FindFirstChildOfClass("Humanoid")
    if not hum then return false end

    return withFreeze(hum, function()
        return revertSlot(slotName)
    end) or false
end

revertAllSlotsWithFreeze = function()
    local char = player.Character
    if not char then return false end
    local hum = char:FindFirstChildOfClass("Humanoid")
    if not hum then return false end

    return withFreeze(hum, function()
        local anyReverted = false
        for _, slotName in ipairs(ANIM_SLOT_NAMES) do
            if revertSlot(slotName) then anyReverted = true end
        end
        return anyReverted
    end) or false
end

-- Clears BOTH saved layers (pack + customs) and reverts the current character
-- to the owned/default animations captured at spawn. Respawns then reapply
-- nothing, so default sticks until the user picks something new.
local function resetToDefaultAnimations()
    State.config.CustomAnimSlots = {}
    getgenv().lastAnim = nil
    saveFile("LastAnimation.json", {})
    SaveConfig()
    captureOriginalAnims()
    revertAllSlotsWithFreeze()
end

-- ============ FORWARD DECLS ============ --
local refreshGrid
local updatePageDisplay
local toggleFav
local openPicker
local closePicker
local refreshCustomLabels
local setTab
local searchItems
local fetchEmotes
local fetchAnims

-- ============ GUI: CONSTANTS + HELPERS ============ --
local UI = {}
local FavoriteOff = "rbxassetid://10651060677"
local FavoriteOn  = "rbxassetid://10651061109"

local CELL = 52
local CELL_PAD = 4
local STEP = CELL + CELL_PAD

local function newCorner(parent, radius)
    local c = Instance.new("UICorner")
    c.CornerRadius = UDim.new(0, radius or 6)
    c.Parent = parent
    return c
end

local function styleButton(b, text, textSize)
    b.BorderSizePixel = 0
    b.BackgroundColor3 = Color3.new(0, 0, 0)
    b.BackgroundTransparency = 0.12
    b.TextColor3 = Color3.new(1, 1, 1)
    b.Font = Enum.Font.GothamBold
    b.TextScaled = false
    b.TextSize = textSize or 12
    b.Text = text or ""
    newCorner(b)
    return b
end

-- ============ GUI BUILD ============ --
local ScreenGui = Instance.new("ScreenGui")
ScreenGui.Name = "PinkEmotesGrid"
ScreenGui.DisplayOrder = 2
ScreenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
ScreenGui.ResetOnSpawn = false
ScreenGui.Enabled = false
Runtime.gui = ScreenGui

local hiddenUI = gethui or get_hidden_gui
if hiddenUI then
    ScreenGui.Parent = hiddenUI()
else
    pcall(function() syn.protect_gui(ScreenGui) end)
    ScreenGui.Parent = CoreGui
end

local BackFrame = Instance.new("Frame")
BackFrame.Name = "BackFrame"
BackFrame.Size = UDim2.new(0.62, 0, 0.74, 0)
BackFrame.AnchorPoint = Vector2.new(0.5, 0.5)
BackFrame.Position = UDim2.new(0.5, 0, 0.5, 0)
BackFrame.BackgroundTransparency = 1
BackFrame.BorderSizePixel = 0
BackFrame.Parent = ScreenGui

-- --- Top bar: search + RE, nothing else ---
local TopBar = Instance.new("Frame")
TopBar.BackgroundTransparency = 1
TopBar.Size = UDim2.new(1, 0, 0.072, 0)
TopBar.Position = UDim2.new(0, 0, 0, 0)
TopBar.BorderSizePixel = 0
TopBar.Parent = BackFrame

local SearchBar = Instance.new("TextBox")
SearchBar.Position = UDim2.new(0, 0, 0.5, 0)
SearchBar.AnchorPoint = Vector2.new(0, 0.5)
-- the row ends where the tab strip ends: search + gap + mode + gap + RE = 0.90 of the bar - 4
SearchBar.Size = UDim2.new(0.66, -12, 0.92, 0)
SearchBar.BackgroundColor3 = Color3.new(0, 0, 0)
SearchBar.BackgroundTransparency = 0.15
SearchBar.BorderSizePixel = 0
SearchBar.Font = Enum.Font.GothamBold
SearchBar.PlaceholderText = "Search by name, keyword or ID..."
SearchBar.PlaceholderColor3 = Color3.fromRGB(155, 155, 155)
SearchBar.Text = ""
SearchBar.TextColor3 = Color3.new(1, 1, 1)
SearchBar.TextScaled = false
SearchBar.TextSize = 12
SearchBar.ClearTextOnFocus = false
SearchBar.Parent = TopBar
newCorner(SearchBar)

local ReButton = Instance.new("TextButton")
ReButton.Position = UDim2.new(0.90, -4, 0.5, 0)
ReButton.AnchorPoint = Vector2.new(1, 0.5)
ReButton.Size = UDim2.new(0.09, 0, 0.92, 0)
ReButton.Parent = TopBar
styleButton(ReButton, "RE", 12)

-- Mode selector beside RE: PACK / CUSTOM / BOTH (click cycles, saved in config)
local ModeButton = Instance.new("TextButton")
ModeButton.Position = UDim2.new(0.81, -12, 0.5, 0)
ModeButton.AnchorPoint = Vector2.new(1, 0.5)
ModeButton.Size = UDim2.new(0.14, 0, 0.92, 0)
ModeButton.Parent = TopBar
styleButton(ModeButton, "BOTH", 11)

-- --- Tab strip ---
local TabBar = Instance.new("Frame")
TabBar.BackgroundTransparency = 1
-- same box as the search field: 0.90 of the bar minus its 4px. Tabs then start and end on
-- the search row and the grid instead of running under the RE button.
TabBar.Size = UDim2.new(0.90, -4, 0.052, 0)
TabBar.Position = UDim2.new(0, 0, 0.078, 0)
TabBar.BorderSizePixel = 0
TabBar.Parent = BackFrame

local TabLayout = Instance.new("UIListLayout")
TabLayout.FillDirection = Enum.FillDirection.Horizontal
TabLayout.Padding = UDim.new(0, 4)
TabLayout.SortOrder = Enum.SortOrder.LayoutOrder
TabLayout.HorizontalAlignment = Enum.HorizontalAlignment.Left
TabLayout.Parent = TabBar

local TAB_TRANSPARENCY = 0.18
local TAB_TEXT = Color3.fromRGB(255, 255, 255)
-- three tabs spanning the full bar: (100% - the two 4px gaps) split three ways, so the strip
-- starts and ends exactly where the search row does instead of floating centred
local TAB_WIDTH = UDim2.new(1 / 3, -8 / 3, 1, 0)

local function makeTab(order, text, key)
    local b = Instance.new("TextButton")
    b.LayoutOrder = order
    b.Size = TAB_WIDTH
    b.Parent = TabBar
    styleButton(b, text, 10)
    b.BackgroundTransparency = TAB_TRANSPARENCY
    b.TextColor3 = TAB_TEXT
    b.MouseButton1Click:Connect(function() setTab(key) end)
    return b
end

UI.TabEmote = makeTab(1, "EMOTES", "emote")
UI.TabAnim  = makeTab(2, "ANIMATIONS", "animation")
UI.TabCustom = makeTab(3, "CUSTOM ANIM", "custom")

-- all three tabs share one look; the content below tells you which one is open
local function paintTabs()
    for _, b in pairs({UI.TabEmote, UI.TabAnim, UI.TabCustom}) do
        b.BackgroundTransparency = TAB_TRANSPARENCY
        b.TextColor3 = TAB_TEXT
    end
end

-- --- Content ---
local Content = Instance.new("Frame")
Content.BackgroundTransparency = 1
Content.Size = UDim2.new(1, 0, 0.792, 0)
Content.Position = UDim2.new(0, 0, 0.136, 0)
Content.BorderSizePixel = 0
Content.ClipsDescendants = true
Content.Parent = BackFrame

-- grid
local Frame = Instance.new("ScrollingFrame")
Frame.Name = "Grid"
Frame.Size = UDim2.new(1, 0, 1, 0)
Frame.CanvasSize = UDim2.new(0, 0, 0, 0)
Frame.AutomaticCanvasSize = Enum.AutomaticSize.Y
Frame.ScrollingDirection = Enum.ScrollingDirection.Y
Frame.BackgroundTransparency = 1
Frame.ScrollBarThickness = 3
Frame.ScrollBarImageColor3 = Color3.fromRGB(110, 110, 110)
Frame.BorderSizePixel = 0
Frame.Parent = Content

local FramePadding = Instance.new("UIPadding")
FramePadding.PaddingLeft = UDim.new(0, 4)
FramePadding.PaddingRight = UDim.new(0, 8)
FramePadding.PaddingTop = UDim.new(0, 2)
FramePadding.Parent = Frame

local Grid = Instance.new("UIGridLayout")
Grid.CellSize = UDim2.new(0, CELL, 0, CELL)
Grid.CellPadding = UDim2.new(0, CELL_PAD, 0, CELL_PAD)
Grid.SortOrder = Enum.SortOrder.LayoutOrder
Grid.Parent = Frame

-- custom slots page
local CustomFrame = Instance.new("ScrollingFrame")
CustomFrame.Name = "CustomSlots"
CustomFrame.Size = UDim2.new(1, 0, 1, 0)
CustomFrame.CanvasSize = UDim2.new(0, 0, 0, 0)
CustomFrame.AutomaticCanvasSize = Enum.AutomaticSize.Y
CustomFrame.BackgroundTransparency = 1
CustomFrame.ScrollBarThickness = 3
CustomFrame.ScrollBarImageColor3 = Color3.fromRGB(110, 110, 110)
CustomFrame.BorderSizePixel = 0
CustomFrame.Visible = false
CustomFrame.Parent = Content

local CustomLayout = Instance.new("UIListLayout")
CustomLayout.Padding = UDim.new(0, 5)
CustomLayout.SortOrder = Enum.SortOrder.LayoutOrder
CustomLayout.Parent = CustomFrame

local CustomPad = Instance.new("UIPadding")
CustomPad.PaddingLeft = UDim.new(0, 2)
CustomPad.PaddingRight = UDim.new(0, 8)
CustomPad.PaddingTop = UDim.new(0, 2)
CustomPad.Parent = CustomFrame

-- bundle picker page
local PickerFrame = Instance.new("Frame")
PickerFrame.Name = "Picker"
PickerFrame.Size = UDim2.new(1, 0, 1, 0)
PickerFrame.BackgroundTransparency = 1
PickerFrame.Visible = false
PickerFrame.Parent = Content

local PickerTitle = Instance.new("TextLabel")
PickerTitle.BackgroundTransparency = 1
PickerTitle.Size = UDim2.new(1, -110, 0, 26)
PickerTitle.Position = UDim2.new(0, 2, 0, 0)
PickerTitle.Font = Enum.Font.GothamBold
PickerTitle.Text = "Pick bundle for: idle"
PickerTitle.TextColor3 = Color3.new(1, 1, 1)
PickerTitle.TextSize = 13
PickerTitle.TextXAlignment = Enum.TextXAlignment.Left
PickerTitle.Parent = PickerFrame

local PickerBack = Instance.new("TextButton")
PickerBack.Size = UDim2.new(0, 64, 0, 26)
PickerBack.Position = UDim2.new(1, -64, 0, 0)
PickerBack.Parent = PickerFrame
styleButton(PickerBack, "Back")
PickerBack.TextScaled = false
PickerBack.TextSize = 12

local PickerSearch = Instance.new("TextBox")
PickerSearch.BackgroundColor3 = Color3.new(0, 0, 0)
PickerSearch.BackgroundTransparency = 0.3
PickerSearch.BorderSizePixel = 0
PickerSearch.Size = UDim2.new(1, -8, 0, 28)
PickerSearch.Position = UDim2.new(0, 0, 0, 30)
PickerSearch.Font = Enum.Font.Gotham
PickerSearch.PlaceholderText = "Search bundles..."
PickerSearch.PlaceholderColor3 = Color3.fromRGB(140, 140, 140)
PickerSearch.Text = ""
PickerSearch.TextColor3 = Color3.new(1, 1, 1)
PickerSearch.TextSize = 12
PickerSearch.ClearTextOnFocus = false
PickerSearch.Parent = PickerFrame
newCorner(PickerSearch)

local PickerScroll = Instance.new("ScrollingFrame")
PickerScroll.Size = UDim2.new(1, 0, 1, -62)
PickerScroll.Position = UDim2.new(0, 0, 0, 62)
PickerScroll.BackgroundTransparency = 1
PickerScroll.BorderSizePixel = 0
PickerScroll.CanvasSize = UDim2.new(0, 0, 0, 0)
PickerScroll.ScrollBarThickness = 3
PickerScroll.ScrollBarImageColor3 = Color3.fromRGB(110, 110, 110)
PickerScroll.Parent = PickerFrame

-- rows are placed by offset; a layout would fight the virtual scroll window

-- --- Bottom bar ---
local BottomBar = Instance.new("Frame")
BottomBar.BackgroundTransparency = 1
BottomBar.Size = UDim2.new(1, 0, 0.060, 0)
BottomBar.Position = UDim2.new(0, 0, 0.934, 0)
BottomBar.BorderSizePixel = 0
BottomBar.Parent = BackFrame

local PageFrame = Instance.new("Frame")
PageFrame.BackgroundTransparency = 1
PageFrame.Size = UDim2.new(1, 0, 1, 0)
PageFrame.BorderSizePixel = 0
PageFrame.Parent = BottomBar

local PageLeft = Instance.new("TextButton")
PageLeft.Size = UDim2.new(0.08, 0, 0.88, 0)
PageLeft.Position = UDim2.new(0.315, 0, 0.5, 0)
PageLeft.AnchorPoint = Vector2.new(0, 0.5)
PageLeft.Parent = PageFrame
styleButton(PageLeft, "<")

local PageLabel = Instance.new("TextBox")
PageLabel.BackgroundColor3 = Color3.new(0, 0, 0)
PageLabel.BackgroundTransparency = 0.12
PageLabel.BorderSizePixel = 0
PageLabel.Size = UDim2.new(0.16, 0, 0.88, 0)
PageLabel.Position = UDim2.new(0.5, 0, 0.5, 0)
PageLabel.AnchorPoint = Vector2.new(0.5, 0.5)
PageLabel.Font = Enum.Font.GothamBold
PageLabel.Text = "1 / 1"
PageLabel.TextColor3 = Color3.new(1, 1, 1)
PageLabel.TextScaled = false
PageLabel.TextSize = 12
PageLabel.ClearTextOnFocus = false
PageLabel.Parent = PageFrame
newCorner(PageLabel)

local PageRight = Instance.new("TextButton")
PageRight.Size = UDim2.new(0.08, 0, 0.88, 0)
PageRight.Position = UDim2.new(0.685, 0, 0.5, 0)
PageRight.AnchorPoint = Vector2.new(1, 0.5)
PageRight.Parent = PageFrame
styleButton(PageRight, ">")

-- favorite page selector (left) + clean deleted favorites (right)
UI.FavPageBtn = Instance.new("TextButton")
UI.FavPageBtn.Size = UDim2.new(0.30, 0, 0.88, 0)
UI.FavPageBtn.Position = UDim2.new(0, 0, 0.5, 0)
UI.FavPageBtn.AnchorPoint = Vector2.new(0, 0.5)
UI.FavPageBtn.Parent = PageFrame
styleButton(UI.FavPageBtn, "Page: Default", 11)
UI.FavPageBtn.TextTruncate = Enum.TextTruncate.AtEnd
UI.FavPageBtn.MouseButton1Click:Connect(function()
    if Fav.openPanel then Fav.openPanel() end
end)

UI.CleanBtn = Instance.new("TextButton")
UI.CleanBtn.Size = UDim2.new(0.30, 0, 0.88, 0)
UI.CleanBtn.Position = UDim2.new(1, 0, 0.5, 0)
UI.CleanBtn.AnchorPoint = Vector2.new(1, 0.5)
UI.CleanBtn.Parent = PageFrame
styleButton(UI.CleanBtn, "Clean Favorites", 11)
UI.CleanBtn.MouseButton1Click:Connect(function()
    local btn = UI.CleanBtn
    if State.cleaningFavorites then return end
    if not Fav.cleanConfirm then
        Fav.cleanConfirm = true
        btn.Text = "CONFIRM?"
        btn.BackgroundColor3 = Color3.fromRGB(255, 140, 30)
        task.delay(3, function()
            if Fav.cleanConfirm and not State.cleaningFavorites and Runtime.alive and Fav.resetCleanButton then
                Fav.resetCleanButton()
            end
        end)
        return
    end
    Fav.cleanConfirm = false
    btn.Text = "Clean Favorites"
    btn.BackgroundColor3 = Color3.new(0, 0, 0)
    if Fav.cleanDeleted then Fav.cleanDeleted() end
end)

local CustomActions = Instance.new("Frame")
CustomActions.BackgroundTransparency = 1
CustomActions.Size = UDim2.new(1, 0, 1, 0)
CustomActions.BorderSizePixel = 0
CustomActions.Visible = false
CustomActions.Parent = BottomBar

local CustomActionsLayout = Instance.new("UIListLayout")
CustomActionsLayout.FillDirection = Enum.FillDirection.Horizontal
CustomActionsLayout.HorizontalAlignment = Enum.HorizontalAlignment.Center
CustomActionsLayout.VerticalAlignment = Enum.VerticalAlignment.Center
CustomActionsLayout.Padding = UDim.new(0, 10)
CustomActionsLayout.Parent = CustomActions

local ApplyAllBtn = Instance.new("TextButton")
ApplyAllBtn.LayoutOrder = 1
ApplyAllBtn.Size = UDim2.new(0, 130, 0.94, 0)
ApplyAllBtn.Parent = CustomActions
styleButton(ApplyAllBtn, "Apply All")
ApplyAllBtn.BackgroundColor3 = Color3.fromRGB(35, 140, 55)

local ClearAllBtn = Instance.new("TextButton")
ClearAllBtn.LayoutOrder = 2
ClearAllBtn.Size = UDim2.new(0, 130, 0.94, 0)
ClearAllBtn.Parent = CustomActions
styleButton(ClearAllBtn, "Clear All")
ClearAllBtn.BackgroundColor3 = Color3.fromRGB(160, 45, 45)

local ResetDefaultBtn = Instance.new("TextButton")
ResetDefaultBtn.LayoutOrder = 3
ResetDefaultBtn.Size = UDim2.new(0, 160, 0.94, 0)
ResetDefaultBtn.Parent = CustomActions
styleButton(ResetDefaultBtn, "Reset Default")
ResetDefaultBtn.BackgroundColor3 = Color3.fromRGB(95, 95, 105)

-- --- Name label (under the panel) ---
local EmoteName = Instance.new("TextLabel")
EmoteName.TextScaled = false
EmoteName.TextSize = 12
EmoteName.AnchorPoint = Vector2.new(0.5, 0)
EmoteName.Position = UDim2.new(0.5, 0, 1.004, 0)
EmoteName.Size = UDim2.new(0.36, 0, 0.032, 0)
EmoteName.BackgroundColor3 = Color3.fromRGB(0, 0, 0)
EmoteName.BackgroundTransparency = 0.15
EmoteName.TextColor3 = Color3.new(1, 1, 1)
EmoteName.Font = Enum.Font.GothamBold
EmoteName.BorderSizePixel = 0
EmoteName.Text = "Select an emote"
EmoteName.Parent = BackFrame
newCorner(EmoteName)

-- --- Sort menu ---
local SortFrame = Instance.new("Frame")
SortFrame.Visible = false
SortFrame.BorderSizePixel = 0
SortFrame.AnchorPoint = Vector2.new(1, 0)
SortFrame.Position = UDim2.new(1, 0, 0.001, 0)
SortFrame.Size = UDim2.new(0.28, 0, 0, 0)
SortFrame.AutomaticSize = Enum.AutomaticSize.Y
SortFrame.BackgroundColor3 = Color3.fromRGB(20, 20, 20)
SortFrame.BackgroundTransparency = 0.1
SortFrame.ZIndex = 100
SortFrame.Parent = BackFrame
newCorner(SortFrame)

local SortList = Instance.new("UIListLayout")
SortList.Padding = UDim.new(0, 2)
SortList.HorizontalAlignment = Enum.HorizontalAlignment.Center
SortList.SortOrder = Enum.SortOrder.LayoutOrder
SortList.Parent = SortFrame

local SortPad = Instance.new("UIPadding")
SortPad.PaddingTop = UDim.new(0, 4)
SortPad.PaddingBottom = UDim.new(0, 4)
SortPad.Parent = SortFrame

local function makeSortOption(order, text, key)
    local b = Instance.new("TextButton")
    b.LayoutOrder = order
    b.Size = UDim2.new(0.94, 0, 0, 28)
    b.BackgroundColor3 = Color3.fromRGB(30, 30, 30)
    b.TextColor3 = Color3.new(1, 1, 1)
    b.Text = text
    b.Font = Enum.Font.GothamBold
    b.TextSize = 13
    b.BorderSizePixel = 0
    b.ZIndex = 101
    b.AutoButtonColor = true
    newCorner(b, 4)
    b.Parent = SortFrame
    b.MouseButton1Click:Connect(function()
        SortFrame.Visible = false
        State.config.SortOrder = key
        SaveConfig()
        State.currentPage = 1
        State.cacheDirty = true
        refreshGrid()
    end)
end

makeSortOption(1, "Favorites First", "favfirst")
makeSortOption(2, "A - Z", "az")
makeSortOption(3, "Z - A", "za")

-- --- Favorite pages panel ---
Fav.ui = {}

Fav.trimName = function(s)
    s = tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", "")
    if #s > 32 then s = s:sub(1, 32) end
    return s
end

Fav.ui.Panel = Instance.new("Frame")
Fav.ui.Panel.Name = "FavoritePagesPanel"
Fav.ui.Panel.Visible = false
Fav.ui.Panel.AnchorPoint = Vector2.new(0.5, 0.5)
Fav.ui.Panel.Position = UDim2.new(0.5, 0, 0.5, 0)
Fav.ui.Panel.Size = UDim2.new(0.62, 0, 0.72, 0)
Fav.ui.Panel.BackgroundColor3 = Color3.fromRGB(18, 18, 22)
Fav.ui.Panel.BackgroundTransparency = 0.04
Fav.ui.Panel.BorderSizePixel = 0
Fav.ui.Panel.Active = true
Fav.ui.Panel.ZIndex = 200
Fav.ui.Panel.Parent = BackFrame
newCorner(Fav.ui.Panel, 8)

Fav.ui.Title = Instance.new("TextLabel")
Fav.ui.Title.BackgroundTransparency = 1
Fav.ui.Title.Position = UDim2.new(0, 14, 0, 10)
Fav.ui.Title.Size = UDim2.new(1, -70, 0, 26)
Fav.ui.Title.Font = Enum.Font.GothamBold
Fav.ui.Title.Text = "FAVORITE PAGES"
Fav.ui.Title.TextColor3 = Color3.new(1, 1, 1)
Fav.ui.Title.TextSize = 14
Fav.ui.Title.TextXAlignment = Enum.TextXAlignment.Left
Fav.ui.Title.Parent = Fav.ui.Panel

Fav.ui.Close = Instance.new("TextButton")
Fav.ui.Close.Size = UDim2.new(0, 28, 0, 28)
Fav.ui.Close.Position = UDim2.new(1, -38, 0, 8)
Fav.ui.Close.Parent = Fav.ui.Panel
styleButton(Fav.ui.Close, "X", 12)
Fav.ui.Close.MouseButton1Click:Connect(function()
    if Fav.closePanel then Fav.closePanel() end
end)

Fav.ui.List = Instance.new("ScrollingFrame")
Fav.ui.List.Name = "PageList"
Fav.ui.List.Position = UDim2.new(0, 12, 0, 44)
Fav.ui.List.Size = UDim2.new(1, -24, 0.45, 0)
Fav.ui.List.BackgroundTransparency = 1
Fav.ui.List.BorderSizePixel = 0
Fav.ui.List.CanvasSize = UDim2.new(0, 0, 0, 0)
Fav.ui.List.AutomaticCanvasSize = Enum.AutomaticSize.Y
Fav.ui.List.ScrollBarThickness = 3
Fav.ui.List.ScrollBarImageColor3 = Color3.fromRGB(110, 110, 110)
Fav.ui.List.Parent = Fav.ui.Panel

Fav.ui.ListLayout = Instance.new("UIListLayout")
Fav.ui.ListLayout.Padding = UDim.new(0, 3)
Fav.ui.ListLayout.SortOrder = Enum.SortOrder.LayoutOrder
Fav.ui.ListLayout.Parent = Fav.ui.List

Fav.ui.NameBox = Instance.new("TextBox")
Fav.ui.NameBox.BackgroundColor3 = Color3.new(0, 0, 0)
Fav.ui.NameBox.BackgroundTransparency = 0.15
Fav.ui.NameBox.BorderSizePixel = 0
Fav.ui.NameBox.Position = UDim2.new(0, 12, 0.62, 0)
Fav.ui.NameBox.Size = UDim2.new(1, -24, 0, 28)
Fav.ui.NameBox.Font = Enum.Font.Gotham
Fav.ui.NameBox.PlaceholderText = "Page name (new or rename)..."
Fav.ui.NameBox.PlaceholderColor3 = Color3.fromRGB(140, 140, 140)
Fav.ui.NameBox.Text = ""
Fav.ui.NameBox.TextColor3 = Color3.new(1, 1, 1)
Fav.ui.NameBox.TextSize = 12
Fav.ui.NameBox.ClearTextOnFocus = false
Fav.ui.NameBox.Parent = Fav.ui.Panel
newCorner(Fav.ui.NameBox, 4)

Fav.ui.BtnRow = Instance.new("Frame")
Fav.ui.BtnRow.BackgroundTransparency = 1
Fav.ui.BtnRow.Position = UDim2.new(0, 12, 0.62, 34)
Fav.ui.BtnRow.Size = UDim2.new(1, -24, 0, 30)
Fav.ui.BtnRow.Parent = Fav.ui.Panel

Fav.ui.BtnLayout = Instance.new("UIListLayout")
Fav.ui.BtnLayout.FillDirection = Enum.FillDirection.Horizontal
Fav.ui.BtnLayout.Padding = UDim.new(0, 6)
Fav.ui.BtnLayout.SortOrder = Enum.SortOrder.LayoutOrder
Fav.ui.BtnLayout.Parent = Fav.ui.BtnRow

Fav.ui.NewBtn = Instance.new("TextButton")
Fav.ui.NewBtn.LayoutOrder = 1
Fav.ui.NewBtn.Size = UDim2.new(0.32, 0, 1, 0)
Fav.ui.NewBtn.Parent = Fav.ui.BtnRow
styleButton(Fav.ui.NewBtn, "New", 12)
Fav.ui.NewBtn.BackgroundColor3 = Color3.fromRGB(0, 110, 200)

Fav.ui.RenameBtn = Instance.new("TextButton")
Fav.ui.RenameBtn.LayoutOrder = 2
Fav.ui.RenameBtn.Size = UDim2.new(0.32, 0, 1, 0)
Fav.ui.RenameBtn.Parent = Fav.ui.BtnRow
styleButton(Fav.ui.RenameBtn, "Rename", 12)
Fav.ui.RenameBtn.BackgroundColor3 = Color3.fromRGB(95, 95, 105)

Fav.ui.DeleteBtn = Instance.new("TextButton")
Fav.ui.DeleteBtn.LayoutOrder = 3
Fav.ui.DeleteBtn.Size = UDim2.new(0.32, 0, 1, 0)
Fav.ui.DeleteBtn.Parent = Fav.ui.BtnRow
styleButton(Fav.ui.DeleteBtn, "Delete", 12)
Fav.ui.DeleteBtn.BackgroundColor3 = Color3.fromRGB(160, 45, 45)

Fav.ui.Hint = Instance.new("TextLabel")
Fav.ui.Hint.BackgroundTransparency = 1
Fav.ui.Hint.Position = UDim2.new(0, 14, 0.62, 70)
Fav.ui.Hint.Size = UDim2.new(1, -28, 0, 18)
Fav.ui.Hint.Font = Enum.Font.Gotham
Fav.ui.Hint.Text = "Default is permanent. Click a page to switch."
Fav.ui.Hint.TextColor3 = Color3.fromRGB(150, 150, 150)
Fav.ui.Hint.TextSize = 10
Fav.ui.Hint.TextXAlignment = Enum.TextXAlignment.Left
Fav.ui.Hint.Parent = Fav.ui.Panel

Fav.ui.NewBtn.MouseButton1Click:Connect(function()
    local mode = State.mode == "animation" and "animation" or "emote"
    local pages = State.favPages[mode]
    local name = Fav.trimName(Fav.ui.NameBox.Text)
    if name == "" then notify("Favorites", "Type a page name first", 2); return end
    if pages.Sets[name] then notify("Favorites", "Page already exists: " .. name, 2); return end
    pages.Sets[name] = {}
    pages.Order[#pages.Order + 1] = name
    table.sort(pages.Order, function(a, b)
        if a == "Default" then return true end
        if b == "Default" then return false end
        return a:lower() < b:lower()
    end)
    Fav.ui.NameBox.Text = ""
    Fav.switchPage(name)
    Fav.renderPanel()
end)

Fav.ui.RenameBtn.MouseButton1Click:Connect(function()
    local mode = State.mode == "animation" and "animation" or "emote"
    local pages = State.favPages[mode]
    local old = pages.Selected
    if old == "Default" then notify("Favorites", "Default cannot be renamed", 2); return end
    local name = Fav.trimName(Fav.ui.NameBox.Text)
    if name == "" then notify("Favorites", "Type a new page name first", 2); return end
    if name == old then notify("Favorites", "That is already the page name", 2); return end
    if pages.Sets[name] then notify("Favorites", "Page already exists: " .. name, 2); return end
    pages.Sets[name] = pages.Sets[old]
    pages.Sets[old] = nil
    for i, n in ipairs(pages.Order) do
        if n == old then pages.Order[i] = name; break end
    end
    pages.Selected = name
    Fav.ui.NameBox.Text = ""
    Fav.saveMode(mode)
    Fav.paintButton()
    Fav.renderPanel()
    notify("Favorites", "Renamed page to: " .. name, 2)
end)

Fav.ui.DeleteBtn.MouseButton1Click:Connect(function()
    local mode = State.mode == "animation" and "animation" or "emote"
    local pages = State.favPages[mode]
    local old = pages.Selected
    if old == "Default" then notify("Favorites", "Default cannot be deleted", 2); return end
    pages.Sets[old] = nil
    for i = #pages.Order, 1, -1 do
        if pages.Order[i] == old then table.remove(pages.Order, i) end
    end
    pages.Selected = "Default"
    if mode == "animation" then State.favAnims = pages.Sets.Default else State.favEmotes = pages.Sets.Default end
    Fav.saveMode(mode)
    rebuildFavLookup()
    State.currentPage = 1
    State.cacheDirty = true
    Fav.ui.NameBox.Text = ""
    Fav.paintButton()
    Fav.renderPanel()
    if ScreenGui.Enabled then refreshGrid() end
    notify("Favorites", "Deleted page: " .. old, 2)
end)

-- ============ GRID POOL ============ --
local buttonPool = {}
local btnDataMap = {}

local function ensurePoolSize(count)
    while #buttonPool < count do
        local i = #buttonPool + 1
        local btn = Instance.new("ImageButton")
        btn.Name = "PoolBtn_" .. i
        btn.BackgroundColor3 = Color3.new(0, 0, 0)
        btn.BackgroundTransparency = 0.5
        btn.BorderSizePixel = 0
        btn.Visible = false
        btn.LayoutOrder = i
        btn.ScaleType = Enum.ScaleType.Crop
        newCorner(btn, 6)

        local fav = Instance.new("ImageButton")
        fav.Name = "favorite"
        fav.Image = FavoriteOff
        fav.AnchorPoint = Vector2.new(0.5, 0.5)
        fav.Size = UDim2.new(0.30, 0, 0.30, 0)
        fav.Position = UDim2.new(0.86, 0, 0.86, 0)
        fav.BorderSizePixel = 0
        fav.BackgroundTransparency = 1
        fav.ZIndex = 3
        fav.Parent = btn

        btn.MouseButton1Click:Connect(function()
            local item = btnDataMap[btn]
            if not item then return end
            if State.mode == "animation" then
                applyAnim(item.data)
                ScreenGui.Enabled = false
            else
                ScreenGui.Enabled = false
                spawnTask(function() playEmote(item.data.name, item.data.id) end)
            end
            EmoteName.Text = item.data.name
        end)

        fav.MouseButton1Click:Connect(function()
            local item = btnDataMap[btn]
            if item then toggleFav(item.data.id, item.data.name, item.data.bundledItems) end
        end)

        btn.MouseEnter:Connect(function()
            local item = btnDataMap[btn]
            if item then EmoteName.Text = item.data.name end
        end)

        btn.Parent = Frame
        buttonPool[i] = btn
    end
end

local function getItemsPerPage()
    local absX = Frame.AbsoluteSize.X
    local absY = Frame.AbsoluteSize.Y
    if absX > 0 and absY > 0 then
        local cols = math.max(1, math.floor((absX - 12) / STEP))
        local rows = math.max(1, math.floor((absY - 4) / STEP))
        return math.max(1, cols * rows)
    end
    return 60
end

-- ============ GRID RENDER ============ --
local function rebuildCombined()
    local list = State.mode == "animation" and State.filteredAnims or State.filteredEmotes
    local favs = State.mode == "animation" and State.favAnims or State.favEmotes
    local lookup = State.mode == "animation" and State.favLookupAnim or State.favLookupEmote

    local normalList = {}
    for i = 1, #list do
        if not lookup[tostring(list[i].id)] then normalList[#normalList + 1] = list[i] end
    end

    local order = State.config.SortOrder or "favfirst"
    if order == "az" then
        table.sort(normalList, function(a, b) return tostring(a.name):lower() < tostring(b.name):lower() end)
        table.sort(favs, function(a, b) return tostring(a.name):lower() < tostring(b.name):lower() end)
    elseif order == "za" then
        table.sort(normalList, function(a, b) return tostring(a.name):lower() > tostring(b.name):lower() end)
        table.sort(favs, function(a, b) return tostring(a.name):lower() > tostring(b.name):lower() end)
    end

    local combined = {}
    if order == "favfirst" then
        for _, v in ipairs(favs) do combined[#combined + 1] = {data = v, isFav = true} end
        for _, v in ipairs(normalList) do combined[#combined + 1] = {data = v, isFav = false} end
    else
        for _, v in ipairs(normalList) do combined[#combined + 1] = {data = v, isFav = false} end
    end
    State.combinedCache = combined
    State.cacheDirty = false
end

updatePageDisplay = function()
    local total = math.max(1, math.ceil(#State.combinedCache / State.itemsPerPage))
    State.totalPages = total
    if State.currentPage > total then State.currentPage = total end
    if State.currentPage < 1 then State.currentPage = 1 end
    if not PageLabel:IsFocused() then
        PageLabel.Text = State.currentPage .. " / " .. total
    end
end

refreshGrid = function()
    State.itemsPerPage = getItemsPerPage()
    ensurePoolSize(State.itemsPerPage)
    if State.cacheDirty then rebuildCombined() end

    local combined = State.combinedCache
    local totalPages = math.max(1, math.ceil(#combined / State.itemsPerPage))
    State.totalPages = totalPages
    if State.currentPage > totalPages then State.currentPage = totalPages end
    if State.currentPage < 1 then State.currentPage = 1 end
    if not PageLabel:IsFocused() then
        PageLabel.Text = State.currentPage .. " / " .. totalPages
    end

    local startIdx = (State.currentPage - 1) * State.itemsPerPage + 1
    local endIdx = math.min(startIdx + State.itemsPerPage - 1, #combined)

    for i = 1, #buttonPool do
        local btn = buttonPool[i]
        local itemIdx = startIdx + i - 1
        if itemIdx <= endIdx and combined[itemIdx] then
            local item = combined[itemIdx]
            btnDataMap[btn] = item
            btn.Visible = true
            if State.mode == "animation" then
                btn.Image = "rbxthumb://type=BundleThumbnail&id=" .. tostring(item.data.id) .. "&w=420&h=420"
            else
                btn.Image = "rbxthumb://type=Asset&id=" .. tostring(item.data.id) .. "&w=150&h=150"
            end
            local fav = btn:FindFirstChild("favorite")
            if fav then fav.Image = item.isFav and FavoriteOn or FavoriteOff end
        else
            btn.Visible = false
            btnDataMap[btn] = nil
        end
    end
end

Frame:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
    local newIPP = getItemsPerPage()
    if newIPP ~= State.itemsPerPage then
        State.itemsPerPage = newIPP
        if ScreenGui.Enabled then refreshGrid() end
    end
end)

-- ============ FAVORITES TOGGLE ============ --
toggleFav = function(id, name, bundled)
    local list = State.mode == "animation" and State.favAnims or State.favEmotes
    local found, idx = false, 0
    for i, v in ipairs(list) do
        if tostring(v.id) == tostring(id) then found, idx = true, i; break end
    end

    if found then
        table.remove(list, idx)
        notify("Favorites", "Removed: " .. tostring(name), 2)
    else
        local entry = {id = id, name = name}
        if State.mode == "animation" then entry.bundledItems = bundled or getBundled(id) end
        table.insert(list, entry)
        notify("Favorites", "Added: " .. tostring(name), 2)
    end

    Fav.saveMode(State.mode)
    rebuildFavLookup()
    refreshGrid()
end

-- ============ FAVORITE PAGES UI / CLEAN ============ --
Fav.paintButton = function()
    local mode = State.mode == "animation" and "animation" or "emote"
    local pages = State.favPages[mode]
    local name = pages and pages.Selected or "Default"
    UI.FavPageBtn.Text = "Page: " .. tostring(name)
end

Fav.switchPage = function(name)
    local mode = State.mode == "animation" and "animation" or "emote"
    local pages = State.favPages[mode]
    if not pages or not pages.Sets[name] then return end
    pages.Selected = name
    if mode == "animation" then
        State.favAnims = pages.Sets[name]
    else
        State.favEmotes = pages.Sets[name]
    end
    Fav.saveMode(mode)
    rebuildFavLookup()
    State.currentPage = 1
    State.cacheDirty = true
    Fav.paintButton()
    if ScreenGui.Enabled then refreshGrid() end
    notify("Favorites", (mode == "animation" and "Animation" or "Emote") .. " page: " .. name, 2)
end

Fav.closePanel = function()
    Fav.ui.Panel.Visible = false
end

Fav.renderPanel = function()
    local mode = State.mode == "animation" and "animation" or "emote"
    local pages = State.favPages[mode]
    Fav.ui.Title.Text = "FAVORITE PAGES - " .. (mode == "animation" and "ANIMATIONS" or "EMOTES")
    for _, child in ipairs(Fav.ui.List:GetChildren()) do
        if child:IsA("TextButton") then child:Destroy() end
    end
    for idx, name in ipairs(pages.Order) do
        local pageName = name
        local list = pages.Sets[pageName] or {}
        local row = Instance.new("TextButton")
        row.Name = "PageRow_" .. idx
        row.LayoutOrder = idx
        row.Size = UDim2.new(1, -4, 0, 30)
        row.BorderSizePixel = 0
        row.BackgroundColor3 = pageName == pages.Selected and Color3.fromRGB(200, 110, 180) or Color3.fromRGB(32, 32, 36)
        row.BackgroundTransparency = pageName == pages.Selected and 0.15 or 0.05
        row.Font = Enum.Font.GothamBold
        row.Text = (pageName == pages.Selected and "  > " or "    ") .. pageName .. "  (" .. #list .. ")"
        row.TextColor3 = Color3.new(1, 1, 1)
        row.TextSize = 12
        row.TextXAlignment = Enum.TextXAlignment.Left
        row.TextTruncate = Enum.TextTruncate.AtEnd
        newCorner(row, 4)
        row.Parent = Fav.ui.List
        row.MouseButton1Click:Connect(function()
            if pageName == pages.Selected then
                Fav.closePanel()
                return
            end
            Fav.switchPage(pageName)
            Fav.closePanel()
        end)
    end
    Fav.ui.List.CanvasPosition = Vector2.new(0, 0)
end

Fav.openPanel = function()
    if State.tab == "custom" then return end
    SortFrame.Visible = false
    Fav.ui.NameBox.Text = ""
    Fav.renderPanel()
    Fav.ui.Panel.Visible = true
end

Fav.resetCleanButton = function()
    Fav.cleanConfirm = false
    UI.CleanBtn.Text = "Clean Favorites"
    UI.CleanBtn.BackgroundColor3 = Color3.new(0, 0, 0)
end

Fav.cleanDeleted = function()
    if State.cleaningFavorites then return end

    local emoteIds = {}
    local animIds = {}
    local ep = State.favPages.emote
    local ap = State.favPages.animation
    if ep then
        for _, list in pairs(ep.Sets) do
            if type(list) == "table" then
                for _, fav in ipairs(list) do
                    local n = fav and tonumber(fav.id)
                    if n and n > 0 then emoteIds[tostring(n)] = true end
                end
            end
        end
    end
    if ap then
        for _, list in pairs(ap.Sets) do
            if type(list) == "table" then
                for _, fav in ipairs(list) do
                    local n = fav and tonumber(fav.id)
                    if n and n > 0 then animIds[tostring(n)] = true end
                end
            end
        end
    end

    local emoteIdList = {}
    for id in pairs(emoteIds) do emoteIdList[#emoteIdList + 1] = id end
    local animIdList = {}
    for id in pairs(animIds) do animIdList[#animIdList + 1] = id end
    local totalChecks = #emoteIdList + #animIdList
    if totalChecks == 0 then
        notify("Clean Favorites", "No favorites to check!", 3)
        Fav.resetCleanButton()
        return
    end

    State.cleaningFavorites = true
    UI.CleanBtn.Text = "0%"
    UI.CleanBtn.BackgroundColor3 = Color3.fromRGB(0, 180, 90)
    notify("Clean Favorites", "Checking " .. totalChecks .. " favorites...", 3)

    spawnTask(function()
        local deletedEmotes = {}
        local deletedAnims = {}
        local checked = 0

        local function updateProgress()
            if UI.CleanBtn and UI.CleanBtn.Parent then
                UI.CleanBtn.Text = math.floor((checked / totalChecks) * 100) .. "%"
            end
        end

        local function getThumbJson(url)
            local body = nil
            local ok, res = pcall(function() return game:HttpGet(url) end)
            if ok and type(res) == "string" and #res > 0 then body = res end
            if not body then
                local ok2, res2 = pcall(function() return HttpService:GetAsync(url) end)
                if ok2 and type(res2) == "string" and #res2 > 0 then body = res2 end
            end
            if not body then return nil end
            local ok3, parsed = pcall(function() return HttpService:JSONDecode(body) end)
            if ok3 and type(parsed) == "table" then return parsed end
            return nil
        end

        local function checkBatch(ids, isBundle, deletedOut)
            local url
            if isBundle then
                url = "https://thumbnails.roblox.com/v1/bundles/thumbnails?bundleIds=" .. table.concat(ids, ",") .. "&size=420x420&format=Png"
            else
                url = "https://thumbnails.roblox.com/v1/assets?assetIds=" .. table.concat(ids, ",") .. "&size=420x420&format=Png"
            end
            local parsed = getThumbJson(url)
            if parsed and type(parsed.data) == "table" then
                for _, entry in ipairs(parsed.data) do
                    local targetId = tostring(entry.targetId)
                    if entry.state == "Blocked" or entry.state == "Error" or not entry.imageUrl or entry.imageUrl == "" then
                        deletedOut[targetId] = true
                    end
                end
            end
            task.wait(0.05)
        end

        local BATCH = 50
        for i = 1, #emoteIdList, BATCH do
            local chunk = {}
            for j = i, math.min(i + BATCH - 1, #emoteIdList) do chunk[#chunk + 1] = emoteIdList[j] end
            checkBatch(chunk, false, deletedEmotes)
            checked = checked + #chunk
            updateProgress()
        end
        for i = 1, #animIdList, BATCH do
            local chunk = {}
            for j = i, math.min(i + BATCH - 1, #animIdList) do chunk[#chunk + 1] = animIdList[j] end
            checkBatch(chunk, true, deletedAnims)
            checked = checked + #chunk
            updateProgress()
        end

        local function prunePages(mode, deletedMap)
            local pages = State.favPages[mode]
            local removed = 0
            if not pages then return 0 end
            for name, list in pairs(pages.Sets) do
                if type(list) == "table" then
                    local newList = {}
                    for _, fav in ipairs(list) do
                        local idKey = fav and fav.id and tostring(fav.id)
                        if idKey and deletedMap[idKey] then
                            removed = removed + 1
                        elseif fav then
                            newList[#newList + 1] = fav
                        end
                    end
                    pages.Sets[name] = newList
                end
            end
            local selected = pages.Selected
            if not pages.Sets[selected] then
                selected = "Default"
                pages.Selected = "Default"
            end
            if mode == "animation" then
                State.favAnims = pages.Sets[selected]
            else
                State.favEmotes = pages.Sets[selected]
            end
            return removed
        end

        local removedEmotes = prunePages("emote", deletedEmotes)
        local removedAnims = prunePages("animation", deletedAnims)
        Fav.saveMode("emote")
        Fav.saveMode("animation")
        rebuildFavLookup()
        State.currentPage = 1
        State.cacheDirty = true
        if ScreenGui.Enabled and State.tab ~= "custom" then
            if SearchBar.Text ~= "" then
                pcall(function() searchItems(SearchBar.Text) end)
            else
                refreshGrid()
            end
        end
        State.cleaningFavorites = false
        Fav.resetCleanButton()
        notify("Clean Favorites", "Removed " .. removedEmotes .. " emote(s) & " .. removedAnims .. " animation(s)", 5)
    end)
end

-- ============ TEXT MATCH ============ --
-- 72k catalog names, typed by hand by thousands of creators, so a strict
-- substring test misses what was meant: "setalxic" returns nothing while
-- "Setalcix" sits in the list. Lowercase is cached per item, the substring pass
-- runs first because it is instant, and an edit-distance pass over the words
-- only runs when that found nothing.
local function normName(s)
    s = tostring(s or ""):lower()
    s = s:gsub("[^%w ]+", " ")
    s = s:gsub("%s+", " ")
    return s:match("^%s*(.-)%s*$")
end

local function lowerName(item)
    local lc = item.__lc
    if not lc then
        lc = tostring(item.name):lower()
        item.__lc = lc
    end
    return lc
end

local function normalName(item)
    local nc = item.__nc
    if not nc then
        nc = normName(item.name)
        item.__nc = nc
    end
    return nc
end

-- Plain Levenshtein on two short strings. 8x8 is 64 cells; this only runs for
-- candidate words of comparable length.
local function editDistance(a, b)
    local la, lb = #a, #b
    if la == 0 then return lb end
    if lb == 0 then return la end
    local prev = {}
    for j = 0, lb do prev[j] = j end
    for i = 1, la do
        local cur = {[0] = i}
        local ca = a:byte(i)
        for j = 1, lb do
            local cost = (ca == b:byte(j)) and 0 or 1
            local m = prev[j] + 1
            local ins = cur[j - 1] + 1
            local sub = prev[j - 1] + cost
            if ins < m then m = ins end
            if sub < m then m = sub end
            cur[j] = m
        end
        prev = cur
    end
    return prev[lb]
end

-- Best similarity between the query and any single word of the name.
-- 1 - distance/length: "setalxic" vs "setalcix" is 2 edits over 8 chars = 0.75.
-- firstOnly skips words that do not start with the query's first letter, which
-- is the difference between scanning 72k names and scanning the few hundred that
-- could possibly match; a mistyped first letter falls back to the full scan.
local function fuzzyWordScore(term, name, firstOnly)
    local best = 0
    local slack = math.max(2, math.floor(#term * 0.4))
    local firstByte = term:byte(1)
    for w in name:gmatch("%S+") do
        if (not firstOnly) or w:byte(1) == firstByte then
            if math.abs(#w - #term) <= slack then
                local sim = 1 - editDistance(term, w) / math.max(#term, #w)
                if sim > best then
                    best = sim
                    if best >= 0.999 then break end
                end
            end
        end
    end
    return best
end

local FUZZY_WORD_MIN = 0.72

-- Score one normalised name. nil = no match at all.
local function matchName(term, name, allowFuzzy, firstOnly)
    if term == "" then return 1 end
    local pos = name:find(term, 1, true)
    if pos then
        return 200 + (pos == 1 and 50 or 0) - math.min(#name, 80) * 0.25
    end
    local tokens, n = {}, 0
    for w in term:gmatch("%S+") do tokens[#tokens + 1] = w; n = n + 1 end
    if n > 1 then
        -- every word of the query has to land somewhere, in any order
        local sum = 0
        for _, w in ipairs(tokens) do
            if name:find(w, 1, true) then
                sum = sum + 1
            elseif allowFuzzy then
                local s = fuzzyWordScore(w, name, firstOnly)
                if s < FUZZY_WORD_MIN then return nil end
                sum = sum + s
            else
                return nil
            end
        end
        return 100 * (sum / n)
    end
    if allowFuzzy then
        local s = fuzzyWordScore(term, name, firstOnly)
        if s >= FUZZY_WORD_MIN then return 100 * s end
    end
    return nil
end

-- ============ SEARCH ============ --
searchItems = function(term)
    local source = State.mode == "animation" and State.animsData or State.emotesData
    local raw = tostring(term or ""):lower()
    local q = normName(raw)
    local mode = State.mode
    State.searchToken = State.searchToken + 1
    local token = State.searchToken

    local function publish(list)
        if State.searchToken ~= token or State.mode ~= mode then return end
        if mode == "animation" then State.filteredAnims = list
        else State.filteredEmotes = list end
        State.normalListCacheVersion = -1
        State.currentPage = 1
        State.cacheDirty = true
        refreshGrid()
    end

    if q == "" then publish(source); return end

    -- ID: exact first, then a prefix scan so a partial id still finds it
    if q:match("^%d+$") then
        local exact, prefixed = {}, {}
        for i = 1, #source do
            local ids = tostring(source[i].id)
            if ids == q then exact[1] = source[i] break end
            if ids:sub(1, #q) == q and #prefixed < 200 then prefixed[#prefixed + 1] = source[i] end
        end
        if #exact > 0 then publish(exact) return end
        if #prefixed > 0 then publish(prefixed) return end
    end

    -- Pass 1: substring on the raw lowercase name, ranked so starts-with wins
    -- and short names beat long ones.
    local hits = {}
    for i = 1, #source do
        local item = source[i]
        local lc = lowerName(item)
        local pos = lc:find(raw, 1, true)
        if pos then
            local sc = 200 + (pos == 1 and 50 or 0) - #lc * 0.25
            if item.official then sc = sc + 5 end
            hits[#hits + 1] = {item = item, score = sc}
        end
    end
    if #hits > 0 then
        table.sort(hits, function(a, b) return a.score > b.score end)
        local out = {}
        for i = 1, math.min(#hits, 400) do out[i] = hits[i].item end
        publish(out)
        return
    end

    -- Pass 2: nothing contained the query, so scan for the nearest name. Chunked
    -- off the frame so the menu keeps painting, and abandoned the moment another
    -- keystroke starts a new search. The first-letter filter makes the common
    -- typo cheap; a mistyped first letter retries with the filter off.
    spawnTask(function()
        local function scan(firstOnly)
            local found = {}
            for i = 1, #source do
                local item = source[i]
                local s = matchName(q, normalName(item), true, firstOnly)
                if s then found[#found + 1] = {item = item, score = s, len = #item.__nc} end
                if i % 4000 == 0 then
                    task.wait()
                    if State.searchToken ~= token then return nil end
                end
            end
            return found
        end
        local found = scan(true)
        if not found then return end
        if #found == 0 then
            found = scan(false)
            if not found then return end
        end
        if State.searchToken ~= token then return end
        table.sort(found, function(a, b)
            if math.abs(a.score - b.score) > 0.01 then return a.score > b.score end
            local ao, bo = a.item.official and 1 or 0, b.item.official and 1 or 0
            if ao ~= bo then return ao > bo end
            return a.len < b.len
        end)
        local out = {}
        for i = 1, math.min(#found, 300) do out[i] = found[i].item end
        publish(out)
    end)
end

-- ============ PAGE NAV ============ --
local function gotoPageNum(num)
    local total = math.max(1, math.ceil(#State.combinedCache / State.itemsPerPage))
    State.currentPage = math.clamp(math.floor(num), 1, total)
    refreshGrid()
end

PageLeft.MouseButton1Click:Connect(function()
    if State.tab == "custom" then return end
    local total = math.max(1, math.ceil(#State.combinedCache / State.itemsPerPage))
    if total <= 1 then return end
    if State.currentPage > 1 then State.currentPage = State.currentPage - 1
    else State.currentPage = total end
    refreshGrid()
end)

PageRight.MouseButton1Click:Connect(function()
    if State.tab == "custom" then return end
    local total = math.max(1, math.ceil(#State.combinedCache / State.itemsPerPage))
    if total <= 1 then return end
    if State.currentPage < total then State.currentPage = State.currentPage + 1
    else State.currentPage = 1 end
    refreshGrid()
end)

PageLabel.Focused:Connect(function()
    local total = math.max(1, math.ceil(#State.combinedCache / State.itemsPerPage))
    PageLabel.Text = tostring(State.currentPage)
    PageLabel.CursorPosition = #PageLabel.Text + 1
end)

PageLabel.FocusLost:Connect(function()
    local num = tonumber((PageLabel.Text:gsub("[^%d]", "")))
    if num then gotoPageNum(num) else refreshGrid() end
end)

-- ============ TABS ============ --
setTab = function(key)
    State.tab = key
    if key == "emote" or key == "animation" then
        State.mode = key
    end
    paintTabs()

    local gridTab = key ~= "custom"
    Frame.Visible = gridTab
    CustomFrame.Visible = (key == "custom")
    PickerFrame.Visible = false
    PageFrame.Visible = gridTab
    CustomActions.Visible = not gridTab
    EmoteName.Visible = gridTab
    if Fav.closePanel then Fav.closePanel() end
    if gridTab and Fav.paintButton then Fav.paintButton() end

    if key == "emote" and #State.emotesData == 0 then
        fetchEmotes()
    elseif key == "animation" and #State.animsData == 0 then
        fetchAnims()
    end

    if key == "custom" then
        refreshCustomLabels()
        EmoteName.Text = "Custom animation slots"
    else
        SearchBar.Text = ""
        if key == "animation" then State.filteredAnims = State.animsData
        else State.filteredEmotes = State.emotesData end
        State.normalListCacheVersion = -1
        State.currentPage = 1
        State.cacheDirty = true
        refreshGrid()
    end
end

-- ============ CUSTOM SLOTS ============ --
local slotRows = {}

refreshCustomLabels = function()
    for slotName, row in pairs(slotRows) do
        local info = State.config.CustomAnimSlots[slotName]
        local label = row:FindFirstChild("CurrentLabel")
        if label then
            if type(info) == "table" and info.name then label.Text = info.name
            else label.Text = "None" end
        end
    end
end

closePicker = function()
    State.pickerSlot = ""
    State.pickerApplying = false
    PickerFrame.Visible = false
    CustomFrame.Visible = true
end

-- Virtual list: every bundle is reachable by scrolling; only visible rows exist.
local PICKER_ROW_H = 30
local PICKER_GAP = 2
local pickerItems = {}
local pickerRows = {}

local function applyPicked(item, row)
    if State.pickerApplying then return end
    State.pickerApplying = true
    local slot = State.pickerSlot
    local label = "  " .. tostring(item.name)
    row.Text = "  Applying..."
    row.TextColor3 = Color3.fromRGB(110, 235, 130)

    spawnTask(function()
        local bundled = item.bundledItems or getBundled(item.id)
        if not bundled then
            row.Text = label
            row.TextColor3 = Color3.fromRGB(235, 235, 235)
            notify("Custom Anim", "No bundle data for: " .. tostring(item.name), 3)
            State.pickerApplying = false
            return
        end

        local ok = applySlotFromBundle(slot, {id = item.id, name = item.name, bundledItems = bundled})
        row.Text = label
        row.TextColor3 = Color3.fromRGB(235, 235, 235)
        State.pickerApplying = false

        if ok then
            refreshCustomLabels()
            if State.config.ActiveAnimMode == "pack" then
                notify("Custom Anim", slot .. " saved (PACK mode paused) - switch mode to preview", 3)
            else
                notify("Custom Anim", slot .. " set from: " .. tostring(item.name), 3)
            end
            closePicker()
        else
            notify("Custom Anim", "Could not extract " .. slot .. " from: " .. tostring(item.name), 3)
        end
    end)
end

local function ensurePickerRows(n)
    while #pickerRows < n do
        local b = Instance.new("TextButton")
        b.BackgroundColor3 = Color3.fromRGB(8, 8, 8)
        b.BackgroundTransparency = 0.05
        b.Size = UDim2.new(1, -4, 0, PICKER_ROW_H - PICKER_GAP)
        b.Font = Enum.Font.Gotham
        b.Text = ""
        b.TextColor3 = Color3.fromRGB(235, 235, 235)
        b.TextSize = 12
        b.TextXAlignment = Enum.TextXAlignment.Left
        b.BorderSizePixel = 0
        b.AutoButtonColor = true
        b.Visible = false
        newCorner(b, 4)
        b.Parent = PickerScroll
        b.MouseButton1Click:Connect(function()
            local idx = b:GetAttribute("itemIndex")
            local item = idx and pickerItems[idx]
            if item then applyPicked(item, b) end
        end)
        pickerRows[#pickerRows + 1] = b
    end
end

local function renderPicker()
    local count = #pickerItems
    PickerScroll.CanvasSize = UDim2.fromOffset(0, count * PICKER_ROW_H)

    local viewH = PickerScroll.AbsoluteSize.Y
    if viewH <= 0 then viewH = 400 end
    local top = PickerScroll.CanvasPosition.Y
    local first = math.max(1, math.floor(top / PICKER_ROW_H))
    local want = math.ceil(viewH / PICKER_ROW_H) + 2
    if first + want - 1 > count then want = math.max(0, count - first + 1) end

    ensurePickerRows(math.max(want, 1))
    for i, b in ipairs(pickerRows) do
        local idx = first + i - 1
        if i <= want and pickerItems[idx] then
            b.Visible = true
            b.Position = UDim2.fromOffset(0, (idx - 1) * PICKER_ROW_H)
            b:SetAttribute("itemIndex", idx)
            b.Text = "  " .. tostring(pickerItems[idx].name)
        else
            b.Visible = false
            b:SetAttribute("itemIndex", nil)
        end
    end
end

local function rebuildPickerList(term)
    local raw = tostring(term or ""):lower()
    local q = normName(raw)
    pickerItems = {}
    local src = State.animsData
    if q == "" then
        for i = 1, #src do pickerItems[i] = src[i] end
    elseif q:match("^%d+$") then
        for i = 1, #src do
            if tostring(src[i].id):sub(1, #q) == q then pickerItems[#pickerItems + 1] = src[i] end
        end
    else
        for i = 1, #src do
            if lowerName(src[i]):find(raw, 1, true) then pickerItems[#pickerItems + 1] = src[i] end
        end
        if #pickerItems == 0 then
            -- nothing contained the query; show the nearest bundle names instead
            -- of an empty box, same rule the main search uses
            local scored = {}
            for i = 1, #src do
                local s = matchName(q, normalName(src[i]), true)
                if s then scored[#scored + 1] = {item = src[i], score = s, len = #src[i].__nc} end
            end
            table.sort(scored, function(a, b)
                if math.abs(a.score - b.score) > 0.01 then return a.score > b.score end
                return a.len < b.len
            end)
            for i = 1, math.min(#scored, 300) do pickerItems[i] = scored[i].item end
        end
    end
    PickerScroll.CanvasPosition = Vector2.new(0, 0)
    renderPicker()
end

openPicker = function(slotName)
    State.pickerSlot = slotName
    State.pickerApplying = false
    PickerTitle.Text = "Pick bundle for: " .. slotName
    PickerSearch.Text = ""
    PickerFrame.Visible = true
    CustomFrame.Visible = false

    if #State.animsData == 0 then
        pickerItems = {}
        renderPicker()
        return
    end
    rebuildPickerList("")
end

local pickerDebounce = nil
PickerSearch:GetPropertyChangedSignal("Text"):Connect(function()
    if pickerDebounce then pcall(function() task.cancel(pickerDebounce) end) end
    pickerDebounce = task.delay(0.3, function()
        rebuildPickerList(PickerSearch.Text)
        pickerDebounce = nil
    end)
end)

PickerScroll:GetPropertyChangedSignal("CanvasPosition"):Connect(function()
    if PickerFrame.Visible then renderPicker() end
end)

PickerScroll:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
    if PickerFrame.Visible then renderPicker() end
end)

PickerBack.MouseButton1Click:Connect(closePicker)

for idx, slotName in ipairs(ANIM_SLOT_NAMES) do
    local row = Instance.new("Frame")
    row.Name = "Row_" .. slotName
    row.LayoutOrder = idx
    row.BackgroundColor3 = Color3.new(0.06, 0.06, 0.06)
    row.BackgroundTransparency = 0.05
    row.Size = UDim2.new(1, 0, 0, 38)
    row.BorderSizePixel = 0
    newCorner(row, 6)
    row.Parent = CustomFrame
    slotRows[slotName] = row

    local slotLabel = Instance.new("TextLabel")
    slotLabel.BackgroundTransparency = 1
    slotLabel.Position = UDim2.new(0, 10, 0, 0)
    slotLabel.Size = UDim2.new(0.16, 0, 1, 0)
    slotLabel.Font = Enum.Font.GothamBold
    slotLabel.Text = slotName
    slotLabel.TextColor3 = Color3.fromRGB(225, 225, 225)
    slotLabel.TextSize = 13
    slotLabel.TextXAlignment = Enum.TextXAlignment.Left
    slotLabel.Parent = row

    local currentLabel = Instance.new("TextLabel")
    currentLabel.Name = "CurrentLabel"
    currentLabel.BackgroundTransparency = 1
    currentLabel.Position = UDim2.new(0.17, 0, 0, 0)
    currentLabel.Size = UDim2.new(0.42, 0, 1, 0)
    currentLabel.Font = Enum.Font.Gotham
    currentLabel.Text = "None"
    currentLabel.TextColor3 = Color3.fromRGB(150, 150, 150)
    currentLabel.TextSize = 11
    currentLabel.TextTruncate = Enum.TextTruncate.AtEnd
    currentLabel.TextXAlignment = Enum.TextXAlignment.Left
    currentLabel.Parent = row

    local removeBtn = Instance.new("TextButton")
    removeBtn.Position = UDim2.new(0.60, 0, 0.12, 0)
    removeBtn.Size = UDim2.new(0.17, 0, 0.76, 0)
    removeBtn.Parent = row
    styleButton(removeBtn, "X")
    removeBtn.BackgroundColor3 = Color3.fromRGB(160, 45, 45)
    removeBtn.TextSize = 12

    local pickBtn = Instance.new("TextButton")
    pickBtn.Position = UDim2.new(0.79, 0, 0.12, 0)
    pickBtn.Size = UDim2.new(0.20, 0, 0.76, 0)
    pickBtn.Parent = row
    styleButton(pickBtn, "Pick")
    pickBtn.BackgroundColor3 = Color3.fromRGB(0, 110, 200)
    pickBtn.TextSize = 12

    pickBtn.MouseButton1Click:Connect(function() openPicker(slotName) end)

    removeBtn.MouseButton1Click:Connect(function()
        if State.applyingAnim then notify("Custom Anim", "Wait for current operation", 3); return end
        State.config.CustomAnimSlots[slotName] = nil
        SaveConfig()
        captureOriginalAnims()
        revertSlotWithFreeze(slotName)
        refreshCustomLabels()
        notify("Custom Anim", "Removed: " .. slotName, 2)
    end)
end

ApplyAllBtn.MouseButton1Click:Connect(function()
    if State.applyingAnim then notify("Custom Anim", "Already applying, please wait...", 3); return end
    local has = false
    for _, info in pairs(State.config.CustomAnimSlots) do
        if type(info) == "table" and info.id then has = true; break end
    end
    if not has then notify("Custom Anim", "No custom slots configured! Pick some first.", 3); return end
    spawnTask(applyAllCustomSlots)
end)

ClearAllBtn.MouseButton1Click:Connect(function()
    if State.applyingAnim then notify("Custom Anim", "Wait for current operation", 3); return end
    State.config.CustomAnimSlots = {}
    SaveConfig()
    captureOriginalAnims()
    revertAllSlotsWithFreeze()
    refreshCustomLabels()
    notify("Custom Anim", "All custom slots cleared & reverted", 3)
end)

ResetDefaultBtn.MouseButton1Click:Connect(function()
    if State.applyingAnim then notify("Custom Anim", "Wait for current operation", 3); return end
    spawnTask(function()
        resetToDefaultAnimations()
        refreshCustomLabels()
        notify("Animation", "Reset to default (owned) animations", 3)
        print("[PinkEmotes] reset to default: pack and custom slots cleared")
    end)
end)

-- ============ TOP BAR EVENTS ============ --

local searchDebounce = nil
SearchBar:GetPropertyChangedSignal("Text"):Connect(function()
    if State.tab == "custom" then return end
    local text = SearchBar.Text
    if #text > 50 then SearchBar.Text = text:sub(1, 50); return end
    if searchDebounce then pcall(function() task.cancel(searchDebounce) end) end
    searchDebounce = task.delay(0.25, function()
        searchItems(SearchBar.Text)
        searchDebounce = nil
    end)
end)

local function paintAutoReapply()
    if State.config.AutoReapplyEnabled then
        ReButton.BackgroundColor3 = Color3.fromRGB(35, 140, 55)
        ReButton.TextColor3 = Color3.new(1, 1, 1)
    else
        ReButton.BackgroundColor3 = Color3.new(0, 0, 0)
        ReButton.TextColor3 = Color3.fromRGB(150, 150, 150)
    end
end

UI.MODE_LABELS = {pack = "PACK", custom = "CUSTOM", both = "BOTH"}
UI.MODE_COLORS = {
    pack = Color3.fromRGB(70, 130, 220),
    custom = Color3.fromRGB(200, 110, 180),
    both = Color3.fromRGB(35, 140, 55),
}

local function paintModeButton()
    local mode = State.config.ActiveAnimMode or "both"
    ModeButton.Text = UI.MODE_LABELS[mode] or "BOTH"
    ModeButton.BackgroundColor3 = UI.MODE_COLORS[mode] or UI.MODE_COLORS.both
    ModeButton.TextColor3 = Color3.new(1, 1, 1)
end

ModeButton.MouseButton1Click:Connect(function()
    local order = {"pack", "custom", "both"}
    local cur = State.config.ActiveAnimMode or "both"
    local idx = 3
    for i, m in ipairs(order) do if m == cur then idx = i; break end end
    local nxt = order[(idx % #order) + 1]
    State.config.ActiveAnimMode = nxt
    SaveConfig()
    paintModeButton()
    notify("Anim Mode", "Active: " .. UI.MODE_LABELS[nxt] .. " (other layer saved, paused)", 2)
    -- rebuild now: stock first, then only the newly active layer(s)
    queueReapplySavedAnimations(true, true)
end)

ReButton.MouseButton1Click:Connect(function()
    State.config.AutoReapplyEnabled = not State.config.AutoReapplyEnabled
    SaveConfig()
    paintAutoReapply()
    local on = State.config.AutoReapplyEnabled
    notify("Auto-Reapply", on and "ON" or "OFF", 2)
    if on then
        -- turning RE on applies the full saved state right away: the
        -- Animation-tab pick and the custom slots together, not just one
        queueReapplySavedAnimations()
    end
end)

-- ============ DATA FETCH ============ --
-- Wrapped in a closure so the loader helpers do not eat the main chunk's
-- local-variable budget (Luau caps a function at 200 locals).
fetchEmotes, fetchAnims = (function()
-- All catalog emotes created by Roblox (creator id 1, asset type 61), baked in as
-- a fallback so the complete set is present before live refresh or cache.
local ROBLOX_OFFICIAL_EMOTES = {
    {3360689775, "Salute"},
    {5915779043, "Applaud"},
    {3360692915, "Tilt"},
    {4849502101, "Sad"},
    {3576968026, "Shrug"},
    {3576686446, "Hello"},
    {3360686498, "Stadium"},
    {3576823880, "Point2"},
    {5230661597, "Bored"},
    {4646306583, "Curtsy"},
    {4689362868, "Sleep"},
    {3716636630, "Monkey"},
    {5104377791, "Hero Landing"},
    {4849499887, "Happy"},
    {5917570207, "Floss Dance"},
    {3576717965, "Shy"},
    {3823158750, "Godlike"},
    {3762654854, "Greatest"},
    {7466046574, "Quiet Waves"},
    {4212496830, "Zombie"},
    {4102315500, "Haha"},
    {3576745472, "Fashionable"},
    {4940597758, "Cower"},
    {4272484885, "Baby Dance"},
    {5915776835, "High Wave"},
    {4049646104, "Line Dance"},
    {5938365243, "Dolphin Dance"},
    {3934986896, "Dizzy"},
    {4940602656, "Jumping Wave"},
    {3994130516, "Bodybuilder"},
    {3994127840, "Celebrate"},
    {5230615437, "Beckon"},
    {7202900159, "Wake Up Call - KSI"},
    {7202898984, "Show Dem Wrists - KSI"},
    {5915782672, "Rock On"},
    {3762641826, "Side to Side"},
    {4940592718, "Confused"},
    {7405123844, "Dancin' Shoes - Twenty One Pilots"},
    {6865013133, "Cha Cha"},
    {7466047578, "Flowing Breeze"},
    {4849487550, "Agree"},
    {4272351660, "Fast Hands"},
    {4212499637, "Dorky Dance"},
    {6869813008, "Samba"},
    {7202896732, "Boxing Punch - KSI"},
    {4849495710, "Disagree"},
    {3716633898, "Twirl"},
    {5915773992, "Break Dance"},
    {4391208058, "Shuffle"},
    {4849497510, "Power Blast"},
    {18524331128, "Shrek Roar"},
    {7422833723, "Saturday Dance - Twenty One Pilots"},
    {7422841700, "On The Outside - Twenty One Pilots"},
    {7422843994, "Up and Down - Twenty One Pilots"},
    {3576747102, "Around Town"},
    {3570535774, "Top Rock"},
    {5895009708, "Jumping Cheer"},
    {3934988903, "Fancy Feet"},
    {7422838770, "Drummer Moves - Twenty One Pilots"},
    {4049634387, "Tree"},
    {3994129128, "Fishing"},
    {3576721660, "Robot"},
    {3934984583, "Get Out"},
    {3576719440, "T"},
    {4646302011, "Air Dance"},
    {3570649048, "Jacks"},
    {6865011755, "Block Partier"},
    {6532844183, "Drum Solo - Royal Blood"},
    {5104374556, "Tantrum"},
    {7466048475, "Swan Dance"},
    {6532155086, "Rock Guitar - Royal Blood"},
    {6533100850, "Rock Star - Royal Blood"},
    {4646306072, "Keeping Time"},
    {4102317848, "Idol"},
    {3576751796, "Louder"},
    {6531538868, "Drum Master - Royal Blood"},
    {10724098896, "Break Dance Face"},
    {10724561821, "Greatest Face"},
    {13694139364, "Man City Scorpion Kick"},
    {16874600526, "BLACKPINK - Lovesick Girls"},
    {18855603653, "BLACKPINK As If It's Your Last"},
    {10724554835, "Flowing Breeze Face"},
    {10724122704, "Dancin Shoes Face"},
    {15963348695, "Mean Girls Dance Break"},
    {10724146852, "Udzals Summoning Face"},
    {14901371589, "BLACKPINK Shut Down - Part 2"},
    {14548711723, "BLACKPINK Pink Venom - Straight to Ya Dome"},
    {10724587450, "Hips Poppin Zara Larsson Face"},
    {9528291779, "Hwaiting (화이팅)"},
    {3696763549, "Heisman Pose"},
    {90569436057900, "Robot M3GAN"},
    {10724750483, "Sad Face"},
    {13422286833, "Man City Bicycle Kick"},
    {10724718533, "Monkey Face"},
    {10724559140, "Godlike Face"},
    {10724784852, "Sneaky Face"},
    {17000058939, "Mini Kong"},
    {9408642191, "Hyperfast 5G Dance Move"},
    {135866886533567, "Hollow Horseman - Float"},
    {16553259683, "BLACKPINK Boombayah Emote"},
    {16181843366, "BLACKPINK Kill This Love"},
    {10724583652, "High Wave Face"},
    {10724762302, "Saturday Dance Face"},
    {10724725042, "On the Outside Face"},
    {10724589591, "Holiday Dance LNX Face"},
    {130046968468383, "Fashion Spin"},
    {10724745555, "Rock Star Royal Blood Face"},
    {16874596971, "BLACKPINK - How You Like That"},
    {9528294735, "Gashina - SUNMI"},
    {4646296016, "Bunny Hop"},
    {10724092508, "Wake Up Call Face"},
    {10724150438, "Twirl Face"},
    {10724775065, "Shuffle Face"},
    {10724542904, "Fancy Feet Face"},
    {10724737263, "Quiet Waves Face"},
    {3236848555, "Borock's Rage"},
    {18855609889, "BLACKPINK Don't know what to do"},
    {10724797869, "T Face"},
    {15679957363, "BLACKPINK LISA Money"},
    {15571539403, "Nicki Minaj Anaconda"},
    {10724137593, "Drummer Moves Face"},
    {4849493309, "Chicken Dance"},
    {10724092960, "Borocks Rage Face"},
    {18305539673, "Vans Ollie"},
    {10724789914, "Superhero Reveal Face"},
    {18526410572, "Vroom Vroom"},
    {10724716280, "Making Faces Face"},
    {10478377385, "Swag Walk"},
    {10724570441, "Happy Idle Alt Face"},
    {10724767724, "Show Dem Wrists Face"},
    {18443271885, "SpongeBob Dance"},
    {14548710952, "BLACKPINK Pink Venom - I Bring the Pain Like…"},
    {10724154153, "Tree Face"},
    {4391211308, "Y"},
    {10724082211, "Blah Blah Face"},
    {16371235025, "Skadoosh Emote - Kung Fu Panda 4"},
    {10724578114, "Hero Landing Face"},
    {10724133813, "Drum Master Royal Blood Face"},
    {10724129066, "Dolphin Dance Face"},
    {10724743832, "Rock On Face"},
    {10724726812, "Panini Dance LNX Face"},
    {14901369589, "BLACKPINK Shut Down - Part 1"},
    {10724591600, "Huddle Face"},
    {10724777226, "Shy Face"},
    {10724787518, "Stadium Face"},
    {10724113524, "Cha Cha Face"},
    {10724126829, "Dizzy Face"},
    {10724712331, "Louder Face"},
    {82163305721376, "NBA Monster Dunk"},
    {10724568814, "Happy Idle Face"},
    {15679958535, "BLACKPINK ROSÉ On The Ground"},
    {10724747951, "Rodeo Dance LNX Face"},
    {18666650035, "Olympic Dismount"},
    {10724782174, "Sleep Face"},
    {10724611182, "Jacks Face"},
    {10724580385, "High Hands Face"},
    {10724780384, "Side to Side Face"},
    {14548709888, "BLACKPINK Pink Venom - Get em Get em Get em"},
    {10724117861, "Cobra Arms Tai Verdes Face"},
    {10724594344, "Hwaiting Face"},
    {15439454888, "BLACKPINK JISOO Flower"},
    {10724103239, "Burberry Bloom Face"},
    {10724087630, "Bodybuilder Face"},
    {15571536896, "Nicki Minaj That's That Super Bass Emote"},
    {13694140956, "Man City Backflip"},
    {10724722774, "Old Town Road Dance LNX Face"},
    {10724429547, "Tantrum Face"},
    {10724158202, "Top Rock Face"},
    {10724769921, "Shrug Face"},
    {11309309359, "MANIAC - Stray Kids"},
    {10724754724, "Samba Face"},
    {10724792751, "Swan Dance Face"},
    {10724115841, "Chicken Dance Face"},
    {10724720732, "Na Na Na Face"},
    {10724739787, "Robot Face"},
    {10724707416, "Lasso Turn Tai Verdes Face"},
    {10724100901, "Bunny Hop Face"},
    {4390121879, "Sandwich Dance"},
    {10724681291, "Jumping Cheer Face"},
    {3696764866, "Cha-Cha"},
    {10724734962, "Power Blast Face"},
    {10724703650, "Keeping Time Face"},
    {9983549160, "You can't sit with us - Sunmi"},
    {79312439851071, "Chappell Roan HOT TO GO!"},
    {10724119906, "Curtsy Face"},
    {16553262614, "BLACKPINK DDU-DU DDU-DU"},
    {9528286240, "Annyeong (안녕)"},
    {10724107909, "Burberry Reflex Face"},
    {10724701566, "Jumping Wave Face"},
    {10724140712, "Drum Solo Royal Blood Face"},
    {3821527813, "Swish"},
    {10724764698, "Shiver Face"},
    {10724795160, "Swish Face"},
    {10724551787, "Floss Dance Face"},
    {15439457146, "BLACKPINK JENNIE You and Me"},
    {10724077540, "Baby Dance Face"},
    {10724549462, "Fishing Face"},
    {10724095946, "Boxing Punch Face"},
    {3696757129, "Hype Dance"},
    {10724545513, "Fashionable Face"},
    {10724609066, "It Aint My Fault Zara Larsson Face"},
    {10724083642, "Y Face"},
    {10724757383, "Sandwhich Dance Face"},
    {10724563898, "Haha Face"},
    {10724547467, "Fast Hands Face"},
    {10724606884, "Idol Face"},
    {3576754235, "Sneaky"},
    {3696759798, "Superhero Reveal"},
    {10724142022, "Up and Down Face"},
    {76228547293788, "Thanos Happy Jump"},
    {3307604888, "Ud'zal's Summoning"},
    {10724124755, "Disagree Face"},
    {10724539752, "Drum Solo Royal Blood Face"},
    {10724105474, "Burberry Gem Face"},
    {10724596932, "Hype Dance Face"},
    {10724098469, "Victory ### #### Face"},
    {10724111025, "Celebrate Face"},
    {10724572119, "Heisman Pose Face"},
    {10724599687, "Hyperfast 5G Dance Move Face"},
    {10724574725, "Hello Face"},
    {16181840356, "BLACKPINK Ice Cream"},
    {10724709841, "Line Dance Face"},
    {10724435211, "Take Me Under Zara Larsson Face"},
    {10724732638, "Point 2 Face"},
    {10724556943, "Get Out Face"},
    {10724752755, "Salute Face"},
    {10724566501, "Happy Face"},
    {3696761354, "Air Guitar"},
    {10724425256, "Tilt Face"},
    {10724090645, "Bored Face"},
    {5915780563, "Country Line Dance - Lil Nas X (LNX)"},
    {10724080069, "Beckon Face"},
    {10724741789, "Rock Guitar Royal Blood Face"},
    {10724130955, "Dorky Dance Face"},
}

-- ============ DATA NORMALIZATION ============ --
local function extractRawList(decoded)
    if type(decoded) ~= "table" then return nil end
    local list = decoded.data
    if type(list) ~= "table" then list = decoded end
    return list
end

local function normalizeEmoteItems(decoded)
    local list = extractRawList(decoded)
    local out, seen = {}, {}
    if type(list) ~= "table" then return out end
    for _, item in ipairs(list) do
        local id, name, official
        if type(item) == "table" then
            if item.id ~= nil then
                id = tonumber(item.id)
                name = item.name
                official = item.official == true
            elseif item[1] ~= nil then
                id = tonumber(item[1])
                name = item[2]
                official = item[3] == true
            end
        end
        if id and id > 0 and not seen[id] then
            seen[id] = true
            out[#out + 1] = {
                id = id,
                name = name or ("Emote_" .. id),
                official = official or nil,
            }
        end
    end
    return out
end

local function normalizeAnimItems(decoded)
    local list = extractRawList(decoded)
    local out, seen = {}, {}
    if type(list) ~= "table" then return out end
    for _, item in ipairs(list) do
        if type(item) == "table" then
            local id = tonumber(item.id)
            if id and id > 0 and not seen[id] then
                seen[id] = true
                out[#out + 1] = {
                    id = id,
                    name = item.name or ("Anim_" .. id),
                    bundledItems = item.bundledItems,
                }
            end
        end
    end
    return out
end

local function readCacheJson(fileName)
    local body = loadRawFile(fileName)
    if not body then return nil end
    local ok, decoded = pcall(function() return HttpService:JSONDecode(body) end)
    if ok and type(decoded) == "table" then return decoded end
    return nil
end

local function httpGetBody(url)
    local ok, body = pcall(function() return game:HttpGet(url) end)
    if ok and type(body) == "string" and body ~= "" then return body end
    local ok2, body2 = pcall(function() return HttpService:GetAsync(url) end)
    if ok2 and type(body2) == "string" and body2 ~= "" then return body2 end
    return nil
end

local function httpGetJson(url)
    local body = httpGetBody(url)
    if not body then return nil, nil end
    local ok, decoded = pcall(function() return HttpService:JSONDecode(body) end)
    if ok and type(decoded) == "table" then return decoded, body end
    return nil, nil
end

-- official Roblox emotes lead the list (flagged so search breaks ties toward them),
-- followed by every catalog emote not already in that set.
local function rebuildEmoteData()
    local officialNames = {}
    for _, item in ipairs(State.emoteRobloxData) do
        local id = tonumber(item.id)
        if id then officialNames[id] = item.name end
    end

    local merged, seen = {}, {}
    local function addItem(idValue, name, official)
        local id = tonumber(idValue)
        if not id or id <= 0 or seen[id] then return end
        seen[id] = true
        merged[#merged + 1] = {
            id = id,
            name = name or ("Emote_" .. id),
            official = official or nil,
        }
    end

    for _, pair in ipairs(ROBLOX_OFFICIAL_EMOTES) do
        local id = tonumber(pair[1])
        addItem(id, officialNames[id] or pair[2], true)
    end
    for _, item in ipairs(State.emoteRobloxData) do
        addItem(item.id, item.name, true)
    end
    for _, item in ipairs(State.emoteMainData) do
        addItem(item.id, item.name, false)
    end
    State.emotesData = merged
end

local function rebuildAnimData()
    local merged, seen = {}, {}
    local function addList(list)
        for _, item in ipairs(list) do
            local id = tonumber(item.id)
            if id and id > 0 then
                local existing = seen[id]
                if not existing then
                    local copy = {
                        id = id,
                        name = item.name or ("Anim_" .. id),
                        bundledItems = item.bundledItems,
                    }
                    seen[id] = copy
                    merged[#merged + 1] = copy
                elseif not existing.bundledItems and item.bundledItems then
                    existing.bundledItems = item.bundledItems
                end
            end
        end
    end
    addList(State.animPublicData)
    addList(State.animOffsaleData)
    State.animsData = merged
end

local function applyEmoteData()
    State.normalListCacheVersion = -1
    State.cacheDirty = true
    local searching = type(SearchBar) == "Instance"
        and State.tab == "emote" and State.mode == "emote" and SearchBar.Text ~= ""
    if searching then
        -- a fetch landing mid-search re-applies the query instead of snapping
        -- the grid back to the full list under the term still in the box
        pcall(function() searchItems(SearchBar.Text) end)
    else
        State.filteredEmotes = State.emotesData
        if type(ScreenGui) == "Instance" and ScreenGui.Enabled and State.tab == "emote" then
            refreshGrid()
        end
    end
end

local function applyAnimData()
    State.normalListCacheVersion = -1
    State.cacheDirty = true
    local searching = type(SearchBar) == "Instance"
        and State.tab == "animation" and State.mode == "animation" and SearchBar.Text ~= ""
    if searching then
        pcall(function() searchItems(SearchBar.Text) end)
    else
        State.filteredAnims = State.animsData
        if type(ScreenGui) == "Instance" and ScreenGui.Enabled and State.tab == "animation" then
            refreshGrid()
        end
    end
end

local function fetchEmotes()
    if State.emoteFetchRunning then return end
    State.emoteFetchRunning = true
    State.isLoadingEmotes = true

    -- cache first: paint from disk without touching the network
    local cachedMain = normalizeEmoteItems(readCacheJson(Catalog.emoteCache))
    if #cachedMain > 0 then State.emoteMainData = cachedMain end
    local cachedRoblox = normalizeEmoteItems(readCacheJson(Catalog.robloxEmoteCache))
    if #cachedRoblox > 0 then State.emoteRobloxData = cachedRoblox end
    rebuildEmoteData()
    applyEmoteData()
    State.isLoadingEmotes = false

    -- refresh in the background; retry every 3s until each source answers.
    -- cache + baked official list keep the tab usable offline.
    spawnTask(function()
        local needMain, needRoblox = true, true
        while Runtime.alive and (needMain or needRoblox) do
            local changed = false
            if needMain then
                local decoded, body = httpGetJson(EMOTE_URL)
                local list = normalizeEmoteItems(decoded)
                if #list > 0 then
                    State.emoteMainData = list
                    if body then saveRawFile(Catalog.emoteCache, body) end
                    needMain = false
                    changed = true
                end
            end
            if needRoblox then
                local decoded, body = httpGetJson(Catalog.robloxEmoteUrl)
                local list = normalizeEmoteItems(decoded)
                if #list > 0 then
                    State.emoteRobloxData = list
                    if body then saveRawFile(Catalog.robloxEmoteCache, body) end
                    needRoblox = false
                    changed = true
                end
            end
            if changed and Runtime.alive then
                rebuildEmoteData()
                applyEmoteData()
            end
            if needMain or needRoblox then
                if Runtime.alive then task.wait(3) end
            end
        end
        if Runtime.alive then State.emoteFetchRunning = false end
    end)
end

local function fetchAnims()
    if State.animFetchRunning then return end
    State.animFetchRunning = true

    local cachedPub = normalizeAnimItems(readCacheJson(Catalog.animCache))
    if #cachedPub > 0 then State.animPublicData = cachedPub end
    local cachedOff = normalizeAnimItems(readCacheJson(Catalog.animOffCache))
    if #cachedOff > 0 then State.animOffsaleData = cachedOff end
    rebuildAnimData()
    applyAnimData()
    State.isLoadingAnims = (#State.animsData == 0)

    spawnTask(function()
        local needPub, needOff = true, true
        while Runtime.alive and (needPub or needOff) do
            local changed = false
            if needPub then
                local decoded, body = httpGetJson(ANIM_URL)
                local list = normalizeAnimItems(decoded)
                if #list > 0 then
                    State.animPublicData = list
                    if body then saveRawFile(Catalog.animCache, body) end
                    needPub = false
                    changed = true
                end
            end
            if needOff then
                local decoded, body = httpGetJson(Catalog.animOffUrl)
                local list = normalizeAnimItems(decoded)
                if #list > 0 then
                    State.animOffsaleData = list
                    if body then saveRawFile(Catalog.animOffCache, body) end
                    needOff = false
                    changed = true
                end
            end
            if changed and Runtime.alive then
                rebuildAnimData()
                applyAnimData()
            end
            State.isLoadingAnims = false
            if needPub or needOff then
                if Runtime.alive then task.wait(3) end
            end
        end
        if Runtime.alive then State.animFetchRunning = false end
    end)
end

return fetchEmotes, fetchAnims
end)()

-- ============ SHOW / HIDE ============ --
local inputconnect = nil
local menuToggleDebounce = false

local function showMenu()
    ScreenGui.Enabled = true
    GuiService:SetEmotesMenuOpen(false)
    SortFrame.Visible = false
    if Fav.closePanel then Fav.closePanel() end
    paintAutoReapply()
    paintModeButton()
    if State.tab == "custom" then refreshCustomLabels() end
    refreshGrid()

    if inputconnect then pcall(function() inputconnect:Disconnect() end) end
    inputconnect = trackConn(UserInputService.InputBegan:Connect(function(input, processed)
        if processed then return end
        if input.UserInputType ~= Enum.UserInputType.MouseButton1 then return end
        local mousePos = UserInputService:GetMouseLocation()
        local inset = GuiService:GetGuiInset()
        local px = mousePos.X
        local py = mousePos.Y - inset.Y
        local framePos = BackFrame.AbsolutePosition
        local frameSize = BackFrame.AbsoluteSize
        if px < framePos.X or px > framePos.X + frameSize.X or py < framePos.Y or py > framePos.Y + frameSize.Y then
            ScreenGui.Enabled = false
        end
    end))
end

ScreenGui:GetPropertyChangedSignal("Enabled"):Connect(function()
    if ScreenGui.Enabled then
        showMenu()
    else
        SortFrame.Visible = false
        if Fav.closePanel then Fav.closePanel() end
        if PickerFrame.Visible then closePicker() end
        if inputconnect then pcall(function() inputconnect:Disconnect() end); inputconnect = nil end
    end
end)

local MENU_ACTION = "PinkEmotes Menu"
Runtime.unbind[#Runtime.unbind + 1] = MENU_ACTION

ContextActionService:BindCoreActionAtPriority(MENU_ACTION, function(_, state)
    if state ~= Enum.UserInputState.Begin then return Enum.ContextActionResult.Pass end
    if menuToggleDebounce then return Enum.ContextActionResult.Sink end
    menuToggleDebounce = true
    ScreenGui.Enabled = not ScreenGui.Enabled
    task.delay(0.2, function() menuToggleDebounce = false end)
    return Enum.ContextActionResult.Sink
end, true, 2001, Enum.KeyCode.Comma)

-- ============ CHARACTER LIFECYCLE ============ --
local function onCharacterAdded(char)
    local hum = char:WaitForChild("Humanoid", 15)
    if not hum then return end

    currentLoadId = currentLoadId + 1
    cleanupAllTracks()
    loadedTracks = {}
    State.applyingAnim = false
    originalAnimData = nil
    -- a snapshot from the previous body is meaningless; walking around frozen is worse
    frozenSnapshot = nil

    -- Wait first, then read the switch: on the initial execute this handler is
    -- spawned before INIT loads the saved config / last animation, so reading
    -- the defaults here used to skip the restore for that first character.
    task.wait(1)
    -- at execute time the catalog fetch may still be running in INIT;
    -- restoring before it lands resolves legacy slots against an empty
    -- cache and marks the character restored, suppressing the real restore
    local loadDeadline = os.clock() + 15
    while State.isLoadingAnims and os.clock() < loadDeadline do
        task.wait(0.2)
    end
    if State.config.AutoReapplyEnabled or not restoredOnce then
        -- respawn restore (RE on), plus the execute-before-spawn case: if the
        -- INIT restore found no character yet, this spawn is its first chance
        queueReapplySavedAnimations(not State.config.AutoReapplyEnabled)
    end

    task.wait(0.6)
    refreshCustomLabels()

    trackConn(hum.Died:Connect(function()
        currentLoadId = currentLoadId + 1
        cleanupAllTracks()
        loadedTracks = {}
        State.applyingAnim = false
    end))
end

if player.Character then
    spawnTask(function() onCharacterAdded(player.Character) end)
end
trackConn(player.CharacterAdded:Connect(onCharacterAdded))

-- ============ INIT ============ --
spawnTask(function()
    LoadConfig()
    paintModeButton()
    paintTabs()

    State.favPages.emote = Fav.loadPages("emote", State.favFileName)
    State.favPages.animation = Fav.loadPages("animation", State.favAnimFileName)
    State.favEmotes = State.favPages.emote.Sets[State.favPages.emote.Selected] or {}
    State.favAnims = State.favPages.animation.Sets[State.favPages.animation.Selected] or {}

    rebuildFavLookup()
    Fav.paintButton()
    loadLastAnim()
    fetchEmotes()
    fetchAnims()
    local initDeadline = os.clock() + 15
    while Runtime.alive and State.isLoadingAnims and os.clock() < initDeadline do
        task.wait(0.1)
    end
    if Runtime.alive then
        healSavedBundles()
    end

    -- Execute-time restore: put back the last-used pack/custom/mode now that
    -- config, the saved pack, AND the anims cache are all loaded. Rebuild
    -- force: the spawn handler may already have restored this character
    -- during the catalog fetch (its 1s wait races the HttpGets), and the
    -- dedupe window must not suppress the fully-resolved restore.
    -- RE still governs later respawns.
    print("[PinkEmotes] restoring last-used animations (mode=" .. tostring(State.config.ActiveAnimMode) .. ")")
    queueReapplySavedAnimations(true, true)
    refreshCustomLabels()
    State.cacheDirty = true
    refreshGrid()

    notify("PinkWards", "Emote grid loaded - press , to open", 4)
end)

_G.PinkEmotesCleanup = function()
    shutdown()
    getgenv().PinkEmotes = nil
    _G.PinkEmotesCleanup = nil
    _G.PinkEmotesRunning = nil
    _G.EmotesGUIRunning = nil
    if _G.__PinkEmotesShutdown == shutdown then
        _G.__PinkEmotesShutdown = nil
    end
end

-- Public handles: play an emote or apply a bundle from outside the menu.
getgenv().PinkEmotes = {
    play = function(name, id) return playEmote(name, id) end,
    applyAnim = function(data) return applyAnim(data) end,
    reapply = function() return queueReapplySavedAnimations(true) end,
    setMode = function(m)
        if m ~= "pack" and m ~= "custom" and m ~= "both" then return false end
        State.config.ActiveAnimMode = m
        SaveConfig()
        paintModeButton()
        queueReapplySavedAnimations(true, true)
        return true
    end,
    mode = function() return State.config.ActiveAnimMode end,
    resetDefault = function() return resetToDefaultAnimations() end,
    open = function() ScreenGui.Enabled = true end,
    close = function() ScreenGui.Enabled = false end,
}

-- ============ TRIP / STIFF-POSE RECOVERY ============ --
-- IY trip = humanoid:ChangeState(FallingDown) + root velocity; `trip <n> true` also sets
-- PlatformStand for 1.5s. Two things then leave you stiff on your feet:
--   1. the character's Animate controller keeps the last emote (Action priority) playing,
--   2. the freeze pass in this build anchors every BasePart and sets PlatformStand, so the
--      humanoid lands holding a pose with no idle/walk/run tracks running.
-- This block kills the emote on the falling edge, then watches the state machine and forces
-- Animate to restart until core tracks are actually playing again.

local recoveryBusy = false
-- a game that legitimately runs no idle tracks would otherwise get a reset every poll tick
local lastResetAt = -10

local function trackCount(hum)
    local animator = hum and hum:FindFirstChildOfClass("Animator")
    if not animator then return 0 end
    local ok, tracks = pcall(function() return animator:GetPlayingAnimationTracks() end)
    return (ok and #tracks) or 0
end

local function killTracks(hum, keepCore)
    pcall(function()
        local animator = hum:FindFirstChildOfClass("Animator")
        if not animator then return end
        for _, track in ipairs(animator:GetPlayingAnimationTracks()) do
            local p = track.Priority
            if not keepCore or (p ~= Enum.AnimationPriority.Core and p ~= Enum.AnimationPriority.Idle) then
                pcall(function() track:Stop(0); track:Destroy() end)
            end
        end
    end)
    pcall(cleanupAllTracks)
end

-- ============ LOCOMOTION FALLBACK ============ --
-- When Animate stops producing idle/walk/run there is no call that forces it back: the
-- animation assets live in that script's folder and only it plays them. Instead of leaving
-- the body rigid, load the same ids straight off the character's Animate folder and drive
-- them here. The moment Animate plays anything again, this steps out of the way.
local FALLBACK_ASSETS = {
    idle = "rbxassetid://507766666",
    run  = "rbxassetid://507777826",
}

local fallback = { tracks = {}, active = false, announced = false, attempts = 0 }

local function collectFallbackIds(char, slot)
    local ids = {}
    local animate = char and char:FindFirstChild("Animate")
    local folder = animate and animate:FindFirstChild(slot)
    if folder then
        for _, anim in ipairs(folder:GetChildren()) do
            if anim:IsA("Animation") and anim.AnimationId ~= "" then
                ids[#ids + 1] = anim.AnimationId
            end
        end
    end
    if #ids == 0 and FALLBACK_ASSETS[slot] then
        ids[1] = FALLBACK_ASSETS[slot]
    end
    return ids
end

local function buildFallback(char, hum)
    local animator = hum:FindFirstChildOfClass("Animator")
    if not animator then return false end
    fallback.tracks = {}
    for _, slot in ipairs({"idle", "run"}) do
        local made = {}
        for _, id in ipairs(collectFallbackIds(char, slot)) do
            local anim = Instance.new("Animation")
            anim.AnimationId = id
            local ok, track = pcall(function() return animator:LoadAnimation(anim) end)
            anim:Destroy()
            if ok and typeof(track) == "Instance" then
                track.Looped = true
                track.Priority = (slot == "idle") and Enum.AnimationPriority.Idle
                    or Enum.AnimationPriority.Movement
                made[#made + 1] = track
            end
        end
        fallback.tracks[slot] = made
    end
    return #fallback.tracks.idle > 0
end

local function fallbackOwns()
    local n = 0
    for _, list in pairs(fallback.tracks) do
        for _, track in ipairs(list) do
            if track.IsPlaying then n = n + 1 end
        end
    end
    return n
end

stopFallback = function()
    for _, list in pairs(fallback.tracks) do
        for _, track in ipairs(list) do
            pcall(function() track:Stop(0.15) end)
        end
    end
    fallback.tracks = {}
    fallback.active = false
end

local function syncFallback(hum)
    if not fallback.active then return end
    local moving = hum.MoveDirection.Magnitude > 0.1
    for _, track in ipairs(fallback.tracks.idle or {}) do
        if moving then
            pcall(function() track:Stop(0.2) end)
        elseif not track.IsPlaying then
            pcall(function() track:Play(0.2) end)
        end
    end
    for _, track in ipairs(fallback.tracks.run or {}) do
        if moving then
            if not track.IsPlaying then pcall(function() track:Play(0.2) end) end
        else
            pcall(function() track:Stop(0.2) end)
        end
    end
end

local function ensureFallback()
    local char, hum = getChar()
    if not char or not hum then return end
    if fallback.active then return end
    if not buildFallback(char, hum) then return end
    fallback.active = true
    syncFallback(hum)
    if not fallback.announced then
        fallback.announced = true
        warn("[PinkEmotes] Animate produced no tracks after recovery - fallback locomotion is " ..
             "running. Run getgenv().PinkEmotes.diag() and send the output.")
    end
end

-- Restart the character's Animate controller. A Disabled flip tears down the old script
-- context and starts a new one, which is the only thing that reloads idle/walk/run after
-- the tracks were stopped underneath it.
reloadAnimate = function(char, force)
    if not char then return false end
    local hum = char:FindFirstChildOfClass("Humanoid")
    -- Animate owns the GettingUp track. Flipping it mid-fall deletes the get-up animation
    -- and the body snaps upright: that reads as the script fighting the trip.
    if not force and isTripping(hum) then return false end
    local animate = char:FindFirstChild("Animate")
    if not animate then return false end
    pcall(function() animate.Disabled = true end)
    task.wait(0.06)
    pcall(function() animate.Disabled = false end)
    task.wait(0.06)
    return true
end

local function hardReset(forceGetUp, allowTrip)
    local char, hum = getChar()
    if not char or not hum then return false end
    if hum.Health <= 0 then return false end
    if not allowTrip and isTripping(hum) then return false end

    killTracks(hum, false)

    -- unfreezeCharacter restores WalkSpeed/JumpPower from the snapshot. Clearing
    -- PlatformStand alone leaves WalkSpeed at 0 and that is the "heavy" walk.
    pcall(unfreezeCharacter)
    pcall(function() if hum.PlatformStand then hum.PlatformStand = false end end)
    pcall(function() hum.AutoRotate = true end)
    -- clean up parts left anchored by a build before this one stopped using Anchored
    pcall(function()
        for _, part in ipairs(char:GetDescendants()) do
            if part:IsA("BasePart") and part.Anchored then part.Anchored = false end
        end
    end)

    reloadAnimate(char, true)

    if forceGetUp then
        pcall(function() hum:ChangeState(Enum.HumanoidStateType.GettingUp) end)
        task.wait(0.22)
    end
    pcall(function() hum:ChangeState(Enum.HumanoidStateType.Running) end)
    task.wait(0.12)

    -- still nothing playing after the reload: one more flip, this time after the state push
    if trackCount(hum) == 0 then
        reloadAnimate(char, true)
    end
    return true
end

local function guardedReset(forceGetUp, allowTrip)
    if recoveryBusy then return end
    if (os.clock() - lastResetAt) < 1.2 then return end
    recoveryBusy = true
    lastResetAt = os.clock()
    pcall(hardReset, forceGetUp, allowTrip)
    recoveryBusy = false
end

local FALL_STATES = {
    [Enum.HumanoidStateType.FallingDown] = true,
    [Enum.HumanoidStateType.Ragdoll] = true,
}

-- Emotes are the only Action-priority tracks this build creates. Dropping them on the
-- falling edge lets the humanoid's own fall/get-up animation come through untouched.
local function stopEmoteTracks(hum)
    local animator = hum and hum:FindFirstChildOfClass("Animator")
    if not animator then return end
    local ok, tracks = pcall(function() return animator:GetPlayingAnimationTracks() end)
    if not ok then return end
    for _, track in ipairs(tracks) do
        local p = track.Priority
        if p == Enum.AnimationPriority.Action
            or p == Enum.AnimationPriority.Action2
            or p == Enum.AnimationPriority.Action3
            or p == Enum.AnimationPriority.Action4 then
            pcall(function() track:Stop(0.1) end)
        end
    end
    pcall(cleanupAllTracks)
end

local function superviseHumanoid(hum)
    if not hum then return end

    trackConn(hum.StateChanged:Connect(function(_, newState)
        -- A trip belongs to the humanoid. Nothing here touches state, velocity or tracks
        -- while one is playing out: forcing GettingUp mid-fall is what made it feel like
        -- something was fighting IY. Only after the body is back up do we look at it.
        if FALL_STATES[newState] then
            -- an emote runs at Action priority and outranks the fall animation, so the body
            -- lands holding the pose. Drop only the emote tracks; leave core/idle alone.
            stopEmoteTracks(hum)
            stopFallback()
            fallback.attempts = 0
        elseif newState == Enum.HumanoidStateType.Running
            or newState == Enum.HumanoidStateType.Landed then
            if fallback.active then syncFallback(hum) end
        end
    end))

    trackConn(hum.Died:Connect(function()
        recoveryBusy = false
        stopFallback()
        fallback.attempts = 0
    end))
end

-- Poll covers the trip that lands before this script loads, plus the PlatformStand that
-- IY's volatile trip and this build's freeze pass both leave behind.
local standSince, fallSince, applySince, stiffSince = nil, nil, nil, nil
local APPLY_STUCK_AFTER = 10

spawnTask(function()
    while Runtime.alive and task.wait(0.2) do
        pcall(function()
            local char, hum = getChar()
            if not char or not hum or hum.Health <= 0 then
                standSince, fallSince, applySince = nil, nil, nil
                return
            end

            -- a crashed apply pass leaves this true forever and every branch below skips
            if State.applyingAnim then
                applySince = applySince or os.clock()
                if (os.clock() - applySince) > APPLY_STUCK_AFTER then
                    State.applyingAnim = false
                    applySince = nil
                end
            else
                applySince = nil
            end

            if hum.PlatformStand and not State.applyingAnim
            and not FALL_STATES[hum:GetState()] then
                standSince = standSince or os.clock()
                if (os.clock() - standSince) > 2.0 then
                    -- clearing PlatformStand is not a state fight, it is putting back what
                    -- the apply freeze took. No ChangeState here.
                    pcall(function()
                        hum.PlatformStand = false
                        local snap = frozenSnapshot
                        frozenSnapshot = nil
                        Runtime.frozen = nil
                        if snap then
                            hum.WalkSpeed = snap.walk
                            hum.JumpPower = snap.jump
                        end
                    end)
                    standSince = nil
                end
            else
                standSince = nil
            end

            local state = hum:GetState()
            if FALL_STATES[state] then
                fallSince = fallSince or os.clock()
                -- five seconds of FallingDown is not a trip any more, the body is wedged
                if (os.clock() - fallSince) > 5.0 then
                    guardedReset(true, true)
                    fallSince = nil
                end
            else
                fallSince = nil
                local grounded = (state == Enum.HumanoidStateType.Running)
                    or (state == Enum.HumanoidStateType.Landed)
                if grounded and not State.applyingAnim then
                    local ours = fallbackOwns()
                    local others = trackCount(hum) - ours
                    if fallback.active then syncFallback(hum) end
                    if others <= 0 then
                        stiffSince = stiffSince or os.clock()
                        if (os.clock() - stiffSince) > 1.5 then
                            if fallback.active then
                                -- our stand-ins are already carrying the body
                            elseif fallback.attempts < 1 then
                                fallback.attempts = fallback.attempts + 1
                                guardedReset(false)
                            else
                                ensureFallback()
                            end
                            stiffSince = nil
                        end
                    else
                        stiffSince = nil
                        fallback.attempts = 0
                        if fallback.active then stopFallback() end
                    end
                elseif fallback.active and state ~= Enum.HumanoidStateType.GettingUp then
                    syncFallback(hum)
                end
            end
        end)
    end
end)

do
    local _, hum = getChar()
    if hum then superviseHumanoid(hum) end
    trackConn(player.CharacterAdded:Connect(function(char)
        local h = char:WaitForChild("Humanoid", 15)
        if h then superviseHumanoid(h) end
    end))
end

if getgenv().PinkEmotes then
    -- manual heal, ignores the automatic cooldown
    getgenv().PinkEmotes.fix = function()
        if recoveryBusy then return end
        recoveryBusy = true
        lastResetAt = os.clock()
        pcall(hardReset, true, true)
        recoveryBusy = false
    end

    -- pastes the actual machine state, so a bad trip can be read instead of guessed at
    getgenv().PinkEmotes.diag = function()
        local char, hum = getChar()
        if not char or not hum then
            print("[PinkEmotes] no character")
            return
        end
        local animator = hum:FindFirstChildOfClass("Animator")
        local tracks = {}
        if animator then
            for _, track in ipairs(animator:GetPlayingAnimationTracks()) do
                tracks[#tracks + 1] = string.format("%s w=%.2f p=%s len=%.2f",
                    track.Name, track.WeightCurrent or 0, tostring(track.Priority),
                    track.Length or 0)
            end
        end
        local anchored = 0
        for _, part in ipairs(char:GetDescendants()) do
            if part:IsA("BasePart") and part.Anchored then anchored = anchored + 1 end
        end
        local animate = char:FindFirstChild("Animate")
        -- a stale copy is invisible in every other reading; count listeners instead
        local function countConns(sig)
            if type(getconnections) ~= "function" or not sig then return -1 end
            local ok, list = pcall(getconnections, sig)
            if ok and type(list) == "table" then return #list end
            return -1
        end
        local stateConns = countConns(hum.StateChanged)
        local charConns = countConns(player.CharacterAdded)
        print(string.format(
            "[PinkEmotes] state=%s platformStand=%s walk=%.1f jump=%.1f health=%.0f\n" ..
            "  animate=%s anchoredParts=%d tracks=%d applyingAnim=%s frozen=%s\n" ..
            "  conns stateChanged=%s characterAdded=%s mine=%d\n  %s",
            tostring(hum:GetState()), tostring(hum.PlatformStand), hum.WalkSpeed,
            hum.JumpPower, hum.Health,
            animate and ("disabled=" .. tostring(animate.Disabled)) or "missing",
            anchored, #tracks, tostring(State.applyingAnim),
            tostring(frozenSnapshot ~= nil),
            tostring(stateConns), tostring(charConns), #Runtime.connections,
            table.concat(tracks, "\n  ")))
        if stateConns > 2 or charConns > 2 then
            print("[PinkEmotes] stale instances present - re-execute twice or rejoin to clear them")
        end
    end

    -- logs every humanoid state transition with a clock stamp, then optionally trips the
    -- body the same way IY does so recovery can be measured instead of eyeballed
    getgenv().PinkEmotes.tripTrace = function(runTrip)
        local _, hum = getChar()
        if not hum then print("[PinkEmotes] no humanoid"); return end
        local root = hum.RootPart
        print("[PinkEmotes] tripTrace armed")
        local start = os.clock()
        local conn = hum.StateChanged:Connect(function(_, newState)
            print(string.format("[PinkEmotes] t=%.2f %s", os.clock() - start, tostring(newState)))
        end)
        if runTrip and root then
            task.delay(0.4, function()
                print("[PinkEmotes] test trip")
                hum:ChangeState(Enum.HumanoidStateType.FallingDown)
                root.AssemblyLinearVelocity = root.CFrame.LookVector * 60
            end)
        end
        task.delay(10, function()
            pcall(function() conn:Disconnect() end)
            print(string.format("[PinkEmotes] tripTrace done, final state %s at t=%.2f",
                tostring(hum:GetState()), os.clock() - start))
        end)
    end

    -- explicit unload: the same path the next execution takes, callable by hand
    getgenv().PinkEmotes.unload = function()
        if type(_G.PinkEmotesCleanup) == "function" then
            pcall(_G.PinkEmotesCleanup)
        elseif type(_G.__PinkEmotesShutdown) == "function" then
            pcall(_G.__PinkEmotesShutdown)
        end
    end

    -- factory reset for the animation stack: throw away the character's Animate (including
    -- any custom slot this menu wrote into it) and rebuild it from StarterCharacterScripts
    getgenv().PinkEmotes.restore = function()
        local char, hum = getChar()
        if not char or not hum then print("[PinkEmotes] no character"); return end
        local starterPlayer = game:GetService("StarterPlayer")
        local scripts = starterPlayer:FindFirstChild("StarterCharacterScripts")
        local src = scripts and scripts:FindFirstChild("Animate")
        if not src then
            print("[PinkEmotes] no StarterCharacterScripts.Animate in this place")
            return
        end
        pcall(unfreezeCharacter)
        killTracks(hum, false)
        local old = char:FindFirstChild("Animate")
        if old then pcall(function() old:Destroy() end) end
        local copy = src:Clone()
        copy.Parent = char
        State.config.CustomAnimSlots = {}
        originalAnimData = nil
        SaveConfig()
        captureOriginalAnims()
        print("[PinkEmotes] Animate rebuilt from StarterCharacterScripts, custom slots cleared")
    end
end

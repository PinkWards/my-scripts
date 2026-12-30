-- Sunlit Meadow Stables: horse ESP + teleport with a WindUI mini GUI.
-- Wild horses (Workspace.World.WildMounts) and equipped mounts (models with a
-- MountId attribute under player characters) are labelled with the game's
-- current star ranking (1-5 stars from the wild's own Tag.Stars / LassoPrompt,
-- or Genetics.starsOf + Genetics.rarity on owned data) and star colour.
-- Special categories (Secret, Luminous, Event, Chimera, ...) still come from
-- Genetics.rarity and are shown alongside the star count.
-- GUI controls: ESP toggle, star/special filter, auto-TP mode, TP + list buttons.
-- Console: getgenv().SunlitESP.list() / .tpNearest() / .tpBest() / .stats()

-- Sunlit Meadow Stables only (the autoexec loader is place-guarded too;
-- this is the second lock so a manual loadstring elsewhere exits clean)
if game.PlaceId ~= 78513108392366 then
    warn("[SunlitESP] not Sunlit Meadow Stables (place " .. tostring(game.PlaceId) .. ") - refusing to load")
    return
end

local CONFIG = {
    Enabled = true,

    -- Star tiers use the literal labels the dropdown shows: 1★..5★. Special
    -- categories keep their game ids (Secret, Luminous, Event, Chimera, ...).
    -- A horse matches when either its primary category or its star rank is
    -- ticked, so 5★ also includes a 5-star Secret horse.
    Rarities = {["3★"] = true, ["4★"] = true, ["5★"] = true, Divine = true, Secret = true, Luminous = true, Event = true, Exclusive = true}, -- only these show (GUI multi-select)
    MaxDistance = 20000,       -- studs: effectively whole-map (streaming is the real limit)
    AutoTpMode = "off",        -- "off" | "nearest" | "best": auto-TP to qualifying horses
    AutoTpCooldown = 1,        -- seconds between auto-teleports
    AutoTpArrivalDist = 10,    -- studs: already there, don't TP again
    AutoTpNeedsPrivacy = true, -- auto-TP waits while players are near you or the target
    TpHopDistance = 60,        -- studs per hop (fast stepped movement, not a pop)
    TpHopInterval = 0.05,      -- seconds between hops
    AutoLassoFollow = true,    -- chase your lassoed horse automatically (ChaseTarget highlight)
    AfkEnabled = false,        -- AFK tab master switch (persisted)
    AfkTargetMode = "selected", -- "selected" rarities first | "highest" highest available overall
    AfkHuntRarities = {},      -- exact tier set AFK farms (empty = Any, use target mode above)
    AfkAutoPat = true,
    AfkAutoBond = true,
    AfkAutoClaim = true,       -- dismiss the Tamed reveal card (mount is already owned on catch)
    AfkExplore = true,         -- when no target is streamed in, TP-walk zone to zone to render/find horses
    AfkExploreDwell = 8,       -- seconds minimum stay per zone before moving on
    AfkExploreMinHopDist = 800, -- minimum studs from your current position to the next explore zone
    AfkExploreCooldown = 60,   -- seconds a visited zone stays out of the pick pool
    AutoHopEnabled = false,    -- AFK tab: hop to a fresh server after a full sweep finds none of your selected rarities here
    HopSweeps = 1,             -- AFK tab: completed dry full-map laps required before auto rejoin/hop (1-10); any lap that sees a wanted horse resets the count
    RouteMode = "x",           -- "x" = the two corner diagonals + double bottom pass | "sweep" = serpentine
    RouteFill = true,          -- after the X legs, serpentine any zone the cross missed
    RouteCover = 850,          -- studs: drop a stop already covered by a kept one (0 = every marker)
    StreamSettle = 1.5,        -- seconds without a new wild before a stop counts as fully streamed
    DwellMin = 3,              -- seconds to hold at a stop even if nothing is streaming
    HopMinStay = 60,           -- seconds in a server before a dry sweep is allowed to hop
    HopSweepFresh = 90,        -- a sweep older than this is stale evidence: roam again first
    SecretOnly = false,        -- hunt profile: Secret horses only, roam + hop forced on
    WildHuntAuto = true,       -- Wild Hunt tab: travel on warning, work the rope/catch when it goes live
    AutoDailyClaim = true,     -- Extras tab: claim the daily login reward on load when it is available
    ShowDetails = false,       -- ESP second line: full coat/pattern/marking/traits/eyes/size text instead of breed+coat
    -- Job ledger. Every server this script has stood in is recorded, and the
    -- hop picker refuses all of them -- so "a different server" is a filter on
    -- a list of real ids, not a hope that TeleportService cooperates.
    HopSeen = {},              -- array of job ids already visited/attempted (capped)
    LastJobId = nil,           -- the job we were in when the last hop fired
    PendingHop = false,        -- last action was a hop; verified on the next load
    PrivateServerMode = nil,   -- true = sweeps/hops stay in the saved private server; nil/false = public pool
    PrivateServerId = nil,     -- remembered VIP server id, captured on load inside a private server
    PrivateServerOwnerId = 0,  -- UserId that owns the remembered private server
    FpsBooster = true,         -- AFK roaming perf: 30fps cap, shadows/effects off, light stream sweep, distant horses de-animated (all restored on toggle-off)
    AfkExploreMinRarities = {["3★"] = true, ["4★"] = true, ["5★"] = true, Divine = true, Secret = true, Luminous = true, Event = true, Exclusive = true, Developer = true}, -- Highest mode: keep exploring until one of these tiers is around (empty = any)
    LassoFollowDist = 14,      -- studs to hold from the horse while it runs (snap range is 28)
    LassoFollowPatDist = 4,    -- studs from the pat prompt point when it stops/winded (prompt actually appears)
    LassoFollowDeadband = 3,   -- studs around the hold point where we stand still for the pat
    LassoFollowSpeed = 85,     -- WalkSpeed while following (realistic sprint, restored after)
    ShowWild = true,
    ShowTracers = true,        -- lines from bottom-center of screen to each horse
    ShowHud = false,           -- status readout removed; kept false so old persisted configs stay inert
    WholeMapStream = true,     -- preload minimap zones so wilds show from anywhere
    StreamingRadius = 1024,    -- client StreamingTargetRadius while ESP runs (restored on unload)
    StreamRequestTimeout = 3,  -- seconds cap per zone preload request (keeps the sweep cycling)
    ShowOwned = false,         -- wild unowned horses only: owned/other mounts excluded
    ShowOtherMounts = false,
    ScanInterval = 0.5,        -- seconds between world rescans (wilds rotate/spawn)
    OwnedRefreshInterval = 5,  -- seconds between GetState refreshes
}

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")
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

-- Star tiers (1★..5★) replaced the old Common..Mythic rarity ladder in the
-- Dec 28 update. A horse has a star count 1-5 and may also carry a special
-- appearance category (Secret, Luminous, Event, Chimera, ...). Both are kept
-- in one filter set: ticked star ranks match any horse with that many stars,
-- ticked specials additionally match those appearances.
local STAR_KEYS = {"1★", "2★", "3★", "4★", "5★"}
local STAR_GLYPHS = {"★", "★★", "★★★", "★★★★", "★★★★★"}
local SPECIAL_KEYS = {"Divine", "Secret", "Luminous", "Event", "Exclusive", "Chimera", "Meadow-Dyed", "Wild Hunt", "Raffle Horse", "Reward", "Developer"}
local RARITY_ORDER = {"1★", "2★", "3★", "4★", "5★", "Divine", "Secret", "Luminous", "Event", "Exclusive", "Chimera", "Meadow-Dyed", "Wild Hunt", "Raffle Horse", "Reward", "Developer"}
local RARITY_INDEX = {}
for _i, _id in ipairs(RARITY_ORDER) do RARITY_INDEX[_id] = _i end

-- Old persisted configs carry Common..Mythic keys; fold them into star tiers
-- on load so existing selections keep working without a reset.
local LEGACY_KEY_MAP = {
    Common = "1★", Uncommon = "1★", Rare = "2★", Epic = "3★",
    Legendary = "4★", Mythic = "5★",
    Divine = "Divine", Secret = "Secret", Luminous = "Luminous",
    Event = "Event", Exclusive = "Exclusive", Developer = "Developer",
}

local FALLBACK_COLORS = {
    ["1★"] = "#70E860", ["2★"] = "#54B0FF", ["3★"] = "#B066F0",
    ["4★"] = "#F5B342", ["5★"] = "#F0527A",
    Divine = "#A98BFF", Secret = "#5FE3D6", Luminous = "#62FFD8",
    Event = "#E8F4FF", Exclusive = "#FF8A78", Chimera = "#E59A5B",
    ["Meadow-Dyed"] = "#F28CB6", ["Wild Hunt"] = "#E2533A",
    ["Raffle Horse"] = "#22A79A", Reward = "#E98AB8", Developer = "#A3A8B0",
}

local function normalizeRarityKey(id)
    if type(id) ~= "string" then return nil end
    if RARITY_INDEX[id] then return id end
    return LEGACY_KEY_MAP[id]
end

local function migrateRaritySet(t)
    local set = {}
    if type(t) ~= "table" then return set end
    for id in pairs(t) do
        local key = normalizeRarityKey(id)
        if key then set[key] = true end
    end
    return set
end

-- A horse matches a filter set when its primary category (its special id,
-- or its star key for plain star horses) is ticked OR its star rank is ticked.
local function matchesRarity(set, info)
    if type(set) ~= "table" or type(info) ~= "table" then return false end
    if info.id and set[info.id] then return true end
    if info.starId and set[info.starId] then return true end
    return false
end

local function rarityChoices()
    local out = {}
    for i, id in ipairs(RARITY_ORDER) do out[i] = id end
    return out
end

-- Persisted settings: rarity selection, AutoTP mode and toggles survive
-- re-executes/rejoins, so execute restores exactly what you left ticked
-- instead of forcing a reselect every time.
local HttpService = game:GetService("HttpService")
local ESP_CONFIG_PATH = "SunlitESP/Config.json"

-- Declared before the config loader so a persisted Secret profile can park the
-- rarities it is about to overwrite: switching the profile off then restores
-- what the file actually held, even across a reload.
local savedProfile = nil

local function copySet(t)
    local out = {}
    if type(t) == "table" then
        for k, v in pairs(t) do out[k] = v end
    end
    return out
end

local function saveEspConfig()
    if not writefile then return end
    pcall(function()
        if isfolder and makefolder and not isfolder("SunlitESP") then
            makefolder("SunlitESP")
        end
        writefile(ESP_CONFIG_PATH, HttpService:JSONEncode({
            Rarities = CONFIG.Rarities,
            AutoTpMode = CONFIG.AutoTpMode,
            Enabled = CONFIG.Enabled,
            ShowTracers = CONFIG.ShowTracers,
            ShowHud = false,
            WholeMapStream = CONFIG.WholeMapStream,
            AutoLassoFollow = CONFIG.AutoLassoFollow,
            AfkEnabled = CONFIG.AfkEnabled,
            AfkTargetMode = CONFIG.AfkTargetMode,
            AfkHuntRarities = CONFIG.AfkHuntRarities,
            AfkAutoPat = CONFIG.AfkAutoPat,
            AfkAutoBond = CONFIG.AfkAutoBond,
            AfkAutoClaim = CONFIG.AfkAutoClaim,
            AfkExplore = CONFIG.AfkExplore,
            AfkExploreDwell = CONFIG.AfkExploreDwell,
            AfkExploreMinHopDist = CONFIG.AfkExploreMinHopDist,
            AfkExploreCooldown = CONFIG.AfkExploreCooldown,
            AutoHopEnabled = CONFIG.AutoHopEnabled,
            HopSweeps = CONFIG.HopSweeps,
            FpsBooster = CONFIG.FpsBooster,
            AfkExploreMinRarities = CONFIG.AfkExploreMinRarities,
            RouteMode = CONFIG.RouteMode,
            RouteFill = CONFIG.RouteFill,
            RouteCover = CONFIG.RouteCover,
            StreamSettle = CONFIG.StreamSettle,
            DwellMin = CONFIG.DwellMin,
            HopMinStay = CONFIG.HopMinStay,
            SecretOnly = CONFIG.SecretOnly,
            HopSeen = CONFIG.HopSeen,
            LastJobId = CONFIG.LastJobId,
            PendingHop = CONFIG.PendingHop,
            PrivateServerMode = CONFIG.PrivateServerMode,
            PrivateServerId = CONFIG.PrivateServerId,
            PrivateServerOwnerId = CONFIG.PrivateServerOwnerId,
            WildHuntAuto = CONFIG.WildHuntAuto,
            AutoDailyClaim = CONFIG.AutoDailyClaim,
            ShowDetails = CONFIG.ShowDetails,
            ShowOwned = CONFIG.ShowOwned,
            ShowOtherMounts = CONFIG.ShowOtherMounts,
        }))
    end)
end

local function loadEspConfig()
    local hasFile = false
    pcall(function() hasFile = isfile and isfile(ESP_CONFIG_PATH) end)
    if not hasFile or not readfile then return end
    local ok, data = pcall(function()
        return HttpService:JSONDecode(readfile(ESP_CONFIG_PATH))
    end)
    if not ok or type(data) ~= "table" then return end
    if type(data.Rarities) == "table" then
        CONFIG.Rarities = migrateRaritySet(data.Rarities)
    end
    if data.AutoTpMode == "off" or data.AutoTpMode == "nearest" or data.AutoTpMode == "best" then
        CONFIG.AutoTpMode = data.AutoTpMode
    end
    if type(data.Enabled) == "boolean" then CONFIG.Enabled = data.Enabled end
    if type(data.ShowTracers) == "boolean" then CONFIG.ShowTracers = data.ShowTracers end
    -- ShowHud removed: a persisted true from an older build is ignored
    CONFIG.ShowHud = false
    if type(data.WholeMapStream) == "boolean" then CONFIG.WholeMapStream = data.WholeMapStream end
    if type(data.AutoLassoFollow) == "boolean" then CONFIG.AutoLassoFollow = data.AutoLassoFollow end
    if data.AfkTargetMode == "selected" or data.AfkTargetMode == "highest" then
        CONFIG.AfkTargetMode = data.AfkTargetMode
    end
    if type(data.AfkHuntRarities) == "table" then
        CONFIG.AfkHuntRarities = migrateRaritySet(data.AfkHuntRarities)
    elseif type(data.AfkHuntRarity) == "string" and data.AfkHuntRarity ~= "Any" then
        -- migrate the old single-select hunt field (old tier names fold into stars)
        local key = normalizeRarityKey(data.AfkHuntRarity)
        if key then CONFIG.AfkHuntRarities = {[key] = true} end
    end
    if type(data.AfkEnabled) == "boolean" then CONFIG.AfkEnabled = data.AfkEnabled end
    if type(data.AfkAutoPat) == "boolean" then CONFIG.AfkAutoPat = data.AfkAutoPat end
    if type(data.AfkAutoBond) == "boolean" then CONFIG.AfkAutoBond = data.AfkAutoBond end
    if type(data.AfkAutoClaim) == "boolean" then CONFIG.AfkAutoClaim = data.AfkAutoClaim end
    if type(data.AfkExplore) == "boolean" then CONFIG.AfkExplore = data.AfkExplore end
    if type(data.AfkExploreDwell) == "number" then
        CONFIG.AfkExploreDwell = math.clamp(data.AfkExploreDwell, 2, 30)
    end
    if type(data.AfkExploreMinHopDist) == "number" then
        CONFIG.AfkExploreMinHopDist = math.clamp(data.AfkExploreMinHopDist, 0, 2000)
    end
    if type(data.AfkExploreCooldown) == "number" then
        CONFIG.AfkExploreCooldown = math.clamp(data.AfkExploreCooldown, 5, 300)
    end
    if type(data.AutoHopEnabled) == "boolean" then CONFIG.AutoHopEnabled = data.AutoHopEnabled end
    if type(data.HopSweeps) == "number" then
        CONFIG.HopSweeps = math.clamp(math.floor(data.HopSweeps + 0.5), 1, 10)
    end
    -- AutoHopIntervalMin removed: hop is conditional (full sweep found nothing), not timed
    if type(data.FpsBooster) == "boolean" then CONFIG.FpsBooster = data.FpsBooster end
    if type(data.AfkExploreMinRarities) == "table" then
        CONFIG.AfkExploreMinRarities = migrateRaritySet(data.AfkExploreMinRarities)
    elseif type(data.AfkExploreMinRarity) == "string" then
        -- migrate the old single min-rarity setting: star tiers expand to
        -- "that star and above", specials stay themselves
        local key = normalizeRarityKey(data.AfkExploreMinRarity)
        if key then
            local set = {}
            if key:sub(-1) == "★" then
                local minStars = tonumber(key:sub(1, 1)) or 1
                for n = minStars, 5 do set[STAR_KEYS[n]] = true end
            else
                set[key] = true
            end
            CONFIG.AfkExploreMinRarities = set
        end
    end
    if data.RouteMode == "x" or data.RouteMode == "sweep" then CONFIG.RouteMode = data.RouteMode end
    if type(data.RouteFill) == "boolean" then CONFIG.RouteFill = data.RouteFill end
    if type(data.RouteCover) == "number" then
        CONFIG.RouteCover = math.clamp(data.RouteCover, 0, 2000)
    end
    if type(data.StreamSettle) == "number" then
        CONFIG.StreamSettle = math.clamp(data.StreamSettle, 0.5, 5)
    end
    if type(data.DwellMin) == "number" then
        CONFIG.DwellMin = math.clamp(data.DwellMin, 1, 15)
    end
    if type(data.HopMinStay) == "number" then
        CONFIG.HopMinStay = math.clamp(data.HopMinStay, 15, 600)
    end
    if type(data.SecretOnly) == "boolean" then CONFIG.SecretOnly = data.SecretOnly end
    if type(data.HopSeen) == "table" then
        local list = {}
        for _, id in ipairs(data.HopSeen) do
            if type(id) == "string" and #id > 8 and #list < 80 then list[#list + 1] = id end
        end
        CONFIG.HopSeen = list
    end
    if type(data.LastJobId) == "string" and #data.LastJobId > 8 then CONFIG.LastJobId = data.LastJobId end
    if type(data.PendingHop) == "boolean" then CONFIG.PendingHop = data.PendingHop end
    if type(data.PrivateServerMode) == "boolean" then CONFIG.PrivateServerMode = data.PrivateServerMode end
    if type(data.PrivateServerId) == "string" and #data.PrivateServerId > 4 then CONFIG.PrivateServerId = data.PrivateServerId end
    if type(data.PrivateServerOwnerId) == "number" then CONFIG.PrivateServerOwnerId = data.PrivateServerOwnerId end
    if type(data.WildHuntAuto) == "boolean" then CONFIG.WildHuntAuto = data.WildHuntAuto end
    if type(data.AutoDailyClaim) == "boolean" then CONFIG.AutoDailyClaim = data.AutoDailyClaim end
    if type(data.ShowDetails) == "boolean" then CONFIG.ShowDetails = data.ShowDetails end
    if type(data.ShowOwned) == "boolean" then CONFIG.ShowOwned = data.ShowOwned end
    if type(data.ShowOtherMounts) == "boolean" then CONFIG.ShowOtherMounts = data.ShowOtherMounts end
    -- A persisted profile flag has to win over persisted sets. The GUI writes
    -- Rarities/AfkHuntRarities on its own and never touches SecretOnly, so the
    -- file could read "Secret only" while the sets held seven tiers -- the
    -- profile then did nothing, and nothing in a low-roll server matched.
    if CONFIG.SecretOnly then
        savedProfile = {
            Rarities = copySet(CONFIG.Rarities),
            AfkHuntRarities = copySet(CONFIG.AfkHuntRarities),
            AfkExploreMinRarities = copySet(CONFIG.AfkExploreMinRarities),
            AfkExplore = CONFIG.AfkExplore,
            AutoHopEnabled = CONFIG.AutoHopEnabled,
        }
        CONFIG.Rarities = {Secret = true}
        CONFIG.AfkHuntRarities = {Secret = true}
        CONFIG.AfkExploreMinRarities = {Secret = true}
        CONFIG.AfkTargetMode = "highest"
        CONFIG.AfkExplore = true
        CONFIG.AutoHopEnabled = true
    end
end

loadEspConfig()

-- ============ PRIVATE SERVER ============ --
-- game.PrivateServerId / PrivateServerOwnerId are server-side properties: the
-- engine does not replicate them to clients, so reading game.PrivateServerId
-- from an exploit thread returns "" even when you are inside a VIP server.
-- The routing id is the private server access code (a GUID, identical to
-- DataModel.PrivateServerId since the 2026 TeleportOptions.VipServerId flow),
-- captured from the first source that has it:
--   1. game.PrivateServerId when the engine exposes it,
--   2. executor workspace file sunlit_private_server.txt (bare code or link),
--   3. CONFIG.PrivateServerId persisted by setPrivateServerId / rejoin.
local PRIVATE_SERVER_FILE = "sunlit_private_server.txt"
local PRIVATE_ID_PATTERN = "^[%w%-]+$"

local function normalizePrivateId(raw)
    if type(raw) ~= "string" then return nil end
    local s = raw:match("^%s*(.-)%s*$")
    if type(s) ~= "string" or #s < 8 or #s > 80 then return nil end
    if not s:match(PRIVATE_ID_PATTERN) then return nil end
    return s
end

local function currentPrivateServerId()
    local ok, id = pcall(function() return game.PrivateServerId end)
    if ok then
        id = normalizePrivateId(id)
        if id then return id end
    end
    return nil
end

local function isPrivateServer()
    return currentPrivateServerId() ~= nil
end

local function readPrivateServerFile()
    if type(readfile) ~= "function" then return nil end
    local ok, data = pcall(readfile, PRIVATE_SERVER_FILE)
    if not ok or type(data) ~= "string" then return nil end
    -- a bare code, a share link, or a PlaceLauncher URL all work
    local code = data:match("[?&]privateServerLinkCode=([%w%-]+)")
        or data:match("[?&]accessCode=([%w%-]+)")
        or data:match("([%w%-]+)%s*$")
    return normalizePrivateId(code)
end

-- A file the user wrote is the freshest declaration of which server is theirs;
-- CONFIG is only overwritten when the file carries a valid code.
local function loadPrivateServerFile()
    local id = readPrivateServerFile()
    if not id then return false end
    local changed = CONFIG.PrivateServerId ~= id
    CONFIG.PrivateServerId = id
    if CONFIG.PrivateServerMode == nil then
        CONFIG.PrivateServerMode = true
        changed = true
    end
    if changed then saveEspConfig() end
    return true
end

-- Capture from the engine when the build exposes it; a saved on/off choice is
-- never overwritten.
local function rememberPrivateServer()
    local id = currentPrivateServerId()
    if not id then return false end
    local changed = CONFIG.PrivateServerId ~= id
    CONFIG.PrivateServerId = id
    local okOwner, owner = pcall(function() return game.PrivateServerOwnerId end)
    if okOwner then CONFIG.PrivateServerOwnerId = tonumber(owner) or 0 end
    if CONFIG.PrivateServerMode == nil then
        CONFIG.PrivateServerMode = true
        changed = true
    end
    if changed then saveEspConfig() end
    return true
end

local function setPrivateServerId(raw, opts)
    local id = normalizePrivateId(raw)
    if not id then return false, "not a private server id / access code" end
    CONFIG.PrivateServerId = id
    CONFIG.PrivateServerMode = true
    saveEspConfig()
    if not (opts and opts.file == false) and type(writefile) == "function" then
        pcall(writefile, PRIVATE_SERVER_FILE, id .. "\n")
    end
    return true
end

local function privateModeActive()
    return CONFIG.PrivateServerMode == true
        and (currentPrivateServerId() ~= nil or CONFIG.PrivateServerId ~= nil)
end

local function privateServerInfo()
    local here = currentPrivateServerId()
    local saved = CONFIG.PrivateServerId
    local src = "none"
    if saved then
        src = readPrivateServerFile() == saved and "file" or "config"
    end
    local mine = here ~= nil and CONFIG.PrivateServerOwnerId ~= 0
        and CONFIG.PrivateServerOwnerId == player.UserId
    return string.format("inPrivate=%s here=%s saved=%s src=%s mine=%s mode=%s",
        tostring(here ~= nil), here and here:sub(1, 8) or "none",
        saved and saved:sub(1, 8) or "none", src,
        tostring(mine), tostring(CONFIG.PrivateServerMode == true))
end

rememberPrivateServer()
loadPrivateServerFile()

local Runtime = {alive = true, connections = {}, scanThread = nil, guiThread = nil, streamThread = nil, afkThread = nil}
local guiWindow = nil
local guiTabs = {}
-- forward declaration: the API table (built before the GUI) exposes selectTab,
-- and the pane repair lives with the GUI builder further down
local ensureTabPane
local guiVisible = true
local lastGuiToggleAt = -10
local originalStreamRadius = nil
-- Declared here, not next to the HUD builder: shutdown is defined in between
-- and a local declared below its use resolves to a nil global, which is how
-- the fps-booster teardown used to die halfway through.
local hudGui, hudLabel = nil, nil

local function trackConn(conn)
    if conn then table.insert(Runtime.connections, conn) end
    return conn
end

local function rarityColorOf(id, hex)
    local h = hex or FALLBACK_COLORS[id] or FALLBACK_COLORS["1★"]
    local ok, col = pcall(function() return Color3.fromHex(h) end)
    if ok and col then return col end
    return Color3.new(1, 1, 1)
end

-- Special appearance categories outrank the plain star rank for naming and
-- colour. Priority only decides which label wins when Genetics reports more
-- than one on the same candidate.
local SPECIAL_SET = {}
local SPECIAL_PRIORITY = {
    Luminous = 100, Chimera = 90, ["Wild Hunt"] = 85, ["Raffle Horse"] = 80,
    Secret = 70, Event = 65, Exclusive = 60, ["Meadow-Dyed"] = 55,
    Divine = 50, Reward = 40, Developer = 30,
}
for _, id in ipairs(SPECIAL_KEYS) do
    SPECIAL_SET[id] = true
    SPECIAL_PRIORITY[id] = SPECIAL_PRIORITY[id] or 20
end

local function starsFromLegacyId(id)
    if type(id) ~= "string" then return nil end
    if GameConfig and GameConfig.Stars and type(GameConfig.Stars.of) == "table" then
        local n = tonumber(GameConfig.Stars.of[id])
        if n then return n end
    end
    local key = LEGACY_KEY_MAP[id]
    if key then return tonumber(key:sub(1, 1)) end
    return nil
end

-- Game tier id (Common..Mythic, old CatchStart rarity strings included) ->
-- the star glyph the game now prints for that row (Config.Rarities[i].label).
local function starLabelOf(id)
    if type(id) ~= "string" then return nil end
    if RARITY_INDEX[id] and id:sub(-1) == "★" then return id end
    if GameConfig and type(GameConfig.Rarities) == "table" then
        for _, row in ipairs(GameConfig.Rarities) do
            if type(row) == "table" and row.id == id and type(row.label) == "string" and row.label ~= "" then
                return row.label
            end
        end
    end
    local n = starsFromLegacyId(id)
    return n and STAR_GLYPHS[n] or nil
end

local function cleanCoatName(v)
    if type(v) ~= "string" or v == "" then return "?" end
    return (v:gsub("_%d+$", ""):gsub("_", " "))
end

-- Allele name canonicalization: the genetics tables register display names
-- ("Red Dun", "Liver Chestnut", "Primitive Marks", "Bald Face") while wild
-- model attributes use CamelCase/variant forms ("RedDun", "Primitive_1",
-- "BaldFace_2"). Map attribute values to the registered def.id by normalized
-- comparison (exact normalized, then shortest affix match), built once from
-- Config.Species.Horse.genes (+ Eyes.colours).
local canonicalByCategory = nil
local starTagCache = setmetatable({}, {__mode = "k"}) -- model -> tag info table | false

-- Wild coat values carry a shade suffix ("RoseGoldDun_Light") and the older
-- tables sometimes stored a trailing index ("VarnishRoan_3"); strip both
-- before normalizing or "rosegolddunlight" never equals "rose gold dun".
local function normAlleleName(s)
    return s:lower()
        :gsub("_[%d]+$", "")
        :gsub("_light$", "")
        :gsub("_dark$", "")
        :gsub("[%s%-_]+", "")
        :gsub("%d+$", "")
end

local function buildCanonical()
    canonicalByCategory = {}
    local spec = GameConfig and GameConfig.Species and GameConfig.Species.Horse
    if not spec or type(spec.genes) ~= "table" then return end
    for cat, entry in pairs(spec.genes) do
        if type(entry) == "table" and type(entry.alleles) == "table" then
            local map = {}
            for _, def in pairs(entry.alleles) do
                if type(def) == "table" and type(def.id) == "string" then
                    map[normAlleleName(def.id)] = def.id
                end
            end
            canonicalByCategory[cat] = map
        end
    end
    if type(GameConfig.Eyes) == "table" and type(GameConfig.Eyes.colours) == "table" then
        local map = {}
        for _, def in pairs(GameConfig.Eyes.colours) do
            if type(def) == "table" and type(def.id) == "string" then
                map[normAlleleName(def.id)] = def.id
            end
        end
        canonicalByCategory.Eyes = map
    end
end

local function canonicalAllele(cat, v)
    if type(v) ~= "string" then return v end
    if not canonicalByCategory then buildCanonical() end
    local map = canonicalByCategory and canonicalByCategory[cat]
    if not map then return v end
    local key = normAlleleName(v)
    if map[key] then return map[key] end
    -- Longest affix match wins. Shortest picked "Rose Gold" for
    -- "RoseGoldDun_Light" and tagged every Rose Gold Dun as a Secret coat.
    local bestKey, bestId = nil, nil
    for k, defId in pairs(map) do
        if k:sub(1, #key) == key or key:sub(1, #k) == k then
            if not bestKey or #k > #bestKey then
                bestKey, bestId = k, defId
            end
        end
    end
    if bestId then return bestId end
    return v
end

-- Read the game's own star rank/colour off a wild model. Post-Update-3019
-- models carry a BillboardGui "Tag" with a TextLabel "Stars" = "(N) ★.."
-- and a detail line (coat | pattern | marking | eyes | traits | size);
-- the LassoPrompt ObjectText is "(N) ★ Breed". Both are stamped from FULL
-- mount data, so they outrank any partial-attribute Genetics rebuild.
local function parseStarCount(text)
    if type(text) ~= "string" then return nil end
    local n = tonumber(text:match("^%s*%((%d)%)")) or tonumber(text:match("^%s*(%d)%s*★"))
    if n and n >= 1 and n <= 5 then return math.floor(n) end
    return nil
end

local function colorHexOf(c)
    if typeof(c) ~= "Color3" then return nil end
    return string.format("%02X%02X%02X",
        math.floor(math.clamp(c.R, 0, 1) * 255 + 0.5),
        math.floor(math.clamp(c.G, 0, 1) * 255 + 0.5),
        math.floor(math.clamp(c.B, 0, 1) * 255 + 0.5))
end

local function wildTagInfo(model)
    if not model then return nil end
    local cached = starTagCache[model]
    if cached ~= nil then return cached or nil end
    local out = nil
    local tag = model:FindFirstChild("Tag", true)
    if tag then
        for _, d in ipairs(tag:GetDescendants()) do
            if d:IsA("TextLabel") then
                if d.Name == "Stars" then
                    local n = parseStarCount(d.Text)
                    if n then
                        out = out or {}
                        out.stars = n
                        out.hex = out.hex or colorHexOf(d.TextColor3)
                    end
                elseif type(d.Text) == "string" then
                    local txt = d.Text
                    if txt:sub(1, 5) == "Wild " and not (out and out.title) then
                        out = out or {}
                        out.title = txt:sub(6)
                    elseif txt ~= "" and not txt:match("^%(%d%)") and not (out and out.detail) then
                        out = out or {}
                        out.detail = txt
                    end
                end
            end
        end
    end
    if not (out and out.stars) then
        for _, d in ipairs(model:GetDescendants()) do
            if d:IsA("ProximityPrompt") and d.Name == "LassoPrompt" then
                local n = parseStarCount(d.ObjectText)
                if n then out = out or {}; out.stars = n end
                break
            end
        end
    end
    starTagCache[model] = out or false
    return out
end

local function pickSpecial(current, candidate)
    if not candidate or not SPECIAL_SET[candidate] then return current end
    if not current then return candidate end
    return (SPECIAL_PRIORITY[candidate] or 0) > (SPECIAL_PRIORITY[current] or 0) and candidate or current
end

-- Fold a computed star count, a special category and a colour into the shape
-- every other section reads: id = filter key (special, else "N★"),
-- starId = "N★", tag = display text ("★★★★ Secret" / "★★★"), index = ranking.
local function finishInfo(info, stars, special, hex)
    stars = math.clamp(math.floor(tonumber(stars) or 1), 1, 5)
    if special and not SPECIAL_SET[special] then special = nil end
    info.stars = stars
    info.starId = STAR_KEYS[stars]
    info.starGlyph = STAR_GLYPHS[stars]
    info.special = special
    info.id = special or info.starId
    info.index = stars + (special and 0.5 or 0)
    info.tag = special and (info.starGlyph .. " " .. special) or info.starGlyph
    info.color = rarityColorOf(info.id, hex)
    return info
end

-- Build the mount-data shape Shared.Genetics expects from a world model's
-- flattened attributes (Genetics.rarity reads species + dominant gene alleles).
-- Appaloosa attributes are White-category alleles in genetics (Blanket,
-- Snowflake, Pinto...), so they feed the White slot in the canonical build.
-- The star rank comes from the model's own Tag/LassoPrompt; Genetics is only
-- consulted for special appearance categories and as a star fallback when a
-- model has no tag (e.g. another player's equipped mount).
local function classifyFromAttributes(at, model)
    local tag = wildTagInfo(model)
    local detailCoat = tag and tag.detail and tag.detail:match("^%s*([^|]+)")
    local detailCoatName = detailCoat and detailCoat:gsub("%s*%b()%s*$", ""):match("^%s*(.-)%s*$")
    if detailCoatName == "" then detailCoatName = nil end
    local info = {
        breed = at.Breed or (tag and tag.title) or "?",
        coat = detailCoat or cleanCoatName(at.Coat),
        pattern = at.Pattern or at.Appaloosa,
        detail = tag and tag.detail or nil,
    }
    local stars = tag and tag.stars or nil
    local special = nil
    local flags = {}
    if Genetics then
        local function buildCand(mode)
            local function allele(cat, v, fallback)
                if v == nil then return fallback end
                if mode == "canon" then return canonicalAllele(cat, v) end
                if mode == "strip" and type(v) == "string" then
                    return (v:gsub("_%d+$", ""))
                end
                return v
            end
            local patternSrc = (mode == "canon") and at.Pattern or (at.Pattern or at.Appaloosa)
            local whiteSrc = (mode == "canon") and (at.White or at.Appaloosa) or at.White
            -- The Tag detail line is stamped from the full mount data; prefer
            -- its coat name over the suffix-carrying attribute when present.
            local coatSrc = detailCoatName or at.Coat
            return {
                species = "Horse",
                breed = at.Breed,
                eyes = allele("Eyes", at.Eyes, at.Eyes),
                genes = {
                    Base = {allele("Base", coatSrc, "None")},
                    Pattern = {allele("Pattern", patternSrc, "None")},
                    Marking = {allele("Marking", at.Markings, "None")},
                    Shade = {allele("Shade", at.Shade, "None")},
                    White = {allele("White", whiteSrc, "None")},
                },
            }
        end
        for _, mode in ipairs({"canon", "raw", "strip"}) do
            local cand = buildCand(mode)
            local ok, r = pcall(function() return Genetics.rarity(cand) end)
            if ok and type(r) == "table" then
                if type(r.id) == "string" and SPECIAL_SET[r.id] then
                    special = pickSpecial(special, r.id)
                end
                if not stars then
                    local rs = tonumber(r.stars) or starsFromLegacyId(r.id)
                    if rs and rs > (stars or 0) then stars = rs end
                end
            end
            if not stars then
                for _, fn in ipairs({"starsOf", "bornStars"}) do
                    local okS, s = pcall(function() return Genetics[fn](cand) end)
                    if okS and type(s) == "number" and s > (stars or 0) then stars = s end
                end
            end
            for _, fn in ipairs({"isLuminous", "isSecretCoat", "isChimera", "isAlbino", "isDyed"}) do
                local okF, v = pcall(function() return Genetics[fn](cand) end)
                if okF and v == true then flags[fn] = true end
            end
        end
        -- MountVisuals writes Glow only when a glow layer is present
        if at.Glow ~= nil then flags.isLuminous = true end
        if at.Dyed == true or at.MeadowDyed == true then flags.isDyed = true end
        -- Wild Hunt targets are tagged on the model by the event (the same
        -- attribute WildHuntPanel reads); CatchConfig.WildHunt.horse also
        -- stamps its own HuntTag/HuntHighlight descendants.
        if at.WildHunt == true then flags.wildHunt = true end
        if flags.isLuminous then special = pickSpecial(special, "Luminous") end
        if flags.isChimera then special = pickSpecial(special, "Chimera") end
        if flags.isSecretCoat then special = pickSpecial(special, "Secret") end
        if flags.isDyed then special = pickSpecial(special, "Meadow-Dyed") end
        if flags.wildHunt then special = pickSpecial(special, "Wild Hunt") end
        -- MountVisuals writes a literal Albino attribute; the game guarantees
        -- albinos rank at the top of the old ladder when no tag is present
        if at.Albino == true or flags.isAlbino then
            info.albino = true
            if not stars then stars = 5 end
        end
    end
    -- Tag colour is the star-rank colour; a special category paints its own
    -- colour instead so Secrets/clones stand out the way they used to.
    local hex = (special and nil) or (tag and tag.hex) or nil
    return finishInfo(info, stars or 1, special, hex)
end

local function classifyOwnedData(data)
    local info = {breed = data.breed or "?", coat = "?", name = data.name}
    local stars, special, hex = nil, nil, nil
    if Genetics then
        local ok, r = pcall(function() return Genetics.rarity(data) end)
        if ok and type(r) == "table" then
            stars = tonumber(r.stars)
            if type(r.id) == "string" then
                if SPECIAL_SET[r.id] then special = r.id
                elseif not stars then stars = starsFromLegacyId(r.id) end
            end
            hex = r.color
        end
        if not stars then
            for _, fn in ipairs({"starsOf", "bornStars"}) do
                local okS, s = pcall(function() return Genetics[fn](data) end)
                if okS and type(s) == "number" and s > (stars or 0) then stars = s end
            end
        end
        local okD, desc = pcall(function() return Genetics.describe(data) end)
        if okD and type(desc) == "string" and desc ~= "" then info.detail = desc end
    end
    return finishInfo(info, stars or 1, special, hex)
end

-- ============ DRAWINGS ============ --
local setsByModel = {}

-- Named list, not pairs(): a set also carries cached strings and timestamps,
-- and the old pairs() sweep would try to read .Visible off a number.
local DRAW_KEYS = {"box", "rarity", "info", "dist", "tracer"}

local function newDrawing(kind)
    local d = Drawing.new(kind)
    d.Visible = false
    return d
end

-- Style that never changes is written once here instead of every frame per
-- horse. This game can stream in a whole meadow of wilds at once, and each
-- property write is an executor C call.
local function setFor(key)
    local s = setsByModel[key]
    if not s then
        s = {
            box = newDrawing("Square"),
            rarity = newDrawing("Text"),
            info = newDrawing("Text"),
            dist = newDrawing("Text"),
            tracer = newDrawing("Line"),
            -- caches: text is rebuilt at TEXT_HZ, colour only on change
            textAt = -1, mode = nil, rarityText = nil, curCol = nil,
            labelText = nil, kindText = nil,
        }
        s.box.Thickness = 3
        s.box.Filled = false
        s.rarity.Center = true
        s.info.Size = 12
        s.info.Center = true
        s.info.Color = Color3.new(0.92, 0.92, 0.92)
        s.dist.Size = 14
        s.dist.Center = true
        s.dist.Color = Color3.new(0.95, 0.95, 0.95)
        s.tracer.Thickness = 2
        s.tracer.Transparency = 0.85
        setsByModel[key] = s
    end
    return s
end

local function hideSet(s)
    for _, k in ipairs(DRAW_KEYS) do
        local d = s[k]
        if d and d.Visible then d.Visible = false end
    end
    s.mode = nil
    s.rarityText = nil
    s.textAt = -1
end

local function removeSet(model)
    local s = setsByModel[model]
    if s then
        for _, k in ipairs(DRAW_KEYS) do
            local d = s[k]
            if d then pcall(function() d:Remove() end) end
        end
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

local function entryPosition(entry)
    if entry.model and entry.model.Parent then
        local ok, pivot = pcall(function() return entry.model:GetPivot() end)
        if ok and pivot then return pivot.Position end
    end
    return entry.lastPos
end

local function raritySetString()
    local parts = {}
    for _, id in ipairs(RARITY_ORDER) do
        if CONFIG.Rarities[id] then table.insert(parts, id) end
    end
    return #parts > 0 and table.concat(parts, "+") or "none"
end

local function huntSetString()
    local parts = {}
    for _, id in ipairs(RARITY_ORDER) do
        if CONFIG.AfkHuntRarities and CONFIG.AfkHuntRarities[id] then table.insert(parts, id) end
    end
    return #parts > 0 and table.concat(parts, "+") or "Any"
end

local function exploreMinString()
    local parts = {}
    for _, id in ipairs(RARITY_ORDER) do
        if CONFIG.AfkExploreMinRarities and CONFIG.AfkExploreMinRarities[id] then table.insert(parts, id) end
    end
    return #parts > 0 and table.concat(parts, "+") or "Any"
end

-- Classification is the expensive half of a rescan: Genetics.rarity runs up to
-- three candidate shapes per horse, each with four flag helpers, plus a
-- bounding-box read -- and the scan ticks twice a second. A wild's attributes
-- are fixed once it streams in, so memoise on the attribute signature and only
-- redo the work when the signature actually moves, or once every
-- INFO_RECLASS_EVERY scans so a late LassoPrompt can still correct the tier.
local INFO_RECLASS_EVERY = 20
local infoCache = setmetatable({}, {__mode = "k"})

local function wildSignature(at)
    return table.concat({
        tostring(at.Breed), tostring(at.Coat), tostring(at.Pattern),
        tostring(at.Markings), tostring(at.Shade), tostring(at.White),
        tostring(at.Appaloosa), tostring(at.Eyes), tostring(at.Glow),
        tostring(at.Albino), tostring(at.WildHunt),
    }, "|")
end

local function infoForWild(model, at)
    local sig = wildSignature(at)
    local c = infoCache[model]
    if c and c.sig == sig and (c.uses or 0) < INFO_RECLASS_EVERY then
        c.uses = (c.uses or 0) + 1
        return c.info, c.height
    end
    if c then starTagCache[model] = nil end
    local info = classifyFromAttributes(at, model)
    local height = modelHeight(model)
    infoCache[model] = {sig = sig, info = info, height = height, uses = 0}
    return info, height
end

-- Sweep evidence for the Auto Hop gate: every wild streamed in during a route
-- lap is checked against the wanted set (hunt stars override; Highest mode
-- uses the explore-min bar, or any wild when that bar is empty; otherwise
-- the main Stars/Specials selection). The lap counts as dry only when no
-- qualifying wild was seen from the first stop through the last.
local sweepFound, sweepFoundAt = false, 0
local function sweepWantedSet()
    local huntSet = CONFIG.AfkHuntRarities
    if type(huntSet) == "table" and next(huntSet) then return huntSet, false, true end
    if CONFIG.AfkTargetMode == "highest" then
        local minSet = CONFIG.AfkExploreMinRarities
        if type(minSet) == "table" and next(minSet) then return minSet, false, true end
        return nil, true, true
    end
    -- Selected mode with nothing ticked hunts nothing: an empty set is never
    -- "dry enough to hop", because there is no want to search other servers for.
    local set = CONFIG.Rarities
    if type(set) == "table" and next(set) then return set, false, true end
    return nil, false, false
end

local function noteWildSeen(info)
    if sweepFound or type(info) ~= "table" then return end
    local set, any, configured = sweepWantedSet()
    if not configured then return end
    if any or (set and matchesRarity(set, info)) then
        sweepFound = true
        sweepFoundAt = os.clock()
        print(string.format("[SunlitESP] sweep sighting: %s", tostring(info.tag or info.id)))
    end
end

local function collectEntries(includeBelowMin)
    local out = {}

    -- Sweep evidence is gathered even with the wild ESP hidden: Auto Hop's
    -- gate reads what was streamed, not what was drawn.
    local wild = workspace:FindFirstChild("World") and workspace.World:FindFirstChild("WildMounts")
    if wild then
        for _, model in ipairs(wild:GetChildren()) do
            if model:IsA("Model") then
                local info, height = infoForWild(model, model:GetAttributes())
                noteWildSeen(info)
                if CONFIG.ShowWild then
                    local mid = model:GetAttribute("MountId")
                    if includeBelowMin or matchesRarity(CONFIG.Rarities, info) then
                        out[#out + 1] = {model = model, key = model, kind = "wild", info = info, height = height, mountId = mid and tostring(mid) or nil}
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
                            info = classifyFromAttributes(child:GetAttributes(), child)
                            info.name = child.Name
                        end
                        if includeBelowMin or matchesRarity(CONFIG.Rarities, info) or isMine then
                            out[#out + 1] = {
                                model = child, key = child, kind = isMine and "owned" or "other",
                                info = info, height = modelHeight(child), mountId = mid,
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
    if CONFIG.ShowOwned and (os.clock() - lastOwnedRefresh) >= CONFIG.OwnedRefreshInterval then
        lastOwnedRefresh = os.clock()
        refreshOwned()
    end
    entries = collectEntries(includeBelowMin or false)

    local alive = {}
    for _, e in ipairs(entries) do alive[e.key] = true end
    local stale = {}
    for key in pairs(setsByModel) do
        if not alive[key] then table.insert(stale, key) end
    end
    for _, key in ipairs(stale) do removeSet(key) end
end

-- ============ TELEPORT ============ --
-- Stepped movement instead of one cross-map pop: hops of TpHopDistance
-- along a slight arc, so it reads as fast travel rather than a teleport.
local function steppedMoveTo(char, root, hum, dest, lookPos)
    -- CFrame.lookAt with eye == target produces a NaN CFrame (this once
    -- flung a character to -FLT_MAX when explore's dest XZ equalled its look
    -- XZ), so guarantee a non-degenerate facing direction first
    local lookXZ = Vector3.new(lookPos.X, 0, lookPos.Z)
    local destXZ = Vector3.new(dest.X, 0, dest.Z)
    if (lookXZ - destXZ).Magnitude < 0.1 then
        local fwd = Vector3.new(root.CFrame.LookVector.X, 0, root.CFrame.LookVector.Z)
        if fwd.Magnitude < 0.1 then fwd = Vector3.new(0, 0, -1) end
        lookXZ = destXZ + fwd
    end
    local startPos = root.Position
    local total = (dest - startPos).Magnitude
    if total > 70 then
        local hops = math.ceil(total / CONFIG.TpHopDistance)
        local rayParams = RaycastParams.new()
        rayParams.FilterType = Enum.RaycastFilterType.Exclude
        rayParams.FilterDescendantsInstances = {char}
        local arcHeight = math.min(30, 6 + total * 0.01)
        for i = 1, hops do
            if not Runtime.alive or player.Character ~= char or hum.Health <= 0 then
                return false
            end
            local alpha = i / hops
            local pos = startPos:Lerp(dest, alpha) + Vector3.new(0, math.sin(alpha * math.pi) * arcHeight, 0)
            -- ride the terrain where it rises above the path line; over gaps
            -- (no hit) keep the arc height so we fly across instead of dipping in
            local okHit, hit = pcall(function()
                return workspace:Raycast(
                    Vector3.new(pos.X, math.max(pos.Y, dest.Y) + 60, pos.Z),
                    Vector3.new(0, -180, 0), rayParams)
            end)
            if okHit and hit and hit.Position.Y + 3.5 > pos.Y then
                pos = Vector3.new(pos.X, hit.Position.Y + 3.5, pos.Z)
            end
            root.CFrame = CFrame.lookAt(pos, Vector3.new(lookXZ.X, pos.Y, lookXZ.Z))
            task.wait(CONFIG.TpHopInterval)
        end
    end
    root.CFrame = CFrame.lookAt(dest, Vector3.new(lookXZ.X, dest.Y, lookXZ.Z))
    return true
end

local function tpToEntry(entry)
    local char = player.Character
    local root = char and char:FindFirstChild("HumanoidRootPart")
    local hum = char and char:FindFirstChildOfClass("Humanoid")
    if not root or not hum or hum.Health <= 0 then
        print("[SunlitESP] TP failed: no living character")
        return false
    end
    local target = entryPosition(entry)
    if not target then
        print("[SunlitESP] TP failed: horse model gone")
        return false
    end
    local away = root.Position - target
    away = Vector3.new(away.X, 0, away.Z)
    local dir = away.Magnitude > 0.1 and away.Unit or root.CFrame.LookVector
    local dest = target - dir * 7 + Vector3.new(0, 3.5, 0)
    if not steppedMoveTo(char, root, hum, dest, target) then
        return false
    end
    print(string.format("[SunlitESP] TP -> %s (%s) %s", entry.kind,
        tostring(entry.info.tag or entry.info.id), tostring(entry.info.name or (entry.model and entry.model.Name) or "wild horse")))
    return true
end

local function pickEntry(bestMode)
    rescan(false)
    local best, bestDist = nil, math.huge
    for _, e in ipairs(entries) do
        local pos = entryPosition(e)
        if pos and not horseClaimedByOther(e.model) then
            local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart")
            local dist = root and (pos - root.Position).Magnitude or math.huge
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

-- Screen-edge position + arrow for targets behind the camera or off-screen,
-- so qualifying horses are visible from anywhere, not just in view.
local function edgeIndicator(camera, targetPos)
    local vp = camera.ViewportSize
    local point = camera:WorldToViewportPoint(targetPos)
    local dir = Vector2.new(point.X - vp.X / 2, point.Y - vp.Y / 2)
    if point.Z <= 0 then dir = -dir end
    if dir.Magnitude < 0.01 then dir = Vector2.new(1, 0) end
    dir = dir.Unit
    local scale = math.huge
    if math.abs(dir.X) > 0.001 then scale = math.min(scale, (vp.X / 2 - 46) / math.abs(dir.X)) end
    if math.abs(dir.Y) > 0.001 then scale = math.min(scale, (vp.Y / 2 - 40) / math.abs(dir.Y)) end
    local pos = Vector2.new(vp.X / 2, vp.Y / 2) + dir * scale
    local arrow = ">"
    if math.abs(dir.X) >= math.abs(dir.Y) then
        arrow = dir.X >= 0 and ">" or "<"
    else
        arrow = dir.Y >= 0 and "v" or "^"
    end
    return pos, arrow
end

-- ============ AUTO LASSO FOLLOW ============ --
-- The game marks the lassoed horse with a Highlight named "ChaseTarget" for
-- the whole chase/winded/patting phase (removed again at bond). While that
-- highlight exists on a wild horse, glide after it at follow distance so the
-- server-side rope distance stays well inside the snap range (28 studs).
local followState = {target = nil, lastPos = nil, lastAt = 0, vel = Vector3.zero, lastSearchAt = 0, savedWalkSpeed = nil, mountModel = nil, dismountAt = 0}

local function stopFollow(hum, root)
    if followState.savedWalkSpeed and hum then
        pcall(function() hum.WalkSpeed = followState.savedWalkSpeed end)
    end
    followState.savedWalkSpeed = nil
    if hum and root then
        pcall(function() hum:MoveTo(root.Position) end)
    end
    followState.target = nil
    followState.lastPos = nil
    followState.vel = Vector3.zero
    followState.mountModel = nil
    followState.dismountTries = 0
end

local function findLassoTarget()
    local wild = workspace:FindFirstChild("World") and workspace.World:FindFirstChild("WildMounts")
    if not wild then return nil end
    for _, model in ipairs(wild:GetChildren()) do
        if model:IsA("Model") and model:FindFirstChild("ChaseTarget", true) then
            return model
        end
    end
    return nil
end

local function promptWorldPos(prompt)
    local parent = prompt and prompt.Parent
    if not parent then return nil end
    local ok1, v1 = pcall(function() return parent.WorldPosition end)
    if ok1 and typeof(v1) == "Vector3" then return v1 end
    local ok2, v2 = pcall(function() return parent.Position end)
    if ok2 and typeof(v2) == "Vector3" then return v2 end
    local ok3, pv = pcall(function() return parent:GetPivot() end)
    if ok3 and pv then return pv.Position end
    return nil
end

local function findPrompt(model, needle)
    if not model then return nil end
    for _, d in ipairs(model:GetDescendants()) do
        if d:IsA("ProximityPrompt") then
            local hay = (d.Name .. " " .. (d.ActionText or "") .. " " .. (d.ObjectText or "")):lower()
            if hay:find(needle, 1, true) then return d end
        end
    end
    return nil
end

local function mountModelOf(char)
    if not char then return nil end
    for _, child in ipairs(char:GetChildren()) do
        if child:IsA("Model") and child:GetAttribute("MountId") then
            return child
        end
    end
    return nil
end

-- Dismount via the game's own Dismount button when present (its handler is
-- the game's real dismount path), falling back to unsitting the humanoid.
local function tryDismount(hum)
    local pg = player:FindFirstChild("PlayerGui")
    if pg and getconnections then
        for _, d in ipairs(pg:GetDescendants()) do
            if (d:IsA("TextButton") or d:IsA("ImageButton"))
                and type(d.Text) == "string"
                and d.Text:lower():find("dismount", 1, true) then
                local ok, conns = pcall(function() return getconnections(d.Activated) end)
                if ok and type(conns) == "table" then
                    for _, conn in ipairs(conns) do
                        if conn.Function then
                            pcall(function() conn.Function() end)
                            return true
                        end
                    end
                end
                break
            end
        end
    end
    pcall(function() hum.Sit = false end)
    return not hum.Sit
end

trackConn(RunService.RenderStepped:Connect(function(dt)
    if not Runtime.alive then return end
    dt = math.clamp(dt or 0.016, 0, 0.1)

    local char = player.Character
    local root = char and char:FindFirstChild("HumanoidRootPart")
    local hum = char and char:FindFirstChildOfClass("Humanoid")
    if not CONFIG.AutoLassoFollow or not root or not hum or hum.Health <= 0 then
        if followState.target or followState.savedWalkSpeed then stopFollow(hum, root) end
        return
    end

    local now = os.clock()
    -- re-verify the highlight periodically: bond phase and catch-end both
    -- destroy it while the model still exists, which is when following stops
    if followState.target then
        if not followState.target.Parent then
            stopFollow(hum, root)
        elseif (now - followState.lastSearchAt) >= 0.25 then
            followState.lastSearchAt = now
            if not followState.target:FindFirstChild("ChaseTarget", true) then
                stopFollow(hum, root)
            end
        end
        if not followState.target then return end
    end
    if not followState.target then
        if (now - followState.lastSearchAt) < 0.25 then return end
        followState.lastSearchAt = now
        followState.target = findLassoTarget()
        if not followState.target then return end
        if not followState.savedWalkSpeed then
            followState.savedWalkSpeed = hum.WalkSpeed
            hum.WalkSpeed = CONFIG.LassoFollowSpeed
        end
    end

    local ok, pivot = pcall(function() return followState.target:GetPivot() end)
    if not ok or not pivot then
        followState.target = nil
        return
    end
    local pos = pivot.Position
    if followState.lastPos and dt > 0 then
        local instVel = (pos - followState.lastPos) / dt
        if instVel.Magnitude < 1000 then
            followState.vel = followState.vel:Lerp(instVel, 0.35)
        end
    end
    followState.lastPos = pos
    followState.lastAt = now

    local vel = followState.vel
    local velH = Vector3.new(vel.X, 0, vel.Z)
    local running = velH.Magnitude > 4
    local holdDist = running and CONFIG.LassoFollowDist or CONFIG.LassoFollowPatDist
    local dest
    if running then
        dest = pos - velH.Unit * holdDist
    else
        -- settled/winded: hold beside the actual pat prompt point, not the
        -- horse centre, so the prompt is really inside activation range
        local anchorPos = pos
        local patPrompt = findPrompt(followState.target, "pat")
        if patPrompt then
            local pp = promptWorldPos(patPrompt)
            if pp then anchorPos = pp end
        end
        local away = root.Position - anchorPos
        away = Vector3.new(away.X, 0, away.Z)
        local dir = away.Magnitude > 0.1 and away.Unit or root.CFrame.LookVector
        dest = anchorPos + dir * holdDist
    end
    -- lead the horse by roughly the time it takes us to reach the point
    local estDist = (Vector3.new(dest.X, 0, dest.Z) - Vector3.new(root.Position.X, 0, root.Position.Z)).Magnitude
    local lead = math.clamp(estDist / CONFIG.LassoFollowSpeed, 0, 0.6)
    dest = dest + vel * lead

    if hum.Sit then
        -- mounted: glide the mount itself toward the hold point; once the
        -- horse winds down, dismount right at the pat spot (game's own
        -- Dismount button first) and continue on foot below
        if not followState.mountModel or not followState.mountModel.Parent then
            followState.mountModel = mountModelOf(char)
        end
        if not running and (now - followState.dismountAt) >= 1 then
            followState.dismountAt = now
            followState.dismountTries = (followState.dismountTries or 0) + 1
            if followState.dismountTries >= 3 then
                pcall(function() hum.Sit = false end)
            else
                tryDismount(hum)
            end
        end
        if hum.Sit then
            local mount = followState.mountModel
            if mount then
                local okM, mp = pcall(function() return mount:GetPivot() end)
                if okM and mp then
                    local mDest = Vector3.new(dest.X, mp.Position.Y, dest.Z)
                    local toDest = mDest - mp.Position
                    local distM = toDest.Magnitude
                    if distM > 2 then
                        local stepM = math.min(distM, CONFIG.LassoFollowSpeed * dt)
                        local newPos = mp.Position + toDest.Unit * stepM
                        pcall(function()
                            mount:PivotTo(CFrame.lookAt(newPos, Vector3.new(pos.X, newPos.Y, pos.Z)))
                        end)
                    end
                end
            end
            return
        end
        -- dismounted this frame: fall through to on-foot movement below
    end

    -- realistic movement: sprint via WalkSpeed + Humanoid:MoveTo pathing,
    -- no CFrame hops. Your own WASD input still fights through if you steer.
    -- WalkSpeed is re-set every frame: the game's gait controller rewrites
    -- it (standing gait reads ~0), so a one-time set would be overwritten.
    -- Speed scales down with distance to the hold point so the approach
    -- settles beside the horse instead of ramming/spooking it, and inside
    -- the deadband we stand still so the pat prompt isn't shuffled away.
    dest = Vector3.new(dest.X, root.Position.Y, dest.Z)
    local distToDest = (dest - root.Position).Magnitude
    hum.WalkSpeed = math.clamp(distToDest * 2.5, 8, CONFIG.LassoFollowSpeed)
    -- tighter deadband once settled: stand within ~5.5 studs of the prompt
    -- point itself so its activation range is always satisfied
    local deadband = running and CONFIG.LassoFollowDeadband or 1.5
    if distToDest > deadband then
        hum:MoveTo(dest)
    end
end))

-- Void rescue: remember recent grounded positions; if the character ever
-- ends up far below the terrain (bad hop over a gap), put it back on the
-- last safe ground instead of falling forever.
local lastSafePos = nil

trackConn(RunService.Heartbeat:Connect(function()
    if not Runtime.alive then return end
    local char = player.Character
    local root = char and char:FindFirstChild("HumanoidRootPart")
    local hum = char and char:FindFirstChildOfClass("Humanoid")
    if not root or not hum or hum.Health <= 0 then return end
    local p = root.Position
    if p.X ~= p.X or p.Y ~= p.Y or p.Z ~= p.Z or p.Y < -50 then
        local rescue = lastSafePos or Vector3.new(-18, 30, 4)
        pcall(function()
            root.AssemblyLinearVelocity = Vector3.zero
            root.AssemblyAngularVelocity = Vector3.zero
            root.CFrame = CFrame.lookAt(rescue, rescue + Vector3.new(0, 0, -1))
        end)
        warn("[SunlitESP] void rescue -> last safe ground")
        return
    end
    if hum.FloorMaterial ~= Enum.Material.Air then
        if not lastSafePos or (p - lastSafePos).Magnitude > 15 then
            lastSafePos = p
        end
    end
end))

-- Labels are rebuilt at TEXT_HZ, geometry every frame. A meadow streams in a
-- lot of wilds at once and the old loop formatted three strings and pushed
-- ~20 Drawing properties per horse per frame -- pure garbage on a small CPU.
local TEXT_HZ = 0.1

trackConn(RunService.RenderStepped:Connect(function()
    if not Runtime.alive then return end
    local camera = workspace.CurrentCamera
    if not camera or not CONFIG.Enabled then return end

    local vp = camera.ViewportSize
    local tracerFrom = Vector2.new(vp.X / 2, vp.Y - 2)
    local camPos = camera.CFrame.Position
    local showTracers = CONFIG.ShowTracers
    local maxDist = CONFIG.MaxDistance
    local now = os.clock()

    for _, entry in ipairs(entries) do
        local s = setFor(entry.key)
        local pos = entryPosition(entry)
        if not pos or (pos - camPos).Magnitude > maxDist then
            hideSet(s)
        else
            local center = project(camera, pos)
            local top = project(camera, pos + Vector3.new(0, entry.height * 0.5, 0))
            local bottom = project(camera, pos - Vector3.new(0, entry.height * 0.5, 0))
            local col = entry.info.color
            if not center or not top or not bottom then
                -- off-screen/behind: show a screen-edge indicator so the
                -- horse is visible from anywhere, with direction + distance
                local edgePos, arrow = edgeIndicator(camera, pos)
                local dist = (pos - camPos).Magnitude
                if s.mode ~= "edge" then
                    s.mode = "edge"
                    s.box.Visible = false
                    s.info.Visible = false
                    s.dist.Visible = false
                    s.rarity.Visible = true
                    s.rarity.Size = 17
                end
                if (now - s.textAt) >= TEXT_HZ then
                    s.textAt = now
                    s.rarityText = string.format("%s %s [%d studs]", arrow, entry.info.tag or entry.info.id, math.floor(dist))
                end
                if s.rarityText and s.rarity.Text ~= s.rarityText then s.rarity.Text = s.rarityText end
                if s.curCol ~= col then
                    s.curCol = col
                    s.rarity.Color = col
                    s.tracer.Color = col
                end
                s.rarity.Position = edgePos
                if s.tracer.Visible ~= showTracers then s.tracer.Visible = showTracers end
                if showTracers then
                    s.tracer.From = tracerFrom
                    s.tracer.To = edgePos
                end
            else
                local h = math.abs(bottom.Y - top.Y)
                local w = math.max(h * 0.9, 6)
                local x = top.X - w / 2
                local y = math.min(top.Y, bottom.Y)
                local dist = (pos - camPos).Magnitude
                local labelX = center.X
                if s.mode ~= "box" then
                    s.mode = "box"
                    s.rarity.Visible = true
                    s.rarity.Size = 18
                    s.info.Visible = true
                    s.dist.Visible = true
                end

                if h >= 8 then
                    if not s.box.Visible then s.box.Visible = true end
                    s.box.Position = Vector2.new(x, y)
                    s.box.Size = Vector2.new(w, h)
                elseif s.box.Visible then
                    s.box.Visible = false
                end

                if s.curCol ~= col then
                    s.curCol = col
                    s.box.Color = col
                    s.rarity.Color = col
                    s.tracer.Color = col
                end

                if (now - s.textAt) >= TEXT_HZ then
                    s.textAt = now
                    s.rarityText = (entry.info.tag or entry.info.id)
                        .. (entry.info.albino and " ALBINO" or "")
                        .. string.format(" [%d studs]", math.floor(dist))
                end
                if s.rarityText and s.rarity.Text ~= s.rarityText then s.rarity.Text = s.rarityText end

                -- name/breed pair, or the full tag detail line when ShowDetails
                -- is on (coat | pattern | marking | eyes | traits | size).
                -- Compare instead of cache-once so the toggle applies live.
                local wantLabel
                if CONFIG.ShowDetails and entry.info.detail and entry.info.detail ~= "" then
                    wantLabel = entry.info.detail:sub(1, 96)
                else
                    wantLabel = entry.info.name
                        or (tostring(entry.info.breed) .. " " .. tostring(entry.info.coat))
                end
                if s.labelText ~= wantLabel then
                    s.labelText = wantLabel
                    s.info.Text = wantLabel
                end
                if s.kindText ~= entry.kind then
                    s.kindText = entry.kind
                    s.dist.Text = string.format("[%s]", entry.kind)
                end

                s.rarity.Position = Vector2.new(labelX, y - 34)
                s.info.Position = Vector2.new(labelX, y - 18)
                s.dist.Position = Vector2.new(labelX, y + h + 2)

                if s.tracer.Visible ~= showTracers then s.tracer.Visible = showTracers end
                if showTracers then
                    s.tracer.From = tracerFrom
                    s.tracer.To = center
                end
            end
        end
    end
end))

-- Auto-TP: fly straight to the nearest/best qualifying horse the ESP shows.
-- Arrival check + cooldown stop it re-teleporting every scan while close.
local lastAutoTpAt = -10
local autoTpTargetId = nil
local autoTpDropdown = nil
-- Hoisted so the Secret profile can re-point the dropdowns at its own
-- selection; they are built inside buildGui, which runs after this.
local rarityDropdown = nil
local huntDropdown = nil
local exploreDropdown = nil
local wildHuntLabel = nil

local function turnAutoTpOff()
    CONFIG.AutoTpMode = "off"
    autoTpTargetId = nil
    if autoTpDropdown then
        pcall(function() autoTpDropdown:Select("Off") end)
    end
end

-- A horse another player is already after: game marks it with a
-- ChaseTarget highlight while lassoed/chased, and the player stands at it
-- during pat/bond (highlight gone by then). Never target those -- server
-- rejects the lasso ("Someone else is already after that one").
local function horseClaimedByOther(model)
    if not model or not model.Parent then return false end
    if model:FindFirstChild("ChaseTarget", true) then return true end
    local okPivot, hp = pcall(function() return model:GetPivot().Position end)
    if not okPivot or not hp then return false end
    for _, p in ipairs(Players:GetPlayers()) do
        if p ~= player and p.Character then
            local r = p.Character:FindFirstChild("HumanoidRootPart")
            if r and (r.Position - hp).Magnitude < 12 then return true end
        end
    end
    return false
end

local function autoTpStep()
    if CONFIG.AfkEnabled then return end
    local mode = CONFIG.AutoTpMode
    if mode ~= "nearest" and mode ~= "best" then return end
    if not CONFIG.Enabled then return end
    local char = player.Character
    local root = char and char:FindFirstChild("HumanoidRootPart")
    local hum = char and char:FindFirstChildOfClass("Humanoid")
    if not root or not hum or hum.Health <= 0 then return end

    local best, bestDist = nil, math.huge
    for _, e in ipairs(entries) do
        local pos = entryPosition(e)
        if pos and not horseClaimedByOther(e.model) then
            local dist = (pos - root.Position).Magnitude
            e._dist = dist
            if mode == "best" then
                if not best or e.info.index > best.info.index
                    or (e.info.index == best.info.index and dist < bestDist) then
                    best, bestDist = e, dist
                end
            elseif dist < bestDist then
                best, bestDist = e, dist
            end
        end
    end
    if not best then return end
    -- one-and-done per activation: arriving, or the target horse vanishing
    -- (caught/despawned), switches AutoTP off instead of chaining teleports
    if bestDist <= CONFIG.AutoTpArrivalDist then
        turnAutoTpOff()
        return
    end
    if autoTpTargetId and best.mountId ~= autoTpTargetId then
        turnAutoTpOff()
        return
    end
    if (os.clock() - lastAutoTpAt) < CONFIG.AutoTpCooldown then return end
    -- stay inconspicuous: don't auto-TP while another player is near you
    -- or near the destination horse
    if CONFIG.AutoTpNeedsPrivacy then
        local targetPos = entryPosition(best)
        if targetPos then
            for _, other in ipairs(Players:GetPlayers()) do
                if other ~= player and other.Character then
                    local oRoot = other.Character:FindFirstChild("HumanoidRootPart")
                    if oRoot and ((oRoot.Position - root.Position).Magnitude < 35
                        or (oRoot.Position - targetPos).Magnitude < 35) then
                        return
                    end
                end
            end
        end
    end
    lastAutoTpAt = os.clock()
    autoTpTargetId = best.mountId
    tpToEntry(best)
end

-- ============ AFK CATCH LOOP ============ --
-- Stepped by server events (CatchStart/ChaseState/BondRound/CatchEnd): find
-- best wild -> TP-walk to it -> equip lasso + fire its LassoPrompt ->
-- AutoLassoFollow chase -> fire pat prompt when winded -> answer bond
-- rounds (guide/hold/clue solver) -> repeat on the next horse.
local afk = {
    catchId = nil, info = nil, targetModel = nil, targetMountId = nil,
    chasePhase = nil, bondRound = nil, bondAt = 0, chosenKey = nil,
    targetEntry = nil, targetSince = 0, lastTpAt = 0, lastLassoAt = 0,
    lassoAttempts = 0, lassoEquipped = false, lastPatAt = 0, catchStartedAt = 0,
    lastResult = nil, exploreIdx = 0, exploreArrivedAt = 0, exploreRetryAt = 0,
    routeCursor = 0, sweepDoneAt = nil, sweepHadTarget = false, dryLaps = 0, exploreWild = 0, exploreGrowAt = 0,
    wildHuntCatch = false,
}
local afkBlacklist = {}

local function afkRemote(name)
    local folder = ReplicatedStorage:FindFirstChild("Remotes")
    return folder and folder:FindFirstChild(name)
end

local function listenRemote(name, fn)
    local r = afkRemote(name)
    if r then trackConn(r.OnClientEvent:Connect(fn)) end
end

listenRemote("CatchStart", function(cid, info)
    afk.catchId = cid
    afk.info = info
    afk.chasePhase = "chase"
    afk.catchStartedAt = os.clock()
    afk.targetModel = type(info) == "table" and info.model or nil
    afk.bondRound = nil
    afk.chosenKey = nil
    afk.patAttempts = 0
    -- CatchStart still ships the legacy tier id in info.rarity (Common..Mythic);
    -- print the star label the game shows for that tier instead.
    local tier = type(info) == "table" and info.rarity or nil
    local label = starLabelOf(tier) or tostring(tier or "?")
    print(string.format("[SunlitESP] AFK catch started: %s", tostring(label)))
end)

listenRemote("ChaseState", function(cid, data)
    if cid == afk.catchId and type(data) == "table" then
        afk.chasePhase = data.phase
        afk.dist = data.dist
        afk.range = data.range
        afk.stamina = data.stamina
    end
end)

listenRemote("BondRound", function(cid, round)
    if cid == afk.catchId then
        afk.bondRound = round
        afk.bondAt = os.clock()
    end
end)

listenRemote("BondResult", function(cid, res)
    if cid == afk.catchId then afk.bondRound = nil end
end)

listenRemote("CatchEnd", function(cid, res)
    if cid == afk.catchId then
        afk.lastResult = type(res) == "table" and res.success or nil
        print("[SunlitESP] AFK catch ended, success=" .. tostring(afk.lastResult))
        afk.catchId = nil
        afk.info = nil
        afk.targetModel = nil
        afk.targetMountId = nil
        afk.targetEntry = nil
        afk.chasePhase = nil
        afk.bondRound = nil
        afk.chosenKey = nil
        afk.lassoEquipped = false
        afk.lassoAttempts = 0
        afk.wildHuntCatch = false
    end
end)

local function firePrompt(prompt)
    if not prompt then return false end
    if fireproximityprompt then
        local ok = pcall(function() fireproximityprompt(prompt) end)
        if ok then return true end
    end
    local ok = pcall(function()
        prompt:InputHoldBegin()
        task.wait(0.15)
        prompt:InputHoldEnd()
    end)
    return ok
end

local BOND_SYNONYMS = {
    nervous = {"slow", "still", "quiet", "back", "gentle", "wait"},
    scared = {"slow", "still", "back", "quiet", "gentle"},
    afraid = {"slow", "still", "back", "quiet", "gentle"},
    fearful = {"slow", "still", "back", "quiet", "gentle"},
    spooked = {"still", "slow", "back", "quiet"},
    startled = {"still", "slow", "back", "quiet"},
    curious = {"approach", "offer", "step", "forward", "treat"},
    hungry = {"treat", "food", "offer", "feed"},
    angry = {"back", "away", "still", "wait"},
    aggressive = {"back", "away", "still", "wait"},
    playful = {"play", "approach", "bounce", "toss"},
    tired = {"quiet", "still", "gentle", "rest"},
    sleepy = {"quiet", "still", "gentle", "rest"},
    calm = {"approach", "gentle", "slow", "pat"},
}

local function solveBond(round)
    if type(round) ~= "table" then return nil end
    if round.hold then return "Hold" end
    if round.guide then return round.guide end
    local actions = afk.info and afk.info.actions
    if type(actions) ~= "table" or #actions == 0 then return nil end
    local text = ((round.moodName or "") .. " " .. (round.text or "") .. " " .. (round.tip or "")):lower()
    local mood = (round.moodName or ""):lower()
    local bestId, bestScore = nil, -1
    for _, act in ipairs(actions) do
        if type(act) == "table" and act.id then
            local hay = ((act.label or "") .. " " .. tostring(act.id)):lower()
            local score = 0
            for word in hay:gmatch("[%a]+") do
                if #word > 2 and text:find(word, 1, true) then score = score + 3 end
            end
            for synMood, syns in pairs(BOND_SYNONYMS) do
                if mood:find(synMood, 1, true) then
                    for _, syn in ipairs(syns) do
                        if hay:find(syn, 1, true) then score = score + 4 end
                    end
                end
            end
            if score > bestScore then bestScore = score; bestId = act.id end
        end
    end
    return bestId or actions[1].id
end

local function sendBondChoice(choice)
    local remote = afkRemote("BondChoice")
    if not remote or not afk.catchId or not afk.bondRound then return false end
    local key = tostring(afk.catchId) .. ":" .. tostring(afk.bondRound.no)
    if afk.chosenKey == key then return false end
    afk.chosenKey = key
    local ok = pcall(function()
        remote:FireServer(afk.catchId, afk.bondRound.no, choice)
    end)
    if ok then
        print(string.format("[SunlitESP] AFK bond choice %s (round %s)", tostring(choice), tostring(afk.bondRound.no)))
    end
    return ok
end

local function pickAfkTargetRaw(root)
    local all = collectEntries(true)
    local now = os.clock()
    local best, bestDist = nil, math.huge
    local function consider(e)
        if e.kind ~= "wild" or not e.model or not e.model.Parent or not e.mountId then return end
        if (afkBlacklist[e.mountId] or 0) > now then return end
        if horseClaimedByOther(e.model) then return end
        local pos = entryPosition(e)
        if not pos then return end
        local dist = (pos - root.Position).Magnitude
        e._dist = dist
        if not best or e.info.index > best.info.index
            or (e.info.index == best.info.index and dist < bestDist) then
            best, bestDist = e, dist
        end
    end
    -- hunt-tier set overrides both modes: only the ticked tiers, nothing else
    local huntSet = CONFIG.AfkHuntRarities
    if huntSet and next(huntSet) then
        for _, e in ipairs(all) do
            if matchesRarity(huntSet, e.info) then consider(e) end
        end
        return best
    end
    if CONFIG.AfkTargetMode == "selected" then
        -- selected mode hunts the ticked Stars/Specials only: falling back to
        -- any wild used to keep the loop busy on junk horses and the map was
        -- never reported dry for the sweep -> hop gate
        for _, e in ipairs(all) do
            if matchesRarity(CONFIG.Rarities, e.info) then consider(e) end
        end
        return best
    end
    for _, e in ipairs(all) do consider(e) end
    return best
end

-- Explore validation: in Highest mode a below-minimum best horse is not
-- worth settling for, so report no target and let exploration move on.
local function pickAfkTarget(root)
    local best = pickAfkTargetRaw(root)
    if best and (CONFIG.AfkExplore or CONFIG.AutoHopEnabled) and CONFIG.AfkTargetMode == "highest"
        and not (CONFIG.AfkHuntRarities and next(CONFIG.AfkHuntRarities)) then
        local minSet = CONFIG.AfkExploreMinRarities
        if minSet and next(minSet) and not matchesRarity(minSet, best.info) then
            return nil
        end
    end
    return best
end

-- Auto-claim: on catch success the mount is already owned server-side; the
-- Claim button only dismisses the reveal card. Activate that button via its
-- own Activated connections (game's windUI-free closeCard handler), falling
-- back to destroying the card if no connection could be called.
local claimFrame, claimSeenAt = nil, 0

local function tryAutoClaim()
    if not CONFIG.AfkAutoClaim then return end
    local pg = player:FindFirstChild("PlayerGui")
    if not pg then return end
    local frame = pg:FindFirstChild("TamedReveal", true)
    if not frame then
        claimFrame, claimSeenAt = nil, 0
        return
    end
    if claimFrame ~= frame then
        claimFrame = frame
        claimSeenAt = os.clock()
        return
    end
    if (os.clock() - claimSeenAt) < 0.8 then return end

    local button = nil
    for _, d in ipairs(frame:GetDescendants()) do
        if (d:IsA("TextButton") or d:IsA("ImageButton")) and d.Text == "Claim" then
            button = d
            break
        end
    end
    local clicked = false
    if button and getconnections then
        local ok, conns = pcall(function() return getconnections(button.Activated) end)
        if ok and type(conns) == "table" then
            for _, conn in ipairs(conns) do
                if conn.Function then
                    local okF = pcall(function() conn.Function() end)
                    if okF then clicked = true end
                end
            end
        end
    end
    task.wait(0.3)
    if frame.Parent then
        pcall(function() frame:Destroy() end)
        print("[SunlitESP] AFK auto-claim (reveal dismissed)")
    elseif clicked then
        print("[SunlitESP] AFK auto-claim")
    end
    claimFrame, claimSeenAt = nil, 0
end

-- ============ AFK ROAM (route) ============ --
-- Streaming only replicates horses near you, so the AFK loop physically walks
-- a route over the map's own minimap markers, holding at each one until the
-- area stops gaining wilds, then scanning. Two shapes:
--   "x"     the drawn hunting pattern: NW->SE diagonal, SW->NE diagonal, then
--           the southern band there and back
--   "sweep" serpentine over the whole marker set
-- Every waypoint is a real zone marker, never an invented coordinate, so no
-- leg of the route can land in unloaded terrain.
local afkZones = nil

local function getAfkZones()
    if afkZones then return afkZones end
    afkZones = {}
    local folder = ReplicatedStorage:FindFirstChild("MinimapZones")
    if folder then
        for _, c in ipairs(folder:GetChildren()) do
            local ok, v = pcall(function() return c.Value end)
            if ok and typeof(v) == "CFrame" then
                table.insert(afkZones, {name = c.Name, pos = v.Position})
            end
        end
    end
    -- NOTE: World area-folder centroids are deliberately NOT added here:
    -- sampled centroids landed on template/staging geometry thousands of
    -- studs off-map (Arenas averaged ~9,800 studs away). The minimap zones
    -- above are the authoritative area centers and already cover the map.
    return afkZones
end

-- Roblox puts north on -Z, so +Z is the bottom of the drawn map: the southern
-- band is the high-Z end. Reported once at route build so it can be eyeballed.
local function routeBounds(zones)
    local minX, maxX, minZ, maxZ = math.huge, -math.huge, math.huge, -math.huge
    for _, z in ipairs(zones) do
        if z.pos.X < minX then minX = z.pos.X end
        if z.pos.X > maxX then maxX = z.pos.X end
        if z.pos.Z < minZ then minZ = z.pos.Z end
        if z.pos.Z > maxZ then maxZ = z.pos.Z end
    end
    return minX, maxX, minZ, maxZ
end

local function indexSorted(zones, cmp)
    local idx = {}
    for i = 1, #zones do idx[i] = i end
    table.sort(idx, function(a, b) return cmp(zones[a], zones[b]) end)
    return idx
end

local function buildCrossLegs(zones)
    local minX, maxX, minZ, maxZ = routeBounds(zones)
    local legs = {}
    -- arm one: NW corner -> SE corner (x and z rising together)
    legs[#legs + 1] = indexSorted(zones, function(a, b)
        local sa = (a.pos.X - minX) + (a.pos.Z - minZ)
        local sb = (b.pos.X - minX) + (b.pos.Z - minZ)
        if sa ~= sb then return sa < sb end
        return a.pos.X < b.pos.X
    end)
    -- arm two: SW corner -> NE corner (x rising as z falls)
    legs[#legs + 1] = indexSorted(zones, function(a, b)
        local sa = (a.pos.X - minX) - (a.pos.Z - minZ)
        local sb = (b.pos.X - minX) - (b.pos.Z - minZ)
        if sa ~= sb then return sa < sb end
        return a.pos.X < b.pos.X
    end)
    -- southern band, left to right then back, like the two bottom passes
    local bandFrom = minZ + (maxZ - minZ) * 0.62
    local band = {}
    for i, z in ipairs(zones) do
        if z.pos.Z >= bandFrom then band[#band + 1] = i end
    end
    table.sort(band, function(a, b) return zones[a].pos.X < zones[b].pos.X end)
    if #band > 1 then
        legs[#legs + 1] = band
        local back = {}
        for i = #band, 1, -1 do back[#back + 1] = band[i] end
        legs[#legs + 1] = back
    end
    return legs
end

local function buildSerpentine(zones)
    local minX, maxX, minZ, maxZ = routeBounds(zones)
    local spanZ = math.max(maxZ - minZ, 1)
    local rows = math.max(2, math.min(6, math.floor(math.sqrt(#zones))))
    return indexSorted(zones, function(a, b)
        local ra = math.floor((a.pos.Z - minZ) / spanZ * rows)
        local rb = math.floor((b.pos.Z - minZ) / spanZ * rows)
        if ra ~= rb then return ra < rb end
        -- alternate direction per row: long parallel legs, no backtracking
        if ra % 2 == 0 then return a.pos.X < b.pos.X end
        return a.pos.X > b.pos.X
    end)
end

local route, routeModeBuilt = nil, nil

-- The markers are packed far tighter than the streaming radius (48 of them,
-- 355 studs between neighbours, against a 1024-stud stream). Visiting every
-- one of them is the same coverage bought ten times over, so a stop is kept
-- only when nothing already kept is within RouteCover of it. The survivors
-- stay in route order, so the shape of the pattern is preserved.
local function reduceToCoverage(zones, order, radius)
    if radius <= 0 or #order == 0 then return order end
    local kept = {}
    for _, i in ipairs(order) do
        local z = zones[i]
        local covered = false
        for _, k in ipairs(kept) do
            if (z.pos - zones[k].pos).Magnitude < radius then covered = true break end
        end
        if not covered then kept[#kept + 1] = i end
    end
    return kept
end

local function buildRoute()
    local zones = getAfkZones()
    if #zones == 0 then return nil end
    if route and routeModeBuilt == CONFIG.RouteMode then return route end
    local flat = {}
    local legs = (CONFIG.RouteMode == "x") and buildCrossLegs(zones) or {buildSerpentine(zones)}
    for _, leg in ipairs(legs) do
        for _, i in ipairs(leg) do flat[#flat + 1] = i end
    end
    if CONFIG.RouteFill and CONFIG.RouteMode == "x" then
        -- the cross leaves wedges unvisited between its arms; finish with a
        -- serpentine so a full sweep really means the whole marker set
        local seen = {}
        for _, i in ipairs(flat) do seen[i] = true end
        for _, i in ipairs(buildSerpentine(zones)) do
            if not seen[i] then flat[#flat + 1] = i end
        end
    end
    local markers = #flat
    flat = reduceToCoverage(zones, flat, tonumber(CONFIG.RouteCover) or 0)
    route, routeModeBuilt = flat, CONFIG.RouteMode
    local minX, maxX, minZ, maxZ = routeBounds(zones)
    local function nearestName(px, pz)
        local best, bestD = "?", math.huge
        for _, z in ipairs(zones) do
            local d = (z.pos.X - px) ^ 2 + (z.pos.Z - pz) ^ 2
            if d < bestD then bestD, best = d, z.name end
        end
        return best
    end
    print(string.format("[SunlitESP] route %s: %d stops from %d markers, map %.0f x %.0f studs",
        CONFIG.RouteMode, #route, markers, maxX - minX, maxZ - minZ))
    -- Which marker anchors each arm. If these read wrong for the drawn map the
    -- whole pattern is mirrored, and the fix is the level of the Z compare in
    -- routeBounds, not the route logic.
    print(string.format("[SunlitESP] corners NW=%s NE=%s SW=%s SE=%s",
        nearestName(minX, minZ), nearestName(maxX, minZ),
        nearestName(minX, maxZ), nearestName(maxX, maxZ)))
    return route
end

local function wildCount()
    local wild = workspace:FindFirstChild("World") and workspace.World:FindFirstChild("WildMounts")
    if not wild then return 0 end
    return #wild:GetChildren()
end

-- One line per stop once it has settled: what was actually standing there.
-- The tier comes from the same classifier the ESP uses, so a Secret showing
-- in this log is the same Secret the ESP painted.
local function reportStop(zname, wilds, held)
    local bestIdx, bestName, seen, secret = 0, "none", 0, false
    for _, e in ipairs(collectEntries(true)) do
        if e.kind == "wild" then
            seen = seen + 1
            if e.info.index > bestIdx then
                bestIdx, bestName = e.info.index, (e.info.tag or e.info.id)
            end
            if e.info.special == "Secret" or e.info.special == "Chimera" then
                secret = true
            end
        end
    end
    print(string.format("[SunlitESP] stop %s: %d wilds streamed, best=%s, held %.1fs",
        zname, seen, bestName, held))
    if secret then
        print("[SunlitESP] SECRET at " .. zname)
    end
end

local function nextRouteStop(now)
    local idxs = buildRoute()
    if not idxs or #idxs == 0 then return nil end
    if (afk.routeCursor or 0) == 0 then sweepFound = false end
    afk.routeCursor = (afk.routeCursor or 0) + 1
    if afk.routeCursor > #idxs then
        afk.routeCursor = 1
        afk.sweepDoneAt = now
        afk.sweepHadTarget = sweepFound
        if afk.sweepHadTarget then
            -- a lap that saw a wanted horse is not evidence of a dry server:
            -- the streak restarts and the loop walks another full lap
            afk.dryLaps = 0
        else
            afk.dryLaps = (afk.dryLaps or 0) + 1
        end
        spendNote = nil
        sweepFound = false
        sweepFoundAt = 0
        local need = math.clamp(tonumber(CONFIG.HopSweeps) or 1, 1, 10)
        print(string.format("[SunlitESP] route complete - full sweep of every marker (%s) | dry laps %d/%d",
            afk.sweepHadTarget and "wanted horse seen this lap" or "no wanted horse seen",
            afk.dryLaps or 0, need))
    end
    return idxs[afk.routeCursor], #idxs
end

local function exploreStep(char, root, hum, now)
    -- Auto Hop's gate is a completed route lap, so the sweep must run whenever
    -- hopping is armed even if the standalone Explore toggle is off
    if not CONFIG.AfkExplore and not CONFIG.AutoHopEnabled then return end
    local zones = getAfkZones()
    if #zones == 0 then return end

    if afk.exploreIdx == 0 then
        if afk.exploreRetryAt and now < afk.exploreRetryAt then return end
        local idx, total = nextRouteStop(now)
        if not idx then
            afk.exploreRetryAt = now + 5
            return
        end
        local z = zones[idx]
        local destY = z.pos.Y + 4
        local okRay, hit = pcall(function()
            return workspace:Raycast(Vector3.new(z.pos.X, z.pos.Y + 120, z.pos.Z), Vector3.new(0, -240, 0))
        end)
        if okRay and hit then destY = hit.Position.Y + 3.5 end
        -- far zones have no geometry streamed yet, so a raycast miss means
        -- "not loaded", not "void" -- fall back to marker height and let the
        -- terrain-aware hops plus the void rescue handle the approach
        local dist = (z.pos - root.Position).Magnitude
        print(string.format("[SunlitESP] roam %d/%d -> %s (%.0f studs)",
            afk.routeCursor or 0, total or 0, z.name, dist))
        if steppedMoveTo(char, root, hum, Vector3.new(z.pos.X, destY, z.pos.Z), z.pos) then
            afk.exploreIdx = idx
            afk.exploreArrivedAt = os.clock()
            afk.exploreWild = wildCount()
            afk.exploreGrowAt = os.clock()
        else
            -- died or respawned mid-hop: do not sit on this stop
            afk.exploreIdx = 0
            afk.exploreRetryAt = os.clock() + 2
        end
        return
    end

    -- standing at a stop: hold until the area stops gaining horses, then move
    local wc = wildCount()
    if wc ~= afk.exploreWild then
        afk.exploreWild = wc
        afk.exploreGrowAt = now
    end
    local held = now - afk.exploreArrivedAt
    local settled = (now - afk.exploreGrowAt) >= CONFIG.StreamSettle
    if (held >= CONFIG.DwellMin and settled) or held >= CONFIG.AfkExploreDwell then
        local here = zones[afk.exploreIdx]
        if here then reportStop(here.name, wc, held) end
        afk.exploreIdx = 0
    end
end

-- Auto server hop: after a COMPLETED route with nothing qualifying streamed
-- in, leave for a server that has not already been picked over. Plain
-- Teleport() is free to land you back in the same job, so the job id comes
-- from Roblox's own public server list and is chosen by free slots -- an
-- emptier server means a wild population nobody has hunted yet.
local nextHopAt = 0
local hopSessionStart = 0

local function wildHuntIncoming()
    -- The countdown/active banner lives in a frame literally named
    -- WildHuntHUD under GameHud. (Other "Wild Hunt" texts are a permanent
    -- dev event panel -- gating on those would suppress hops forever.)
    local pg = player:FindFirstChild("PlayerGui")
    if not pg then return false end
    for _, d in ipairs(pg:GetDescendants()) do
        if d.Name == "WildHuntHUD" then
            local okV, vis = pcall(function() return d.Visible end)
            local okS, sz = pcall(function() return d.AbsoluteSize end)
            return okV and vis and okS and sz ~= nil and sz.X > 0 and sz.Y > 0
        end
    end
    return false
end

-- ============ JOB LEDGER ============ --
-- Every server this script has stood in is recorded, and the hop picker
-- refuses all of them. "A different server" is then a filter over real ids
-- rather than a hope that TeleportService cooperates.
local hopSeenSet = nil

local function hopLedger()
    if hopSeenSet then return hopSeenSet end
    hopSeenSet = {}
    for _, id in ipairs(CONFIG.HopSeen) do hopSeenSet[id] = true end
    return hopSeenSet
end

-- Returns true the first time a job is recorded. A repeat is not an error --
-- rejoining a server by hand is legal -- it just never counts as fresh.
local function markJobSeen(id)
    if type(id) ~= "string" or #id < 8 then return false end
    local set = hopLedger()
    if set[id] then return false end
    set[id] = true
    table.insert(CONFIG.HopSeen, id)
    while #CONFIG.HopSeen > 60 do table.remove(CONFIG.HopSeen, 1) end
    return true
end

local function jobIsSeen(id)
    return hopLedger()[id] == true
end

-- Both orders are merged: Asc surfaces the quiet/new instances, Desc the busy
-- ones, and either can come back empty depending on the place.
local function serverPool()
    local pool, seen = {}, {}
    for _, order in ipairs({"Asc", "Desc"}) do
        local url = string.format(
            "https://games.roblox.com/v1/games/%d/servers/Public?sortOrder=%s&excludeFullGames=true&limit=100",
            game.PlaceId, order)
        local ok, body = pcall(function() return game:HttpGet(url) end)
        if ok and type(body) == "string" and #body > 16 then
            local okDecode, data = pcall(function() return HttpService:JSONDecode(body) end)
            if okDecode and type(data) == "table" and type(data.data) == "table" then
                for _, s in ipairs(data.data) do
                    if type(s) == "table" and type(s.id) == "string" and #s.id > 8 and not seen[s.id] then
                        seen[s.id] = true
                        pool[#pool + 1] = s
                    end
                end
            end
        end
    end
    return pool
end

-- Returns jobId, reason it could not pick one, candidate count. Every
-- rejection is a hard filter: current job, the job we just left, and anything
-- already in the ledger.
local function freshServerJobId()
    if type(game.HttpGet) ~= "function" then return nil, "HttpGet unavailable" end
    local pool = serverPool()
    if #pool == 0 then return nil, "server list returned nothing" end
    local current = game.JobId
    local best, bestScore, candidates = nil, -math.huge, 0
    for _, s in ipairs(pool) do
        local playing = tonumber(s.playing) or 0
        local maxP = tonumber(s.maxPlayers) or 0
        if s.id ~= current and s.id ~= CONFIG.LastJobId and not jobIsSeen(s.id) and maxP > playing then
            candidates = candidates + 1
            -- emptier wins, and an empty server wins hardest: a wild
            -- population nobody has walked over yet
            local score = (maxP - playing) * 100 - playing * 3
            if score > bestScore then bestScore, best = score, s.id end
        end
    end
    if not best then
        return nil, string.format("all %d listed servers are already in the ledger", #pool)
    end
    return best, nil, candidates
end

-- The script has to come back on its own after the hop. queue_on_teleport is
-- the executor hook for that; without it the autoexec loader is the fallback.
local function queueRerunOnJoin()
    -- Fresh GitHub copy first: the workspace file survives teleports but goes
    -- stale every time the repo is updated from the dev folder (a stale copy
    -- loaded an old build after a hop). Local readfile is the offline fallback.
    local loader = 'local src; '
        .. 'local ok, body = pcall(function() return game:HttpGet("https://raw.githubusercontent.com/PinkWards/my-scripts/main/SunlitMeadowESP.lua?t=" .. os.time()) end); '
        .. 'if ok and type(body) == "string" and #body > 1000 then src = body end; '
        .. 'if not src then local okL, localSrc = pcall(readfile, "SunlitMeadowESP.lua"); '
        .. 'if okL and type(localSrc) == "string" and #localSrc > 1000 then src = localSrc end end; '
        .. 'assert(src, "SunlitMeadowESP source unavailable after teleport"); '
        .. 'return assert(loadstring(src))()'
    -- appended, never a literal with possible nils: a hole in the first
    -- position stops ipairs before it ever reaches a real function
    local candidates = {}
    if type(queue_on_teleport) == "function" then table.insert(candidates, queue_on_teleport) end
    if type(queueonteleport) == "function" then table.insert(candidates, queueonteleport) end
    if type(syn) == "table" and type(syn.queue_on_teleport) == "function" then
        table.insert(candidates, syn.queue_on_teleport)
    end
    for _, fn in ipairs(candidates) do
        if pcall(function() fn(loader) end) then return true end
    end
    return false
end

-- A character in the middle of an action must never be yanked off by a hop
-- without the player saying so. Catches (afk.catchId), a live bond round or a
-- Wild Hunt work are hard blocks -- those are never interrupted. Everything
-- else that ties the character up (roping/chasing a wild, riding a mount,
-- sitting in a seat) asks first: evalHopGate returns the reason, maybeAutoHop
-- shows the prompt, and only the prompt's "Hop now" calls hopServer again
-- with confirmed=true. Manual API.hopNow() while busy hits the same prompt.
local function characterBusyReason()
    local char = player.Character
    local hum = char and char:FindFirstChildOfClass("Humanoid")
    if afk.catchId then return "catch in progress" end
    if afk.bondRound then return "bond round in progress" end
    if afk.wildHuntCatch then return "Wild Hunt catch in progress" end
    if afk.targetEntry then
        local tag = afk.targetEntry.info and (afk.targetEntry.info.tag or afk.targetEntry.info.id)
        return "roping a wild horse" .. (tag and (" (" .. tostring(tag) .. ")") or "")
    end
    if followState.target then return "chasing a lassoed horse" end
    if findLassoTarget() then return "lassoed horse on the line" end
    if hum and hum.Sit then return "riding a mount" end
    if char and char:FindFirstChildOfClass("VehicleSeat") then return "seated in a vehicle" end
    return nil
end

local hopPromptGui, hopPromptReason = nil, nil

local function closeBusyHopPrompt()
    if hopPromptGui then pcall(function() hopPromptGui:Destroy() end) end
    hopPromptGui, hopPromptReason = nil, nil
end

local function promptBusyHop(reason, onConfirm)
    reason = tostring(reason or "busy")
    if hopPromptGui and hopPromptReason == reason then return true end
    closeBusyHopPrompt()
    local pg = player:FindFirstChild("PlayerGui")
    if not pg then
        print("[SunlitESP] hop paused - character busy: " .. reason .. " (no PlayerGui for prompt)")
        return false
    end
    local ok, err = pcall(function()
        local sg = Instance.new("ScreenGui")
        sg.Name = "SunlitESPHopPrompt"
        sg.ResetOnSpawn = false
        sg.IgnoreGuiInset = true
        sg.DisplayOrder = 200
        sg.Parent = pg

        local frame = Instance.new("Frame")
        frame.Size = UDim2.fromOffset(440, 170)
        frame.Position = UDim2.new(0.5, -220, 0.42, -85)
        frame.BackgroundColor3 = Color3.fromRGB(20, 21, 27)
        frame.BackgroundTransparency = 0.03
        frame.BorderSizePixel = 0
        frame.Active = true
        frame.Parent = sg
        local corner = Instance.new("UICorner")
        corner.CornerRadius = UDim.new(0, 10)
        corner.Parent = frame
        local stroke = Instance.new("UIStroke")
        stroke.Color = Color3.fromRGB(70, 72, 86)
        stroke.Thickness = 1
        stroke.Parent = frame

        local title = Instance.new("TextLabel")
        title.Size = UDim2.new(1, -36, 0, 34)
        title.Position = UDim2.fromOffset(18, 12)
        title.BackgroundTransparency = 1
        title.Font = Enum.Font.GothamBold
        title.TextSize = 18
        title.TextXAlignment = Enum.TextXAlignment.Left
        title.TextColor3 = Color3.fromRGB(245, 245, 250)
        title.Text = "Auto Hop paused"
        title.Parent = frame

        local body = Instance.new("TextLabel")
        body.Size = UDim2.new(1, -36, 0, 54)
        body.Position = UDim2.fromOffset(18, 48)
        body.BackgroundTransparency = 1
        body.Font = Enum.Font.Gotham
        body.TextSize = 14
        body.TextWrapped = true
        body.TextXAlignment = Enum.TextXAlignment.Left
        body.TextYAlignment = Enum.TextYAlignment.Top
        body.TextColor3 = Color3.fromRGB(200, 202, 212)
        body.Text = "Character is busy: " .. reason .. ".\nHop anyway and interrupt it?"
        body.Parent = frame

        local function makeButton(text, x, bg)
            local b = Instance.new("TextButton")
            b.Size = UDim2.fromOffset(190, 40)
            b.Position = UDim2.new(0, x, 1, -54)
            b.BackgroundColor3 = bg
            b.BorderSizePixel = 0
            b.AutoButtonColor = true
            b.Font = Enum.Font.GothamSemibold
            b.TextSize = 15
            b.TextColor3 = Color3.fromRGB(250, 250, 252)
            b.Text = text
            b.Parent = frame
            local c = Instance.new("UICorner")
            c.CornerRadius = UDim.new(0, 8)
            c.Parent = b
            return b
        end

        local confirm = makeButton("Hop now", 18, Color3.fromRGB(180, 56, 56))
        local wait = makeButton("Wait", 232, Color3.fromRGB(58, 62, 78))

        confirm.Activated:Connect(function()
            if hopPromptGui ~= sg then return end
            closeBusyHopPrompt()
            print("[SunlitESP] hop confirmed while busy: " .. reason)
            if onConfirm then onConfirm() end
        end)
        wait.Activated:Connect(function()
            if hopPromptGui ~= sg then return end
            closeBusyHopPrompt()
            nextHopAt = os.clock() + 120
            print("[SunlitESP] hop postponed - character busy: " .. reason)
        end)

        hopPromptGui, hopPromptReason = sg, reason
    end)
    if not ok then
        print("[SunlitESP] hop paused - character busy: " .. reason .. " (prompt failed: " .. tostring(err) .. ")")
        return false
    end
    print("[SunlitESP] hop paused - character busy: " .. reason .. " (confirmation prompt shown)")
    return true
end

-- Teleport, strongest targeting first. TeleportOptions.ServerInstanceId is the
-- only path that names an exact public instance through the modern API;
-- TeleportToPlaceInstance is the legacy equivalent. Plain Teleport() cannot
-- name a job at all, so it is the last resort -- and its result is verified on
-- the far side rather than trusted here.
--
-- hopInFlight: a successful Teleport does not stop the script instantly -- the
-- process keeps ticking for seconds while the handshake runs. Without this
-- flag the AFK loop re-fires hopServer every 250 ms in that gap, which is why
-- the same job id used to print over and over.
local hopInFlight = false

-- Rejoin the saved private server. Verified on this client (2026-12-30):
--   * TeleportAsync / TeleportToPrivateServer are server-only: the client
--     rejects them ("must be called from a Server").
--   * TeleportToPlaceInstance(placeId, <private JobId>, player) is refused by
--     the engine with Unauthorized: "Can't join private instance through
--     specific joins" -- specific joins cannot target a VIP instance at all.
--   * Plain TeleportService:Teleport(game.PlaceId, player) while inside the
--     VIP server keeps the VIP routing and lands back in the SAME private
--     server instance (verified: same JobId after the rejoin). That is the
--     only client-side path that works.
-- So: no TeleportToPlaceInstance attempt (it only produces the Unauthorized
-- toast), no TeleportAsync (server-only), and no random public fallback in
-- private mode -- plain same-place Teleport is the private rejoin.
local function rejoinPrivateServer(reason, confirmed)
    if hopInFlight then return false end
    if afk.catchId or afk.wildHuntCatch then
        print("[SunlitESP] private rejoin blocked: catch in progress")
        return false
    end
    if not confirmed then
        local busy = characterBusyReason()
        if busy then
            promptBusyHop(busy, function() rejoinPrivateServer(reason, true) end)
            return false
        end
    end
    local id = CONFIG.PrivateServerId or currentPrivateServerId()
    if not id then
        print("[SunlitESP] no private server remembered - join your private server once or set the id")
        return false
    end
    local queued = queueRerunOnJoin()
    print(string.format("[SunlitESP] %s -> private server %s via same-place Teleport%s",
        tostring(reason or "rejoin"), id:sub(1, 8),
        queued and " (re-run queued)" or " (autoexec loader resumes on join)"))
    CONFIG.PrivateServerId = id
    CONFIG.PendingHop = false
    CONFIG.LastJobId = nil
    markJobSeen(game.JobId)
    saveEspConfig()

    local TS = game:GetService("TeleportService")
    -- A refused VIP teleport fires TeleportInitFailed instead of throwing;
    -- without this the in-flight guard would stay stuck forever.
    if type(TS.TeleportInitFailed) == "Event" then
        local conn
        conn = TS.TeleportInitFailed:Connect(function(_, result, errMsg)
            hopInFlight = false
            print(string.format("[SunlitESP] private rejoin rejected (%s): %s",
                tostring(result), tostring(errMsg)))
            pcall(function() conn:Disconnect() end)
        end)
        table.insert(Runtime.connections, conn)
    end
    hopInFlight = true
    local ok, err = pcall(function() return TS:Teleport(game.PlaceId, player) end)
    if ok then return true end
    hopInFlight = false
    print("[SunlitESP] private rejoin failed: " .. tostring(err))
    return false
end

local function hopServer(reason, confirmed)
    if hopInFlight then return false end
    if afk.catchId or afk.wildHuntCatch then
        print("[SunlitESP] hop blocked: catch in progress")
        return false
    end
    if not confirmed then
        local busy = characterBusyReason()
        if busy then
            promptBusyHop(busy, function() hopServer(reason, true) end)
            return false
        end
    end
    if privateModeActive() then return rejoinPrivateServer(reason, true) end
    local job, why, candidates = freshServerJobId()
    local queued = queueRerunOnJoin()
    if job then
        print(string.format("[SunlitESP] %s -> job %s (%d fresh candidates, %d in ledger)%s",
            tostring(reason or "hop"), job:sub(1, 8), candidates or 0, #CONFIG.HopSeen,
            queued and " (re-run queued)" or " (autoexec loader resumes on join)"))
    else
        print(string.format("[SunlitESP] %s -> random server (%s)%s",
            tostring(reason or "hop"), tostring(why),
            queued and " (re-run queued)" or " (autoexec loader resumes on join)"))
    end
    -- Recorded before leaving, not after: if the teleport kills the script,
    -- the next load still knows which job it came from and that a hop is owed.
    CONFIG.LastJobId = game.JobId
    CONFIG.PendingHop = true
    markJobSeen(game.JobId)
    saveEspConfig()

    local TS = game:GetService("TeleportService")
    local attempts = {}
    if job then
        if type(TS.TeleportAsync) == "function" then
            attempts[#attempts + 1] = function()
                local opts = Instance.new("TeleportOptions")
                opts.ServerInstanceId = job
                return TS:TeleportAsync(game.PlaceId, {player}, opts)
            end
        end
        attempts[#attempts + 1] = function()
            return TS:TeleportToPlaceInstance(game.PlaceId, job, player)
        end
    end
    attempts[#attempts + 1] = function() return TS:Teleport(game.PlaceId, player) end

    local lastErr = nil
    hopInFlight = true
    for _, attempt in ipairs(attempts) do
        local ok, err = pcall(attempt)
        if ok then return true end
        lastErr = err
    end
    hopInFlight = false
    print("[SunlitESP] hop failed: " .. tostring(lastErr))
    CONFIG.PendingHop = false
    saveEspConfig()
    return false
end

-- Runs once per load. Records where we actually are, and if the last action
-- was a hop that handed back the job we just left (TeleportService is free to
-- do exactly that), hops again immediately -- with that job now in the ledger,
-- so the retry cannot pick it a second time.
local function verifyLanding()
    local here = game.JobId
    if type(here) ~= "string" or #here < 8 then return false end
    local from = CONFIG.LastJobId
    local owed = CONFIG.PendingHop
    CONFIG.PendingHop = false
    CONFIG.LastJobId = nil
    if owed and from and here == from then
        markJobSeen(here)
        saveEspConfig()
        print("[SunlitESP] hop landed back in the same job " .. here:sub(1, 8) .. " - hopping again")
        return hopServer("same job returned")
    end
    local wasNew = markJobSeen(here)
    saveEspConfig()
    print(string.format("[SunlitESP] server %s%s (%d in ledger)",
        here:sub(1, 8), wasNew and " (new)" or " (revisited)", #CONFIG.HopSeen))
    return true
end

local function hopLedgerInfo()
    if privateModeActive() then
        return string.format("%s ledger=%d", privateServerInfo(), #CONFIG.HopSeen)
    end
    local here = game.JobId
    local fresh, why, candidates = freshServerJobId()
    return string.format("here=%s seen=%s ledger=%d fresh=%s candidates=%s%s",
        here:sub(1, 8), tostring(jobIsSeen(here)), #CONFIG.HopSeen,
        fresh and fresh:sub(1, 8) or "none", tostring(candidates),
        fresh and "" or (" (" .. tostring(why) .. ")"))
end

local function resetHopLedger()
    CONFIG.HopSeen = {}
    hopSeenSet = nil
    hopLedger()
    markJobSeen(game.JobId)
    saveEspConfig()
    print("[SunlitESP] hop ledger reset - current server kept as visited")
    return #CONFIG.HopSeen
end

-- The whole Auto Hop decision in one place, read by the loop and by
-- API.hopGate(). Returns ready, reason, target.
local function evalHopGate()
    if not CONFIG.AutoHopEnabled then return false, "hop off" end
    if game.PlaceId ~= 78513108392366 then return false, "wrong place" end
    if hopInFlight then return false, "teleport already in flight" end
    if afk.catchId then return false, "catch in progress" end
    local now = os.clock()
    if hopSessionStart == 0 then hopSessionStart = now end
    if now < nextHopAt then return false, string.format("cooldown %.0fs", nextHopAt - now) end
    local target = CONFIG.SecretOnly and "Secret" or raritySetString()
    if (now - hopSessionStart) < CONFIG.HopMinStay then
        return false, string.format("min stay %.0fs left", CONFIG.HopMinStay - (now - hopSessionStart))
    end
    -- Roam first, hop second: only COMPLETED full-map laps with nothing
    -- qualifying found count, the streak must reach CONFIG.HopSweeps, and the
    -- final lap has to still be fresh evidence.
    if not afk.sweepDoneAt then
        return false, string.format("sweep %d/%d incomplete", afk.routeCursor or 0, #(buildRoute() or {}))
    end
    if afk.sweepHadTarget then
        -- the lap saw a wanted horse (streamed at some stop); this map is not
        -- dry, so run another lap instead of leaving a server that delivered
        afk.sweepDoneAt = nil
        afk.sweepHadTarget = false
        afk.dryLaps = 0
        afk.routeCursor = 0
        return false, "sweep saw a wanted horse, running another lap"
    end
    local needLaps = math.clamp(tonumber(CONFIG.HopSweeps) or 1, 1, 10)
    local haveLaps = afk.dryLaps or 0
    if haveLaps < needLaps then
        -- a clean lap is on the books; the route has already looped to stop 1
        -- for the next pass, so just report progress
        return false, string.format("dry sweeps %d/%d, roaming another lap", haveLaps, needLaps)
    end
    if (now - afk.sweepDoneAt) > CONFIG.HopSweepFresh then
        -- stale evidence: force a fresh pass rather than hopping on old news
        afk.sweepDoneAt = nil
        afk.routeCursor = 0
        afk.dryLaps = 0
        return false, "sweep stale, rerunning"
    end
    local _, _, configured = sweepWantedSet()
    if not configured then return false, "no rarities ticked" end
    if privateModeActive() and not (currentPrivateServerId() or CONFIG.PrivateServerId) then
        return false, "private mode but no server id remembered"
    end
    local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart")
    if not root then return false, "no character" end
    if pickAfkTarget(root) ~= nil then
        -- a wanted horse is standing right here: hunt it, and clear the dry
        -- lap so the next gate needs a fresh sweep
        afk.sweepDoneAt = nil
        afk.routeCursor = 0
        afk.dryLaps = 0
        return false, "wanted target nearby, hunting it"
    end
    if wildHuntIncoming() then return false, "Wild Hunt imminent/active" end
    -- Catch/bond/Wild Hunt already returned above. Roping, a live lasso chase
    -- or riding a mount still leaves the character mid-action: the gate asks
    -- for confirmation instead of firing the hop by itself.
    local busy = characterBusyReason()
    if busy then return false, "character busy: " .. busy, target, busy end
    return true, "ready: full sweep dry for " .. tostring(target), target
end

local function maybeAutoHop()
    local ready, _, target, busy = evalHopGate()
    if not ready then
        if busy then
            promptBusyHop(busy, function()
                hopServer("confirmed hop while busy (" .. tostring(busy) .. ")", true)
            end)
        end
        return
    end
    local now = os.clock()
    -- Private Server Mode rejoins the saved private server (hopServer routes
    -- there); public mode picks a fresh public job from the ledger-filtered list.
    local laps = math.clamp(tonumber(CONFIG.HopSweeps) or 1, 1, 10)
    local ok = hopServer(string.format("%d dry full sweep%s, no %s here",
        laps, laps == 1 and "" or "s", tostring(target)))
    if ok then
        nextHopAt = now + 30 -- safety net if the teleport never takes
        return
    end
    -- Nothing fresh in the public list (or no private id remembered). Waiting
    -- is correct: re-teleporting into a ledger job is the outcome this path avoids.
    nextHopAt = now + 120
end

-- ============ WILD HUNT AUTO ============ --
-- The hourly co-op event: ReplicatedStorage.WildHunt carries Phase
-- (idle/soon/active/tamed/escaped), NextAt/EndsAt on the server clock,
-- Pos/Zone once published, and live Roped/Progress. The target is the
-- WildMounts model tagged with the WildHunt attribute; catching uses the
-- game's own LassoPrompt + chase + pat flow (the AFK path already drives it),
-- so this block only travels to the event and feeds that horse into afkStep.
local wildHunt = {
    lastPhase = nil,
    lastTravelAt = 0,
}

local function wildHuntFolder()
    return ReplicatedStorage:FindFirstChild("WildHunt")
end

local function wildHuntHorse()
    local world = workspace:FindFirstChild("World")
    local mounts = world and world:FindFirstChild("WildMounts")
    if not mounts then return nil end
    for _, m in ipairs(mounts:GetChildren()) do
        if m:IsA("Model") and m:GetAttribute("WildHunt") and m.PrimaryPart then
            return m
        end
    end
    return nil
end

local function wildHuntEntry(model)
    if not model or not model.Parent then return nil end
    local info, height = infoForWild(model, model:GetAttributes())
    local mid = model:GetAttribute("MountId")
    return {
        model = model, key = model, kind = "wild", info = info, height = height,
        mountId = mid and tostring(mid) or ("wh:" .. model.Name), wildHunt = true,
    }
end

local function fmtHuntClock(sec)
    sec = math.max(0, math.floor(tonumber(sec) or 0))
    if sec >= 3600 then
        return string.format("%d:%02d:%02d", math.floor(sec / 3600),
            math.floor((sec % 3600) / 60), sec % 60)
    end
    return string.format("%d:%02d", math.floor(sec / 60), sec % 60)
end

local function wildHuntStatusText()
    local wh = wildHuntFolder()
    if not wh then return "Wild Hunt data not found in ReplicatedStorage" end
    local phase = wh:GetAttribute("Phase") or "idle"
    local now = workspace:GetServerTimeNow()
    local nextAt = tonumber(wh:GetAttribute("NextAt")) or 0
    local endsAt = tonumber(wh:GetAttribute("EndsAt")) or 0
    local pos = wh:GetAttribute("Pos")
    local zone = wh:GetAttribute("Zone")
    local roped = tonumber(wh:GetAttribute("Roped")) or 0
    local progress = tonumber(wh:GetAttribute("Progress")) or 0
    local auto = CONFIG.WildHuntAuto and "ON" or "OFF"
    local where = type(zone) == "string" and zone ~= "" and zone or ""
    if typeof(pos) == "Vector3" then
        local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart")
        if root then
            local d = math.floor((pos - root.Position).Magnitude + 0.5)
            where = (where ~= "" and (where .. " - ") or "") .. d .. " studs"
        end
    end
    local suffix = where ~= "" and ("  |  " .. where) or ""
    if phase == "off" then
        return string.format("Auto %s  |  Hunt off on this server", auto)
    end
    if phase == "soon" then
        return string.format("Auto %s  |  INCOMING, appears in %s%s", auto, fmtHuntClock(nextAt - now), suffix)
    elseif phase == "active" then
        return string.format("Auto %s  |  ACTIVE, %s left  |  tamed %.0f%% - %d roped%s",
            auto, fmtHuntClock(endsAt - now), math.clamp(progress, 0, 100), roped, suffix)
    elseif phase == "tamed" then
        return string.format("Auto %s  |  Tamed!  |  next in %s", auto, fmtHuntClock(nextAt - now))
    elseif phase == "escaped" then
        return string.format("Auto %s  |  It got away  |  next in %s", auto, fmtHuntClock(nextAt - now))
    end
    return string.format("Auto %s  |  Idle, next in %s", auto, fmtHuntClock(nextAt - now))
end

-- Fly to the event with the same stepped movement the ESP teleport uses.
-- Stops 12 studs short and looks at Pos so the spawn never lands inside us.
local function wildHuntTravelTo(pos, root, hum)
    local char = player.Character
    if not char or not root or not hum or hum.Health <= 0 then return false end
    local away = root.Position - pos
    away = Vector3.new(away.X, 0, away.Z)
    local dir = away.Magnitude > 0.1 and away.Unit or Vector3.new(0, 0, -1)
    local dest = Vector3.new(pos.X, pos.Y, pos.Z) + dir * 12 + Vector3.new(0, 3.5, 0)
    if (dest - root.Position).Magnitude <= 8 then return false end
    return steppedMoveTo(char, root, hum, dest, Vector3.new(pos.X, pos.Y + 2, pos.Z))
end

local function releaseWildHuntTarget()
    if afk.targetEntry and afk.targetEntry.wildHunt and not afk.catchId then
        afk.targetEntry = nil
    end
    if not afk.catchId then afk.wildHuntCatch = false end
end

local function afkStep()
    tryAutoClaim()
    local char = player.Character
    local root = char and char:FindFirstChild("HumanoidRootPart")
    local hum = char and char:FindFirstChildOfClass("Humanoid")
    local now = os.clock()

    -- Wild Hunt runs even with the AFK farm switched off. It rides the same
    -- target/lasso/pat/bond state machine below rather than a second copy.
    local wildHuntLive = false
    if CONFIG.WildHuntAuto then
        local wh = wildHuntFolder()
        local phase = wh and (wh:GetAttribute("Phase") or "idle") or "off"
        if phase ~= wildHunt.lastPhase then
            wildHunt.lastPhase = phase
            if phase == "soon" then
                local nextAt = tonumber(wh and wh:GetAttribute("NextAt")) or 0
                print(string.format("[SunlitESP] Wild Hunt warning: appears in %s",
                    fmtHuntClock(nextAt - workspace:GetServerTimeNow())))
            elseif phase == "active" then
                print("[SunlitESP] Wild Hunt ACTIVE - moving in to work the rope")
            elseif phase == "tamed" then
                print("[SunlitESP] Wild Hunt tamed")
            elseif phase == "escaped" then
                print("[SunlitESP] Wild Hunt escaped")
            end
        end
        if wh and (phase == "active" or phase == "soon") and root and hum and hum.Health > 0 and not hum.Sit then
            if phase == "active" and not afk.catchId then
                local horse = wildHuntHorse()
                if horse then
                    local mid = tostring(horse:GetAttribute("MountId") or horse.Name)
                    if (afkBlacklist[mid] or 0) <= now then
                        local entry = wildHuntEntry(horse)
                        if entry then
                            if not afk.targetEntry or afk.targetEntry.model ~= horse then
                                afk.targetEntry = entry
                                afk.targetSince = now
                                afk.lassoEquipped = false
                                afk.lassoAttempts = 0
                                afk.wildHuntCatch = true
                                print(string.format("[SunlitESP] Wild Hunt target: %s (%s %s)",
                                    horse.Name, tostring(entry.info.tag or entry.info.id), tostring(entry.info.breed)))
                            end
                            wildHuntLive = true
                        end
                    end
                else
                    -- horse not streamed in yet: wait at the published spot
                    local pos = wh:GetAttribute("Pos")
                    if typeof(pos) == "Vector3" and (now - wildHunt.lastTravelAt) >= 6 then
                        wildHunt.lastTravelAt = now
                        if (pos - root.Position).Magnitude > 30 then
                            wildHuntTravelTo(pos, root, hum)
                        end
                    end
                end
            elseif phase == "soon" then
                local pos = wh:GetAttribute("Pos")
                if typeof(pos) == "Vector3" and (now - wildHunt.lastTravelAt) >= 6 then
                    wildHunt.lastTravelAt = now
                    if (pos - root.Position).Magnitude > 30 then
                        wildHuntTravelTo(pos, root, hum)
                    end
                end
            end
        end
        if phase ~= "active" and not afk.catchId then
            if afk.targetEntry and afk.targetEntry.wildHunt then
                afk.targetEntry = nil
                afk.wildHuntCatch = false
            end
        end
        if afk.wildHuntCatch and afk.catchId then wildHuntLive = true end
    end

    if not CONFIG.AfkEnabled and not wildHuntLive then
        -- Auto Hop alone still needs the route sweep to complete so its gate
        -- has a full-lap result to read; it never starts a catch on its own.
        if CONFIG.AutoHopEnabled and root and hum and hum.Health > 0 and not hum.Sit
            and not afk.targetEntry and not afk.catchId then
            exploreStep(char, root, hum, now)
        end
        return
    end
    if not root or not hum or hum.Health <= 0 or hum.Sit then return end

    if afk.catchId then
        if (now - afk.catchStartedAt) > 180 then
            print("[SunlitESP] AFK catch timed out, resetting")
            afk.catchId = nil; afk.info = nil; afk.targetModel = nil
            afk.bondRound = nil; afk.chasePhase = nil; afk.targetEntry = nil
            return
        end
        if CONFIG.AfkAutoPat and (afk.chasePhase == "winded" or afk.chasePhase == "patting") then
            if (now - afk.lastPatAt) >= 2 then
                local prompt = findPrompt(afk.targetModel, "pat")
                if not (prompt and prompt.Enabled) then
                    -- the InfoPrompt is always enabled on a wild and must never be
                    -- mistaken for the pat prompt; only accept pat/pet wording
                    for _, d in ipairs(afk.targetModel:GetDescendants()) do
                        if d:IsA("ProximityPrompt") and d.Enabled then
                            local hay = ((d.Name or "") .. " " .. (d.ActionText or "") .. " " .. (d.ObjectText or "")):lower()
                            if hay:find("pat", 1, true) or hay:find("pet", 1, true)
                                or hay:find("calm", 1, true) or hay:find("soothe", 1, true) then
                                prompt = d
                                break
                            end
                        end
                    end
                end
                -- Fire only when the game itself considers us in range
                -- (prompt.Enabled) and measure to the prompt's own pivot,
                -- not the horse root part: measured to root, the follow
                -- hold can pass while the server-side prompt check (to the
                -- attachment point) still fails and silently eats the pat.
                local pPos = nil
                if prompt then
                    local okP, pv = pcall(function() return prompt:GetPivot() end)
                    if okP and pv then pPos = pv.Position end
                    if not pPos then pPos = promptWorldPos(prompt) end
                end
                local maxAct = prompt and (tonumber(prompt.MaxActivationDistance) or 10) or 10
                if prompt and prompt.Enabled and pPos
                    and (pPos - root.Position).Magnitude <= maxAct then
                    afk.patAttempts = (afk.patAttempts or 0) + 1
                    if afk.patAttempts >= 3 then
                        -- repeated instant-fires were not accepted: proper
                        -- press-and-hold for the prompt's full hold duration
                        local promptRef, holdDur = prompt, tonumber(prompt.HoldDuration) or 0
                        task.spawn(function()
                            pcall(function() promptRef:InputHoldBegin() end)
                            task.wait(holdDur + 0.25)
                            pcall(function() promptRef:InputHoldEnd() end)
                        end)
                        afk.lastPatAt = now
                        print("[SunlitESP] AFK pat (hold)")
                    elseif firePrompt(prompt) then
                        afk.lastPatAt = now
                        print("[SunlitESP] AFK pat")
                    end
                end
            end
        end
        if CONFIG.AfkAutoBond and afk.bondRound and (now - afk.bondAt) >= 0.7 then
            local choice = solveBond(afk.bondRound)
            if choice then sendBondChoice(choice) end
        end
        return
    end

    if not afk.targetEntry or not afk.targetEntry.model or not afk.targetEntry.model.Parent then
        afk.targetEntry = pickAfkTarget(root)
        if not afk.targetEntry then
            exploreStep(char, root, hum, now)
            return
        end
        afk.targetSince = now
        afk.lassoEquipped = false
        afk.lassoAttempts = 0
        afk.exploreIdx = 0
        print(string.format("[SunlitESP] AFK target: %s %s/%s dist=%.0f",
            tostring(afk.targetEntry.info.tag or afk.targetEntry.info.id), tostring(afk.targetEntry.info.breed),
            tostring(afk.targetEntry.info.coat), afk.targetEntry._dist or -1))
    end
    local entry = afk.targetEntry
    if (now - afk.targetSince) > 150 then
        if entry.mountId then afkBlacklist[entry.mountId] = now + 60 end
        print("[SunlitESP] AFK target timed out, skipping")
        afk.targetEntry = nil
        return
    end
    local pos = entryPosition(entry)
    if not pos then
        afk.targetEntry = nil
        return
    end
    local dist = (pos - root.Position).Magnitude
    if dist > CONFIG.AutoTpArrivalDist + 2 then
        if (now - afk.lastTpAt) >= CONFIG.AutoTpCooldown then
            afk.lastTpAt = now
            tpToEntry(entry)
        end
        return
    end
    if not afk.lassoEquipped then
        local equip = afkRemote("LassoEquip")
        if equip then pcall(function() equip:FireServer(true) end) end
        afk.lassoEquipped = true
        task.wait(0.4)
    end
    local prompt = findPrompt(entry.model, "lasso")
    if prompt then
        local pPos = promptWorldPos(prompt)
        local pDist = pPos and (pPos - root.Position).Magnitude or dist
        local maxAct = tonumber(prompt.MaxActivationDistance) or 12
        if pDist <= math.max(8, maxAct - 1) then
            if (now - afk.lastLassoAt) >= 3 then
                afk.lastLassoAt = now
                afk.lassoAttempts = afk.lassoAttempts + 1
                if firePrompt(prompt) then
                    print("[SunlitESP] AFK lasso thrown")
                end
            end
            if afk.lassoAttempts >= 3 and (now - afk.lastLassoAt) > 6 and not afk.catchId then
                if entry.mountId then afkBlacklist[entry.mountId] = now + 60 end
                print("[SunlitESP] AFK lasso failed on this horse, skipping")
                afk.targetEntry = nil
            end
        elseif (now - afk.lastTpAt) >= CONFIG.AutoTpCooldown then
            afk.lastTpAt = now
            tpToEntry(entry)
        end
    end
end

local function afkStatus()
    local sweep = "incomplete"
    if afk.sweepDoneAt then
        sweep = afk.sweepHadTarget and "seen-wanted" or "dry"
    end
    local needLaps = math.clamp(tonumber(CONFIG.HopSweeps) or 1, 1, 10)
    return string.format("afk=%s mode=%s catchId=%s phase=%s target=%s lastResult=%s sweep=%s dryLaps=%d/%d cursor=%d/%d hop=%s private=%s",
        tostring(CONFIG.AfkEnabled), CONFIG.AfkTargetMode, tostring(afk.catchId),
        tostring(afk.chasePhase),
        afk.targetEntry and tostring(afk.targetEntry.info.tag or afk.targetEntry.info.id) or "none",
        tostring(afk.lastResult), sweep, afk.dryLaps or 0, needLaps,
        afk.routeCursor or 0, #(buildRoute() or {}),
        CONFIG.AutoHopEnabled and "armed" or "off", tostring(privateModeActive()))
end

-- New evidence invalidates any completed sweep: the hop gate must not read a
-- dry lap recorded under an older selection / route / setting.
local function invalidateSweep()
    afk.sweepDoneAt = nil
    afk.sweepHadTarget = false
    afk.dryLaps = 0
    afk.routeCursor = 0
    sweepFound = false
    sweepFoundAt = 0
end

local function toggleGuiWindow()
    if not guiWindow then return guiVisible end
    local now = os.clock()
    if (now - lastGuiToggleAt) < 0.25 then return guiVisible end
    lastGuiToggleAt = now
    -- Ask the window which state it is in instead of flipping our own flag.
    -- WindUI keeps its own `Closed` (its X button sets it without telling us),
    -- so a local flip desyncs and then the tab-pane watchdog re-shows a window
    -- that was closed: the titlebar and one row stay ghosted on screen with
    -- the rest collapsed to zero height.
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

-- ============ SECRET PROFILE ============ --
-- One switch for the only thing that matters here: Secret horses, a lot of
-- them. Ticks Secret everywhere (ESP, hunt, explore floor), forces roaming on
-- so the map actually gets walked, and forces hopping on so a dry server is
-- left instead of farmed. The previous selection is kept so it can be undone.
local function applySecretProfile(on)
    if on then
        if not savedProfile then
            savedProfile = {
                Rarities = CONFIG.Rarities,
                AfkHuntRarities = CONFIG.AfkHuntRarities,
                AfkExploreMinRarities = CONFIG.AfkExploreMinRarities,
                AfkExplore = CONFIG.AfkExplore,
                AutoHopEnabled = CONFIG.AutoHopEnabled,
            }
        end
        CONFIG.Rarities = {Secret = true}
        CONFIG.AfkHuntRarities = {Secret = true}
        CONFIG.AfkExploreMinRarities = {Secret = true}
        CONFIG.AfkTargetMode = "highest"
        CONFIG.AfkExplore = true
        CONFIG.AutoHopEnabled = true
        CONFIG.SecretOnly = true
    else
        CONFIG.SecretOnly = false
        if savedProfile then
            CONFIG.Rarities = savedProfile.Rarities or CONFIG.Rarities
            CONFIG.AfkHuntRarities = savedProfile.AfkHuntRarities or {}
            CONFIG.AfkExploreMinRarities = savedProfile.AfkExploreMinRarities or {}
            CONFIG.AfkExplore = savedProfile.AfkExplore
            CONFIG.AutoHopEnabled = savedProfile.AutoHopEnabled
            savedProfile = nil
        end
    end
    route = nil
    afk.targetEntry = nil
    invalidateSweep()
    saveEspConfig()
    rescan(false)
    -- the dropdowns are only pointers at CONFIG; re-point them at what changed
    local function reSelect(dropdown, set)
        if not dropdown then return end
        local list = {}
        for _, id in ipairs(RARITY_ORDER) do
            if set and set[id] then list[#list + 1] = id end
        end
        pcall(function() dropdown:Select(list) end)
    end
    reSelect(rarityDropdown, CONFIG.Rarities)
    reSelect(huntDropdown, CONFIG.AfkHuntRarities)
    reSelect(exploreDropdown, CONFIG.AfkExploreMinRarities)
    print(string.format("[SunlitESP] secret profile %s - hunt=%s roam=%s hop=%s",
        on and "ON" or "OFF", huntSetString(),
        tostring(CONFIG.AfkExplore), tostring(CONFIG.AutoHopEnabled)))
    return true
end

local function setRouteMode(mode)
    if mode ~= "x" and mode ~= "sweep" then return false end
    CONFIG.RouteMode = mode
    route = nil
    afkZones = nil
    invalidateSweep()
    saveEspConfig()
    print("[SunlitESP] route mode " .. mode .. " (next stop rebuilds the path)")
    return true
end

-- ============ STEP DIAGNOSTICS ============ --
-- A pcall'd loop step that throws every tick used to look exactly like a
-- working loop: silent, no movement, no error. These collapse a repeat burst
-- to one line per 10 s per source and keep a tick counter for the API.
local stepErrAt = {}
local afkTickCount = 0
local scanTickCount = 0

local function noteStepError(source, err)
    local now = os.clock()
    local last = stepErrAt[source]
    if last and (now - last) < 10 then return end
    stepErrAt[source] = now
    warn(string.format("[SunlitESP] %s step error: %s", source, tostring(err)))
end

-- ============ SHUTDOWN / API ============ ---- Forward declaration: the booster lives further down (it has to, it is
-- defined next to its apply path), but shutdown needs to call it. Without
-- this the name resolved to a nil global and shutdown died halfway through
-- teardown -- Drawings and connections survived every re-execute.
local restoreFpsBooster
local function shutdown()
    if not Runtime.alive then return end
    Runtime.alive = false
    if Runtime.scanThread then pcall(function() task.cancel(Runtime.scanThread) end) end
    if Runtime.streamThread then pcall(function() task.cancel(Runtime.streamThread) end) end
    if Runtime.afkThread then pcall(function() task.cancel(Runtime.afkThread) end) end
    if Runtime.guiThread then pcall(function() task.cancel(Runtime.guiThread) end) end
    if Runtime.hudThread then pcall(function() task.cancel(Runtime.hudThread) end) end
    if hudGui then pcall(function() hudGui:Destroy() end); hudGui, hudLabel = nil, nil end
    if guiWindow then pcall(function() guiWindow:Destroy() end); guiWindow = nil end
    closeBusyHopPrompt()
    if followState.savedWalkSpeed then
        local c = player.Character
        local h = c and c:FindFirstChildOfClass("Humanoid")
        if h then pcall(function() h.WalkSpeed = followState.savedWalkSpeed end) end
        followState.savedWalkSpeed = nil
    end
    if originalStreamRadius then
        pcall(function() workspace.StreamingTargetRadius = originalStreamRadius end)
        originalStreamRadius = nil
    end
    restoreFpsBooster()
    for _, conn in ipairs(Runtime.connections) do pcall(function() conn:Disconnect() end) end
    Runtime.connections = {}
    local models = {}
    for model in pairs(setsByModel) do table.insert(models, model) end
    for _, model in ipairs(models) do removeSet(model) end
    if G.SunlitESP and G.SunlitESP.shutdown == shutdown then G.SunlitESP = nil end
    if G.__SunlitESPShutdown == shutdown then G.__SunlitESPShutdown = nil end
end

-- Daily login reward (Dec 28 update): Remotes.ClaimDaily is a RemoteFunction;
-- the server answers {ok=true, day=N, coins, tokens, items} when a reward is
-- still claimable and ok=false/error when today's already collected.
local function claimDaily(verbose)
    local remotes = ReplicatedStorage:FindFirstChild("Remotes")
    local remote = remotes and remotes:FindFirstChild("ClaimDaily")
    if not remote or not remote:IsA("RemoteFunction") then
        if verbose then print("[SunlitESP] ClaimDaily remote not found") end
        return false, "no remote"
    end
    local ok, res = pcall(function() return remote:InvokeServer() end)
    if not ok then
        if verbose then print("[SunlitESP] ClaimDaily failed: " .. tostring(res)) end
        return false, res
    end
    local claimed = type(res) == "table" and res.ok == true
    if verbose or claimed then
        if claimed then
            local parts = {}
            if res.day then parts[#parts + 1] = "day " .. tostring(res.day) end
            if res.coins then parts[#parts + 1] = tostring(res.coins) .. " coins" end
            if res.tokens then parts[#parts + 1] = tostring(res.tokens) .. " token(s)" end
            print("[SunlitESP] daily reward claimed (" .. table.concat(parts, ", ") .. ")")
        else
            print("[SunlitESP] daily reward not available right now")
        end
    end
    return claimed, res
end

local API = {
    config = CONFIG,
    shutdown = shutdown,
    toggle = function()
        CONFIG.Enabled = not CONFIG.Enabled
        if not CONFIG.Enabled then hideAll() end
        saveEspConfig()
        return CONFIG.Enabled
    end,
    list = function()
        rescan(true)
        local rows = {}
        for _, e in ipairs(entries) do
            local pos = entryPosition(e)
            local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart")
            local dist = (pos and root) and math.floor((pos - root.Position).Magnitude) or -1
            rows[#rows + 1] = {
                index = e.info.index,
                text = string.format("%s %-18s %-16s %-12s dist=%d", e.kind,
                    tostring(e.info.tag or e.info.id),
                    tostring(e.info.name or (tostring(e.info.breed) .. "/" .. tostring(e.info.coat))),
                    tostring(e.info.breed), dist),
            }
        end
        table.sort(rows, function(a, b) return a.index > b.index end)
        for _, r in ipairs(rows) do print("[SunlitESP] " .. r.text) end
        print(string.format("[SunlitESP] %d horses tracked (all stars)", #rows))
        return #rows
    end,
    listOwned = function()
        refreshOwned()
        local rows = {}
        for id, data in pairs(ownedByMountId) do
            local info = classifyOwnedData(data)
            rows[#rows + 1] = {
                index = info.index,
                text = string.format("%-20s %-14s %-16s %s", info.tag or info.id,
                    tostring(info.breed), tostring(info.name or "?"), tostring(id):sub(1, 8)),
            }
        end
        table.sort(rows, function(a, b) return a.index > b.index end)
        for _, r in ipairs(rows) do print("[SunlitESP] owned " .. r.text) end
        print(string.format("[SunlitESP] %d owned mounts", #rows))
        return #rows
    end,
    claimDaily = function() return claimDaily(true) end,
    tpNearest = function()
        local best = pickEntry("nearest")
        return best and tpToEntry(best) or false
    end,
    tpBest = function()
        local best = pickEntry("best")
        return best and tpToEntry(best) or false
    end,
    setAutoTp = function(mode)
        if mode ~= "off" and mode ~= "nearest" and mode ~= "best" then return false end
        CONFIG.AutoTpMode = mode
        autoTpTargetId = nil
        saveEspConfig()
        print("[SunlitESP] AutoTP: " .. mode)
        return true
    end,
    toggleGui = function() return toggleGuiWindow() end,
    selectTab = function(i)
        local t = guiTabs[tonumber(i) or 0]
        if not t or not t.Select then return false end
        local ok = pcall(function() t:Select() end)
        -- the library flips Selected inside its own thread; the pane walk runs
        -- on the GUI thread, so give it a frame before reporting
        task.delay(0.2, function() pcall(ensureTabPane) end)
        return ok
    end,
    setRarities = function(list)
        if type(list) ~= "table" then return false end
        local set = {}
        for _, raw in ipairs(list) do
            local id = normalizeRarityKey(raw)
            if id then set[id] = true end
        end
        -- setting rarities by hand leaves the Secret profile
        local n, only = 0, true
        for k in pairs(set) do
            n = n + 1
            if k ~= "Secret" then only = false end
        end
        if not (only and n == 1) then CONFIG.SecretOnly = false end
        CONFIG.Rarities = set
        invalidateSweep()
        saveEspConfig()
        rescan(false)
        print("[SunlitESP] Rarities: " .. raritySetString())
        return true
    end,
    setAfk = function(on)
        CONFIG.AfkEnabled = on and true or false
        if CONFIG.AfkEnabled then CONFIG.AutoLassoFollow = true end
        saveEspConfig()
        print("[SunlitESP] AFK loop " .. (CONFIG.AfkEnabled and "ON" or "OFF"))
        return CONFIG.AfkEnabled
    end,
    afkStatus = function() return afkStatus() end,
    setAutoHop = function(on)
        CONFIG.AutoHopEnabled = on and true or false
        nextHopAt = 0
        hopSessionStart = 0
        saveEspConfig()
        print("[SunlitESP] Auto-hop " .. (CONFIG.AutoHopEnabled and "ON" or "OFF") .. " | gate: " .. tostring(select(2, evalHopGate())))
        return CONFIG.AutoHopEnabled
    end,
    setHopSweeps = function(n)
        n = tonumber(n)
        if not n then return false end
        CONFIG.HopSweeps = math.clamp(math.floor(n + 0.5), 1, 10)
        invalidateSweep()
        saveEspConfig()
        print(string.format("[SunlitESP] hop after %d dry full sweep%s", CONFIG.HopSweeps, CONFIG.HopSweeps == 1 and "" or "s"))
        return CONFIG.HopSweeps
    end,
    hopSweeps = function() return CONFIG.HopSweeps end,
    setHuntRarities = function(list)
        if type(list) ~= "table" then return false end
        local set = {}
        for _, raw in ipairs(list) do
            local id = normalizeRarityKey(raw)
            if id then set[id] = true end
        end
        CONFIG.AfkHuntRarities = set
        if afk.targetEntry and not matchesRarity(set, afk.targetEntry.info) then
            afk.targetEntry = nil
        end
        invalidateSweep()
        saveEspConfig()
        print("[SunlitESP] AFK hunt rarities: " .. huntSetString())
        return true
    end,
    setExploreMinRarities = function(list)
        if type(list) ~= "table" then return false end
        local set = {}
        for _, raw in ipairs(list) do
            local id = normalizeRarityKey(raw)
            if id then set[id] = true end
        end
        CONFIG.AfkExploreMinRarities = set
        invalidateSweep()
        saveEspConfig()
        print("[SunlitESP] AFK explore min rarities: " .. exploreMinString())
        return true
    end,
    secretFarm = function(on) return applySecretProfile(on ~= false) end,
    setRouteMode = function(mode) return setRouteMode(mode) end,
    hopNow = function() return hopServer("manual hop") end,
    confirmHop = function()
        closeBusyHopPrompt()
        return hopServer("api confirmed hop", true)
    end,
    busyState = function() return characterBusyReason() or "idle" end,
    hopGate = function()
        local ready, why, _, busy = evalHopGate()
        local status = ready and "READY" or (busy and "CONFIRM" or "WAIT")
        return status .. " - " .. tostring(why)
    end,
    hopLedgerInfo = function() return hopLedgerInfo() end,
    resetHopLedger = function() return resetHopLedger() end,
    rejoinPrivate = function() return rejoinPrivateServer("api rejoin") end,
    privateServerInfo = function() return privateServerInfo() end,
    setPrivateServerMode = function(on)
        CONFIG.PrivateServerMode = on and true or false
        if CONFIG.PrivateServerMode then rememberPrivateServer() end
        saveEspConfig()
        print("[SunlitESP] Private Server Mode " .. (CONFIG.PrivateServerMode and "ON" or "OFF") .. " - " .. privateServerInfo())
        return CONFIG.PrivateServerMode
    end,
    setPrivateServerId = function(id)
        local ok, err = setPrivateServerId(id)
        if ok then
            print("[SunlitESP] private server id stored (" .. CONFIG.PrivateServerId:sub(1, 8) .. ") - " .. privateServerInfo())
        else
            print("[SunlitESP] setPrivateServerId rejected: " .. tostring(err))
        end
        return ok
    end,
    diag = function()
        local now = os.clock()
        local errs = {}
        for src, at in pairs(stepErrAt) do
            errs[#errs + 1] = string.format("%s@%.1fs", src, now - at)
        end
        table.sort(errs)
        return string.format("afkTicks=%d scanTicks=%d explored=%d cursor=%d errors=%s",
            afkTickCount, scanTickCount, afk.exploreIdx, afk.routeCursor or 0,
            #errs > 0 and table.concat(errs, ",") or "none")
    end,
    routeInfo = function()
        local idxs = buildRoute()
        local need = math.clamp(tonumber(CONFIG.HopSweeps) or 1, 1, 10)
        local sweep = "incomplete"
        if afk.sweepDoneAt then sweep = afk.sweepHadTarget and "seen-wanted" or "dry" end
        return string.format("mode=%s fill=%s stops=%d cursor=%d swept=%s sweep=%s dryLaps=%d/%d",
            tostring(CONFIG.RouteMode), tostring(CONFIG.RouteFill),
            idxs and #idxs or 0, afk.routeCursor or 0,
            tostring(afk.sweepDoneAt ~= nil), sweep,
            afk.dryLaps or 0, need)
    end,
    setHuntRarity = function(id)
        if id == "Any" then return getgenv().SunlitESP.setHuntRarities({}) end
        local key = normalizeRarityKey(id)
        if not key then return false end
        return getgenv().SunlitESP.setHuntRarities({key})
    end,
    stats = function()
        local wild, owned, other = 0, 0, 0
        for _, e in ipairs(entries) do
            if e.kind == "wild" then wild = wild + 1
            elseif e.kind == "owned" then owned = owned + 1
            else other = other + 1 end
        end
        return string.format("enabled=%s tracked wild=%d owned=%d other=%d rarities=%s hunt=%s exploreMin=%s autoTp=%s",
            tostring(CONFIG.Enabled), wild, owned, other, raritySetString(), huntSetString(), exploreMinString(), tostring(CONFIG.AutoTpMode))
    end,
}

G.__SunlitESPShutdown = shutdown
G.SunlitESP = API

if CONFIG.AutoDailyClaim then
    task.spawn(function()
        task.wait(4)
        if Runtime.alive then claimDaily(false) end
    end)
end

-- ============ MINI GUI (WindUI) ============ --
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
    local pg = player:FindFirstChild("PlayerGui")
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

local function buildGui()
    -- latest release first, raw dist fallback; HttpGet to github.com is
    -- intermittently unreachable, so retry across both hosts before giving up
    local urls = {
        "https://github.com/Footagesus/WindUI/releases/latest/download/main.lua",
        "https://raw.githubusercontent.com/Footagesus/WindUI/main/dist/main.lua",
        "https://github.com/Footagesus/WindUI/releases/latest/download/main.lua",
    }
    local WindUI, lastErr = nil, nil
    -- WindUI resolves gethui() once, while its chunk runs, and parents its
    -- ScreenGui there. On this executor gethui() is a ScreenGui inside CoreGui,
    -- and a ScreenGui nested in a ScreenGui is never drawn -- the window
    -- existed, reported every child, and painted nothing. Swapping the global
    -- for the duration of the load makes the library build into PlayerGui from
    -- the first instruction, so its layout is computed against a real surface.
    -- Reparenting afterwards instead leaves an empty content pane: the scroll
    -- frames measured themselves at zero inside the dead container.
    local pg = player:FindFirstChild("PlayerGui")
    -- A previous run leaves its ScreenGui behind when the window object is
    -- destroyed but the container is not; two copies stack and the dead one
    -- still answers FindFirstChild, which made every probe read the old build.
    if pg then
        for _, old in ipairs(pg:GetChildren()) do
            if old:IsA("ScreenGui") and (old.Name == "WindUI" or old.Name:sub(1, 7) == "WindUI/") then
                pcall(function() old:Destroy() end)
            end
        end
    end
    local realGethui = G.gethui
    local swapped = false
    if pg and type(realGethui) == "function" then
        pcall(function() G.gethui = function() return pg end end)
        swapped = G.gethui ~= realGethui
    end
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
        warn("[SunlitESP] WindUI failed to load (" .. tostring(lastErr) .. ") - ESP continues without GUI; use getgenv().SunlitESP API")
        return
    end
    local window = WindUI:CreateWindow({
        Title = "Sunlit ESP",
        Icon = "sparkles",
        Folder = "SunlitMeadowESP",
        Size = UDim2.fromOffset(620, 440),
        MinSize = Vector2.new(460, 340),
        Theme = "Dark",
        -- no ToggleKey here: RightShift show/hide is handled by our own
        -- InputBegan handler below (WindUI's built-in toggle proved unreliable)
    })
    -- The library's four ScreenGuis all ship DisplayOrder = -99999 (window) and
    -- 0 (dropdown/notif/tooltip). Lifting only the window to 100 drew the panel
    -- OVER its own dropdown list: selecting a rarity showed the options behind
    -- the window. Every container is lifted here so the dropdown (110) sits
    -- above the window and tooltips above the dropdown.
    -- The root window Frame ships Active=true. Over its 620x440 rect that
    -- swallows right-mouse input, so holding right-click to orbit/roam in
    -- third person does nothing while the panel covers the cursor. Release
    -- only the root: buttons, scroll frames and drag handles keep their own
    -- Active flags and still take clicks.
    pcall(function() window.UIElements.Main.Active = false end)
    styleGuiContainers()
    guiWindow = window
    guiVisible = true
    -- WindUI's own minimize button closes the window without passing through
    -- toggleGuiWindow(); mirror its state so the tab-pane watchdog stays off
    -- while the window is hidden from either path.
    pcall(function()
        window:OnOpen(function() guiVisible = true end)
        window:OnClose(function() guiVisible = false end)
    end)
    local tab = window:Tab({Title = "Horse ESP", Icon = "eye"})
    -- Kept because the library's tab objects are the only handle that knows
    -- which pane is selected; the window object does not expose Tabs reliably.
    guiTabs = {tab}

    tab:Toggle({
        Title = "ESP Enabled",
        Desc = "Distance and direction labels stay on screen wherever you are",
        Value = CONFIG.Enabled,
        Callback = function(state)
            CONFIG.Enabled = state
            if not state then hideAll() end
            saveEspConfig()
        end,
    })

    tab:Toggle({
        Title = "FPS Booster",
        Desc = "30fps cap, shadows/effects off, lighter streaming, distant horses de-animated (AFK roaming)",
        Value = CONFIG.FpsBooster,
        Callback = function(state)
            CONFIG.FpsBooster = state
            saveEspConfig()
            print("[SunlitESP] FPS booster " .. (state and "ON" or "OFF"))
        end,
    })

    tab:Toggle({
        Title = "Show Details Line",
        Desc = "Second line shows the wild's full tag detail (coat | pattern | marking | eyes | traits | size)",
        Value = CONFIG.ShowDetails,
        Callback = function(state)
            CONFIG.ShowDetails = state
            saveEspConfig()
        end,
    })

    tab:Toggle({
        Title = "Show Owned Horses",
        Desc = "Also label your own equipped mount (star rank from your saved mount data)",
        Value = CONFIG.ShowOwned,
        Callback = function(state)
            CONFIG.ShowOwned = state
            saveEspConfig()
            rescan(false)
        end,
    })

    tab:Toggle({
        Title = "Show Other Players' Mounts",
        Desc = "Also label mounts other players are riding (adds a second wildside scan entry)",
        Value = CONFIG.ShowOtherMounts,
        Callback = function(state)
            CONFIG.ShowOtherMounts = state
            saveEspConfig()
            rescan(false)
        end,
    })

    -- WindUI fires the multi callback with an empty selection during creation;
    -- suppress it until the initial Select sync below has run
    local suppressRarityInit = true
    rarityDropdown = tab:Dropdown({
        Title = "Stars / Specials Shown",
        Desc = "Ticked star ranks (1★-5★) or special categories get ESP, tracers and AutoTP",
        Values = rarityChoices(),
        Multi = true,
        AllowNone = true,
        Callback = function(selected)
            if suppressRarityInit then return end
            local set = {}
            if type(selected) == "table" then
                for k, v in pairs(selected) do
                    if type(v) == "string" then
                        set[v] = true
                    elseif type(k) == "string" and v then
                        set[k] = true
                    end
                end
            elseif type(selected) == "string" then
                set[selected] = true
            end
            -- picking anything other than Secret alone is a deliberate exit
            -- from the Secret profile, so the flag has to follow the sets
            if CONFIG.SecretOnly then
                local n, only = 0, true
                for k in pairs(set) do
                    n = n + 1
                    if k ~= "Secret" then only = false end
                end
                if not (only and n == 1) then CONFIG.SecretOnly = false end
            end
            CONFIG.Rarities = set
            invalidateSweep()
            saveEspConfig()
            rescan(false)
        end,
    })
    -- sync the dropdown to the config defaults (fires the callback once)
    local defaultRarities = {}
    for _, id in ipairs(RARITY_ORDER) do
        if CONFIG.Rarities[id] then table.insert(defaultRarities, id) end
    end
    pcall(function() rarityDropdown:Select(defaultRarities) end)
    suppressRarityInit = false

    local autoTpLabels = {off = "Off", nearest = "Nearest", best = "Best"}
    autoTpDropdown = tab:Dropdown({
        Title = "Auto TP",
        Desc = "Fly straight to the qualifying horse the ESP shows (one trip, then off)",
        Values = {"Off", "Nearest", "Best"},
        Value = autoTpLabels[CONFIG.AutoTpMode] or "Off",
        Callback = function(selected)
            CONFIG.AutoTpMode = selected:lower()
            autoTpTargetId = nil
            saveEspConfig()
            print("[SunlitESP] AutoTP: " .. CONFIG.AutoTpMode)
        end,
    })

    tab:Toggle({
        Title = "Tracers",
        Desc = "Lines from the bottom of your screen to each horse",
        Value = CONFIG.ShowTracers,
        Callback = function(state)
            CONFIG.ShowTracers = state
            saveEspConfig()
        end,
    })

    tab:Toggle({
        Title = "Whole-map Stream",
        Desc = "Preload meadow zones so wilds show from anywhere",
        Value = CONFIG.WholeMapStream,
        Callback = function(state)
            CONFIG.WholeMapStream = state
            saveEspConfig()
        end,
    })

    tab:Toggle({
        Title = "Auto Lasso Follow",
        Desc = "Chases the horse you lasso so the rope never snaps",
        Value = CONFIG.AutoLassoFollow,
        Callback = function(state)
            CONFIG.AutoLassoFollow = state
            saveEspConfig()
        end,
    })

    tab:Button({
        Title = "TP Nearest",
        Icon = "navigation",
        Callback = function() API.tpNearest() end,
    })

    tab:Button({
        Title = "TP Best Horse",
        Icon = "gem",
        Callback = function() API.tpBest() end,
    })

    tab:Button({
        Title = "List Horses (console)",
        Icon = "list",
        Callback = function() API.list() end,
    })

    local afkTab = window:Tab({Title = "AFK Farm", Icon = "moon"})
    guiTabs[#guiTabs + 1] = afkTab

    afkTab:Toggle({
        Title = "AFK Catch Loop",
        Desc = "Finds a horse, lassos, chases, pats, bonds - fully automatic",
        Value = CONFIG.AfkEnabled,
        Callback = function(state)
            CONFIG.AfkEnabled = state
            if state then CONFIG.AutoLassoFollow = true end
            saveEspConfig()
            print("[SunlitESP] AFK loop " .. (state and "ON" or "OFF"))
        end,
    })

    afkTab:Dropdown({
        Title = "AFK Target",
        Desc = "Selected rarities first, or highest available in the map",
        Values = {"Selected rarities", "Highest available"},
        Value = CONFIG.AfkTargetMode == "highest" and "Highest available" or "Selected rarities",
        Callback = function(selected)
            CONFIG.AfkTargetMode = selected == "Highest available" and "highest" or "selected"
            invalidateSweep()
            saveEspConfig()
            print("[SunlitESP] AFK target mode: " .. CONFIG.AfkTargetMode)
        end,
    })

    local suppressHuntInit = true
    huntDropdown = afkTab:Dropdown({
        Title = "Hunt Stars / Specials",
        Desc = "Exact star ranks/specials AFK farms (tick none = Any, follow target mode above)",
        Values = rarityChoices(),
        Multi = true,
        AllowNone = true,
        Callback = function(selected)
            if suppressHuntInit then return end
            local set = {}
            if type(selected) == "table" then
                for k, v in pairs(selected) do
                    if type(v) == "string" then
                        set[v] = true
                    elseif type(k) == "string" and v then
                        set[k] = true
                    end
                end
            elseif type(selected) == "string" then
                set[selected] = true
            end
            if CONFIG.SecretOnly then
                local n, only = 0, true
                for k in pairs(set) do
                    n = n + 1
                    if k ~= "Secret" then only = false end
                end
                if not (only and n == 1) then CONFIG.SecretOnly = false end
            end
            CONFIG.AfkHuntRarities = set
            if afk.targetEntry and not matchesRarity(set, afk.targetEntry.info) then
                afk.targetEntry = nil
            end
            invalidateSweep()
            saveEspConfig()
            print("[SunlitESP] AFK hunt rarities: " .. huntSetString())
        end,
    })
    local huntDefaults = {}
    for _, id in ipairs(RARITY_ORDER) do
        if CONFIG.AfkHuntRarities and CONFIG.AfkHuntRarities[id] then table.insert(huntDefaults, id) end
    end
    pcall(function() huntDropdown:Select(huntDefaults) end)
    suppressHuntInit = false

    afkTab:Toggle({
        Title = "Auto Pat",
        Desc = "Pats the horse automatically when it winds down",
        Value = CONFIG.AfkAutoPat,
        Callback = function(state)
            CONFIG.AfkAutoPat = state
            saveEspConfig()
        end,
    })

    afkTab:Toggle({
        Title = "Auto Bond",
        Desc = "Answers bond minigame rounds (guide/hold/clue solver)",
        Value = CONFIG.AfkAutoBond,
        Callback = function(state)
            CONFIG.AfkAutoBond = state
            saveEspConfig()
        end,
    })

    afkTab:Toggle({
        Title = "Auto Claim",
        Desc = "Dismisses the Tamed reveal card automatically (mount is already yours)",
        Value = CONFIG.AfkAutoClaim,
        Callback = function(state)
            CONFIG.AfkAutoClaim = state
            saveEspConfig()
        end,
    })

    afkTab:Toggle({
        Title = "Secret Farm",
        Desc = "Secret horses only: ticks Secret everywhere, forces roam + server hop on",
        Value = CONFIG.SecretOnly,
        Callback = function(state)
            applySecretProfile(state)
        end,
    })

    afkTab:Dropdown({
        Title = "Roam Route",
        Desc = "X = corner diagonals + double bottom pass; Sweep = serpentine over every marker",
        Values = {"X pattern", "Full sweep"},
        Value = CONFIG.RouteMode == "sweep" and "Full sweep" or "X pattern",
        Callback = function(selected)
            setRouteMode(selected == "Full sweep" and "sweep" or "x")
        end,
    })

    afkTab:Toggle({
        Title = "Route Fill",
        Desc = "After the X arms, serpentine the wedges the cross never touched",
        Value = CONFIG.RouteFill,
        Callback = function(state)
            CONFIG.RouteFill = state
            route = nil
            invalidateSweep()
            saveEspConfig()
        end,
    })

    afkTab:Slider({
        Title = "Route Cover (studs)",
        Desc = "Skip a stop already within this of a kept one; streaming radius is 1024",
        Value = {Min = 0, Max = 2000, Default = CONFIG.RouteCover},
        Step = 50,
        Callback = function(value)
            CONFIG.RouteCover = value
            route = nil
            invalidateSweep()
            saveEspConfig()
        end,
    })

    afkTab:Toggle({
        Title = "Explore Map (AFK)",
        Desc = "When no qualifying horse is loaded, walk the route so zones render and get scanned",
        Value = CONFIG.AfkExplore,
        Callback = function(state)
            CONFIG.AfkExplore = state
            if not state then afk.exploreIdx = 0 end
            saveEspConfig()
        end,
    })

    local suppressExploreInit = true
    exploreDropdown = afkTab:Dropdown({
        Title = "Explore Min Stars / Specials",
        Desc = "In Highest mode, keep exploring until any ticked star rank/special is around (none ticked = any)",
        Values = rarityChoices(),
        Multi = true,
        AllowNone = true,
        Callback = function(selected)
            if suppressExploreInit then return end
            local set = {}
            if type(selected) == "table" then
                for k, v in pairs(selected) do
                    if type(v) == "string" then
                        set[v] = true
                    elseif type(k) == "string" and v then
                        set[k] = true
                    end
                end
            elseif type(selected) == "string" then
                set[selected] = true
            end
            CONFIG.AfkExploreMinRarities = set
            invalidateSweep()
            saveEspConfig()
            print("[SunlitESP] AFK explore min rarities: " .. exploreMinString())
        end,
    })
    local exploreDefaults = {}
    for _, id in ipairs(RARITY_ORDER) do
        if CONFIG.AfkExploreMinRarities and CONFIG.AfkExploreMinRarities[id] then
            table.insert(exploreDefaults, id)
        end
    end
    pcall(function() exploreDropdown:Select(exploreDefaults) end)
    suppressExploreInit = false

    afkTab:Slider({
        Title = "Explore Cooldown (sec)",
        Desc = "Seconds a visited zone stays out of the pick pool",
        Value = {Min = 5, Max = 300, Default = CONFIG.AfkExploreCooldown},
        Step = 5,
        Callback = function(value)
            CONFIG.AfkExploreCooldown = value
            saveEspConfig()
        end,
    })

    afkTab:Slider({
        Title = "Explore Dwell (sec)",
        Desc = "Minimum stay per zone before moving on",
        Value = {Min = 2, Max = 30, Default = CONFIG.AfkExploreDwell},
        Step = 1,
        Callback = function(value)
            CONFIG.AfkExploreDwell = value
            saveEspConfig()
        end,
    })

    afkTab:Slider({
        Title = "Explore Min Hop (studs)",
        Desc = "Next zone must be at least this far from where you are now",
        Value = {Min = 0, Max = 2000, Default = CONFIG.AfkExploreMinHopDist},
        Step = 100,
        Callback = function(value)
            CONFIG.AfkExploreMinHopDist = value
            saveEspConfig()
        end,
    })

    afkTab:Toggle({
        Title = "Auto Server Hop",
        Desc = "After full sweeps find none of your toggled rarities: rejoin private server (Private Server Mode) or hop to a fresh public server; never mid-catch",
        Value = CONFIG.AutoHopEnabled,
        Callback = function(state)
            CONFIG.AutoHopEnabled = state
            nextHopAt = 0
            hopSessionStart = 0
            saveEspConfig()
            print("[SunlitESP] Auto-hop " .. (state and "ON" or "OFF"))
        end,
    })

    afkTab:Slider({
        Title = "Dry Sweeps Before Hop",
        Desc = "Completed full-map laps with no wanted horse before auto rejoin/hop; a lap that sees a wanted horse resets the count",
        Value = {Min = 1, Max = 10, Default = CONFIG.HopSweeps},
        Step = 1,
        Callback = function(value)
            CONFIG.HopSweeps = math.clamp(math.floor(tonumber(value) or 1), 1, 10)
            invalidateSweep()
            saveEspConfig()
            print(string.format("[SunlitESP] hop after %d dry full sweep%s", CONFIG.HopSweeps, CONFIG.HopSweeps == 1 and "" or "s"))
        end,
    })

    afkTab:Toggle({
        Title = "Private Server Mode",
        Desc = "Find and farm in your own private server: hop/rejoin stays in it instead of moving to public servers",
        Value = CONFIG.PrivateServerMode == true,
        Callback = function(state)
            CONFIG.PrivateServerMode = state
            if state and currentPrivateServerId() then rememberPrivateServer() end
            saveEspConfig()
            print("[SunlitESP] Private Server Mode " .. (state and "ON" or "OFF") .. " - " .. privateServerInfo())
        end,
    })

    afkTab:Button({
        Title = "Rejoin Private Server",
        Icon = "forward",
        Desc = "Teleport back into your private server (id from game.PrivateServerId, sunlit_private_server.txt, or SunlitESP.setPrivateServerId)",
        Callback = function()
            print("[SunlitESP] " .. privateServerInfo())
            if not rejoinPrivateServer("manual rejoin") then
                print("[SunlitESP] rejoin refused - see the line above")
            end
        end,
    })

    afkTab:Button({
        Title = "Hop Now",
        Icon = "forward",
        Desc = "Leave for a job the ledger has never seen, ignoring the sweep gate (Private Server Mode rejoins your private server instead)",
        Callback = function()
            local info = hopLedgerInfo()
            print("[SunlitESP] " .. info)
            if not hopServer("manual hop") then
                print("[SunlitESP] manual hop refused - see the line above for the reason")
            end
        end,
    })

    afkTab:Button({
        Title = "Reset Hop Ledger",
        Icon = "rotate-ccw",
        Desc = "Forget every visited server except this one (re-allows old jobs)",
        Callback = function()
            print(string.format("[SunlitESP] ledger cleared, %d entries remain", resetHopLedger()))
        end,
    })

    afkTab:Button({
        Title = "AFK Status (console)",
        Icon = "activity",
        Callback = function() print("[SunlitESP] " .. afkStatus()) end,
    })

    local wildHuntTab = window:Tab({Title = "Wild Hunt", Icon = "activity"})
    guiTabs[#guiTabs + 1] = wildHuntTab

    wildHuntTab:Toggle({
        Title = "Auto Wild Hunt",
        Desc = "Travels to the event on warning and works the rope/catch when it goes live",
        Value = CONFIG.WildHuntAuto,
        Callback = function(state)
            CONFIG.WildHuntAuto = state
            if not state then releaseWildHuntTarget() end
            saveEspConfig()
            print("[SunlitESP] Wild Hunt auto " .. (state and "ON" or "OFF"))
        end,
    })

    wildHuntTab:Button({
        Title = "Travel to Hunt Now",
        Icon = "navigation",
        Desc = "Moves to the event position once the game publishes it",
        Callback = function()
            local wh = wildHuntFolder()
            local pos = wh and wh:GetAttribute("Pos")
            if typeof(pos) ~= "Vector3" then
                print("[SunlitESP] Wild Hunt position not published yet")
                return
            end
            local char = player.Character
            local root = char and char:FindFirstChild("HumanoidRootPart")
            local hum = char and char:FindFirstChildOfClass("Humanoid")
            if root and hum then
                wildHunt.lastTravelAt = os.clock()
                wildHuntTravelTo(pos, root, hum)
            end
        end,
    })

    wildHuntLabel = wildHuntTab:Paragraph({
        Title = "Status",
        Desc = "Reading Wild Hunt...",
    })

    local extrasTab = window:Tab({Title = "Extras", Icon = "gift"})
    guiTabs[#guiTabs + 1] = extrasTab

    extrasTab:Toggle({
        Title = "Auto Claim Daily Reward",
        Desc = "Invokes ClaimDaily on load when today's login reward is still available",
        Value = CONFIG.AutoDailyClaim,
        Callback = function(state)
            CONFIG.AutoDailyClaim = state
            saveEspConfig()
        end,
    })

    extrasTab:Button({
        Title = "Claim Daily Reward Now",
        Icon = "calendar",
        Desc = "Calls Remotes.ClaimDaily and prints what the server granted",
        Callback = function() claimDaily(true) end,
    })

    extrasTab:Button({
        Title = "List Owned Horses (console)",
        Icon = "list",
        Desc = "Prints your mounts sorted by star rank with their special category",
        Callback = function() API.listOwned() end,
    })

    print("[SunlitESP] mini GUI loaded (WindUI)")
end

-- WindUI resolves gethui() once while its chunk runs and parents its
-- ScreenGuis there. When the temporary gethui swap above could not take
-- (executor keeps gethui outside getgenv), they land in a container that may
-- never draw. Move ONLY our four WindUI containers, matched by name. The old
-- walk moved every ScreenGui child of gethui(); on executors whose gethui() is
-- CoreGui itself that included CoreGui.RobloxGui, stripping Roblox's core
-- input/menu/chat out of CoreGui and leaving clicks dead for the whole client.
local function rehomeGuis()
    local pg = player:FindFirstChild("PlayerGui")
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

-- ============ STATUS HUD (REMOVED) ============
-- The on-screen readout is gone and is not drawn again. This scrubber only
-- tears down any SunlitESPHud ScreenGui left behind by an older build.
local function refreshHud()
    if hudGui then pcall(function() hudGui:Destroy() end); hudGui, hudLabel = nil, nil end
    local pg = player:FindFirstChild("PlayerGui")
    local legacy = pg and pg:FindFirstChild("SunlitESPHud")
    if legacy then pcall(function() legacy:Destroy() end) end
end

-- WindUI builds a "This tab is Empty" placeholder inside every tab container on
-- a spawned thread, and hides it only when a later child is added to that
-- container. Element creation can win that race, and when it does the
-- placeholder stays visible on top of the real controls: a window that reports
-- every widget in GetDescendants while showing nothing but "This tab is Empty".
local function sweepEmptyPages()
    local pg = player:FindFirstChild("PlayerGui")
    local sg = pg and pg:FindFirstChild("WindUI")
    if not sg then return 0 end
    local killed = 0
    for _, d in ipairs(sg:GetDescendants()) do
        if d:IsA("TextLabel") and d.Text == "This tab is Empty" then
            local holder = d.Parent
            if holder and holder:IsA("Frame") and pcall(function() holder:Destroy() end) then
                killed = killed + 1
            end
        end
    end
    return killed
end

-- The selected tab's container is switched on inside another spawned thread by
-- SelectTab -- but only the canvas itself. WindUI's tab wrapper Frames ship
-- Visible = false and are never re-shown, and a hidden ancestor discards the
-- whole subtree: every control reported Visible = true, sat at sane screen
-- coordinates, and painted nothing. Walk the selected tab's parents upward and
-- un-hide whatever is in the way.
function ensureTabPane()
    -- never repair visibility while the user has hidden the window: this walk
    -- un-hides every wrapper up the chain, including the window containers
    -- WindUI just hid, which leaves the titlebar and a row ghosted on screen
    if not guiVisible then return 0 end
    if guiWindow and guiWindow.Closed == true then return 0 end
    local fixed = 0
    local picked = nil
    for _, t in ipairs(guiTabs) do
        if t and t.Selected and t.ContainerFrame then picked = t break end
    end
    if not picked then picked = guiTabs[1] end
    if not picked or not picked.ContainerFrame then return 0 end
    local p, depth = picked.ContainerFrame, 0
    while p and depth < 10 do
        if p:IsA("GuiObject") and not p.Visible then
            p.Visible = true
            fixed = fixed + 1
        end
        if p:IsA("ScreenGui") then break end
        p = p.Parent
        depth = depth + 1
    end
    -- the sibling panes the library already hid stay hidden; only the wrapper
    -- chain above the selected canvas is repaired, so tabs do not stack
    for _, t in ipairs(guiTabs) do
        local cf = t and t.ContainerFrame
        if cf and t ~= picked and cf:IsA("GuiObject") and cf.Visible then
            cf.Visible = false
        end
    end
    return fixed
end

Runtime.guiThread = task.spawn(function()
    local ok, err = pcall(buildGui)
    if not ok and Runtime.alive then
        warn("[SunlitESP] GUI build failed: " .. tostring(err))
    end
    -- WindUI ships gethui()-parented on some builds; anything it left in the
    -- dead container gets moved where it can paint.
    local moved = rehomeGuis()
    if moved > 0 then print("[SunlitESP] moved " .. moved .. " ScreenGui(s) into PlayerGui") end
    -- Repeated passes: the placeholder is created on its own thread and can
    -- land after the first sweep on a slow frame.
    local swept, fixed = 0, 0
    for _ = 1, 10 do
        if not Runtime.alive then return end
        swept = swept + sweepEmptyPages()
        fixed = fixed + ensureTabPane()
        task.wait(0.3)
    end
    if swept > 0 then print("[SunlitESP] cleared " .. swept .. " empty-tab placeholder(s)") end
    if fixed > 0 then print("[SunlitESP] un-hid " .. fixed .. " tab container(s)") end
    -- Tab switches re-hide and re-show the same wrappers on library threads.
    -- One cheap check a second keeps the pane paintable for the session.
    while Runtime.alive do
        local okPass, err = pcall(ensureTabPane)
        if not okPass then noteStepError("tabpane", err) end
        task.wait(1)
    end
end)

Runtime.hudThread = task.spawn(function()
    while Runtime.alive do
        local ok, err = pcall(refreshHud)
        if not ok then noteStepError("hud", err) end
        if wildHuntLabel then
            local okH, huntText = pcall(wildHuntStatusText)
            if okH and type(huntText) == "string" then
                pcall(function() wildHuntLabel:SetDesc(huntText) end)
            end
        end
        task.wait(0.25)
    end
end)

-- RightShift show/hide: press-begin only, debounced in toggleGuiWindow, and
-- ignored while typing in chat/a search box so capitals never flicker the GUI
trackConn(UserInputService.InputBegan:Connect(function(input, gameProcessed)
    if input.KeyCode ~= Enum.KeyCode.RightShift then return end
    if input.UserInputState ~= Enum.UserInputState.Begin then return end
    -- no gameProcessed bail: if the game sinks RightShift for its own binding
    -- the toggle must still fire; typing is covered by the textbox check
    if UserInputService:GetFocusedTextBox() then return end
    toggleGuiWindow()
end))

-- Whole-map visibility: a dedicated thread continuously preloads minimap
-- zones (nearest first each cycle, per-request timeout capped so one slow
-- zone can't stall the sweep) so wild horses anywhere stream in and the ESP
-- can show them from anywhere on the map. Server streaming is the hard
-- limit: radius raises past ~1024 had no effect in testing, so coverage
-- comes from cycling request foci across all zones faster than they unload.
-- ============ FPS BOOSTER (AFK roaming) ============
-- Roaming the whole map keeps streaming + rendering busy; the booster caps
-- FPS, kills shadows/post effects, lightens the stream sweep to the nearest
-- zones (you physically visit the rest anyway), and stops distant horses'
-- animation tracks. Everything restores on toggle-off/shutdown.
local boosterApplied = false
local boosterState = {origShadows = nil, origFpsCap = nil, effects = {}}

local function applyFpsBooster()
    if boosterApplied then return end
    boosterApplied = true
    boosterState.effects = {}
    if type(setfpscap) == "function" then
        if type(getfpscap) == "function" then
            local ok, v = pcall(getfpscap)
            if ok then boosterState.origFpsCap = v end
        end
        pcall(function() return setfpscap(30) end)
    end
    local lighting = game:GetService("Lighting")
    local okS, shadows = pcall(function() return lighting.GlobalShadows end)
    if okS then boosterState.origShadows = shadows end
    pcall(function() lighting.GlobalShadows = false end)
    for _, inst in ipairs(lighting:GetDescendants()) do
        if inst:IsA("PostEffect") then
            if inst.Enabled then
                boosterState.effects[#boosterState.effects + 1] = {inst = inst, kind = "enabled"}
                pcall(function() inst.Enabled = false end)
            end
        elseif inst:IsA("Atmosphere") or inst:IsA("Sky") then
            boosterState.effects[#boosterState.effects + 1] = {inst = inst, kind = "parent", parent = inst.Parent}
            pcall(function() inst.Parent = nil end)
        end
    end
end

function restoreFpsBooster()
    if not boosterApplied then return end
    boosterApplied = false
    if type(setfpscap) == "function" and boosterState.origFpsCap ~= nil then
        pcall(function() return setfpscap(boosterState.origFpsCap) end)
    end
    local lighting = game:GetService("Lighting")
    if boosterState.origShadows ~= nil then
        pcall(function() lighting.GlobalShadows = boosterState.origShadows end)
    end
    for _, rec in ipairs(boosterState.effects) do
        if rec.kind == "enabled" then
            pcall(function() rec.inst.Enabled = true end)
        elseif rec.kind == "parent" and rec.parent then
            pcall(function() rec.inst.Parent = rec.parent end)
        end
    end
    boosterState.effects = {}
    boosterState.origShadows = nil
    boosterState.origFpsCap = nil
end

local function stopDistantHorseTracks()
    if not CONFIG.FpsBooster then return end
    local char = player.Character
    local root = char and char:FindFirstChild("HumanoidRootPart")
    local wild = workspace:FindFirstChild("World") and workspace.World:FindFirstChild("WildMounts")
    if not root or not wild then return end
    for _, m in ipairs(wild:GetChildren()) do
        if (m:GetPivot().Position - root.Position).Magnitude > 800 then
            local ctrl = m:FindFirstChildOfClass("AnimationController")
            if ctrl then
                local ok, tracks = pcall(function() return ctrl:GetPlayingAnimationTracks() end)
                if ok and tracks then
                    for _, t in ipairs(tracks) do pcall(function() t:Stop() end) end
                end
            end
        end
    end
end

Runtime.streamThread = task.spawn(function()
    local zones = nil
    while Runtime.alive do
        if CONFIG.WholeMapStream then
            if not zones then
                zones = {}
                local folder = ReplicatedStorage:FindFirstChild("MinimapZones")
                if folder then
                    for _, c in ipairs(folder:GetChildren()) do
                        local ok, v = pcall(function() return c.Value end)
                        if ok and typeof(v) == "CFrame" then
                            table.insert(zones, v.Position)
                        end
                    end
                end
            end
            if zones and #zones > 0 then
                local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart")
                if root then
                    table.sort(zones, function(a, b)
                        return (a - root.Position).Magnitude < (b - root.Position).Magnitude
                    end)
                end
                for zi, pos in ipairs(zones) do
                    if not Runtime.alive or not CONFIG.WholeMapStream then break end
                    if CONFIG.FpsBooster and zi > 8 then break end
                    local okReq = pcall(function()
                        return player:RequestStreamAroundAsync(pos, CONFIG.StreamRequestTimeout)
                    end)
                    if not okReq then
                        pcall(function() return player:RequestStreamAroundAsync(pos) end)
                    end
                    task.wait(0.02)
                end
            end
        end
        task.wait(0.1)
    end
end)

pcall(function()
    originalStreamRadius = workspace.StreamingTargetRadius
    workspace.StreamingTargetRadius = CONFIG.StreamingRadius
end)

Runtime.scanThread = task.spawn(function()
    local trackStopAt = 0
    while Runtime.alive do
        if CONFIG.FpsBooster and not boosterApplied then
            applyFpsBooster()
        elseif not CONFIG.FpsBooster and boosterApplied then
            restoreFpsBooster()
        elseif boosterApplied then
            -- server replication reverts Lighting/fpscap within seconds:
            -- reassert every scan tick (same reason the tornado script
            -- re-sets SimulationRadius every heartbeat)
            pcall(function() game:GetService("Lighting").GlobalShadows = false end)
            if type(setfpscap) == "function" then pcall(function() return setfpscap(30) end) end
            for _, rec in ipairs(boosterState.effects) do
                if rec.kind == "enabled" then
                    pcall(function() rec.inst.Enabled = false end)
                elseif rec.kind == "parent" then
                    pcall(function() rec.inst.Parent = nil end)
                end
            end
        end
        if CONFIG.FpsBooster and os.clock() >= trackStopAt then
            trackStopAt = os.clock() + 2
            pcall(stopDistantHorseTracks)
        end
        local okScan, scanErr = pcall(function() rescan(false) end)
        if not okScan then noteStepError("scan", scanErr) else scanTickCount = scanTickCount + 1 end
        local okTp, tpErr = pcall(autoTpStep)
        if not okTp then noteStepError("autotp", tpErr) end
        task.wait(CONFIG.ScanInterval)
    end
end)

-- Recorded before any loop runs, so the job we are standing in can never be a
-- hop candidate later, and a hop that returned us here is caught immediately.
verifyLanding()

Runtime.afkThread = task.spawn(function()
    while Runtime.alive do
        -- maybeAutoHop is NOT allowed to throw: an uncaught error here used to
        -- kill the whole loop, which looks identical to "AFK is on but the
        -- character never moves". Both calls now surface the first error of a
        -- burst instead of swallowing it.
        local okHop, hopErr = pcall(maybeAutoHop)
        if not okHop then noteStepError("hop", hopErr) end
        local ok, err = pcall(afkStep)
        if not ok then noteStepError("afk", err) else afkTickCount = afkTickCount + 1 end
        task.wait(0.25)
    end
end)
pcall(function() rescan(false) end)

print("[SunlitESP] loaded - mini GUI (WindUI) | getgenv().SunlitESP.list() | " .. privateServerInfo())

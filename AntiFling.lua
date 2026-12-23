-- AntiFling - client-side fling protection that leaves normal physics alone.
-- No Anchored, no PlatformStand, no velocity fighting at walking/falling/
-- disaster speeds. Other *players* ghost through you (their character parts
-- get CanCollide/CanTouch = false on your client only), and loose parts
-- moving faster than the ghost speed near you (ring/orbit fling parts) get
-- the same local treatment until they slow down. Slow world and disaster
-- parts are never touched. The velocity guard only acts on spike frames:
--   1. extreme caps far above legit disaster physics: roll back one frame, and
--   2. armed caps while a fast foreign character is near: clamp in place.
-- Tier 2 never touches your position, and only speed gains count as spikes,
-- so landings, jumps, turns, and trips keep moving normally.
-- Your root is network-owned by you, so the rollback is what the server sees.
-- Storm mode: when a disaster unanchors the map, the ownership claim and the
-- wide freeze scan stand down automatically so FPS does not collapse. Fast
-- parts (Super Ring Parts drives every unanchored part at ~1000 studs/s)
-- suspend that stand-down: the loose scan stays at 0.03 s, widens to a
-- 112x80x112 ghost box, and freeze-pin plus the full ownership claim stay on.
-- Follower guard (tpua-style scripts, any disaster: Avalanche blocks, Volcano
-- lava blocks, Acid Rain droplets and contaminated map pieces): the swarm
-- scan predicts incoming clusters from velocity and displacement, reads
-- BodyPosition goals aimed at you, and hops you 35-160 studs to flat,
-- foothold-verified ground outside the pile while the tracking continues.
--
-- Toggle: F9. Manual test: getgenv().AntiFling.selfTest()
-- Stats: getgenv().AntiFling.stats()

local CONFIG = {
    Enabled = true,
    ToggleKey = Enum.KeyCode.F9,

    -- extreme caps (tier 1): above legit disaster physics, below a real fling.
    -- Crossing these rolls your position back one frame.
    MaxHorizontalSpeed = 220,
    MaxUpSpeed = 220,
    MaxDownSpeed = 420,
    MaxAngularSpeed = 40,
    HardSpikeDelta = 320,        -- one-heartbeat speed *gain* that always blocks

    -- armed caps (tier 2): only while a fast foreign character is near.
    -- Crossing these only clamps your velocity in place; you keep moving.
    ArmedHorizontalSpeed = 110,
    ArmedUpSpeed = 110,
    ArmedDownSpeed = 320,
    ArmedAngularSpeed = 25,
    ArmedSpikeDelta = 150,       -- one-heartbeat speed *gain* that clamps while armed

    -- foreign-player detection
    DetectRadius = 18,           -- studs from your root
    ContactRadius = 9,           -- closer than this, a lower speed still arms
    ForeignSpeedThreshold = 90,  -- foreign root surface speed that arms
    ContactSpeedThreshold = 50,  -- within ContactRadius, speed that arms
    ForeignLimbSpeedThreshold = 120,
    AngularRadiusFactor = 4,     -- approx limb offset (studs) for surface-speed estimate
    ArmedDuration = 1.2,         -- seconds protection stays armed after last sighting

    -- players-only ghost: you and other players pass through each other.
    -- Slow world/disaster/debris parts are never modified, so your own physics
    -- against the map stays completely normal.
    GhostPlayers = true,
    GhostSweepInterval = 0.5,    -- seconds between re-applying to new spawns/accessories

    -- loose-part guard (ring/orbit flings): fast parts near you
    -- (exploiter-controlled map parts, spawned fling parts) arm protection,
    -- and over the ghost speed they are made non-collidable on your client
    -- until they slow down. Ring drags you gradually, so spike caps alone
    -- never saw it; removing the contact removes the drag entirely. Speed
    -- is measured three ways: replicated velocity properties, linear
    -- displacement, and rotation displacement between scans -- the last
    -- catches rings spun in place by CFrame, whose position never moves
    -- and whose velocity properties read ~0.
    LoosePartGuard = true,
    LooseScanInterval = 0.03,    -- seconds between spatial part scans
    LooseQueryRefresh = 0.08,    -- reuse the last small-box result this long
    LooseQueryMove = 6,          -- ...or until you have moved this far
    LooseArmSpeed = 60,          -- contact speed at your position that arms protection
    LooseGhostSpeed = 100,       -- contact speed that ghosts the part locally
    LooseCloseGhostSpeed = 50,   -- contact speed that ghosts when the part surface is within CloseGhostDistance
    LooseCloseGhostDistance = 8, -- studs from your root to the part surface (approx)
    LooseGhostExpire = 1.5,      -- seconds after last fast sighting to restore it
    LooseBigPartSize = 24,       -- part size diagonal over which the close ghost speed drops
    LooseBigCloseGhostSpeed = 30, -- close ghost speed for big disaster parts (snowballs, boxes, debris)
    LooseBigCloseDistance = 14,   -- surface distance big parts ghost at (earlier = pre-contact margin)
    LooseImminentGhostSpeed = 35, -- any part this slow still ghosts at imminent-contact distance
    LooseImminentDistance = 2,    -- surface distance (approx) that counts as imminent

    -- freeze-pin (replaces dodging, which fought movement scripts like
    -- Flashback): a big fast part about to reach you is anchored locally
    -- and its pose held against replication drift, so it stops dead on
    -- your client before contact while your character stays put.
    FreezeEnabled = true,
    FreezeMinSize = 10,           -- part size diagonal under which no freeze (rain drops etc.)
    FreezeRadius = 48,            -- center distance to ANY player (you or friends) that pins.
                                  -- Was 65, was 30 before that. The wide box query is
                                  -- the dominant cost in a built-up map (GetPartBoundsInBox
                                  -- measured 133 ms at 130x90x130 with 300 parts in an NDS
                                  -- house interior), and box volume scales with the square
                                  -- of this. 48 keeps debris coverage and cuts the query
                                  -- cost by more than half.
    FreezeMaxHold = 3,            -- seconds before a pinned part is checked for far-release
    FreezeScanInterval = 0.18,    -- seconds between wide freeze scans (was 0.25)
    FreezeQueryRefresh = 0.45,    -- reuse the last box result this long before re-querying
    FreezeQueryMove = 14,         -- ...or until you have moved this far, whichever first
    FreezeMaxParts = 120,         -- registry cap: stop pinning new parts past this.
                                  -- Was 420: the hold walk reads every entry at
                                  -- 10 Hz, so 420 pins was 4200 property reads a
                                  -- second in a debris field for no extra safety
    FreezePinsPerScan = 4,        -- pins allowed per scan. Each pin is a
                                  -- GetConnectedParts plus three property writes;
                                  -- was 20, and 20 successful pins in one scan of
                                  -- an NDS house interior measured tens of ms
    SimClaimRadius = 64,          -- SimulationRadius for the ownership claim.
                                  -- Every unanchored assembly inside this sphere
                                  -- is simulated on THIS CPU, so it is also a
                                  -- physics bill: 64 covers the 48-stud freeze
                                  -- radius plus margin (was 120, twice the area)
    FreezeMaxAssemblyParts = 12,  -- assemblies bigger than this are map machinery (carousels, rides) -- never pinned
    FreezeMaxAssemblySpan = 90,   -- assembly bounding span over which pinning is skipped
    FreezeBodyPositionMinDist = 32, -- a BodyPosition-driven part (tpua follower) is only
                                  -- pinned outside this center distance from you: never
                                  -- park a damaging block right beside the character

    -- storm mode: a disaster (tornado, earthquake, volcano) unanchors the map
    -- and turns a handful of props into hundreds. Two systems then dominate
    -- the frame: the ownership claim (this client simulates every unanchored
    -- assembly inside SimClaimRadius) and the wide freeze scan/pin walk (a
    -- 96x70x96 query plus a GetConnectedParts per candidate). Both stand down
    -- automatically while the local box is full of SLOW unanchored parts.
    -- Ghosting, velocity, teleport and player-ghost guards stay on, and a
    -- fast attacker-driven field (Super Ring) suspends the stand-down (see
    -- FastThreatSpeed below) so freeze-pin, the wide fast ghost scan and the
    -- full claim stay on against it.
    StormMode = true,
    StormEnterParts = 24,         -- unanchored parts in the loose box that arm storm mode
    StormExitParts = 10,          -- ...and the count it must stay under to leave
    StormExitDelay = 3,           -- seconds under StormExitParts before leaving
    StormSimRadius = 24,          -- SimulationRadius in a storm: shed the debris field
    StormLooseInterval = 0.08,    -- loose scan cadence in a storm (was 0.03)

    -- Super Ring Parts guard: the exploit drives every unanchored part at
    -- ~1000 studs/s around its user (part.Velocity = dir * strength every
    -- Heartbeat). That slams the loose box well past StormEnterParts, so storm
    -- mode used to stand the pin/claim guards down while the ring did the
    -- hitting. Anything moving faster than this is an attack, not ambient
    -- disaster debris: storm's stand-down is suspended, the loose scan runs at
    -- 0.03 s again and widens to FastGuardRange so a 1000 stud/s part cannot
    -- cross unseen between scans; freeze-pin and the 64-stud claim come back.
    FastThreatSpeed = 300,        -- part speed (studs/s) that marks an attack
    FastGuardRange = 56,          -- half-width of the wide fast-part ghost box
    FastGuardHeight = 40,         -- half-height of that box
    FastGuardMaxParts = 320,      -- query cap for the wide box
    FastAlertHold = 2,            -- seconds the fast guard stays armed after last sighting

    -- tpua / Avalanche guard: Infinite Yield's `tpua <player>` puts a
    -- BodyPosition (MaxForce=math.huge) on every unanchored BasePart aimed at
    -- the target's Head. In NDS Avalanche that drags the damaging snow blocks
    -- onto the target; local ghosting stops the collision but not the
    -- server-side near/touch damage. A wide low-cost scan spots parts on a
    -- collision course before they arrive, arms the fast guard, and when a
    -- cluster converges the character steps out to raycast-verified ground
    -- far from the pile. BodyPosition only holds the spot captured when tpua
    -- ran, so leaving that spot drops the avalanche on empty ground.
    SwarmGuard = true,
    SwarmInterval = 0.06,         -- seconds between wide incoming-part scans
    SwarmRange = 72,              -- half-width of the incoming-part box
    SwarmHeight = 45,             -- half-height of that box
    SwarmMaxParts = 280,          -- query cap
    SwarmMinSpeed = 60,           -- min speed (studs/s) treated as incoming
    SwarmBigMinSpeed = 30,        -- min speed for big hazard parts (lava blocks,
                                  -- contaminated map chunks)
    SwarmHorizon = 0.8,           -- seconds ahead for closest-approach prediction
    SwarmMinParts = 3,            -- incoming parts on a collision course that trigger evasion
    SwarmBigParts = 2,            -- ...or incoming parts at least SwarmBigSize
    SwarmBigSize = 12,            -- part diagonal that counts as dangerous (avalanche/lava block)
    SwarmAimSize = 1,             -- min part diagonal checked for a tpua BodyPosition
                                  -- (acid rain droplets can be tiny)
    SwarmAimRange = 48,           -- surface distance within which that check runs
    SwarmAimRadius = 16,          -- BodyPosition goal within this of you = aimed at you
    SwarmDodgeDistance = 85,      -- studs to relocate away from the pile
    SwarmDodgeCooldown = 0.12,    -- seconds between evasions: a following tpua
                                  -- gets re-read every scan, so the hop repeats
                                  -- as long as the BodyPosition goal tracks us

    -- Writing Visible=false into Roblox's escape-menu clipping shield is NOT
    -- safe: the CoreScript keeps its own state, the MenuContainer stays up and
    -- a 840x593 Active ImageButton over the screen eats MouseButton1 while
    -- letting MouseButton2 through. Leaving it alone. The real fix for a stuck
    -- shield is a first-frame check that closes the whole thing only when
    -- GuiService.MenuIsOpen is false, and never touches Modal.
    HideSettingsShield = false,

    -- CFrame/weld displacement guard: position jumps far beyond what your
    -- velocity explains (attacker-welded assemblies replicate CFrame to
    -- you, not velocity). Only fires while armed with a suspect near --
    -- an unarmed jump is a legit game/script teleport and resyncs as before.
    JumpMinDelta = 8,             -- studs moved in one heartbeat before it counts
    JumpUnexplainedRate = 200,    -- jump rate minus your velocity over this = external forcing

    -- seated caps (tier-1 only, higher than standing): vehicles stay legit
    -- under these, a spun-up chair/vehicle fling still rolls back
    SeatedMaxHorizontalSpeed = 350,
    SeatedMaxUpSpeed = 350,
    SeatedMaxDownSpeed = 600,
    SeatedMaxAngularSpeed = 60,
    SeatedHardSpikeDelta = 400,

    -- sustained-self-speed exemption: velocity over the caps held STEADY
    -- this long is your own movement script (Flashback fly), not a fling
    -- impulse -- spikes still block instantly, sustained speed is left alone.
    -- OFF by default: a fling that clamps your root at a steady 235 studs/s
    -- reads exactly like a flight script, and this exemption is what let it
    -- through. Turn it on only if you actually fly.
    SelfSpeedExempt = false,
    SelfSpeedExemptAfter = 0.5,

    -- single-frame teleport guard: a body-fling moves your root instead of
    -- pushing it, so velocity tiers are blind to it. Measured live: 375 studs
    -- in one heartbeat at a root velocity of 1 stud/s.
    TeleportGuardDistance = 60,  -- one-heartbeat move that velocity cannot explain
                                 -- (isJump already proves velocity cannot explain it,
                                 --  so a falling player is covered too -- the old
                                 --  velocity cap above silently skipped them)
    -- Real teleports are ONE move: the round-start portal, an Infinite Yield
    -- goto, a lift. Fling scripts teleport you in a loop. So the first external
    -- move is always allowed and only the repeat is taken back. This is what
    -- stops the guard from fighting the game itself -- it was blocking the
    -- waiting-area -> map teleport and leaving the player stuck in the lobby.
    TeleportRepeatWindow = 1.5,  -- moves closer together than this are one run
    TeleportGuardNearRadius = 15, -- body-fling: a rider this close plants you
    TeleportGuardNearSpeed = 30,  -- ...and only while that rider is actually fast.
                                  -- The lobby crowd at round start is stationary;
                                  -- the game's map teleport must pass through it.
    TeleportThreatRadius = 60,   -- repeat is suspicious only with someone around
    TeleportHoldTime = 0.4,      -- re-anchor window after a block (fling loops retry)

    Verbose = true,
}

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local player = Players.LocalPlayer

local G = getgenv()
if type(G.__AntiFlingShutdown) == "function" then
    pcall(G.__AntiFlingShutdown)
end

local Runtime = {
    alive = true,
    connections = {},
}

local function trackConn(conn)
    if conn then table.insert(Runtime.connections, conn) end
    return conn
end

local stats = {
    blocks = 0,
    lastBlockAt = 0,
    lastBlockKind = "none",
    lastBlockVel = Vector3.zero,
    lastWarnAt = 0,
    freezes = 0,
    bodySkips = 0,   -- parts refused because they belong to somebody's rig
    bodyUnstuck = 0, -- anchored rig parts we cleared on another player
    ghostReassert = 0, -- solid rig parts put back to non-collidable
    lastReject = "none", -- why the last spike was NOT blocked
    tpSeen = 0, -- big single-frame moves that reached the teleport guard
    shieldHidden = 0, -- escape-menu clipping shields closed (mouse clicks freed)
    fastAlerts = 0, -- Super Ring / high-speed part sightings that armed the fast guard
    dodges = 0, -- tpua / incoming-cluster evasions that relocated the character
    dodgeFails = 0, -- incoming clusters with no raycast-clear escape point
    lastDodgeAt = 0,
}

local cached = {char = nil, hum = nil, root = nil}
local lastSafe = nil -- {cframe, vel, ang} from the last non-spike frame
local prevVel = nil
local armedUntil = 0
local suspectNearUntil = 0 -- a foreign character within DetectRadius (any speed)
local lastForeignRootCF = setmetatable({}, {__mode = "k"}) -- player -> {cf=, at=} for displacement arming
local prevJumpPos, prevJumpAt = nil, nil -- last heartbeat root position/time for the jump guard
local jumpStreak = 0 -- consecutive unexplained displacement frames under suspicion
local extremeSince, lastExtremeAt, selfMoveUntil = 0, 0, 0 -- sustained-over-caps tracking for the Flashback exemption
local teleportHoldCF, teleportHoldUntil = nil, 0 -- anchor kept after a blocked teleport
local teleportGuardOff = 0 -- self-teleport escape: AntiFling.allowTeleport(sec)
-- rolling run of external CFrame moves, so a legitimate one-shot teleport can be
-- told apart from a fling loop that keeps throwing you
local extStreakCount, extStreakAt = 0, 0
local extStreakCF, extStreakVel, extStreakAng = nil, nil, nil
-- (freeze-pin has no player-side state: the pin lives on the looseGhosted record)

-- ============ PLAYERS-ONLY GHOST ============ --
-- Collision groups cannot be created from the client (server-only API), so
-- ghosting is done by setting CanCollide/CanTouch false on other players'
-- character parts. Those parts are not network-owned by us, so the change
-- only exists on our client: we pass through them, map physics untouched.
-- Original values are remembered per part and restored on toggle-off/shutdown.
local ghosted = setmetatable({}, {__mode = "k"}) -- part -> {collide=, touch=}
local lastGhostSweep = 0

-- hoisted so the hot loops use pcall(fn, part) with no closure allocation per
-- part: a closure per part per scan was GC churn in a debris field
local function writeNoCollide(part)
    part.CanCollide = false
    part.CanTouch = false
end

local function writeCollide(part, collide, touch)
    part.CanCollide = collide
    part.CanTouch = touch
end

local function ghostPart(part)
    if not part:IsA("BasePart") then return end
    if ghosted[part] then return end -- trust the table: re-reading props per sweep was a measurable cost for zero gain
    if not ghosted[part] then
        ghosted[part] = {collide = part.CanCollide, touch = part.CanTouch}
    end
    pcall(writeNoCollide, part)
end

local function restoreGhosted()
    for part, rec in pairs(ghosted) do
        pcall(function()
            if part.Parent then
                part.CanCollide = rec.collide
                part.CanTouch = rec.touch
            end
        end)
        ghosted[part] = nil
    end
end

-- Ghosting is a property write per part, and CanCollide/CanTouch both force the
-- engine to rebuild that part's collision. Applying the whole sweep in one frame
-- was the single most expensive thing here: 11 fps and a 190 ms hitch every time
-- a crowd respawned (measured, 25 players). The sweep now only collects parts
-- that need ghosting; a bounded number are applied per frame.
--
-- Explicit head/length rather than the # operator: the queue is consumed by
-- nilling out the front, and # over a table with holes is a border heuristic,
-- not a length.
local ghostQueue, ghostQueueHead, ghostQueueLen = {}, 1, 0

local function resetGhostQueue()
    ghostQueue, ghostQueueHead, ghostQueueLen = {}, 1, 0
end

local function drainGhostQueue(limit)
    local done = 0
    while ghostQueueHead <= ghostQueueLen and done < limit do
        local part = ghostQueue[ghostQueueHead]
        ghostQueue[ghostQueueHead] = nil
        ghostQueueHead = ghostQueueHead + 1
        done = done + 1
        if part and part.Parent and part:IsA("BasePart") and not ghosted[part] then
            ghostPart(part)
        end
    end
    if ghostQueueHead > ghostQueueLen then resetGhostQueue() end
    return done
end

-- Per-character sweep bookkeeping. Walking GetDescendants() over every player
-- every tick was ~2000 nodes and 25 fresh tables a second, and that allocation
-- churn showed up as frame drops on a 25-player server. A character is walked
-- once; anything that arrives later (accessories, tools, streamed parts) comes
-- through DescendantAdded.
local sweptChar = setmetatable({}, {__mode = "k"}) -- player -> character already walked
local watchedChars = setmetatable({}, {__mode = "k"})

-- called when ghosting is switched off: restoreGhosted() clears the ghost
-- table, so the next sweep must walk every character again
local function resetGhostSweep()
    sweptChar = setmetatable({}, {__mode = "k"})
end

local function watchChar(char)
    if watchedChars[char] then return end
    watchedChars[char] = true
    trackConn(char.DescendantAdded:Connect(function(desc)
        if CONFIG.Enabled and CONFIG.GhostPlayers and desc:IsA("BasePart") and not ghosted[desc] then
            ghostQueueLen = ghostQueueLen + 1
            ghostQueue[ghostQueueLen] = desc
        end
    end))
end

local function sweepGhostPlayers()
    if not CONFIG.Enabled or not CONFIG.GhostPlayers then return end
    for _, other in ipairs(Players:GetPlayers()) do
        if other ~= player then
            local char = other.Character
            if char then
                watchChar(char)
                -- walk each character once: DescendantAdded covers everything
                -- that arrives later. The old 20 s re-walk walked a rig every
                -- second across a 20-player server (14.8 ms worst here) for
                -- parts the ghost table already held.
                if sweptChar[other] ~= char then
                    sweptChar[other] = char
                    for _, desc in ipairs(char:GetDescendants()) do
                        -- BasePart gate here, not in the drain: a rig is 60-100
                        -- descendants of which ~15 are parts, and the old code
                        -- pushed Humanoids, scripts and sounds into the queue
                        if desc:IsA("BasePart") and not ghosted[desc] then
                            ghostQueueLen = ghostQueueLen + 1
                            ghostQueue[ghostQueueLen] = desc
                        end
                    end
                end
            end
        end
    end
end

-- one-shot: apply everything queued now (used when the feature is switched on,
-- where the user is waiting for the result anyway)
local function drainGhostQueueFully()
    while drainGhostQueue(400) > 0 do end
end

-- Re-assert ghosting on rigs close enough to touch you. The sweep's "already
-- ghosted" fast path was a trust model: a body-fling script sets CanCollide
-- back on its own parts (character property writes replicate), and once that
-- happened nothing ever looked again. Only rigs within 40 studs are re-checked,
-- so the cost is one or two characters at 10 Hz.
local lastCloseGhost = 0

local function reassertCloseGhosts(myPos)
    for _, other in ipairs(Players:GetPlayers()) do
        if other ~= player and other.Character then
            local r = other.Character:FindFirstChild("HumanoidRootPart")
            if r and (r.Position - myPos).Magnitude < 40 then
                -- direct children only. GetDescendants here measured 19.4 ms of
                -- CPU at 10 Hz on this client (AntiFling.perf), which is a full
                -- frame every time it ran -- the periodic stutter in the map.
                -- A rig's own parts are children; an accessory carries its part
                -- in a Handle child, so those are read one level down.
                local parts = other.Character:GetChildren()
                local n = #parts
                for i = 1, n do
                    local d = parts[i]
                    if d:IsA("BasePart") then
                        if d.CanCollide or d.CanTouch then
                            if not ghosted[d] then
                                ghosted[d] = {collide = d.CanCollide, touch = d.CanTouch}
                            end
                            pcall(writeNoCollide, d)
                            stats.ghostReassert = stats.ghostReassert + 1
                        end
                    elseif d:IsA("Model") then
                        local h = d:FindFirstChild("Handle")
                        if h and h:IsA("BasePart") and (h.CanCollide or h.CanTouch) then
                            if not ghosted[h] then
                                ghosted[h] = {collide = h.CanCollide, touch = h.CanTouch}
                            end
                            pcall(writeNoCollide, h)
                            stats.ghostReassert = stats.ghostReassert + 1
                        end
                    end
                end
            end
        end
    end
end

local function ghostedCount()
    local n = 0
    for _ in pairs(ghosted) do n = n + 1 end
    return n
end

-- ============ LOOSE-PART GUARD ============ --
local looseGhosted = setmetatable({}, {__mode = "k"}) -- part -> {collide=, touch=, lastSeen=}
local looseGhostedNum = 0 -- count mirror: the heartbeat read this with a full
                          -- table walk every frame, which scaled with debris
local frozenParts = setmetatable({}, {__mode = "k"}) -- part -> {cf=, at=, origAnchored=} freeze-pin registry
local frozenCountNum = 0 -- registry size mirror for the FreezeMaxParts cap
local machinerySkip = setmetatable({}, {__mode = "k"}) -- part -> skip-pin-until (big assemblies)
local lastLooseScan = 0
local lastFreezeScan = 0
local lastStaleSweep = 0
local lastHoldAt = 0
local lastSimClaim = 0
local simClaimed = false
local origSimRadius = nil

-- Ownership claim (the tornado script's own trick, mirrored): a SimulationRadius
-- + ReplicationFocus on our rootpart makes the server assign auto-owned
-- assemblies near us to OUR client. Then freeze-pin replicates (everyone sees
-- frozen parts), and the attacker's velocity sets stop applying to parts near
-- us. SetNetworkOwner itself is server-only from clients (tested) -- this is
-- the legitimate-grant path.
local function applySimRadius(radius)
    if type(sethiddenproperty) ~= "function" then return end
    if not simClaimed then
        if type(gethiddenproperty) == "function" then
            local ok, v = pcall(function() return gethiddenproperty(player, "SimulationRadius") end)
            if ok then origSimRadius = v end
        end
        simClaimed = true
    end
    -- reasserted every 0.5 s: the effective radius decays/clamps on its own
    -- (the tornado script does the same), a one-time set fades
    pcall(function() return sethiddenproperty(player, "SimulationRadius", radius) end)
end

local function applySimClaim(root, radius)
    if type(sethiddenproperty) ~= "function" then return end
    applySimRadius(radius or CONFIG.SimClaimRadius)
    local okFocus, cur = pcall(function() return player.ReplicationFocus end)
    if not okFocus or cur ~= root then
        pcall(function() player.ReplicationFocus = root end)
    end
end

local function releaseSimClaim()
    if not simClaimed then return end
    simClaimed = false
    pcall(function() player.ReplicationFocus = nil end)
    if type(sethiddenproperty) == "function" and origSimRadius ~= nil then
        pcall(function() return sethiddenproperty(player, "SimulationRadius", origSimRadius) end)
    end
    origSimRadius = nil
end

-- ============ STORM MODE ============
-- A disaster unanchors the map, and the guard's per-part work stops scaling
-- with a handful of props and starts scaling with hundreds. Storm mode is
-- driven by the unanchored-part count in the loose box (calm maps read 2-6;
-- a tornado reads dozens): while it is high and slow, the wide freeze scan,
-- pin walk and full ownership claim stand down and the loose scan backs off.
-- The velocity, teleport, jump and player-ghost guards never change.
-- Fast parts are the exception: Super Ring Parts drives every unanchored part
-- at ~1000 studs/s, which also fills the box past StormEnterParts. Any fast
-- sighting arms FastAlertHold seconds of full defense (wide 33 Hz ghost box,
-- freeze-pin, full SimClaimRadius) even while storm mode is active.
local stormActive, stormSince, stormCalmSince = false, 0, 0
local stormUnanchored = 0
local fastAlertUntil = 0
local looseFastParts = 0

local function enterStorm(now)
    stormActive, stormSince, stormCalmSince = true, now, 0
    if CONFIG.FreezeEnabled and now >= fastAlertUntil then
        -- shed the debris field immediately: waiting for the 0.5 s sim tick
        -- would keep this client simulating it for another half second.
        -- A hot fast-part alert keeps the full claim radius instead.
        applySimRadius(CONFIG.StormSimRadius)
    end
    if CONFIG.Verbose then
        print(string.format("[AntiFling] storm mode ON (%d unanchored parts nearby) - freeze pin and sim claim paused", stormUnanchored))
    end
end

local function exitStorm()
    stormActive, stormSince, stormCalmSince = false, 0, 0
    if CONFIG.FreezeEnabled then
        applySimRadius(CONFIG.SimClaimRadius)
    end
    if CONFIG.Verbose then
        print("[AntiFling] storm mode OFF - freeze pin and sim claim back on")
    end
end

local function updateStorm(count, now)
    stormUnanchored = count
    if not CONFIG.StormMode then
        if stormActive then exitStorm() end
        return
    end
    if not stormActive then
        if count >= CONFIG.StormEnterParts then enterStorm(now) end
        return
    end
    if count <= CONFIG.StormExitParts then
        if stormCalmSince == 0 then stormCalmSince = now end
        if (now - stormCalmSince) >= CONFIG.StormExitDelay then exitStorm() end
    else
        stormCalmSince = 0
    end
end

-- restore pins in bounded batches when a storm starts: un-anchoring hundreds
-- of parts in one frame is its own hitch
local function releaseFrozenBatch(limit)
    local done = 0
    for part, rec in pairs(frozenParts) do
        if done >= limit then break end
        frozenParts[part] = nil
        frozenCountNum = math.max(0, frozenCountNum - 1)
        done = done + 1
        if part.Parent then
            pcall(function() part.Anchored = rec.origAnchored end)
        end
    end
    return done
end
local looseParams, looseParamsChar = nil, nil
local looseMaxSpeed, looseScanParts = 0, 0
local looseCachedParts, looseCachedAt, looseCachedPos = nil, 0, nil
local looseCacheWide = false
local freezeBoxParts = 0 -- last wide-scan box size, diagnostic

-- Every player's character is excluded at the query level. A rig is 15-20
-- parts, and in a 20-player server a few nearby rigs were most of the 96-part
-- box result: the query, the walk and the storm counter all paid for parts the
-- guard never touches (player ghosting handles them). Rebuilt with the player
-- root cache at 2 Hz; the version stamp avoids reassigning the OverlapParams
-- list every scan.
local queryFilterChars = {}
local queryFilterVersion = 0
local looseFilterVersion, freezeFilterVersion = -1, -1

-- rolling worst-case cost per section of the heartbeat, in CPU ms. os.clock()
-- is CPU time on Windows, which is exactly what we want here: how much of the
-- frame our own code ate. Reset on read via AntiFling.perf().
local perf = {
    ghostSweep = 0, ghostDrain = 0, release = 0, closeGhost = 0,
    armed = 0, loose = 0, freeze = 0, hold = 0,
    looseQuery = 0, freezeQuery = 0, looseWalk = 0, freezeWalk = 0,
    swarm = 0, swarmQuery = 0, swarmWalk = 0,
}
local function mark(name, t0)
    local d = os.clock() - t0
    if d > perf[name] then perf[name] = d end
end
-- last scanned CFrame per part: linear + rotation displacement between
-- scans gives a speed even for parts whose velocity properties read low
-- (CFrame-driven movers, ownership-replicated assemblies, spin-in-place
-- rings whose position never moves)
local lastPartCF = setmetatable({}, {__mode = "k"}) -- part -> {cf=, at=}
local cfPool = {} -- recycled lastPartCF records; see the loose-scan record reuse
local prevLooseScanAt = nil

local function restoreLooseGhosted()
    local parts = {}
    for part in pairs(looseGhosted) do table.insert(parts, part) end
    for _, part in ipairs(parts) do
        local rec = looseGhosted[part]
        looseGhosted[part] = nil
        if rec then
            pcall(function()
                if part.Parent then
                    part.CanCollide = rec.collide
                    part.CanTouch = rec.touch
                end
            end)
        end
    end
    -- unfreeze everything the pin registry is holding
    local frozen = {}
    for part in pairs(frozenParts) do table.insert(frozen, part) end
    for _, part in ipairs(frozen) do
        local rec = frozenParts[part]
        frozenParts[part] = nil
        if rec then
            pcall(function()
                if part.Parent then part.Anchored = rec.origAnchored end
            end)
        end
    end
    frozenCountNum = 0
    looseGhostedNum = 0
end

local function looseGhostedCount()
    return looseGhostedNum
end

-- Stuck-body release. `Anchored` written from a LocalScript does not replicate,
-- so any part of ANOTHER player's rig that is anchored on our client and is not
-- held by our own pin registry is a leftover: a previous instance of this
-- script, another script, or an old build that did not have the humanoid guard.
-- Nobody releases those -- the owner does not know they exist and the fresh
-- registry has no record -- so the player stays pinned at one spot while the
-- server keeps walking them. That is exactly the "frozen player" report.
-- Clearing it is local-only and cannot affect the real world.
local lastBodyRelease = 0

local function releaseStuckBodies()
    local cleared = 0
    for _, p in ipairs(Players:GetPlayers()) do
        if p ~= player then
            local c = p.Character
            if c then
                -- direct children only: a rig's parts are children of the
                -- character model. GetDescendants cost 12.9 ms of CPU on this
                -- client every 2 s (measured with AntiFling.perf), which is a
                -- frame and a half for a scan that almost never finds anything.
                for _, d in ipairs(c:GetChildren()) do
                    if d:IsA("BasePart") then
                        if d.Anchored and not frozenParts[d] then
                            pcall(function() d.Anchored = false end)
                            cleared = cleared + 1
                        end
                    elseif d:IsA("Model") then
                        local handle = d:FindFirstChild("Handle")
                        if handle and handle:IsA("BasePart") and handle.Anchored
                            and not frozenParts[handle] then
                            pcall(function() handle.Anchored = false end)
                            cleared = cleared + 1
                        end
                    end
                end
            end
        end
    end
    stats.bodyUnstuck = stats.bodyUnstuck + cleared
    return cleared
end

local charSetCache, charSetAt = nil, 0
local function buildCharSet()
    local now = os.clock()
    if charSetCache and (now - charSetAt) < 0.5 then return charSetCache end
    local charSet = {}
    for _, p in ipairs(Players:GetPlayers()) do
        if p.Character then charSet[p.Character] = true end
    end
    charSetCache, charSetAt = charSet, now
    return charSet
end

-- Cache-free authority on "does this part belong to somebody's body".
-- The set above is a 0.5 s snapshot of os.clock(), which on Windows is CPU
-- time and can trail wall time badly on a loaded client. A rig that spawned
-- inside that window is missing from the set, and in a place like Natural
-- Disaster Survival somebody respawns every few seconds -- the fresh body then
-- looked like loose debris and the whole assembly got pinned: one or two
-- players visibly frozen at a spot while they kept walking (user report).
-- A model with a Humanoid cannot be stale.
local function underHumanoid(part)
    local anc = part.Parent
    while anc do
        if anc:IsA("Model") and anc:FindFirstChildOfClass("Humanoid") then return true end
        anc = anc.Parent
    end
    return false
end

local function isCharDescendant(part, charSet)
    local anc = part.Parent
    while anc do
        if charSet[anc] then return true end
        if anc:IsA("Model") and anc:FindFirstChildOfClass("Humanoid") then return true end
        anc = anc.Parent
    end
    return false
end

-- Pin one unanchored part (and its small assembly) locally. Shared by the
-- fast loose scan (near you, 0.03s cadence) and the wide freeze scan
-- (near any player). Characters and big machinery assemblies are skipped.
local function tryPinPart(part, now, charSet)
    -- storm stand-down only for slow debris; an active fast-part alert keeps
    -- pinning available against an attacker-driven ring
    if stormActive and now >= fastAlertUntil then return false end
    if not CONFIG.FreezeEnabled or not part.Parent or part.Anchored then return false end
    if frozenParts[part] or ghosted[part] then return false end
    -- tpua-style followers carry a BodyPosition; pin them only while they are
    -- still far enough that a replicated freeze cannot park the block on top
    -- of the character. Inside that gap the swarm guard dodges instead.
    if part:FindFirstChildWhichIsA("BodyPosition") then
        local lr = cached.root
        if not lr or not lr.Parent then return false end
        if (part.Position - lr.Position).Magnitude < CONFIG.FreezeBodyPositionMinDist then
            return false
        end
    end
    if frozenCountNum >= CONFIG.FreezeMaxParts then return false end
    -- FreezeMinSize existed in the config but was never read, so rain, sparks
    -- and every pebble were candidates. A part smaller than this cannot carry
    -- enough momentum to matter.
    if part.Size.Magnitude < CONFIG.FreezeMinSize then return false end
    if isCharDescendant(part, charSet) then
        stats.bodySkips = stats.bodySkips + 1
        return false
    end
    local skipUntil = machinerySkip[part]
    if skipUntil and now < skipUntil then return false end
    -- a rejected assembly is usually a whole welded model (a building, a
    -- vehicle). Rejecting it once per part meant re-walking it for every
    -- sibling in the box on every scan; the parent records it instead, so the
    -- other 200 parts of that house cost one table lookup.
    local par = part.Parent
    if par then
        local parentSkip = machinerySkip[par]
        if parentSkip and now < parentSkip then return false end
    end

    local toPin = {part}
    -- non-recursive: recursive connected-part walks deep assemblies and was the
    -- expensive half of a scan that pinned hundreds of debris parts in one
    -- frame (freeze=1070 ms measured with AntiFling.perf)
    local okConn, connected = pcall(function() return part:GetConnectedParts(false) end)
    if okConn and connected then
        if #connected > CONFIG.FreezeMaxAssemblyParts then
            machinerySkip[part] = now + 2
            if par then machinerySkip[par] = now + 2 end
            return false
        end
        -- scalar min/max: the Vector3.new pair per connected part was two
        -- allocations per part per pin, and a rejected 40-part assembly made 80
        -- of them for nothing
        local mnx, mny, mnz = math.huge, math.huge, math.huge
        local mxx, mxy, mxz = -math.huge, -math.huge, -math.huge
        for _, cp in ipairs(connected) do
            local cpPos = cp.Position
            if cpPos.X < mnx then mnx = cpPos.X end
            if cpPos.Y < mny then mny = cpPos.Y end
            if cpPos.Z < mnz then mnz = cpPos.Z end
            if cpPos.X > mxx then mxx = cpPos.X end
            if cpPos.Y > mxy then mxy = cpPos.Y end
            if cpPos.Z > mxz then mxz = cpPos.Z end
            if cp ~= part then table.insert(toPin, cp) end
        end
        local dx, dy, dz = mxx - mnx, mxy - mny, mxz - mnz
        if math.sqrt(dx * dx + dy * dy + dz * dz) > CONFIG.FreezeMaxAssemblySpan then
            machinerySkip[part] = now + 2
            if par then machinerySkip[par] = now + 2 end
            return false
        end
    end

    local pinned = 0
    for _, cp in ipairs(toPin) do
        if cp.Parent and not frozenParts[cp] and not ghosted[cp] and not isCharDescendant(cp, charSet) then
            frozenParts[cp] = {cf = cp.CFrame, at = now, origAnchored = cp.Anchored}
            frozenCountNum = frozenCountNum + 1
            pinned = pinned + 1
            pcall(function()
                cp.Anchored = true
                cp.AssemblyLinearVelocity = Vector3.zero
                cp.AssemblyAngularVelocity = Vector3.zero
            end)
        end
    end
    if pinned > 0 then
        -- counted in stats(), deliberately not logged: pin/release cycles
        -- on ambient debris spam the console (user report)
        stats.freezes = stats.freezes + 1
        return true
    end
    return false
end

-- ============ SWARM / TPUA EVASION ============ --
-- Infinite Yield's tpua puts a BodyPosition (MaxForce=math.huge) on every
-- unanchored BasePart, aimed at the target's Head. In NDS Avalanche the snow
-- blocks then fly onto the target and hurt/kill through the server's
-- near/touch damage -- a local ghost or pin does not stop that damage tick.
-- This guard watches a wider box at low cost, predicts closest approach for
-- every unanchored part, arms the fast guard early, and when a cluster is on
-- a collision course it relocates the character to raycast-verified ground
-- outside the pile. BodyPosition holds the point captured when tpua ran, so
-- stepping off that point drops the avalanche on empty ground.
local swarmParams, swarmParamsChar, swarmFilterVersion = nil, nil, -1
local lastSwarmScan, lastDodgeAt = 0, 0
local swarmRecent = setmetatable({}, {__mode = "k"}) -- part -> last fast/incoming seen
local swarmLastPos = setmetatable({}, {__mode = "k"}) -- part -> {x,y,z,at} for displacement speed

local function incomingTo(part, myPos, myVel, horizon, minSpeed)
    local rv = part.AssemblyLinearVelocity - myVel
    local sp2 = rv:Dot(rv)
    if sp2 < 1 then return false, 0 end
    local sp = math.sqrt(sp2)
    if sp < minSpeed then return false, sp end
    local rel = part.Position - myPos
    local tCA = -rel:Dot(rv) / sp2
    if tCA < 0 or tCA > horizon then return false, sp end
    local closest = rel + rv * tCA
    local radius = part.Size.Magnitude * 0.5 + 4
    return closest.Magnitude <= radius, sp
end

local function emergencyDodge(myChar, myRoot, now, threatList)
    local hum = cached.hum
    if hum and hum.Sit then return false end
    if G.__FlashbackActive == true then return false end
    if (now - lastDodgeAt) < CONFIG.SwarmDodgeCooldown then return false end
    local rootPos = myRoot.Position

    -- prefer moving away from the incoming cloud; candidate ring covers the
    -- rest when the cloud surrounds the player or has no clear direction
    local cx, cz, n = 0, 0, 0
    if threatList then
        for i = 1, #threatList do
            local p = threatList[i]
            if p.Parent then
                local pp = p.Position
                cx = cx + pp.X
                cz = cz + pp.Z
                n = n + 1
            end
        end
    end
    local away
    if n > 0 then
        away = Vector3.new(rootPos.X - cx / n, 0, rootPos.Z - cz / n)
    else
        local bv = myRoot.AssemblyLinearVelocity
        away = Vector3.new(-bv.X, 0, -bv.Z)
    end
    if away.Magnitude < 1 then
        local look = myRoot.CFrame.LookVector
        away = Vector3.new(look.X, 0, look.Z)
    end
    if away.Magnitude < 0.01 then
        away = Vector3.new(1, 0, 0)
    else
        away = away.Unit
    end

    local rayParams = RaycastParams.new()
    rayParams.FilterType = Enum.RaycastFilterType.Exclude
    rayParams.FilterDescendantsInstances = {myChar}

    local function pathClear(dir, dist)
        local o = rootPos + Vector3.new(0, 1.5, 0)
        local remaining = dist
        for _ = 1, 6 do
            local hit = workspace:Raycast(o, dir * remaining, rayParams)
            if not hit then return true end
            local inst = hit.Instance
            if inst.Anchored or inst:IsA("Terrain") or underHumanoid(inst) then
                return false
            end
            local adv = (hit.Position - o):Dot(dir) + 0.5
            if adv < 0.5 then adv = 0.5 end
            remaining = remaining - adv
            if remaining <= 1 then return true end
            o = o + dir * adv
        end
        return true
    end

    local function probeGround(x, z, fromY)
        local o = Vector3.new(x, fromY + 12, z)
        local remaining = 140
        for _ = 1, 8 do
            local hit = workspace:Raycast(o, Vector3.new(0, -remaining, 0), rayParams)
            if not hit then return nil end
            local inst = hit.Instance
            if inst:IsA("Terrain") or inst.Anchored then
                if inst.Name == "WaterLevel" then return nil end
                -- only a floor-like top counts; a steep roof/wall edge is not
                -- a landing spot
                if hit.Normal.Y < 0.7 then return nil end
                return hit
            end
            local down = (o.Y - hit.Position.Y) + 0.2
            remaining = remaining - down
            if remaining <= 1 then return nil end
            o = Vector3.new(x, hit.Position.Y - 0.2, z)
        end
        return nil
    end

    -- a real foothold needs flat ground around the landing point, not a ledge
    local function hasFoothold(x, y, z)
        local ok = 0
        local offsets = {{5, 0}, {-5, 0}, {0, 5}, {0, -5}}
        for i = 1, 4 do
            local ox, oz = offsets[i][1], offsets[i][2]
            local h = workspace:Raycast(Vector3.new(x + ox, y + 6, z + oz),
                Vector3.new(0, -14, 0), rayParams)
            if h and h.Normal.Y >= 0.65 and math.abs(h.Position.Y - y) <= 3 then
                local inst = h.Instance
                if inst:IsA("Terrain") or inst.Anchored then
                    ok = ok + 1
                end
            end
        end
        return ok >= 3
    end

    local curGround = probeGround(rootPos.X, rootPos.Z, rootPos.Y)
    local bodyOffset = 3.5
    if curGround then
        local d = rootPos.Y - curGround.Position.Y
        if d >= 2.5 and d <= 9 then bodyOffset = d end
    end

    local overlapParams = OverlapParams.new()
    overlapParams.FilterType = Enum.RaycastFilterType.Exclude
    overlapParams.FilterDescendantsInstances = {myChar}
    overlapParams.MaxParts = 24

    local angles = {0, 30, -30, 60, -60, 90, -90, 120, -120, 150, -150, 180}
    local dists = {CONFIG.SwarmDodgeDistance, 65, 105, 50, 35, 130, 160}
    local chosen = nil
    for _, dist in ipairs(dists) do
        if not chosen then
            for _, deg in ipairs(angles) do
                local rad = math.rad(deg)
                local cs, sn = math.cos(rad), math.sin(rad)
                local dir = Vector3.new(away.X * cs - away.Z * sn, 0,
                    away.X * sn + away.Z * cs)
                if dir.Magnitude < 0.01 then
                    dir = Vector3.new(1, 0, 0)
                else
                    dir = dir.Unit
                end
                local tx = rootPos.X + dir.X * dist
                local tz = rootPos.Z + dir.Z * dist
                if pathClear(dir, dist) then
                    local gh = probeGround(tx, tz, rootPos.Y)
                    if gh and gh.Position.Y <= rootPos.Y + 15
                        and gh.Position.Y >= rootPos.Y - 55
                        and hasFoothold(tx, gh.Position.Y, tz) then
                        local dest = Vector3.new(tx, gh.Position.Y + bodyOffset + 0.5, tz)
                        local blocked = false
                        local okO, hits = pcall(function()
                            return workspace:GetPartBoundsInRadius(dest, 2, overlapParams)
                        end)
                        if okO and type(hits) == "table" then
                            for _, h in ipairs(hits) do
                                if h.Anchored or underHumanoid(h) then
                                    blocked = true
                                    break
                                end
                            end
                        end
                        -- do not land inside the incoming pile: a destination
                        -- near any current threat is no escape at all
                        if not blocked and threatList then
                            for ti = 1, #threatList do
                                local tp = threatList[ti]
                                if tp.Parent then
                                    local tpp = tp.Position
                                    local tdx, tdy, tdz = tpp.X - dest.X, tpp.Y - dest.Y, tpp.Z - dest.Z
                                    local margin = tp.Size.Magnitude * 0.5 + 12
                                    if tdx * tdx + tdy * tdy + tdz * tdz < margin * margin then
                                        blocked = true
                                        break
                                    end
                                end
                            end
                        end
                        if not blocked then
                            chosen = {pos = dest, dist = dist}
                        end
                    end
                end
                if chosen then break end
            end
        end
        if chosen then break end
    end
    if not chosen then
        stats.dodgeFails = stats.dodgeFails + 1
        return false
    end

    local oldCF = myRoot.CFrame
    myRoot.CFrame = CFrame.new(chosen.pos) * (oldCF - oldCF.Position)
    myRoot.AssemblyLinearVelocity = Vector3.zero
    myRoot.AssemblyAngularVelocity = Vector3.zero
    lastSafe = {cframe = myRoot.CFrame, vel = Vector3.zero, ang = Vector3.zero}
    prevVel = Vector3.zero
    prevJumpPos, prevJumpAt = chosen.pos, os.clock()
    jumpStreak = 0
    extStreakCount, extStreakAt = 0, 0
    extStreakCF, extStreakVel, extStreakAng = nil, nil, nil
    teleportHoldCF, teleportHoldUntil = nil, 0
    looseCachedParts, looseCachedAt, looseCachedPos = nil, 0, nil
    lastDodgeAt = now
    stats.lastDodgeAt = now
    stats.dodges = stats.dodges + 1
    if CONFIG.Verbose then
        print(string.format("[AntiFling] evade: moved %.0f studs off the incoming pile (%d threats)",
            chosen.dist, n))
    end
    return true
end

local function scanSwarm(myChar, myRoot)
    if not CONFIG.SwarmGuard or not CONFIG.Enabled then return end
    local now = os.clock()
    if (now - lastSwarmScan) < CONFIG.SwarmInterval then return end
    lastSwarmScan = now
    if not myRoot.Parent then return end
    if swarmParamsChar ~= myChar then
        swarmParamsChar = myChar
        swarmParams = OverlapParams.new()
        swarmParams.FilterType = Enum.RaycastFilterType.Exclude
        swarmParams.MaxParts = CONFIG.SwarmMaxParts
        swarmFilterVersion = -1
    end
    if swarmFilterVersion ~= queryFilterVersion then
        swarmFilterVersion = queryFilterVersion
        swarmParams.FilterDescendantsInstances = queryFilterChars
    end
    local range = CONFIG.SwarmRange
    local tQ = os.clock()
    local okQ, parts = pcall(function()
        return workspace:GetPartBoundsInBox(myRoot.CFrame,
            Vector3.new(range * 2, CONFIG.SwarmHeight * 2, range * 2), swarmParams)
    end)
    mark("swarmQuery", tQ)
    if not okQ or type(parts) ~= "table" then return end

    local tW = os.clock()
    local myPos = myRoot.Position
    local myVel = myRoot.AssemblyLinearVelocity
    local threats = {}
    local incoming, bigIncoming = 0, 0
    local closeRecent, closeBig = 0, 0
    local fastSeen = 0
    local aimed, aimedBig = 0, 0
    local myVelX, myVelY, myVelZ = myVel.X, myVel.Y, myVel.Z
    local myX, myY, myZ = myPos.X, myPos.Y, myPos.Z
    for _, part in ipairs(parts) do
        if part.Parent and not ghosted[part] then
            local pSize = part.Size.Magnitude
            local pos = part.Position
            local relx, rely, relz = pos.X - myX, pos.Y - myY, pos.Z - myZ
            local surface = math.sqrt(relx * relx + rely * rely + relz * relz) - pSize * 0.5
            -- displacement speed catches CFrame-driven followers whose
            -- AssemblyLinearVelocity property reads ~0
            local prev = swarmLastPos[part]
            local dispX, dispY, dispZ, dispSp = 0, 0, 0, 0
            if prev then
                local dt = now - prev.at
                if dt > 0.004 and dt < 1 then
                    dispX = (pos.X - prev.x) / dt
                    dispY = (pos.Y - prev.y) / dt
                    dispZ = (pos.Z - prev.z) / dt
                    dispSp = math.sqrt(dispX * dispX + dispY * dispY + dispZ * dispZ)
                    if dispSp > 4000 then
                        dispSp, dispX, dispY, dispZ = 0, 0, 0, 0
                    end
                end
                prev.x, prev.y, prev.z, prev.at = pos.X, pos.Y, pos.Z, now
            else
                swarmLastPos[part] = {x = pos.X, y = pos.Y, z = pos.Z, at = now}
            end
            local frozenPin = part.Anchored and frozenParts[part] ~= nil
            local minSp = pSize >= CONFIG.SwarmBigSize and CONFIG.SwarmBigMinSpeed
                or CONFIG.SwarmMinSpeed
            -- anchored map geometry is only interesting once something moved
            -- it (a CFrame-driven anchored block / contaminated map piece)
            if (not part.Anchored) or frozenPin or dispSp >= minSp then
                local lin = part.AssemblyLinearVelocity
                local sp = lin.Magnitude
                local effX, effY, effZ = lin.X, lin.Y, lin.Z
                if dispSp > sp then
                    effX, effY, effZ = dispX, dispY, dispZ
                    sp = dispSp
                end
                if sp >= minSp then
                    swarmRecent[part] = now
                end
                if sp >= CONFIG.FastThreatSpeed then
                    fastSeen = fastSeen + 1
                end
                local rvx, rvy, rvz = effX - myVelX, effY - myVelY, effZ - myVelZ
                local rv2 = rvx * rvx + rvy * rvy + rvz * rvz
                local isIn = false
                if rv2 >= 1 then
                    if rv2 >= minSp * minSp then
                        local tCA = -(relx * rvx + rely * rvy + relz * rvz) / rv2
                        if tCA >= 0 and tCA <= CONFIG.SwarmHorizon then
                            local cx = relx + rvx * tCA
                            local cy = rely + rvy * tCA
                            local cz = relz + rvz * tCA
                            local rad = pSize * 0.5 + 4
                            if cx * cx + cy * cy + cz * cz <= rad * rad then
                                isIn = true
                            end
                        end
                    end
                end
                if isIn then
                    incoming = incoming + 1
                    if pSize >= CONFIG.SwarmBigSize then bigIncoming = bigIncoming + 1 end
                    threats[#threats + 1] = part
                    swarmRecent[part] = now
                end
                local recentAt = swarmRecent[part]
                if recentAt and (now - recentAt) < 2 and surface < 6 then
                    closeRecent = closeRecent + 1
                    if pSize >= CONFIG.SwarmBigSize then closeBig = closeBig + 1 end
                end
                -- tpua signature: a BodyPosition whose goal sits on the
                -- character. BodyPosition drifts slowly near arrival, so
                -- speed prediction misses the final approach; the goal
                -- itself is the reliable tell and also catches retargeting.
                if pSize >= CONFIG.SwarmAimSize and surface < CONFIG.SwarmAimRange then
                    local bp = part:FindFirstChildWhichIsA("BodyPosition")
                    if bp and (bp.Position - myPos).Magnitude <= CONFIG.SwarmAimRadius then
                        aimed = aimed + 1
                        if pSize >= CONFIG.SwarmBigSize then aimedBig = aimedBig + 1 end
                        if not isIn then
                            threats[#threats + 1] = part
                            swarmRecent[part] = now
                        end
                    end
                end
            end
        end
    end
    mark("swarmWalk", tW)

    if fastSeen > 0 then
        if now >= fastAlertUntil then
            stats.fastAlerts = stats.fastAlerts + 1
            if CONFIG.Verbose then
                print(string.format("[AntiFling] fast-part guard ON (%d parts over %d studs/s) - storm stand-down suspended",
                    fastSeen, CONFIG.FastThreatSpeed))
            end
        end
        fastAlertUntil = math.max(fastAlertUntil, now + CONFIG.FastAlertHold)
    end

    if incoming >= CONFIG.SwarmMinParts or bigIncoming >= CONFIG.SwarmBigParts
        or closeRecent >= CONFIG.SwarmMinParts or closeBig >= 1
        or aimed >= CONFIG.SwarmMinParts or aimedBig >= 1 then
        emergencyDodge(myChar, myRoot, now, threats)
    end
end

local function scanLooseParts(myChar, myRoot)
    if not CONFIG.Enabled or not CONFIG.LoosePartGuard then return end
    local now = os.clock()

    -- restore parts that stopped being fast (or were destroyed) a while ago
    local expired = {}
    for part, rec in pairs(looseGhosted) do
        if not part.Parent then
            table.insert(expired, part)
        elseif (now - rec.lastSeen) > CONFIG.LooseGhostExpire then
            -- a part parked slow right against you is the setup for a yank
            -- the moment it restores: keep it ghosted while it stays close
            local okSd, sd = pcall(function()
                return (part.Position - myRoot.Position).Magnitude - part.Size.Magnitude * 0.5
            end)
            if okSd and sd < 6 then
                rec.lastSeen = now
            else
                table.insert(expired, part)
            end
        end
    end
    for _, part in ipairs(expired) do
        local rec = looseGhosted[part]
        if rec then looseGhostedNum = math.max(0, looseGhostedNum - 1) end
        looseGhosted[part] = nil
        if rec and part.Parent then
            pcall(writeCollide, part, rec.collide, rec.touch)
        end
    end

    if looseParamsChar ~= myChar then
        looseParamsChar = myChar
        looseParams = OverlapParams.new()
        looseParams.FilterType = Enum.RaycastFilterType.Exclude
        looseParams.MaxParts = 96 -- was 256, then 512. The query allocates the
                                  -- result table every scan and the box is walked
                                  -- in full; 96 fast moves cover everything that
                                  -- can reach you inside this box's 20-stud half
                                  -- width. Measured 96.7 ms per query at n=98 in
                                  -- an NDS house interior.
        looseFilterVersion = -1
    end
    if looseFilterVersion ~= queryFilterVersion then
        looseFilterVersion = queryFilterVersion
        looseParams.FilterDescendantsInstances = queryFilterChars
    end

    local looseParts
    -- Fast-attack guard: while a fast sighting is hot, widen the box so a
    -- ring part at ~1000 studs/s (30 studs between 0.03 s scans) is always
    -- seen at least two scans before it can reach the character. The normal
    -- 40x30x40 box is half-width 20 and could be crossed unseen between scans.
    local fastActive = now < fastAlertUntil
    -- cache is only trusted in calm air. The moment anything is armed or was
    -- fast last scan, every scan queries: a 200 stud/s part crosses this box
    -- in 0.1 s and a cached list would let it pass unseen.
    local calm = (now > armedUntil) and looseMaxSpeed < CONFIG.LooseArmSpeed
        and not fastActive
    local movedLoose = looseCachedPos and (myRoot.Position - looseCachedPos).Magnitude or math.huge
    if calm and looseCachedParts and not looseCacheWide and movedLoose < CONFIG.LooseQueryMove
        and (now - looseCachedAt) < CONFIG.LooseQueryRefresh then
        looseParts = looseCachedParts
    else
        local boxSize
        if fastActive then
            looseParams.MaxParts = CONFIG.FastGuardMaxParts
            boxSize = Vector3.new(CONFIG.FastGuardRange * 2, CONFIG.FastGuardHeight * 2,
                CONFIG.FastGuardRange * 2)
        else
            looseParams.MaxParts = 96
            boxSize = Vector3.new(40, 30, 40)
        end
        local tQuery = os.clock()
        local okQ, fresh = pcall(function()
            return workspace:GetPartBoundsInBox(myRoot.CFrame, boxSize, looseParams)
        end)
        mark("looseQuery", tQuery)
        if not okQ or type(fresh) ~= "table" then return end
        looseCachedParts, looseCachedAt = fresh, now
        looseCachedPos = myRoot.Position
        looseCacheWide = fastActive
        looseParts = fresh
    end

    local tWalk = os.clock()

    looseScanParts = #looseParts
    looseMaxSpeed = 0
    local dt = prevLooseScanAt and (now - prevLooseScanAt) or 0
    prevLooseScanAt = now

    -- storm pressure: unanchored parts in this box. A calm map reads a handful;
    -- a tornado or an earthquake aftermath reads dozens. Counted before the
    -- walk so parts the ghost table already holds still count. Also sample
    -- velocity here: a part at attack speed (Super Ring drives every
    -- unanchored part at ~1000) suspends storm's stand-down and re-arms the
    -- fast guard. Displacement speed is checked again in the walk below, so a
    -- CFrame-driven part whose velocity property reads low still triggers it.
    local unanchoredInBox, fastInBox = 0, 0
    local closeParts, closeBig, incomingInBox = 0, 0, 0
    local myPosBox = myRoot.Position
    local myVelBox = myRoot.AssemblyLinearVelocity
    for i = 1, #looseParts do
        local p = looseParts[i]
        -- ghosted parts include player rigs; a crowd of 20 standing still is
        -- 300 unanchored parts and must never read as a storm
        if p.Parent and not p.Anchored and not ghosted[p] then
            unanchoredInBox = unanchoredInBox + 1
            local pv = p.AssemblyLinearVelocity
            local sp2 = pv:Dot(pv)
            local pSize = p.Size.Magnitude
            local rel = p.Position - myPosBox
            local surface = rel.Magnitude - pSize * 0.5
            local minSp = pSize >= CONFIG.SwarmBigSize and CONFIG.SwarmBigMinSpeed
                or CONFIG.LooseArmSpeed
            if sp2 >= minSp * minSp then
                swarmRecent[p] = now
            end
            local recentAt = swarmRecent[p]
            if surface < 6 and (sp2 >= minSp * minSp
                or (recentAt and (now - recentAt) < 2)) then
                closeParts = closeParts + 1
                if pSize >= CONFIG.SwarmBigSize then closeBig = closeBig + 1 end
            end
            if pSize >= 0.1 and incomingTo(p, myPosBox, myVelBox, 0.25, minSp) then
                incomingInBox = incomingInBox + 1
            end
            if sp2 >= CONFIG.FastThreatSpeed * CONFIG.FastThreatSpeed then
                fastInBox = fastInBox + 1
            end
        end
    end
    looseFastParts = fastInBox
    if fastInBox > 0 then
        if now >= fastAlertUntil then
            stats.fastAlerts = stats.fastAlerts + 1
            if CONFIG.Verbose then
                print(string.format("[AntiFling] fast-part guard ON (%d parts over %d studs/s) - storm stand-down suspended",
                    fastInBox, CONFIG.FastThreatSpeed))
            end
        end
        fastAlertUntil = now + CONFIG.FastAlertHold
    end
    updateStorm(unanchoredInBox, now)

    -- fallback for an incoming cluster that crossed the wide swarm box between
    -- two samples (or arrived already stopped from BodyPosition): if parts are
    -- on top of the character, leave before the next server damage tick
    if incomingInBox >= CONFIG.SwarmMinParts
        or closeParts >= CONFIG.SwarmMinParts or closeBig >= 1 then
        if emergencyDodge(myChar, myRoot, now, nil) then
            return
        end
    end

    -- forget parts not seen for a while, so a reappearing part's first
    -- displacement reads as new instead of a stale teleport spike
    -- (throttled to 1Hz: the table holds every part that ever entered the
    -- box, sweeping it 33x/s was a real cost in debris fields)
    if (now - lastStaleSweep) > 1 then
        lastStaleSweep = now
        local stale = {}
        for part, rec in pairs(lastPartCF) do
            if (now - rec.at) > 2 then table.insert(stale, part) end
        end
        for _, part in ipairs(stale) do
            local rec = lastPartCF[part]
            lastPartCF[part] = nil
            if rec and #cfPool < 512 then table.insert(cfPool, rec) end
        end
    end

    local myPos = myRoot.Position
    local charSet = buildCharSet()
    -- pin budget: unlimited in normal air (existing fast path), bounded while
    -- storm's decayed claim is being held off by a fast attack so one wide
    -- scan cannot call GetConnectedParts on two hundred parts
    local pinBudget = (stormActive or now < fastAlertUntil) and CONFIG.FreezePinsPerScan or math.huge
    local pinsPinned = 0
    for _, part in ipairs(looseParts) do
        -- anchored parts cannot be flung: no physics, no assembly to drag you.
        -- Walking them was the bulk of this scan in a built-up map, where most
        -- of the box is static geometry (16.7 ms of CPU at 20-33 Hz measured).
        if part.Parent and not part.Anchored and not ghosted[part] then
            -- contact velocity at your position: linear part velocity plus the
            -- surface sweep from assembly spin, omega x (you - part centre).
            -- The box query already proves proximity by overlap, so no centre
            -- distance gate: big ring/map parts have centres far away while
            -- their surfaces are sweeping straight through you.
            local offset = myPos - part.Position
            local linVel = part.AssemblyLinearVelocity
            local linMag = linVel.Magnitude
            local angVel = Vector3.zero
            local contactSpeed = linMag
            if linMag < 150 then
                -- angular read only matters when linear alone is under the
                -- ghost thresholds (spin-in-place cases); fast movers are
                -- already decided by linMag/propSpin floors below
                angVel = part.AssemblyAngularVelocity
                contactSpeed = (linVel + angVel:Cross(offset)).Magnitude
            end
            -- spin lever: a ring centred on you has offset ~0, but its rim
            -- still sweeps through you, so the lever never drops below a
            -- quarter of the part's diagonal
            local lever = math.max(offset.Magnitude, part.Size.Magnitude * 0.35)
            local propSpinSpeed = linVel.Magnitude + angVel.Magnitude * lever
            -- displacement speed from the previous scan: linear travel plus
            -- the rotation delta, so CFrame-spun parts (static position,
            -- velocity properties reading ~0) still register their rim speed
            local dispSpeed = 0
            local dispLinVel = Vector3.zero
            local curCF = part.CFrame
            local prev = lastPartCF[part]
            if prev and dt > 0 then
                local deltaPos = curCF.Position - prev.cf.Position
                -- a jump this large in one scan is a replication/streaming
                -- teleport, not physical travel: resync with no reading
                -- (network-owned parts rubber-band like this routinely)
                if deltaPos.Magnitude <= 120 then
                    linDispVel = deltaPos / dt
                    -- rotation delta without the old pcall+ToAxisAngle dance.
                    -- That path allocated a closure, a pcall frame and three
                    -- CFrame products for EVERY part on EVERY scan -- at 33
                    -- scans/s over a few hundred debris parts it was 6k+
                    -- objects a second, and the resulting GC sweep was the
                    -- 100-500 ms freeze the user reported. The angle between
                    -- look vectors is the same quantity to the precision this
                    -- threshold needs, with no allocation at all.
                    local angRate = 0
                    local ax = Vector3.zero
                    if curCF.Rotation ~= prev.cf.Rotation then
                        local cl, pl = curCF.LookVector, prev.cf.LookVector
                        angRate = math.acos(math.clamp(cl:Dot(pl), -1, 1)) / dt
                        ax = cl:Cross(pl)
                        local am = ax.Magnitude
                        if am > 1e-4 then ax = ax / am else ax = Vector3.zero end
                    end
                    local dispAtVictim = (linDispVel + ax:Cross(offset) * angRate).Magnitude
                    local dispSpin = linDispVel.Magnitude + angRate * lever
                    dispSpeed = math.min(math.max(dispAtVictim, dispSpin), 4000)
                end
            end
            -- record reuse: a fresh {cf=, at=} per part per scan was 33 table
            -- allocations a second per part in range (hundreds of parts in a
            -- debris field), and the resulting GC sweep was a visible hitch
            if prev then
                prev.cf = curCF
                prev.at = now
            else
                local rec = table.remove(cfPool)
                if rec then
                    rec.cf, rec.at = curCF, now
                else
                    rec = {cf = curCF, at = now}
                end
                lastPartCF[part] = rec
            end
            local speed = math.max(contactSpeed, propSpinSpeed, dispSpeed)
            if speed > looseMaxSpeed then looseMaxSpeed = speed end
            if speed >= CONFIG.FastThreatSpeed and now >= fastAlertUntil then
                fastAlertUntil = now + CONFIG.FastAlertHold
                stats.fastAlerts = stats.fastAlerts + 1
            elseif speed >= CONFIG.FastThreatSpeed then
                fastAlertUntil = math.max(fastAlertUntil, now + CONFIG.FastAlertHold)
            end
            local surfaceDist = offset.Magnitude - part.Size.Magnitude * 0.5

            if speed > CONFIG.LooseArmSpeed then
                armedUntil = math.max(armedUntil, now + CONFIG.ArmedDuration)
            end
            -- big disaster parts (snowballs, volcano boxes, debris slabs)
            -- damage on contact well below the normal ghost speed, so their
            -- close threshold drops: ghost before the surface ever touches
            local closeSpeed = CONFIG.LooseCloseGhostSpeed
            local closeDist = CONFIG.LooseCloseGhostDistance
            if part.Size.Magnitude > CONFIG.LooseBigPartSize then
                closeSpeed = CONFIG.LooseBigCloseGhostSpeed
                closeDist = CONFIG.LooseBigCloseDistance
            end
            if surfaceDist < CONFIG.LooseImminentDistance then
                closeSpeed = math.min(closeSpeed, CONFIG.LooseImminentGhostSpeed)
            end
            local shouldGhost = speed > CONFIG.LooseGhostSpeed
                or (speed > closeSpeed
                    and surfaceDist < closeDist)
            if shouldGhost then
                local rec = looseGhosted[part]
                if not rec then
                    rec = {collide = part.CanCollide, touch = part.CanTouch, lastSeen = now}
                    looseGhosted[part] = rec
                    looseGhostedNum = looseGhostedNum + 1
                end
                rec.lastSeen = now
                -- only write on transition. A tornado leaves this branch true
                -- for every part in the box on every scan, and each write
                -- rebuilds that part's collision in the engine: 96 parts x 2
                -- writes x 10 scans/s was thousands of rebuilds a second for
                -- a state that was already false.
                if part.CanCollide or part.CanTouch then
                    pcall(writeNoCollide, part)
                end
            end

            -- freeze-pin fast path: unanchored parts near YOU pin at loose
            -- scan cadence (0.03s) -- at 200 stud/s the wide 0.15s scan lets
            -- them travel 30 studs first. freezeScan covers friends at range.
            -- Tornado-class speeds (1000) cross even the freeze radius
            -- between scans, so fast parts headed at you pin predictively
            -- at box edge (closest-approach check on their velocity path).
            -- Storm's stand-down only blocks pins for slow debris; a fast
            -- sighting keeps pinning on, bounded per scan.
            if CONFIG.FreezeEnabled and not part.Anchored and not frozenParts[part] then
                if offset.Magnitude < CONFIG.FreezeRadius then
                    -- only pin something actually moving: a stationary prop
                    -- cannot reach you, and pinning every unanchored part in
                    -- the box was 27 pins in 12 s of a calm map
                    if speed >= CONFIG.LooseArmSpeed then
                        if pinsPinned < pinBudget then
                            if tryPinPart(part, now, charSet) then pinsPinned = pinsPinned + 1 end
                        end
                    end
                elseif speed > 300 then
                    local pv = dispLinVel.Magnitude > linVel.Magnitude and dispLinVel or linVel
                    local pvH = Vector3.new(pv.X, 0, pv.Z)
                    if pvH.Magnitude > 300 then
                        local toMe = Vector3.new(myPos.X - part.Position.X, 0, myPos.Z - part.Position.Z)
                        local tCA = math.clamp(toMe:Dot(pvH) / pvH:Dot(pvH), 0, 0.5)
                        local closest = part.Position + pv * tCA
                        local missH = (Vector3.new(closest.X, 0, closest.Z) - Vector3.new(myPos.X, 0, myPos.Z)).Magnitude
                        local missV = math.abs(closest.Y - myPos.Y)
                        if missH < part.Size.Magnitude * 0.5 + 8
                            and missV < part.Size.Magnitude * 0.5 + 12 then
                            if pinsPinned < pinBudget then
                                if tryPinPart(part, now, charSet) then pinsPinned = pinsPinned + 1 end
                            end
                        end
                    end
                end
            end
        end
    end
    mark("looseWalk", tWalk)
end

-- ============ FREEZE-PIN (separate wide scan) ============
-- Every unanchored part within FreezeRadius of ANY player (you or friends
-- near you) is anchored locally and its pose held every heartbeat against
-- replication drift. Character parts are NEVER pinned (verified bug: new
-- spawns were caught before the ghost sweep and frozen locally). Anchored
-- map geometry is never touched. Release: owner moves the part far away
-- for real (drifted pose far from every player past FreezeMaxHold), or
-- toggle-off/shutdown. Local-only by necessity: only a part's network
-- owner can replicate a freeze other players can see.
local freezeParams = nil
-- displacement-keyed result cache: the wide box is the most expensive query in
-- this script, and the room around you changes far more slowly than the scan
-- cadence assumed
local freezeCachedParts, freezeCachedAt, freezeCachedPos = nil, 0, nil

local function holdFrozenParts(myRoot)
    if not CONFIG.FreezeEnabled or not next(frozenParts) then return end
    local now = os.clock()
    if stormActive and now >= fastAlertUntil then return end
    local roots = {}
    if myRoot then table.insert(roots, myRoot.Position) end
    for _, p in ipairs(Players:GetPlayers()) do
        if p ~= player and p.Character then
            local r = p.Character:FindFirstChild("HumanoidRootPart")
            if r then table.insert(roots, r.Position) end
        end
    end
    local expired = {}
    for part, rec in pairs(frozenParts) do
        if not part.Parent then
            table.insert(expired, part)
        elseif part.Parent:IsA("Model") and part.Parent:FindFirstChildOfClass("Humanoid") then
            -- cheap form of underHumanoid: a rig part's parent IS the
            -- character model, so one IsA short-circuits workspace and every
            -- folder before the engine call. This runs 10x a second over the
            -- whole registry; the full ancestor walk belongs at insert time.
            pcall(function() part.Anchored = rec.origAnchored end)
            table.insert(expired, part)
        else
            -- drift detection used to read part.CFrame and FuzzyEq it (a fresh
            -- CFrame userdata plus a CFrame dot per part per heartbeat). The
            -- only drift that matters is someone un-anchoring or moving the
            -- part we already hold: a single Anchored read answers that, with
            -- no allocation. FreezeMaxHold still bounds how long we keep it.
            local drifted = not part.Anchored
            local expiredHold = (now - rec.at) > CONFIG.FreezeMaxHold - 0.05
            if expiredHold then
                -- roots distance loop is only needed when a hold is about to
                -- lapse. Running it for all 400 parts ten times a second was
                -- 4000 Vector3 subtractions and Magnitudes a second for nothing.
                local far = true
                if #roots > 0 then
                    for _, rp in ipairs(roots) do
                        if (part.Position - rp).Magnitude < CONFIG.FreezeRadius + 12 then
                            far = false
                            break
                        end
                    end
                end
                if far then
                    pcall(function() part.Anchored = rec.origAnchored end)
                    table.insert(expired, part)
                else
                    rec.at = now -- still pinned near someone: extend the hold
                    if drifted then
                        pcall(function() part.Anchored = true end)
                    end
                end
            elseif drifted then
                pcall(function()
                    part.Anchored = true
                    part.CFrame = rec.cf
                end)
            end
        end
    end
    for _, part in ipairs(expired) do frozenParts[part] = nil end
    frozenCountNum = math.max(0, frozenCountNum - #expired)
end

local function freezeScan(myChar, myRoot)
    if not CONFIG.Enabled or not CONFIG.FreezeEnabled then return end
    local now = os.clock()
    if stormActive and now >= fastAlertUntil then return end
    if not freezeParams then
        freezeParams = OverlapParams.new()
        freezeParams.FilterType = Enum.RaycastFilterType.Exclude
        freezeParams.MaxParts = 160 -- was 600, then 300. Every returned part is
                                    -- walked, and the query itself measured
                                    -- 133 ms at 300 in an NDS house interior.
        freezeFilterVersion = -1
    end
    -- Displacement-keyed cache: the box of parts around you does not change
    -- between frames while you stand in a house, so re-querying 5.5 times a
    -- second was pure waste. The list is reused until you move or the refresh
    -- elapses; the pin walk below still runs every scan, so anything new is
    -- caught on the next full query.
    local moved = freezeCachedPos and (myRoot.Position - freezeCachedPos).Magnitude or math.huge
    local parts
    local calmFreeze = (now > armedUntil) and looseMaxSpeed < CONFIG.LooseArmSpeed
    if calmFreeze and freezeCachedParts and moved < CONFIG.FreezeQueryMove
        and (now - freezeCachedAt) < CONFIG.FreezeQueryRefresh then
        parts = freezeCachedParts
    else
        if freezeFilterVersion ~= queryFilterVersion then
            freezeFilterVersion = queryFilterVersion
            freezeParams.FilterDescendantsInstances = queryFilterChars
        end
        freezeParams.MaxParts = 160
        local tQuery = os.clock()
        local ok, fresh = pcall(function()
            return workspace:GetPartBoundsInBox(myRoot.CFrame, Vector3.new(CONFIG.FreezeRadius * 2, 70, CONFIG.FreezeRadius * 2), freezeParams)
        end)
        mark("freezeQuery", tQuery)
        if not ok or type(fresh) ~= "table" then return end
        freezeCachedParts, freezeCachedAt = fresh, now
        freezeCachedPos = myRoot.Position
        parts = fresh
        freezeBoxParts = #fresh
    end
    local tWalk = os.clock()

    local charSet, roots = {}, {}
    for _, p in ipairs(Players:GetPlayers()) do
        local c = p.Character
        if c then
            charSet[c] = true
            local r = c:FindFirstChild("HumanoidRootPart")
            if r then table.insert(roots, r.Position) end
        end
    end
    local function isCharPart(part)
        local anc = part.Parent
        while anc do
            if charSet[anc] then return true end
            if anc:IsA("Model") and anc:FindFirstChildOfClass("Humanoid") then return true end
            anc = anc.Parent
        end
        return false
    end

    local frozenCount = frozenCountNum
    -- squared distances: this loop ran Vector3 subtraction plus a square root
    -- per part per root at 4 Hz over a full box, which in a debris field was
    -- tens of thousands of vector temporaries a second
    local fr2 = CONFIG.FreezeRadius * CONFIG.FreezeRadius
    local myPos = myRoot.Position
    local pinnedNow = 0 -- per-scan pin budget: pinning is the expensive half

    for _, part in ipairs(parts) do
        if pinnedNow >= CONFIG.FreezePinsPerScan then break end
        if part.Parent and not part.Anchored and not frozenParts[part] and not ghosted[part]
            and frozenCount < CONFIG.FreezeMaxParts and not isCharPart(part) then
            local pp = part.Position
            local dx, dy, dz = pp.X - myPos.X, pp.Y - myPos.Y, pp.Z - myPos.Z
            local nearPlayer = (dx * dx + dy * dy + dz * dz) < fr2
            if not nearPlayer then
                for _, rp in ipairs(roots) do
                    dx, dy, dz = pp.X - rp.X, pp.Y - rp.Y, pp.Z - rp.Z
                    if (dx * dx + dy * dy + dz * dz) < fr2 then
                        nearPlayer = true
                        break
                    end
                end
            end
            if nearPlayer then
                -- speed gate: a stationary or slow prop cannot reach anyone,
                -- and pinning it was the bulk of this walk in a calm map
                local pvMag = part.AssemblyLinearVelocity.Magnitude
                if pvMag < CONFIG.LooseArmSpeed then
                    pvMag = pvMag + part.AssemblyAngularVelocity.Magnitude * CONFIG.AngularRadiusFactor
                end
                if pvMag >= CONFIG.LooseArmSpeed and tryPinPart(part, now, charSet) then
                    frozenCount = frozenCountNum
                    pinnedNow = pinnedNow + 1
                end
            end
        end
    end
    mark("freezeWalk", tWalk)
end

local function getLocal()
    local char = player.Character
    if char ~= cached.char then
        cached.char = char
        cached.hum = char and char:FindFirstChildOfClass("Humanoid")
        cached.root = char and char:FindFirstChild("HumanoidRootPart")
        lastSafe = nil
        prevVel = nil
        armedUntil = 0
        suspectNearUntil = 0
        prevJumpPos, prevJumpAt = nil, nil
        jumpStreak = 0
        extremeSince = 0
        lastExtremeAt = 0
        selfMoveUntil = 0
        teleportHoldCF, teleportHoldUntil = nil, 0
        extStreakCount, extStreakAt = 0, 0
        extStreakCF, extStreakVel, extStreakAng = nil, nil, nil
    end
    if not cached.root and char then
        cached.hum = char:FindFirstChildOfClass("Humanoid")
        cached.root = char:FindFirstChild("HumanoidRootPart")
    end
    return cached.char, cached.hum, cached.root
end

local function surfaceSpeed(part)
    local vel = part.AssemblyLinearVelocity.Magnitude
    local ang = part.AssemblyAngularVelocity.Magnitude
    return vel + ang * CONFIG.AngularRadiusFactor
end

-- player roots cached at 2Hz: FindFirstChild per player per heartbeat was
-- a top frame cost in crowded servers; roots barely move between refreshes
local cachedPlayerRoots = {}
local lastRootsRefresh = 0

local function refreshPlayerRoots()
    local now = os.clock()
    if (now - lastRootsRefresh) < 0.5 then return end
    lastRootsRefresh = now
    local list = {}
    local chars = {}
    for _, p in ipairs(Players:GetPlayers()) do
        if p.Character then
            table.insert(chars, p.Character)
            if p ~= player then
                local r = p.Character:FindFirstChild("HumanoidRootPart")
                if r then table.insert(list, {player = p, root = r}) end
            end
        end
    end
    cachedPlayerRoots = list
    queryFilterChars = chars
    queryFilterVersion = queryFilterVersion + 1
end

local ARMED_INTERVAL = 0.1 -- arming lasts ArmedDuration (1.2 s), so 100 ms of
                          -- lag on the trigger costs nothing; this ran every
                          -- frame and re-read every nearby root's CFrame
local lastArmedAt = 0

local function updateArmed(myRoot)
    local now = os.clock()
    if (now - lastArmedAt) < ARMED_INTERVAL then return end
    lastArmedAt = now
    refreshPlayerRoots()
    local myPos = myRoot.Position
    for _, entry in ipairs(cachedPlayerRoots) do
        local other = entry.player
        local oRoot = entry.root
        if oRoot and oRoot.Parent then
                local dist = (oRoot.Position - myPos).Magnitude
                if dist < CONFIG.DetectRadius then
                    suspectNearUntil = math.max(suspectNearUntil, os.clock() + 0.5)
                end
                if dist < CONFIG.DetectRadius then
                    -- CFrame-driven characters read ~0 velocity on your
                    -- client (network ownership): root displacement between
                    -- heartbeats is the ground truth, same as loose parts
                    local surf = surfaceSpeed(oRoot)
                    local fNow = os.clock()
                    local fPrev = lastForeignRootCF[other]
                    local fCF = oRoot.CFrame
                    if fPrev and (fNow - fPrev.at) > 0.001 and (fNow - fPrev.at) < 0.5 then
                        local fdt = fNow - fPrev.at
                        local fLin = (fCF.Position - fPrev.cf.Position).Magnitude / fdt
                        if fLin <= 3000 then
                            local fAng = 0
                            if fCF.Rotation ~= fPrev.cf.Rotation then
                                local cl, pl = fCF.LookVector, fPrev.cf.LookVector
                                fAng = math.acos(math.clamp(cl:Dot(pl), -1, 1)) / fdt
                            end
                            surf = math.max(surf, fLin + fAng * CONFIG.AngularRadiusFactor)
                        end
                    end
                    if fPrev then
                        fPrev.cf, fPrev.at = fCF, fNow
                    else
                        lastForeignRootCF[other] = {cf = fCF, at = fNow}
                    end
                    local arms = surf > CONFIG.ForeignSpeedThreshold
                        or (dist < CONFIG.ContactRadius and surf > CONFIG.ContactSpeedThreshold)
                    if arms then
                        armedUntil = math.max(armedUntil, os.clock() + CONFIG.ArmedDuration)
                    elseif dist < CONFIG.ContactRadius + 4 then
                        -- only worth walking limbs when they can plausibly
                        -- reach you: GetChildren allocated a table per player
                        -- per frame for everyone in the server. Re-check the
                        -- live character: the 2 Hz root cache can outlive a
                        -- death/respawn, leaving other.Character nil here.
                        local otherChar = other.Character
                        if otherChar and oRoot:IsDescendantOf(otherChar) then
                            for _, part in ipairs(otherChar:GetChildren()) do
                                if part:IsA("BasePart") and part ~= oRoot and part.Parent then
                                    if (part.Position - myPos).Magnitude < CONFIG.ContactRadius + 4 then
                                        if surfaceSpeed(part) > CONFIG.ForeignLimbSpeedThreshold then
                                            armedUntil = math.max(armedUntil, os.clock() + CONFIG.ArmedDuration)
                                            break
                                        end
                                    end
                                end
                            end
                        end
                    end
                end
            end
    end
end

-- Escape-menu clipping shield. Roblox parks a full-screen TextButton named
-- "Modal" inside CoreGui.SettingsShield; when it is left visible, every mouse
-- button is eaten before the game sees it -- left and right click both dead
-- while the cursor still moves and the keyboard still works. Seen live with
-- GuiService.MenuIsOpen = false, so the menu itself was not open.
local lastShieldCheck = 0
local function hideSettingsShield()
    if not CONFIG.HideSettingsShield then return end
    local cg = G.CoreGui or game:GetService("CoreGui")
    local shield = cg:FindFirstChild("SettingsShield")
    if not shield then return end
    local modal = shield:FindFirstChild("Modal")
    if modal and modal:IsA("TextButton") and modal.Visible then
        pcall(function() modal.Visible = false end)
        if not modal.Visible then
            stats.shieldHidden = stats.shieldHidden + 1
        end
    end
end

local function clampVelocity(vel, capH, capU, capD)
    local horiz = Vector3.new(vel.X, 0, vel.Z)
    local mag = horiz.Magnitude
    if mag > capH and mag > 0 then
        horiz = horiz.Unit * capH
    end
    return Vector3.new(horiz.X, math.clamp(vel.Y, -capD, capU), horiz.Z)
end

local function clampAngular(ang, cap)
    local mag = ang.Magnitude
    if mag > cap and mag > 0 then
        return ang.Unit * cap
    end
    return ang
end

local function onHeartbeat()
    if not Runtime.alive or not CONFIG.Enabled then return end

    if CONFIG.GhostPlayers then
        local nowG = os.clock()
        if (nowG - lastGhostSweep) >= CONFIG.GhostSweepInterval then
            lastGhostSweep = nowG
            local t = os.clock()
            sweepGhostPlayers()
            mark("ghostSweep", t)
        end
        -- bounded apply: 60 property pairs a frame measured 55.6 ms on this
        -- laptop (each CanCollide/CanTouch write rebuilds the part's collision),
        -- so the per-frame budget is 12
        local td = os.clock()
        drainGhostQueue(12)
        mark("ghostDrain", td)
    end

    if (os.clock() - lastBodyRelease) >= 2 then
        lastBodyRelease = os.clock()
        local tb = os.clock()
        releaseStuckBodies()
        mark("release", tb)
    end

    if (os.clock() - lastShieldCheck) >= 1 then
        lastShieldCheck = os.clock()
        hideSettingsShield()
    end

    local myChar, hum, root = getLocal()
    if not root or not root.Parent or not hum or hum.Health <= 0 then
        lastSafe = nil
        prevVel = nil
        armedUntil = 0
        return
    end
    -- seated handling lives below the scan/jump guard now, so ghosting,
    -- dodging, and weld-displacement protection apply while seated too

    -- Re-anchor window after a blocked teleport. Fling scripts retry in a loop,
    -- so sitting still for 0.4 s beats losing the exchange and being thrown 400
    -- studs again. Only a LARGE displacement is corrected: walking normally
    -- during the window is left alone.
    if teleportHoldUntil > 0 then
        if os.clock() < teleportHoldUntil and teleportHoldCF then
            if (root.Position - teleportHoldCF.Position).Magnitude > 8 then
                root.CFrame = teleportHoldCF
                root.AssemblyLinearVelocity = Vector3.zero
                root.AssemblyAngularVelocity = Vector3.zero
                stats.blocks = stats.blocks + 1
                stats.lastBlockKind = "teleport-hold"
                prevJumpPos, prevJumpAt = teleportHoldCF.Position, os.clock()
            end
        else
            teleportHoldUntil, teleportHoldCF = 0, nil
        end
    end

    if CONFIG.GhostPlayers and (os.clock() - lastCloseGhost) >= 0.2 then
        lastCloseGhost = os.clock()
        local tc = os.clock()
        reassertCloseGhosts(root.Position)
        mark("closeGhost", tc)
    end

    if CONFIG.FreezeEnabled then
        -- 2 Hz instead of every frame: sethiddenproperty is an executor call
        -- that crosses into the client's protected layer, and the radius takes
        -- seconds to decay -- reasserting it 60x a second was pure waste
        local nowSim = os.clock()
        if (nowSim - lastSimClaim) >= 0.5 then
            lastSimClaim = nowSim
            -- storm's reduced radius is only for slow debris; a fast attack
            -- gets the full claim radius. Always re-point focus at the live
            -- root too: the storm branch used to skip applySimClaim and left
            -- ReplicationFocus on a dead character's root after a respawn.
            if stormActive and nowSim >= fastAlertUntil then
                applySimClaim(root, CONFIG.StormSimRadius)
            else
                applySimClaim(root, CONFIG.SimClaimRadius)
            end
        end
    end
    local ta = os.clock()
    updateArmed(root)
    mark("armed", ta)
    if CONFIG.SwarmGuard and not hum.Sit and G.__FlashbackActive ~= true then
        local ts = os.clock()
        scanSwarm(myChar, root)
        mark("swarm", ts)
    end
    if CONFIG.LoosePartGuard then
        -- adaptive cadence: 33 Hz is right when there is air around you, but
        -- in a debris storm the box returns hundreds of parts and that cadence
        -- becomes the frame cost. Backed off one step per size tier. The fast
        -- guard overrides the backoff: ring parts at ~1000 studs/s cannot wait
        -- 0.08 s between scans.
        local looseInterval = CONFIG.LooseScanInterval
        if os.clock() < fastAlertUntil then
            looseInterval = CONFIG.LooseScanInterval
        elseif stormActive then
            looseInterval = CONFIG.StormLooseInterval
        elseif looseScanParts > 72 then
            looseInterval = 0.06
        elseif looseScanParts > 40 then
            looseInterval = 0.045
        end
        if (os.clock() - lastLooseScan) >= looseInterval then
            lastLooseScan = os.clock()
            local tl = os.clock()
            scanLooseParts(myChar, root)
            mark("loose", tl)
        end
    end
    if CONFIG.FreezeEnabled then
        local fastNow = os.clock() < fastAlertUntil
        if stormActive and not fastNow then
            -- shed pins left over from before the storm, bounded so the
            -- restore itself does not become the hitch
            if frozenCountNum > 0 then
                local tr = os.clock()
                releaseFrozenBatch(40)
                mark("hold", tr)
            end
        else
            if (os.clock() - lastFreezeScan) >= CONFIG.FreezeScanInterval then
                lastFreezeScan = os.clock()
                local tf = os.clock()
                freezeScan(myChar, root)
                mark("freeze", tf)
            end
            if (os.clock() - lastHoldAt) >= 0.1 then
                lastHoldAt = os.clock()
                local th = os.clock()
                holdFrozenParts(root)
                mark("hold", th)
            end
        end
    end
    local armed = os.clock() <= armedUntil

    local vel = root.AssemblyLinearVelocity
    local ang = root.AssemblyAngularVelocity
    local horizSpeed = Vector3.new(vel.X, 0, vel.Z).Magnitude
    local angSpeed = ang.Magnitude
    -- only speed *gains* count: landing/gravity braking is a huge velocity
    -- drop in one frame and must never read as a fling spike
    local speedGain = prevVel and (vel.Magnitude - prevVel.Magnitude) or 0

    -- sustained-self-speed exemption (Flashback coexistence): velocity
    -- over the caps held steady past SelfSpeedExemptAfter is your own
    -- movement script, not a fling impulse. Spikes block instantly; the
    -- exemption falls away the moment velocity drops under the caps.
    do
        local capH = hum.Sit and CONFIG.SeatedMaxHorizontalSpeed or CONFIG.MaxHorizontalSpeed
        local capU = hum.Sit and CONFIG.SeatedMaxUpSpeed or CONFIG.MaxUpSpeed
        local capD = hum.Sit and CONFIG.SeatedMaxDownSpeed or CONFIG.MaxDownSpeed
        if horizSpeed > capH or vel.Y > capU or vel.Y < -capD then
            local nowX = os.clock()
            if extremeSince == 0 then extremeSince = nowX end
            lastExtremeAt = nowX
            if CONFIG.SelfSpeedExempt and (nowX - extremeSince) > CONFIG.SelfSpeedExemptAfter then
                -- Off by default. When on, the exemption used to be granted to
                -- any speed held over the caps for half a second, which is
                -- exactly what a successful fling looks like once it has you:
                -- the spike fires, the speed persists, and half a second later
                -- the guard stood itself down and let the rest of the throw
                -- through. It also gated on `G.__FlashbackActive ~= nil`, which
                -- is true for `false` -- every client without Flashback passed
                -- it. Now: opt-in, Flashback installed and idle (not false),
                -- and the last two frames must agree within 15%.
                local curMag = vel.Magnitude
                local prevMag = prevVel and prevVel.Magnitude or 0
                if CONFIG.SelfSpeedExempt and G.__FlashbackActive == false and prevMag > 0
                    and math.abs(curMag - prevMag) <= curMag * 0.15 then
                    selfMoveUntil = nowX + CONFIG.SelfSpeedExemptAfter
                end
            end
        elseif (os.clock() - lastExtremeAt) > 0.15 then
            -- span gaps from our own rollbacks zeroing velocity between
            -- movement-script injections; only a real quiet spell resets
            extremeSince = 0
        end
    end

    -- Flashback rewind in progress: its CFrame playback (and velocity
    -- kicks) look exactly like weld displacement / spikes -- stand the
    -- velocity tiers and jump guard down while C is held. Ghosting and
    -- freeze-pin stay on; they never move the player.
    local flashbackOn = G.__FlashbackActive == true

    local function noteBlock(kind)
        stats.blocks = stats.blocks + 1
        stats.lastBlockAt = os.clock()
        stats.lastBlockKind = kind
        stats.lastBlockVel = vel
        if CONFIG.Verbose and (os.clock() - stats.lastWarnAt) > 1 then
            stats.lastWarnAt = os.clock()
            warn(string.format("[AntiFling] blocked %s spike vel=%s armed=%s blocks=%d",
                kind, tostring(vel), tostring(armed), stats.blocks))
        end
    end

    -- why the last spike was allowed through. Without this the stats say
    -- "blocks=0" and nothing else, which is what made the last three rounds of
    -- this take a live recorder to diagnose.
    local function noteReject(why)
        stats.lastReject = why
    end

    -- CFrame/weld displacement guard: your position jumped far more than
    -- your velocity explains. Attacker-welded assemblies replicate CFrame
    -- to you without velocity, so the velocity tiers never see it. Needs a
    -- suspect near (foreign character within DetectRadius at any speed --
    -- a stationary orbit attacker arms nothing -- or a ghosted loose part)
    -- and TWO consecutive jump frames: a lone jump is a legit game/own
    -- teleport and resyncs, a weld drag jumps every frame and rolls back
    -- to the anchor held from before the sequence.
    local suspectNear = (os.clock() <= suspectNearUntil or looseGhostedCount() > 0) and not flashbackOn
    local isJump, jumpDelta = false, 0
    if prevJumpPos and prevJumpAt then
        local jdt = os.clock() - prevJumpAt
        if jdt > 0.001 and jdt < 0.25 then
            jumpDelta = (root.Position - prevJumpPos).Magnitude
            if jumpDelta > CONFIG.JumpMinDelta
                and (jumpDelta / jdt - vel.Magnitude) > CONFIG.JumpUnexplainedRate then
                isJump = true
            end
        end
    end

    -- Single-frame teleport guard. A body-fling does not push you, it moves you:
    -- root velocity stays near zero, so every tier above reads a perfectly
    -- normal frame while hundreds of studs of position change go unnoticed.
    --
    -- It must not fight legitimate teleports, though: the round-start portal,
    -- an Infinite Yield goto, a lift. Those are ONE move. A fling loop throws
    -- you repeatedly. So the first external move is always allowed and only the
    -- repeat in the same 1.5 s run is taken back -- unless a rider is inside 15
    -- studs, which is a body-fling planting you and gets blocked on sight.
    if isJump and jumpDelta > CONFIG.TeleportGuardDistance then
        local nowT = os.clock()
        stats.tpSeen = stats.tpSeen + 1
        if nowT < teleportGuardOff then
            noteReject("teleport-allowed")
            extStreakCount = 0
        elseif flashbackOn then
            noteReject("teleport-flashback")
            extStreakCount = 0
        elseif nowT <= selfMoveUntil then
            noteReject("teleport-selfmove")
            extStreakCount = 0
        elseif hum.Sit then
            noteReject("teleport-seated")
            extStreakCount = 0
        elseif hum.Health <= 0 then
            noteReject("teleport-dead")
            extStreakCount = 0
        elseif not lastSafe then
            noteReject("teleport-no-anchor")
            extStreakCount = 0
        else
            if (nowT - extStreakAt) > CONFIG.TeleportRepeatWindow then
                extStreakCount = 0
            end
            extStreakAt = nowT
            if extStreakCount == 0 then
                -- first move of the run: remember where you were BEFORE it, so a
                -- repeat can be rolled all the way back past both throws
                extStreakCF, extStreakVel, extStreakAng =
                    lastSafe.cframe, lastSafe.vel, lastSafe.ang
            end
            extStreakCount = extStreakCount + 1

            -- distance to the closest other player, and how fast that body is
            -- moving, only on a teleport frame. The speed matters: at round
            -- start the lobby crowd stands around you and the game teleports you
            -- to the map, which must not read as a body-fling.
            local nearDist, nearSpeed = 1e9, 0
            for _, other in ipairs(Players:GetPlayers()) do
                if other ~= player and other.Character then
                    local r = other.Character:FindFirstChild("HumanoidRootPart")
                    if r then
                        local d = (r.Position - root.Position).Magnitude
                        if d < nearDist then
                            nearDist = d
                            nearSpeed = r.AssemblyLinearVelocity.Magnitude
                        end
                    end
                end
            end

            local bodyFling = nearDist <= CONFIG.TeleportGuardNearRadius
                and nearSpeed > CONFIG.TeleportGuardNearSpeed
            local repeatFling = extStreakCount >= 2 and nearDist <= CONFIG.TeleportThreatRadius
            -- four CFrame throws inside 1.5 s is not human input, whoever is around
            local runFling = extStreakCount >= 4

            if bodyFling or repeatFling or runFling then
                noteBlock(bodyFling and "teleport-body"
                    or (repeatFling and "teleport-repeat" or "teleport-run"))
                local aCF = extStreakCF or lastSafe.cframe
                local aVel = extStreakVel or lastSafe.vel
                local aAng = extStreakAng or lastSafe.ang
                local safeVel = clampVelocity(aVel,
                    CONFIG.MaxHorizontalSpeed, CONFIG.MaxUpSpeed, CONFIG.MaxDownSpeed)
                root.AssemblyLinearVelocity = safeVel
                root.AssemblyAngularVelocity = clampAngular(aAng, CONFIG.MaxAngularSpeed)
                root.CFrame = aCF
                teleportHoldCF = aCF
                teleportHoldUntil = nowT + CONFIG.TeleportHoldTime
                prevVel = safeVel
                jumpStreak = 0
                extStreakCount, extStreakAt = 0, 0
                extStreakCF, extStreakVel, extStreakAng = nil, nil, nil
                prevJumpPos, prevJumpAt = root.Position, os.clock()
                return
            end
            noteReject(string.format("teleport-allowed-first-%.0f", jumpDelta))
        end
    end
    if isJump and suspectNear then
        jumpStreak = jumpStreak + 1
        if jumpStreak >= 2 and lastSafe then
            noteBlock("jump")
            local safeVel = clampVelocity(lastSafe.vel,
                CONFIG.MaxHorizontalSpeed, CONFIG.MaxUpSpeed, CONFIG.MaxDownSpeed)
            root.AssemblyLinearVelocity = safeVel
            root.AssemblyAngularVelocity = clampAngular(lastSafe.ang, CONFIG.MaxAngularSpeed)
            root.CFrame = lastSafe.cframe
            prevVel = safeVel
            jumpStreak = 0
            prevJumpPos, prevJumpAt = root.Position, os.clock()
            return
        end
        if jumpStreak < 3 or lastSafe then
            -- hold the pre-sequence anchor (skip resync) for the next frame
            prevJumpPos, prevJumpAt = root.Position, os.clock()
            prevVel = vel
            return
        end
        jumpStreak = 0 -- no anchor to hold (fresh spawn): fall through and resync
    else
        jumpStreak = 0
    end
    prevJumpPos, prevJumpAt = root.Position, os.clock()

    if hum.Sit then
        -- seated: velocity tiers use the higher seated caps (vehicles are
        -- legitimately fast), everything else already ran above this frame
        local sKind = nil
        if horizSpeed > CONFIG.SeatedMaxHorizontalSpeed then
            sKind = "seated-horizontal"
        elseif vel.Y > CONFIG.SeatedMaxUpSpeed then
            sKind = "seated-up"
        elseif vel.Y < -CONFIG.SeatedMaxDownSpeed then
            sKind = "seated-down"
        elseif angSpeed > CONFIG.SeatedMaxAngularSpeed then
            sKind = "seated-spin"
        elseif speedGain > CONFIG.SeatedHardSpikeDelta then
            sKind = "seated-delta"
        end
        if sKind and lastSafe and os.clock() > selfMoveUntil and not flashbackOn then
            noteBlock(sKind)
            local safeVel = clampVelocity(lastSafe.vel,
                CONFIG.SeatedMaxHorizontalSpeed, CONFIG.SeatedMaxUpSpeed, CONFIG.SeatedMaxDownSpeed)
            root.AssemblyLinearVelocity = safeVel
            root.AssemblyAngularVelocity = clampAngular(lastSafe.ang, CONFIG.SeatedMaxAngularSpeed)
            root.CFrame = lastSafe.cframe
            prevVel = safeVel
            prevJumpPos, prevJumpAt = root.Position, os.clock()
            return
        end
        lastSafe = {cframe = root.CFrame, vel = vel, ang = ang}
        prevVel = vel
        return
    end

    -- tier 1 (extreme): a real fling is already teleporting you this frame,
    -- so take the position back. One impulse = one rollback, then the anchor
    -- resyncs on the next normal frame.
    local extremeKind = nil
    if horizSpeed > CONFIG.MaxHorizontalSpeed then
        extremeKind = "horizontal"
    elseif vel.Y > CONFIG.MaxUpSpeed then
        extremeKind = "up"
    elseif vel.Y < -CONFIG.MaxDownSpeed then
        extremeKind = "down"
    elseif angSpeed > CONFIG.MaxAngularSpeed then
        extremeKind = "spin"
    elseif speedGain > CONFIG.HardSpikeDelta then
        extremeKind = "delta"
    end

    if extremeKind then
        if not lastSafe then
            noteReject("tier1-no-anchor")
        elseif flashbackOn then
            noteReject("tier1-flashback")
        elseif os.clock() <= selfMoveUntil then
            noteReject("tier1-selfmove")
        else
            noteBlock(extremeKind)
            local safeVel = clampVelocity(lastSafe.vel,
                CONFIG.MaxHorizontalSpeed, CONFIG.MaxUpSpeed, CONFIG.MaxDownSpeed)
            root.AssemblyLinearVelocity = safeVel
            root.AssemblyAngularVelocity = clampAngular(lastSafe.ang, CONFIG.MaxAngularSpeed)
            root.CFrame = lastSafe.cframe
            prevVel = safeVel
            return
        end
    end

    -- tier 2 (armed): suspicious while a fast player is near. Clamp in place
    -- and resync the anchor to the current position, so you keep moving at
    -- capped speed instead of being pinned to the pre-spike frame.
    if armed and os.clock() > selfMoveUntil and not flashbackOn then
        local armedKind = nil
        if horizSpeed > CONFIG.ArmedHorizontalSpeed then
            armedKind = "armed-horizontal"
        elseif vel.Y > CONFIG.ArmedUpSpeed then
            armedKind = "armed-up"
        elseif vel.Y < -CONFIG.ArmedDownSpeed then
            armedKind = "armed-down"
        elseif angSpeed > CONFIG.ArmedAngularSpeed then
            armedKind = "armed-spin"
        elseif speedGain > CONFIG.ArmedSpikeDelta then
            armedKind = "armed-delta"
        end

        if armedKind then
            noteBlock(armedKind)
            local clampedVel = clampVelocity(vel,
                CONFIG.ArmedHorizontalSpeed, CONFIG.ArmedUpSpeed, CONFIG.ArmedDownSpeed)
            local clampedAng = clampAngular(ang, CONFIG.ArmedAngularSpeed)
            root.AssemblyLinearVelocity = clampedVel
            root.AssemblyAngularVelocity = clampedAng
            lastSafe = {cframe = root.CFrame, vel = clampedVel, ang = clampedAng}
            prevVel = clampedVel
            return
        end
    end

    -- normal frame: becomes the safe anchor (also resyncs after a legit
    -- game/own-script teleport, since a pure CFrame move has no spike)
    lastSafe = {cframe = root.CFrame, vel = vel, ang = ang}
    prevVel = vel
end

local function shutdown()
    if not Runtime.alive then return end
    Runtime.alive = false
    releaseSimClaim()
    restoreGhosted()
    restoreLooseGhosted()
    resetGhostQueue()
    for _, conn in ipairs(Runtime.connections) do
        pcall(function() conn:Disconnect() end)
    end
    Runtime.connections = {}
    if G.AntiFling and G.AntiFling.shutdown == shutdown then
        G.AntiFling = nil
    end
    if G.__AntiFlingShutdown == shutdown then
        G.__AntiFlingShutdown = nil
    end
end

local API = {
    config = CONFIG,
    shutdown = shutdown,
    enabled = function() return CONFIG.Enabled end,
    toggle = function(force)
        if force ~= nil then
            CONFIG.Enabled = force and true or false
        else
            CONFIG.Enabled = not CONFIG.Enabled
        end
        lastSafe = nil
        prevVel = nil
        if not CONFIG.Enabled then
            releaseSimClaim()
            restoreGhosted()
            resetGhostSweep()
            restoreLooseGhosted()
            resetGhostQueue()
        elseif CONFIG.GhostPlayers then
            sweepGhostPlayers()
            drainGhostQueueFully()
        end
        print("[AntiFling] " .. (CONFIG.Enabled and "ON" or "OFF"))
        return CONFIG.Enabled
    end,
    setGhost = function(on)
        CONFIG.GhostPlayers = on and true or false
        if CONFIG.GhostPlayers and CONFIG.Enabled then
            sweepGhostPlayers()
            drainGhostQueueFully() -- user is waiting on the result, this is a click
        else
            restoreGhosted()
            resetGhostSweep()
            resetGhostQueue()
        end
        print("[AntiFling] player ghost " .. (CONFIG.GhostPlayers and "ON" or "OFF"))
        return CONFIG.GhostPlayers
    end,
    stats = function()
        return string.format(
            "enabled=%s blocks=%d lastKind=%s lastBlockVel=%s armed=%s ghost=%s ghostedParts=%d looseGhosted=%d looseMax=%.0f looseParts=%d freezes=%d bodySkips=%d bodyUnstuck=%d ghostReassert=%d reject=%s tpSeen=%d shieldHidden=%d storm=%s stormParts=%d fast=%s fastParts=%d fastAlerts=%d dodges=%d dodgeFails=%d",
            tostring(CONFIG.Enabled), stats.blocks, stats.lastBlockKind,
            tostring(stats.lastBlockVel), tostring(os.clock() <= armedUntil),
            tostring(CONFIG.GhostPlayers and CONFIG.Enabled), ghostedCount(), looseGhostedCount(),
            looseMaxSpeed, looseScanParts, stats.freezes, stats.bodySkips, stats.bodyUnstuck,
            stats.ghostReassert, stats.lastReject, stats.tpSeen, stats.shieldHidden,
            tostring(stormActive), stormUnanchored,
            tostring(os.clock() < fastAlertUntil), looseFastParts, stats.fastAlerts,
            stats.dodges, stats.dodgeFails)
    end,
    -- internal state, for catching a live fling that went through. The stats
    -- string only says what happened; this says which window was standing open
    -- at the moment the guard read the frame.
    debug = function()
        local now = os.clock()
        local _, hum, root = getLocal()
        return string.format(
            "now=%.2f extremeSince=%.2f selfMoveFor=%.2f armedFor=%.2f suspectNearFor=%.2f "
                .. "teleportOffFor=%.2f anchor=%s flashback=%s sit=%s vel=%.0f",
            now, extremeSince, math.max(0, selfMoveUntil - now),
            math.max(0, armedUntil - now), math.max(0, suspectNearUntil - now),
            math.max(0, teleportGuardOff - now), tostring(lastSafe ~= nil),
            tostring(G.__FlashbackActive), tostring(hum and hum.Sit),
            root and root.AssemblyLinearVelocity.Magnitude or -1)
    end,
    -- worst-case CPU cost per heartbeat section since the last call, in ms.
    -- This is how a periodic hitch gets named instead of guessed at: the one
    -- number that spikes is the section eating the frame.
    perf = function()
        local s = string.format(
            "ghostSweep=%.1f ghostDrain=%.1f release=%.1f closeGhost=%.1f armed=%.1f "
                .. "swarm=%.1f (q%.1f w%.1f) "
                .. "loose=%.1f (q%.1f w%.1f n%d) freeze=%.1f (q%.1f w%.1f n%d) hold=%.1f storm=%s parts=%d",
            perf.ghostSweep * 1000, perf.ghostDrain * 1000, perf.release * 1000,
            perf.closeGhost * 1000, perf.armed * 1000,
            perf.swarm * 1000, perf.swarmQuery * 1000, perf.swarmWalk * 1000,
            perf.loose * 1000, perf.looseQuery * 1000, perf.looseWalk * 1000, looseScanParts,
            perf.freeze * 1000, perf.freezeQuery * 1000, perf.freezeWalk * 1000, freezeBoxParts,
            perf.hold * 1000, tostring(stormActive), stormUnanchored)
        for k in pairs(perf) do perf[k] = 0 end
        return s
    end,
    -- injects a fake fling spike into your own root; the next heartbeat
    -- should roll it back and bump the block counter
    selfTest = function()
        local _, _, root = getLocal()
        if not root then print("[AntiFling] self-test: no character"); return end
        print("[AntiFling] self-test: injecting 600 stud/s spike, watching for rollback")
        root.AssemblyLinearVelocity = Vector3.new(600, 250, 0)
        root.AssemblyAngularVelocity = Vector3.new(0, 40, 0)
    end,
    -- the teleport guard stops large single-frame CFrame moves, which is what a
    -- body-fling does -- but that is also what a self-teleport script does. Call
    -- this before a goto/teleport command and the guard stands down for a few
    -- seconds: AntiFling.allowTeleport(3)
    allowTeleport = function(seconds)
        teleportGuardOff = os.clock() + (tonumber(seconds) or 3)
        teleportHoldCF, teleportHoldUntil = nil, 0
        return teleportGuardOff
    end,
}

G.__AntiFlingShutdown = shutdown
G.AntiFling = API

trackConn(RunService.Heartbeat:Connect(onHeartbeat))

trackConn(UserInputService.InputBegan:Connect(function(input, gameProcessed)
    if gameProcessed then return end
    if input.KeyCode == CONFIG.ToggleKey then
        API.toggle()
    end
end))

trackConn(player.CharacterAdded:Connect(function()
    cached.char, cached.hum, cached.root = nil, nil, nil
    lastSafe = nil
    prevVel = nil
    armedUntil = 0
end))

-- live-reload (Real MCP) teardown, when running under it
local liveState = nil
pcall(function() liveState = STATE end)
if type(liveState) == "table" then
    liveState.onCleanup(shutdown)
end

sweepGhostPlayers()
drainGhostQueueFully() -- apply at load rather than over the next few seconds
local clearedAtLoad = releaseStuckBodies() -- clear pins left by a previous instance
if clearedAtLoad > 0 then
    print(string.format("[AntiFling] released %d anchored body parts left by a previous run", clearedAtLoad))
end
print("[AntiFling] loaded - spikes blocked, players ghosted, world physics untouched | F9 toggle | getgenv().AntiFling.stats()")

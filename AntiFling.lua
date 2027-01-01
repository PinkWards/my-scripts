-- AntiFling - client-side fling protection that leaves normal physics alone.
-- No character anchoring/teleports, no map anchoring, no PlatformStand, no
-- velocity fighting at walking/falling/disaster speeds. Other *players* ghost
-- through you (their character parts get CanCollide/CanTouch = false on your
-- client only), and loose parts moving faster than the ghost speed near you
-- (ring/orbit fling parts) get the same local treatment until they slow down.
-- Slow world and disaster parts are left to gravity; only freshly spawned
-- hazards aimed at you are stopped and pinned solid. The velocity guard only
-- acts on spike frames:
--   1. extreme caps far above legit disaster physics: roll back one frame, and
--   2. armed caps while a fast foreign character is near: clamp in place.
-- Tier 2 never touches your position, and only speed gains count as spikes,
-- so landings, jumps, turns, and trips keep moving normally.
-- Your root is network-owned by you, so the rollback is what the server sees.
-- Storm mode: when a disaster unanchors the map, the ownership claim and the
-- wide freeze scan stand down automatically so FPS does not collapse. The
-- small StormSimRadius claim stays in force even while slow hazards are being
-- stopped or pinned, and the incoming scan uses the small calm box on a slower
-- cadence. Fast parts (Super Ring Parts drives every unanchored part at ~1000
-- studs/s horizontally/driven) suspend that stand-down: the loose scan stays
-- at 0.03 s, widens to a 112x80x112 ghost box, and freeze-pin plus the full
-- ownership claim stay on. Plain vertical free-fall debris is not an attack.
-- Follower / incoming-part stop guard (tpua-style scripts, any disaster:
-- Avalanche snow chunks, Volcano lava blocks, Acid Rain droplets): NO
-- character teleports and NO noclip on stopped parts. Every unanchored part
-- that is incoming on a collision course, driven by a BodyPosition/Align
-- goal aimed at you, close and moving, or moving toward you is zeroed and
-- stripped of driving movers. Only a freshly spawned unanchored HAZARD
-- (snow/lava/acid/tpua block, never a map/world piece) is ever anchored solid
-- in place, and only while it is near YOU; every hazard pin has a hard
-- FreezeMaxHold deadline that is never extended, then drops to gravity and
-- can be re-pinned after the release cooldown. Nothing inside the map
-- containers (Island, Structure, Tower, WeatherMachine, WaterLevel,
-- WeatherDome, Spawns, NPCs, ContentModel) is ever hazard-tagged, pinned,
-- pushed or frozen, and hazards are never pinned near another player.
-- Map slabs, houses, map debris, big assemblies and world geometry are NEVER
-- anchored, pushed or frozen: map parts stopped from driving at you get their
-- velocity zeroed and movers neutralised, then keep falling under gravity, so
-- the map can never hang in the air. Other players are never frozen either:
-- the freeze/stop scans target only your root. Ownership is claimed the Super
-- Ring way around YOUR root (SimulationRadius=StopClaimRadius +
-- ReplicationFocus=root, reasserted while the guard is hot; StormSimRadius in
-- a storm); it never uses workspace focus.
--
-- Targeted-part guard: a per-frame pre-physics watch over unanchored parts
-- inside a 96-stud box ghosts any part moving >= SpearMinSpeed (or jumping in
-- one frame) before that frame's physics runs, and marks attack evidence so
-- the root teleport guard rolls back the first throw, not the third. Local
-- collision writes only; no anchors, no teleports, no map edits.
--
-- Pre-emptive freeze: the same pre-physics watch predicts closest approach
-- for every unanchored part in range (map debris, props, spawned hazards) and
-- holds the whole connected assembly non-collide with its pose reset every
-- frame before it can reach your root. The hold NEVER anchors a part: an
-- anchored + non-collide part is an anchored-looking wall the player walks
-- through. Each hold has a short hard hold and a cooldown, releases back to
-- gravity when it expires or you walk away, and falls back to ghosting when an
-- assembly is too big or the hold budget is spent.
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
    GhostSweepInterval = 1.0,    -- seconds between re-applying to new spawns/accessories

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
    LooseScanInterval = 0.05,    -- seconds between spatial part scans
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
    -- Flashback): a freshly spawned unanchored HAZARD (snow/lava/acid/tpua
    -- block) about to reach you is anchored locally and its pose held against
    -- replication drift, so it stops dead on your client before contact while
    -- your character stays put. Map/world parts and player rigs are never pinned.
    FreezeEnabled = true,
    FreezeMinSize = 10,           -- part size diagonal under which no freeze (rain drops etc.)
    FreezeRadius = 48,            -- center distance to YOU that pins a hazard.
                                  -- Only spawned hazards near YOUR root are
                                  -- ever pinned; map parts and other players
                                  -- are out of scope.
    FreezeMaxHold = 3,            -- HARD max seconds any pin stays anchored:
                                  -- never extended, then it always drops to
                                  -- gravity and can be pinned again after the
                                  -- release cooldown. This is the guarantee
                                  -- that no pin can ever hang a part forever.
    FreezeReleaseCooldown = 1.0,  -- seconds a released pin is left to physics
                                  -- before it can be pinned again (unless a fast attack)
    FreezeScanInterval = 0.45,    -- seconds between wide freeze scans (was 0.25)
    FreezeQueryRefresh = 0.8,     -- reuse the last box result this long before re-querying
    FreezeQueryMove = 14,         -- ...or until you have moved this far, whichever first
    FreezeMaxParts = 600,         -- registry cap on pinned spawned hazards near YOU.
                                  -- A Volcano/Avalanche debris field can freeze
                                  -- everything threatening near you; the hold
                                  -- walk reads every entry at 10 Hz
    FreezePinsPerScan = 4,        -- pins allowed per scan. Each pin is a
                                  -- GetConnectedParts plus three property writes;
                                  -- was 20, and 20 successful pins in one scan of
                                  -- an NDS house interior measured tens of ms
    SimClaimRadius = 56,          -- SimulationRadius for the ownership claim.
                                  -- Every unanchored assembly inside this sphere
                                  -- is simulated on THIS CPU, so it is also a
                                  -- physics bill: 56 covers the 48-stud freeze
                                  -- radius with margin (was 120, twice the area)
    FreezeMaxAssemblyParts = 12,  -- assemblies bigger than this are map machinery (carousels, rides) -- never pinned
    FreezeMaxAssemblySpan = 90,   -- assembly bounding span over which pinning is skipped

    -- pre-emptive freeze: any unanchored part (map debris, prop, spawned
    -- hazard, Super Ring part) whose surface is inside PreFreezeNearRadius is
    -- held non-collide immediately (never anchored), and any part on a
    -- collision course with your root inside PreFreezeRadius is held before
    -- contact. Non-collide is essential: an attacker-owned part still receives
    -- replicated CFrame updates, and a solid part shoved into the character is
    -- itself a fling; anchoring it instead left an anchored-looking ghost.
    -- Player rigs and anything welded to them are NEVER held. Runs in the
    -- pre-physics watch on its own bounded scan, independent of storm mode:
    -- nearest/deadliest first, query capped at PreFreezeMaxQueryParts,
    -- registry capped at PreFreezeMaxParts, hold budget per scan. Oversize
    -- assemblies hold the threatening part alone. Spent budget falls back to
    -- ghosting.
    PreFreezeEnabled = true,
    PreFreezeNearRadius = 20,     -- near-contact distance kept for the fast-path threat check
    PreFreezeRadius = 56,         -- max center distance for collision-course prediction
    PreFreezeHorizon = 1.6,       -- seconds ahead for closest-approach prediction
    PreFreezeMargin = 8,          -- predicted closest surface distance that counts as a hit (studs)
    PreFreezeMinSpeed = 0.5,      -- part speed (studs/s) below which incoming prediction ignores it
    PreFreezePinMinSpeed = 40,    -- part speed required before PreFreeze may anchor anything
    PreFreezeMinSize = 1.5,       -- part size diagonal under which nothing is pre-frozen (rain/dust)
    PreFreezeMaxHold = 3.0,       -- HARD max seconds any pre-emptive pin stays anchored (never extended)
    PreFreezeCooldown = 0.15,     -- seconds after release before the same part can be pinned again
    PreFreezeMaxParts = 320,      -- registry cap on parts held by pre-emptive pins
    PreFreezePinsPerScan = 16,    -- pin attempts per scan (assembly walk is the expensive half)
    PreFreezePinsPerStep = 8,     -- pin attempts per frame for just-spawned parts
    PreFreezeScanInterval = 0.1,  -- seconds between bounded scans (10 Hz)
    PreFreezeMaxQueryParts = 512, -- OverlapParams.MaxParts ceiling on the wide scan query
    PreFreezeNearQueryParts = 512, -- OverlapParams.MaxParts ceiling on the close scan query
    PreFreezeQueryHeight = 44,    -- half-height of the scan box around your root
    PreFreezeMaxAssemblyParts = 24, -- larger assemblies pin the threatening part only (still bounds the walk)
    PreFreezeMaxAssemblySpan = 80,  -- assembly bounding span over which only the threatening part is pinned
    PreFreezeHotLimit = 320,      -- max parts re-asserted non-collide every frame (hot watch)
    PreFreezeHotHold = 1.2,       -- seconds a threat stays in the every-frame hot watch
    PreFreezeFastGhostSpeed = 110, -- any unanchored part this fast inside PreFreezeRadius is ghosted on sight

    -- storm mode: a disaster (tornado, earthquake, volcano) unanchors the map
    -- and turns a handful of props into hundreds. Two systems then dominate
    -- the frame: the ownership claim (this client simulates every unanchored
    -- assembly inside SimClaimRadius) and the wide freeze scan/pin walk (a
    -- 96x70x96 query plus a GetConnectedParts per candidate). Both stand down
    -- automatically while the local box is full of SLOW unanchored parts, and
    -- slow hazard stops/pins never bring the wide claim back. Ghosting,
    -- velocity, teleport and player-ghost guards stay on, and a real fast
    -- attacker-driven field (Super Ring, horizontal/upward/spin speed, NOT
    -- vertical free-fall) suspends the stand-down (see FastThreatSpeed below)
    -- so freeze-pin, the wide fast ghost scan and the full claim stay on.
    StormMode = true,
    StormEnterParts = 24,         -- unanchored parts in the loose box that arm storm mode
    StormExitParts = 10,          -- ...and the count it must stay under to leave
    StormExitDelay = 3,           -- seconds under StormExitParts before leaving
    StormSimRadius = 8,           -- SimulationRadius in a storm: shed the debris field.
                                  -- Was 24; server still replicates motion to the
                                  -- client so parts render, but they no longer
                                  -- cost local physics across a 24-stud ball.
                                  -- Kept even while slow hazards are pinned/stopped
                                  -- (only a real fast attack raises it)
    StormLooseInterval = 0.30,    -- loose scan cadence in a storm (was 0.03; 0.08 still hitched with hundreds of map parts)
    StormStopInterval = 0.7,      -- incoming stop scan cadence in a quiet storm
    StormStopRange = 20,          -- quiet-storm stop box half-width (was 40: a
                                  -- 80x56x80 box over a debris field cost ~5 ms
                                  -- per query; contact is ghosted by near watch)
    StormStopHeight = 16,         -- quiet-storm stop box half-height

    -- Super Ring Parts guard: the exploit drives every unanchored part at
    -- ~1000 studs/s around its user (part.Velocity = dir * strength every
    -- Heartbeat). That slams the loose box well past StormEnterParts, so storm
    -- mode used to stand the pin/claim guards down while the ring did the
    -- hitting. Anything moving faster than this is an attack, not ambient
    -- disaster debris: storm's stand-down is suspended, the loose scan runs at
    -- 0.03 s again and widens to FastGuardRange so a 1000 stud/s part cannot
    -- cross unseen between scans; freeze-pin and the 64-stud claim come back.
    FastThreatSpeed = 300,        -- part speed (studs/s) that marks an attack
    FastThreatHorizontal = 150,   -- horizontal speed needed to count that speed as
                                  -- an attack. Plain vertical free-fall in a
                                  -- disaster (map debris falling from the sky
                                  -- island) is not an attack and must NOT
                                  -- suspend storm stand-down or it re-creates
                                  -- the full-claim lag the storm mode removes.
    FastGuardRange = 56,          -- half-width of the wide fast-part ghost box
    FastGuardHeight = 40,         -- half-height of that box
    FastGuardMaxParts = 768,      -- query cap for the wide box (NDS Structure is 1600 unanchored parts; 320 saturated)
    FastAlertHold = 2,            -- seconds the fast guard stays armed after last sighting

    -- targeted-part guard (Super Ring Parts / driven unanchored map parts aimed
    -- at one player): a per-frame watch, run BEFORE the physics step, over every
    -- unanchored part in a wide box around your root. A 1000 studs/s part moves
    -- 30-66 studs per frame, so the calm 20-stud loose box and the slow storm
    -- cadence can be crossed between scans. This watch refreshes its part list
    -- on a short cadence, tracks each part's displacement and velocity every
    -- frame, ghosts any moving part the same frame it moves, and treats a
    -- teleport jump or a fast approach as attack evidence for the root guards.
    SpearGuard = true,
    SpearRange = 48,             -- half-width of the wide watch box (ring
                                 -- orbit parts outside it are caught by the
                                 -- PreFreeze wide scan and its hot watch)
    SpearHeight = 36,            -- half-height of the wide watch box
    SpearQueryInterval = 0.07,   -- seconds between wide-box refreshes
    SpearSampleInterval = 0.03,  -- per-part sample throttle for SLOW parts (new
                                 -- parts and any part once seen moving fast are
                                 -- sampled every frame instead)
    SpearFreshWindow = 0.35,     -- seconds a newly watched part is sampled every frame
    SpearMaxParts = 512,         -- query cap (128 saturated in NDS: 291 parts in the live 96x72x96 box)
    SpearMinSpeed = 50,          -- unanchored part speed (studs/s) inside the box
                                  -- that ghosts it before the physics step runs
    SpearJumpDelta = 40,         -- one-frame position jump inside the box that
                                  -- counts as a replicated teleport/CFrame push
    SpearAlertHold = 2,          -- seconds the watch marks attack evidence
    -- Ghost every unanchored part that comes near the character, no speed
    -- requirement. Covers Super Ring / map-part / debris flings that are
    -- invisible to speed gates: nothing unanchored can make contact. A part
    -- acting as the floor under your feet stays solid while it is slow, and
    -- turns ghost the moment it starts moving.
    GhostAllUnanchored = true,
    GhostAllRadius = 16,         -- half-extent of the near box around the root
    GhostAllHeight = 12,         -- half-height of that box
    GhostAllRefresh = 0,         -- seconds between near-box refreshes; 0 = every pre-physics frame
    GhostAllContactMargin = 4.5, -- kept for spawned-part queue checks; box parts ghost on sight
    GhostAllMaxSpeedForSupport = 0.5, -- support stays solid below this speed (studs/s); a moving slab is a threat
    GhostAllMinSupportSpan = 6,    -- floor/ramp must be at least this wide to count
    AttackGhostRadius = 44,       -- expanded near box while a targeted-part fling is active
    AttackGhostHeight = 28,       -- expanded near box half-height while a fling is active
    AttackHotHold = 1.5,          -- seconds the expanded shell stays after a block or fast part sighting
                                   -- as standing support; smaller props always ghost

    -- tpua / disaster follower stop guard: Infinite Yield's `tpua <player>`
    -- (and custom variants) put a BodyPosition / velocity / CFrame driver on
    -- every unanchored BasePart aimed at the target. The character is never
    -- moved, no character or map part is ever anchored, and stopped parts
    -- remain solid. Only actual threats are stopped: unanchored parts on a
    -- collision course, BodyPosition/AlignPosition-aimed at us, moving close,
    -- closing on us, or spawned hazards already touching. Driving movers are
    -- neutralised and velocity zeroed. Tiny spawned hazards inside touching
    -- range are pushed horizontally clear (never toward another player). Only
    -- freshly spawned unanchored hazards are ever pinned, and only near YOU;
    -- map slabs, houses, map debris, big assemblies and player rigs are never
    -- anchored, pushed or frozen, so the map always falls back to gravity and
    -- nobody else gets stuck. Ownership is claimed around our root
    -- (ReplicationFocus=root, SimulationRadius=StopClaimRadius) every 0.1 s
    -- while the guard is hot, the Super Ring trick, so the server makes this
    -- client the simulator and the hazard pin replicates.
    StopIncomingGuard = true,
    StopInterval = 0.15,          -- seconds between incoming-part scans
    StopRange = 56,               -- half-width of the active incoming-part box
    StopHeight = 40,              -- half-height of the active box
    StopCalmRange = 40,           -- smaller box while nothing is attacking
    StopCalmHeight = 28,
    StopMaxParts = 512,           -- query cap; 112 saturated in NDS (268-325 parts in the stop box)
    StopMinSpeed = 4,             -- min speed (studs/s) stopped near you
    StopBigMinSpeed = 2,          -- ...for big hazard parts (lava blocks, snow chunks)
    StopHorizon = 1.5,            -- seconds ahead for closest-approach prediction
    StopBigSize = 12,             -- part diagonal that counts as a hazard block
    StopAimSize = 0.5,            -- min part diagonal checked for a BodyPosition
    StopAimRange = 48,            -- surface distance within which that check runs
    StopAimRadius = 18,           -- BodyPosition goal within this of you = aimed at you
    StopCloseRadius = 18,         -- surface distance where any moving unanchored part is stopped
    StopPushClear = 12,           -- small hazards inside touching range are moved to this clearance
    StopPushMaxSize = 40,         -- only spawned hazards this small are pushed clear
                                  -- (map/world parts are never moved)
    StopMaxHazardSize = 40,       -- parts bigger than this (map slabs, houses) are never hazard-tagged.
                                  -- Map containers (Island/Structure/Tower/WeatherMachine) are
                                  -- rejected by ancestry no matter their size, and only
                                  -- parts spawned after load while unanchored qualify
    StopLockHold = 1.0,           -- seconds the active stop box stays after a stop
    StopPinHold = 1.0,            -- safety expiry for any non-hazard leftover pin;
                                  -- map parts are never pinned at all
    StopPinCooldown = 1.5,        -- seconds a released non-hazard leftover is left to physics
    StopAlertHold = 1.5,          -- seconds stop guard stays hot after a stop (separate from fast-part alert so slow snow/lava stops no longer force the 33 Hz wide loose scan and full freeze scan in a storm)
    StopPinsPerScan = 8,          -- pin attempts per scan (each pin re-checks the assembly)
    StopPinRange = 56,            -- only hazards this close (surface) are pinned by the stop guard
    StopClaimRadius = 72,         -- SimulationRadius around our root while a fast
                                  -- attack is hot or the stop guard is hot outside
                                  -- a storm: covers the fast ghost box. In a storm
                                  -- the claim is always StormSimRadius unless a
                                  -- real fast attack is live (was 150-320:
                                  -- simulating the whole debris storm on this
                                  -- CPU was the lag)
    StopSpawnRange = 64,          -- legacy spawn-box values (hazard candidates
    StopSpawnHeight = 48,         -- now promoted after the 2-heartbeat check)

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
    -- Real teleports (Infinite Yield tp, the round portal, lifts) are ONE move.
    -- A manual TP can land next to a moving player or debris; that is still a
    -- manual TP. Only a rapid chain of unexplained CFrame jumps -- three inside
    -- a fraction of a second, which no hand can click -- is a fling loop. The
    -- previous 2-jump/1.5 s rule and the attack-evidence first-jump rollback
    -- snapped IY teleports back to the old spot.
    TeleportRepeatWindow = 0.4,
    TeleportRepeatJumps = 3,     -- jumps inside the window before a rollback
    TeleportGuardNearRadius = 15, -- body-fling: a rider this close plants you
    TeleportGuardNearSpeed = 30,  -- ...and only while that rider is actually fast.
                                  -- The lobby crowd at round start is stationary;
                                  -- the game's map teleport must pass through it.
    TeleportThreatRadius = 60,   -- repeat is suspicious only with someone around
    TeleportHoldTime = 0.4,      -- re-anchor window after a block (fling loops retry)
    ClickTeleportAllow = true,   -- a mouse click authorizes a manual click-TP
    ClickTeleportWindow = 0.75,  -- Infinite Yield keybind-hold + click TP: the click
                                 -- itself is the human intent, so a big CFrame jump
                                 -- inside this window is allowed even in a storm,
                                 -- during a hold, and fast enough to chain.

    -- catastrophic fling rescue: when replication/constraints keep overriding
    -- the tier-1 rollback and the root is off the map or at absurd speed, snap
    -- to the last safe anchor; if the anchor itself is unusable or refuses to
    -- hold, kill the character so the server respawns it on the map.
    FlingRescue = true,
    FlingRescueHold = 0.35,       -- seconds catastrophic state must persist
    FlingRescueMaxY = 1500,       -- above this the root is off the NDS map
    FlingRescueMinY = -400,
    FlingRescueMaxHoriz = 4000,   -- horizontal distance from origin
    FlingRescueSpeed = 1200,      -- root speed that counts as catastrophic
    FlingRescueRetry = 2.0,       -- rescue attempts within this window stack
    FlingRescueRespawnAfter = 2,  -- failed rollbacks before forced respawn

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
    -- Canonical record of every world part this guard has made non-collide.
    -- Subsystem tables move parts between them (loose -> pre-freeze -> ...);
    -- this ledger does not move, so an anchored transition can always be
    -- restored even if a subsystem record was dropped on the way.
    ghostLedger = setmetatable({}, {__mode = "k"}),
    lastLedgerSweep = 0,
}
do
    local shared = rawget(G, "__AntiFlingGhostLedger")
    if type(shared) == "table" then Runtime.ghostLedger = shared end
    G.__AntiFlingGhostLedger = Runtime.ghostLedger
end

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
    stops = 0, -- incoming unanchored parts stopped (zero + pin)
    stopThreats = 0, -- scans that found at least one part to stop
    stopAlerts = 0, -- stop guard hot spells (separate from fast-part alerts)
    spearAlerts = 0, -- targeted-part watch hot spells (moving/teleporting part in range)
    preFreezes = 0, -- incoming unanchored assemblies pre-emptively anchored before contact
    flingRescues = 0, -- catastrophic out-of-bounds states snapped back to anchor
    flingRespawns = 0, -- character kills forced because no anchor held
    flingWelds = 0, -- foreign joints/constraints welded onto YOUR character and cut
    preBlocks = 0, -- fling spikes caught in the pre-physics guard
}

local cached = {char = nil, hum = nil, root = nil}
local lastSafe = nil -- {cframe, vel, ang} from the last non-spike frame
local prevVel = nil
local armedUntil = 0
local attackHotUntil = 0 -- targeted-part fling active: expanded near ghost shell
local suspectNearUntil = 0 -- a foreign character within DetectRadius (any speed)
local lastForeignRootCF = setmetatable({}, {__mode = "k"}) -- player -> {cf=, at=} for displacement arming
local prevJumpPos, prevJumpAt = nil, nil -- last heartbeat root position/time for the jump guard
local jumpStreak = 0 -- consecutive unexplained displacement frames under suspicion
local extremeSince, lastExtremeAt, selfMoveUntil = 0, 0, 0 -- sustained-over-caps tracking for the Flashback exemption
local teleportHoldCF, teleportHoldUntil = nil, 0 -- anchor kept after a blocked teleport
local lastClickAt = 0 -- last world mouse click: authorizes Infinite Yield click TP
local teleportGuardOff = 0 -- self-teleport escape: AntiFling.allowTeleport(sec)
-- rolling run of external CFrame moves, so a legitimate one-shot teleport can be
-- told apart from a fling loop that keeps throwing you
local extStreakCount, extStreakAt = 0, 0
local extStreakCF, extStreakVel, extStreakAng = nil, nil, nil
-- catastrophic fling rescue state
local flingStuckSince = 0
local flingRescueAttempts, flingRescueAt = 0, 0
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

-- True when the part cannot move on its own: anchored itself, or welded into
-- an assembly whose root is anchored. Map Structure pieces are unanchored
-- children welded to the anchored Grass slab, so part.Anchored reads false
-- while the object is immovable map geometry. Ghosting those is walking
-- through anchored houses.
function Runtime.isFixedPart(part)
    if part.Anchored then return true end
    local root = part.AssemblyRootPart
    return root ~= nil and root.Anchored
end

-- Record the pre-ghost collision flags once, before the first writeNoCollide.
-- Must stay world-only: player rig ghosting is handled by its own tables and
-- has ~1000 entries on a full server.
function Runtime.noteWorldGhost(part)
    local led = Runtime.ghostLedger
    if led[part] == nil then
        led[part] = {collide = part.CanCollide == true, touch = part.CanTouch ~= false}
    end
end

-- Fast anchored restore from the ledger: a part the server anchored after we
-- ghosted it gets its original collision back within 50 ms, independent of
-- which subsystem table still holds (or has dropped) its record.
function Runtime.restoreAnchoredGhosts(now)
    if (now - Runtime.lastLedgerSweep) < 0.05 then return end
    Runtime.lastLedgerSweep = now
    local led = Runtime.ghostLedger
    for part, orig in pairs(led) do
        if not part.Parent then
            led[part] = nil
        elseif Runtime.isFixedPart(part) then
            led[part] = nil
            local c, t = orig.collide, orig.touch
            if part.CanCollide ~= c or part.CanTouch ~= t then
                pcall(writeCollide, part, c, t)
            end
        elseif part.CanCollide == orig.collide and part.CanTouch == orig.touch then
            -- restored elsewhere; nothing left to watch
            led[part] = nil
        end
    end
end

function Runtime.restoreLedgerGhosts()
    local led = Runtime.ghostLedger
    for part, orig in pairs(led) do
        led[part] = nil
        if part.Parent then
            pcall(writeCollide, part, orig.collide, orig.touch)
        end
    end
end

-- Anchored geometry the game owns is NEVER rewritten. Native anchored
-- non-collide props (clouds, water dome, billboards, spawn markers, decorative
-- rocks) are authored that way; forcing them solid built invisible walls.
-- Only a part THIS script ghosted is restored when the server anchors it
-- (releaseGhostedCollide with anchored=true / unGhostStoppedPart).

-- Restore a ghost record. An ANCHORED part is world geometry and must always
-- end up solid on this client: a stale ghost record must NEVER leave
-- CanCollide=false on something the server anchored (anchored-noclip bug).
-- Unanchored parts get their exact original flags back.
local function releaseGhostedCollide(part, rec, anchored)
    if not rec then return end
    if anchored then
        if not part.CanCollide or not part.CanTouch then
            pcall(writeCollide, part, true, true)
        end
    else
        pcall(writeCollide, part, rec.collide, rec.touch)
    end
end

local function restoreGhostedPart(part)
    local rec = ghosted[part]
    if not rec then return end
    ghosted[part] = nil
    if part.Parent then
        releaseGhostedCollide(part, rec, Runtime.isFixedPart(part))
    end
end

local function ghostPart(part)
    if not part:IsA("BasePart") then return end
    if Runtime.isFixedPart(part) then return end
    if player.Character and part:IsDescendantOf(player.Character) then return end
    if ghosted[part] then return end -- trust the table: re-reading props per sweep was a measurable cost for zero gain
    ghosted[part] = {collide = part.CanCollide, touch = part.CanTouch}
    pcall(writeNoCollide, part)
end

local function restoreGhosted()
    local parts = {}
    for part in pairs(ghosted) do table.insert(parts, part) end
    for _, part in ipairs(parts) do
        local rec = ghosted[part]
        ghosted[part] = nil
        if part.Parent then
            releaseGhostedCollide(part, rec, Runtime.isFixedPart(part))
        end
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
    local rec = watchedChars[char]
    if rec then return rec end
    rec = {parts = {}, seen = setmetatable({}, {__mode = "k"})}
    watchedChars[char] = rec
    trackConn(char.DescendantAdded:Connect(function(desc)
        if desc:IsA("BasePart") then
            if not rec.seen[desc] then
                rec.seen[desc] = true
                rec.parts[#rec.parts + 1] = desc
            end
            if CONFIG.Enabled and CONFIG.GhostPlayers and not ghosted[desc] then
                ghostQueueLen = ghostQueueLen + 1
                ghostQueue[ghostQueueLen] = desc
            end
        end
    end))
    return rec
end

local function sweepGhostPlayers()
    if not CONFIG.Enabled or not CONFIG.GhostPlayers then return end
    for _, other in ipairs(Players:GetPlayers()) do
        if other ~= player then
            local char = other.Character
            if char then
                local rec = watchChar(char)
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
                        if desc:IsA("BasePart") then
                            if not rec.seen[desc] then
                                rec.seen[desc] = true
                                rec.parts[#rec.parts + 1] = desc
                            end
                            if not ghosted[desc] then
                                ghostQueueLen = ghostQueueLen + 1
                                ghostQueue[ghostQueueLen] = desc
                            end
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
Runtime.cachedPlayerRoots = {}
Runtime.refreshPlayerRoots = nil

local function reassertCloseGhosts(myPos)
    Runtime.refreshPlayerRoots()
    local now = os.clock()
    local outerDue = (now - lastCloseGhost) >= 0.2
    for _, entry in ipairs(Runtime.cachedPlayerRoots) do
        local r = entry.root
        if r and r.Parent then
            local dx, dy, dz = r.Position.X - myPos.X, r.Position.Y - myPos.Y, r.Position.Z - myPos.Z
            local d2 = dx * dx + dy * dy + dz * dz
            if d2 < 1600 then
                -- very close attackers are re-checked every pre-physics frame;
                -- the 16-40 ring at 5 Hz so a crowd stays cheap
                if d2 < 256 or outerDue then
                    local other = entry.player
                    local ochar = other and other.Character
                    local rec = ochar and watchedChars[ochar]
                    local parts = rec and rec.parts
                    if parts then
                        local n = #parts
                        local keep = 0
                        for i = 1, n do
                            local d = parts[i]
                            if d.Parent then
                                keep = keep + 1
                                parts[keep] = d
                                if d.Anchored then
                                    restoreGhostedPart(d)
                                elseif d.CanCollide or d.CanTouch then
                                    if not ghosted[d] then
                                        ghosted[d] = {collide = d.CanCollide, touch = d.CanTouch}
                                    end
                                    pcall(writeNoCollide, d)
                                    stats.ghostReassert = stats.ghostReassert + 1
                                end
                            end
                        end
                        for i = keep + 1, n do parts[i] = nil end
                    end
                end
            end
        end
    end
    if outerDue then lastCloseGhost = now end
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
-- All pre-emptive freeze state lives in ONE top-level local: the main chunk
-- is close to Luau's 200-register limit and a dozen loose locals tipped it.
local PreFreeze = {
    frozen = setmetatable({}, {__mode = "k"}), -- part -> {cf=, at=, origAnchored=, expires=}
    frozenNum = 0, -- registry size mirror for the PreFreezeMaxParts cap
    cooldownUntil = setmetatable({}, {__mode = "k"}), -- part -> time before it may be pinned again
    skip = setmetatable({}, {__mode = "k"}), -- part -> skip-until (oversize / mixed assembly)
    prev = setmetatable({}, {__mode = "k"}), -- part -> {x,y,z,at} last scan sample (displacement velocity)
    newQueue = {}, -- freshly parented unanchored parts, checked every frame
    hot = setmetatable({}, {__mode = "k"}), -- part -> last hot time (every-frame shield)
    hotNum = 0,
    paramsWide = nil,
    paramsNear = nil,
    filterVersion = -1,
    lastScan = 0,
    wideAt = 0,
    lastHold = 0,
}
local stopPinned = setmetatable({}, {__mode = "k"}) -- part -> pinned by the stop-incoming guard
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
    -- ALWAYS shed, never claim: raising SimulationRadius above the storm value
    -- made our client simulate/own every loose part near us (lag) and let our
    -- local ghost/no-collide writes drive their replicated motion, which is
    -- what made disaster parts look magnetised to the player.
    local want = CONFIG.StormSimRadius
    if radius and radius < want then want = radius end
    pcall(function() return sethiddenproperty(player, "SimulationRadius", want) end)
end

local function applySimClaim(root, radius)
    if type(sethiddenproperty) ~= "function" then return end
    applySimRadius(radius or CONFIG.StormSimRadius)
    -- never point ReplicationFocus at our root; default streaming focus only
    pcall(function()
        if player.ReplicationFocus ~= nil then player.ReplicationFocus = nil end
    end)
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
-- Fast parts are the exception: a real attack (Super Ring Parts drives every
-- unanchored part at ~1000 studs/s horizontally/driven; plain vertical
-- free-fall debris does NOT count) arms FastAlertHold seconds of full defense
-- (wide 33 Hz ghost box, freeze-pin, full claim radius) even while storm mode
-- is active. Slow hazard stops/pins never bring the wide storm claim back.
local stormActive, stormSince, stormCalmSince = false, 0, 0
local stormUnanchored = 0
local fastAlertUntil = 0
local stopHotUntil = 0 -- stop-guard activity window (kept separate from fastAlertUntil)
local looseFastParts = 0
local stopPinnedNum = 0 -- count mirror: stop-guard pins currently in frozenParts
local stopHazardPins = 0 -- count mirror: pins on freshly spawned hazards (allowed through storms)
local stopHazard = setmetatable({}, {__mode = "k"}) -- part -> true if it spawned unanchored
                                                      -- during play (lava/snow/acid/tpua block,
                                                      -- never a map piece unanchored by a disaster)
local stopDriven = setmetatable({}, {__mode = "k"}) -- part -> true if a mover was found on it
local stopNeutralized = setmetatable({}, {__mode = "k"}) -- part -> last mover neutralise
local stopCooldown = setmetatable({}, {__mode = "k"}) -- part -> time before a released
                                                       -- pin may be touched again

-- Natural Disaster Survival's map lives under a handful of named workspace
-- containers (Island terrain/ground, Structure buildings/props, Tower,
-- WeatherMachine, plus the water/dome environment). Nothing inside them may
-- ever be hazard-tagged, pinned, pushed or treated as a spawned hazard: when
-- a disaster unanchors or re-streams a ground/rock chunk it is still map
-- geometry and must fall under gravity, never hang anchored in the air.
local MAP_CONTAINERS = {
    Island = true,
    Structure = true,
    Tower = true,
    WeatherMachine = true,
    WaterLevel = true,
    WeatherDome = true,
    Spawns = true,
    NPCs = true,
    ContentModel = true,
}
local mapPartCache = setmetatable({}, {__mode = "k"}) -- part -> last parent checked
local mapPartCachedResult = setmetatable({}, {__mode = "k"}) -- part -> bool
local function isMapPart(part)
    local par = part.Parent
    if mapPartCache[part] == par and par ~= nil then
        return mapPartCachedResult[part] == true
    end
    local anc = par
    local result = false
    while anc and anc ~= workspace do
        if MAP_CONTAINERS[anc.Name] then
            result = true
            break
        end
        anc = anc.Parent
    end
    mapPartCache[part] = par
    mapPartCachedResult[part] = result
    return result
end

-- Standing support must actually be stationary: a map slab driven by CFrame
-- can report zero velocity and still be used as a moving platform to throw the
-- player. Track CFrame displacement between calls; real motion disqualifies it
-- from the solid exception for a short window so every caller agrees this frame.
Runtime.supportMotion = setmetatable({}, {__mode = "k"})
Runtime.markSupportFast = function(part, now)
    local rec = Runtime.supportMotion[part]
    if not rec then
        local cf = part.CFrame
        rec = {pos = cf.Position, cf = cf, at = now, fastUntil = 0}
        Runtime.supportMotion[part] = rec
    end
    rec.fastUntil = now + 0.25
    return true
end
Runtime.supportIsMoving = function(part)
    local now = os.clock()
    local rec = Runtime.supportMotion[part]
    if rec and rec.fastUntil and now < rec.fastUntil then return true end
    local maxSp = CONFIG.GhostAllMaxSpeedForSupport
    local lv = part.AssemblyLinearVelocity
    if lv:Dot(lv) > maxSp * maxSp then return Runtime.markSupportFast(part, now) end
    local av = part.AssemblyAngularVelocity
    if av.Magnitude * math.max(part.Size.X, part.Size.Y, part.Size.Z) > maxSp then
        return Runtime.markSupportFast(part, now)
    end
    local cf = part.CFrame
    if not rec then
        Runtime.supportMotion[part] = {pos = cf.Position, cf = cf, at = now, fastUntil = 0}
        return false
    end
    local dt = now - rec.at
    if dt < 0.004 then return false end
    local moved = (cf.Position - rec.pos).Magnitude
    local rot = (cf.LookVector - rec.cf.LookVector).Magnitude
    rec.pos, rec.cf, rec.at = cf.Position, cf, now
    if (moved / dt) > maxSp
        or (rot / dt * math.max(part.Size.X, part.Size.Y, part.Size.Z)) > maxSp then
        rec.fastUntil = now + 0.25
        return true
    end
    return false
end
local function isStandingSupport(part, rootPos)
    -- A part driven by an active force/velocity mover is never standing support,
    -- even a map floor slab the attacker unanchored and is shoving: it ghosts
    -- and the player falls to solid ground instead of riding the weapon.
    if Runtime.drivenUntil and (Runtime.drivenUntil[part] or 0) > os.clock() then return false end
    -- Only a real map floor slab under the character's feet may stay solid:
    -- the unanchored Sand/Road/Floor/Deck tiles the game itself walks on.
    -- Spawned/attacker parts (cubes, props, wall pieces) are NEVER support and
    -- always ghost: a driven 6x6x6 block that pushes under the feet used to
    -- qualify on span and get restored solid every near refresh, which turned
    -- it back into a solid collider that flung and damaged the player.
    if not isMapPart(part) then return false end
    local cf = part.CFrame
    local upY = cf.UpVector.Y
    -- Near-vertical parts (walls, signs, fences) never hold a player up.
    if upY <= 0.5 then return false end
    local sx, sy, sz = part.Size.X * 0.5, part.Size.Y * 0.5, part.Size.Z * 0.5
    -- A floor slab is thin in its local Y and wide in both horizontal axes.
    -- Thick blocks and narrow props sit out: only a walkable tile qualifies.
    if part.Size.Y > 2 then return false end
    if math.min(part.Size.X, part.Size.Z) < CONFIG.GhostAllMinSupportSpan then return false end
    local lp = cf:PointToObjectSpace(rootPos)
    if math.abs(lp.X) > sx + 2.5 or math.abs(lp.Z) > sz + 2.5 then return false end
    local above = (lp.Y - sy) * upY
    if above < -0.5 or above > 6 then return false end
    if Runtime.supportIsMoving(part) then return false end
    return true
end

-- Single authority on "is this a genuine freshly-spawned hazard". A stale tag
-- on map geometry is dropped on sight, so no later path can pin/push it.
local function isHazardPart(part)
    -- Game disaster parts (meteors, lightning bolts, lava/acid debris) spawn
    -- unanchored outside the map containers and are indistinguishable from
    -- spawned fling hazards here. Pinning/pushing those anchored them in the
    -- air around the player (the "magnet" effect), so hazard pinning is off:
    -- local ghosting in the near box + spear watch is the guard.
    return false
end

local function enterStorm(now)
    stormActive, stormSince, stormCalmSince = true, now, 0
    if CONFIG.FreezeEnabled and now >= fastAlertUntil then
        -- shed the debris field immediately: waiting for the 0.5 s sim tick
        -- would keep this client simulating it for another half second.
        -- Slow hazard pins / a hot stop guard must NOT hold the wide claim open
        -- through a storm: only a real fast attack keeps the full radius.
        applySimRadius(CONFIG.StormSimRadius)
    end
    if CONFIG.Verbose then
        print(string.format("[AntiFling] storm mode ON (%d unanchored parts nearby) - freeze pin and sim claim paused", stormUnanchored))
    end
end

local function exitStorm()
    stormActive, stormSince, stormCalmSince = false, 0, 0
    if CONFIG.FreezeEnabled then
        local now = os.clock()
        if now < fastAlertUntil then
            applySimRadius(CONFIG.StopClaimRadius)
        else
            applySimRadius(CONFIG.SimClaimRadius)
        end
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
-- of parts in one frame is its own hitch. ONLY pins on freshly spawned hazards
-- (snow/lava/acid/tpua blocks) survive; map pins always drop to gravity, so a
-- collapsing map can never hang anchored in the air. A released map part gets
-- a short cooldown so it falls freely instead of being re-pinned immediately.
local function releaseFrozenBatch(limit)
    local now = os.clock()
    local done = 0
    for part, rec in pairs(frozenParts) do
        if done >= limit then break end
        if (not rec.hazard) or isMapPart(part) then
            frozenParts[part] = nil
            frozenCountNum = math.max(0, frozenCountNum - 1)
            if rec.hazard then
                stopHazardPins = math.max(0, stopHazardPins - 1)
            end
            stopHazard[part] = nil
            if stopPinned[part] then
                stopPinned[part] = nil
                stopPinnedNum = math.max(0, stopPinnedNum - 1)
                if not stopDriven[part] then
                    stopCooldown[part] = now + CONFIG.StopPinCooldown
                end
            else
                stopCooldown[part] = now + CONFIG.FreezeReleaseCooldown
            end
            done = done + 1
            if part.Parent then
                if not isMapPart(part) then
                    pcall(function() part.Anchored = rec.origAnchored end)
                end
                if isMapPart(part) then
                    pcall(writeCollide, part, true, true)
                elseif rec.collide ~= nil then
                    pcall(writeCollide, part, rec.collide, rec.touch)
                end
            end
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
    stop = 0, stopQuery = 0, stopWalk = 0,
    ghostSweep = 0, ghostDrain = 0, release = 0, closeGhost = 0,
    armed = 0, loose = 0, freeze = 0, hold = 0,
    looseQuery = 0, freezeQuery = 0, looseWalk = 0, freezeWalk = 0,
    spear = 0, spQuery = 0, spNearQuery = 0, spNearLoop = 0, spLoop = 0, spGhost = 0,
    preHold = 0, preFreeze = 0,
    preNear = 0, preHot = 0, preQueue = 0, preScan = 0,
    preScanQ = 0, preScanWide = 0, preScanPin = 0,
    motion = 0, joints = 0,
}
local perfSum = {}
local perfFrames = 0
local function mark(name, t0)
    local d = os.clock() - t0
    if d > perf[name] then perf[name] = d end
    perfSum[name] = (perfSum[name] or 0) + d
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
        if rec and part.Parent then
            releaseGhostedCollide(part, rec, Runtime.isFixedPart(part))
        end
    end
    -- unfreeze everything the pin registry is holding
    local frozen = {}
    for part in pairs(frozenParts) do table.insert(frozen, part) end
    for _, part in ipairs(frozen) do
        local rec = frozenParts[part]
        frozenParts[part] = nil
        stopPinned[part] = nil
        if rec and part.Parent then
            if not isMapPart(part) then
                pcall(function() part.Anchored = rec.origAnchored end)
            end
            if isMapPart(part) then
                pcall(writeCollide, part, true, true)
            elseif rec.collide ~= nil then
                pcall(writeCollide, part, rec.collide, rec.touch)
            end
        end
    end
    -- release pre-emptive freeze holds back to gravity (no anchors are set)
    local pre = {}
    for part in pairs(PreFreeze.frozen) do table.insert(pre, part) end
    for _, part in ipairs(pre) do
        local rec = PreFreeze.frozen[part]
        PreFreeze.frozen[part] = nil
        if rec and part.Parent then
            if Runtime.isFixedPart(part) or isMapPart(part) then
                pcall(writeCollide, part, true, true)
            elseif rec.collide ~= nil then
                pcall(writeCollide, part, rec.collide, rec.touch)
            end
        end
    end
    PreFreeze.restoreGhosts()
    Runtime.restoreLedgerGhosts()
    frozenCountNum = 0
    PreFreeze.frozenNum = 0
    stopPinnedNum = 0
    stopHazardPins = 0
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
    local now = os.clock()
    local function releaseBodyPart(part)
        if not part or not part:IsA("BasePart") then return end
        local rec = frozenParts[part]
        if rec then
            -- NEVER let a character part stay in our pin registry: drop the
            -- record and counters here even if it somehow got pinned.
            frozenParts[part] = nil
            frozenCountNum = math.max(0, frozenCountNum - 1)
            if rec.hazard then
                stopHazardPins = math.max(0, stopHazardPins - 1)
            end
            if stopPinned[part] then
                stopPinned[part] = nil
                stopPinnedNum = math.max(0, stopPinnedNum - 1)
            end
            if not rec.hazard then
                stopCooldown[part] = now + CONFIG.FreezeReleaseCooldown
            end
            stopHazard[part] = nil
            stopDriven[part] = nil
            cleared = cleared + 1
        end
        if part.Anchored then
            pcall(function() part.Anchored = false end)
            if not rec then cleared = cleared + 1 end
        end
    end
    for _, p in ipairs(Players:GetPlayers()) do
        if p ~= player then
            local c = p.Character
            if c then
                -- direct children only: a rig's parts are children of the
                -- character model. GetDescendants cost 12.9 ms of CPU on this
                -- client every 2 s (measured with AntiFling.perf), which is a
                -- frame and a half for a scan that almost never finds anything.
                -- Handles inside accessories/tools are one level down; check
                -- them too so a player can never stay anchored/frozen.
                for _, d in ipairs(c:GetChildren()) do
                    if d:IsA("BasePart") then
                        releaseBodyPart(d)
                    else
                        local handle = d:FindFirstChild("Handle")
                        if handle and handle:IsA("BasePart") then
                            releaseBodyPart(handle)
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
local modelHumanoidCache = setmetatable({}, {__mode = "k"})
local function modelHasHumanoid(model)
    -- Only cache TRUE. A freshly spawned character can have its parts
    -- (notably the engine's CollisionPart) parented before its Humanoid; a
    -- cached false then stuck forever and let the loose/spear guard ghost the
    -- player's own collider -> respawn fell through the floor. Cache miss
    -- while there is no Humanoid is cheap (one ClassName lookup).
    if modelHumanoidCache[model] == true then
        return true
    end
    local v = model:FindFirstChildOfClass("Humanoid") ~= nil
    if v then modelHumanoidCache[model] = true end
    return v
end

local partHumanoidParent = setmetatable({}, {__mode = "k"})
local partHumanoidVal = setmetatable({}, {__mode = "k"})

local function forgetHumanoidCaches()
    modelHumanoidCache = setmetatable({}, {__mode = "k"})
    partHumanoidParent = setmetatable({}, {__mode = "k"})
    partHumanoidVal = setmetatable({}, {__mode = "k"})
end

local function underHumanoid(part)
    local par = part.Parent
    if partHumanoidParent[part] == par and partHumanoidVal[part] == true then
        return true
    end
    local anc = par
    local result = false
    while anc and anc ~= workspace do
        if anc:IsA("Model") and modelHasHumanoid(anc) then
            result = true
            break
        end
        anc = anc.Parent
    end
    -- Cache only TRUE: false can flip the moment a Humanoid is parented in.
    if result then
        partHumanoidParent[part] = par
        partHumanoidVal[part] = true
    else
        partHumanoidParent[part] = nil
        partHumanoidVal[part] = nil
    end
    return result
end

local function isCharDescendant(part, charSet)
    local anc = part.Parent
    -- stop at workspace: workspace:IsA("Model") is true and looking for a
    -- Humanoid on it on every loose part in every scan was pure engine-call
    -- overhead in a debris field
    while anc and anc ~= workspace do
        if charSet[anc] then return true end
        if anc:IsA("Model") and anc:FindFirstChildOfClass("Humanoid") then return true end
        anc = anc.Parent
    end
    return false
end

-- hoisted property writers: closures per part per pin/stop were GC churn
local neutralizePartMovers -- forward declaration; defined below the pin helper
local function pinPartProps(part, cf)
    part.Anchored = true
    part.AssemblyLinearVelocity = Vector3.zero
    part.AssemblyAngularVelocity = Vector3.zero
    part.CFrame = cf
end
-- PreFreeze holds a threatening part by zeroing motion and restoring its pose
-- every frame WITHOUT anchoring it. Anchoring here left unanchored hazards as
-- anchored + non-collide -- an anchored-looking part the player walked through.
Runtime.holdPreFreezePart = function(part, cf)
    part.AssemblyLinearVelocity = Vector3.zero
    part.AssemblyAngularVelocity = Vector3.zero
    part.CFrame = cf
end
local function zeroPartMotion(part)
    part.AssemblyLinearVelocity = Vector3.zero
    part.AssemblyAngularVelocity = Vector3.zero
end

Runtime.cachedPlayerRoots = {} -- {player=, root=} refreshed at 2 Hz by updateArmed

-- True when another player's root is inside/near this part. Pinning a hazard
-- around somebody else is what froze other players; hazards near anyone but
-- us are left unanchored and released if someone walks up to a pinned one.
local function nearOtherPlayer(pos, radius)
    local r2 = radius * radius
    local px, py, pz = pos.X, pos.Y, pos.Z
    for _, entry in ipairs(Runtime.cachedPlayerRoots) do
        local r = entry.root
        if r and r.Parent then
            local rp = r.Position
            local dx, dy, dz = rp.X - px, rp.Y - py, rp.Z - pz
            if dx * dx + dy * dy + dz * dz <= r2 then return true end
        end
    end
    return false
end

-- Pin one freshly spawned unanchored HAZARD (snow/lava/acid/tpua block) solid
-- in place. Map/world geometry is NEVER pinned here, so the map can never
-- float. An assembly is pinned only if every connected part is a spawned
-- hazard (no map slab welded to a hazard), and nothing is pinned near another
-- player (we never freeze other players' surroundings).
local function tryPinPart(part, now, charSet, force)
    if not isHazardPart(part) then return false end
    if isMapPart(part) then return false end
    if not CONFIG.FreezeEnabled or not part.Parent or Runtime.isFixedPart(part) then return false end
    if frozenParts[part] or ghosted[part] then return false end
    if frozenCountNum >= CONFIG.FreezeMaxParts then return false end
    -- FreezeMinSize skips rain and sparks for the passive ambient freeze scan;
    -- the stop guard passes force=true because acid-rain droplets are tiny
    -- and attacker-driven parts of any size must stop.
    if not force and part.Size.Magnitude < CONFIG.FreezeMinSize then return false end
    if isCharDescendant(part, charSet) then
        stats.bodySkips = stats.bodySkips + 1
        return false
    end
    if nearOtherPlayer(part.Position, part.Size.Magnitude * 0.5 + 6) then return false end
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
            -- never pin an assembly welded/joined to a player character or to
            -- map/world geometry: anchoring it could freeze a rig or float a
            -- map part
            if isCharDescendant(cp, charSet) or not isHazardPart(cp) or isMapPart(cp) then
                machinerySkip[part] = now + 2
                if par then machinerySkip[par] = now + 2 end
                return false
            end
            local cpPos = cp.Position
            if nearOtherPlayer(cpPos, cp.Size.Magnitude * 0.5 + 6) then return false end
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
        if cp.Parent and not frozenParts[cp] and not ghosted[cp] and not isCharDescendant(cp, charSet)
            and not isMapPart(cp) then
            local origCF = cp.CFrame
            local lrec0 = looseGhosted[cp]
            local origCollide = lrec0 and lrec0.collide or cp.CanCollide
            local origTouch = lrec0 and lrec0.touch or cp.CanTouch
            frozenParts[cp] = {
                cf = origCF, at = now, origAnchored = cp.Anchored,
                parent = cp.Parent,
                hazard = true,
                collide = origCollide, touch = origTouch,
                -- HARD deadline: every pin drops back to gravity when this
                -- passes. Nothing extends it: no pin can hang in the air forever.
                expires = now + CONFIG.FreezeMaxHold,
            }
            frozenCountNum = frozenCountNum + 1
            stopHazardPins = stopHazardPins + 1
            if force then
                stopPinned[cp] = now
                stopPinnedNum = stopPinnedNum + 1
            end
            pinned = pinned + 1
            -- kill driving movers too, so the hazard cannot resume its attack
            -- the moment the bounded hold releases it to gravity
            if not (stopNeutralized[cp] and (now - stopNeutralized[cp]) < 0.25) then
                neutralizePartMovers(cp, now)
            end
            pcall(pinPartProps, cp, origCF)
            -- a pinned hazard is a solid frozen obstacle: restore its original
            -- collision if the loose guard had ghosted it (no noclip through
            -- frozen/anchored parts)
            local lrec = looseGhosted[cp]
            if lrec then
                looseGhostedNum = math.max(0, looseGhostedNum - 1)
                looseGhosted[cp] = nil
                if cp.Parent then pcall(writeCollide, cp, true, true) end
            else
                pcall(writeCollide, cp, true, true)
            end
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

-- ============ STOP-INCOMING GUARD (tpua / disaster followers) ============ --
-- Infinite Yield's tpua and its custom variants drag unanchored BaseParts at
-- the target with BodyPosition / velocity / CFrame drivers. The character is
-- NEVER moved and stopped parts are NOT ghosted: they stay solid. Every
-- threatening unanchored part is zeroed and has driving movers neutralised:
-- collision-course prediction, active BodyPosition/AlignPosition goal on the
-- character, close and moving, closing relative velocity, or touching.
-- Stopped map/world parts are NEVER anchored or pushed: gravity keeps acting
-- on them so the map can never hang in the air. Only freshly spawned
-- unanchored HAZARDS (snow/lava/acid/tpua blocks, never map parts) are
-- freeze-pinned solid, and only while near YOU and not near another player;
-- every pin drops back to gravity when its hard FreezeMaxHold deadline passes
-- (never extended) or when someone else walks up.
-- Big parts, big assemblies and player rigs are skipped. Ownership is claimed
-- around OUR root (ReplicationFocus=root, SimulationRadius=StopClaimRadius,
-- reasserted while hot and StormSimRadius during a quiet storm); never
-- workspace focus.
local stopParams, stopParamsChar, stopFilterVersion = nil, nil, -1
local lastStopScan = 0
local stopRecent = setmetatable({}, {__mode = "k"}) -- part -> last time stopped
local stopLastPos = setmetatable({}, {__mode = "k"}) -- part -> {x,y,z,at} displacement speed
local stopLockUntil = 0   -- active stop box window after a stop

-- New unanchored parts spawned during play (volcano/lava blocks, avalanche
-- snow, acid rain droplets, tpua-spawned blocks) are queued as hazard
-- candidates and marked after two heartbeats ONLY if they are still
-- unanchored, still hazard-sized and not under a Humanoid. The tiny delay
-- stops a map/prop loader that parents parts unanchored for a frame from
-- misclassifying map geometry as a hazard; it is invisible for hazards.
-- Existing map pieces were already in the workspace anchored and are
-- unanchored in place by the disaster, so they never get this mark. Big
-- parts and rig parts are never hazards either.
local stopCandidateBatch = {}
local stopCandidatePrev = {}
local function queueNewStopPart(inst)
    if not CONFIG.Enabled or not CONFIG.StopIncomingGuard then return end
    if not inst:IsA("BasePart") or Runtime.isFixedPart(inst) then return end
    if inst.Size.Magnitude > CONFIG.StopMaxHazardSize then return end
    if isMapPart(inst) then return end
    if underHumanoid(inst) then return end
    -- bounded: a spawn flood of thousands of parts must not turn the
    -- candidate promotion walk into a per-heartbeat hitch. Anything past the
    -- cap is still covered by the near watch and loose/spear ghosting.
    if #stopCandidateBatch < 256 then
        stopCandidateBatch[#stopCandidateBatch + 1] = inst
    end
end

local function promoteStopCandidates()
    local ready = stopCandidatePrev
    stopCandidatePrev = stopCandidateBatch
    stopCandidateBatch = {}
    for _, part in ipairs(ready) do
        if part.Parent and not Runtime.isFixedPart(part)
            and part.Size.Magnitude <= CONFIG.StopMaxHazardSize
            and not isMapPart(part)
            and not underHumanoid(part) then
            stopHazard[part] = true
        else
            -- never leave a map tag behind if a part was streamed into a map
            -- container / anchored / destroyed between the two heartbeats
            stopHazard[part] = nil
        end
    end
end

-- Neutralise driving movers on a part and report whether an ACTIVE mover was
-- found (one that was still pushing the part). Already-neutralised or disabled
-- movers return false, so a stopped map part is not treated as driven forever.
-- Map parts are never anchored by this guard; a mover is zeroed and gravity
-- keeps acting on the part.
neutralizePartMovers = function(part, now)
    local last = stopNeutralized[part]
    if last and (now - last) < 0.25 and not stopDriven[part] then return false end
    stopNeutralized[part] = now
    local ok, kids = pcall(function() return part:GetChildren() end)
    if not ok or type(kids) ~= "table" then
        stopDriven[part] = nil
        return false
    end
    local active = false
    for _, ch in ipairs(kids) do
        if ch:IsA("BodyPosition") then
            local okM, mf = pcall(function() return ch.MaxForce end)
            if okM and mf and mf.Magnitude > 0.001 then active = true end
            pcall(function()
                ch.MaxForce = Vector3.zero
                ch.Position = part.Position
            end)
        elseif ch:IsA("BodyVelocity") then
            local okM, mf = pcall(function() return ch.MaxForce end)
            if okM and mf and mf.Magnitude > 0.001 then active = true end
            pcall(function()
                ch.MaxForce = Vector3.zero
                ch.Velocity = Vector3.zero
            end)
        elseif ch:IsA("BodyAngularVelocity") then
            local okM, mt = pcall(function() return ch.MaxTorque end)
            if okM and mt and mt.Magnitude > 0.001 then active = true end
            pcall(function()
                ch.MaxTorque = Vector3.zero
                ch.AngularVelocity = Vector3.zero
            end)
        elseif ch:IsA("BodyGyro") then
            local okM, mt = pcall(function() return ch.MaxTorque end)
            if okM and mt and mt.Magnitude > 0.001 then active = true end
            pcall(function() ch.MaxTorque = Vector3.zero end)
        elseif ch:IsA("BodyForce") then
            local okF, f = pcall(function() return ch.Force end)
            if okF and f and f.Magnitude > 0.001 then active = true end
            pcall(function() ch.Force = Vector3.zero end)
        elseif ch:IsA("BodyThrust") then
            local okF, f = pcall(function() return ch.Force end)
            if okF and f and f.Magnitude > 0.001 then active = true end
            pcall(function() ch.Force = Vector3.zero end)
        elseif ch:IsA("RocketPropulsion") then
            local okT, mt = pcall(function() return ch.MaxThrust end)
            if okT and (mt or 0) > 0 then active = true end
            local okQ, mq = pcall(function() return ch.MaxTorque end)
            if okQ and mq and mq.Magnitude > 0.001 then active = true end
            pcall(function()
                ch.MaxThrust = 0
                ch.MaxTorque = Vector3.zero
            end)
        elseif ch:IsA("AlignPosition") or ch:IsA("AlignOrientation")
            or ch:IsA("LinearVelocity") or ch:IsA("AngularVelocity")
            or ch:IsA("VectorForce") or ch:IsA("Torque") or ch:IsA("LineForce") then
            local okE, en = pcall(function() return ch.Enabled end)
            if okE and en then active = true end
            pcall(function() ch.Enabled = false end)
        end
    end
    stopDriven[part] = active or nil
    return active
end

-- Any active mover that pushes a part toward the local root, in or out of a
-- storm. Checked by the stop guard and the watched-mover sweep so
-- BodyForce/VectorForce/velocity-driven map parts cannot bypass the guard on
-- velocity alone (the live Structure fling zero-velocity buildup).
Runtime.moverClassSet = {
    BodyPosition = true, BodyVelocity = true, BodyForce = true, BodyThrust = true,
    VectorForce = true, LineForce = true, RocketPropulsion = true,
    AlignPosition = true, AlignOrientation = true, LinearVelocity = true,
    AngularVelocity = true, BodyAngularVelocity = true, BodyGyro = true,
    Torque = true,
}
Runtime.moverParts = setmetatable({}, {__mode = "k"})
Runtime.registerMover = function(inst)
    if not inst or not Runtime.moverClassSet[inst.ClassName] then return end
    local p = inst.Parent
    if p and p:IsA("BasePart") then
        Runtime.moverParts[p] = true
    end
end

Runtime.moverAimsAt = function(part, mx, my, mz)
    local ok, kids = pcall(function() return part:GetChildren() end)
    if not ok or type(kids) ~= "table" then return false end
    local pp = part.Position
    local tx, ty, tz = mx - pp.X, my - pp.Y, mz - pp.Z
    local tlen = math.sqrt(tx * tx + ty * ty + tz * tz)
    if tlen < 0.001 then tlen = 0.001 end
    local function toward(vx, vy, vz, needMag)
        local m = math.sqrt(vx * vx + vy * vy + vz * vz)
        if m <= needMag then return false end
        return (vx * tx + vy * ty + vz * tz) > 0.25 * m * tlen
    end
    for i = 1, #kids do
        local ch = kids[i]
        local cn = ch.ClassName
        if cn == "BodyForce" then
            local okF, f = pcall(function() return ch.Force end)
            if okF and f and toward(f.X, f.Y, f.Z, 1) then return true end
        elseif cn == "BodyThrust" or cn == "VectorForce" or cn == "LineForce" then
            local enabled = true
            if cn == "VectorForce" or cn == "LineForce" then
                local okE, e = pcall(function() return ch.Enabled end)
                if not okE or not e then enabled = false end
            end
            if enabled then
                local okF, f = pcall(function() return ch.Force end)
                if okF and f and toward(f.X, f.Y, f.Z, 1) then return true end
            end
        elseif cn == "BodyVelocity" then
            local okM, mf = pcall(function() return ch.MaxForce end)
            if okM and mf and mf.Magnitude > 0.001 then
                local okV, v = pcall(function() return ch.Velocity end)
                if okV and v and toward(v.X, v.Y, v.Z, 4) then return true end
            end
        elseif cn == "LinearVelocity" then
            local okE, e = pcall(function() return ch.Enabled end)
            if okE and e then
                local okV, v = pcall(function() return ch.VectorVelocity end)
                if okV and v and toward(v.X, v.Y, v.Z, 4) then return true end
            end
        elseif cn == "BodyPosition" then
            local okM, mf = pcall(function() return ch.MaxForce end)
            if okM and mf and mf.Magnitude > 0.001 then
                local okP, p = pcall(function() return ch.Position end)
                if okP and p then
                    local ddx, ddy, ddz = p.X - mx, p.Y - my, p.Z - mz
                    local ar = CONFIG.StopAimRadius
                    if ddx * ddx + ddy * ddy + ddz * ddz <= ar * ar then return true end
                end
            end
        elseif cn == "AlignPosition" or cn == "AlignOrientation" then
            local okE, e = pcall(function() return ch.Enabled end)
            if okE and e then
                if cn == "AlignPosition" then
                    local okA, a1, a0 = pcall(function() return ch.Attachment1, ch.Attachment0 end)
                    if okA then
                        local ar2 = CONFIG.StopAimRadius * CONFIG.StopAimRadius
                        for _, att in ipairs({a1, a0}) do
                            if att and att:IsA("Attachment") then
                                local okW, wp = pcall(function() return att.WorldPosition end)
                                if okW and wp then
                                    local ddx, ddy, ddz = wp.X - mx, wp.Y - my, wp.Z - mz
                                    if ddx * ddx + ddy * ddy + ddz * ddz <= ar2 then return true end
                                end
                            end
                        end
                    end
                elseif tlen <= CONFIG.StopAimRadius + part.Size.Magnitude * 0.5 then
                    return true
                end
            end
        elseif cn == "RocketPropulsion" then
            local okT, mt = pcall(function() return ch.MaxThrust end)
            if okT and (mt or 0) > 0 then return true end
        elseif cn == "Torque" or cn == "BodyAngularVelocity"
            or cn == "AngularVelocity" or cn == "BodyGyro" then
            if tlen <= CONFIG.StopAimRadius + part.Size.Magnitude * 0.5 then return true end
        end
    end
    return false
end

-- Pre-emptive freeze: freeze (anchor + local non-collide) an unanchored part
-- and its connected assembly before it reaches the local root. Unlike the
-- hazard freeze pin this accepts any unanchored geometry (map debris, props,
-- spawned hazards, Super Ring parts), bounded by a short hard expiry, an
-- assembly walk cap, a per-step attempt budget and a per-part cooldown.
-- Player rigs and anything welded/joined to them are NEVER pinned: anchoring
-- a part attached to a character freezes the character. Parts are kept
-- non-collide while frozen because a network-owned part still receives
-- replicated CFrame updates while anchored, and a solid anchored part shoved
-- into the character is itself a fling.
function PreFreeze.tryPin(part, now, charSet)
    if not CONFIG.Enabled or not CONFIG.PreFreezeEnabled then return false end
    if not part.Parent or Runtime.isFixedPart(part) then return false end
    if PreFreeze.frozen[part] or frozenParts[part] then return false end
    if PreFreeze.frozenNum >= CONFIG.PreFreezeMaxParts then return false end
    if part.Size.Magnitude < CONFIG.PreFreezeMinSize then return false end
    -- Map geometry is ghost-only here: anchoring map parts (and keeping them
    -- non-collide) turned real map props into noclip walls/floor pieces.
    if isMapPart(part) then return false end
    -- Only a genuinely moving attack part earns an anchor. Resting props near
    -- the player are never pinned.
    local pinSpeed = part.AssemblyLinearVelocity.Magnitude
    local pv = PreFreeze.prev[part]
    if pv then
        local dt = now - pv.at
        if dt > 0.0005 and dt < 0.5 then
            local ddx, ddy, ddz = part.Position.X - pv.x, part.Position.Y - pv.y, part.Position.Z - pv.z
            local disp = math.sqrt(ddx * ddx + ddy * ddy + ddz * ddz) / dt
            if disp > pinSpeed then pinSpeed = disp end
        end
    end
    if pinSpeed < CONFIG.PreFreezePinMinSpeed then return false end
    local skipUntil = PreFreeze.skip[part]
    if skipUntil and now < skipUntil then return false end
    local coolUntil = PreFreeze.cooldownUntil[part]
    if coolUntil and now < coolUntil then return false end
    if isCharDescendant(part, charSet) or underHumanoid(part) then return false end

    local toPin = {part}
    local okConn, connected = pcall(function() return part:GetConnectedParts(false) end)
    if okConn and type(connected) == "table" then
        local mnx, mny, mnz = math.huge, math.huge, math.huge
        local mxx, mxy, mxz = -math.huge, -math.huge, -math.huge
        local blocked = false
        for _, cp in ipairs(connected) do
            -- absolute safety: never anchor a part connected to any player
            -- character (body, accessory, or an attacker weld onto a rig)
            if isCharDescendant(cp, charSet) or underHumanoid(cp) then
                PreFreeze.skip[part] = now + 1.5
                return false
            end
            -- never anchor map/world geometry or anything welded to it: map
            -- parts stay ghost-only and are never pinned (anchoring them was
            -- turning real map props into floating noclip walls)
            if isMapPart(cp) then
                PreFreeze.skip[part] = now + 1.0
                return false
            end
            if cp ~= part then
                -- already fixed to anchored world geometry or another pin:
                -- the assembly cannot be driven by physics, only ghosting helps
                if Runtime.isFixedPart(cp) or PreFreeze.frozen[cp] or frozenParts[cp] then
                    blocked = true
                end
            end
            local cpPos = cp.Position
            if cpPos.X < mnx then mnx = cpPos.X end
            if cpPos.Y < mny then mny = cpPos.Y end
            if cpPos.Z < mnz then mnz = cpPos.Z end
            if cpPos.X > mxx then mxx = cpPos.X end
            if cpPos.Y > mxy then mxy = cpPos.Y end
            if cpPos.Z > mxz then mxz = cpPos.Z end
        end
        if blocked then
            PreFreeze.skip[part] = now + 1.0
            return false
        end
        local dx, dy, dz = mxx - mnx, mxy - mny, mxz - mnz
        local bigAssembly = #connected > CONFIG.PreFreezeMaxAssemblyParts
            or math.sqrt(dx * dx + dy * dy + dz * dz) > CONFIG.PreFreezeMaxAssemblySpan
        if bigAssembly then
            -- one anchored part fixes the whole local assembly rigid; pin just
            -- the threatening part rather than walking/pinning hundreds
            toPin = {part}
        else
            for _, cp in ipairs(connected) do
                if cp ~= part and cp.Parent and not Runtime.isFixedPart(cp)
                    and not PreFreeze.frozen[cp] and not frozenParts[cp]
                    and not isCharDescendant(cp, charSet) and not underHumanoid(cp) then
                    table.insert(toPin, cp)
                end
            end
        end
    end

    local pinned = 0
    for _, cp in ipairs(toPin) do
        if cp.Parent and not Runtime.isFixedPart(cp) and not PreFreeze.frozen[cp] and not frozenParts[cp]
            and not isCharDescendant(cp, charSet) and not underHumanoid(cp) then
            if PreFreeze.frozenNum < CONFIG.PreFreezeMaxParts then
                local origCF = cp.CFrame
                local lrec = looseGhosted[cp]
                local origCollide = lrec and lrec.collide or cp.CanCollide
                local origTouch = lrec and lrec.touch or cp.CanTouch
                Runtime.noteWorldGhost(cp)
                if lrec then
                    looseGhostedNum = math.max(0, looseGhostedNum - 1)
                    looseGhosted[cp] = nil
                end
                PreFreeze.frozen[cp] = {
                    cf = origCF, at = now, origAnchored = cp.Anchored,
                    parent = cp.Parent,
                    expires = now + CONFIG.PreFreezeMaxHold,
                    collide = origCollide, touch = origTouch,
                }
                PreFreeze.frozenNum = PreFreeze.frozenNum + 1
                neutralizePartMovers(cp, now)
                -- hold by pose reset, not by anchoring: an anchored + non-collide
                -- part is an anchored-looking wall the player walks straight through
                pcall(Runtime.holdPreFreezePart, cp, origCF)
                pcall(writeNoCollide, cp)
                pinned = pinned + 1
            end
        end
    end
    if pinned > 0 then
        stats.preFreezes = stats.preFreezes + 1
        return true
    end
    return false
end

-- Release expired pre-emptive pins back to gravity. Bounded 10 Hz tick; release
-- also happens early when the player has walked out of range, and everything
-- is released when the feature or the whole guard is switched off. A normal
-- release hands the part to the loose ghost guard (stays non-collide until it
-- slows); an explicit disable restores the original collision immediately.
function PreFreeze.hold(myRoot, hardRelease)
    if PreFreeze.frozenNum <= 0 and not next(PreFreeze.frozen)
        and PreFreeze.hotNum <= 0 then
        return
    end
    local now = os.clock()
    local rootPos = myRoot and myRoot.Parent and myRoot.Position or nil
    local enabled = CONFIG.Enabled and CONFIG.PreFreezeEnabled
    if not enabled then hardRelease = true end
    local expired = {}
    if Runtime.isFlooded() then
        -- flooded field: stop re-zeroing held parts and release the registry
        -- in bounded batches (24 per 0.1 s tick) so nothing stays frozen in a
        -- debris pile. Clear the hot watch table; loose/near ghost now own it.
        if PreFreeze.hotNum > 0 then PreFreeze.restoreGhosts() end
        local budget = 24
        for part in pairs(PreFreeze.frozen) do
            if budget <= 0 then break end
            table.insert(expired, part)
            budget = budget - 1
        end
    else
    for part, rec in pairs(PreFreeze.frozen) do
        if not part.Parent then
            table.insert(expired, part)
        elseif not enabled or now >= rec.expires then
            table.insert(expired, part)
        elseif Runtime.isFixedPart(part) or isMapPart(part) then
            -- anchored by the server (map geometry) or moved into map/world
            -- geometry: never hold or unanchor it; release and keep it solid
            table.insert(expired, part)
        elseif rootPos and (part.Position - rootPos).Magnitude
            > CONFIG.PreFreezeRadius + part.Size.Magnitude + 16 then
            table.insert(expired, part)
        else
            pcall(Runtime.holdPreFreezePart, part, rec.cf)
            if part.CanCollide or part.CanTouch then
                pcall(writeNoCollide, part)
            end
        end
    end
    end
    for _, part in ipairs(expired) do
        local rec = PreFreeze.frozen[part]
        PreFreeze.frozen[part] = nil
        PreFreeze.frozenNum = math.max(0, PreFreeze.frozenNum - 1)
        if rec then
            PreFreeze.cooldownUntil[part] = now + CONFIG.PreFreezeCooldown
            if part.Parent then
                if Runtime.isFixedPart(part) or isMapPart(part) then
                    -- server anchored it: it is solid world geometry now
                    pcall(writeCollide, part, true, true)
                elseif hardRelease or rec.collide == nil then
                    if rec.collide ~= nil then
                        releaseGhostedCollide(part, rec, false)
                    end
                else
                    local nearRoot = rootPos
                        and (part.Position - rootPos).Magnitude
                            <= CONFIG.PreFreezeRadius + part.Size.Magnitude + 16
                    -- Map/world geometry and the floor under the player's feet
                    -- are never handed to the loose ghost on release: they go
                    -- straight back to solid original collision.
                    local keepGhost = nearRoot
                        and not isMapPart(part)
                        and not (rootPos and isStandingSupport(part, rootPos))
                    if keepGhost then
                        if not looseGhosted[part] then
                            looseGhosted[part] = {
                                collide = rec.collide, touch = rec.touch, lastSeen = now,
                            }
                            looseGhostedNum = looseGhostedNum + 1
                        end
                        pcall(writeNoCollide, part)
                    else
                        releaseGhostedCollide(part, rec, false)
                    end
                end
            end
        end
    end
    if not enabled then
        PreFreeze.restoreGhosts()
    end
end

-- Full release for toggle-off / shutdown: restore every pre-frozen part.
function PreFreeze.releaseAll()
    for part, rec in pairs(PreFreeze.frozen) do
        PreFreeze.frozen[part] = nil
        if rec and part.Parent then
            if Runtime.isFixedPart(part) or isMapPart(part) then
                pcall(writeCollide, part, true, true)
            elseif rec.collide ~= nil then
                pcall(writeCollide, part, rec.collide, rec.touch)
            end
        end
    end
    PreFreeze.frozenNum = 0
    PreFreeze.newQueue = {}
    PreFreeze.restoreGhosts()
end

-- Stopped parts stay SOLID: if the loose guard had ghosted this part, put its
-- original CanCollide/CanTouch back and drop the loose record.
local function unGhostStoppedPart(part)
    local rec = looseGhosted[part]
    if not rec then return end
    looseGhostedNum = math.max(0, looseGhostedNum - 1)
    looseGhosted[part] = nil
    if part.Parent then
        releaseGhostedCollide(part, rec, Runtime.isFixedPart(part))
    end
end

-- Push a SMALL spawned hazard that is inside touching distance out to
-- StopPushClear studs of horizontal clearance. Only hazards are ever passed
-- here (the caller checks stopHazard first), so map slabs, houses, floors and
-- other world geometry are never moved. No upward teleport: horizontal plus a
-- 2-stud lift.
local function pushPartClear(part, myPos)
    local pSize = part.Size.Magnitude
    if pSize > CONFIG.StopPushMaxSize then return end
    local p = part.Position
    local dx, dy, dz = p.X - myPos.X, p.Y - myPos.Y, p.Z - myPos.Z
    if dy < -1.5 then return end
    local d = math.sqrt(dx * dx + dy * dy + dz * dz)
    local need = pSize * 0.5 + CONFIG.StopPushClear
    if d >= need then return end
    -- never shove a hazard toward/through another player
    if nearOtherPlayer(p, need + 4) then return end
    local hd = math.sqrt(dx * dx + dz * dz)
    local nx, nz
    if hd < 0.01 then
        nx, nz = 1, 0
    else
        nx, nz = dx / hd, dz / hd
    end
    local tx = myPos.X + nx * need
    local ty = p.Y + 2
    local tz = myPos.Z + nz * need
    pcall(function()
        part.CFrame = CFrame.new(tx, ty, tz) * part.CFrame.Rotation
    end)
end

-- Stop one unanchored BasePart: zero its motion and neutralise driving movers.
-- Spawned hazards may additionally be pinned (solid anchored) by tryPinPart;
-- map/world parts are NEVER anchored here, so gravity keeps acting and the
-- map cannot float. Returns true when this call actually pinned a hazard.
local function stopUnanchoredPart(part, now, charSet, myRoot, myPos, doPin)
    myPos = myPos or myRoot.Position
    local hazard = isHazardPart(part)
    if not frozenParts[part] then
        if hazard then pushPartClear(part, myPos) end
        pcall(zeroPartMotion, part)
        neutralizePartMovers(part, now)
    end
    stopHotUntil = math.max(stopHotUntil, now + CONFIG.StopAlertHold)
    stopLockUntil = math.max(stopLockUntil, now + CONFIG.StopLockHold)
    -- Storm lag: during a debris storm never re-assert the wide stop claim for
    -- slow hazards/stops; keep the small storm claim and re-assert it slower.
    -- Only a real fast attack (Super Ring) earns the wide claim.
    local stormQuiet = stormActive and now >= fastAlertUntil
    local claimRadius = stormQuiet and CONFIG.StormSimRadius or CONFIG.StopClaimRadius
    local claimEvery = stormQuiet and 0.25 or 0.08
    if (now - lastSimClaim) >= claimEvery then
        -- Super Ring-style claim around OUR root (never workspace focus)
        applySimClaim(myRoot, claimRadius)
        lastSimClaim = now
    end
    local pinnedNow = false
    if doPin and hazard and not frozenParts[part] then
        if tryPinPart(part, now, charSet, true) then
            pinnedNow = true
        end
    end
    -- keep a pinned/stopped hazard solid. A driven map part keeps its ghost:
    -- our CanCollide=false is often the only thing stopping a replicated
    -- 1000 studs/s body from hitting us, and restoring collision here handed
    -- the contact right back while the remote driver kept pushing.
    if hazard then
        unGhostStoppedPart(part)
    end
    local lastStop = stopRecent[part]
    if not lastStop or (now - lastStop) > 2 then
        stats.stops = stats.stops + 1
    end
    stopRecent[part] = now
    return pinnedNow
end

-- Bounded sweep over parts that carry driving movers seen by DescendantAdded
-- (and seeded at load). Catches aimed BodyForce/VectorForce/velocity map parts
-- without a wide box query and keeps working inside storm mode.
local lastMoverSweep = 0
local function sweepWatchedMovers(now, myChar, myRoot, myPos, charSet)
    if (now - lastMoverSweep) < 0.35 then return 0 end
    lastMoverSweep = now
    local stopped = 0
    local checked = 0
    local mx, my, mz = myPos.X, myPos.Y, myPos.Z
    local maxDist2 = 110 * 110
    for part in pairs(Runtime.moverParts) do
        if not part.Parent then
            Runtime.moverParts[part] = nil
        elseif not Runtime.isFixedPart(part) and checked < 384 then
            checked = checked + 1
            if not isCharDescendant(part, charSet) and not underHumanoid(part) then
                local pp = part.Position
                local ddx, ddy, ddz = pp.X - mx, pp.Y - my, pp.Z - mz
                if ddx * ddx + ddy * ddy + ddz * ddz <= maxDist2
                    and Runtime.moverAimsAt(part, mx, my, mz) then
                    local coolUntil = stopCooldown[part]
                    if not (coolUntil and now < coolUntil and now >= fastAlertUntil) then
                        stopUnanchoredPart(part, now, charSet, myRoot, myPos, false)
                        stopped = stopped + 1
                    end
                end
            end
        end
    end
    return stopped
end

local function scanStopIncoming(myChar, myRoot)
    if not CONFIG.StopIncomingGuard or not CONFIG.Enabled then return end
    local now = os.clock()
    local fastNow = now < fastAlertUntil
    local stormQuiet = stormActive and not fastNow
    local floodedStop = Runtime.isFlooded()
    local interval
    if floodedStop then
        interval = 0.5
    else
        interval = stormQuiet and CONFIG.StormStopInterval or CONFIG.StopInterval
    end
    if (now - lastStopScan) < interval then return end
    lastStopScan = now
    if not myRoot.Parent then return end
    -- flooded field: skip the spatial stop query and its 500-part walk whole
    -- (it cost 8-10 ms per call at 800 unanchored parts). Contact is covered
    -- by the every-frame near ghost watch and the spear tripwire; mover-driven
    -- attacks are still caught by the bounded mover sweep.
    if floodedStop then
        sweepWatchedMovers(now, myChar, myRoot, myRoot.Position, buildCharSet())
        return
    end
    -- quiet storm + a large tracked field: the spatial stop query over
    -- hundreds of parts cost ~5-11 ms per call while contact is already fully
    -- covered by the near watch, loose scan and spear watch. Skip it until
    -- the field thins or a real fast attack leaves quiet storm.
    if stormQuiet and (spearWatchedNum > 120 or looseScanParts > 120) then
        return
    end
    if stopParamsChar ~= myChar then
        stopParamsChar = myChar
        stopParams = OverlapParams.new()
        stopParams.FilterType = Enum.RaycastFilterType.Exclude
        stopParams.MaxParts = CONFIG.StopMaxParts
        stopFilterVersion = -1
    end
    if stopFilterVersion ~= queryFilterVersion then
        stopFilterVersion = queryFilterVersion
        stopParams.FilterDescendantsInstances = queryFilterChars
    end
    -- In a quiet storm the wide stop box never opens: stops stay in the small
    -- calm box at StormStopInterval even while stopHotUntil is live (hazards
    -- kept extending it before, so the giant box ran back-to-back through the
    -- whole disaster). A real fast attack still opens the wide box at full rate.
    local activeBox = fastNow or (not stormActive and (now < stopHotUntil or now < stopLockUntil))
    local range = activeBox and CONFIG.StopRange
        or (stormQuiet and CONFIG.StormStopRange or CONFIG.StopCalmRange)
    local stHeight = activeBox and CONFIG.StopHeight
        or (stormQuiet and CONFIG.StormStopHeight or CONFIG.StopCalmHeight)
    local tQ = os.clock()
    local okQ, parts = pcall(function()
        return workspace:GetPartBoundsInBox(myRoot.CFrame,
            Vector3.new(range * 2, stHeight * 2, range * 2), stopParams)
    end)
    mark("stopQuery", tQ)
    if not okQ or type(parts) ~= "table" then return end

    local tW = os.clock()
    local myPos = myRoot.Position
    local myVel = myRoot.AssemblyLinearVelocity
    local myVelX, myVelY, myVelZ = myVel.X, myVel.Y, myVel.Z
    local myX, myY, myZ = myPos.X, myPos.Y, myPos.Z
    local charSet = buildCharSet()
    local wasHot = now < stopHotUntil
    local stoppedNow = sweepWatchedMovers(now, myChar, myRoot, myPos, charSet)
    local heldNow = 0
    local pins = 0
    local movers = Runtime.moverParts
    local count = #parts
    local startIdx = 1
    if stormQuiet and count > 0 then
        startIdx = ((Runtime.stopWalkCursor or 0) % count) + 1
    end
    local processed = 0

    for k = 0, count - 1 do
        local part = parts[((startIdx - 1 + k) % count) + 1]
        if part.Parent then
            local pinned = frozenParts[part]
            if Runtime.isFixedPart(part) then
                -- anchored geometry dominates the box walk in a built-up map:
                -- no ancestor/character walk for those parts at all. Native
                -- anchored geometry is left exactly as the game authored it;
                -- only a ghost of ours that became anchored is restored.
                if looseGhosted[part] then unGhostStoppedPart(part) end
                if pinned and stopPinned[part] then
                    -- still held: counted for the ON log
                    heldNow = heldNow + 1
                end
            elseif not isCharDescendant(part, charSet) then
                if not pinned and stopPinned[part] then
                    stopPinned[part] = nil
                    stopPinnedNum = math.max(0, stopPinnedNum - 1)
                end
                -- size first: map slabs/houses are rejected before any position
                -- or velocity read
                -- Only spawned hazards and parts carrying a registered mover
                -- can ever be stopped here (allowStop = hazard or moverAim;
                -- moverAim requires a mover child). Natural unanchored debris
                -- has neither, so it is skipped before any position/velocity
                -- or CFrame math: a flood of thousands of loose parts is then
                -- just a table lookup per part.
                local hazard = isHazardPart(part)
                local driven = movers[part] or stopDriven[part] or pinned
                local pSize = part.Size.Magnitude
                if pSize <= CONFIG.StopMaxHazardSize and (hazard or driven) then
                local pos = part.Position
                local relx, rely, relz = pos.X - myX, pos.Y - myY, pos.Z - myZ
                local surface = math.sqrt(relx * relx + rely * rely + relz * relz) - pSize * 0.5
                -- quiet storm: a hazard far outside freeze reach is skipped
                -- whole; the near watch ghosts everything at contact range
                if stormQuiet and not driven and not frozenParts[part]
                    and surface > CONFIG.StopPinRange then
                    hazard = false
                end
                if hazard or driven then
                -- displacement speed catches CFrame-driven followers whose
                -- velocity properties read ~0 between replicated updates
                local prev = stopLastPos[part]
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
                    stopLastPos[part] = {x = pos.X, y = pos.Y, z = pos.Z, at = now}
                end
                local lin = part.AssemblyLinearVelocity
                local sp = lin.Magnitude
                local vx, vy, vz = lin.X, lin.Y, lin.Z
                if dispSp > sp then
                    vx, vy, vz, sp = dispX, dispY, dispZ, dispSp
                end
                local minSp = pSize >= CONFIG.StopBigSize and CONFIG.StopBigMinSpeed
                    or CONFIG.StopMinSpeed
                local rvx, rvy, rvz = vx - myVelX, vy - myVelY, vz - myVelZ
                local rv2 = rvx * rvx + rvy * rvy + rvz * rvz
                local moving = sp >= minSp
                -- trajectory collision prediction (used for spawned hazards
                -- and as a cue to inspect a map part for driving movers; a
                -- natural falling map part by itself is never stopped)
                local trajAim = false
                if rv2 >= minSp * minSp then
                    local tCA = -(relx * rvx + rely * rvy + relz * rvz) / rv2
                    if tCA >= 0 and tCA <= CONFIG.StopHorizon then
                        local cx, cy, cz = relx + rvx * tCA, rely + rvy * tCA, relz + rvz * tCA
                        local rad = pSize * 0.5 + 4
                        if cx * cx + cy * cy + cz * cz <= rad * rad then
                            trajAim = true
                        end
                    end
                end
                -- Non-hazard map/vehicle machinery next to another player is
                -- left alone: neutralising its mover would stick their ride.
                local skipMoverStop = false
                if not hazard and pSize >= CONFIG.StopAimSize
                    and (trajAim or surface < CONFIG.StopAimRange
                        or surface <= CONFIG.StopCloseRadius) then
                    skipMoverStop = nearOtherPlayer(part.Position, pSize * 0.5 + 12)
                end
                -- tpua signature: an ACTIVE BodyPosition/AlignPosition goal
                -- sitting on or near the character, even while the part drifts
                -- slowly. Disabled/zeroed movers (already neutralised) do not
                -- count, so a stopped map part is left to fall under gravity.
                local moverAim = false
                if pSize >= CONFIG.StopAimSize
                    and surface < CONFIG.StopAimRange then
                    if Runtime.moverAimsAt(part, myX, myY, myZ) then
                        moverAim = true
                        -- aimed at us: do not leave it running just because
                        -- another player happens to be nearby
                        skipMoverStop = false
                    end
                end
                -- other constraint/velocity movers on a map part that is on a
                -- collision course or close (tpua custom variants). A natural
                -- falling map part with no active mover is left to gravity.
                if not hazard and not moverAim and not skipMoverStop
                    and (trajAim or surface <= CONFIG.StopCloseRadius)
                    and pSize >= CONFIG.StopAimSize then
                    if neutralizePartMovers(part, now) then moverAim = true end
                end
                local coolUntil = stopCooldown[part]
                local cooling = coolUntil and now < coolUntil and now >= fastAlertUntil
                local closeMoving = moving and surface <= CONFIG.StopCloseRadius
                local approaching = false
                if moving and rv2 > 0 then
                    approaching = -(relx * rvx + rely * rvy + relz * rvz) > 0
                end
                local touching = hazard and surface <= 2
                -- ONLY spawned hazards and parts actively driven at us are
                -- stopped. Natural map collapse is never stopped or pinned,
                -- in or out of a storm: it falls to gravity so the map cannot
                -- hang in midair.
                local allowStop = hazard or moverAim
                if not cooling and allowStop
                    and (trajAim or moverAim or closeMoving or approaching or touching) then
                    local doPin = hazard and pins < CONFIG.StopPinsPerScan
                        and surface <= CONFIG.StopPinRange
                    local didPin = stopUnanchoredPart(part, now, charSet, myRoot, myPos, doPin)
                    if didPin then pins = pins + 1 end
                    stoppedNow = stoppedNow + 1
                end
                end
                end
            end
        end
        -- quiet storm: cap the walk to ~1.5 ms and resume where it stopped
        -- next scan, so a flood of hazard-tagged parts can never own a frame
        if stormQuiet then
            processed = processed + 1
            if processed >= 32 and (processed % 32) == 0
                and (os.clock() - tW) > 0.0015 then
                Runtime.stopWalkCursor = ((startIdx - 1 + k) % count) + 1
                break
            end
        end
    end
    if not stormQuiet and count > 0 then Runtime.stopWalkCursor = 0 end
    if stoppedNow > 0 then stats.stopThreats = stats.stopThreats + 1 end
    if stoppedNow > 0 and not wasHot then
        -- stop guard hot spell: separate from fastAlertUntil so a slow
        -- snowball field does not hold the expensive 33 Hz fast loose scan on
        stats.stopAlerts = stats.stopAlerts + 1
        if CONFIG.Verbose then
            local claimShown = (stormActive and now >= fastAlertUntil)
                and CONFIG.StormSimRadius or CONFIG.StopClaimRadius
            print(string.format("[AntiFling] stop guard ON (%d stopped, %d held, claim %d)",
                stoppedNow, heldNow, claimShown))
        end
    end
    mark("stopWalk", tW)
end

-- Velocity pattern of a real fast attack (driven parts, a Super Ring) versus a
-- plain gravity free-fall. A disaster drops map debris straight down for
-- seconds and that reaches FastThreatSpeed too; if vertical free-fall counted
-- as an attack it kept the fast guard (wide 33 Hz box, 64+ stud claim) hot
-- through the whole storm and re-created the exact lag storm mode removes.
-- Attack speed is horizontal or upward drive, or fast spin.
local function isFastAttackVector(v)
    local fh = CONFIG.FastThreatHorizontal
    return v.Y >= CONFIG.FastThreatSpeed
        or (v.X * v.X + v.Z * v.Z) >= fh * fh
end

-- Single ghost writer for the loose/targeted part guard: record original
-- collision on first ghost, keep the record's lastSeen fresh while the part is
-- still a threat, and only write when the engine currently shows it solid.
local function ghostLoosePart(part, now, bodyChecked, measuredSpeed)
    -- anchored geometry is a wall/floor by definition, never fling debris and
    -- NEVER ghosted (that turned real map geometry into local noclip)
    if Runtime.isFixedPart(part) then return end
    -- never ghost ANY part of our own rig (CollisionPart is the only collider
    -- in this game; disabling it drops us through the spawn platform)
    if player.Character and part:IsDescendantOf(player.Character) then return end
    -- every character rig belongs to a player, never to the loose-part guard,
    -- even when the caller passed bodyChecked: query filters can trail a fresh
    -- respawn and ghosting a rig collider drops a player through the floor
    if underHumanoid(part) then return end
    -- All unanchored parts near the player are ghosted: map props, debris,
    -- driven Super Ring parts, spawned hazards. Anchored geometry is the solid
    -- world and is handled above; the one slow floor part under the feet is
    -- protected by the near watch (isStandingSupport) before this is called.
    local rec = looseGhosted[part]
    if not rec then
        rec = {collide = part.CanCollide, touch = part.CanTouch, lastSeen = now,
            speed = measuredSpeed}
        looseGhosted[part] = rec
        looseGhostedNum = looseGhostedNum + 1
    elseif measuredSpeed then
        rec.speed = measuredSpeed
    end
    rec.lastSeen = now
    if part.CanCollide or part.CanTouch then
        Runtime.noteWorldGhost(part)
        pcall(writeNoCollide, part)
    end
end

local function scanLooseParts(myChar, myRoot)
    if not CONFIG.Enabled or not CONFIG.LoosePartGuard then return end
    local now = os.clock()
    local flooded = Runtime.isFlooded and Runtime.isFlooded() or false

    -- restore parts that stopped being fast (or were destroyed) a while ago
    local expired = {}
    for part, rec in pairs(looseGhosted) do
        if not part.Parent then
            table.insert(expired, part)
        elseif Runtime.isFixedPart(part) then
            -- anchored or fixed-to-anchored parts cannot be flung; never keep
            -- them ghosted (that was the noclip-through-anchored-thing bug)
            table.insert(expired, part)
        elseif (now - rec.lastSeen) > CONFIG.LooseGhostExpire then
            -- once out of the near watch, slow parts go back to solid world.
            -- Map ground under the player's feet is restored immediately by
            -- the near loop; here the expiry timer only fires after the part
            -- has been left behind.
            local slowMap = false
            if isMapPart(part) or isStandingSupport(part, myRoot.Position) then
                local okV, v2 = pcall(function()
                    local lv = part.AssemblyLinearVelocity
                    return lv:Dot(lv)
                end)
                local ms = CONFIG.GhostAllMaxSpeedForSupport
                slowMap = okV and v2 < ms * ms
            end
            if slowMap then
                table.insert(expired, part)
            else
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
    end
    for _, part in ipairs(expired) do
        local rec = looseGhosted[part]
        if rec then looseGhostedNum = math.max(0, looseGhostedNum - 1) end
        looseGhosted[part] = nil
        if rec and part.Parent then
            releaseGhostedCollide(part, rec, Runtime.isFixedPart(part))
        end
    end

    if looseParamsChar ~= myChar then
        looseParamsChar = myChar
        looseParams = OverlapParams.new()
        looseParams.FilterType = Enum.RaycastFilterType.Exclude
        looseParams.MaxParts = 384 -- 96 saturated in NDS (174 parts live in the 40x30x40 box)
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
        if stormActive and (now >= fastAlertUntil or flooded) then
            -- storm (quiet or a flooded debris field): a small box is plenty;
            -- the near watch handles contact and the wide spear watch samples
            -- fast attackers. A 112x80x112 box over hundreds of parts was the
            -- biggest single query cost in the flood.
            looseParams.MaxParts = 192
            boxSize = Vector3.new(32, 24, 32)
        elseif fastActive then
            looseParams.MaxParts = CONFIG.FastGuardMaxParts
            boxSize = Vector3.new(CONFIG.FastGuardRange * 2, CONFIG.FastGuardHeight * 2,
                CONFIG.FastGuardRange * 2)
        else
            looseParams.MaxParts = 384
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
    for i = 1, #looseParts do
        local p = looseParts[i]
        -- ghosted parts include player rigs; a crowd of 20 standing still is
        -- 300 unanchored parts and must never read as a storm. A fresh
        -- respawn can sit outside the 0.5 s query filter, so check the
        -- Humanoid ancestor directly instead of trusting charSet alone.
        if p.Parent and not Runtime.isFixedPart(p) and not ghosted[p] and not underHumanoid(p) then
            unanchoredInBox = unanchoredInBox + 1
            -- collapsing map geometry is not an attack: a disaster throwing
            -- tower floors at 1500 studs/s must not re-arm the fast guard and
            -- force 33 Hz wide scans over hundreds of parts. In a flooded
            -- field skip the velocity read here entirely; the near watch and
            -- spear watch carry the drive-attack tripwire.
            if not flooded and not isMapPart(p) then
                local pv = p.AssemblyLinearVelocity
                if pv:Dot(pv) >= CONFIG.FastThreatSpeed * CONFIG.FastThreatSpeed
                    and isFastAttackVector(pv) then
                    fastInBox = fastInBox + 1
                end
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
    updateStorm(math.max(unanchoredInBox, flooded and spearWatchedNum or 0), now)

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
    -- pin budget: always bounded per scan now (hazards only). Even a debris
    -- field of spawned hazards cannot call GetConnectedParts on hundreds of
    -- parts in one frame; 4 per scan at 33 Hz / storm cadence is plenty.
    local pinBudget = CONFIG.FreezePinsPerScan
    local pinsPinned = 0
    local quietStorm = stormActive and (now >= fastAlertUntil or flooded)
    for _, part in ipairs(looseParts) do
        -- anchored parts cannot be flung: no physics, no assembly to drag you.
        -- Walking them was the bulk of this scan in a built-up map, where most
        -- of the box is static geometry (16.7 ms of CPU at 20-33 Hz measured).
        -- Native anchored geometry is untouched; only our own ghost record is
        -- restored if the server anchored the part while we held it ghosted.
        if part.Parent and Runtime.isFixedPart(part) then
            if looseGhosted[part] then unGhostStoppedPart(part) end
        elseif part.Parent and not ghosted[part] and not underHumanoid(part) then
            -- Storm fast path: in a quiet storm EVERY unanchored part in the
            -- box (map debris, loose props, spawned clutter) only gets a
            -- velocity read here. The CFrame/rotation/displacement math and
            -- hazard pin work below is skipped whole: contact range is ghosted
            -- by the near watch every refresh, hazards cannot hurt while
            -- ghosted, and a real fast attack suspends storm mode entirely,
            -- dropping back to the full scan.
            if quietStorm then
                local mv = part.AssemblyLinearVelocity
                local mspeed = mv.Magnitude
                if mspeed > looseMaxSpeed then looseMaxSpeed = mspeed end
                -- a driven horizontal/upward fast attack suspends storm
                -- stand-down immediately; plain vertical debris fall does not
                if mspeed >= CONFIG.FastThreatSpeed and isFastAttackVector(mv)
                    and now >= fastAlertUntil then
                    fastAlertUntil = now + CONFIG.FastAlertHold
                    stats.fastAlerts = stats.fastAlerts + 1
                end
                local mrec = looseGhosted[part]
                if mrec then mrec.speed = mspeed end
                if mspeed > CONFIG.LooseGhostSpeed and not flooded and not (
                    stopRecent[part] and (now - stopRecent[part]) < 0.5
                    and frozenParts[part] ~= nil) then
                    ghostLoosePart(part, now, true, mspeed)
                end
            else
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
                    dispLinVel = deltaPos / dt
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
                    local dispAtVictim = (dispLinVel + ax:Cross(offset) * angRate).Magnitude
                    local dispSpin = dispLinVel.Magnitude + angRate * lever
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
            local ghostRec = looseGhosted[part]
            if ghostRec then ghostRec.speed = speed end
            -- only horizontal/upward driven speed, spin or displacement counts
            -- as a fast ATTACK; straight vertical debris fall does not suspend
            -- storm stand-down
            local fastAttack = false
            if speed >= CONFIG.FastThreatSpeed then
                fastAttack = isFastAttackVector(linVel)
                    or (angVel.Magnitude * lever) >= CONFIG.FastThreatSpeed
                    or (dispLinVel.Magnitude >= CONFIG.FastThreatHorizontal
                        and isFastAttackVector(dispLinVel))
            end
            if fastAttack and now >= fastAlertUntil then
                fastAlertUntil = now + CONFIG.FastAlertHold
                stats.fastAlerts = stats.fastAlerts + 1
            elseif fastAttack then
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
            -- a part the stop guard just stopped stays SOLID (no noclip on
            -- stopped parts); displacement from before the stop must not
            -- immediately ghost it again
            -- only a part that is actually HELD (anchored pin / frozen hazard)
            -- stays solid. A driven map part the stop guard zeroed this tick is
            -- re-accelerated by its remote driver; refusing to ghost it for
            -- 0.5 s left it solid at attack speed for the whole stop cooldown,
            -- which is how targeted parts landed.
            local stoppedAt = stopRecent[part]
            local recentlyStopped = stoppedAt and (now - stoppedAt) < 0.5
                and (Runtime.isFixedPart(part) or frozenParts[part] ~= nil)
            local shouldGhost = (not recentlyStopped) and (speed > CONFIG.LooseGhostSpeed
                or (speed > closeSpeed
                    and surfaceDist < closeDist))
            if shouldGhost then
                ghostLoosePart(part, now, true, speed)
            end

            -- freeze-pin fast path: only freshly spawned HAZARDS near YOU may
            -- be pinned (snow/lava/acid/tpua blocks). Map/world debris is never
            -- anchored; isHazardPart clears any stale tag on map containers.
            -- Storm still pins genuine hazards (bounded per scan, hard expiry).
            if CONFIG.FreezeEnabled and isHazardPart(part)
                and not Runtime.isFixedPart(part) and not frozenParts[part] then
                local coolUntil = stopCooldown[part]
                local cooling = coolUntil and now < coolUntil and now >= fastAlertUntil
                if not cooling then
                    if offset.Magnitude < CONFIG.FreezeRadius then
                        -- strong freeze: any moving spawned hazard inside the
                        -- freeze radius is pinned solid (down to StopMinSpeed)
                        if speed >= CONFIG.StopMinSpeed then
                            if pinsPinned < pinBudget then
                                if tryPinPart(part, now, charSet) then pinsPinned = pinsPinned + 1 end
                            end
                        end
                    elseif speed > CONFIG.FastThreatSpeed then
                        local pv = dispLinVel.Magnitude > linVel.Magnitude and dispLinVel or linVel
                        local pvH = Vector3.new(pv.X, 0, pv.Z)
                        if pvH.Magnitude > CONFIG.FastThreatSpeed then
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
        end
    end
    mark("looseWalk", tWalk)
end

-- ============ FREEZE-PIN (hazard-only, local player only) ============
-- A freshly spawned unanchored HAZARD (snow/lava/acid/tpua block) within
-- FreezeRadius of YOU is anchored solid in place and held against drift.
-- Map/world geometry is NEVER pinned, so the map can never float. Player
-- rigs are NEVER pinned, and other players are not touched or held around:
-- hazards near another player are skipped by tryPinPart and any hazard pin
-- someone walks up to is released, so nobody else gets frozen/stuck.
-- Release: hard FreezeMaxHold deadline (never extended), map ancestry, near
-- another player, or toggle-off/shutdown. Local-only: only a part's network
-- owner replicates.
local freezeParams = nil
-- displacement-keyed result cache: the wide box is the most expensive query in
-- this script, and the room around you changes far more slowly than the scan
-- cadence assumed
local freezeCachedParts, freezeCachedAt, freezeCachedPos = nil, 0, nil

local function holdFrozenParts(myRoot)
    if not CONFIG.FreezeEnabled then return end
    if frozenCountNum <= 0 and not next(frozenParts) then return end
    local now = os.clock()
    if Runtime.isFlooded() then
        -- flooded field: stop pinning/holding; drain existing pins in bounded
        -- batches and unanchor them back to gravity. No near-player/drift walk.
        local batch = {}
        local n = 0
        for part in pairs(frozenParts) do
            if n >= 24 then break end
            batch[#batch + 1] = part
            n = n + 1
        end
        for i = 1, #batch do
            local part = batch[i]
            local rec = frozenParts[part]
            local wasStopPinned = stopPinned[part] ~= nil
            frozenParts[part] = nil
            if rec and rec.hazard then
                stopHazardPins = math.max(0, stopHazardPins - 1)
            end
            if wasStopPinned then
                stopPinned[part] = nil
                stopPinnedNum = math.max(0, stopPinnedNum - 1)
            end
            if rec then
                local cooldown = (wasStopPinned or stopDriven[part])
                    and CONFIG.StopPinCooldown or CONFIG.FreezeReleaseCooldown
                stopCooldown[part] = now + cooldown
                if part.Parent and not isMapPart(part) then
                    pcall(function() part.Anchored = rec.origAnchored end)
                end
            end
        end
        frozenCountNum = math.max(0, frozenCountNum - n)
        return
    end
    if stormActive and now >= fastAlertUntil and stopHazardPins == 0 then return end
    -- Every pin has a HARD deadline (rec.expires = firstAt + FreezeMaxHold).
    -- Nothing extends it: a held hazard is re-pinned only after it drops and
    -- its release cooldown ends, and no map/world part can ever be held.
    local expired = {}
    for part, rec in pairs(frozenParts) do
        local pp = part.Parent
        if not pp then
            table.insert(expired, part)
        else
            local badParent = false
            if rec.parent ~= pp then
                -- parent changed since pin: re-check the cheap rig test only
                -- then. The check used to run on every held part every 0.1 s
                -- (IsA + FindFirstChildOfClass across hundreds of pins).
                rec.parent = pp
                if underHumanoid(part) then
                    badParent = true
                end
            end
            if not badParent and isMapPart(part) then
                -- never keep any map/ground geometry anchored, even if a stale
                -- tag somehow reached the registry
                stopHazard[part] = nil
                badParent = true
            end
            if not badParent and rec.hazard
                and nearOtherPlayer(part.Position, part.Size.Magnitude * 0.5 + 12) then
                -- another player walked up to a pinned hazard: release it to
                -- gravity instead of leaving a solid floating block at them
                badParent = true
            end
            if badParent then
                if not isMapPart(part) then
                    pcall(function() part.Anchored = rec.origAnchored end)
                end
                table.insert(expired, part)
            else
                -- drift detection used to read part.CFrame and FuzzyEq it (a fresh
                -- CFrame userdata plus a CFrame dot per part per heartbeat). The
                -- only drift that matters is someone un-anchoring or moving the
                -- part we already hold: a single Anchored read answers that, with
                -- no allocation.
                local drifted = not part.Anchored
                local expires = rec.expires or ((rec.at or now) + CONFIG.FreezeMaxHold)
                if now >= expires then
                    -- hard deadline reached: always drop back to gravity
                    if not isMapPart(part) then
                        pcall(function() part.Anchored = rec.origAnchored end)
                    end
                    table.insert(expired, part)
                elseif drifted then
                    pcall(pinPartProps, part, rec.cf)
                end
            end
        end
    end
    for _, part in ipairs(expired) do
        local rec = frozenParts[part]
        local wasStopPinned = stopPinned[part] ~= nil
        frozenParts[part] = nil
        if rec and rec.hazard then
            stopHazardPins = math.max(0, stopHazardPins - 1)
        end
        if wasStopPinned then
            stopPinned[part] = nil
            stopPinnedNum = math.max(0, stopPinnedNum - 1)
        end
        if rec then
            local cooldown = (wasStopPinned or stopDriven[part])
                and CONFIG.StopPinCooldown or CONFIG.FreezeReleaseCooldown
            stopCooldown[part] = now + cooldown
        end
    end
    frozenCountNum = math.max(0, frozenCountNum - #expired)
end

local function freezeScan(myChar, myRoot)
    if not CONFIG.Enabled or not CONFIG.FreezeEnabled then return end
    local now = os.clock()
    if stormActive and now >= fastAlertUntil then return end
    if not freezeParams then
        freezeParams = OverlapParams.new()
        freezeParams.FilterType = Enum.RaycastFilterType.Exclude
        freezeParams.MaxParts = 384 -- 160 saturated in NDS; every returned part is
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
        freezeParams.MaxParts = 384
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

    -- Target only YOUR root; other players are never frozen or held around.
    local charSet = buildCharSet()
    local frozenCount = frozenCountNum
    local fr2 = CONFIG.FreezeRadius * CONFIG.FreezeRadius
    local myPos = myRoot.Position
    local pinnedNow = 0 -- per-scan pin budget: pinning is the expensive half

    for _, part in ipairs(parts) do
        if pinnedNow >= CONFIG.FreezePinsPerScan then break end
        if part.Parent and not Runtime.isFixedPart(part) and not frozenParts[part] and not ghosted[part]
            and frozenCount < CONFIG.FreezeMaxParts and isHazardPart(part)
            and not (stopCooldown[part] and now < stopCooldown[part] and now >= fastAlertUntil)
            and not isCharDescendant(part, charSet) then
            local pp = part.Position
            local dx, dy, dz = pp.X - myPos.X, pp.Y - myPos.Y, pp.Z - myPos.Z
            if (dx * dx + dy * dy + dz * dz) < fr2 then
                -- Strong freeze: any genuinely spawned unanchored hazard in
                -- motion near YOU (down to StopMinSpeed, including slow lava or
                -- CFrame drift) is pinned solid, bounded by the hard expiry.
                local pvMag = part.AssemblyLinearVelocity.Magnitude
                if pvMag < CONFIG.LooseArmSpeed then
                    pvMag = pvMag + part.AssemblyAngularVelocity.Magnitude * CONFIG.AngularRadiusFactor
                end
                if pvMag >= CONFIG.StopMinSpeed and tryPinPart(part, now, charSet) then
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
        flingStuckSince = 0
        flingRescueAttempts, flingRescueAt = 0, 0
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
local lastRootsRefresh = 0

Runtime.refreshPlayerRoots = function()
    local now = os.clock()
    if lastRootsRefresh > 0 and (now - lastRootsRefresh) < 0.5 then return end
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
    Runtime.cachedPlayerRoots = list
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
    Runtime.refreshPlayerRoots()
    local myPos = myRoot.Position
    for _, entry in ipairs(Runtime.cachedPlayerRoots) do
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

-- ============ TARGETED-PART GUARD (spear watch) ============ --
-- Super Ring / driven unanchored parts aimed at one player: the attacker owns
-- the part and moves it 30-66 studs in a single frame at ~1000 studs/s, so a
-- box scan that sees it only after it is inside 20 studs, or on the storm
-- cadence, can miss the frame before contact. This watch refreshes its part
-- list on a short cadence, then checks every watched part EVERY FRAME BEFORE
-- PHYSICS (RunService.PreSimulation): any unanchored part moving faster than
-- SpearMinSpeed, or jumping farther than SpearJumpDelta in one frame, is
-- ghosted on this client the same frame it moved. Local collision writes only;
-- no anchors, no position writes, map untouched.
local spearWatch = setmetatable({}, {__mode = "k"}) -- part -> {x,y,z,at,seen}
local spearWatchedNum = 0
-- Flooded field: a storm with hundreds of unanchored parts around the player.
-- Every wide spatial query and every full per-part walk backs off to a
-- bounded/cheap cadence here, even while loose parts are colliding fast; the
-- near-box ghost watch and the spear velocity tripwire remain the safety net.
Runtime.isFlooded = function()
    return stormActive and (stormUnanchored >= 96 or looseScanParts >= 160
        or spearWatchedNum >= 240)
end
local spearQueryParams = nil
local spearFilterVersion = -1
local lastSpearQuery = 0
local spearAlertUntil = 0
local spearNewQueue = {}

local speckNearParams = nil
local speckNearFilterVersion = -1
local speckCoreParams = nil
local speckCoreFilterVersion = -1

local function queueSpearCandidate(inst)
    if not CONFIG.SpearGuard and not CONFIG.GhostAllUnanchored then return end
    if not CONFIG.Enabled then return end
    if not inst:IsA("BasePart") or Runtime.isFixedPart(inst) then return end
    if underHumanoid(inst) then return end
    if #spearNewQueue < 128 then
        spearNewQueue[#spearNewQueue + 1] = inst
    end
end

-- Register a threat in the every-frame hot watch. Bounded by PreFreezeHotLimit;
-- once a part is in here it is re-asserted non-collide before physics every
-- frame until PreFreezeHotHold passes without a fresh threat sighting.
function PreFreeze.markHot(part, now)
    if PreFreeze.hot[part] == nil then
        if PreFreeze.hotNum >= CONFIG.PreFreezeHotLimit then return end
        PreFreeze.hotNum = PreFreeze.hotNum + 1
    end
    PreFreeze.hot[part] = now
end

-- Restore every loose ghost held by the every-frame shield and clear the hot
-- watch (toggle-off, shutdown, feature release).
function PreFreeze.restoreGhosts()
    for part in pairs(PreFreeze.hot) do
        PreFreeze.hot[part] = nil
    end
    PreFreeze.hotNum = 0
end

-- Keep the hot watch honest: an entry that became Anchored is map geometry
-- now, so drop it from the ghost registry and restore its original collision
-- (unGhostStoppedPart below does the write). Anchored parts are never ghosted.


-- Every-frame shield, run from PreFreeze.step before physics. Two bounded
-- passes over UNANCHORED parts only:
--   1. frozen parts: re-anchor if an owner write flipped Anchored off, and
--      re-assert non-collide (a replicated CanCollide=true from the attacker
--      must never stand for even one physics frame);
--   2. hot watch: every part a scan, queue or threat check flagged is
--      re-asserted non-collide every frame while it is close. Parts that turn
--      Anchored are dropped and restored solid.
-- No spatial query runs here: moving parts are found by the spear watch every
-- frame and by the bounded pre-freeze scan; resting props are left solid.
function PreFreeze.shield(myRoot, now)
    local tHot = os.clock()
    local frozenCount = 0
    local releasedMap = nil
    for part, rec in pairs(PreFreeze.frozen) do
        frozenCount = frozenCount + 1
        if frozenCount > 400 then break end
        if part.Parent then
            if Runtime.isFixedPart(part) or isMapPart(part) then
                -- anchored by the server: drop our hold at once and leave it
                -- anchored solid (never force no-collide on anchored geometry)
                if releasedMap == nil then releasedMap = {} end
                releasedMap[#releasedMap + 1] = part
            else
                -- held by pose reset (not by anchoring): re-zero motion and
                -- re-assert non-collide against replicated attacker writes
                pcall(Runtime.holdPreFreezePart, part, rec.cf)
                if part.CanCollide or part.CanTouch then
                    pcall(writeNoCollide, part)
                end
            end
        end
    end
    if releasedMap then
        for i = 1, #releasedMap do
            local part = releasedMap[i]
            local rec = PreFreeze.frozen[part]
            if rec then
                PreFreeze.frozen[part] = nil
                PreFreeze.frozenNum = math.max(0, PreFreeze.frozenNum - 1)
                PreFreeze.cooldownUntil[part] = os.clock() + CONFIG.PreFreezeCooldown
                if part.Parent then
                    pcall(writeCollide, part, true, true)
                end
            end
        end
    end
    if PreFreeze.hotNum > 0 then
        local hold = CONFIG.PreFreezeHotHold
        local stale = nil
        for part, at in pairs(PreFreeze.hot) do
            local fz = PreFreeze.frozen[part]
            if not part.Parent then
                if stale == nil then stale = {} end
                stale[#stale + 1] = part
            elseif fz then
                if Runtime.isFixedPart(part) or isMapPart(part) then
                    PreFreeze.frozen[part] = nil
                    PreFreeze.frozenNum = math.max(0, PreFreeze.frozenNum - 1)
                    PreFreeze.cooldownUntil[part] = now + CONFIG.PreFreezeCooldown
                    pcall(writeCollide, part, true, true)
                else
                    pcall(Runtime.holdPreFreezePart, part, fz.cf)
                    if part.CanCollide or part.CanTouch then pcall(writeNoCollide, part) end
                end
            elseif Runtime.isFixedPart(part) then
                -- server anchored a part we held ghosted: undo our own write
                -- only, never touch native anchored geometry
                unGhostStoppedPart(part)
                if stale == nil then stale = {} end
                stale[#stale + 1] = part
            elseif (now - at) > hold then
                if stale == nil then stale = {} end
                stale[#stale + 1] = part
            else
                local g = looseGhosted[part]
                if g then
                    if part.CanCollide or part.CanTouch then
                        pcall(writeNoCollide, part)
                    end
                    -- freshness comes only from markHot sightings; never
                    -- refresh here or a hot entry could never expire
                    g.lastSeen = now
                else
                    ghostLoosePart(part, now, true)
                end
            end
        end
        if stale then
            for i = 1, #stale do
                local p = stale[i]
                if PreFreeze.hot[p] then
                    PreFreeze.hot[p] = nil
                    PreFreeze.hotNum = math.max(0, PreFreeze.hotNum - 1)
                end
            end
        end
    end
    mark("preHot", tHot)
end

-- Pre-emptive freeze threat test. Returns true plus a priority (0 = already
-- inside the near radius, else time-to-contact in seconds). Near: any
-- unanchored part whose surface is within PreFreezeNearRadius of the root,
-- moving or not. Incoming: part motion predicts a closest approach inside the
-- hit margin before PreFreezeHorizon. Player velocity is left out so walking
-- toward a resting prop does not pin it unless it is inside the near radius.
-- Standing supports (slow floor under your feet) are never frozen.
function PreFreeze.wouldHit(part, px, py, pz, vx, vy, vz, rootPos)
    local rx, ry, rz = rootPos.X - px, rootPos.Y - py, rootPos.Z - pz
    local halfDiag = part.Size.Magnitude * 0.5
    local dist2 = rx * rx + ry * ry + rz * rz
    -- Static nearby props are never threats. Only motion makes a part a
    -- pre-freeze target; the old unconditional near-radius pass pinned and
    -- ghosted resting furniture/floor pieces, which turned them into noclip.
    if isStandingSupport(part, rootPos) then return false, 0 end
    local reach = CONFIG.PreFreezeRadius + halfDiag
    if dist2 > reach * reach then return false, 0 end
    local v2 = vx * vx + vy * vy + vz * vz
    local minSp = CONFIG.PreFreezeMinSpeed
    if v2 < minSp * minSp then return false, 0 end
    local closing = rx * vx + ry * vy + rz * vz
    if closing <= 0 then return false, 0 end
    local tca = closing / v2
    if tca > CONFIG.PreFreezeHorizon then return false, 0 end
    local cx, cy, cz = rx - vx * tca, ry - vy * tca, rz - vz * tca
    local hitRad = halfDiag + CONFIG.PreFreezeMargin
    if (cx * cx + cy * cy + cz * cz) <= hitRad * hitRad then return true, tca end
    return false, 0
end

function PreFreeze.threatLess(a, b) return a[2] < b[2] end

-- Classify one part for pre-emptive freeze; returns priority or nil. Reads
-- velocity (or displacement since the last scan for CFrame-driven parts)
-- only after the cheap near check fails.
function PreFreeze.threat(part, rootPos, charSet, now)
    if not part.Parent or Runtime.isFixedPart(part) then return nil end
    if PreFreeze.frozen[part] or frozenParts[part] then return nil end
    -- character rigs are NEVER ghosted, frozen or measured by this guard.
    -- Cheap cached Humanoid ancestor test; never trust query filters alone.
    if underHumanoid(part) then return nil end
    -- Pin skip/cooldown/size only restrict PINNING (PreFreeze.tryPin). They
    -- must never suppress threat classification and ghosting: an attacker
    -- welding ring parts to a rig or a rejected assembly put a part on skip
    -- for 1 s and the old early return here let it fly straight through the
    -- shield. Ghosting is stateless and idempotent, so keep classifying.
    local pos = part.Position
    -- deliberately no nearOtherPlayer rejection: a Super Ring orbits its
    -- attacker right next to the target, and a part being near another player
    -- is not a reason to let it hit us. The pin itself never touches rigs.

    local prev = PreFreeze.prev[part]
    local px, py, pz = pos.X, pos.Y, pos.Z
    local dvx, dvy, dvz, hasDisp = 0, 0, 0, false
    if prev then
        local dt = now - prev.at
        if dt > 0.004 then
            local inv = 1 / dt
            dvx, dvy, dvz = (px - prev.x) * inv, (py - prev.y) * inv, (pz - prev.z) * inv
            hasDisp = true
        end
        prev.x, prev.y, prev.z, prev.at = px, py, pz, now
    else
        PreFreeze.prev[part] = {x = px, y = py, z = pz, at = now}
    end

    local lv = part.AssemblyLinearVelocity
    local vx, vy, vz = lv.X, lv.Y, lv.Z
    if hasDisp then
        local dsp2 = dvx * dvx + dvy * dvy + dvz * dvz
        local vsp2 = vx * vx + vy * vy + vz * vz
        if dsp2 > vsp2 then
            vx, vy, vz = dvx, dvy, dvz
        end
    end
    local sp2 = vx * vx + vy * vy + vz * vz
    local lever = math.max(part.Size.Magnitude * 0.35, 0.5)
    local speedEst = math.sqrt(sp2)
    -- Map parts are included at every speed now: a slow prop driven into the
    -- player is a threat too, and the near watch already ghosts every unanchored
    -- part in reach. Pinning stays blocked for map parts in tryPin.
    local av = part.AssemblyAngularVelocity
    local rim = av.Magnitude * lever
    if rim > speedEst then speedEst = rim end
    local hit, prio = PreFreeze.wouldHit(part, px, py, pz, vx, vy, vz, rootPos)
    if hit then return prio, speedEst end
    -- Fast tangential movers (a ring orbiting us, a part swinging past) never
    -- close on the root line, so collision-course prediction alone misses
    -- them. Inside the freeze radius any unanchored part moving at attack
    -- speed is treated as a threat and ghosted on sight.
    local fastGhost = CONFIG.PreFreezeFastGhostSpeed
    if sp2 >= fastGhost * fastGhost or speedEst >= fastGhost then
        local halfDiag = part.Size.Magnitude * 0.5
        local reach = CONFIG.PreFreezeRadius + halfDiag
        local rx, ry, rz = px - rootPos.X, py - rootPos.Y, pz - rootPos.Z
        if rx * rx + ry * ry + rz * rz <= reach * reach then
            return CONFIG.PreFreezeHorizon, speedEst
        end
    end
    return nil
end

-- Bounded pre-emptive scan: near box first (guaranteed coverage close to the
-- root), then the wide collision-course box. Every hit is sorted by priority
-- (near first, then soonest contact) and at most PreFreezePinsPerScan assembly
-- pins are attempted, so a field of hundreds of unanchored parts costs the
-- same bounded work per scan as a handful.
function PreFreeze.scan(myRoot, now, charSet)
    if not PreFreeze.paramsWide then
        PreFreeze.paramsWide = OverlapParams.new()
        PreFreeze.paramsWide.FilterType = Enum.RaycastFilterType.Exclude
        PreFreeze.paramsWide.MaxParts = CONFIG.PreFreezeMaxQueryParts
        PreFreeze.paramsNear = OverlapParams.new()
        PreFreeze.paramsNear.FilterType = Enum.RaycastFilterType.Exclude
        PreFreeze.paramsNear.MaxParts = CONFIG.PreFreezeNearQueryParts
        PreFreeze.filterVersion = -1
    end
    if PreFreeze.filterVersion ~= queryFilterVersion then
        PreFreeze.filterVersion = queryFilterVersion
        PreFreeze.paramsWide.FilterDescendantsInstances = queryFilterChars
        PreFreeze.paramsNear.FilterDescendantsInstances = queryFilterChars
    end
    local rootPos = myRoot.Position
    local rootCF = myRoot.CFrame
    local threats = {}
    local seen = {}
    local quietStorm = stormActive and now >= fastAlertUntil
    local fastThreat2 = CONFIG.FastThreatSpeed * CONFIG.FastThreatSpeed
    local tScanQ = os.clock()
    local nearHalf = CONFIG.PreFreezeNearRadius + 8
    local okN, nearFresh = pcall(function()
        return workspace:GetPartBoundsInBox(rootCF,
            Vector3.new(nearHalf * 2, nearHalf * 2, nearHalf * 2), PreFreeze.paramsNear)
    end)
    if okN and type(nearFresh) == "table" and #nearFresh > 0 then
        local count = #nearFresh
        local startIdx = 1
        if quietStorm then
            startIdx = ((PreFreeze.nearCursor or 0) % count) + 1
        end
        local tWalk = os.clock()
        local sliced = false
        for k = 0, count - 1 do
            local part = nearFresh[((startIdx - 1 + k) % count) + 1]
            if part.Parent and Runtime.isFixedPart(part) then
                -- release only a ghost of ours; native anchored geometry is
                -- left exactly as the game authored it
                if looseGhosted[part] then unGhostStoppedPart(part) end
            elseif not seen[part] then
                seen[part] = true
                if part.Parent and not Runtime.isFixedPart(part) then
                    -- quiet storm: only genuinely fast parts earn the
                    -- collision-course math; slow debris of ANY ancestry
                    -- (map or spawned clutter) is skipped. The near watch
                    -- ghosts everything at contact range and a fast attack
                    -- suspends storm mode entirely.
                    local skip = quietStorm
                    if skip then
                        local lv = part.AssemblyLinearVelocity
                        if lv:Dot(lv) >= fastThreat2 then skip = false end
                    end
                    if not skip then
                        local prio, spd = PreFreeze.threat(part, rootPos, charSet, now)
                        if prio then
                            threats[#threats + 1] = {part, prio}
                            -- ghost NOW, before the pin budget is even consulted:
                            -- a threatening part is non-collide on this client
                            -- from the scan that saw it, pin or no pin
                            PreFreeze.markHot(part, now)
                            ghostLoosePart(part, now, true, spd)
                        end
                    end
                end
            end
            -- quiet storm: slice the walk to ~1.2 ms and resume from the
            -- cursor next scan, so a saturated 512-part box never stalls a frame
            if quietStorm and (k % 32) == 31 and (os.clock() - tWalk) > 0.0012 then
                PreFreeze.nearCursor = ((startIdx - 1 + k) % count) + 1
                sliced = true
                break
            end
        end
        if not sliced then PreFreeze.nearCursor = 0 end
    end
    mark("preScanQ", tScanQ)
    -- Wide collision-course query. When the box is saturated (hundreds of
    -- unanchored parts around) it backs off to ~8 Hz so the flood cannot turn
    -- the pre-freeze scan into its own lag source; the near box above still
    -- runs every scan and every pin is capped by the same fixed budget.
    -- In a quiet storm the wide box is skipped whole: hundreds of slow map
    -- debris parts make it the single most expensive query, and the near box,
    -- spear watch and loose scan still cover contact and fast movers.
    local tWide = os.clock()
    if not quietStorm and now >= PreFreeze.wideAt then
        local wideRange = CONFIG.PreFreezeRadius + 12
        local wideH = CONFIG.PreFreezeQueryHeight
        local okW, wideFresh = pcall(function()
            return workspace:GetPartBoundsInBox(rootCF,
                Vector3.new(wideRange * 2, wideH * 2, wideRange * 2), PreFreeze.paramsWide)
        end)
        if okW and type(wideFresh) == "table" then
            local flooded = #wideFresh >= math.min(CONFIG.PreFreezeMaxQueryParts, 300)
            -- wide-box query is the expensive one (~1-3 ms): 12.5 Hz is plenty
            -- for collision-course prediction while the every-frame near shield
            -- covers the last 24 studs at 60 Hz and new parts are queued on spawn.
            -- 300+ parts (NDS Structure is 1600 unanchored parts) back it to 2 Hz.
            -- the wide query is the single most expensive spatial call in a
            -- built-up map (hundreds of anchored parts fill it); 2.5 Hz calm /
            -- 1.3 Hz flooded is plenty for a 1.6 s collision-course horizon
            -- while the near box, spear watch and loose scan stay fast.
            PreFreeze.wideAt = now + (flooded and 0.75 or 0.4)
            for i = 1, #wideFresh do
                local part = wideFresh[i]
                if part.Parent and Runtime.isFixedPart(part) then
                    if looseGhosted[part] then unGhostStoppedPart(part) end
                elseif not seen[part] then
                    seen[part] = true
                    if part.Parent and not Runtime.isFixedPart(part) then
                        local prio, spd = PreFreeze.threat(part, rootPos, charSet, now)
                        if prio then
                            threats[#threats + 1] = {part, prio}
                            PreFreeze.markHot(part, now)
                            ghostLoosePart(part, now, true, spd)
                        end
                    end
                end
            end
        else
            PreFreeze.wideAt = now + math.max(CONFIG.PreFreezeScanInterval, 0.4)
        end
    end
    mark("preScanWide", tWide)
    local tPin = os.clock()
    if #threats > 1 then table.sort(threats, PreFreeze.threatLess) end
    local limit = math.min(#threats, CONFIG.PreFreezePinsPerScan)
    for i = 1, limit do
        if PreFreeze.frozenNum >= CONFIG.PreFreezeMaxParts then break end
        local part = threats[i][1]
        if part.Parent and not Runtime.isFixedPart(part) and not PreFreeze.frozen[part] and not frozenParts[part] then
            PreFreeze.tryPin(part, now, charSet)
        end
    end
    mark("preScanPin", tPin)
end

-- Called every PreSimulation from preStep. Newly parented parts are checked
-- on the spot (capped per frame); the bounded scan runs at
-- PreFreezeScanInterval. Independent of storm mode: a debris field cannot
-- switch the freeze off, it only spends the same fixed pin budget.
function PreFreeze.step(myChar, myRoot)
    if not CONFIG.Enabled or not CONFIG.PreFreezeEnabled then return end
    if Runtime.isFlooded() then
        -- flooded field: no pre-freeze scan, hot re-assert or pin walk. The
        -- near watch ghosts every contact-range part every frame, and frozen
        -- holds are drained by PreFreeze.hold in bounded batches.
        if #PreFreeze.newQueue > 0 then PreFreeze.newQueue = {} end
        return
    end
    local now = os.clock()
    local charSet = buildCharSet()
    -- every-frame pre-physics shield: frozen re-anchor/no-collide, hot watch,
    -- anchored-mover ghosts. Bounded; runs before physics every frame.
    PreFreeze.shield(myRoot, now)
    local tQueue = os.clock()
    if #PreFreeze.newQueue > 0 then
        local rootPos = myRoot.Position
        local budget = CONFIG.PreFreezePinsPerStep
        local quietStormQ = stormActive and now >= fastAlertUntil
        local fastQ2 = CONFIG.FastThreatSpeed * CONFIG.FastThreatSpeed
        local checked = 0
        for i = 1, #PreFreeze.newQueue do
            local part = PreFreeze.newQueue[i]
            if part.Parent and Runtime.isFixedPart(part) then
                if looseGhosted[part] then unGhostStoppedPart(part) end
            elseif part.Parent and not PreFreeze.frozen[part] then
                -- flood guard: a storm-spawned wall of slow props is skipped
                -- before threat() allocates state; a fast one still runs
                local skipQ = false
                if quietStormQ then
                    local lv = part.AssemblyLinearVelocity
                    skipQ = lv:Dot(lv) < fastQ2
                end
                if not skipQ then
                    checked = checked + 1
                    local prio, spd = PreFreeze.threat(part, rootPos, charSet, now)
                    if prio then
                        PreFreeze.markHot(part, now)
                        ghostLoosePart(part, now, true, spd)
                        if budget > 0 and PreFreeze.frozenNum < CONFIG.PreFreezeMaxParts then
                            budget = budget - 1
                            PreFreeze.tryPin(part, now, charSet)
                        end
                    end
                end
            end
            if quietStormQ and checked >= 48 then break end
        end
        PreFreeze.newQueue = {}
    end
    mark("preQueue", tQueue)
    -- Keep scanning even at the pin registry cap: pin attempts stop at the cap
    -- inside scan, but ghosting/hot marking of fresh threats must never stop.
    -- A quiet storm slows the scan: the near watch already covers contact.
    local scanInterval = CONFIG.PreFreezeScanInterval
    if stormActive and now >= fastAlertUntil then
        scanInterval = math.max(scanInterval, 0.35)
    end
    if (now - PreFreeze.lastScan) < scanInterval then return end
    PreFreeze.lastScan = now
    local tScan = os.clock()
    PreFreeze.scan(myRoot, now, charSet)
    mark("preScan", tScan)
end

function PreFreeze.queue(inst)
    if not CONFIG.Enabled or not CONFIG.PreFreezeEnabled then return end
    if not inst:IsA("BasePart") or Runtime.isFixedPart(inst) then return end
    if underHumanoid(inst) then return end
    if #PreFreeze.newQueue < 128 then
        PreFreeze.newQueue[#PreFreeze.newQueue + 1] = inst
    end
end

local function addSpearWatch(part, now)
    local rec = spearWatch[part]
    if rec then
        rec.seen = now
        return false
    else
        local pp = part.Position
        -- nextAt = 0 + born: a newly watched part is sampled every frame for
        -- its first SPEAR_FRESH_WINDOW seconds. The per-part sample throttle
        -- must NOT delay the first displacement reading: a freshly spawned
        -- 1000 studs/s part can cross a 30-stud gap and touch in two frames,
        -- before a 0.03 s throttle bothers to look at it again.
        spearWatch[part] = {x = pp.X, y = pp.Y, z = pp.Z, at = now, seen = now,
            nextAt = 0, born = now}
        return true
    end
end

local nearWatch = {}
local lastNearQuery = 0

local function resetSpearWatch()
    spearWatch = setmetatable({}, {__mode = "k"})
    spearWatchedNum = 0
    spearAlertUntil = 0
    lastSpearQuery = 0
    lastNearQuery = 0
    nearWatch = {}
    spearNewQueue = {}
end

local function spearStep(myChar, myRoot)
    local spearOn = CONFIG.SpearGuard
    if not spearOn and not CONFIG.GhostAllUnanchored then return end
    local now = os.clock()
    local myPos = myRoot.Position
    local myX, myY, myZ = myPos.X, myPos.Y, myPos.Z
    local flooded = Runtime.isFlooded and Runtime.isFlooded() or false

    -- while a targeted-part fling is active (a block, an aimed mover, or a
    -- fast part sighting) widen both shells and refresh the wide box every
    -- frame; the normal 16-stud near box lets a 500+ studs/s part cross from
    -- outside it to contact inside one physics step between queries
    local attackHot = now < attackHotUntil
    local nearRadius = attackHot and CONFIG.AttackGhostRadius or CONFIG.GhostAllRadius
    local nearHeight = attackHot and CONFIG.AttackGhostHeight or CONFIG.GhostAllHeight
    local wideRadius = attackHot and math.max(CONFIG.SpearRange, 64) or CONFIG.SpearRange
    local wideHeight = attackHot and math.max(CONFIG.SpearHeight, 44) or CONFIG.SpearHeight

    -- wide refresh: collect every unanchored part inside the watch box.
    -- In a storm the watch list is full of falling map debris (hundreds of
    -- parts) and refreshing it every 0.07 s was the single biggest script
    -- cost at low fps; new parts are still queued and velocity-checked every
    -- frame, so a slower wide refresh loses no fast attacker. A quiet storm
    -- (no fast drive seen) backs the wide query off to 0.5 s and the slow
    -- sample throttle to 0.15 s: fast drives suspend storm stand-down.
    local quietStorm = stormActive and now >= fastAlertUntil
    local queryInterval
    if flooded then
        -- flooded field: refresh the watch list rarely; the lightweight loop
        -- below reads velocity every frame and samples CFrame movers spuriously
        queryInterval = attackHot and 0.35 or 0.75
    elseif quietStorm then
        queryInterval = 0.5
    elseif stormActive then
        queryInterval = math.max(CONFIG.SpearQueryInterval, 0.16)
    else
        queryInterval = CONFIG.SpearQueryInterval
    end
    if attackHot and not flooded then queryInterval = 0.03 end
    local sampleInterval
    if flooded then
        sampleInterval = 0.5
    elseif quietStorm then
        sampleInterval = 0.4
    elseif stormActive then
        sampleInterval = math.max(CONFIG.SpearSampleInterval, 0.06)
    else
        sampleInterval = CONFIG.SpearSampleInterval
    end
    -- quiet storm with a large tracked field: skip the wide query and watch
    -- loop completely (96x72x96 query cost ~8 ms with hundreds of parts).
    -- Near watch still ghosts every contact-range part at 33 Hz and checks
    -- drive speed there; a drive attack raises fast alert and leaves quiet
    -- storm, restoring the full wide watch. Flooded fields keep the wide
    -- refresh (rare) but use the lightweight watch loop below.
    local skipWide = (not flooded) and quietStorm
        and (looseScanParts > 120 or spearWatchedNum > 120)
    local tq = os.clock()
    if spearOn and not skipWide and (now - lastSpearQuery) >= queryInterval then
        lastSpearQuery = now
        if not spearQueryParams then
            spearQueryParams = OverlapParams.new()
            spearQueryParams.FilterType = Enum.RaycastFilterType.Exclude
            spearQueryParams.MaxParts = CONFIG.SpearMaxParts
            spearFilterVersion = -1
        end
        if spearFilterVersion ~= queryFilterVersion then
            spearFilterVersion = queryFilterVersion
            spearQueryParams.FilterDescendantsInstances = queryFilterChars
        end
        local okQ, fresh = pcall(function()
            return workspace:GetPartBoundsInBox(myRoot.CFrame,
                Vector3.new(wideRadius * 2, wideHeight * 2, wideRadius * 2),
                spearQueryParams)
        end)
        if okQ and type(fresh) == "table" then
            local cheapMode = quietStorm or flooded
            local addThresh = cheapMode and CONFIG.FastThreatSpeed or CONFIG.SpearMinSpeed
            local addThresh2 = addThresh * addThresh
            for i = 1, #fresh do
                local part = fresh[i]
                -- native anchored geometry is left alone; only our own ghost
                -- record is undone when the part became anchored
                if part.Parent and Runtime.isFixedPart(part) then
                    if looseGhosted[part] then unGhostStoppedPart(part) end
                elseif part.Parent and not Runtime.isFixedPart(part) and not ghosted[part]
                    and not underHumanoid(part) then
                    -- flood: wide watch only holds movers; settled debris stays
                    -- out (the every-frame near box handles contact range)
                    local watchable = true
                    if flooded and not spearWatch[part] then
                        local plv = part.AssemblyLinearVelocity
                        if plv:Dot(plv) < CONFIG.SpearMinSpeed * CONFIG.SpearMinSpeed then
                            local pav = part.AssemblyAngularVelocity
                            if pav.Magnitude * math.max(part.Size.Magnitude * 0.35, 0.5)
                                < CONFIG.SpearMinSpeed then
                                watchable = false
                            end
                        end
                    end
                    if watchable and addSpearWatch(part, now) then
                        local lv = part.AssemblyLinearVelocity
                        if lv:Dot(lv) >= addThresh2 then
                            if not cheapMode or isFastAttackVector(lv) then
                                ghostLoosePart(part, now, true)
                            end
                        else
                            local av = part.AssemblyAngularVelocity
                            if av.Magnitude * math.max(part.Size.Magnitude * 0.35, 0.5)
                                >= addThresh then
                                ghostLoosePart(part, now, true)
                            end
                        end
                    end
                end
            end
        end
    end
    mark("spQuery", tq)

    -- parts freshly parented into the world: handled every frame, not only on
    -- query ticks, so a part that is spawned and driven at you on the same
    -- heartbeat is already watched before the physics step that moves it
    if #spearNewQueue > 0 then
        local hr = wideRadius + 16
        local hr2 = hr * hr
        local hh = wideHeight + 16
        for i = 1, #spearNewQueue do
            local part = spearNewQueue[i]
            if part.Parent and not Runtime.isFixedPart(part) and not spearWatch[part]
                and part:IsDescendantOf(workspace) and not underHumanoid(part) then
                local pp = part.Position
                local ddx, ddy, ddz = pp.X - myX, pp.Y - myY, pp.Z - myZ
                if math.abs(ddy) <= hh and (ddx * ddx + ddz * ddz) <= hr2 then
                    if addSpearWatch(part, now) then
                        -- EVERY unanchored part that arrives inside contact
                        -- range is ghosted on this frame, before physics --
                        -- no speed requirement, no waiting on the 0.06 s near
                        -- query refresh. The slow floor under the feet is the
                        -- one exception that stays solid.
                        local inNearBox = math.abs(ddx) <= nearRadius
                            and math.abs(ddy) <= nearHeight
                            and math.abs(ddz) <= nearRadius
                        if inNearBox then
                            if not isStandingSupport(part, myPos) then
                                ghostLoosePart(part, now, true)
                            end
                        else
                            -- a part that is already driven at speed gets
                            -- ghosted on this frame too: waiting one more
                            -- sample lets a 1000 studs/s part cross 15 studs
                            -- and hit before the second sample can see it move
                            local lv = part.AssemblyLinearVelocity
                            local cheapNew = quietStorm or flooded
                            local qThresh = cheapNew and CONFIG.FastThreatSpeed or CONFIG.SpearMinSpeed
                            if lv:Dot(lv) >= qThresh * qThresh then
                                if not cheapNew or isFastAttackVector(lv) then
                                    ghostLoosePart(part, now, true)
                                end
                            else
                                local av = part.AssemblyAngularVelocity
                                if av.Magnitude * math.max(part.Size.Magnitude * 0.35, 0.5)
                                    >= qThresh then
                                    ghostLoosePart(part, now, true)
                                end
                            end
                        end
                    end
                end
            end
        end
        spearNewQueue = {}
    end

    local rootPos = myPos
    local tnq = os.clock()
    -- Lean near-box watch: only parts close enough to touch us. Rebuilt every
    -- pre-physics frame (GhostAllRefresh 0) so a fast part can never cross the
    -- box between refreshes; iterated every frame. Kept separate from the wide
    -- spear watch so storms cannot multiply per-frame work.
    local nearRefresh
    if flooded then
        -- keep the near box every frame in a flood: it is the contact safety
        -- net while all wide walks are pared back
        nearRefresh = 0
    elseif skipWide then
        nearRefresh = 0.03
    elseif quietStorm then
        nearRefresh = math.max(CONFIG.GhostAllRefresh, 0.05)
    else
        nearRefresh = CONFIG.GhostAllRefresh
    end
    if CONFIG.GhostAllUnanchored and (now - lastNearQuery) >= nearRefresh then
        lastNearQuery = now
        if not speckNearParams then
            speckNearParams = OverlapParams.new()
            speckNearParams.FilterType = Enum.RaycastFilterType.Exclude
            speckNearParams.MaxParts = 512
            speckNearFilterVersion = -1
            speckCoreParams = OverlapParams.new()
            speckCoreParams.FilterType = Enum.RaycastFilterType.Exclude
            speckCoreParams.MaxParts = 256
            speckCoreFilterVersion = -1
        end
        if speckNearFilterVersion ~= queryFilterVersion then
            speckNearFilterVersion = queryFilterVersion
            speckNearParams.FilterDescendantsInstances = queryFilterChars
        end
        if speckCoreFilterVersion ~= queryFilterVersion then
            speckCoreFilterVersion = queryFilterVersion
            speckCoreParams.FilterDescendantsInstances = queryFilterChars
        end
        local okN, nearFresh = pcall(function()
            return workspace:GetPartBoundsInBox(myRoot.CFrame,
                Vector3.new(nearRadius * 2, nearHeight * 2, nearRadius * 2),
                speckNearParams)
        end)
        -- Merge by stamp instead of replacing the whole watch every query: a
        -- saturated or momentarily noisy query used to drop a known nearby
        -- unanchored part, letting its ghost expire and turn solid again.
        if okN and type(nearFresh) == "table" then
            for i = 1, #nearFresh do
                local part = nearFresh[i]
                if part.Parent and Runtime.isFixedPart(part) then
                    if looseGhosted[part] then unGhostStoppedPart(part) end
                elseif part.Parent and not Runtime.isFixedPart(part) and not ghosted[part]
                    and not underHumanoid(part) then
                    nearWatch[part] = now
                    if skipWide or flooded then
                        -- drive-attack tripwire inside the near box: cheap
                        -- velocity read, horizontal/upward or spin only
                        local nlv = part.AssemblyLinearVelocity
                        if nlv:Dot(nlv) >= CONFIG.FastThreatSpeed * CONFIG.FastThreatSpeed
                            and isFastAttackVector(nlv) then
                            if now >= fastAlertUntil then
                                stats.fastAlerts = stats.fastAlerts + 1
                            end
                            fastAlertUntil = math.max(fastAlertUntil, now + CONFIG.FastAlertHold)
                        end
                    end
                end
            end
            -- The query returns anchored geometry too, and a cluttered house
            -- or debris field can fill MaxParts before every unanchored part
            -- near the player is listed. When saturated, sweep a tight core
            -- box so the parts closest to the character are never crowded out.
            if #nearFresh >= speckNearParams.MaxParts then
                -- core box stays inside the touch radius even when the outer
                -- shell is enlarged during an active targeted fling
                local coreR = math.min(nearRadius * 0.6, 10)
                local coreH = math.min(nearHeight * 0.6, 8)
                local okC, coreFresh = pcall(function()
                    return workspace:GetPartBoundsInBox(myRoot.CFrame,
                        Vector3.new(coreR * 2, coreH * 2, coreR * 2), speckCoreParams)
                end)
                if okC and type(coreFresh) == "table" then
                    for i = 1, #coreFresh do
                        local part = coreFresh[i]
                        if part.Parent and not Runtime.isFixedPart(part) and not ghosted[part]
                            and not underHumanoid(part) then
                            nearWatch[part] = now
                        end
                    end
                end
            end
        end
    end
    mark("spNearQuery", tnq)
    local tnl = os.clock()
    if CONFIG.GhostAllUnanchored then
        for part, stamp in pairs(nearWatch) do
            if not part.Parent or ghosted[part] then
                nearWatch[part] = nil
            elseif Runtime.isFixedPart(part) then
                -- native anchored geometry stays as authored; only a ghost of
                -- ours is restored and dropped from the watch
                unGhostStoppedPart(part)
                nearWatch[part] = nil
            elseif (now - stamp) > 0.35 then
                nearWatch[part] = nil
            else
                local pp = part.Position
                local half = part.Size.Magnitude * 0.5 + 2
                if math.abs(pp.X - myX) > nearRadius + half
                    or math.abs(pp.Y - myY) > nearHeight + half
                    or math.abs(pp.Z - myZ) > nearRadius + half then
                    nearWatch[part] = nil
                else
                    local g = looseGhosted[part]
                    if g then
                        -- the slow floor slab under the player's feet is the only
                        -- unanchored thing allowed back to solid while close; it
                        -- must never be a ghost hole to fall through
                        if isStandingSupport(part, rootPos) then
                            looseGhosted[part] = nil
                            looseGhostedNum = math.max(0, looseGhostedNum - 1)
                            pcall(writeCollide, part, g.collide, g.touch)
                        else
                            g.lastSeen = now
                            -- an attacker-owned part that re-writes CanCollide=true
                            -- every heartbeat must not stay solid for a physics
                            -- frame while it sits inside ghost range
                            if part.CanCollide or part.CanTouch then
                                pcall(writeNoCollide, part)
                            end
                        end
                    else
                        -- ALL unanchored geometry returned by the near box is
                        -- ghosted the same pre-physics frame, no speed or margin
                        -- gate: map props, signs, paths, debris, spawned hazards,
                        -- driven and CFrame-pushed parts. A 1000 studs/s part can
                        -- cross the old 4.5-stud margin inside one physics tick,
                        -- so waiting for surface proximity let it hit first. The
                        -- only exception is the slow map floor currently holding
                        -- the character up (isStandingSupport).
                        if not isStandingSupport(part, rootPos) then
                            ghostLoosePart(part, now, true)
                        end
                    end
                end
            end
        end
    end
    mark("spNearLoop", tnl)

    if skipWide then
        return
    end
    local anyThreat = false
    local anyFastAttack = false
    local count = 0
    local sl0 = os.clock()
    local ghostTime = 0
    -- quiet storm / flood: cap full per-part samples per frame; unsampled
    -- parts stay eligible (nextAt in the past) and rotate ahead of sampled
    -- ones next frame. A 300+ part field drops from ~70 samples/frame to 12.
    local cheapSpear = quietStorm or flooded
    local cheapSampleCap = flooded and 14 or 12
    local cheapSamples = 0
    local floodGhosts = 0
    if spearOn then
    for part, rec in pairs(spearWatch) do
        if not part.Parent then
            spearWatch[part] = nil
        elseif Runtime.isFixedPart(part) then
            -- native anchored geometry stays as authored; only a ghost of ours
            -- is restored when the server anchors the part
            if looseGhosted[part] then unGhostStoppedPart(part) end
            spearWatch[part] = nil
        elseif ghosted[part] then
            spearWatch[part] = nil
        elseif (now - rec.seen) > 1.5 then
            spearWatch[part] = nil
        elseif looseGhosted[part] then
            -- already non-collide on our client: re-assert the write cheaply.
            -- The attacker's client sets CanCollide on its own parts every
            -- heartbeat (Super Ring does exactly this) and that write can win;
            -- without a re-assert the ghosted part collided again while the
            -- table still said "ghosted". In a quiet storm the recheck drops
            -- to 5 Hz: a re-asserting attacker raises fast alert and leaves
            -- quiet storm, and the near watch ghosts everything at contact.
            if not cheapSpear or now >= (rec.checkAt or 0) then
                rec.checkAt = now + (cheapSpear and 0.5 or 0.2)
                local g = looseGhosted[part]
                if g and (part.CanCollide or part.CanTouch) then
                    pcall(writeNoCollide, part)
                    g.lastSeen = now
                end
            end
            count = count + 1
        elseif not rec.fast and now < rec.nextAt and (now - (rec.born or 0)) > 0.12 then
            -- sampled within the last SpearSampleInterval; cheap skip for a
            -- field of resting unanchored debris. Never applies to a part once
            -- it has been seen fast (rec.fast) -- at 1000 studs/s a 30 Hz
            -- sample skips 33 studs between looks and the part crosses the
            -- body between samples, which is how a Super Ring landed.
            count = count + 1
        elseif cheapSpear and cheapSamples >= cheapSampleCap then
            -- budget spent this frame; leave nextAt in the past so this part
            -- is first in line next frame
            count = count + 1
        else
            count = count + 1
            if cheapSpear then cheapSamples = cheapSamples + 1 end
            rec.nextAt = now + sampleInterval
            local pos = part.Position
            local dx, dy, dz = pos.X - rec.x, pos.Y - rec.y, pos.Z - rec.z
            local dt = now - rec.at
            rec.x, rec.y, rec.z, rec.at = pos.X, pos.Y, pos.Z, now
            local dist2 = dx * dx + dy * dy + dz * dz
            local jump = dist2 >= CONFIG.SpearJumpDelta * CONFIG.SpearJumpDelta
            local lv = part.AssemblyLinearVelocity
            local lx, ly, lz = lv.X, lv.Y, lv.Z
            local lin2 = lx * lx + ly * ly + lz * lz
            local speed = math.sqrt(lin2)
            local dispSpeed = 0
            if dt > 0.002 then
                dispSpeed = math.sqrt(dist2) / dt
                if dispSpeed > speed then speed = dispSpeed end
            end
            -- spin-in-place attack: AssemblyLinearVelocity reads ~0 while the
            -- part is spun at tens of thousands of rad/s around the player.
            -- Rim speed uses the same lever as the loose scan. In a quiet
            -- storm spin is sampled at 2 Hz per part; a spinning attacker
            -- raises aimed/fast alert and leaves quiet storm.
            local spinSpeed = 0
            if speed < CONFIG.FastThreatSpeed then
                if not cheapSpear or now >= (rec.spinAt or 0) then
                    if cheapSpear then rec.spinAt = now + (flooded and 1.0 or 0.5) end
                    local av = part.AssemblyAngularVelocity
                    spinSpeed = av.Magnitude * math.max(part.Size.Magnitude * 0.35, 0.5)
                end
            end
            -- quiet storm: hundreds of falling map/loose debris parts cross
            -- SpearMinSpeed (50) on gravity alone. Only FastThreatSpeed earns
            -- every-frame sampling / ghosting here; the near watch still
            -- ghosts everything at contact range and a fast drive suspends
            -- storm mode (raising this back to SpearMinSpeed).
            local spearThresh = cheapSpear and CONFIG.FastThreatSpeed or CONFIG.SpearMinSpeed
            local driveAttack = ly >= CONFIG.FastThreatSpeed
                or (lx * lx + lz * lz) >= CONFIG.FastThreatHorizontal * CONFIG.FastThreatHorizontal
                or spinSpeed >= spearThresh
            local movingThreat = jump or speed >= spearThresh
                or spinSpeed >= spearThresh
            -- quiet storm / flood: falling debris crosses FastThreatSpeed on
            -- gravity alone; only actual horizontal/upward drive or spin earns
            -- every-frame sampling, or hundreds of falling parts own the loop.
            if cheapSpear then
                if driveAttack and (movingThreat or speed >= CONFIG.FastThreatHorizontal) then
                    rec.fast = true
                elseif speed < spearThresh * 0.5 and spinSpeed < spearThresh * 0.5 then
                    rec.fast = false
                    -- flood: drop settled parts from the wide watch so the
                    -- per-frame loop stays small; the wide query re-adds any
                    -- mover above SpearMinSpeed, near box covers contact
                    if flooded then spearWatch[part] = nil end
                end
            elseif jump or movingThreat then
                rec.fast = true -- every-frame sampling from now on
            elseif speed < spearThresh * 0.5 and spinSpeed < spearThresh * 0.5 then
                rec.fast = false
            end
            if movingThreat then
                -- aimed-closing test: a part driven at the player keeps the
                -- expanded shell hot even when it approaches at moderate speed
                local rdx, rdy, rdz = myX - pos.X, myY - pos.Y, myZ - pos.Z
                local rdist2 = rdx * rdx + rdy * rdy + rdz * rdz
                local vx, vy, vz = lx, ly, lz
                if lin2 < 1 and dt > 0.0005 then
                    local inv = 1 / dt
                    vx, vy, vz = dx * inv, dy * inv, dz * inv
                end
                local vmag2 = vx * vx + vy * vy + vz * vz
                local aimed = false
                if rdist2 > 0.01 and vmag2 > 0.01 and rdist2 < 6400 then
                    local rdist = math.sqrt(rdist2)
                    local vmag = math.sqrt(vmag2)
                    if (rdx * vx + rdy * vy + rdz * vz) / (rdist * vmag) > 0.75 then
                        aimed = true
                    end
                end
                if spinSpeed >= spearThresh and rdist2 < 1024 then
                    aimed = true
                end
                -- cheap mode: plain vertical gravity fall directly above the
                -- player points at them by geometry alone; only a driven
                -- (horizontal / upward / spin) mover counts as aimed here
                if aimed and cheapSpear and not driveAttack then
                    aimed = false
                end
                if aimed then
                    attackHotUntil = math.max(attackHotUntil, now + CONFIG.AttackHotHold)
                end
                -- flood: the every-frame near watch already ghosts everything
                -- in contact range; the wide loop only ghosts genuine drive/
                -- spin or aimed movers, capped per frame, so hundreds of
                -- falling debris parts never spam ghost writes
                local ghostNow = true
                if flooded then
                    ghostNow = driveAttack or aimed
                    if ghostNow and floodGhosts >= 6 then ghostNow = false end
                end
                if ghostNow then
                    floodGhosts = floodGhosts + 1
                    local g0 = os.clock()
                    ghostLoosePart(part, now, true, math.max(speed, spinSpeed))
                    ghostTime = ghostTime + (os.clock() - g0)
                    anyThreat = true
                    if speed >= CONFIG.FastThreatSpeed or spinSpeed >= CONFIG.FastThreatSpeed then
                        -- in a storm, map debris thrown by a tornado/volcano
                        -- routinely exceeds these speeds; it is still ghosted as a
                        -- moving threat, but must not keep the wide fast-attack
                        -- scans (and the old 72-stud claim) hot for the whole storm
                        -- -- unless it is a driven spin, which no disaster produces.
                        if spinSpeed >= CONFIG.FastThreatSpeed
                            or ((not stormActive or not isMapPart(part))
                                and (vy >= CONFIG.FastThreatSpeed
                                    or (vx * vx + vz * vz) >= CONFIG.FastThreatHorizontal * CONFIG.FastThreatHorizontal)) then
                            anyFastAttack = true
                        end
                    end
                end
            end
        end
    end
    end
    mark("spLoop", sl0)
    perf.spGhost = math.max(perf.spGhost, ghostTime)
    perfSum.spGhost = (perfSum.spGhost or 0) + ghostTime
    spearWatchedNum = count
    if anyThreat then
        if now >= spearAlertUntil then
            stats.spearAlerts = stats.spearAlerts + 1
        end
        armedUntil = math.max(armedUntil, now + CONFIG.ArmedDuration)
        spearAlertUntil = math.max(spearAlertUntil, now + CONFIG.SpearAlertHold)
        if anyFastAttack then
            if now >= fastAlertUntil then
                stats.fastAlerts = stats.fastAlerts + 1
            end
            fastAlertUntil = math.max(fastAlertUntil, now + CONFIG.FastAlertHold)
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

local function inMapBounds(pos)
    return pos.Y <= CONFIG.FlingRescueMaxY and pos.Y >= CONFIG.FlingRescueMinY
        and Vector3.new(pos.X, 0, pos.Z).Magnitude <= CONFIG.FlingRescueMaxHoriz
end

-- Only sane frames become the rollback anchor. A one-shot teleport guard
-- allowance (or an already-running fling) must not overwrite lastSafe with a
-- position the rescue then thinks is fine just because it was recent.
local function recordSafe(root, vel, ang)
    local p = root.Position
    if CONFIG.FlingRescue then
        if not inMapBounds(p) then return end
        if vel and vel.Magnitude > CONFIG.FlingRescueSpeed then return end
    end
    lastSafe = {cframe = root.CFrame, vel = vel, ang = ang}
end

-- Cut any joint/constraint that ties a part of YOUR character to a part
-- outside it (fling scripts weld a spinning unanchored part onto the victim's
-- root; ghosting does not stop a weld, the constraint has to go). Native rig
-- joints and tools/accessories are descendants of the character, so both
-- endpoints are inside and they are left alone. Seated characters keep their
-- seat weld.
Runtime.cutForeignJoint = function(j, myChar, now, seen)
    if not j then return end
    if seen then
        if seen[j] == "done" then return end
        seen[j] = "done"
    end
    local p0, p1 = nil, nil
    if j:IsA("JointInstance") or j:IsA("WeldConstraint") then
        local ok = pcall(function() p0, p1 = j.Part0, j.Part1 end)
        if not ok then return end
    elseif j:IsA("Constraint") then
        local ok = pcall(function()
            p0 = j.Attachment0 and j.Attachment0.Parent or nil
            p1 = j.Attachment1 and j.Attachment1.Parent or nil
        end)
        if not ok then return end
    else
        return
    end
    if not p0 or not p1 then return end
    local in0 = p0:IsDescendantOf(myChar)
    local in1 = p1:IsDescendantOf(myChar)
    if in0 == in1 then return end -- both ours (native rig/tool) or both foreign
    local disabled = false
    pcall(function()
        j.Enabled = false
        disabled = (j.Enabled == false)
    end)
    if not disabled then pcall(function() j:Destroy() end) end
    stats.flingWelds = stats.flingWelds + 1
    if CONFIG.Verbose and (now - stats.lastWarnAt) > 1 then
        stats.lastWarnAt = now
        warn(string.format("[AntiFling] cut foreign joint %s on your character", tostring(j.ClassName)))
    end
end

-- Every pre-physics frame: only the root's own joints/attachment constraints.
-- A weld a fling script parents in Workspace with Part1 = your root never shows
-- up in a character descendant scan; root:GetJoints() sees it immediately.
Runtime.stripRootJoints = function(myChar, hum, root)
    if not myChar or not root or not root.Parent then return end
    if hum and hum.Sit then return end
    local now = os.clock()
    local okJ, joints = pcall(function() return root:GetJoints() end)
    if okJ and type(joints) == "table" then
        for i = 1, #joints do Runtime.cutForeignJoint(joints[i], myChar, now, nil) end
    end
    local kids = root:GetChildren()
    for i = 1, #kids do
        local ch = kids[i]
        if ch:IsA("Attachment") then
            local okC, cons = pcall(function() return ch:GetConstraints() end)
            if okC and type(cons) == "table" then
                for k = 1, #cons do Runtime.cutForeignJoint(cons[k], myChar, now, nil) end
            end
        end
    end
end

Runtime.stripForeignJoints = function(myChar, hum)
    if not myChar or not myChar.Parent then return end
    local now = os.clock()
    local jg = Runtime.jointGuard
    if not jg then
        jg = {nextAt = 0}
        Runtime.jointGuard = jg
    end
    if now < jg.nextAt then return end
    jg.nextAt = now + 0.2
    if hum and hum.Sit then return end
    local seen = {}
    local desc = myChar:GetDescendants()
    for i = 1, #desc do
        local d = desc[i]
        if d:IsA("BasePart") then
            local okJ, joints = pcall(function() return d:GetJoints() end)
            if okJ and type(joints) == "table" then
                for k = 1, #joints do Runtime.cutForeignJoint(joints[k], myChar, now, seen) end
            end
        elseif d:IsA("Attachment") then
            local okC, cons = pcall(function() return d:GetConstraints() end)
            if okC and type(cons) == "table" then
                for k = 1, #cons do Runtime.cutForeignJoint(cons[k], myChar, now, seen) end
            end
        end
    end
end

-- Pre-physics root guard. A body-fling applied on RenderStepped/Stepped/Heartbeat
-- can spike velocity and move the root between two heartbeats, so the same
-- extreme caps and displacement rules run again here before the solver reads
-- them. Also clamps to the armed caps whenever a foreign character is within
-- 20 studs, so contact drag never builds into a throw.
Runtime.preMotionGuard = function(myChar, hum, root)
    local mg = Runtime.motionGuard
    if not mg then
        mg = {pos = nil, at = 0, jumpAt = 0, jumpCount = 0}
        Runtime.motionGuard = mg
    end
    local now = os.clock()
    local pos = root.Position
    local vel = root.AssemblyLinearVelocity
    local ang = root.AssemblyAngularVelocity
    local prevPos = mg.pos
    local prevAt = mg.at
    local dt = prevPos and (now - prevAt) or 0
    local moved = prevPos and (pos - prevPos).Magnitude or 0
    mg.pos, mg.at = pos, now
    if now <= selfMoveUntil or G.__FlashbackActive == true then return end
    local sit = hum and hum.Sit
    if sit then return end
    local capH, capU, capD, capA = CONFIG.MaxHorizontalSpeed, CONFIG.MaxUpSpeed,
        CONFIG.MaxDownSpeed, CONFIG.MaxAngularSpeed
    local horiz = Vector3.new(vel.X, 0, vel.Z).Magnitude
    local angMag = ang.Magnitude
    local clickOK = CONFIG.ClickTeleportAllow
        and (now - lastClickAt) <= CONFIG.ClickTeleportWindow
    local teleporting = clickOK or now < teleportGuardOff

    local function rollback(kind, lockChain)
        stats.blocks = stats.blocks + 1
        stats.preBlocks = stats.preBlocks + 1
        stats.lastBlockAt = now
        stats.lastBlockKind = kind
        stats.lastBlockVel = vel
        -- a blocked spike or teleport means someone is actively attacking:
        -- keep the expanded ghost shell and fast scans hot instead of cooling
        attackHotUntil = math.max(attackHotUntil, now + CONFIG.AttackHotHold)
        fastAlertUntil = math.max(fastAlertUntil, now + CONFIG.FastAlertHold)
        spearAlertUntil = math.max(spearAlertUntil, now + CONFIG.SpearAlertHold)
        armedUntil = math.max(armedUntil, now + CONFIG.ArmedDuration)
        local safeVel = clampVelocity(lastSafe and lastSafe.vel or Vector3.zero,
            capH, capU, capD)
        local safeAng = clampAngular(lastSafe and lastSafe.ang or Vector3.zero, capA)
        if lastSafe and lastSafe.cframe then
            root.CFrame = lastSafe.cframe
        end
        root.AssemblyLinearVelocity = safeVel
        root.AssemblyAngularVelocity = safeAng
        prevVel = safeVel
        prevJumpPos, prevJumpAt = root.Position, now
        mg.pos = root.Position
        if lockChain then
            -- stay locked while the teleport loop keeps landing: resetting the
            -- count to 0 allowed two more jumps every block (net 8+ studs/frame)
            mg.jumpAt = now
            mg.jumpCount = CONFIG.TeleportRepeatJumps
        else
            mg.jumpCount = 0
        end
    end

    if horiz > capH or vel.Y > capU or vel.Y < -capD or angMag > capA then
        local kind = "pre-horizontal"
        if horiz <= capH then
            if vel.Y > capU then kind = "pre-up"
            elseif vel.Y < -capD then kind = "pre-down"
            else kind = "pre-spin" end
        end
        rollback(kind)
        return
    end

    local fastStep = dt > 0.001 and dt < 0.25 and not teleporting
        and (moved > CONFIG.TeleportGuardDistance
            or (moved > 6 and (moved / dt) > 500)
            -- smooth external CFrame drag (8 studs/frame at 60 fps read 480
            -- studs/s, under the hard rate gate; at 8.0 exactly it also sits
            -- on the JumpMinDelta boundary) still leaves velocity behind: same
            -- unexplained-rate test the heartbeat jump guard uses
            or (moved > 6
                and (moved / dt - vel.Magnitude) > CONFIG.JumpUnexplainedRate))
    if fastStep then
        local blocked = not inMapBounds(pos)
        Runtime.refreshPlayerRoots()
        if not blocked and prevPos then
            -- a foreign character right on top of where we were and moving =
            -- a body-fling rider; block the first throw, not the third
            for _, entry in ipairs(Runtime.cachedPlayerRoots) do
                local orr = entry.root
                if orr and orr.Parent and not orr.Anchored then
                    local d = (orr.Position - prevPos).Magnitude
                    if d < 18 then
                        local ov = orr.AssemblyLinearVelocity.Magnitude
                        local oa = orr.AssemblyAngularVelocity.Magnitude
                        if ov > 30 or oa > 10 then
                            blocked = true
                            break
                        end
                    end
                end
            end
        end
        if not blocked then
            if (now - mg.jumpAt) <= CONFIG.TeleportRepeatWindow then
                mg.jumpCount = mg.jumpCount + 1
            else
                mg.jumpCount = 1
            end
            mg.jumpAt = now
            if mg.jumpCount >= CONFIG.TeleportRepeatJumps then blocked = true end
        end
        if blocked then
            rollback("pre-teleport", true)
            return
        end
    end

    -- close foreign rider: clamp to the armed caps before physics reads us
    local riderNear = false
    Runtime.refreshPlayerRoots()
    for _, entry in ipairs(Runtime.cachedPlayerRoots) do
        local orr = entry.root
        if orr and orr.Parent and not orr.Anchored then
            local dx, dy, dz = orr.Position.X - pos.X, orr.Position.Y - pos.Y, orr.Position.Z - pos.Z
            if (dx * dx + dy * dy + dz * dz) < 400 then
                riderNear = true
                break
            end
        end
    end
    if riderNear then
        if horiz > CONFIG.ArmedHorizontalSpeed or vel.Y > CONFIG.ArmedUpSpeed
            or vel.Y < -CONFIG.ArmedDownSpeed or angMag > CONFIG.ArmedAngularSpeed then
            local cH = math.min(capH, CONFIG.ArmedHorizontalSpeed)
            local cU = math.min(capU, CONFIG.ArmedUpSpeed)
            local cD = math.min(capD, CONFIG.ArmedDownSpeed)
            local cA = math.min(capA, CONFIG.ArmedAngularSpeed)
            local cv = clampVelocity(vel, cH, cU, cD)
            local ca = clampAngular(ang, cA)
            root.AssemblyLinearVelocity = cv
            root.AssemblyAngularVelocity = ca
            stats.preBlocks = stats.preBlocks + 1
            stats.lastBlockKind = "pre-rider-clamp"
            stats.lastBlockVel = vel
            prevVel = cv
            attackHotUntil = math.max(attackHotUntil, now + CONFIG.AttackHotHold)
            fastAlertUntil = math.max(fastAlertUntil, now + CONFIG.FastAlertHold)
            spearAlertUntil = math.max(spearAlertUntil, now + CONFIG.SpearAlertHold)
        end
    end
end

local function onHeartbeat()
    perfFrames = perfFrames + 1
    if not Runtime.alive then return end
    if not CONFIG.Enabled then
        -- releasing here is what keeps toggle-off from leaving pinned parts
        -- hanging in the air: PreFreeze.hold releases every pin when disabled
        if PreFreeze.frozenNum > 0 or PreFreeze.hotNum > 0 then
            local tpf = os.clock()
            PreFreeze.hold(nil)
            mark("preHold", tpf)
        end
        return
    end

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
        drainGhostQueue(8)
        mark("ghostDrain", td)
    end

    if (os.clock() - lastBodyRelease) >= 4 then
        lastBodyRelease = os.clock()
        local tb = os.clock()
        releaseStuckBodies()
        mark("release", tb)
    end

    promoteStopCandidates()

    if (os.clock() - PreFreeze.lastHold) >= 0.1 then
        PreFreeze.lastHold = os.clock()
        local tpf = os.clock()
        PreFreeze.hold(cached.root)
        mark("preHold", tpf)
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
        flingStuckSince = 0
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
                if CONFIG.ClickTeleportAllow
                    and (os.clock() - lastClickAt) <= CONFIG.ClickTeleportWindow then
                    -- manual click-TP right after a blocked jump: the holder
                    -- must let go instead of snapping the click destination back
                    teleportHoldUntil, teleportHoldCF = 0, nil
                else
                    root.CFrame = teleportHoldCF
                    root.AssemblyLinearVelocity = Vector3.zero
                    root.AssemblyAngularVelocity = Vector3.zero
                    stats.blocks = stats.blocks + 1
                    stats.lastBlockKind = "teleport-hold"
                    prevJumpPos, prevJumpAt = teleportHoldCF.Position, os.clock()
                end
            end
        else
            teleportHoldUntil, teleportHoldCF = 0, nil
        end
    end

    if CONFIG.FreezeEnabled or CONFIG.StopIncomingGuard then
        -- 0.5 s cadence normally -- sethiddenproperty is an executor call that
        -- crosses into the client's protected layer, and the radius takes
        -- seconds to decay. While the fast or stop guard is hot the Super Ring
        -- claim is reasserted every 0.1 s around OUR root
        -- (ReplicationFocus=root, SimulationRadius=StopClaimRadius): the server
        -- assigns parts near us to this client, so our anchors replicate and
        -- the attacker's driver stops applying. stopHot is tracked separately
        -- from fastAlertUntil so slow stopped hazards keep the root claim
        -- without also forcing the expensive 33 Hz fast loose scan. In a STORM
        -- only a real fast attack raises the claim: slow hazard pins/stops keep
        -- the tiny StormSimRadius on the 0.5 s cadence, otherwise this CPU
        -- simulates the whole debris field and the disaster lags. Focus is
        -- never moved to workspace (that is what used to hand us the whole map
        -- and make it float).
        local nowSim = os.clock()
        local fastHot = nowSim < fastAlertUntil
        local spearHot = nowSim < spearAlertUntil
        local stopHot = nowSim < stopHotUntil or stopPinnedNum > 0
        -- in a storm only a real fast attack (fastHot: horizontal/upward driven
        -- or fast spin) may widen the ownership claim; falling debris sets
        -- spearHot every frame and a 72-stud claim over a debris field is what
        -- dropped the client to 17 fps
        local wideHot = fastHot or ((spearHot or stopHot) and not stormActive)
        local claimInterval = wideHot and 0.1 or 0.5
        if (nowSim - lastSimClaim) >= claimInterval then
            lastSimClaim = nowSim
            -- falling debris sets spearHot every frame; only a genuine fast
            -- attack (fastHot) or a non-storm spear alert may widen the claim.
            -- Widening to StopClaimRadius inside a storm handed this client
            -- the whole debris field around it and dropped FPS to 17.
            -- A storm ALWAYS keeps the tiny claim, even while debris is fast.
            -- Horizontal/upward debris from a tornado or volcano sets fastHot
            -- continuously; widening to 72 there put the whole debris field on
            -- this client and dropped a live NDS storm to 15-17 fps. Ghosting
            -- is a local collision write and does not need simulation ownership;
            -- fast attacks outside a storm still claim the full radius so stop
            -- pins replicate.
            if stormActive then
                applySimClaim(root, CONFIG.StormSimRadius)
            elseif fastHot or spearHot or stopHot then
                applySimClaim(root, CONFIG.StopClaimRadius)
            else
                applySimClaim(root, CONFIG.SimClaimRadius)
            end
        end
    end
    local ta = os.clock()
    updateArmed(root)
    mark("armed", ta)
    if CONFIG.StopIncomingGuard then
        local ts = os.clock()
        scanStopIncoming(myChar, root)
        mark("stop", ts)
    end
    if CONFIG.LoosePartGuard then
        -- adaptive cadence: 33 Hz is right when there is air around you, but
        -- in a debris storm the box returns hundreds of parts and that cadence
        -- becomes the frame cost. Backed off one step per size tier. The fast
        -- guard overrides the backoff: ring parts at ~1000 studs/s cannot wait
        -- 0.08 s between scans.
        local looseInterval = CONFIG.LooseScanInterval
        if Runtime.isFlooded() then
            -- flooded storm: small box, low cadence; near/spear carry contact
            looseInterval = 0.35
        elseif os.clock() < fastAlertUntil then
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
        local nowF = os.clock()
        if stormActive then
            -- In a storm the per-frame ghost-all layer handles incoming parts;
            -- the wide freeze scan stays off so it cannot hitch the client.
            -- bounded batches so a collapsing map can never hang in the air;
            -- only freshly spawned hazard pins stay. Bounded so the restore
            -- itself does not become the hitch.
            if frozenCountNum > stopHazardPins then
                local tr = os.clock()
                releaseFrozenBatch(40)
                mark("hold", tr)
            end
            -- spawned-hazard pins still need their drift hold during the
            -- storm, at a slower cadence so hundreds of pins cannot eat frames
            if (stopPinnedNum > 0 or stopHazardPins > 0) and (nowF - lastHoldAt) >= 0.25 then
                lastHoldAt = nowF
                local th = os.clock()
                holdFrozenParts(root)
                mark("hold", th)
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

    -- Catastrophic fling rescue: runs regardless of flashback/selfmove/armed.
    -- Tier-1 rollback handles an impulse the client still owns; this is for
    -- the case where the fling keeps overriding our writes and the root leaves
    -- the map. After FlingRescueHold seconds, snap to the last safe anchor; if
    -- there is no usable anchor or repeated snaps do not take, kill the
    -- character so the server respawns it back on the map.
    if CONFIG.FlingRescue then
        local nowR = os.clock()
        local catastrophic = (not inMapBounds(root.Position))
            or vel.Magnitude > CONFIG.FlingRescueSpeed
        if catastrophic then
            if flingStuckSince == 0 then flingStuckSince = nowR end
            if (nowR - flingStuckSince) >= CONFIG.FlingRescueHold then
                -- Only the recorded position matters: its velocity is clamped
                -- below before it is written back, and an attack that was
                -- already moving us can leave lastSafe.vel over the rescue cap.
                local anchorOK = lastSafe and lastSafe.cframe
                    and inMapBounds(lastSafe.cframe.Position)
                if anchorOK then
                    local safeVel = clampVelocity(lastSafe.vel or Vector3.zero,
                        CONFIG.MaxHorizontalSpeed, CONFIG.MaxUpSpeed, CONFIG.MaxDownSpeed)
                    root.AssemblyLinearVelocity = safeVel
                    root.AssemblyAngularVelocity = Vector3.zero
                    root.CFrame = lastSafe.cframe
                    prevVel = safeVel
                    prevJumpPos, prevJumpAt = root.Position, nowR
                    flingStuckSince = 0
                    stats.blocks = stats.blocks + 1
                    stats.flingRescues = stats.flingRescues + 1
                    stats.lastBlockKind = "fling-rescue"
                    stats.lastBlockVel = vel
                    if (nowR - flingRescueAt) <= CONFIG.FlingRescueRetry then
                        flingRescueAttempts = flingRescueAttempts + 1
                    else
                        flingRescueAttempts = 1
                    end
                    flingRescueAt = nowR
                    if CONFIG.Verbose and (nowR - stats.lastWarnAt) > 1 then
                        stats.lastWarnAt = nowR
                        warn(string.format("[AntiFling] fling rescue -> last safe anchor (vel=%.0f)",
                            vel.Magnitude))
                    end
                    if flingRescueAttempts > CONFIG.FlingRescueRespawnAfter then
                        flingRescueAttempts, flingRescueAt = 0, 0
                        stats.flingRespawns = stats.flingRespawns + 1
                        stats.lastBlockKind = "fling-respawn"
                        warn("[AntiFling] fling rescue rollback did not hold - forcing respawn")
                        pcall(function() hum.Health = 0 end)
                    end
                else
                    flingStuckSince = 0
                    flingRescueAttempts, flingRescueAt = 0, 0
                    stats.flingRespawns = stats.flingRespawns + 1
                    stats.lastBlockKind = "fling-respawn"
                    warn("[AntiFling] fling rescue - no safe anchor, forcing respawn")
                    pcall(function() hum.Health = 0 end)
                end
                return
            end
        else
            flingStuckSince = 0
            if (nowR - flingRescueAt) > CONFIG.FlingRescueRetry then
                flingRescueAttempts = 0
            end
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
    local clickTeleport = CONFIG.ClickTeleportAllow
        and (os.clock() - lastClickAt) <= CONFIG.ClickTeleportWindow
    local allowedTeleport = false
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
        elseif clickTeleport then
            -- deliberate click-to-teleport (Infinite Yield click TP, including
            -- keybind-hold rapid clicking and clicking inside a debris storm):
            -- the click is the authorization, so no attack-evidence block and
            -- no rapid-chain rollback. Clear the prior hold/streak so the next
            -- click starts clean from the new spot.
            noteReject("teleport-click")
            teleportHoldCF, teleportHoldUntil = nil, 0
            extStreakCount, extStreakAt = 0, 0
            extStreakCF, extStreakVel, extStreakAng = nil, nil, nil
            jumpStreak = 0
            allowedTeleport = true
        else
            -- Natural game teleports (round over -> waiting platform/lobby,
            -- disaster resets, lifts) are ONE unexplained CFrame jump, often
            -- arriving while storm debris is still flying and fastAlert/
            -- spearAlert are hot. Blocking that first jump as "teleport-attack"
            -- trapped the player in the finished round. A body-fling throws you
            -- over and over; the chain below still catches that after
            -- TeleportRepeatJumps jumps inside TeleportRepeatWindow.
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

            -- A manual TP is allowed unconditionally: one jump is human input,
            -- even next to a running player or inside a debris storm. Only a
            -- rapid chain (3+ unexplained jumps inside TeleportRepeatWindow)
            -- is a teleport-fling loop and gets rolled back to the position
            -- held from before the chain.
            local rapidFling = extStreakCount >= CONFIG.TeleportRepeatJumps

            if rapidFling then
                noteBlock("teleport-run")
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
            allowedTeleport = true
        end
    end
    -- suspectNear jump rollback is for small unexplained jumps around a fast
    -- rider, never for a big teleport the guard above just accepted (game
    -- round teleport, IY tp): resyncing it immediately would otherwise let a
    -- second replicated CFrame update roll the player back to the old round.
    if isJump and suspectNear and not clickTeleport and not allowedTeleport then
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
        recordSafe(root, vel, ang)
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
            recordSafe(root, clampedVel, clampedAng)
            prevVel = clampedVel
            return
        end
    end

    -- normal frame: becomes the safe anchor (also resyncs after a legit
    -- game/own-script teleport, since a pure CFrame move has no spike)
    recordSafe(root, vel, ang)
    prevVel = vel
end

local function shutdown()
    if not Runtime.alive then return end
    Runtime.alive = false
    releaseSimClaim()
    restoreGhosted()
    restoreLooseGhosted()
    resetGhostQueue()
    resetSpearWatch()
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
            resetSpearWatch()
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
            "enabled=%s blocks=%d lastKind=%s lastBlockVel=%s armed=%s ghost=%s ghostedParts=%d looseGhosted=%d looseMax=%.0f looseParts=%d freezes=%d bodySkips=%d bodyUnstuck=%d ghostReassert=%d reject=%s tpSeen=%d shieldHidden=%d storm=%s stormParts=%d fast=%s fastParts=%d fastAlerts=%d stops=%d stopThreats=%d stopAlerts=%d spear=%s spearParts=%d spearAlerts=%d preFreezes=%d preHeld=%d preHot=%d flingRescues=%d flingRespawns=%d welds=%d preBlocks=%d",
            tostring(CONFIG.Enabled), stats.blocks, stats.lastBlockKind,
            tostring(stats.lastBlockVel), tostring(os.clock() <= armedUntil),
            tostring(CONFIG.GhostPlayers and CONFIG.Enabled), ghostedCount(), looseGhostedCount(),
            looseMaxSpeed, looseScanParts, stats.freezes, stats.bodySkips, stats.bodyUnstuck,
            stats.ghostReassert, stats.lastReject, stats.tpSeen, stats.shieldHidden,
            tostring(stormActive), stormUnanchored,
            tostring(os.clock() < fastAlertUntil), looseFastParts, stats.fastAlerts,
            stats.stops, stats.stopThreats, stats.stopAlerts,
            tostring(os.clock() < spearAlertUntil), spearWatchedNum, stats.spearAlerts,
            stats.preFreezes, PreFreeze.frozenNum,
            PreFreeze.hotNum,
            stats.flingRescues, stats.flingRespawns,
            stats.flingWelds, stats.preBlocks)
    end,
    -- internal state, for catching a live fling that went through. The stats
    -- string only says what happened; this says which window was standing open
    -- at the moment the guard read the frame.
    debug = function()
        local now = os.clock()
        local _, hum, root = getLocal()
        return string.format(
            "now=%.2f extremeSince=%.2f selfMoveFor=%.2f armedFor=%.2f suspectNearFor=%.2f "
                .. "teleportOffFor=%.2f spearFor=%.2f anchor=%s flashback=%s sit=%s vel=%.0f",
            now, extremeSince, math.max(0, selfMoveUntil - now),
            math.max(0, armedUntil - now), math.max(0, suspectNearUntil - now),
            math.max(0, teleportGuardOff - now), math.max(0, spearAlertUntil - now),
            tostring(lastSafe ~= nil),
            tostring(G.__FlashbackActive), tostring(hum and hum.Sit),
            root and root.AssemblyLinearVelocity.Magnitude or -1)
    end,
    -- average CPU ms/frame per section over the last window; resets on read.
    perfAvg = function()
        local f = math.max(1, perfFrames)
        local function avg(k) return (perfSum[k] or 0) * 1000 / f end
        local s = string.format(
            "frames=%d avgMs/frame: ghostSweep=%.3f ghostDrain=%.3f release=%.3f closeGhost=%.3f motion=%.3f joints=%.3f armed=%.3f "
                .. "spear=%.3f(q%.3f nq%.3f nl%.3f loop%.3f ghost%.3f) stop=%.3f(q%.3f w%.3f) loose=%.3f(q%.3f w%.3f) freeze=%.3f(q%.3f w%.3f) hold=%.3f preFreeze=%.3f(near%.3f hot%.3f q%.3f scan%.3f[wide%.3f pin%.3f]) preHold=%.3f",
            perfFrames, avg("ghostSweep"), avg("ghostDrain"), avg("release"), avg("closeGhost"),
            avg("motion"), avg("joints"), avg("armed"), avg("spear"),
            avg("spQuery"), avg("spNearQuery"), avg("spNearLoop"), avg("spLoop"), avg("spGhost"),
            avg("stop"), avg("stopQuery"), avg("stopWalk"),
            avg("loose"), avg("looseQuery"), avg("looseWalk"),
            avg("freeze"), avg("freezeQuery"), avg("freezeWalk"), avg("hold"),
            avg("preFreeze"), avg("preNear"), avg("preHot"), avg("preQueue"), avg("preScan"),
            avg("preScanWide"), avg("preScanPin"),
            avg("preHold"))
        for k in pairs(perfSum) do perfSum[k] = 0 end
        perfFrames = 0
        return s
    end,
    -- worst-case CPU cost per heartbeat section since the last call, in ms.
    -- This is how a periodic hitch gets named instead of guessed at: the one
    -- number that spikes is the section eating the frame.
    perf = function()
        local s = string.format(
            "ghostSweep=%.1f ghostDrain=%.1f release=%.1f closeGhost=%.1f armed=%.1f "
                .. "spear=%.1f (parts %d) "
                .. "stop=%.1f (q%.1f w%.1f) "
                .. "loose=%.1f (q%.1f w%.1f n%d) freeze=%.1f (q%.1f w%.1f n%d) hold=%.1f preFreeze=%.1f preHold=%.1f storm=%s parts=%d",
            perf.ghostSweep * 1000, perf.ghostDrain * 1000, perf.release * 1000,
            perf.closeGhost * 1000, perf.armed * 1000,
            perf.spear * 1000, spearWatchedNum,
            perf.stop * 1000, perf.stopQuery * 1000, perf.stopWalk * 1000,
            perf.loose * 1000, perf.looseQuery * 1000, perf.looseWalk * 1000, looseScanParts,
            perf.freeze * 1000, perf.freezeQuery * 1000, perf.freezeWalk * 1000, freezeBoxParts,
            perf.hold * 1000, perf.preFreeze * 1000, perf.preHold * 1000,
            tostring(stormActive), stormUnanchored)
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

trackConn(RunService.Heartbeat:Connect(function()
    local ok, err = xpcall(onHeartbeat, debug.traceback)
    if not ok then
        Runtime.lastErr = "heartbeat: " .. tostring(err)
        if Runtime.lastErrPrint ~= Runtime.lastErr then
            Runtime.lastErrPrint = Runtime.lastErr
            warn("[AntiFling] " .. Runtime.lastErr)
        end
    end
end))

local function preStep()
    if not Runtime.alive or not CONFIG.Enabled then return end
    local myChar, hum, root = getLocal()
    if not myChar or not root or not root.Parent or not hum or hum.Health <= 0 then return end
    Runtime.restoreAnchoredGhosts(os.clock())
    local tj = os.clock()
    -- root joints/constraints every pre-physics frame: a weld parented in
    -- workspace with Part1 = root never appears in a character scan and can
    -- spin the whole rig before the 5 Hz descendant pass catches it
    Runtime.stripRootJoints(myChar, hum, root)
    Runtime.stripForeignJoints(myChar, hum)
    mark("joints", tj)
    local tmg = os.clock()
    Runtime.preMotionGuard(myChar, hum, root)
    mark("motion", tmg)
    if CONFIG.GhostPlayers then
        local tcg = os.clock()
        -- every pre-physics frame: an attacker replays CanCollide=true on their
        -- rig from their own client, so the 0.5 s heartbeat sweep loses the race
        reassertCloseGhosts(root.Position)
        mark("closeGhost", tcg)
    end
    local wantPre = CONFIG.PreFreezeEnabled
    local wantSpear = CONFIG.SpearGuard or CONFIG.GhostAllUnanchored
    if not wantPre and not wantSpear then return end
    if wantPre then
        local tp = os.clock()
        PreFreeze.step(myChar, root)
        mark("preFreeze", tp)
    end
    if wantSpear then
        -- quiet storm: the spear-only path skips the per-frame watch here.
        -- GhostAllUnanchored still runs every frame. Pre-freeze is independent
        -- and always runs above, bounded per scan.
        local quietStorm = stormActive and os.clock() >= fastAlertUntil
        -- flooded fields always run spearStep: its near box is the every-frame
        -- contact safety net and its wide loop is the cheap saturated path
        if CONFIG.GhostAllUnanchored or Runtime.isFlooded() or not quietStorm then
            local t0 = os.clock()
            spearStep(myChar, root)
            mark("spear", t0)
        end
    end
end

-- before the physics step: a part that moved this frame is ghosted before
-- the solver can apply its impulse to the character
local preSimSignal = nil
do
    local okP, sigP = pcall(function() return RunService.PreSimulation end)
    if okP and sigP then preSimSignal = sigP end
    if not preSimSignal then
        local okS, sigS = pcall(function() return RunService.Stepped end)
        if okS and sigS then preSimSignal = sigS end
    end
end
trackConn((preSimSignal or RunService.Heartbeat):Connect(function()
    local ok, err = xpcall(preStep, debug.traceback)
    if not ok then
        Runtime.lastErr = "preStep: " .. tostring(err)
        if Runtime.lastErrPrint ~= Runtime.lastErr then
            Runtime.lastErrPrint = Runtime.lastErr
            warn("[AntiFling] " .. Runtime.lastErr)
        end
    end
end))

local function onDescendantAdded(inst)
    if inst:IsA("Humanoid") then
        forgetHumanoidCaches()
    end
    Runtime.registerMover(inst)
    queueNewStopPart(inst)
    queueSpearCandidate(inst)
    PreFreeze.queue(inst)
end
trackConn(workspace.DescendantAdded:Connect(onDescendantAdded))

trackConn(UserInputService.InputBegan:Connect(function(input, gameProcessed)
    if gameProcessed then return end
    if input.UserInputType == Enum.UserInputType.MouseButton1 then
        lastClickAt = os.clock()
    elseif input.KeyCode == CONFIG.ToggleKey then
        API.toggle()
    end
end))

trackConn(player.CharacterAdded:Connect(function()
    cached.char, cached.hum, cached.root = nil, nil, nil
    lastSafe = nil
    prevVel = nil
    armedUntil = 0
    flingStuckSince = 0
    flingRescueAttempts, flingRescueAt = 0, 0
end))

-- live-reload (Real MCP) teardown, when running under it
local liveState = nil
pcall(function() liveState = STATE end)
if type(liveState) == "table" then
    liveState.onCleanup(shutdown)
end

for _, d in ipairs(workspace:GetDescendants()) do
    if Runtime.moverClassSet[d.ClassName] then Runtime.registerMover(d) end
end
sweepGhostPlayers()
drainGhostQueueFully() -- apply at load rather than over the next few seconds
Runtime.restoreAnchoredGhosts(os.clock())
local clearedAtLoad = releaseStuckBodies() -- clear pins left by a previous instance
if clearedAtLoad > 0 then
    print(string.format("[AntiFling] released %d anchored body parts left by a previous run", clearedAtLoad))
end
print("[AntiFling] loaded - spikes blocked, players ghosted, world physics untouched | F9 toggle | getgenv().AntiFling.stats()")

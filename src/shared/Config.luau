--!strict
-- Every tuning number in one place so balance passes never touch logic.

local Config = {}

Config.SchemaVersion = 1
Config.BuildNumber = 62 -- shown in the corner of the HUD; bump with every published version

-- Active ragdoll muscles (Ragdoll.luau) -------------------------------------
-- Each joint's muscle torque at strength 1 is a few times the gravity torque of everything below
-- it (6x neck and waist, 7x arms, 9x legs), and its responsiveness is 12-20. These scale all of
-- them: higher = stiffer and snappier (more "animated"), lower = floppier. (A knocked-down body's
-- slack muscles don't scale with them.) The gravity torque is worked out at standard gravity
-- (Ragdoll's SIZING_GRAVITY), not the world's, so changing gravity leaves the muscles alone.
-- (Values from the build 18 playtest tuning.)
Config.MuscleStrength = 6.3
Config.MuscleSpeed = 2.35
-- extra multipliers per body region: arms (shoulders, elbows), legs (hips, knees), torso (waist, neck)
Config.MuscleArms = 4.1
Config.ArmSpeed = 3.4 -- (arm responsiveness)
Config.MuscleLegs = 2.9
Config.MuscleTorso = 1
Config.LimpTorque = 0.295 -- knocked down: fraction of each muscle left (well under gravity)
Config.BodyFriction = 0.77
Config.FootFriction = 0.9 -- shins: their bottoms are the soles
Config.HitReact = 1.4 -- how hard a struck part snaps away, relative to the body's knockback

-- Weight behind punches (FighterPoser.PunchDrive): through the wind-up the body coils away a
-- little, then as the fist goes out the hips turn into the punch, the chest twists further and
-- leans forward, and the fighter steps in. (Every one-handed punch, presets and custom moves.)
Config.PunchCoil = 0.3 -- how far the body winds away first, as a fraction of the turn
Config.PunchHipTurn = 22 -- degrees the hips turn into the punch
Config.PunchChestTurn = 26 -- degrees the chest twists on top of that
Config.PunchLean = 16 -- degrees the chest leans forward into it
Config.KickLean = 5.5 -- degrees the chest leans back against a kick at hip height (more for higher kicks)
Config.PunchStep = 9.5 -- studs/s step forward as the fist goes out (moves with their own lunge use that)

-- Body look ------------------------------------------------------------------
-- The torso, arms and legs as skinned meshes that stretch round the joints (Body.LoadSkins);
-- false: rounded blocks with knuckles at the joints.
Config.SkinnedBodies = true

-- Classic clothing on a skinned body (Body.Dress). 0: flat pictures on the blocks' faces (they
-- can't bend, so skin shows where a joint stretches); 1: both; 2: wrapped onto the body's own
-- surface, so it stretches round the joints with the skin. (Rounded-block bodies always use the
-- flat pictures.)
Config.ClothWrap = 2
-- 1 reverses the wrapped clothing's offsets (which way a Texture's offset runs isn't documented;
-- if the wrapped clothes come out scrambled, this puts them right).
Config.ClothFlip = 0

-- Admin tuning menu (F2; shared/Tuning) ---------------------------------------
-- Who may change the physics live for a whole server. TuningForEveryone: everybody (only for
-- private testing: off since build 57, ready to go public). Otherwise: in a group-owned game,
-- members at AdminGroupRank or above (254 = Admin, 255 = Owner by default); in a user-owned game,
-- the owner; anyone in AdminUserIds; everyone in Studio.
Config.TuningForEveryone = false
Config.AdminGroupRank = 254
Config.AdminUserIds = {} :: { number }

-- Balance (Balance.luau) ------------------------------------------------------
-- Nothing holds a fighter up but physics: a lift force under the middle of the body carries its
-- weight, a torque keeps the hips and chest upright, and the legs step to keep the feet under
-- the centre of mass. When the centre of mass gets too far outside the feet (or the body tips
-- too far) the lift and torque fade out and the fighter falls over for real.
Config.Balance = {
	WalkScale = 0.9, -- walking speed, as a fraction of the style's walkSpeed (legs have to keep up)
	StandHeight = 0.99, -- pelvis height while standing, as a fraction of straight-legged height
	LiftGain = 185, -- 1/s^2: how hard the lift corrects the pelvis height
	DriveGain = 10.5, -- 1/s: how hard the body chases the walking speed
	DriveAccel = 155, -- studs/s^2: most it can accelerate or brake by itself
	CentreGain = 22.5, -- standing still: how hard the hips are pulled back over the feet
	UprightTorque = 1.6, -- hip torque, as a multiple of the body's weight x height
	ChestTorque = 1.6, -- chest torque, as a multiple of the upper body's weight x torso height
	UprightSpeed = 31.5, -- responsiveness of the upright torque
	CaptureTime = 0.02, -- s: how far ahead the centre of mass is projected (the capture point)
	StepError = 0.3, -- studs the capture point may leave the feet before a step
	FootDrift = 0.6, -- studs a foot may drift from where it belongs before it steps back
	StepTime = 0.28, -- s: one step standing; walking steps get quicker with speed
	MinStepTime = 0.16,
	MaxStep = 2.2, -- studs from the planted foot
	StepLift = 0.8, -- studs the foot lifts (plus a little with speed)
	StanceWidth = 0.28, -- studs each foot sits outside its hip
	CrouchHeight = 0.62, -- crouched (Ctrl): pelvis height, as a fraction of straight-legged height...
	CrouchLean = 12, -- ...degrees the body leans forward...
	CrouchWiden = 0.15, -- ...and studs each foot moves further out
	Stagger = -0.17, -- studs the lead (left) foot sits forward, the rear foot back
	FallRadius = 1.05, -- studs the capture point may be outside the feet at strength 0 (+0.6 at 1)
	FallFade = 1.0, -- studs over which the lift and torque fade out past that
	FallTilt = 17, -- degrees of chest tilt where support starts to fade...
	FallTiltLimit = 66, -- ...and where it is gone
	Grace = 1.0, -- s after standing up when a stumble can't drop you
	-- getting up: the lift raises the body to the get-up keys' height and holds it there (it can
	-- pull down as well as push up, so the legs straightening against the floor can't throw it)
	GetUpRise = 4.5, -- studs/s the body may rise at most, getting up and for RiseHold s after
	RiseHold = 0.5,
	-- in the air (jump flips)
	AirTorque = 1.2, -- torque that spins the body, as a multiple of its mass x height x 196.2
	AirSpeed = 64, -- responsiveness of that torque
	AirLead = 70, -- degrees the spin target may run ahead of the body
	LandHeight = 1.3, -- touchdown: the centre of mass comes down within this x standing height
	LandGrace = 0.4, -- s after a clean (upright) landing when a stumble can't drop you...
	LandLift = 6, -- ...and the legs may lift up to this x gravity to soak up the drop
}

-- Consciousness (replaces the old balance meter) -----------------------------
-- Hits drain consciousness, head hits most. Low consciousness weakens the muscles and the
-- balance (you sag, sway and fall from smaller pushes); at 0 you are knocked out. It comes back
-- by itself shortly after the last hit.
Config.MaxConsciousness = 100
Config.ConsciousnessRegenDelay = 2 -- seconds without being hit before it comes back
Config.ConsciousnessRegen = 12 -- per second
Config.HeadConsciousness = 1.0 -- fraction of a hit's damage taken off consciousness: head
Config.TorsoConsciousness = 0.35 -- torso
Config.LimbConsciousness = 0.15 -- arms and legs
Config.DazedStrength = 0.25 -- strength left at (almost) no consciousness; 1 when fully awake
Config.DazedBelow = 45 -- the screen blurs and the body sways below this
-- A big hit takes the legs out from under you: a hit of KnockdownHit damage or more knocks you
-- down at once (limp, flung), and one of KnockoutHit or more leaves you unconscious (as does any
-- hit of that much that puts you on the floor within KnockoutFallWindow seconds, and running out
-- of consciousness). Smaller hits only shove you: you stay up if your legs can catch it.
Config.KnockdownHit = 21
Config.KnockoutHit = 42
Config.KnockoutFallWindow = 1.5

-- Health, knockouts and respawning ------------------------------------------
-- Health is never shown: it is your overall state in the background. It never comes back by
-- itself: it only goes down (every hit's full damage, falls, hits on the floor) until you respawn.
-- A hit that takes the last of it kills you wherever it lands: you drop limp on the spot. (Out of
-- consciousness, or floored by a big hit, you're knocked out instead.)
-- Knocked out or dead you don't get up: the screen closes in (client/Vignette)
-- and you respawn after RespawnTime, or sooner by pressing G (gamepad R1, the touch Grab button).
Config.MaxHealth = 100 -- (one full-power hit to the body or head takes it all; tuning it applies at once)
Config.RespawnTime = 5
Config.RespawnEarliest = 0.4 -- seconds out before G works (a held grab key doesn't skip it)
Config.RespawnFade = 0.2 -- seconds the screen takes to go black before the respawn
Config.FallCredit = 4 -- seconds a fall still counts as the last attacker's knockdown

-- Injuries -------------------------------------------------------------------
-- Every hit also hurts the part it lands on (shared/Injury.luau), and stays hurt until you
-- respawn, like health. Nothing shows a number: the HUD's body icon colours each part.
Config.Injury = {
	Head = 90, -- damage that leaves the head as hurt as it gets...
	Torso = 160, -- ...the body...
	Arm = 70, -- ...an arm (upper arm and forearm together)...
	Leg = 90, -- ...a leg
	ArmWeak = 0.5, -- a fully hurt arm's muscles lose this much strength (it swings slower, so hits softer)
	LegWeak = 0.45, -- a fully hurt leg's muscles lose this much strength (kicks slower, so softer)
	LegSlow = 0.35, -- walking speed lost with the worse leg fully hurt...
	LegDrive = 0.4, -- ...and how much less hard the legs push the body around (shoves move it more)
	TorsoTire = 0.5, -- stamina comes back this much slower with the body fully hurt
	HeadDaze = 0.5, -- consciousness comes back this much slower with the head fully hurt
}

-- Fighters ------------------------------------------------------------------
Config.MaxStamina = 100
Config.StaminaRegenDelay = 0.6
Config.StaminaRegen = 22
Config.LowStaminaThreshold = 25 -- below this joints get weaker
Config.GetUpConsciousness = 60 -- consciousness restored on standing up (at least)
Config.GetUpInvulnerability = 0.9 -- seconds after standing; stops endless juggling
Config.MaxDownTime = 6
Config.GroundHitDelay = 0.45 -- each ground hit pushes the get-up back this much
Config.GroundHitConsciousnessDrain = 12 -- taken from the get-up pool per ground hit
-- Half Punch-style knockdowns: the muscles go slack and the body falls limp, then you hold a
-- direction to get up
Config.GetUpDuration = 1.7 -- seconds of push-up / rise animation; let go or get hit and you drop again
Config.GetUpRetryDelay = 0.6 -- limp time after a get-up is cut short before you can try again
Config.KnockdownFling = 0.6 -- knockback multiplier along the ground (and down) on the hit that knocks you down; its upward part counts in full
Config.KnockdownLift = 14 -- extra upward studs/s on that hit (less the more it drives down: none for a straight-down slam)
Config.FallTiltUp = 0.45 -- you've fallen when your chest's up vector is below this, with your hips down by the floor...
Config.FallFloorHeight = 0.8 -- ...(within this many stand heights of it). Your own client reports it at once;
Config.FallTiltTime = 0.3 -- the server also counts it on its own after this long (at once coming down from a jump)

-- Damage --------------------------------------------------------------------
-- Damage comes from mass and speed alone (shared/HitMath): the weight of the body that hits and
-- how fast it hits (a fist, a foot, a knee, a head: its speed against the part it lands on; a
-- body slammed into a wall or the floor: its own speed). No move, part or kind of hit counts for
-- more than another. Power grows much faster than speed, so one clean, fast hit can kill
-- (FullPowerDamage >= MaxHealth) while jabs only wear you down: a jab at ~35 studs/s does about a
-- quarter of a full-power hit. A heavier build hits (and slams) harder. The admin panel (F2) logs
-- every hit's speed and damage.
Config.FullPowerSpeed = 60 -- studs/s: a hit landing this fast is a full-power hit...
Config.FullPowerMass = 11.55 -- ...from a body this heavy (a standard fighter, avatar head and all: Roblox mass units)...
Config.FullPowerDamage = 100 -- ...and does this much damage (twice the mass, twice the damage)
Config.PowerCurve = 2.5 -- damage grows with speed to this power (2 = like kinetic energy; higher = only the fastest hits hurt)
Config.MinContactSpeed = 6 -- slower contacts are brushes, not hits
-- Body impacts (shared/Impact.luau): any part of your body that runs into another fighter fast
-- enough hurts them, not only a move's fist or foot (knees and shins in a flip, headbutts,
-- shoulders, a body coming down on someone). Same mass and speed as any hit.
Config.ImpactMinSpeed = 20 -- studs/s (relative) before a contact hurts; slower is a bump
Config.ImpactDownedSpeed = 35 -- ...against a body lying on the floor (stepping over one doesn't hurt it)
Config.ImpactCooldown = 0.35 -- s between one fighter's impacts on the same fighter
Config.ImpactSpeedCap = 110 -- most an impact's speed can count for (anti-cheat; plus the victim's own speed)
Config.HandMinSpeed = 12 -- held (mouse-controlled) hands must be swung to hit
Config.HandSpeedCap = 130 -- most a held-hand hit's speed can count for (anti-cheat)
Config.HandHitCooldown = 0.45 -- per victim, per hand
Config.HandStamina = 4

-- Half Sword-style controls --------------------------------------------------
Config.HandSensitivity = 0.0041 -- fist offset per pixel of mouse travel (~220 px = full sweep)
Config.HandRange = 1.3 -- how far the fist offset can go each way (beyond 1 over-extends)
Config.HandAnchorTravel = 0.8 -- a held fist starts where the hand already is; it joins the mouse's own path over this much mouse travel (offset units)
Config.HandMaxHeight = 0.5 -- studs a held fist's centre may go above the top of the head
-- The elbow follows the swing: it turns away from the way the mouse moves the fist (up behind an
-- overhand or a hook, down under an uppercut), then settles back out to the side.
Config.ElbowSwing = 1.2 -- how far the swing turns the elbow (0 = off)
Config.ElbowSwingSpeed = 4 -- mouse speed (fist offsets/s) that turns it all the way
Config.DoubleClickTime = 0.3 -- second click within this = jab
Config.TurnRate = 300 -- degrees/s the body can turn toward the camera
Config.TurnRateAttack = 120
Config.TurnEase = 7 -- turn speed per degree still to go (eases in near the end)
Config.RunSpeedMult = 1.45 -- Shift
Config.RunStamina = 9 -- per second while running
Config.AutoGetUp = 6 -- seconds after you could have got up before the get-up starts on its own
Config.MaxHitDamage = 200 -- no hit does more (it bends toward this past 60% of it)
-- The parts a hit can land on (forearm and fist are one part: there is no separate hand)
Config.HitParts = {
	Head = true,
	UpperTorso = true,
	LowerTorso = true,
	HumanoidRootPart = true,
	LeftUpperLeg = true,
	RightUpperLeg = true,
	LeftLowerLeg = true,
	RightLowerLeg = true,
	LeftUpperArm = true,
	RightUpperArm = true,
	LeftLowerArm = true,
	RightLowerArm = true,
} :: { [string]: boolean }
Config.ArmParts = {
	LeftUpperArm = true,
	RightUpperArm = true,
	LeftLowerArm = true,
	RightLowerArm = true,
} :: { [string]: boolean }
Config.KnockbackPerDamage = 0.65 -- studs/s of knockback per point of damage...
Config.MaxKnockback = 45 -- ...up to this (a killing blow flings the body, it doesn't launch it)
-- A hit knocks the victim the way the fist (or foot) was travelling: a hook from the side knocks
-- them sideways, an uppercut lifts them, an overhand drives them down into the floor. This much
-- of the direction follows the swing; the rest points straight away from the attacker. (Never
-- back toward the attacker.)
Config.KnockbackSwing = 0.3

-- Slams (server/SlamService): a body flung into a wall or a solid item hurts --------
-- Only a body that's been launched counts (down, held, or hit in the last second): walking,
-- running or dodging into a wall never hurts (unless it's going SlamAnySpeed: flung by anything).
-- The speed is how fast it was going into the surface; the damage is its mass and that speed,
-- as for any hit (shared/HitMath).
Config.SlamMinSpeed = 30 -- studs/s into a wall before a slam hurts (a throw goes 55)
Config.SlamCooldown = 0.5 -- s between one body's slams
Config.SlamAnySpeed = 21 -- studs/s into a wall that hurts any body, launched or not
-- A launched body slammed down onto the floor (dropped from a jump while held, a ragdoll coming
-- down from a throw or a launch): its mass and how fast it came down. (A body tipping over where
-- it stands comes down at about 25 studs/s: under this, it doesn't hurt.)
Config.FloorSlamMinSpeed = 18
-- Coming down on the body you're slamming (holding it, or let go of it this long ago and still
-- next to it): it breaks your fall. No fall damage, and if you topple it's no knockdown: you can
-- get up at once.
Config.SlamCushionTime = 1

-- Breakable props (server/PropService): crates, barrels, chairs and tables on every map. Fists,
-- feet and bodies slammed into them break them (the fighter's mass and the speed, as any hit);
-- they come back after PropRespawn seconds, and all of them whenever the map changes.
Config.PropHealth = { Crate = 45, Barrel = 60, Chair = 30, Table = 70 }
Config.PropMinSpeed = 16 -- studs/s (relative) before a hit hurts a prop
Config.PropRespawn = 30 -- s before a broken prop comes back

-- Glass (server/WindowService): the Office's windows give way easily (build 58). Whatever goes
-- into a pane takes a hit's damage off it: the weight behind it at its speed into the glass
-- (shared/HitMath.Damage). A flying, held or downed body counts from WindowMinSpeed, and a held
-- body has its holder's weight behind it too (run someone into the glass and it smashes); a
-- fighter's own fists and feet count when they're swung (any attack, or a mouse-held fist) at
-- WindowStrikeSpeed or more (a good punch smashes a pane, a soft one cracks it). Walking or
-- running into the glass yourself never breaks it. A pane that has taken WindowHealth smashes and
-- whatever hit it goes on through (a body knocked into it at about 27 studs/s, or thrown); a body
-- that doesn't break it slams into it as into a wall. Smashed panes come back after WindowRespawn
-- seconds, and all of them whenever the map changes.
Config.WindowHealth = 14
Config.WindowMinSpeed = 12 -- studs/s into the glass: a flying, held or downed body
Config.WindowStrikeSpeed = 20 -- studs/s into the glass: a swung fist or foot
Config.WindowRespawn = 25
-- How far ahead of a flying body (seconds of flight) the server smashes a pane it will go
-- through: the body's own machine must hear the pane is gone before it gets there.
Config.WindowLookahead = 0.35

-- Fall damage (from a height, on the feet or not; a launched body slamming down is a floor slam).
-- A height rule, not a hit: the Rooftop's edges are ring-outs.
Config.FallSafeHeight = 12
Config.FallDamagePerStud = 2.2
Config.MaxFallDamage = 70
Config.LethalFall = 19 -- studs: a fall this far kills outright (thrown off the Rooftop onto the street)
-- Below this height a body has fallen out of the world: it respawns (the Office's street is 200
-- studs down, the Rooftop's 110).
Config.VoidY = -400

-- Map hazards (server/HazardService): fire sets you on fire; the fuse box shocks and throws you off
-- (`push` studs/s); the steam vent sits `idle` s, warns for `warn` s, then is live for `up` s,
-- launching whoever is over it.
Config.Hazards = {
	-- touching fire: `damage` (at most once per `every` s) and you're on fire for `burnTime` s
	-- from the last touch, losing `burnShare` of your health a second (every `tick` s; `daze` of
	-- the usual knock to your consciousness): 10 s x 11% is death from full health
	Fire = { damage = 4, every = 1, burnTime = 10, burnShare = 0.11, tick = 0.5, daze = 0.2 },
	Shock = { damage = 15, every = 1.2, push = 45 },
	Vent = { damage = 3, every = 10, idle = 5, warn = 1.3, up = 0.8, launch = 46, throw = 22 },
}

-- Stamina costs -------------------------------------------------------------
Config.MoveStaminaBase = 6
Config.MoveStaminaPerBudget = 0.35

-- Jump flip (Space) ---------------------------------------------------------
-- Straight up, in the plain default pose with the legs a little bent; WASD spins the body in the
-- air (W/S flip forward / back, A/D cartwheel left / right; let go to stop) and the legs hinge
-- apart with the spin. Kicks and punches still work up there (jump kicks). Land on your feet or
-- fall over.
Config.JumpVelocity = 55 -- studs/s straight up (about 14 studs high and 1 s in the air at gravity 108)
-- A flip starts slow and speeds up the longer the direction is held: the spin speed doubles
-- every FlipDoubleTime seconds, up to FlipMaxSpeed (a held flip turns about 300 degrees in a jump's air time).
Config.FlipSpeed = 90 -- degrees/s the spin starts at
Config.FlipDoubleTime = 0.2 -- seconds for the spin speed to double
Config.FlipMaxSpeed = 360 -- degrees/s at most
Config.FlipKneeBend = 45 -- degrees the knees bend in the air (the hips bend half as much)
Config.FlipLegSpread = 75 -- degrees the legs swing apart with the spin (W/S split front and back, A/D straddle)
Config.AirLegTone = 0.45 -- leg muscle strength in the air (lower = the legs swing freer on their hinges)
Config.AirKickPush = 16 -- studs/s forward a kick in the air throws you (more with the move's own lunge)
Config.AirMaxSpeed = 36 -- cap on the horizontal speed moves in the air can throw you to
Config.JumpStamina = 10
Config.JumpCooldown = 0.5
Config.JumpLandGrace = 0.6 -- s past a jump's expected landing that still count as coming down from it (moves are jump kicks)
-- Grabs: each hand grabs on its own (Q left, E right). A press reaches the hand out for
-- GripReachTime; what it touches in that time it holds until the key is pressed again (no time
-- limit). The held part is joined to the fist (shared/Grip.luau): for the whole grab the held
-- body is simulated on the holder's machine, which drives it from what the server publishes
-- (shared/Puppet.luau), so it moves with the hand with no gap and no lag. A capped
-- assist moves the held body where the hand is going: one hand drags (and can pull you off
-- balance) but never lifts a body on its feet; both hands can pick a body up.
Config.CrouchSpeed = 0.5 -- crouched (hold Ctrl), you walk at this share of your walking speed (no running)
Config.CrouchTime = 0.18 -- s to sink into a crouch or come back up
Config.GrabStamina = 15 -- to take hold (the second hand joins for free)
Config.GrabCooldown = 3 -- s before grabbing again after a throw, or after someone broke free
Config.GrabRegrab = 0.4 -- s before grabbing again after simply letting go
Config.GrabBreakPresses = 7 -- mashes to break free (x grip strength, x1.5 against both hands, +1 per Iron Grip point)
Config.GripDrain = 2 -- stamina per second per holding hand (running out doesn't let go)
Config.GripReachTime = 1.5 -- s a grab press keeps the hand reaching for something to hold
Config.GripCatch = 1.2 -- studs from a reaching fist to a body part that count as touching it
Config.GripReach = 1 -- studs a hold may lie past the grab range from the chest (network slack)
Config.GripHoldForce = 400 -- studs/s² x the held body's mass: the most one hand's joint pulls hold and fist together (strong, but jammed bodies give instead of flying apart)
Config.GripHoldSpeed = 20 -- studs/s: the fastest the joint closes a gap between fist and hold (no snap)
Config.GripJoinDelay = 0.3 -- s after the held body is handed over before the joint forms (its ownership has to arrive first)
Config.GripResponsiveness = 150 -- how hard the assist moves the held body where the hand is going (AlignPosition responsiveness, 5..200)
Config.GripLead = 0.15 -- s: a fist that arrives over the network is aimed at this far ahead along its travel (only while the bodies are on different machines, for a moment at the start)
Config.GripPull = 160 -- studs/s² the assist gives one hand to move the whole body sideways (drags a limp body along the floor; never lifts one on its feet)
Config.GripTwoHands = 1.6 -- both hands pull this much harder...
Config.GripLift = 1.4 -- ...and can lift, up to this many times the body's weight
Config.GripHeldDrive = 0.3 -- share of its walking / bracing drive a body keeps while one hand holds it...
Config.GripHeldDrive2 = 0.15 -- ...and while both do (so the grip wins: it can't just walk off)
Config.GripArmTone = 0.3 -- an arm someone holds: its shoulder and elbow muscles at this strength (it can barely swing)
Config.GripSlip = 10 -- studs a hand torn this far from its hold for GripSlipTime slips off (only when something has gone badly wrong)
Config.GripSlipTime = 1
Config.GripKnockOff = 10 -- damage a hit on a holding arm needs to knock that hand off (a weak flail doesn't)
Config.GripCarryReach = 0.6 -- both hands draw the hold in to this fraction of arm's reach in front of the chest
Config.GripHeldWeight = 0.15 -- a held body that's down limp weighs this share of its weight (easy to lift and swing about)
Config.GripLimpLift = 0.5 -- a limp body held in one hand: that hand can lift up to this many times its weight (raise the limb it holds)
Config.GripMaxSpeed = 85 -- studs/s no part of a gripping pair goes past (a jammed pair can't fling itself)
Config.GripMaxSpin = 30 -- rad/s, the same for spin
Config.GripLiftOff = 0.6 -- held and lifted this many studs past standing height (feet off the floor): you lose your footing and go limp
Config.GripLetGoDown = 0.5 -- knocked down while held you can't get up; you can this long after they let go
Config.GrabShove = 0.5 -- attacking with one hand holding shoves (this share of a two-handed throw)
Config.ThrowSpeed = 55 -- a throw does no damage of its own: whatever the body slams into does

-- Procedural joint smoothing ---------------------------------------------------
Config.HitLooseTime = 0.83 -- joint strength dip after being hit
Config.HitLooseFactor = 0.25

-- Validation (server-side, on save and on load) -----------------------------
Config.Validation = {
	MinKeyframes = 2,
	MaxKeyframes = 8,
	MinDuration = 0.25,
	MaxDuration = 2.0,
	MinWindup = 0.12,
	MaxActive = 0.4,
	MinCooldown = 0.3,
	MaxCooldown = 10,
	MinLunge = -30,
	MaxLunge = 40,
	PowerBudget = 60, -- speed x reach x active time; tuned so every preset passes with headroom
	MaxNameLength = 24,
}

-- Hit validation --------------------------------------------------------------
Config.HitWindowEarly = 0.15 -- seconds of slack before the active window (clock skew)
Config.HitWindowLate = 0.45 -- slack after it (latency)
Config.BaseReach = 7.5 -- studs from attacker root to victim part
Config.MaxClaimsPerSecond = 16 -- (moves, held hands and body impacts together)
Config.MaxContactSpeed = 130
Config.ContactSpeedSlack = 30

-- Physics guard ---------------------------------------------------------------
Config.MaxCharacterSpeed = 45 -- horizontal studs/s outside lunge/knockback grace windows
Config.TeleportDistance = 60
Config.PhysicsStrikeLimit = 4

-- Map cycle (server/RoundService) ----------------------------------------------
-- The arena never stops: no rounds, scores or winners. Every MapCycle seconds a map vote pops up
-- for VoteTime seconds while the fight carries on; when it closes the arena moves to the map with
-- the most votes (ties: random; nobody moves if the current map wins).
Config.MapCycle = 300
Config.VoteTime = 20
Config.MinPlayersForBots = 2 -- fill with bots when fewer real fighters are in the arena
Config.ArenaBots = 2
Config.MaxPlayers = 8

-- Rewards -------------------------------------------------------------------
Config.CashPerKnockdown = 5
Config.XPPerKnockdown = 10
Config.XPPerMinute = 6
Config.FarmLimit = 4 -- downs of the same fighter per map cycle that still pay (cash, XP, points)

-- Points, killstreaks and Move spins (shared/Points.luau) ---------------------------------
-- Points for downing someone, kept per life: knocked out (down or out cold) / killed, plus a
-- headshot bonus when the finishing hit was to the head. Points are a score; Move spins come from
-- killstreaks: putting StreakFirst fighters out (out cold or dead) in one life is a spin, then one
-- more every StreakEvery kills after (3, 5, 7...). Every level up is a spin as well. Bots count;
-- training dummies and the gym don't.
Config.Points = { KnockOut = 20, Kill = 30, Headshot = 50 }
Config.StreakFirst = 3
Config.StreakEvery = 2
Config.SpinsPerLevel = 1
Config.StartingSpins = 3 -- every player gets these once, to start their move collection
-- relative odds of each rarity on a spin (only rarities with moves you don't own yet can come up)
Config.RarityWeights = { Common = 55, Rare = 30, Epic = 12, Legendary = 3 }
Config.SpinDupeCash = 100 -- a spin once you own every move pays this much Cash instead
Config.HotbarSlots = 4 -- R T C X: equipped moves

-- Codes (Menu > Codes): each can be redeemed once per player. Keys are upper case (what's typed
-- is trimmed and upper-cased); expires is an os.time() after which it stops working (nil = never).
Config.Codes = {
	KNUCKLES = { spins = 2, cash = 100 },
	FIRSTPUNCH = { spins = 1 },
	SOUNDCHECK = { cash = 250 },
} :: { [string]: { spins: number?, cash: number?, expires: number? } }

-- Daily reward (shared/Daily, ShopService.ClaimDaily, client/DailyReward): one claim a day (days
-- turn over at midnight UTC). Claiming the next day carries the streak on; missing a day starts it
-- again at day 1. After day 7 the week starts over (the streak keeps counting).
Config.DailyRewards = {
	{ cash = 50 },
	{ cash = 75 },
	{ spins = 1 },
	{ cash = 100 },
	{ cash = 150 },
	{ spins = 1 },
	{ spins = 2, cash = 250 },
} :: { { spins: number?, cash: number? } }

-- The tutorial (client/Tutorial): Move spins it makes sure you have to spin your starter moves,
-- and the Cash for finishing it (both once).
Config.TutorialSpins = 2
Config.TutorialCash = 150

-- Builds (shared/Builds.luau): rolled trade-off stats. What one point of each does:
Config.BuildRollPrice = 150 -- Cash per roll (the first roll is free)
Config.BuildEffects = {
	Muscle = 0.03, -- Strength: +3% muscle strength per point (faster swings: harder hits)
	Speed = 0.06, -- Speed: +6% walking and running speed
	WeightSlow = 0.025, -- Weight: 2.5% slower per point...
	KnockTaken = 0.08, -- ...knocked back 8% less...
	KnockDealt = 0.05, -- ...and knocks back 5% harder
	Step = 0.12, -- Reach: steps in 12% further behind strikes...
	Reach = 0.35, -- ...(and the server's reach check allows this many studs more)
	Health = 0.08, -- Toughness: +8% health...
	Daze = 0.05, -- ...and 5% less consciousness lost per hit
	Height = 0.05, -- Height: the body stands 5% taller per point (longer arms and legs)
	Width = 0.06, -- Weight also makes the body 6% wider and thicker per point
}

-- Monetization: the ids of the passes / products on the Creator Dashboard (0 = not made yet: the
-- shop shows "Coming soon"). `robux` is only what the shop shows; the price itself is set on
-- the Dashboard (made through Open Cloud in build 44).
Config.GamePasses = {
	VIP = 2121365414, -- 149 Robux: gold [VIP] chat tag
	SkipSpin = 2121403383, -- 49 Robux: a Skip button on the Move spin's reel (build 57)
}
Config.GamePassPrices = {
	VIP = 149,
	SkipSpin = 49,
}
Config.GamePassIcons = {
	VIP = 124792390616707,
	SkipSpin = 126172559473246,
}
-- Developer products that sell Move spins.
Config.SpinProducts = {
	{ id = 3744944315, spins = 1, name = "1 Move spin", robux = 25, icon = 127428380810044 },
	{ id = 3744944337, spins = 5, name = "5 Move spins", robux = 99, icon = 97075877025627 },
	{ id = 3744944360, spins = 12, name = "12 Move spins", robux = 199, icon = 136857190825373 },
}

-- Levels: xp needed to go from level n to n+1
function Config.XPForLevel(level: number): number
	return 100 + (level - 1) * 40
end

return Config

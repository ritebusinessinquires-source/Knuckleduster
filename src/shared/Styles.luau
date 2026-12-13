--!strict
-- Fighting styles: the stance, stats and basic moves a fighter uses. There are no classes to pick
-- any more: every fighter uses Styles.Default (Brawler) and its basics (jab, straight, front kick,
-- stomp). The other three styles stay as move libraries: their signature moves are in the spin
-- pool (shared/MovePool), which builds its own moves with the helpers in Styles.Make. Every
-- preset move is plain Move data, checked by the validator (see tests/).

local Types = require(script.Parent.Types)
local Config = require(script.Parent.Config)

type Move = Types.Move
type Pose = Types.Pose
type Style = Types.Style
type Keyframe = Types.Keyframe

local Styles = {}

local function V(x: number, y: number?, z: number?): Vector3
	return Vector3.new(x, y or 0, z or 0)
end

local function mirror(v: Vector3): Vector3
	return Vector3.new(v.X, -v.Y, -v.Z)
end

-- Arm pose written for the right arm; mirrored for the left.
local function arm(side: string, sh: Vector3, el: Vector3): Pose
	if side == "Left" then
		return { LeftShoulder = mirror(sh), LeftElbow = mirror(el) }
	end
	return { RightShoulder = sh, RightElbow = el }
end

local function both(sh: Vector3, el: Vector3): Pose
	return {
		RightShoulder = sh,
		RightElbow = el,
		LeftShoulder = mirror(sh),
		LeftElbow = mirror(el),
	}
end

type Frame = { t: number, sh: Vector3?, el: Vector3?, hip: Vector3?, knee: Vector3?, both: boolean?, bothLegs: boolean?, active: boolean?, ease: Types.Ease?, strength: number? }

local function build(id: string, name: string, hand: Types.Hand, frames: { Frame }, extra: { [string]: any }?): Move
	local kfs: { Keyframe } = {}
	for _, f in frames do
		local pose: Pose = {}
		if f.sh and f.el then
			if f.both then
				pose = both(f.sh, f.el)
			else
				pose = arm(if hand == "Left" then "Left" else "Right", f.sh, f.el)
			end
		end
		if f.hip and f.knee then
			pose.RightHip = f.hip
			pose.RightKnee = f.knee
			if f.bothLegs then
				pose.LeftHip = mirror(f.hip)
				pose.LeftKnee = f.knee
			end
		end
		table.insert(kfs, { t = f.t, pose = pose, active = f.active, ease = f.ease, strength = f.strength })
	end
	local move: Move = {
		id = id,
		name = name,
		author = 0,
		hand = hand,
		keyframes = kfs,
		cooldown = 0.4,
		version = Config.SchemaVersion,
	}
	if extra then
		for k, v in extra do
			(move :: any)[k] = v
		end
	end
	return move
end

-- Reusable move shapes ---------------------------------------------------------------------
-- Every preset is big and readable: a deep wind-up before the hit and a follow-through after it.
-- Those frames aren't live (the power budget only counts the active window), so they cost no
-- power; they make the move slower to come out and to recover, and easier to read and dodge.

local function straight(id, name, hand, stance: { Vector3 }, windup: number, extendAt: number, holdTo: number, endAt: number, extra)
	-- cock back (the elbow pulls back past the ribs), snap all the way out, hold, back to stance
	return build(id, name, hand, {
		{ t = 0, sh = stance[1], el = stance[2] },
		{ t = windup * 0.6, sh = V(25, 0, -22), el = V(140) },
		{ t = windup, sh = V(50, 0, -14), el = V(128), active = true, ease = "Quad" },
		{ t = extendAt, sh = V(96, 0, -4), el = V(0), active = true, ease = "Linear" },
		{ t = holdTo, sh = V(94, 0, -4), el = V(6) },
		{ t = endAt, sh = stance[1], el = stance[2] },
	}, extra)
end

local function hook(id, name, hand, stance: { Vector3 }, windup: number, hitAt: number, endAt: number, wide: number, extra)
	-- load the elbow out and back, whip across level with the shoulder and carry on past the
	-- centre line
	return build(id, name, hand, {
		{ t = 0, sh = stance[1], el = stance[2] },
		{ t = windup * 0.65, sh = V(10, -wide - 25, 90), el = V(70) },
		{ t = windup, sh = V(0, -wide, 88), el = V(80), active = true, ease = "Quad" },
		{ t = hitAt, sh = V(0, 100, 85), el = V(85) },
		{ t = hitAt + (endAt - hitAt) * 0.4, sh = V(0, 118, 80), el = V(95) },
		{ t = endAt, sh = stance[1], el = stance[2] },
	}, extra)
end

local function uppercut(id, name, hand, stance: { Vector3 }, windup: number, hitAt: number, endAt: number, extra)
	-- dip (the fist drops by the hip), drive up through the chin line and on above the head. The
	-- hit goes live only once the fist is on its way up (the arm lags the pose: live from the
	-- bottom of the dip, the fist could still be dropping as it met someone, and drive them into
	-- the floor), and a clean uppercut launches whoever it lands on upward.
	local rise = windup + (hitAt - windup) * 0.3
	local opts: { [string]: any } = { knock = Vector3.new(0, 1, 0.35) }
	if extra then
		for k, v in extra :: { [string]: any } do
			opts[k] = v
		end
	end
	return build(id, name, hand, {
		{ t = 0, sh = stance[1], el = stance[2] },
		{ t = windup * 0.6, sh = V(-15, 0, -12), el = V(95) },
		{ t = windup, sh = V(10, 0, -10), el = V(105), ease = "Quad" },
		{ t = rise, sh = V(52, 0, -12), el = V(102), active = true },
		{ t = hitAt, sh = V(150, 0, -15), el = V(95) },
		{ t = hitAt + (endAt - hitAt) * 0.35, sh = V(170, 0, -15), el = V(80) },
		{ t = endAt, sh = stance[1], el = stance[2] },
	}, opts)
end

local LEG_REST = { V(0, 0, 4), V(-8) }

local function kick(id, name, frames: { { any } }, extra)
	local fs: { Frame } = {}
	for _, f in frames do
		table.insert(fs, { t = f[1], hip = f[2], knee = f[3], active = f[4], ease = f[5] })
	end
	return build(id, name, "Kick", fs, extra)
end

-- Styles ----------------------------------------------------------------------------------

local function style(def: Style): Style
	local moves = {}
	for _, move in def.moves do
		moves[move.id] = move
	end
	def.moves = moves
	return def
end

local brawlerStance = { V(50, 0, -10), V(100) }
local boxerStance = { V(60, 0, -18), V(118) }
local kickerStance = { V(45, 0, -5), V(95) }
local grapplerStance = { V(70, 0, -5), V(55) }

-- knee up to the chest, snap the foot out at chest height, hold, pull the knee back in, down
local frontKick = function(prefix: string, name: string, lunge: number)
	return kick(`{prefix}.FrontKick`, name, {
		{ 0, LEG_REST[1], LEG_REST[2] },
		{ 0.12, V(105, 0, 5), V(-135) },
		{ 0.18, V(100, 0, 5), V(-120), true, "Quad" },
		{ 0.3, V(100, 0, 5), V(-2), true, "Linear" },
		{ 0.38, V(98, 0, 5), V(-5) },
		{ 0.46, V(100, 0, 5), V(-115) },
		{ 0.66, LEG_REST[1], LEG_REST[2] },
	}, { cooldown = 0.7, lunge = lunge })
end

-- knee right up, then drive the heel straight down
local stomp = function(prefix: string)
	return kick(`{prefix}.Stomp`, "Stomp", {
		{ 0, LEG_REST[1], LEG_REST[2] },
		{ 0.14, V(100, 0, 5), V(-125) },
		{ 0.2, V(102, 0, 5), V(-125), true, "Quad" },
		{ 0.34, V(10, 0, 0), V(0) },
		{ 0.4, V(12, 0, 0), V(-4) },
		{ 0.56, LEG_REST[1], LEG_REST[2] },
	}, { cooldown = 0.8 })
end

Styles.List = {} :: { Style }
Styles.ById = {} :: { [string]: Style }

local brawler = style({
	id = "Brawler",
	name = "Brawler",
	identity = "Default all-rounder; wide, heavy swings",
	signature = "Haymaker, overhand, shoulder charge",
	unlockText = "Free",
	price = 0,
	levelReq = 1,
	order = 1,
	stance = both(brawlerStance[1], brawlerStance[2]),
	stats = {
		walkSpeed = 16,
		getUpTime = 2.2,
		jointStrength = 1.0,
		kickDamage = 1.0,
		grabStrength = 1.0,
		grabRange = 4.5,
		reach = 0,
	},
	moves = {
		straight("Brawler.Jab", "Brawler Jab", "Left", brawlerStance, 0.14, 0.25, 0.31, 0.5, { cooldown = 0.4 }),
		hook("Brawler.WildHook", "Wild Hook", "Left", brawlerStance, 0.2, 0.38, 0.64, 40, { cooldown = 0.7 }),
		build("Brawler.ShoulderCharge", "Shoulder Charge", "Left", {
			{ t = 0, sh = brawlerStance[1], el = brawlerStance[2], both = true },
			{ t = 0.1, sh = V(15, 0, -40), el = V(145), both = true },
			{ t = 0.16, sh = V(40, 0, -32), el = V(135), both = true, active = true },
			{ t = 0.42, sh = V(45, 0, -30), el = V(130), both = true },
			{ t = 0.5, sh = V(60, 0, -15), el = V(110), both = true },
			{ t = 0.68, sh = brawlerStance[1], el = brawlerStance[2], both = true },
		}, { striker = "Torso", lunge = 30, cooldown = 1.5 }),
		straight("Brawler.Straight", "Straight", "Right", brawlerStance, 0.17, 0.29, 0.36, 0.56, { cooldown = 0.5, lunge = 6 }),
		hook("Brawler.Haymaker", "Haymaker", "Right", brawlerStance, 0.26, 0.45, 0.74, 55, { cooldown = 0.85, lunge = 9 }),
		-- the fist loops up and back over the shoulder, crashes down through the target and on
		-- down past the hip
		build("Brawler.Overhand", "Overhand", "Right", {
			{ t = 0, sh = brawlerStance[1], el = brawlerStance[2] },
			{ t = 0.13, sh = V(140, 0, 20), el = V(95) },
			{ t = 0.22, sh = V(170, 0, -10), el = V(45), active = true, ease = "Quad" },
			{ t = 0.4, sh = V(65, 0, -10), el = V(5) },
			{ t = 0.5, sh = V(25, 0, -18), el = V(20) },
			{ t = 0.68, sh = brawlerStance[1], el = brawlerStance[2] },
		}, { cooldown = 0.8 }),
		frontKick("Brawler", "Front Kick", 5),
		stomp("Brawler"),
	},
	bindings = {
		Basic1 = "Brawler.Jab",
		Basic2 = "Brawler.Straight",
		Kick = "Brawler.FrontKick",
		Stomp = "Brawler.Stomp",
		Slot1 = "Brawler.Haymaker",
		Slot2 = "Brawler.Overhand",
		Slot3 = "Brawler.ShoulderCharge",
		Slot4 = "Brawler.WildHook",
	},
})

local boxer = style({
	id = "Boxer",
	name = "Boxer",
	identity = "Fast hands, footwork",
	signature = "Jab, cross, hook, uppercut, slip",
	unlockText = "Free",
	price = 0,
	levelReq = 1,
	order = 2,
	stance = both(boxerStance[1], boxerStance[2]),
	stats = {
		walkSpeed = 17.5,
		getUpTime = 1.5,
		jointStrength = 1.1,
		kickDamage = 0.6,
		grabStrength = 0.9,
		grabRange = 4.5,
		reach = 0,
	},
	moves = {
		straight("Boxer.Jab", "Jab", "Left", boxerStance, 0.12, 0.21, 0.27, 0.42, { cooldown = 0.32 }),
		hook("Boxer.LeadHook", "Lead Hook", "Left", boxerStance, 0.15, 0.3, 0.5, 25, { cooldown = 0.55 }),
		uppercut("Boxer.LeadUppercut", "Lead Uppercut", "Left", boxerStance, 0.15, 0.29, 0.5, { cooldown = 0.6 }),
		straight("Boxer.Cross", "Cross", "Right", boxerStance, 0.15, 0.26, 0.33, 0.5, { cooldown = 0.45, lunge = 7 }),
		hook("Boxer.Hook", "Hook", "Right", boxerStance, 0.17, 0.32, 0.55, 30, { cooldown = 0.6 }),
		uppercut("Boxer.Uppercut", "Uppercut", "Right", boxerStance, 0.16, 0.31, 0.54, { cooldown = 0.65 }),
		-- knee up, flick the toes out, snap the foot back
		kick("Boxer.ToeKick", "Toe Kick", {
			{ 0, LEG_REST[1], LEG_REST[2] },
			{ 0.1, V(60, 0, 5), V(-110) },
			{ 0.14, V(62, 0, 5), V(-100), true, "Quad" },
			{ 0.26, V(88, 0, 5), V(0) },
			{ 0.34, V(70, 0, 5), V(-80) },
			{ 0.48, LEG_REST[1], LEG_REST[2] },
		}, { cooldown = 0.6 }),
		build("Boxer.Slip", "Slip", "Right", {
			{ t = 0, sh = boxerStance[1], el = boxerStance[2], both = true },
			{ t = 0.1, sh = V(85, 0, -34), el = V(138), both = true, strength = 1 },
			{ t = 0.3, sh = V(85, 0, -34), el = V(138), both = true, strength = 1 },
			{ t = 0.44, sh = boxerStance[1], el = boxerStance[2], both = true },
		}, { lunge = -22, cooldown = 0.8 }),
		stomp("Boxer"),
	},
	bindings = {
		Basic1 = "Boxer.Jab",
		Basic2 = "Boxer.Cross",
		Kick = "Boxer.ToeKick",
		Stomp = "Boxer.Stomp",
		Slot1 = "Boxer.Hook",
		Slot2 = "Boxer.Uppercut",
		Slot3 = "Boxer.LeadHook",
		Slot4 = "Boxer.Slip",
	},
})

local kicker = style({
	id = "Kicker",
	name = "Kicker",
	identity = "Long range, punishes approaches",
	signature = "Push kick, roundhouse, low kick",
	unlockText = "750 Cash, level 3",
	price = 750,
	levelReq = 3,
	order = 3,
	stance = both(kickerStance[1], kickerStance[2]),
	stats = {
		walkSpeed = 16,
		getUpTime = 2.2,
		jointStrength = 0.95,
		kickDamage = 1.25,
		grabStrength = 0.9,
		grabRange = 4.5,
		reach = 1.5,
	},
	moves = {
		straight("Kicker.Jab", "Long Jab", "Left", kickerStance, 0.13, 0.23, 0.29, 0.46, { cooldown = 0.38 }),
		-- the fist winds across to the far shoulder and whips back out the side, past the target
		build("Kicker.Backfist", "Backfist", "Left", {
			{ t = 0, sh = kickerStance[1], el = kickerStance[2] },
			{ t = 0.08, sh = V(15, 100, 65), el = V(145) },
			{ t = 0.14, sh = V(0, 100, 80), el = V(120), active = true, ease = "Quad" },
			{ t = 0.28, sh = V(0, 10, 85), el = V(10) },
			{ t = 0.34, sh = V(0, -12, 85), el = V(15) },
			{ t = 0.5, sh = kickerStance[1], el = kickerStance[2] },
		}, { cooldown = 0.55 }),
		uppercut("Kicker.LeadUppercut", "Lead Uppercut", "Left", kickerStance, 0.15, 0.3, 0.52, { cooldown = 0.65 }),
		straight("Kicker.Cross", "Cross", "Right", kickerStance, 0.16, 0.27, 0.34, 0.52, { cooldown = 0.5 }),
		-- the leg loads back and out, then chops round through the thigh and carries on across
		kick("Kicker.LowKick", "Low Kick", {
			{ 0, LEG_REST[1], LEG_REST[2] },
			{ 0.12, V(-25, -40, 45), V(-80) },
			{ 0.18, V(-15, -30, 45), V(-65), true, "Quad" },
			{ 0.32, V(18, 65, 35), V(-5) },
			{ 0.4, V(22, 85, 25), V(-15) },
			{ 0.56, LEG_REST[1], LEG_REST[2] },
		}, { cooldown = 0.6 }),
		-- chamber the knee high, kick straight up to head height, come back down
		kick("Kicker.HighKick", "High Kick", {
			{ 0, LEG_REST[1], LEG_REST[2] },
			{ 0.14, V(65, 0, 25), V(-140) },
			{ 0.2, V(72, 0, 20), V(-125), true, "Quad" },
			{ 0.36, V(125, 0, 10), V(0) },
			{ 0.44, V(118, 0, 10), V(-12) },
			{ 0.68, LEG_REST[1], LEG_REST[2] },
		}, { cooldown = 1.0 }),
		-- knee to the chest, drive the sole through, pull it back
		kick("Kicker.PushKick", "Push Kick", {
			{ 0, LEG_REST[1], LEG_REST[2] },
			{ 0.12, V(100, 0, 5), V(-140) },
			{ 0.18, V(96, 0, 5), V(-126), true, "Quad" },
			{ 0.32, V(92, 0, 5), V(-2), true, "Linear" },
			{ 0.4, V(90, 0, 5), V(-6) },
			{ 0.48, V(96, 0, 5), V(-110) },
			{ 0.68, LEG_REST[1], LEG_REST[2] },
		}, { cooldown = 0.8, lunge = 9 }),
		-- the knee turns over, the shin whips round level and the leg carries on round
		kick("Kicker.Roundhouse", "Roundhouse", {
			{ 0, LEG_REST[1], LEG_REST[2] },
			{ 0.13, V(55, -50, 65), V(-130) },
			{ 0.2, V(30, -30, 80), V(-95), true, "Quad" },
			{ 0.38, V(10, 80, 88), V(-8) },
			{ 0.46, V(5, 90, 75), V(-25) },
			{ 0.7, LEG_REST[1], LEG_REST[2] },
		}, { cooldown = 0.9 }),
		stomp("Kicker"),
	},
	bindings = {
		Basic1 = "Kicker.Jab",
		Basic2 = "Kicker.Cross",
		Kick = "Kicker.PushKick",
		Stomp = "Kicker.Stomp",
		Slot1 = "Kicker.Roundhouse",
		Slot2 = "Kicker.HighKick",
		Slot3 = "Kicker.LowKick",
		Slot4 = "Kicker.Backfist",
	},
})

local grappler = style({
	id = "Grappler",
	name = "Grappler",
	identity = "Close range, throws and clinch",
	signature = "Collar tie, hip throw, headbutt",
	unlockText = "1000 Cash, level 5",
	price = 1000,
	levelReq = 5,
	order = 4,
	stance = both(grapplerStance[1], grapplerStance[2]),
	stats = {
		walkSpeed = 15,
		getUpTime = 2.0,
		jointStrength = 1.15,
		kickDamage = 0.9,
		grabStrength = 1.6,
		grabRange = 6,
		reach = -0.5,
	},
	moves = {
		straight("Grappler.Palm", "Palm Strike", "Left", grapplerStance, 0.15, 0.26, 0.33, 0.52, { cooldown = 0.45 }),
		hook("Grappler.ShortHook", "Short Hook", "Left", grapplerStance, 0.15, 0.29, 0.5, 15, { cooldown = 0.55 }),
		-- reach for the collar, rear back, drive the forehead in
		build("Grappler.Headbutt", "Headbutt", "Left", {
			{ t = 0, sh = grapplerStance[1], el = grapplerStance[2], both = true },
			{ t = 0.1, sh = V(88, 0, -15), el = V(65), both = true },
			{ t = 0.16, sh = V(80, 0, -10), el = V(40), both = true, active = true },
			{ t = 0.36, sh = V(80, 0, -10), el = V(40), both = true },
			{ t = 0.44, sh = V(70, 0, -10), el = V(48), both = true },
			{ t = 0.58, sh = grapplerStance[1], el = grapplerStance[2], both = true },
		}, { striker = "Head", lunge = 24, cooldown = 1.2 }),
		-- the elbow swings out wide and the forearm smashes across and through
		build("Grappler.ForearmSmash", "Forearm Smash", "Right", {
			{ t = 0, sh = grapplerStance[1], el = grapplerStance[2] },
			{ t = 0.1, sh = V(100, 0, 95), el = V(115) },
			{ t = 0.17, sh = V(92, 0, 75), el = V(100), active = true, ease = "Quad" },
			{ t = 0.31, sh = V(90, 0, -20), el = V(100) },
			{ t = 0.38, sh = V(62, 0, -22), el = V(88) },
			{ t = 0.52, sh = grapplerStance[1], el = grapplerStance[2] },
		}, { cooldown = 0.6 }),
		-- the arm swings back, out straight like a bar for the run in, then sweeps on across
		build("Grappler.Clothesline", "Clothesline", "Right", {
			{ t = 0, sh = grapplerStance[1], el = grapplerStance[2] },
			{ t = 0.08, sh = V(0, -55, 85), el = V(0) },
			{ t = 0.13, sh = V(0, 0, 88), el = V(0) },
			{ t = 0.16, sh = V(0, 0, 88), el = V(0), active = true },
			{ t = 0.4, sh = V(0, 0, 88), el = V(0) },
			{ t = 0.48, sh = V(0, 55, 85), el = V(15) },
			{ t = 0.64, sh = grapplerStance[1], el = grapplerStance[2] },
		}, { lunge = 26, cooldown = 1.4 }),
		uppercut("Grappler.Uppercut", "Uppercut", "Right", grapplerStance, 0.16, 0.31, 0.54, { cooldown = 0.65 }),
		-- the leg swings back, then the knee drives up to the chest and holds there
		kick("Grappler.Knee", "Knee", {
			{ 0, LEG_REST[1], LEG_REST[2] },
			{ 0.1, V(-25, 0, 0), V(-60) },
			{ 0.15, V(15, 0, 0), V(-40), true, "Quad" },
			{ 0.29, V(125, 0, 0), V(-145) },
			{ 0.36, V(118, 0, 0), V(-140) },
			{ 0.5, LEG_REST[1], LEG_REST[2] },
		}, { cooldown = 0.6 }),
		stomp("Grappler"),
	},
	bindings = {
		Basic1 = "Grappler.Palm",
		Basic2 = "Grappler.ForearmSmash",
		Kick = "Grappler.Knee",
		Stomp = "Grappler.Stomp",
		Slot1 = "Grappler.Headbutt",
		Slot2 = "Grappler.Clothesline",
		Slot3 = "Grappler.ShortHook",
		Slot4 = "Grappler.Uppercut",
	},
})

Styles.MoveIcons = {
	["Brawler.Jab"] = "Jab",
	["Brawler.WildHook"] = "Hook",
	["Brawler.ShoulderCharge"] = "ShoulderCharge",
	["Brawler.Straight"] = "Cross",
	["Brawler.Haymaker"] = "Haymaker",
	["Brawler.Overhand"] = "Overhand",
	["Brawler.FrontKick"] = "FrontKick",
	["Brawler.Stomp"] = "Stomp",
	["Boxer.Jab"] = "Jab",
	["Boxer.LeadHook"] = "LeadHook",
	["Boxer.LeadUppercut"] = "Uppercut",
	["Boxer.Cross"] = "Cross",
	["Boxer.Hook"] = "Hook",
	["Boxer.Uppercut"] = "Uppercut",
	["Boxer.ToeKick"] = "FrontKick",
	["Boxer.Slip"] = "Slip",
	["Boxer.Stomp"] = "Stomp",
	["Kicker.Jab"] = "Jab",
	["Kicker.Backfist"] = "Backfist",
	["Kicker.LeadUppercut"] = "Uppercut",
	["Kicker.Cross"] = "Cross",
	["Kicker.LowKick"] = "LowKick",
	["Kicker.HighKick"] = "HighKick",
	["Kicker.PushKick"] = "PushKick",
	["Kicker.Roundhouse"] = "Roundhouse",
	["Kicker.Stomp"] = "Stomp",
	["Grappler.Palm"] = "PalmStrike",
	["Grappler.ShortHook"] = "LeadHook",
	["Grappler.Headbutt"] = "Headbutt",
	["Grappler.ForearmSmash"] = "ForearmSmash",
	["Grappler.Clothesline"] = "Clothesline",
	["Grappler.Uppercut"] = "Uppercut",
	["Grappler.Knee"] = "Knee",
	["Grappler.Stomp"] = "Stomp",
}

for _, s in { brawler, boxer, kicker, grappler } do
	for id, move in s.moves do
		move.icon = Styles.MoveIcons[id]
	end
	table.insert(Styles.List, s)
	Styles.ById[s.id] = s
end

Styles.Default = "Brawler" -- everyone's style
-- Every binding a style fills. Slot1..Slot4 are the E / R / T / C hotbar.
Styles.Bindings = { "Basic1", "Basic2", "Kick", "Stomp", "Slot1", "Slot2", "Slot3", "Slot4" }
Styles.SlotKeys = { "R", "T", "C", "X" } -- (Q and E are the grab keys)
Styles.LegRest = { RightHip = LEG_REST[1], RightKnee = LEG_REST[2], LeftHip = mirror(LEG_REST[1]), LeftKnee = LEG_REST[2] }
-- Everyone's arms: hanging relaxed at the sides, a touch forward and out,
-- elbows soft. Moves animate only the joints they key (a move's own keys can raise the arm).
Styles.HandsDown = both(V(8, 0, 5), V(16))

-- The move-building helpers, for the spinnable move pool (shared/MovePool.luau)
Styles.Make = {
	V = V,
	build = build,
	straight = straight,
	hook = hook,
	uppercut = uppercut,
	kick = kick,
	both = both,
	stance = brawlerStance,
	legRest = LEG_REST,
}

-- Any style move by id ("Boxer.Jab"). (MovePool.Find also knows the pool's own moves.)
function Styles.FindMove(id: string): Move?
	local styleId = string.match(id, "^(%w+)%.")
	local s = styleId and Styles.ById[styleId]
	return s and s.moves[id] or nil
end

return Styles

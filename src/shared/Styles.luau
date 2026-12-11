--!strict
-- The four launch styles. Every preset move is plain Move data in exactly the format the
-- in-game editor saves, and is checked by the same validator (see tests/).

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

type Frame = { t: number, sh: Vector3?, el: Vector3?, hip: Vector3?, knee: Vector3?, both: boolean?, active: boolean?, ease: Types.Ease?, strength: number? }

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

local function straight(id, name, hand, stance: { Vector3 }, windup: number, extendAt: number, holdTo: number, endAt: number, extra)
	return build(id, name, hand, {
		{ t = 0, sh = stance[1], el = stance[2] },
		{ t = windup, sh = V(55, 0, -12), el = V(125), active = true, ease = "Quad" },
		{ t = extendAt, sh = V(92, 0, -6), el = V(5), active = true, ease = "Linear" },
		{ t = holdTo, sh = V(90, 0, -6), el = V(10) },
		{ t = endAt, sh = stance[1], el = stance[2] },
	}, extra)
end

local function hook(id, name, hand, stance: { Vector3 }, windup: number, hitAt: number, endAt: number, wide: number, extra)
	return build(id, name, hand, {
		{ t = 0, sh = stance[1], el = stance[2] },
		{ t = windup, sh = V(0, -wide, 85), el = V(80), active = true, ease = "Quad" },
		{ t = hitAt, sh = V(0, 100, 85), el = V(85) },
		{ t = endAt, sh = stance[1], el = stance[2] },
	}, extra)
end

local function uppercut(id, name, hand, stance: { Vector3 }, windup: number, hitAt: number, endAt: number, extra)
	return build(id, name, hand, {
		{ t = 0, sh = stance[1], el = stance[2] },
		{ t = windup, sh = V(10, 0, -10), el = V(100), active = true, ease = "Quad" },
		{ t = hitAt, sh = V(150, 0, -15), el = V(95) },
		{ t = endAt, sh = stance[1], el = stance[2] },
	}, extra)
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

local frontKick = function(prefix: string, name: string, lunge: number)
	return kick(`{prefix}.FrontKick`, name, {
		{ 0, LEG_REST[1], LEG_REST[2] },
		{ 0.16, V(85, 0, 5), V(-110), true, "Quad" },
		{ 0.3, V(82, 0, 5), V(-5), true, "Linear" },
		{ 0.36, V(80, 0, 5), V(-8) },
		{ 0.58, LEG_REST[1], LEG_REST[2] },
	}, { cooldown = 0.7, lunge = lunge })
end

local stomp = function(prefix: string)
	return kick(`{prefix}.Stomp`, "Stomp", {
		{ 0, LEG_REST[1], LEG_REST[2] },
		{ 0.16, V(70, 0, 5), V(-100) },
		{ 0.2, V(72, 0, 5), V(-100), true, "Quad" },
		{ 0.34, V(15, 0, 0), V(-5) },
		{ 0.5, LEG_REST[1], LEG_REST[2] },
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
	guard = both(V(72, 0, -26), V(122)),
	stats = {
		walkSpeed = 16,
		getUpTime = 2.2,
		jointStrength = 1.0,
		guardReduction = 0.6,
		kickDamage = 1.0,
		grabStrength = 1.0,
		grabRange = 4.5,
		reach = 0,
	},
	moves = {
		straight("Brawler.Jab", "Brawler Jab", "Left", brawlerStance, 0.14, 0.25, 0.31, 0.48, { cooldown = 0.4 }),
		hook("Brawler.WildHook", "Wild Hook", "Left", brawlerStance, 0.18, 0.36, 0.58, 35, { cooldown = 0.7 }),
		build("Brawler.ShoulderCharge", "Shoulder Charge", "Left", {
			{ t = 0, sh = brawlerStance[1], el = brawlerStance[2], both = true },
			{ t = 0.15, sh = V(40, 0, -30), el = V(130), both = true, active = true },
			{ t = 0.4, sh = V(40, 0, -30), el = V(130), both = true },
			{ t = 0.6, sh = brawlerStance[1], el = brawlerStance[2], both = true },
		}, { striker = "Torso", lunge = 30, cooldown = 1.5 }),
		straight("Brawler.Straight", "Straight", "Right", brawlerStance, 0.16, 0.28, 0.34, 0.52, { cooldown = 0.5, lunge = 5 }),
		hook("Brawler.Haymaker", "Haymaker", "Right", brawlerStance, 0.22, 0.42, 0.66, 45, { cooldown = 0.85, lunge = 8 }),
		build("Brawler.Overhand", "Overhand", "Right", {
			{ t = 0, sh = brawlerStance[1], el = brawlerStance[2] },
			{ t = 0.2, sh = V(165, 0, -10), el = V(40), active = true, ease = "Quad" },
			{ t = 0.38, sh = V(70, 0, -10), el = V(10) },
			{ t = 0.6, sh = brawlerStance[1], el = brawlerStance[2] },
		}, { cooldown = 0.8 }),
		frontKick("Brawler", "Front Kick", 4),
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
	identity = "Fast hands, tight guard, footwork",
	signature = "Jab, cross, hook, uppercut, slip",
	unlockText = "Free",
	price = 0,
	levelReq = 1,
	order = 2,
	stance = both(boxerStance[1], boxerStance[2]),
	guard = both(V(76, 0, -30), V(130)),
	stats = {
		walkSpeed = 17.5,
		getUpTime = 1.5,
		jointStrength = 1.1,
		guardReduction = 0.7,
		kickDamage = 0.6,
		grabStrength = 0.9,
		grabRange = 4.5,
		reach = 0,
	},
	moves = {
		straight("Boxer.Jab", "Jab", "Left", boxerStance, 0.12, 0.21, 0.27, 0.4, { cooldown = 0.32 }),
		hook("Boxer.LeadHook", "Lead Hook", "Left", boxerStance, 0.14, 0.29, 0.46, 20, { cooldown = 0.55 }),
		uppercut("Boxer.LeadUppercut", "Lead Uppercut", "Left", boxerStance, 0.14, 0.28, 0.46, { cooldown = 0.6 }),
		straight("Boxer.Cross", "Cross", "Right", boxerStance, 0.15, 0.26, 0.32, 0.48, { cooldown = 0.45, lunge = 6 }),
		hook("Boxer.Hook", "Hook", "Right", boxerStance, 0.16, 0.31, 0.5, 25, { cooldown = 0.6 }),
		uppercut("Boxer.Uppercut", "Uppercut", "Right", boxerStance, 0.15, 0.3, 0.5, { cooldown = 0.65 }),
		kick("Boxer.ToeKick", "Toe Kick", {
			{ 0, LEG_REST[1], LEG_REST[2] },
			{ 0.14, V(40, 0, 5), V(-70), true, "Quad" },
			{ 0.26, V(65, 0, 5), V(-5) },
			{ 0.44, LEG_REST[1], LEG_REST[2] },
		}, { cooldown = 0.6 }),
		build("Boxer.Slip", "Slip", "Right", {
			{ t = 0, sh = boxerStance[1], el = boxerStance[2], both = true },
			{ t = 0.1, sh = V(80, 0, -32), el = V(135), both = true, strength = 1 },
			{ t = 0.3, sh = V(80, 0, -32), el = V(135), both = true, strength = 1 },
			{ t = 0.42, sh = boxerStance[1], el = boxerStance[2], both = true },
		}, { lunge = -18, cooldown = 0.8 }),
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
	guard = both(V(66, 0, -22), V(116)),
	stats = {
		walkSpeed = 16,
		getUpTime = 2.2,
		jointStrength = 0.95,
		guardReduction = 0.5,
		kickDamage = 1.25,
		grabStrength = 0.9,
		grabRange = 4.5,
		reach = 1.5,
	},
	moves = {
		straight("Kicker.Jab", "Long Jab", "Left", kickerStance, 0.13, 0.23, 0.29, 0.44, { cooldown = 0.38 }),
		build("Kicker.Backfist", "Backfist", "Left", {
			{ t = 0, sh = kickerStance[1], el = kickerStance[2] },
			{ t = 0.13, sh = V(0, 100, 80), el = V(120), active = true, ease = "Quad" },
			{ t = 0.27, sh = V(0, 10, 85), el = V(10) },
			{ t = 0.45, sh = kickerStance[1], el = kickerStance[2] },
		}, { cooldown = 0.55 }),
		uppercut("Kicker.LeadUppercut", "Lead Uppercut", "Left", kickerStance, 0.15, 0.3, 0.5, { cooldown = 0.65 }),
		straight("Kicker.Cross", "Cross", "Right", kickerStance, 0.16, 0.27, 0.33, 0.5, { cooldown = 0.5 }),
		kick("Kicker.LowKick", "Low Kick", {
			{ 0, LEG_REST[1], LEG_REST[2] },
			{ 0.18, V(-10, -20, 40), V(-60), true, "Quad" },
			{ 0.32, V(15, 60, 35), V(-5) },
			{ 0.5, LEG_REST[1], LEG_REST[2] },
		}, { cooldown = 0.6 }),
		kick("Kicker.HighKick", "High Kick", {
			{ 0, LEG_REST[1], LEG_REST[2] },
			{ 0.2, V(40, 0, 20), V(-120), true, "Quad" },
			{ 0.36, V(115, 0, 10), V(-5) },
			{ 0.62, LEG_REST[1], LEG_REST[2] },
		}, { cooldown = 1.0 }),
		kick("Kicker.PushKick", "Push Kick", {
			{ 0, LEG_REST[1], LEG_REST[2] },
			{ 0.18, V(90, 0, 5), V(-120), true, "Quad" },
			{ 0.32, V(88, 0, 5), V(-4), true, "Linear" },
			{ 0.4, V(85, 0, 5), V(-6) },
			{ 0.62, LEG_REST[1], LEG_REST[2] },
		}, { cooldown = 0.8, lunge = 8 }),
		kick("Kicker.Roundhouse", "Roundhouse", {
			{ 0, LEG_REST[1], LEG_REST[2] },
			{ 0.2, V(30, -30, 80), V(-90), true, "Quad" },
			{ 0.38, V(10, 80, 85), V(-10) },
			{ 0.62, LEG_REST[1], LEG_REST[2] },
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
	guard = both(V(74, 0, -26), V(112)),
	stats = {
		walkSpeed = 15,
		getUpTime = 2.0,
		jointStrength = 1.15,
		guardReduction = 0.6,
		kickDamage = 0.9,
		grabStrength = 1.6,
		grabRange = 6,
		reach = -0.5,
	},
	moves = {
		straight("Grappler.Palm", "Palm Strike", "Left", grapplerStance, 0.15, 0.26, 0.32, 0.5, { cooldown = 0.45 }),
		hook("Grappler.ShortHook", "Short Hook", "Left", grapplerStance, 0.14, 0.28, 0.46, 10, { cooldown = 0.55 }),
		build("Grappler.Headbutt", "Headbutt", "Left", {
			{ t = 0, sh = grapplerStance[1], el = grapplerStance[2], both = true },
			{ t = 0.15, sh = V(80, 0, -10), el = V(40), both = true, active = true },
			{ t = 0.35, sh = V(80, 0, -10), el = V(40), both = true },
			{ t = 0.52, sh = grapplerStance[1], el = grapplerStance[2], both = true },
		}, { striker = "Head", lunge = 22, cooldown = 1.2 }),
		build("Grappler.ForearmSmash", "Forearm Smash", "Right", {
			{ t = 0, sh = grapplerStance[1], el = grapplerStance[2] },
			{ t = 0.16, sh = V(90, 0, 70), el = V(100), active = true, ease = "Quad" },
			{ t = 0.3, sh = V(90, 0, -20), el = V(100) },
			{ t = 0.48, sh = grapplerStance[1], el = grapplerStance[2] },
		}, { cooldown = 0.6 }),
		build("Grappler.Clothesline", "Clothesline", "Right", {
			{ t = 0, sh = grapplerStance[1], el = grapplerStance[2] },
			{ t = 0.15, sh = V(0, 0, 88), el = V(0), active = true },
			{ t = 0.4, sh = V(0, 0, 88), el = V(0) },
			{ t = 0.58, sh = grapplerStance[1], el = grapplerStance[2] },
		}, { lunge = 26, cooldown = 1.4 }),
		uppercut("Grappler.Uppercut", "Uppercut", "Right", grapplerStance, 0.16, 0.31, 0.5, { cooldown = 0.65 }),
		kick("Grappler.Knee", "Knee", {
			{ 0, LEG_REST[1], LEG_REST[2] },
			{ 0.14, V(20, 0, 0), V(-30), true, "Quad" },
			{ 0.28, V(110, 0, 0), V(-140) },
			{ 0.45, LEG_REST[1], LEG_REST[2] },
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

Styles.Default = "Brawler"
-- Every binding a class fills. Slot1..Slot4 are the E / R / T / C hotbar.
Styles.Bindings = { "Basic1", "Basic2", "Kick", "Stomp", "Slot1", "Slot2", "Slot3", "Slot4" }
Styles.SlotKeys = { "E", "R", "T", "C" }
Styles.LegRest = { RightHip = LEG_REST[1], RightKnee = LEG_REST[2], LeftHip = mirror(LEG_REST[1]), LeftKnee = LEG_REST[2] }
-- Everyone's arms when not guarding: hanging relaxed at the sides, a touch forward and out,
-- elbows soft. Moves animate only the joints they key (a move's own keys can raise the arm).
Styles.HandsDown = both(V(8, 0, 5), V(16))

-- Any preset move by id ("Boxer.Jab")
function Styles.FindMove(id: string): Move?
	local styleId = string.match(id, "^(%w+)%.")
	local s = styleId and Styles.ById[styleId]
	return s and s.moves[id] or nil
end

return Styles

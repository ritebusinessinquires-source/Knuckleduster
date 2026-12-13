--!strict
-- Procedural animation for every fighter: hands down at the sides, idle breathing, arm swing,
-- torso twist that follows the punching arm, mouse-held hands, the current move layered on top,
-- and the Half Punch-style get-up (push up off the floor, then rise). Nothing is posed while a
-- body lies limp. Returns joint angles (the muscle targets, Rig.luau); the legs' angles are
-- replaced by Balance.luau's stepping, except for legs a move animates (kicks, stomps). The
-- get-up's pelvis height and body pitch go to Balance through the state. In the air after a jump
-- the fighter holds the plain default pose with the legs a little bent, and the legs hinge apart
-- with the spin (FighterPoser.AirPose); a move started up there plays over it (jump kicks).

local Config = require(script.Parent.Config)
local JointLimits = require(script.Parent.JointLimits)
local MovePool = require(script.Parent.MovePool)
local MoveRunner = require(script.Parent.MoveRunner)
local Styles = require(script.Parent.Styles)
local Types = require(script.Parent.Types)

type Pose = Types.Pose
type Move = Types.Move
type Style = Types.Style
type BodyInfo = Types.BodyInfo

local FighterPoser = {}

export type State = {
	style: Style,
	move: Move?,
	moveTime: number,
	speed: number, -- horizontal speed (studs/s)
	phase: number, -- walk phase accumulator (radians)
	breath: number, -- idle phase (radians)
	hands: { [string]: Vector3 }?, -- held hands: "Left"/"Right" -> fist target in root space
	handSwing: { [string]: Vector2 }?, -- how each held fist is being swung (the mouse's motion, -1..1)
	downed: boolean,
	limp: boolean, -- ragdolled: don't pose
	getUp: number?, -- 0..1 through the get-up, nil when not getting up
	getUpFace: number, -- -1 rising from face down, 1 from face up
	body: BodyInfo, -- the rig's measurements (Rig.Driver)
	turnLead: number, -- degrees the upper body leads a turn (local player only)
	turnSpeed: number, -- degrees/s the body is turning (feet shuffle)
	hipYaw: number, -- degrees the hips turn into a punch (and a move's spin), on top of the facing (the controllers add it to the balance's yaw)
	getUpDrop: number, -- get-up: how far the pelvis sits below standing (fraction of lieDrop)
	getUpPitch: number, -- get-up: the body's pitch (degrees; -90 face down, 90 face up)
	moveLegs: { [string]: boolean }?, -- "Left"/"Right" legs the current move animates
	air: boolean, -- jumping / flipping: the default pose, legs a little bent
	airSpin: Vector2, -- in the air: the spin being held (X: W/S flip, Y: A/D cartwheel; -1..1)
	airLegs: Vector2, -- airSpin smoothed: how far the legs have swung apart
}

-- Classic blocky R15 measurements, used until a rig reports its own.
-- (the block body's measurements, as Rig.DefaultInfo)
FighterPoser.DefaultBody = {
	lieDrop = 2.65,
	shoulders = { Right = Vector3.new(1.5, 1.7, 0), Left = Vector3.new(-1.5, 1.7, 0) },
	l1 = 1.1,
	l2 = 1.1,
	hips = { Right = Vector3.new(0.5, -0.35, 0), Left = Vector3.new(-0.5, -0.35, 0) },
	thigh = 1.4,
	shin = 1.4,
	ankleDrop = 0.05,
	standHeight = 3.2,
	head = Vector3.new(0, 2.8, 0),
	headSize = Vector3.new(1.2, 1.2, 1.2),
} :: BodyInfo

function FighterPoser.NewState(style: Style, body: BodyInfo?): State
	return {
		style = style,
		move = nil,
		moveTime = 0,
		speed = 0,
		phase = 0,
		breath = math.random() * 6,
		downed = false,
		limp = false,
		getUp = nil,
		getUpFace = 1,
		body = body or FighterPoser.DefaultBody,
		turnLead = 0,
		turnSpeed = 0,
		hipYaw = 0,
		getUpDrop = 0,
		getUpPitch = 0,
		moveLegs = nil,
		air = false,
		airSpin = Vector2.zero,
		airLegs = Vector2.zero,
	}
end

-- Get-up keyframes (Half Punch): `drop` is how far the pelvis sits below standing height, as a
-- fraction of body.lieDrop (1 = lying on the floor); `pitch` turns the whole body about the
-- pelvis (-90 face down with the head forward, 90 face up with the head back). The last key
-- blends into the normal standing pose at 1.
type Key = { t: number, drop: number, pitch: number, pose: Pose }

local FACE_DOWN: { Key } = {
	{ -- flat on the floor, hands by the shoulders
		t = 0,
		drop = 1,
		pitch = -90,
		pose = {
			RightShoulder = Vector3.new(35, 0, 40),
			LeftShoulder = Vector3.new(35, 0, -40),
			RightElbow = Vector3.new(80, 0, 0),
			LeftElbow = Vector3.new(80, 0, 0),
			RightHip = Vector3.zero,
			LeftHip = Vector3.zero,
			RightKnee = Vector3.new(-5, 0, 0),
			LeftKnee = Vector3.new(-5, 0, 0),
			Waist = Vector3.zero,
			Neck = Vector3.new(25, 0, 0),
		},
	},
	{ -- push-up: chest off the floor on straight arms, legs still flat
		t = 0.45,
		drop = 0.97,
		pitch = -90,
		pose = {
			RightShoulder = Vector3.new(25, 0, 12),
			LeftShoulder = Vector3.new(25, 0, -12),
			RightElbow = Vector3.new(5, 0, 0),
			LeftElbow = Vector3.new(5, 0, 0),
			RightHip = Vector3.zero,
			LeftHip = Vector3.zero,
			RightKnee = Vector3.zero,
			LeftKnee = Vector3.zero,
			Waist = Vector3.new(65, 0, 0),
			Neck = Vector3.new(20, 0, 0),
		},
	},
	{ -- swing the legs under and come up into a crouch
		t = 0.75,
		drop = 0.5,
		pitch = -35,
		pose = {
			RightShoulder = Vector3.new(30, 0, 15),
			LeftShoulder = Vector3.new(30, 0, -15),
			RightElbow = Vector3.new(30, 0, 0),
			LeftElbow = Vector3.new(30, 0, 0),
			RightHip = Vector3.new(100, 0, 8),
			LeftHip = Vector3.new(100, 0, -8),
			RightKnee = Vector3.new(-110, 0, 0),
			LeftKnee = Vector3.new(-110, 0, 0),
			Waist = Vector3.new(15, 0, 0),
			Neck = Vector3.new(10, 0, 0),
		},
	},
}

local FACE_UP: { Key } = {
	{ -- flat on the back
		t = 0,
		drop = 1,
		pitch = 90,
		pose = {
			RightShoulder = Vector3.new(10, 0, 60),
			LeftShoulder = Vector3.new(10, 0, -60),
			RightElbow = Vector3.new(30, 0, 0),
			LeftElbow = Vector3.new(30, 0, 0),
			RightHip = Vector3.new(5, 0, 10),
			LeftHip = Vector3.new(5, 0, -10),
			RightKnee = Vector3.new(-15, 0, 0),
			LeftKnee = Vector3.new(-10, 0, 0),
			Waist = Vector3.zero,
			Neck = Vector3.new(-20, 0, 0),
		},
	},
	{ -- sit up, hands on the floor beside the hips
		t = 0.4,
		drop = 0.97,
		pitch = 90,
		pose = {
			RightShoulder = Vector3.new(-20, 0, 25),
			LeftShoulder = Vector3.new(-20, 0, -25),
			RightElbow = Vector3.new(10, 0, 0),
			LeftElbow = Vector3.new(10, 0, 0),
			RightHip = Vector3.new(10, 0, 5),
			LeftHip = Vector3.new(10, 0, -5),
			RightKnee = Vector3.new(-20, 0, 0),
			LeftKnee = Vector3.new(-10, 0, 0),
			Waist = Vector3.new(-65, 0, 0),
			Neck = Vector3.new(-10, 0, 0),
		},
	},
	{ -- feet under, lean forward into a crouch
		t = 0.72,
		drop = 0.55,
		pitch = 30,
		pose = {
			RightShoulder = Vector3.new(60, 0, 15),
			LeftShoulder = Vector3.new(60, 0, -15),
			RightElbow = Vector3.new(40, 0, 0),
			LeftElbow = Vector3.new(40, 0, 0),
			RightHip = Vector3.new(70, 0, 8),
			LeftHip = Vector3.new(70, 0, -8),
			RightKnee = Vector3.new(-120, 0, 0),
			LeftKnee = Vector3.new(-120, 0, 0),
			Waist = Vector3.new(-45, 0, 0),
			Neck = Vector3.new(-10, 0, 0),
		},
	},
}

-- Which legs a move animates itself (its keys bend the hip or knee well away from the stance):
-- the balance doesn't step with those.
local LEG_FREE = 12 -- degrees
local legCache: { [Move]: { [string]: boolean } | false } = setmetatable({}, { __mode = "k" }) :: any
function FighterPoser.MoveLegs(move: Move): { [string]: boolean }?
	local cached = legCache[move]
	if type(cached) == "table" then
		return cached
	elseif cached == false then
		return nil
	end
	local rest = Styles.LegRest
	local out: { [string]: boolean } = {}
	for _, kf in move.keyframes do
		for _, side in { "Right", "Left" } do
			for _, joint in { `{side}Hip`, `{side}Knee` } do
				local v = kf.pose[joint]
				local r = rest[joint] or Vector3.zero
				if v and (v - r).Magnitude > LEG_FREE then
					out[side] = true
				end
			end
		end
	end
	local result = if next(out) then out else nil
	legCache[move] = result or false
	return result
end

-- Reads a fighter's knockdown attributes (Downed, GetUpT, GetUpFace) into the state. Returns
-- "limp" on the frame the body goes limp, "released" on the frame it stops being limp (seed
-- the driver then), else nil. Don't pose while state.limp.
function FighterPoser.SyncDown(state: State, model: Model, serverNow: number): string?
	local downed = model:GetAttribute("Downed") == true
	local t0 = model:GetAttribute("GetUpT")
	local rising = downed and type(t0) == "number" and t0 > 0
	local limp = downed and not rising
	state.downed = downed
	if rising then
		state.getUp = math.clamp((serverNow - (t0 :: number)) / Config.GetUpDuration, 0, 1)
		state.getUpFace = if model:GetAttribute("GetUpFace") == -1 then -1 else 1
	else
		state.getUp = nil
	end
	local was = state.limp
	state.limp = limp
	if limp and not was then
		return "limp"
	elseif was and not limp then
		return "released"
	end
	return nil
end

-- Two-bone IK: shoulder/elbow angles that put the centre of `hand` at `point` (root space,
-- -Z forward, +X right). The elbow points outward (a little down), so the forearm bends in across
-- the body as in a hook or a guard. Where that would twist the shoulder past its limits (fists
-- far across the body or high up), the elbow drops only as far as it must. The shoulder
-- rotation is built from the upper arm and bend directions and read back as Euler XYZ
-- (Rx * Ry * Rz), using whichever of the two equivalent angle sets fits the joint. The elbow bends
-- the forearm toward the upper arm's local -Z. Out-of-reach points straighten the arm toward
-- them. Solved as a right arm; the left arm is mirrored (x flipped in, Y/Z angles negated out),
-- matching the joint conventions.
local ELBOW_POLES = { -- tried in order: elbow out, then lower and lower
	Vector3.new(1, -0.35, 0.1),
	Vector3.new(1, -0.8, 0.1),
	Vector3.new(0.6, -1, 0.15),
	Vector3.new(0.35, -1, 0.15),
}

local SWING_STEPS: { number } = { 1, 0.75, 0.5, 0.25, 0 }
local NO_SWING: { number } = { 0 }

local function wrap(deg: number): number
	return (deg + 180) % 360 - 180
end

-- how far (degrees) a right-shoulder angle set is outside the joint's range
local function overshoot(a: Vector3): number
	return (JointLimits.Clamp("RightShoulder", a) - a).Magnitude
end

local function solveArm(s: Vector3, p: Vector3, l1: number, l2: number, poleDir: Vector3): (Vector3, number, number)
	local delta = p - s
	local n = if delta.Magnitude > 1e-3 then delta.Unit else Vector3.new(0, 0, -1)
	local d = math.clamp(delta.Magnitude, math.abs(l1 - l2) + 0.05, (l1 + l2) * 0.999)
	-- elbow: on the circle where the two bones meet, on the pole's side
	local along = (l1 * l1 - l2 * l2 + d * d) / (2 * d)
	local radius = math.sqrt(math.max(0, l1 * l1 - along * along))
	local pole = poleDir - n * poleDir:Dot(n)
	pole = if pole.Magnitude > 1e-3 then pole.Unit else Vector3.new(1, 0, 0)
	local elbow = n * along + pole * radius
	local u = elbow.Unit -- upper arm direction
	local f = (n * d - elbow).Unit -- forearm direction
	local w = f - u * f:Dot(u) -- which way the forearm bends
	w = if w.Magnitude > 1e-3 then w.Unit else -pole
	-- shoulder frame: the arm hangs along local -Y and bends toward local -Z
	local yAxis = -u
	local zAxis = -w
	local xAxis = yAxis:Cross(zAxis)
	local ry = math.asin(math.clamp(zAxis.X, -1, 1))
	local rx = math.atan2(-zAxis.Y, zAxis.Z)
	local rz = math.atan2(-yAxis.X, xAxis.X)
	local a = Vector3.new(math.deg(rx), math.deg(ry), math.deg(rz))
	-- the same rotation written the other way round: (x + 180, 180 - y, z + 180)
	local b = Vector3.new(wrap(a.X + 180), wrap(180 - a.Y), wrap(a.Z + 180))
	local oa, ob = overshoot(a), overshoot(b)
	local sh = if ob < oa then b else a
	local bend = math.deg(math.acos(math.clamp(u:Dot(f), -1, 1)))
	return sh, bend, math.min(oa, ob)
end

-- `swing` (optional) is how the fist is being swung: the mouse's recent motion, X right and Y up,
-- each -1..1. The elbow turns away from the way the fist is going, as Config.ElbowSwing says:
-- up and out behind a downward swing (an overhand) or a hook across the body, down under an
-- uppercut. It never turns in past straight down (the arm always bends inward).
function FighterPoser.ElbowBias(hand: string, swing: Vector2?): Vector3
	local k = Config.ElbowSwing
	if not swing or k <= 0 or swing.X ~= swing.X or swing.Y ~= swing.Y then
		return Vector3.zero
	end
	-- (solved as a right arm: mirror the left hand's sideways motion)
	local sx = if hand == "Left" then -swing.X else swing.X
	return Vector3.new(-sx, -swing.Y, 0) * k
end

function FighterPoser.ReachPoint(body: BodyInfo, hand: string, point: Vector3, swing: Vector2?): (Vector3, Vector3)
	local mirror = hand == "Left"
	local shoulder = body.shoulders[hand] or FighterPoser.DefaultBody.shoulders[hand]
	local s = if mirror then Vector3.new(-shoulder.X, shoulder.Y, shoulder.Z) else shoulder
	local p = if mirror then Vector3.new(-point.X, point.Y, point.Z) else point
	-- The elbow wanted is the highest one (out to the side) turned by the whole swing. Of the
	-- elbows that fit the joint (lower and lower ones, each turned by less and less of the swing),
	-- the one closest to it wins: so the elbow follows the swing as far as the joint allows and a
	-- swing never costs the fist its target. If none fits, the one that misses the range least.
	local bias = FighterPoser.ElbowBias(hand, swing)
	local steps: { number } = if bias.Magnitude > 1e-3 then SWING_STEPS else NO_SWING
	local function pole(base: Vector3, k: number): Vector3
		local d = base + bias * k
		-- (it never turns in: at least half the plain elbow's outward lean stays)
		return Vector3.new(math.max(d.X, base.X * 0.5), d.Y, d.Z)
	end
	local want = pole(ELBOW_POLES[1], 1).Unit
	local best, bestBend, bestOver, bestScore = Vector3.zero, 0, math.huge, -math.huge
	local fitted = false
	for _, base in ELBOW_POLES do
		for _, k in steps do
			local d = pole(base, k)
			local sh, bend, over = solveArm(s, p, body.l1, body.l2, d)
			if over < 1 then
				local score = d.Unit:Dot(want)
				if not fitted or score > bestScore then
					fitted = true
					best, bestBend, bestScore = sh, bend, score
				end
			elseif not fitted and over < bestOver then
				best, bestBend, bestOver = sh, bend, over
			end
		end
	end
	local sh = best
	if mirror then
		sh = Vector3.new(sh.X, -sh.Y, -sh.Z)
	end
	return sh, Vector3.new(bestBend, 0, 0)
end

-- Where a held fist goes for a mouse offset (Half Sword-style position control). (0, 0) is the
-- raised fist in front of the chin, where the hand starts when its button is pressed. Toward the
-- fist's own side it swings out round the shoulder until, at 1, the arm is straight out to the
-- side (past 1 it over-extends that way); toward the other side it hooks across in front of the
-- face; up and down raise and lower it (and big sweeps reach out). With `thrust` (Alt) the
-- mouse's up/down drives the fist straight out and back instead: a controlled jab. Either way the
-- fist never goes much above the top of the head (Config.HandMaxHeight) and never back into the
-- head: near it, it stays in front of the face.
local FIST_RADIUS = 0.5 -- half the fist's thickness (the arms are 1 stud thick)

function FighterPoser.HandTarget(body: BodyInfo, hand: string, offset: Vector2, thrust: boolean): Vector3
	local s = body.shoulders[hand] or FighterPoser.DefaultBody.shoulders[hand]
	local reach = body.l1 + body.l2
	local side = if hand == "Left" then -1 else 1
	-- a boxing guard: fist a little inside and above the shoulder, elbow bent (~73% reach)
	local na, nf, ny = -reach * 0.4, reach * 0.55, reach * 0.27 -- (outward, forward, up)
	local neutral = s + Vector3.new(side * na, ny, -nf)
	local ox, oy = offset.X, offset.Y
	local p: Vector3
	if thrust then
		-- mouse up punches straight out; down only draws the fist back a little
		local push = if oy > 0 then oy * reach * 0.9 else oy * reach * 0.3
		p = neutral + Vector3.new(ox * reach * 0.8, 0, -push)
	else
		local u = ox * side -- toward this fist's own side
		local lift = oy * reach * 0.8
		if u > 0 then
			-- out round the shoulder, the arm opening up until it is straight out to the side
			local t = math.min(u, 1)
			local a0 = math.atan2(na, nf) -- (angle from straight ahead toward the outside)
			local a1 = math.rad(80)
			local angle = a0 + (a1 - a0) * t
			local h0 = math.sqrt(na * na + nf * nf)
			local h = h0 + (reach - h0) * t + math.max(0, u - 1) * reach
			local y = ny * (1 - t) + lift
			-- (raising or lowering the guard also pushes it out a little, fading as the arm opens)
			local f = math.min(1, math.abs(oy)) * reach * 0.35 * (1 - t)
			p = s + Vector3.new(side * h * math.sin(angle), y, -h * math.cos(angle) - f)
		else
			-- across the body: a hook in front of the face
			local out = math.min(1, offset.Magnitude) * reach * 0.35
			p = neutral + Vector3.new(ox * reach * 0.95, lift, -out)
		end
	end
	-- not much above the head, and never into it
	local head, hs = body.head, body.headSize
	local top = head.Y + hs.Y / 2 + Config.HandMaxHeight
	if p.Y > top then
		p = Vector3.new(p.X, top, p.Z)
	end
	local gap = FIST_RADIUS + 0.15
	local front = head.Z - hs.Z / 2 - gap
	if math.abs(p.X - head.X) < hs.X / 2 + gap and math.abs(p.Y - head.Y) < hs.Y / 2 + FIST_RADIUS and p.Z > front then
		p = Vector3.new(p.X, p.Y, front)
	end
	return p
end

-- Fists up in front of the face (bots covering up when a punch comes: there's no guard, the
-- arms block by being in the way). Root space, like HandTarget.
function FighterPoser.CoverTarget(body: BodyInfo, hand: string): Vector3
	local side = if hand == "Left" then -1 else 1
	return FighterPoser.HandTarget(body, hand, Vector2.new(-0.3 * side, 0.6), false)
end

local function smooth(x: number): number
	return x * x * (3 - 2 * x)
end

-- Muscle strength through a get-up (`p` 0..1): the limp body's muscles tighten over the first
-- quarter instead of snapping straight into the first key (a snap shoves the limbs into the
-- floor, which throws the body up), then hold the keys at double strength.
function FighterPoser.GetUpStrength(p: number?): number
	return 0.6 + 1.4 * smooth(math.clamp((p or 0) / 0.25, 0, 1))
end

-- Weight behind punches. Every one-handed punch (preset or custom) coils the body away a little
-- through the wind-up, then turns the hips and chest into the punch as the fist goes out, with a
-- forward lean, holds through the hit and unwinds by the end. Returns -Config.PunchCoil (coiled)
-- .. 1 (fully turned in); 0 for kicks, two-handed moves and outside the move.
function FighterPoser.IsPunch(move: Move): boolean
	return move.hand == "Left" or move.hand == "Right"
end

function FighterPoser.PunchDrive(move: Move, t: number): number
	if not FighterPoser.IsPunch(move) then
		return 0
	end
	local a0 = MoveRunner.FirstActive(move)
	local a1 = MoveRunner.LastActiveEnd(move)
	local dur = MoveRunner.Duration(move)
	if not a0 or not a1 or dur <= 0 or t <= 0 or t >= dur then
		return 0
	end
	local coil = Config.PunchCoil
	local coilAt = math.max(1e-3, a0 * 0.5) -- wound up halfway through the wind-up...
	local peakAt = math.max(coilAt + 1e-3, a0 + (a1 - a0) * 0.15) -- ...turned in as the fist lands
	if t <= coilAt then
		return -coil * smooth(t / coilAt)
	elseif t <= peakAt then
		return -coil + (1 + coil) * smooth((t - coilAt) / (peakAt - coilAt))
	elseif t <= a1 then
		return 1
	end
	return 1 - smooth(math.clamp((t - a1) / math.max(1e-3, dur - a1), 0, 1))
end

-- Swings a shoulder pose about the torso's vertical axis by `yaw` degrees (+ = toward the
-- fighter's left), keeping the arm's shape: R' = Ry(yaw) * R, read back as Euler XYZ, using
-- whichever of the two equivalent angle sets fits the joint.
function FighterPoser.SwingArm(joint: string, angles: Vector3, yaw: number): Vector3
	local x, y, z = math.rad(angles.X), math.rad(angles.Y), math.rad(angles.Z)
	local cx, sx, cy, sy, cz, sz = math.cos(x), math.sin(x), math.cos(y), math.sin(y), math.cos(z), math.sin(z)
	-- R = Rx * Ry * Rz (only the entries needed below)
	local r11, r12, r13 = cy * cz, -cy * sz, sy
	local r23 = -sx * cy
	local r31, r32, r33 = sx * sz - cx * sy * cz, sx * cz + cx * sy * sz, cx * cy
	local cp, sp = math.cos(math.rad(yaw)), math.sin(math.rad(yaw))
	-- Ry(yaw) * R: rows 1 and 3 mix, row 2 stays
	local n11, n12, n13 = cp * r11 + sp * r31, cp * r12 + sp * r32, cp * r13 + sp * r33
	local n23 = r23
	local n33 = -sp * r13 + cp * r33
	local a = Vector3.new(math.deg(math.atan2(-n23, n33)), math.deg(math.asin(math.clamp(n13, -1, 1))), math.deg(math.atan2(-n12, n11)))
	local b = Vector3.new(wrap(a.X + 180), wrap(180 - a.Y), wrap(a.Z + 180))
	local oa = (JointLimits.Clamp(joint, a) - a).Magnitude
	local ob = (JointLimits.Clamp(joint, b) - b).Magnitude
	return if ob < oa then b else a
end

-- In the air: the standard default pose (arms straight down at the sides, head and chest square)
-- with the knees bent by Config.FlipKneeBend and the hips half that. `spread` (the spin held,
-- smoothed; -1..1 on each axis) swings the legs apart on their hip hinges, straightening as they
-- open: flipping (X: + forward, W) splits them front and back, the leading leg up (the right one
-- on a front flip, the left on a back flip); cartwheeling (Y) opens them sideways in a straddle,
-- the leg on the side you roll toward a little wider. Config.FlipLegSpread is the full swing.
function FighterPoser.AirPose(spread: Vector2?): Pose
	local knee = Config.FlipKneeBend
	local sp = spread or Vector2.zero
	local p = math.clamp(sp.X, -1, 1)
	local r = math.clamp(sp.Y, -1, 1)
	local open = math.min(1, math.abs(p) + math.abs(r))
	local bend = knee * (1 - open)
	local S = Config.FlipLegSpread
	-- split: the leading leg forward, the trailing one back (hips go back less far)
	local fwd = math.abs(p) * S
	local back = -math.abs(p) * math.min(S * 0.6, 45)
	local rightX = if p >= 0 then fwd else back
	local leftX = if p >= 0 then back else fwd
	-- straddle: both legs out to the sides (+Z raises the right leg outward, -Z the left)
	local wide = math.abs(r) * S * 0.85
	local rightZ = wide * (1 + 0.2 * r)
	local leftZ = -wide * (1 - 0.2 * r)
	return {
		RightShoulder = Vector3.zero,
		LeftShoulder = Vector3.zero,
		RightElbow = Vector3.zero,
		LeftElbow = Vector3.zero,
		Waist = Vector3.zero,
		Neck = Vector3.zero,
		RightHip = Vector3.new(bend * 0.5 + rightX, 0, rightZ),
		LeftHip = Vector3.new(bend * 0.5 + leftX, 0, leftZ),
		RightKnee = Vector3.new(-bend, 0, 0),
		LeftKnee = Vector3.new(-bend, 0, 0),
	}
end

-- Jumping: the air pose with the legs swung apart by the spin, and any move played over it. A
-- kick in the air is a flying kick: unless the spin is opening the legs, the other leg tucks up
-- under the body as the kicking leg goes out. Kicks lean back, punches lean in.
local TUCK_HIP, TUCK_KNEE = 60, -105

-- How far a hip pose lifts the leg from hanging straight down (degrees; 90 = level), forward
-- or out to the side alike: the leg's direction is R * (0, -1, 0) with R = Rx * Ry * Rz.
function FighterPoser.LegLift(hip: Vector3): number
	local x, y, z = math.rad(hip.X), math.rad(hip.Y), math.rad(hip.Z)
	local dy = -math.cos(z) * math.cos(x) + math.sin(z) * math.sin(y) * math.sin(x)
	return math.deg(math.acos(math.clamp(-dy, -1, 1)))
end

-- Kicks lean the chest back against the raised leg: the higher the kick, the further back
-- (degrees of waist X; Config.KickLean at hip height).
local function kickLean(keyed: Pose?): number
	local lift = 0
	for _, side in { "Right", "Left" } do
		local h = keyed and keyed[`{side}Hip`]
		if h then
			lift = math.max(lift, FighterPoser.LegLift(h))
		end
	end
	return 6 + Config.KickLean * math.clamp(lift / 90, 0, 1.3)
end
local function airCompute(state: State, dt: number): (Pose, number, boolean)
	-- the legs follow the spin with a little lag (quick to open, slower to close)
	local want = state.airSpin
	local legs = state.airLegs
	local tau = if want.Magnitude > legs.Magnitude then 0.08 else 0.18
	legs = legs:Lerp(want, 1 - math.exp(-dt / tau))
	state.airLegs = legs
	local pose = FighterPoser.AirPose(legs)
	-- a hand that holds someone keeps reaching for its hold (it spins with the body, and so does
	-- the held body)
	if state.hands then
		local swings = state.handSwing
		for hand, point in state.hands do
			local sh, el = FighterPoser.ReachPoint(state.body, hand, point, swings and swings[hand])
			pose[`{hand}Shoulder`] = sh
			pose[`{hand}Elbow`] = el
		end
	end
	local strength, live = 1, false
	local move = state.move
	if move then
		local mp, st, active = MoveRunner.Sample(move, state.moveTime)
		for joint, v in mp do
			pose[joint] = v
		end
		strength = st
		live = active
		if move.hand == "Kick" then
			local open = math.min(1, math.abs(legs.X) + math.abs(legs.Y))
			for _, side in { "Right", "Left" } do
				local other = if side == "Right" then "Left" else "Right"
				local kickHip = mp[`{side}Hip`]
				if kickHip and not mp[`{other}Hip`] then
					local up = math.clamp((FighterPoser.LegLift(kickHip) - 15) / 60, 0, 1) * (1 - open)
					local hip = pose[`{other}Hip`] or Vector3.zero
					local knee = pose[`{other}Knee`] or Vector3.zero
					pose[`{other}Hip`] = hip:Lerp(Vector3.new(TUCK_HIP, hip.Y, hip.Z), up)
					pose[`{other}Knee`] = knee:Lerp(Vector3.new(TUCK_KNEE, 0, 0), up)
				end
			end
			local lean = kickLean(mp)
			pose.Waist = Vector3.new(lean, 0, 0)
			pose.Neck = Vector3.new(-lean * 0.6, 0, 0)
		elseif FighterPoser.IsPunch(move) then
			local drive = math.max(0, FighterPoser.PunchDrive(move, state.moveTime))
			pose.Waist = Vector3.new(-drive * Config.PunchLean, 0, 0)
			pose.Neck = Vector3.new(drive * Config.PunchLean * 0.6, 0, 0)
		end
	end
	state.moveLegs = nil
	state.hipYaw = 0
	state.getUpDrop = 0
	state.getUpPitch = 0
	return pose, strength, live
end

-- Returns the pose, a stiffness multiplier and whether a move is live. Get-ups also set
-- state.getUpDrop / getUpPitch (the pelvis height and body pitch Balance lifts the body to).
function FighterPoser.Compute(state: State, dt: number): (Pose, number, boolean)
	if state.air and not state.downed then
		return airCompute(state, dt)
	end
	state.airLegs = Vector2.zero
	local pose: Pose = {}
	-- arms: hands down at the sides, also while attacking (a move moves only the joints it
	-- animates; a held fist goes where the mouse puts it). There's no guard pose: blocking is
	-- putting a held fist in the way.
	for joint, v in Styles.HandsDown do
		pose[joint] = v
	end

	-- legs: rest stance plus a walk cycle scaled by speed (used in the air; on the ground the
	-- balance's stepping replaces them)
	local gait = state.speed + math.min(8, state.turnSpeed * 0.03)
	local k = math.clamp(gait / 16, 0, 1.3)
	state.phase += dt * (4 + gait * 0.45)
	state.breath += dt * 1.8
	local s = math.sin(state.phase)
	local c = math.cos(state.phase)
	local rest = Styles.LegRest
	pose.RightHip = rest.RightHip + Vector3.new(s * 32 * k, 0, 0)
	pose.LeftHip = rest.LeftHip + Vector3.new(-s * 32 * k, 0, 0)
	pose.RightKnee = rest.RightKnee + Vector3.new(-math.max(0, c) * 45 * k, 0, 0)
	pose.LeftKnee = rest.LeftKnee + Vector3.new(-math.max(0, -c) * 45 * k, 0, 0)

	-- arms: counter-swing while walking, a little breathing bob at rest
	local breath = math.sin(state.breath)
	local swing = 18 * k
	pose.RightShoulder = (pose.RightShoulder or Vector3.zero) + Vector3.new(-s * swing + breath * 2, 0, 0)
	pose.LeftShoulder = (pose.LeftShoulder or Vector3.zero) + Vector3.new(s * swing + breath * 2, 0, 0)

	-- held hands reach for their targets (mouse-controlled on PC)
	if state.hands then
		local swings = state.handSwing
		for hand, point in state.hands do
			local sh, el = FighterPoser.ReachPoint(state.body, hand, point, swings and swings[hand])
			pose[`{hand}Shoulder`] = sh
			pose[`{hand}Elbow`] = el
		end
	end

	local strength = 1
	local live = false
	local move = state.move
	local keyed: Pose? = nil
	local drive = 0
	state.moveLegs = nil
	if move and not state.downed then
		local mp, st, active = MoveRunner.Sample(move, state.moveTime)
		for joint, v in mp do
			pose[joint] = v
		end
		keyed = mp
		strength = st
		live = active
		state.moveLegs = FighterPoser.MoveLegs(move)
		drive = FighterPoser.PunchDrive(move, state.moveTime)
	end
	-- punches: the hips turn into it (right hand = turn left, +yaw), on top of the facing
	local side = if move and move.hand == "Right" then 1 elseif move and move.hand == "Left" then -1 else 0
	state.hipYaw = drive * Config.PunchHipTurn * side

	-- torso twists toward the arm that is further forward and into punches, leans into punches
	-- and kicks, head steadies
	local rs = pose.RightShoulder or Vector3.zero
	local ls = pose.LeftShoulder or Vector3.zero
	-- (held hands aim in the body's upright frame, so the torso stays square while they're held)
	local armTwist = if state.hands then 0 else math.clamp((rs.X - ls.X) * 0.22, -32, 32)
	local bodyTwist = math.clamp(armTwist + drive * Config.PunchChestTurn * side, -55, 55)
	-- turning: the head and chest lead, the hips follow
	local lead = state.turnLead
	local twist = math.clamp(bodyTwist + lead * 0.7, -60, 60)
	-- (+X on the waist tilts the chest back: a slight forward hunch, leaning back on kicks,
	-- forward into punches)
	local lean = if move and move.hand == "Kick" and not state.downed then kickLean(keyed) else 0
	local waistX = lean - 4 + breath * 1.2 - math.max(0, drive) * Config.PunchLean
	pose.Waist = Vector3.new(waistX, twist, 0)
	-- the head stays on the target while the hips and chest turn under it
	pose.Neck = Vector3.new(-waistX * 0.6, -(bodyTwist + state.hipYaw) * 0.7 + lead * 0.4, 0)
	-- the arms a move animates were keyed for a square body: swing them back by the hips' and
	-- chest's turn so a straight punch still goes where the fighter faces
	local turned = bodyTwist + state.hipYaw
	if keyed and math.abs(turned) > 0.5 then
		for _, joint in { "RightShoulder", "LeftShoulder" } do
			local v = keyed[joint]
			if v then
				pose[joint] = FighterPoser.SwingArm(joint, v, -turned)
			end
		end
	end
	-- a spinning move turns the whole body (the head and arms turn with it)
	if move and move.spin and not state.downed then
		state.hipYaw += MovePool.SpinYaw(move, state.moveTime, MoveRunner.FirstActive(move), MoveRunner.LastActiveEnd(move), MoveRunner.Duration(move))
	end

	-- the get-up on top (blending into this standing pose at the end)
	state.getUpDrop = 0
	state.getUpPitch = 0
	local p = state.getUp
	if p then
		local keys = if state.getUpFace < 0 then FACE_DOWN else FACE_UP
		local a, b = keys[#keys], nil :: Key?
		for i = 1, #keys - 1 do
			if p < keys[i + 1].t then
				a, b = keys[i], keys[i + 1]
				break
			end
		end
		if b then
			local e = smooth((p - a.t) / (b.t - a.t))
			for joint, v in a.pose do
				pose[joint] = v:Lerp(b.pose[joint] or v, e)
			end
			state.getUpDrop = a.drop + (b.drop - a.drop) * e
			state.getUpPitch = a.pitch + (b.pitch - a.pitch) * e
		else
			-- last key -> standing
			local e = smooth(math.clamp((p - a.t) / (1 - a.t), 0, 1))
			for joint, v in a.pose do
				pose[joint] = v:Lerp(pose[joint] or Vector3.zero, e)
			end
			state.getUpDrop = a.drop * (1 - e)
			state.getUpPitch = a.pitch * (1 - e)
		end
		live = false
	end
	return pose, strength, live
end

return FighterPoser

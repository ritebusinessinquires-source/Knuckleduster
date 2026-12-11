--!strict
-- Procedural animation for every fighter, computed the same way on every machine: style stance
-- or guard, idle breathing, a walk cycle with arm swing, torso twist that follows the punching
-- arm, mouse-held hands, the current move layered on top, and knockdown falls / get-ups.
-- Returns joint angles for the driver (Rig.luau) plus the body transform (Root joint).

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
	guarding: boolean,
	move: Move?,
	moveTime: number,
	speed: number, -- horizontal speed (studs/s)
	phase: number, -- walk phase accumulator (radians)
	breath: number, -- idle phase (radians)
	hands: { [string]: Vector3 }?, -- held hands: "Left"/"Right" -> fist target in root space
	downed: boolean,
	down: number, -- 0 standing .. 1 lying (animated)
	body: BodyInfo, -- the rig's measurements (Rig.Driver)
	turnLead: number, -- degrees the upper body leads a turn (local player only)
	turnSpeed: number, -- degrees/s the body is turning (feet shuffle)
}

-- Classic blocky R15 measurements, used until a rig reports its own.
FighterPoser.DefaultBody = {
	lieDrop = 1.65,
	shoulders = { Right = Vector3.new(1.5, 0.65, 0), Left = Vector3.new(-1.5, 0.65, 0) },
	l1 = 0.6,
	l2 = 0.9,
} :: BodyInfo

function FighterPoser.NewState(style: Style, body: BodyInfo?): State
	return {
		style = style,
		guarding = false,
		move = nil,
		moveTime = 0,
		speed = 0,
		phase = 0,
		breath = math.random() * 6,
		downed = false,
		down = 0,
		body = body or FighterPoser.DefaultBody,
		turnLead = 0,
		turnSpeed = 0,
	}
end

local FALL_TIME = 0.32
local GETUP_TIME = 0.5
-- lying on the back: torso rotated so it faces up, dropped (body.lieDrop) to the floor
local LIE_TURN = CFrame.Angles(math.rad(90), 0, 0)
local LYING_POSE: Pose = {
	RightShoulder = Vector3.new(10, 0, 70),
	RightElbow = Vector3.new(30, 0, 0),
	LeftShoulder = Vector3.new(10, 0, -70),
	LeftElbow = Vector3.new(30, 0, 0),
	RightHip = Vector3.new(8, 0, 12),
	RightKnee = Vector3.new(-25, 0, 0),
	LeftHip = Vector3.new(8, 0, -12),
	LeftKnee = Vector3.new(-10, 0, 0),
	Waist = Vector3.zero,
	Neck = Vector3.new(-15, 0, 0), -- head tipped forward, off the floor
}

-- Two-bone IK: shoulder/elbow angles that put the centre of `hand` at `point` (root space,
-- -Z forward, +X right). The elbow is placed with a pole (hanging down, a little out and back),
-- the shoulder rotation is built from the upper arm and bend directions, then read back as
-- Euler XYZ (Rx * Ry * Rz). The elbow bends the forearm toward the upper arm's local -Z.
-- Out-of-reach points straighten the arm toward them. Solved as a right arm; the left arm is
-- mirrored (x flipped in, Y/Z angles negated out), matching the joint conventions.
local ELBOW_POLE = Vector3.new(0.35, -1, 0.15)

function FighterPoser.ReachPoint(body: BodyInfo, hand: string, point: Vector3): (Vector3, Vector3)
	local mirror = hand == "Left"
	local shoulder = body.shoulders[hand] or FighterPoser.DefaultBody.shoulders[hand]
	local s = if mirror then Vector3.new(-shoulder.X, shoulder.Y, shoulder.Z) else shoulder
	local p = if mirror then Vector3.new(-point.X, point.Y, point.Z) else point
	local l1, l2 = body.l1, body.l2
	local delta = p - s
	local n = if delta.Magnitude > 1e-3 then delta.Unit else Vector3.new(0, 0, -1)
	local d = math.clamp(delta.Magnitude, math.abs(l1 - l2) + 0.05, (l1 + l2) * 0.999)
	-- elbow: on the circle where the two bones meet, on the pole's side
	local along = (l1 * l1 - l2 * l2 + d * d) / (2 * d)
	local radius = math.sqrt(math.max(0, l1 * l1 - along * along))
	local pole = ELBOW_POLE - n * ELBOW_POLE:Dot(n)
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
	local sh = Vector3.new(math.deg(rx), math.deg(ry), math.deg(rz))
	if mirror then
		sh = Vector3.new(sh.X, -sh.Y, -sh.Z)
	end
	local bend = math.acos(math.clamp(u:Dot(f), -1, 1))
	return sh, Vector3.new(math.deg(bend), 0, 0)
end

-- Where a held fist goes for a mouse offset (Half Sword-style position control). (0, 0) is the
-- raised fist in front of the chin, where the hand starts when its button is pressed; moving
-- the mouse sweeps it across, up and down, and big sweeps reach out. With `thrust` (Alt) the
-- mouse's up/down drives the fist straight out and back instead: a controlled jab.
function FighterPoser.HandTarget(body: BodyInfo, hand: string, offset: Vector2, thrust: boolean): Vector3
	local s = body.shoulders[hand] or FighterPoser.DefaultBody.shoulders[hand]
	local reach = body.l1 + body.l2
	local side = if hand == "Left" then -1 else 1
	-- a boxing guard: fist a little inside and above the shoulder, elbow bent (~70% reach)
	local neutral = s + Vector3.new(-side * reach * 0.4, reach * 0.25, -reach * 0.5)
	local ox, oy = offset.X, offset.Y
	if thrust then
		-- mouse up punches straight out; down only draws the fist back a little (to the chin)
		local push = if oy > 0 then oy * reach * 0.9 else oy * reach * 0.3
		return neutral + Vector3.new(ox * reach * 0.8, 0, -push)
	end
	local out = math.min(1, offset.Magnitude) * reach * 0.35
	return neutral + Vector3.new(ox * reach * 0.95, oy * reach * 0.8, -out)
end

local function smooth(x: number): number
	return x * x * (3 - 2 * x)
end

-- Returns the pose, a stiffness multiplier, whether a move is live, and the body transform.
function FighterPoser.Compute(state: State, dt: number): (Pose, number, boolean, CFrame)
	-- knockdown blend
	if state.downed then
		state.down = math.min(1, state.down + dt / FALL_TIME)
	else
		state.down = math.max(0, state.down - dt / GETUP_TIME)
	end

	local pose: Pose = {}
	local base = if state.guarding then state.style.guard else state.style.stance
	for joint, v in base do
		pose[joint] = v
	end

	-- legs: rest stance plus a walk cycle scaled by speed (turning on the spot shuffles the feet)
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
	local swing = if state.guarding then 0 else 10 * k
	pose.RightShoulder = (pose.RightShoulder or Vector3.zero) + Vector3.new(-s * swing + breath * 2, 0, 0)
	pose.LeftShoulder = (pose.LeftShoulder or Vector3.zero) + Vector3.new(s * swing + breath * 2, 0, 0)

	-- held hands reach for their targets (mouse-controlled on PC)
	if state.hands then
		for hand, point in state.hands do
			local sh, el = FighterPoser.ReachPoint(state.body, hand, point)
			pose[`{hand}Shoulder`] = sh
			pose[`{hand}Elbow`] = el
		end
	end

	local strength = 1
	local live = false
	local move = state.move
	if move and not state.downed then
		local mp, st, active = MoveRunner.Sample(move, state.moveTime)
		for joint, v in mp do
			pose[joint] = v
		end
		strength = st
		live = active
	end

	-- torso twists toward the arm that is further forward, leans into kicks, head steadies
	local rs = pose.RightShoulder or Vector3.zero
	local ls = pose.LeftShoulder or Vector3.zero
	-- (held hands aim in the body's upright frame, so the torso stays square while they're held)
	local armTwist = if state.hands then 0 else math.clamp((rs.X - ls.X) * 0.22, -32, 32)
	-- turning: the head and chest lead, the hips follow
	local lead = state.turnLead
	local twist = math.clamp(armTwist + lead * 0.7, -45, 45)
	-- (+X on the waist tilts the chest back: a slight forward hunch, leaning back on kicks)
	local kickLean = if move and move.hand == "Kick" and not state.downed then 10 else 0
	local waistX = kickLean - 4 + breath * 1.2
	pose.Waist = Vector3.new(waistX, twist, 0)
	pose.Neck = Vector3.new(-waistX * 0.6, -armTwist * 0.6 + lead * 0.4, 0)

	-- body: walk bob, then the knockdown fall on top
	local body = CFrame.new(0, -math.abs(s) * 0.07 * k + breath * 0.015, 0)
	if state.down > 0 then
		local e = smooth(state.down)
		body = body:Lerp(CFrame.new(0, -state.body.lieDrop, 0) * LIE_TURN, e)
		for joint, v in LYING_POSE do
			pose[joint] = (pose[joint] or Vector3.zero):Lerp(v, e)
		end
		live = false
	end
	return pose, strength, live, body
end

return FighterPoser

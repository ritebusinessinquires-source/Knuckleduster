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

local FighterPoser = {}

export type State = {
	style: Style,
	guarding: boolean,
	move: Move?,
	moveTime: number,
	speed: number, -- horizontal speed (studs/s)
	phase: number, -- walk phase accumulator (radians)
	breath: number, -- idle phase (radians)
	hands: { [string]: Vector3 }?, -- held hands: "Left"/"Right" -> aim direction in UpperTorso space
	downed: boolean,
	down: number, -- 0 standing .. 1 lying (animated)
	lieDrop: number, -- how far the body drops to lie on the floor (from the rig, Rig.Driver)
}

function FighterPoser.NewState(style: Style, lieDrop: number?): State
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
		lieDrop = lieDrop or 1.65,
	}
end

local FALL_TIME = 0.32
local GETUP_TIME = 0.5
-- lying on the back: torso rotated so it faces up, dropped (state.lieDrop) to the floor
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

-- Shoulder/elbow angles that point an arm along `dir` (unit vector in UpperTorso space,
-- -Z forward, +X right). Shoulder Euler XYZ = Rx(a) * Rz(b) applied to the hanging arm (0,-1,0).
function FighterPoser.Reach(dir: Vector3, hand: string): (Vector3, Vector3)
	local d = if dir.Magnitude > 1e-3 then dir.Unit else Vector3.new(0, 0, -1)
	local dx = if hand == "Left" then -d.X else d.X -- solve as a right arm, mirror after
	local b = math.deg(math.asin(math.clamp(dx, -1, 1)))
	local a = math.deg(math.atan2(-d.Z, -d.Y))
	local sh = Vector3.new(a, 0, b)
	local el = Vector3.new(12, 0, 0)
	if hand == "Left" then
		sh = Vector3.new(sh.X, -sh.Y, -sh.Z)
	end
	return sh, el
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

	-- legs: rest stance plus a walk cycle scaled by speed
	local k = math.clamp(state.speed / 16, 0, 1.3)
	state.phase += dt * (4 + state.speed * 0.45)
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

	-- held hands reach along their aim direction (mouse-controlled on PC)
	if state.hands then
		for hand, dir in state.hands do
			local sh, el = FighterPoser.Reach(dir, hand)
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
	local twist = if state.hands then 0 else math.clamp((rs.X - ls.X) * 0.22, -32, 32)
	-- (+X on the waist tilts the chest back: a slight forward hunch, leaning back on kicks)
	local kickLean = if move and move.hand == "Kick" and not state.downed then 10 else 0
	local waistX = kickLean - 4 + breath * 1.2
	pose.Waist = Vector3.new(waistX, twist, 0)
	pose.Neck = Vector3.new(-waistX * 0.6, -twist * 0.6, 0)

	-- body: walk bob, then the knockdown fall on top
	local body = CFrame.new(0, -math.abs(s) * 0.07 * k + breath * 0.015, 0)
	if state.down > 0 then
		local e = smooth(state.down)
		body = body:Lerp(CFrame.new(0, -state.lieDrop, 0) * LIE_TURN, e)
		for joint, v in LYING_POSE do
			pose[joint] = (pose[joint] or Vector3.zero):Lerp(v, e)
		end
		live = false
	end
	return pose, strength, live, body
end

return FighterPoser

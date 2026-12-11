--!strict
-- Computes the target pose for a fighter each frame: style stance or guard, a procedural walk
-- cycle on the legs, and the current move layered on top. Used by the local player's ragdoll
-- driver and by server-run bots, so both animate identically.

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
	hands: { [string]: Vector3 }?, -- held hands: "Left"/"Right" -> aim direction in UpperTorso space
}

function FighterPoser.NewState(style: Style): State
	return { style = style, guarding = false, move = nil, moveTime = 0, speed = 0, phase = 0 }
end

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

-- Returns the pose and a joint stiffness multiplier.
function FighterPoser.Compute(state: State, dt: number): (Pose, number, boolean)
	local pose: Pose = {}
	local base = if state.guarding then state.style.guard else state.style.stance
	for joint, v in base do
		pose[joint] = v
	end
	-- legs: rest stance plus a walk cycle scaled by speed
	local k = math.clamp(state.speed / 16, 0, 1.3)
	state.phase += dt * (4 + state.speed * 0.45)
	local s = math.sin(state.phase)
	local c = math.cos(state.phase)
	local rest = Styles.LegRest
	pose.RightHip = rest.RightHip + Vector3.new(s * 32 * k, 0, 0)
	pose.LeftHip = rest.LeftHip + Vector3.new(-s * 32 * k, 0, 0)
	pose.RightKnee = rest.RightKnee + Vector3.new(-math.max(0, c) * 45 * k, 0, 0)
	pose.LeftKnee = rest.LeftKnee + Vector3.new(-math.max(0, -c) * 45 * k, 0, 0)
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
	if move then
		local mp, st, active = MoveRunner.Sample(move, state.moveTime)
		for joint, v in mp do
			pose[joint] = v
		end
		strength = st
		live = active
	end
	return pose, strength, live
end

return FighterPoser

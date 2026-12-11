--!strict
-- Samples a Move at a time t. Used by the procedural fighter driver, the server bots, the move
-- editor preview and the server validators, so every move plays the same way everywhere.

local Types = require(script.Parent.Types)

type Move = Types.Move
type Keyframe = Types.Keyframe
type Pose = Types.Pose

local MoveRunner = {}

local EASES: { [string]: (number) -> number } = {
	Linear = function(a)
		return a
	end,
	Sine = function(a)
		return -(math.cos(math.pi * a) - 1) / 2
	end,
	Quad = function(a)
		if a < 0.5 then
			return 2 * a * a
		end
		return 1 - ((-2 * a + 2) ^ 2) / 2
	end,
	Back = function(a)
		local c1 = 1.70158
		local c3 = c1 + 1
		return 1 + c3 * (a - 1) ^ 3 + c1 * (a - 1) ^ 2
	end,
}
MoveRunner.Eases = { "Linear", "Sine", "Quad", "Back" }

function MoveRunner.Ease(name: string?, a: number): number
	local f = EASES[name or "Sine"] or EASES.Sine
	return f(math.clamp(a, 0, 1))
end

function MoveRunner.Duration(move: Move): number
	local kfs = move.keyframes
	return kfs[#kfs].t
end

-- Returns list of {start, finish} live windows. A keyframe flagged `active` makes the
-- segment from it to the next keyframe live.
function MoveRunner.ActiveWindows(move: Move): { { number } }
	local out = {}
	local kfs = move.keyframes
	for i = 1, #kfs - 1 do
		if kfs[i].active then
			local last = out[#out]
			if last and math.abs(last[2] - kfs[i].t) < 1e-6 then
				last[2] = kfs[i + 1].t
			else
				table.insert(out, { kfs[i].t, kfs[i + 1].t })
			end
		end
	end
	return out
end

function MoveRunner.ActiveTime(move: Move): number
	local total = 0
	for _, w in MoveRunner.ActiveWindows(move) do
		total += w[2] - w[1]
	end
	return total
end

function MoveRunner.FirstActive(move: Move): number?
	local w = MoveRunner.ActiveWindows(move)[1]
	return w and w[1]
end

function MoveRunner.LastActiveEnd(move: Move): number?
	local ws = MoveRunner.ActiveWindows(move)
	local w = ws[#ws]
	return w and w[2]
end

function MoveRunner.IsActiveAt(move: Move, t: number): boolean
	for _, w in MoveRunner.ActiveWindows(move) do
		if t >= w[1] and t <= w[2] then
			return true
		end
	end
	return false
end

-- Value of a joint at keyframe i, carrying the nearest defined value when a keyframe omits it.
local function jointAt(kfs: { Keyframe }, i: number, joint: string): Vector3?
	local v = kfs[i].pose[joint]
	if v then
		return v
	end
	for j = i - 1, 1, -1 do
		local p = kfs[j].pose[joint]
		if p then
			return p
		end
	end
	for j = i + 1, #kfs do
		local p = kfs[j].pose[joint]
		if p then
			return p
		end
	end
	return nil
end

function MoveRunner.Joints(move: Move): { string }
	local seen: { [string]: boolean } = {}
	local out = {}
	for _, kf in move.keyframes do
		for joint in kf.pose do
			if not seen[joint] then
				seen[joint] = true
				table.insert(out, joint)
			end
		end
	end
	return out
end

-- Returns pose (only joints the move defines), stiffness 0..1, and whether the strike is live.
function MoveRunner.Sample(move: Move, t: number): (Pose, number, boolean)
	local kfs = move.keyframes
	local n = #kfs
	local pose: Pose = {}
	if n == 0 then
		return pose, 1, false
	end
	if t <= kfs[1].t then
		for _, joint in MoveRunner.Joints(move) do
			pose[joint] = jointAt(kfs, 1, joint) :: Vector3
		end
		return pose, kfs[1].strength or 1, false
	end
	if t >= kfs[n].t then
		for _, joint in MoveRunner.Joints(move) do
			pose[joint] = jointAt(kfs, n, joint) :: Vector3
		end
		return pose, kfs[n].strength or 1, false
	end
	local i = 1
	while i < n and kfs[i + 1].t < t do
		i += 1
	end
	local a, b = kfs[i], kfs[i + 1]
	local span = math.max(b.t - a.t, 1e-4)
	local alpha = MoveRunner.Ease(a.ease, (t - a.t) / span)
	for _, joint in MoveRunner.Joints(move) do
		local va = jointAt(kfs, i, joint) :: Vector3
		local vb = jointAt(kfs, i + 1, joint) :: Vector3
		pose[joint] = va:Lerp(vb, alpha)
	end
	local sa, sb = a.strength or 1, b.strength or 1
	return pose, sa + (sb - sa) * alpha, a.active == true
end

return MoveRunner

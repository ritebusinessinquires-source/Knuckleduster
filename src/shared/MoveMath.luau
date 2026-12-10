--!strict
-- Approximate forward kinematics of the striking limb on a standard R15 body. Used to
-- estimate a move's peak striker speed, reach and power budget (speed x reach x active time)
-- without running physics, so the server can validate moves and cap hit-claim speeds.

local Types = require(script.Parent.Types)
local MoveRunner = require(script.Parent.MoveRunner)
local Config = require(script.Parent.Config)

type Move = Types.Move
type Pose = Types.Pose

local MoveMath = {}

type M3 = { number }

local function rx(d: number): M3
	local r = math.rad(d)
	local c, s = math.cos(r), math.sin(r)
	return { 1, 0, 0, 0, c, -s, 0, s, c }
end
local function ry(d: number): M3
	local r = math.rad(d)
	local c, s = math.cos(r), math.sin(r)
	return { c, 0, s, 0, 1, 0, -s, 0, c }
end
local function rz(d: number): M3
	local r = math.rad(d)
	local c, s = math.cos(r), math.sin(r)
	return { c, -s, 0, s, c, 0, 0, 0, 1 }
end
local function mm(a: M3, b: M3): M3
	local o = table.create(9, 0)
	for i = 0, 2 do
		for j = 0, 2 do
			local s = 0
			for k = 0, 2 do
				s += a[i * 3 + k + 1] * b[k * 3 + j + 1]
			end
			o[i * 3 + j + 1] = s
		end
	end
	return o
end
local function mv(m: M3, x: number, y: number, z: number): (number, number, number)
	return m[1] * x + m[2] * y + m[3] * z, m[4] * x + m[5] * y + m[6] * z, m[7] * x + m[8] * y + m[9] * z
end

-- Same composition as CFrame.fromEulerAnglesXYZ (Rx * Ry * Rz)
local function euler(v: Vector3?): M3
	if not v then
		return { 1, 0, 0, 0, 1, 0, 0, 0, 1 }
	end
	return mm(mm(rx(v.X), ry(v.Y)), rz(v.Z))
end
MoveMath.Euler = euler

type Chain = { root: string, mid: string, pivot: { number }, upper: number, lower: number }

local CHAINS: { [string]: Chain } = {
	Right = { root = "RightShoulder", mid = "RightElbow", pivot = { 1.0, 0.55, 0 }, upper = 1.15, lower = 1.4 },
	Left = { root = "LeftShoulder", mid = "LeftElbow", pivot = { -1.0, 0.55, 0 }, upper = 1.15, lower = 1.4 },
	Kick = { root = "RightHip", mid = "RightKnee", pivot = { 0.5, -1.2, 0 }, upper = 1.5, lower = 1.7 },
}

-- Striker position in torso space (x right, y up, -z forward)
function MoveMath.StrikerPosition(move: Move, pose: Pose): (number, number, number)
	if move.striker == "Head" then
		return 0, 1.4, -0.3
	elseif move.striker == "Torso" then
		return 0, 0, -0.7
	end
	local chain = CHAINS[move.hand] or CHAINS.Right
	local r1 = euler(pose[chain.root])
	local r2 = euler(pose[chain.mid])
	local lx, ly, lz = mv(r2, 0, -chain.lower, 0)
	local ux, uy, uz = mv(r1, lx, ly - chain.upper, lz)
	return chain.pivot[1] + ux, chain.pivot[2] + uy, chain.pivot[3] + uz
end

export type Stats = {
	duration: number,
	activeTime: number,
	firstActive: number?,
	peakSpeed: number, -- studs/s during live windows (limb speed + |lunge|)
	reach: number, -- studs from torso centre, including lunge travel
	budget: number,
	staminaCost: number,
}

local STEP = 1 / 60

function MoveMath.Analyze(move: Move): Stats
	local duration = MoveRunner.Duration(move)
	local activeTime = MoveRunner.ActiveTime(move)
	local lunge = move.lunge or 0
	local peak = 0
	local reach = 0
	local px, py, pz
	local t = 0
	while t <= duration + 1e-6 do
		local pose, _, live = MoveRunner.Sample(move, t)
		local x, y, z = MoveMath.StrikerPosition(move, pose)
		if live then
			if px then
				local dx, dy, dz = x - px, y - py, z - pz
				local speed = math.sqrt(dx * dx + dy * dy + dz * dz) / STEP
				if speed > peak then
					peak = speed
				end
			end
			local horiz = math.sqrt(x * x + z * z)
			if horiz > reach then
				reach = horiz
			end
		end
		px, py, pz = x, y, z
		t += STEP
	end
	peak += math.abs(lunge)
	if lunge > 0 then
		reach += lunge * 0.15
	end
	-- a move with no live frames can't hit anything
	if activeTime <= 0 then
		peak, reach = 0, 0
	end
	local budget = peak * reach * activeTime
	return {
		duration = duration,
		activeTime = activeTime,
		firstActive = MoveRunner.FirstActive(move),
		peakSpeed = peak,
		reach = reach,
		budget = budget,
		staminaCost = Config.MoveStaminaBase + budget * Config.MoveStaminaPerBudget,
	}
end

return MoveMath

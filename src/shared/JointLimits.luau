--!strict
-- Posable R15 joints and their legal angle ranges (degrees, Euler XYZ as used by
-- CFrame.fromEulerAnglesXYZ). Left-side ranges are the right side mirrored (Y and Z negated).
--
-- Conventions (R15, rest pose = arms and legs hanging straight down):
--   Shoulder/Hip  +X swings the limb forward, +Z (right side) raises it outward.
--   Elbow         +X bends the forearm forward/up.
--   Knee          -X bends the shin backward.

local JointLimits = {}

export type Range = { min: Vector3, max: Vector3 }

JointLimits.Joints = {
	"RightShoulder",
	"RightElbow",
	"LeftShoulder",
	"LeftElbow",
	"RightHip",
	"RightKnee",
	"LeftHip",
	"LeftKnee",
}

-- joint -> { part0 (parent), part1 (child) } in the R15 rig
JointLimits.Parts = {
	RightShoulder = { "UpperTorso", "RightUpperArm" },
	RightElbow = { "RightUpperArm", "RightLowerArm" },
	LeftShoulder = { "UpperTorso", "LeftUpperArm" },
	LeftElbow = { "LeftUpperArm", "LeftLowerArm" },
	RightHip = { "LowerTorso", "RightUpperLeg" },
	RightKnee = { "RightUpperLeg", "RightLowerLeg" },
	LeftHip = { "LowerTorso", "LeftUpperLeg" },
	LeftKnee = { "LeftUpperLeg", "LeftLowerLeg" },
} :: { [string]: { string } }

JointLimits.Mirror = {
	RightShoulder = "LeftShoulder",
	LeftShoulder = "RightShoulder",
	RightElbow = "LeftElbow",
	LeftElbow = "RightElbow",
	RightHip = "LeftHip",
	LeftHip = "RightHip",
	RightKnee = "LeftKnee",
	LeftKnee = "RightKnee",
} :: { [string]: string }

local function right(minX, minY, minZ, maxX, maxY, maxZ): Range
	return { min = Vector3.new(minX, minY, minZ), max = Vector3.new(maxX, maxY, maxZ) }
end

local function left(r: Range): Range
	return {
		min = Vector3.new(r.min.X, -r.max.Y, -r.max.Z),
		max = Vector3.new(r.max.X, -r.min.Y, -r.min.Z),
	}
end

local shoulder = right(-70, -100, -80, 180, 120, 180) -- -Z: across the body (hooks)
local elbow = right(0, -15, -15, 150, 15, 15)
local hip = right(-50, -60, -35, 125, 90, 95)
local knee = right(-150, -15, -15, 0, 15, 15)

JointLimits.Ranges = {
	RightShoulder = shoulder,
	LeftShoulder = left(shoulder),
	RightElbow = elbow,
	LeftElbow = left(elbow),
	RightHip = hip,
	LeftHip = left(hip),
	RightKnee = knee,
	LeftKnee = left(knee),
} :: { [string]: Range }

local function clampNum(v: number, a: number, b: number): number
	if v ~= v then
		return 0 -- NaN
	end
	return math.clamp(v, a, b)
end

function JointLimits.IsJoint(name: string): boolean
	return JointLimits.Ranges[name] ~= nil
end

function JointLimits.Clamp(joint: string, angles: Vector3): Vector3
	local r = JointLimits.Ranges[joint]
	if not r then
		return Vector3.new(0, 0, 0)
	end
	return Vector3.new(
		clampNum(angles.X, r.min.X, r.max.X),
		clampNum(angles.Y, r.min.Y, r.max.Y),
		clampNum(angles.Z, r.min.Z, r.max.Z)
	)
end

function JointLimits.MirrorAngles(angles: Vector3): Vector3
	return Vector3.new(angles.X, -angles.Y, -angles.Z)
end

return JointLimits

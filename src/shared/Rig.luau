--!strict
-- Procedural rig driver. Fighters are built by Body.luau with our own Motor6Ds; every joint
-- is animated by writing Motor6D.Transform each frame (stance, walk cycle, moves, held hands,
-- knockdown falls and get-ups). There is no physics ragdoll.
--
-- Transforms don't replicate, so every machine poses the fighters it sees: your client poses
-- you, each client poses everyone else from replicated attributes (FighterAnimator), and the
-- server poses its own copies so hit validation sees the same limbs.

local JointLimits = require(script.Parent.JointLimits)
local Types = require(script.Parent.Types)

type Pose = Types.Pose

local Rig = {}

local SMOOTH_RATE = 30 -- 1/s: how fast joints chase their target at full strength

-- Procedural extras (not editable in moves): joint -> child part that holds the Motor6D
local EXTRA = { Waist = "UpperTorso", Neck = "Head" }
local EXTRA_LIMIT = 70 -- degrees, any axis

export type Joint = {
	name: string,
	motor: Motor6D,
	current: Vector3, -- degrees
}

export type Driver = {
	character: Model,
	humanoid: Humanoid,
	joints: { [string]: Joint },
	rootJoint: Motor6D?,
	strength: number,
	lieDrop: number, -- body drop that lays the torso on the floor (FighterPoser state.lieDrop)
	SetPose: (self: Driver, pose: Pose, body: CFrame?) -> (),
	SetStrength: (self: Driver, mult: number) -> (),
	Maintain: (self: Driver) -> (),
	PartSpeed: (self: Driver, part: BasePart) -> number,
	JointCount: (self: Driver) -> number,
}

local function childMotor(character: Model, partName: string, joint: string): Motor6D?
	local child = character:FindFirstChild(partName)
	local m = child and child:FindFirstChild(joint)
	if m and m:IsA("Motor6D") then
		return m
	end
	return nil
end

local function findMotor(character: Model, joint: string): Motor6D?
	local parts = JointLimits.Parts[joint]
	if parts then
		return childMotor(character, parts[2], joint)
	end
	local extra = EXTRA[joint]
	return if extra then childMotor(character, extra, joint) else nil
end

-- Server only. Safe to call twice.
function Rig.Build(character: Model)
	if character:GetAttribute("KD_Rig") then
		return
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if not humanoid then
		warn("[Knuckledust] Rig.Build needs a Humanoid", character:GetFullName())
		return
	end
	humanoid.RequiresNeck = false
	humanoid.BreakJointsOnDeath = false
	humanoid.AutomaticScalingEnabled = false
	local animator = humanoid:FindFirstChildOfClass("Animator")
	if animator then
		animator:Destroy() -- no animation tracks; it would only overwrite our transforms
	end
	local found = 0
	for _, joint in JointLimits.Joints do
		if findMotor(character, joint) then
			found += 1
		end
	end
	if found < #JointLimits.Joints then
		warn(`[Knuckledust] only {found}/{#JointLimits.Joints} posable joints on`, character:GetFullName())
	end
	character:SetAttribute("KD_Joints", found)
	character:SetAttribute("KD_Rig", true)
end

local function getJoints(character: Model): { [string]: Joint }
	local joints: { [string]: Joint } = {}
	for _, joint in JointLimits.Joints do
		local m = findMotor(character, joint)
		if m then
			joints[joint] = { name = joint, motor = m, current = Vector3.zero }
		end
	end
	for joint in EXTRA do
		local m = findMotor(character, joint)
		if m then
			joints[joint] = { name = joint, motor = m, current = Vector3.zero }
		end
	end
	return joints
end

local function countPosable(joints: { [string]: Joint }): number
	local n = 0
	for name in joints do
		if JointLimits.IsJoint(name) then
			n += 1
		end
	end
	return n
end

local function clampExtra(v: Vector3): Vector3
	return Vector3.new(
		math.clamp(v.X, -EXTRA_LIMIT, EXTRA_LIMIT),
		math.clamp(v.Y, -EXTRA_LIMIT, EXTRA_LIMIT),
		math.clamp(v.Z, -EXTRA_LIMIT, EXTRA_LIMIT)
	)
end

local function makeDriver(character: Model, humanoid: Humanoid): Driver
	local driver = {
		character = character,
		humanoid = humanoid,
		joints = getJoints(character),
		rootJoint = childMotor(character, "LowerTorso", "Root"),
		strength = 1,
		lieDrop = 1.65,
	} :: any
	-- turned 90 degrees about the Root joint, the torso's back should rest on the floor
	local rootPart = character:FindFirstChild("HumanoidRootPart")
	local lower = character:FindFirstChild("LowerTorso")
	local rj = driver.rootJoint :: Motor6D?
	if rootPart and rootPart:IsA("BasePart") and lower and lower:IsA("BasePart") and rj then
		local pivotHeight = humanoid.HipHeight + rootPart.Size.Y / 2 + rj.C0.Y
		driver.lieDrop = math.max(0, pivotHeight - lower.Size.Z / 2 - 0.05)
	end

	local lastPose = os.clock()
	function driver.SetPose(self: Driver, pose: Pose, body: CFrame?)
		local t = os.clock()
		local dt = math.clamp(t - lastPose, 0, 0.1)
		lastPose = t
		local alpha = 1 - math.exp(-SMOOTH_RATE * math.max(0.15, self.strength) * dt)
		for name, j in self.joints do
			local target = pose[name]
			if target then
				target = if JointLimits.IsJoint(name) then JointLimits.Clamp(name, target) else clampExtra(target)
			else
				target = Vector3.zero
			end
			j.current = j.current:Lerp(target, alpha)
			local a = j.current
			j.motor.Transform = CFrame.fromEulerAnglesXYZ(math.rad(a.X), math.rad(a.Y), math.rad(a.Z))
		end
		local rj = self.rootJoint
		if rj then
			rj.Transform = body or CFrame.identity
		end
	end

	-- 1 = normal; lower = limbs lag behind their targets (tired, just got hit)
	function driver.SetStrength(self: Driver, mult: number)
		self.strength = math.clamp(mult, 0.05, 3)
	end

	-- Re-finds joints if the character's parts were replaced.
	function driver.Maintain(self: Driver)
		local stale = false
		for _, j in self.joints do
			if not j.motor.Parent then
				stale = true
				break
			end
		end
		if stale or countPosable(self.joints) < #JointLimits.Joints then
			self.joints = getJoints(self.character)
			self.rootJoint = childMotor(self.character, "LowerTorso", "Root")
		end
	end

	-- Speed of a part from its movement since the last call (procedural limbs have no physics
	-- velocity of their own beyond the body's).
	local tracked: { [BasePart]: { pos: Vector3, t: number } } = {}
	function driver.PartSpeed(_self: Driver, part: BasePart): number
		local t = os.clock()
		local pos = part.Position
		local prev = tracked[part]
		tracked[part] = { pos = pos, t = t }
		if not prev or t - prev.t <= 1e-4 or t - prev.t > 0.2 then
			return part.AssemblyLinearVelocity.Magnitude
		end
		return (pos - prev.pos).Magnitude / (t - prev.t)
	end

	function driver.JointCount(self: Driver): number
		return countPosable(self.joints)
	end

	return driver :: Driver
end

-- Waits (up to `timeout`) for the server-built rig to replicate, then returns a driver.
function Rig.Driver(character: Model, timeout: number?): Driver?
	local deadline = os.clock() + (timeout or 10)
	while not character:GetAttribute("KD_Rig") do
		if os.clock() > deadline or not character.Parent then
			return nil
		end
		task.wait(0.1)
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if not humanoid then
		return nil
	end
	while countPosable(getJoints(character)) < #JointLimits.Joints and os.clock() < deadline do
		task.wait(0.1)
	end
	return makeDriver(character, humanoid)
end

-- Non-yielding: a driver for a fighter whose rig is already here, else nil.
function Rig.TryDriver(character: Model): Driver?
	if not character:GetAttribute("KD_Rig") then
		return nil
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if not humanoid then
		return nil
	end
	local d = makeDriver(character, humanoid)
	return if countPosable(d.joints) > 0 then d else nil
end

return Rig

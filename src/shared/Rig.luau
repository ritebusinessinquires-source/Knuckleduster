--!strict
-- Fighter rig (active ragdoll).
--
-- Roblox R15 characters come with one of two joint types: legacy Motor6Ds, or (Avatar Joint
-- Upgrade, the default for characters built from a HumanoidDescription) AnimationConstraints.
-- Both expose `Transform`, the rotation the joint drives toward; this module handles either.
--
--   * Arms (shoulders, elbows) are PHYSICAL: AnimationConstraints run with IsKinematic = false,
--     so they chase the pose with limited torque, get blocked by what they hit and swing with
--     momentum. (Motor6D rigs, which can't do that, fall back to kinematic arms.)
--   * Legs (hips, knees) stay kinematic so the Humanoid can walk reliably.
--   * Knockdown = full ragdoll: the posable joints switch off and BallSocketConstraints with
--     angle limits hold the limbs. The server toggles this from the Downed attribute.
--
-- Transforms don't replicate, so every machine poses the fighters it can see; physical limbs
-- replicate from their physics owner like any other part.

local JointLimits = require(script.Parent.JointLimits)
local Types = require(script.Parent.Types)

type Pose = Types.Pose

local Rig = {}

local LIMB_DENSITY = 0.45
local SMOOTH_RATE = 28 -- 1/s, kinematic joints chasing their target at full strength
local ARM_STRENGTH = 0.32 -- AnimationConstraint.AngularStrength (x 60 Hz) at full strength
local ARM_TORQUE = 2.5e5
local PHYSICAL = { RightShoulder = true, RightElbow = true, LeftShoulder = true, LeftElbow = true }

export type Joint = {
	name: string,
	inst: Instance, -- Motor6D or AnimationConstraint
	physical: boolean,
	part0: BasePart,
	part1: BasePart,
	c0: CFrame,
	c1: CFrame,
	socket: BallSocketConstraint?,
	current: Vector3, -- degrees
}

export type Driver = {
	character: Model,
	humanoid: Humanoid,
	joints: { [string]: Joint },
	limbs: { BasePart },
	strength: number,
	ragdolled: boolean,
	SetPose: (self: Driver, pose: Pose) -> (),
	SetStrength: (self: Driver, mult: number) -> (),
	SetRagdoll: (self: Driver, on: boolean) -> (),
	Maintain: (self: Driver) -> (),
	PartSpeed: (self: Driver, part: BasePart) -> number,
	JointCount: (self: Driver) -> number,
}

local function isLimb(name: string): boolean
	return string.find(name, "Arm") ~= nil or string.find(name, "Leg") ~= nil or string.find(name, "Hand") ~= nil or string.find(name, "Foot") ~= nil
end

-- Parts and offsets of any joint instance (Motor6D, AnimationConstraint).
function Rig.JointInfo(inst: Instance): (BasePart?, BasePart?, CFrame, CFrame)
	if inst:IsA("JointInstance") then
		local j = inst :: any
		return j.Part0, j.Part1, j.C0, j.C1
	elseif inst:IsA("AnimationConstraint") then
		local a0, a1 = inst.Attachment0, inst.Attachment1
		if a0 and a1 and a0.Parent and a1.Parent and a0.Parent:IsA("BasePart") and a1.Parent:IsA("BasePart") then
			return a0.Parent :: BasePart, a1.Parent :: BasePart, a0.CFrame, a1.CFrame
		end
	end
	return nil, nil, CFrame.identity, CFrame.identity
end

-- The joint instance named `joint` (prefers the expected child part, then searches).
local function findJoint(character: Model, joint: string): Instance?
	local parts = JointLimits.Parts[joint]
	local child = character:FindFirstChild(parts[2])
	local best: Instance? = nil
	if child then
		for _, c in child:GetChildren() do
			if c.Name == joint and (c:IsA("AnimationConstraint") or c:IsA("Motor6D")) then
				best = c
				if c:IsA("AnimationConstraint") then
					return c
				end
			end
		end
	end
	if best then
		return best
	end
	for _, d in character:GetDescendants() do
		if d.Name == joint and (d:IsA("AnimationConstraint") or d:IsA("Motor6D")) then
			return d
		end
	end
	return nil
end
Rig.FindJoint = findJoint

local function setEnabled(inst: Instance, on: boolean)
	(inst :: any).Enabled = on
end

local function setTransform(inst: Instance, cf: CFrame)
	(inst :: any).Transform = cf
end

-- Ragdoll on/off for a whole character. Idempotent; safe on any machine. The server's call
-- replicates; the physics owner also calls it for instant feel.
function Rig.ApplyRagdoll(character: Model, on: boolean)
	for _, joint in JointLimits.Joints do
		local inst = findJoint(character, joint)
		if inst then
			setEnabled(inst, not on)
			if not on then
				setTransform(inst, CFrame.identity)
			end
			local _, part1 = Rig.JointInfo(inst)
			local socket = part1 and part1:FindFirstChild(`KD_{joint}_Socket`)
			if socket and socket:IsA("BallSocketConstraint") then
				socket.Enabled = on
			end
		end
	end
	for _, d in character:GetChildren() do
		if d:IsA("BasePart") and isLimb(d.Name) then
			d.CanCollide = on
		end
	end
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
		local inst = findJoint(character, joint)
		if not inst then
			warn("[Knuckledust] joint not found:", joint, character:GetFullName())
			continue
		end
		local part0, part1, c0, c1 = Rig.JointInfo(inst)
		if not part0 or not part1 then
			continue
		end
		found += 1
		local a0: Attachment, a1: Attachment
		if inst:IsA("AnimationConstraint") then
			a0, a1 = inst.Attachment0 :: Attachment, inst.Attachment1 :: Attachment
			if PHYSICAL[joint] then
				inst.IsKinematic = false
				inst.MaxTorque = ARM_TORQUE
				inst.MaxForce = 1e6
				inst.AngularStrength = ARM_STRENGTH
				inst.AngularDamping = 0.8
				inst.LinearStrength = 1
				inst.LinearDamping = 1
			else
				inst.IsKinematic = true
			end
		else
			a0 = Instance.new("Attachment")
			a0.Name = `KD_{joint}_P`
			a0.CFrame = c0
			a0.Parent = part0
			a1 = Instance.new("Attachment")
			a1.Name = `KD_{joint}_C`
			a1.CFrame = c1
			a1.Parent = part1
		end
		local socket = Instance.new("BallSocketConstraint")
		socket.Name = `KD_{joint}_Socket`
		socket.Attachment0 = a0
		socket.Attachment1 = a1
		socket.LimitsEnabled = true
		socket.UpperAngle = 100
		socket.TwistLimitsEnabled = true
		socket.TwistLowerAngle = -60
		socket.TwistUpperAngle = 60
		socket.Enabled = false
		socket.Parent = part1

		local nc = Instance.new("NoCollisionConstraint")
		nc.Name = `KD_{joint}_NoCollide`
		nc.Part0 = part0
		nc.Part1 = part1
		nc.Parent = part1
	end
	if found < #JointLimits.Joints then
		warn(`[Knuckledust] only {found}/{#JointLimits.Joints} posable joints found on`, character:GetFullName())
	end
	for _, d in character:GetDescendants() do
		if d:IsA("BasePart") and d.Name ~= "HumanoidRootPart" and isLimb(d.Name) then
			d.CanCollide = false
			d.CustomPhysicalProperties = PhysicalProperties.new(LIMB_DENSITY, 0.6, 0.2)
		end
	end
	character:GetAttributeChangedSignal("Downed"):Connect(function()
		Rig.ApplyRagdoll(character, character:GetAttribute("Downed") == true)
	end)
	character:SetAttribute("KD_Rig", true)
	character:SetAttribute("KD_Joints", found)
end

local function getJoints(character: Model): { [string]: Joint }
	local joints: { [string]: Joint } = {}
	for _, joint in JointLimits.Joints do
		local inst = findJoint(character, joint)
		if not inst then
			continue
		end
		local part0, part1, c0, c1 = Rig.JointInfo(inst)
		if not part0 or not part1 then
			continue
		end
		local socket = part1:FindFirstChild(`KD_{joint}_Socket`)
		joints[joint] = {
			name = joint,
			inst = inst,
			physical = inst:IsA("AnimationConstraint") and (inst :: AnimationConstraint).IsKinematic == false,
			part0 = part0,
			part1 = part1,
			c0 = c0,
			c1 = c1,
			socket = if socket and socket:IsA("BallSocketConstraint") then socket else nil,
			current = Vector3.zero,
		}
	end
	return joints
end

local LIMB_NAMES = {
	"LeftUpperArm",
	"LeftLowerArm",
	"LeftHand",
	"RightUpperArm",
	"RightLowerArm",
	"RightHand",
	"LeftUpperLeg",
	"LeftLowerLeg",
	"LeftFoot",
	"RightUpperLeg",
	"RightLowerLeg",
	"RightFoot",
}
Rig.LimbNames = LIMB_NAMES

local function countJoints(joints: { [string]: Joint }): number
	local n = 0
	for _ in joints do
		n += 1
	end
	return n
end

local function makeDriver(character: Model, humanoid: Humanoid, joints: { [string]: Joint }): Driver
	local limbs = {}
	for _, name in LIMB_NAMES do
		local p = character:FindFirstChild(name)
		if p and p:IsA("BasePart") then
			table.insert(limbs, p)
		end
	end

	local driver = {
		character = character,
		humanoid = humanoid,
		joints = joints,
		limbs = limbs,
		strength = 1,
		ragdolled = false,
	} :: any

	local lastPose = os.clock()
	function driver.SetPose(self: Driver, pose: Pose)
		local t = os.clock()
		local dt = math.clamp(t - lastPose, 0, 0.1)
		lastPose = t
		if self.ragdolled then
			return
		end
		local alpha = 1 - math.exp(-SMOOTH_RATE * math.max(0.15, self.strength) * dt)
		for name, j in self.joints do
			local target = pose[name]
			if target then
				target = JointLimits.Clamp(name, target)
				-- physical joints get their lag from physics; kinematic ones are smoothed here
				j.current = if j.physical then target else j.current:Lerp(target, alpha)
			end
			local a = j.current
			setTransform(j.inst, CFrame.fromEulerAnglesXYZ(math.rad(a.X), math.rad(a.Y), math.rad(a.Z)))
		end
	end

	-- 1 = normal; lower = weaker arms / laggier legs (tired, just got hit)
	local appliedStrength = -1
	function driver.SetStrength(self: Driver, mult: number)
		self.strength = math.clamp(mult, 0.05, 2)
		if math.abs(self.strength - appliedStrength) < 0.04 then
			return
		end
		appliedStrength = self.strength
		for _, j in self.joints do
			if j.physical then
				local ac = j.inst :: AnimationConstraint
				ac.AngularStrength = ARM_STRENGTH * self.strength
				ac.MaxTorque = ARM_TORQUE * math.max(0.2, self.strength)
			end
		end
	end

	function driver.SetRagdoll(self: Driver, on: boolean)
		if self.ragdolled == on then
			return
		end
		self.ragdolled = on
		Rig.ApplyRagdoll(self.character, on)
		for _, j in self.joints do
			j.current = Vector3.zero
		end
	end

	-- Re-finds joints if the rig changed, and keeps joints in the right on/off state.
	function driver.Maintain(self: Driver)
		local stale = false
		for _, j in self.joints do
			if not j.inst.Parent then
				stale = true
				break
			end
			if (j.inst :: any).Enabled == self.ragdolled then
				setEnabled(j.inst, not self.ragdolled)
			end
		end
		if stale or countJoints(self.joints) < #JointLimits.Joints then
			self.joints = getJoints(self.character)
		end
	end

	-- Speed of a part from its movement since the last call.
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
		return countJoints(self.joints)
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
	local joints = getJoints(character)
	while countJoints(joints) < #JointLimits.Joints and os.clock() < deadline do
		task.wait(0.1)
		joints = getJoints(character)
	end
	return makeDriver(character, humanoid, joints)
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
	local joints = getJoints(character)
	if countJoints(joints) == 0 then
		return nil
	end
	return makeDriver(character, humanoid, joints)
end

return Rig

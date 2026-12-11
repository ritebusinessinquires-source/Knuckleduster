--!strict
-- Fighter rig. The posable R15 joints (shoulders, elbows, hips, knees) are driven by writing
-- Motor6D.Transform every frame, which is how Roblox itself animates characters: it is exact,
-- needs no network ownership tricks and cannot be undone by the Humanoid. Transforms do not
-- replicate, so every machine poses every fighter itself from replicated state (see
-- FighterPoser / client FighterAnimator / server CombatService).
-- Knockdowns switch the same joints to BallSocketConstraints (a real ragdoll) by disabling
-- the motors; the server does that from the Downed attribute so every machine agrees.

local JointLimits = require(script.Parent.JointLimits)
local Types = require(script.Parent.Types)

type Pose = Types.Pose

local Rig = {}

local LIMB_DENSITY = 0.45
local SMOOTH_RATE = 28 -- 1/s: how fast joints chase their target at full strength

export type Joint = {
	name: string,
	motor: Motor6D,
	socket: BallSocketConstraint?,
	current: Vector3, -- degrees, what Transform shows now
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
}

local function findMotor(character: Model, joint: string): Motor6D?
	local parts = JointLimits.Parts[joint]
	local child = character:FindFirstChild(parts[2])
	if not child then
		return nil
	end
	local m = child:FindFirstChild(joint)
	if m and m:IsA("Motor6D") then
		return m
	end
	return nil
end

local function isLimb(name: string): boolean
	return string.find(name, "Arm") ~= nil or string.find(name, "Leg") ~= nil or string.find(name, "Hand") ~= nil or string.find(name, "Foot") ~= nil
end

-- Ragdoll on/off for a whole character (motors, sockets, limb collisions). Idempotent; safe on
-- any machine. The server's call replicates; the physics owner also calls it for instant feel.
function Rig.ApplyRagdoll(character: Model, on: boolean)
	for _, joint in JointLimits.Joints do
		local motor = findMotor(character, joint)
		if motor then
			motor.Enabled = not on
			if not on then
				motor.Transform = CFrame.identity
			end
			local part1 = motor.Part1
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
	if not humanoid or humanoid.RigType ~= Enum.HumanoidRigType.R15 then
		warn("[Knuckledust] Rig.Build needs an R15 humanoid", character:GetFullName())
		return
	end
	humanoid.RequiresNeck = false
	humanoid.BreakJointsOnDeath = false
	-- automatic scaling rebuilds the rig's joints; scaling is already baked in
	humanoid.AutomaticScalingEnabled = false
	-- no animation tracks are used; the Animator would only fight our Transforms
	local animator = humanoid:FindFirstChildOfClass("Animator")
	if animator then
		animator:Destroy()
	end
	for _, joint in JointLimits.Joints do
		local motor = findMotor(character, joint)
		if not motor or not motor.Part0 or not motor.Part1 then
			continue
		end
		local part0 = motor.Part0 :: BasePart
		local part1 = motor.Part1 :: BasePart
		local a0 = Instance.new("Attachment")
		a0.Name = `KD_{joint}_P`
		a0.CFrame = motor.C0
		a0.Parent = part0
		local a1 = Instance.new("Attachment")
		a1.Name = `KD_{joint}_C`
		a1.CFrame = motor.C1
		a1.Parent = part1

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
end

local function getJoints(character: Model): { [string]: Joint }
	local joints: { [string]: Joint } = {}
	for _, joint in JointLimits.Joints do
		local motor = findMotor(character, joint)
		if motor and motor.Part1 then
			local socket = (motor.Part1 :: BasePart):FindFirstChild(`KD_{joint}_Socket`)
			joints[joint] = {
				name = joint,
				motor = motor,
				socket = if socket and socket:IsA("BallSocketConstraint") then socket else nil,
				current = Vector3.zero,
			}
		end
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
				j.current = j.current:Lerp(target, alpha)
			end
			local a = j.current
			j.motor.Transform = CFrame.fromEulerAnglesXYZ(math.rad(a.X), math.rad(a.Y), math.rad(a.Z))
		end
	end

	-- 1 = crisp, lower = limbs lag behind their targets (tired / just got hit)
	function driver.SetStrength(self: Driver, mult: number)
		self.strength = math.clamp(mult, 0.05, 2)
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

	-- Re-finds joints if the rig was rebuilt, and keeps motors in the right state.
	function driver.Maintain(self: Driver)
		local stale = false
		for _, j in self.joints do
			if not j.motor.Parent then
				stale = true
				break
			end
			if j.motor.Enabled == self.ragdolled then
				j.motor.Enabled = not self.ragdolled
			end
		end
		if stale or countJoints(self.joints) < #JointLimits.Joints then
			self.joints = getJoints(self.character)
		end
	end

	-- Speed of a part from its movement since the last call (Transform-driven limbs have no
	-- physics velocity of their own beyond the body's).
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

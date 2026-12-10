--!strict
-- Active ragdoll rig. The server converts the posable R15 joints (shoulders, elbows, hips,
-- knees) from Motor6Ds into BallSocketConstraints with an AlignOrientation pulling each limb
-- toward a target pose. Whoever owns the character's physics (the player's client, or the
-- server for bots) then drives the targets, so physics decides whether a strike lands.

local Config = require(script.Parent.Config)
local JointLimits = require(script.Parent.JointLimits)
local Types = require(script.Parent.Types)

type Pose = Types.Pose

local Rig = {}

local LIMB_DENSITY = 0.45

export type Joint = {
	name: string,
	motor: Motor6D,
	target: Attachment, -- on the parent part; its CFrame = C0 * pose rotation
	align: AlignOrientation,
	child: BasePart,
	c0: CFrame,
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
	-- Automatic scaling rebuilds the rig's Motor6Ds (re-enabled), which would freeze every
	-- limb in its rest pose and make moves invisible. Scaling is already baked in.
	humanoid.AutomaticScalingEnabled = false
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
		socket.Parent = part1

		local align = Instance.new("AlignOrientation")
		align.Name = `KD_{joint}_Align`
		align.Mode = Enum.OrientationAlignmentMode.TwoAttachment
		align.Attachment0 = a1
		align.Attachment1 = a0
		align.RigidityEnabled = false
		align.ReactionTorqueEnabled = false
		align.MaxTorque = Config.JointMaxTorque
		align.Responsiveness = Config.JointResponsiveness
		align.Parent = part1

		local nc = Instance.new("NoCollisionConstraint")
		nc.Name = `KD_{joint}_NoCollide`
		nc.Part0 = part0
		nc.Part1 = part1
		nc.Parent = part1

		motor.Enabled = false
		-- Anything that turns the motor back on (humanoid internals, scripts) loses.
		motor:GetPropertyChangedSignal("Enabled"):Connect(function()
			if motor.Enabled then
				motor.Enabled = false
			end
		end)
	end
	for _, d in character:GetDescendants() do
		if d:IsA("BasePart") and d.Name ~= "HumanoidRootPart" then
			local name = d.Name
			if string.find(name, "Arm") or string.find(name, "Leg") or string.find(name, "Hand") or string.find(name, "Foot") then
				d.CanCollide = false
				d.CustomPhysicalProperties = PhysicalProperties.new(LIMB_DENSITY, 0.6, 0.2)
			end
		end
	end
	character:SetAttribute("KD_Rig", true)
end

local function getJoints(character: Model): { [string]: Joint }
	local joints: { [string]: Joint } = {}
	for _, joint in JointLimits.Joints do
		local motor = findMotor(character, joint)
		if not motor or not motor.Part0 or not motor.Part1 then
			continue
		end
		local part0 = motor.Part0 :: BasePart
		local part1 = motor.Part1 :: BasePart
		local target = part0:FindFirstChild(`KD_{joint}_P`)
		local align = part1:FindFirstChild(`KD_{joint}_Align`)
		if target and align then
			joints[joint] = {
				name = joint,
				motor = motor,
				target = target :: Attachment,
				align = align :: AlignOrientation,
				child = part1,
				c0 = motor.C0,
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

-- Waits for the server-built rig to replicate, then returns a driver.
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
	while next(joints) == nil or (function()
		local n = 0
		for _ in joints do
			n += 1
		end
		return n < #JointLimits.Joints
	end)() do
		if os.clock() > deadline then
			break
		end
		task.wait(0.1)
		joints = getJoints(character)
	end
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

	local last: { [string]: Vector3 } = {}
	function driver.SetPose(self: Driver, pose: Pose)
		for name, j in self.joints do
			local angles = pose[name]
			if angles then
				angles = JointLimits.Clamp(name, angles)
				angles = Vector3.new(math.round(angles.X), math.round(angles.Y), math.round(angles.Z))
				if last[name] == angles then
					continue
				end
				last[name] = angles
				j.target.CFrame = j.c0
					* CFrame.fromEulerAnglesXYZ(math.rad(angles.X), math.rad(angles.Y), math.rad(angles.Z))
			end
		end
	end

	-- The physics owner simulates with its own copy of the joints: make sure the posable motors
	-- are off locally and the joint records still point at live instances.
	function driver.Maintain(self: Driver)
		local stale = false
		for _, j in self.joints do
			if not j.motor.Parent or not j.target.Parent or not j.align.Parent then
				stale = true
			elseif j.motor.Enabled then
				j.motor.Enabled = false
			end
		end
		if stale then
			self.joints = getJoints(self.character)
			table.clear(last)
		end
	end

	function driver.SetStrength(self: Driver, mult: number)
		if self.ragdolled or math.abs(mult - self.strength) < 0.04 then
			return
		end
		self.strength = mult
		local torque = Config.JointMaxTorque * mult
		local resp = math.clamp(Config.JointResponsiveness * (0.35 + 0.65 * mult), 5, 200)
		for _, j in self.joints do
			j.align.MaxTorque = torque
			j.align.Responsiveness = resp
		end
	end

	function driver.SetRagdoll(self: Driver, on: boolean)
		self.ragdolled = on
		for _, j in self.joints do
			j.align.MaxTorque = if on then Config.JointMaxTorque * 0.02 else Config.JointMaxTorque * self.strength
			j.align.Responsiveness = if on then 8 else Config.JointResponsiveness
		end
		for _, p in self.limbs do
			p.CanCollide = on
		end
	end

	driver:Maintain()
	return driver :: Driver
end

return Rig

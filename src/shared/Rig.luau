--!strict
-- Procedural animation on a physics body. Every fighter is an active ragdoll (Ragdoll.luau):
-- each limb is a physical part on a ball socket, and a muscle (AlignOrientation) per joint pulls
-- it toward the angle FighterPoser (and Balance's stepping legs) want. This driver turns poses
-- into muscle targets and pose strength into muscle torque, so stance, steps, moves, held hands
-- and get-ups all happen through physics: limbs have weight, lag, overshoot and get knocked
-- about by hits.
--
-- The machine that simulates a fighter drives its muscles (your client for you, the server for
-- bots); every part's position replicates from there, so nobody else poses anything. Knocked
-- down, nothing is posed: the body is limp.

local Body = require(script.Parent.Body)
local JointLimits = require(script.Parent.JointLimits)
local Ragdoll = require(script.Parent.Ragdoll)
local Types = require(script.Parent.Types)

type Pose = Types.Pose
type BodyInfo = Types.BodyInfo

local Rig = {}

local IS_SERVER = game:GetService("RunService"):IsServer()
local SERVER_RATE = 20 -- Hz: muscle target updates from the server (they replicate)
local SERVER_DEG = 1 -- degrees a server-driven target must move before it is resent

-- Procedural extras (not editable in moves)
local EXTRA_LIMIT = 70 -- degrees, any axis

export type Joint = {
	name: string,
	motor: Motor6D, -- disabled; holds C0 / C1
	muscle: Ragdoll.Muscle?,
	sent: Vector3?, -- last target written (degrees)
}

export type Driver = {
	character: Model,
	humanoid: Humanoid,
	joints: { [string]: Joint },
	strength: number,
	legTone: number, -- extra multiplier on the hips' and knees' muscles (loose legs in the air)
	armTone: { [string]: number }, -- per side ("Left"/"Right"): the shoulder's and elbow's muscles (an arm someone holds)
	limbTone: { [string]: number }, -- per limb ("LeftArm", "RightLeg", ...): a hurt limb's muscles (shared/Injury)
	simulate: boolean,
	info: BodyInfo, -- measurements for FighterPoser and Balance (lying depth, arms, legs)
	SetPose: (self: Driver, pose: Pose) -> (),
	Reset: (self: Driver) -> (),
	SetStrength: (self: Driver, mult: number) -> (),
	SetLegTone: (self: Driver, mult: number) -> (),
	SetArmTone: (self: Driver, side: string, mult: number) -> (),
	SetLimbTone: (self: Driver, limb: string, mult: number) -> (),
	Maintain: (self: Driver) -> (),
	PartSpeed: (self: Driver, part: BasePart) -> number,
	PartVelocity: (self: Driver, part: BasePart) -> Vector3,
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

-- joint name -> child part, for every joint but Root
local CHILD: { [string]: string } = {}
for _, j in Body.Joints do
	if j[1] ~= "Root" then
		CHILD[j[1]] = j[3]
	end
end

local function findMotor(character: Model, joint: string): Motor6D?
	local child = CHILD[joint]
	return if child then childMotor(character, child, joint) else nil
end

-- Switches the Humanoid's own movement off: it sits in the Physics state (no walking force, no
-- balancing, no jumping, and it leaves the limbs' collisions alone) and can't leave it. The body
-- moves only by its muscles and Balance.luau. Call on the machine that owns the Humanoid (its
-- player's client; the server for bots); calling it again just re-asserts the state.
local OFF_STATES = {
	Enum.HumanoidStateType.Running,
	Enum.HumanoidStateType.RunningNoPhysics,
	Enum.HumanoidStateType.Climbing,
	Enum.HumanoidStateType.StrafingNoPhysics,
	Enum.HumanoidStateType.Ragdoll,
	Enum.HumanoidStateType.GettingUp,
	Enum.HumanoidStateType.Jumping,
	Enum.HumanoidStateType.Landed,
	Enum.HumanoidStateType.Flying,
	Enum.HumanoidStateType.Freefall,
	Enum.HumanoidStateType.FallingDown,
	Enum.HumanoidStateType.Seated,
	Enum.HumanoidStateType.PlatformStanding,
	Enum.HumanoidStateType.Swimming,
}
local unpowered: { [Humanoid]: boolean } = setmetatable({}, { __mode = "k" }) :: any
function Rig.Unpower(humanoid: Humanoid)
	-- (state switches are per machine, so this remembers per machine too)
	if not unpowered[humanoid] then
		unpowered[humanoid] = true
		humanoid.AutoRotate = false
		humanoid.PlatformStand = false
		for _, s in OFF_STATES do
			humanoid:SetStateEnabled(s, false)
		end
	end
	if humanoid:GetState() ~= Enum.HumanoidStateType.Physics and humanoid:GetState() ~= Enum.HumanoidStateType.Dead then
		humanoid:ChangeState(Enum.HumanoidStateType.Physics)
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
		if findMotor(character, joint) then
			found += 1
		end
	end
	if found < #JointLimits.Joints then
		warn(`[Knuckledust] only {found}/{#JointLimits.Joints} posable joints on`, character:GetFullName())
	end
	character:SetAttribute("KD_Joints", found)
	Ragdoll.Setup(character) -- ball sockets and muscles; the limb Motor6Ds switch off
	character:SetAttribute("KD_Rig", true)
end

local function getJoints(character: Model): { [string]: Joint }
	local joints: { [string]: Joint } = {}
	local muscles = Ragdoll.Muscles(character)
	for joint in CHILD do
		local m = findMotor(character, joint)
		if m then
			joints[joint] = { name = joint, motor = m, muscle = muscles[joint] }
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

local function countMuscles(joints: { [string]: Joint }): number
	local n = 0
	for _, j in joints do
		if j.muscle then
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

-- The block body's measurements (Body.luau), used for anything a rig doesn't report.
Rig.DefaultInfo = {
	lieDrop = 2.65,
	shoulders = { Right = Vector3.new(1.5, 1.7, 0), Left = Vector3.new(-1.5, 1.7, 0) },
	l1 = 1.1,
	l2 = 1.1,
	hips = { Right = Vector3.new(0.5, -0.35, 0), Left = Vector3.new(-0.5, -0.35, 0) },
	thigh = 1.4,
	shin = 1.4,
	ankleDrop = 0.05,
	standHeight = 3.2,
	head = Vector3.new(0, 2.8, 0),
	headSize = Vector3.new(1.2, 1.2, 1.2),
} :: BodyInfo

-- Reads the measurements procedural animation and balance need from the rig's joints at rest.
function Rig.Measure(character: Model, _humanoid: Humanoid?): BodyInfo
	local d = Rig.DefaultInfo
	local info: BodyInfo = {
		lieDrop = d.lieDrop,
		shoulders = table.clone(d.shoulders),
		l1 = d.l1,
		l2 = d.l2,
		hips = table.clone(d.hips),
		thigh = d.thigh,
		shin = d.shin,
		ankleDrop = d.ankleDrop,
		standHeight = d.standHeight,
		head = d.head,
		headSize = d.headSize,
	}
	local lower = character:FindFirstChild("LowerTorso")
	local rootJ = childMotor(character, "LowerTorso", "Root")
	local waist = childMotor(character, "UpperTorso", "Waist")
	if not (lower and lower:IsA("BasePart") and rootJ) then
		return info
	end
	-- legs: hip pivots, bone lengths (the shin runs from the knee to the sole: no ankle), and how
	-- tall the pelvis stands on straight legs
	for _, side in { "Right", "Left" } do
		local hip = childMotor(character, `{side}UpperLeg`, `{side}Hip`)
		local knee = childMotor(character, `{side}LowerLeg`, `{side}Knee`)
		local shin = character:FindFirstChild(`{side}LowerLeg`)
		if hip and knee and shin and shin:IsA("BasePart") then
			info.hips[side] = hip.C0.Position
			if side == "Right" then
				info.thigh = math.max(0.3, (knee.C0.Position - hip.C1.Position).Magnitude)
				info.shin = math.max(0.3, (Vector3.new(0, -shin.Size.Y / 2, 0) - knee.C1.Position).Magnitude)
				info.ankleDrop = d.ankleDrop
				info.standHeight = -hip.C0.Position.Y + info.thigh + info.shin + info.ankleDrop
			end
		end
	end
	-- lying on its back, the pelvis rests half its depth above the floor
	info.lieDrop = math.max(0, info.standHeight - lower.Size.Z / 2 - 0.05)
	if not waist then
		return info
	end
	-- arms, in HumanoidRootPart space (the root rides the pelvis through the Root joint)
	local upperCf = rootJ.C0 * rootJ.C1:Inverse() * waist.C0 * waist.C1:Inverse()
	for _, side in { "Right", "Left" } do
		local sh = childMotor(character, `{side}UpperArm`, `{side}Shoulder`)
		local el = childMotor(character, `{side}LowerArm`, `{side}Elbow`)
		local forearm = character:FindFirstChild(`{side}LowerArm`)
		if sh and el and forearm and forearm:IsA("BasePart") then
			info.shoulders[side] = (upperCf * sh.C0).Position
			if side == "Right" then
				info.l1 = math.max(0.2, (el.C0.Position - sh.C1.Position).Magnitude)
				-- elbow to the fist (the end of the forearm: no wrist)
				info.l2 = math.max(0.2, (Body.FistOffset(forearm).Position - el.C1.Position).Magnitude)
			end
		end
	end
	-- the head (held fists keep clear of it)
	local neck = childMotor(character, "Head", "Neck")
	local head = character:FindFirstChild("Head")
	if neck and head and head:IsA("BasePart") then
		info.head = (upperCf * neck.C0 * neck.C1:Inverse()).Position
		info.headSize = head.Size
	end
	return info
end

local function makeDriver(character: Model, humanoid: Humanoid, simulate: boolean): Driver
	local driver = {
		character = character,
		humanoid = humanoid,
		joints = getJoints(character),
		strength = 1,
		legTone = 1,
		armTone = { Left = 1, Right = 1 },
		limbTone = { LeftArm = 1, RightArm = 1, LeftLeg = 1, RightLeg = 1 },
		simulate = simulate,
		info = Rig.Measure(character, humanoid),
	} :: any

	local nextSend = 0 -- server: muscle targets replicate, so they go out at SERVER_RATE
	local simulating = false
	function driver.SetPose(self: Driver, pose: Pose)
		local t = os.clock()
		if self.simulate and not simulating then
			-- just took over (or the server set the limp pose meanwhile): resend everything
			for _, j in self.joints do
				j.sent = nil
			end
			nextSend = 0
		end
		simulating = self.simulate
		if self.simulate then
			local throttled = IS_SERVER
			local send = not throttled or t >= nextSend
			if send and throttled then
				nextSend = t + 1 / SERVER_RATE
			end
			if send then
				local torqueMult, speedMult = Ragdoll.Tone(self.strength)
				for name, j in self.joints do
					local mu = j.muscle
					if not mu then
						continue
					end
					local target = pose[name]
					if target then
						target = if JointLimits.IsJoint(name) then JointLimits.Clamp(name, target) else clampExtra(target)
					else
						target = Vector3.zero
					end
					-- (the client writes every frame: its writes stay local, and that way nothing goes
					-- stale if the server ever sets a target itself)
					local sent = j.sent
					if not throttled or not sent or math.max(math.abs(sent.X - target.X), math.abs(sent.Y - target.Y), math.abs(sent.Z - target.Z)) > SERVER_DEG then
						j.sent = target
						mu.target.CFrame = j.motor.C0 * CFrame.fromEulerAnglesXYZ(math.rad(target.X), math.rad(target.Y), math.rad(target.Z))
					end
					local regionTorque, regionSpeed = Ragdoll.RegionTone(name)
					local side = if string.sub(name, 1, 4) == "Left" then "Left" else "Right"
					if string.find(name, "Hip", 1, true) or string.find(name, "Knee", 1, true) then
						local legTone = self.legTone * (self.limbTone[side .. "Leg"] or 1)
						if legTone ~= 1 then
							regionTorque *= legTone
							regionSpeed *= math.sqrt(legTone)
						end
					elseif string.find(name, "Shoulder", 1, true) or string.find(name, "Elbow", 1, true) then
						local armTone = (self.armTone[side] or 1) * (self.limbTone[side .. "Arm"] or 1)
						if armTone ~= 1 then
							regionTorque *= armTone
							regionSpeed *= math.sqrt(armTone)
						end
					end
					local want = mu.base * torqueMult * regionTorque
					local align = mu.align
					if math.abs(align.MaxTorque - want) > want * 0.03 then
						align.MaxTorque = want
					end
					local responsiveness = math.clamp(mu.speed * speedMult * regionSpeed, 5, 200)
					if math.abs(align.Responsiveness - responsiveness) > 0.5 then
						align.Responsiveness = responsiveness
					end
				end
			end
		end
	end

	-- Picks up after a knockdown (or after another machine drove the muscles): every target is
	-- resent. The limbs need no seeding: they are where physics left them, and the muscles pull
	-- them from there.
	function driver.Reset(self: Driver)
		for _, j in self.joints do
			j.sent = nil
		end
		nextSend = 0
	end

	-- 1 = normal; lower = weaker, laggier muscles (tired, just got hit); higher = snappier
	function driver.SetStrength(self: Driver, mult: number)
		self.strength = math.clamp(mult, 0.05, 3)
	end

	-- The legs' muscles on top of that: 1 normal, lower = the legs swing freer on their hinges.
	function driver.SetLegTone(self: Driver, mult: number)
		self.legTone = math.clamp(mult, 0.05, 2)
	end

	-- One arm's muscles on top of that: 1 normal, lower = weaker and slower (someone holds it).
	function driver.SetArmTone(self: Driver, side: string, mult: number)
		self.armTone[side] = math.clamp(mult, 0.05, 2)
	end

	-- A hurt limb's muscles, on top of everything else: 1 unhurt, lower = weaker and slower.
	function driver.SetLimbTone(self: Driver, limb: string, mult: number)
		self.limbTone[limb] = math.clamp(mult, 0.05, 2)
	end

	-- Re-finds joints and muscles if the character's parts were replaced or arrived late.
	function driver.Maintain(self: Driver)
		local stale = false
		for _, j in self.joints do
			if not j.motor.Parent or (self.simulate and not (j.muscle and j.muscle.align.Parent)) then
				stale = true
				break
			end
		end
		if stale or countPosable(self.joints) < #JointLimits.Joints then
			self.joints = getJoints(self.character)
		end
	end

	-- Speed of a part from its movement since the last call (works the same for parts this
	-- machine simulates and parts whose positions arrive over the network).
	local tracked: { [BasePart]: { pos: Vector3, t: number } } = {}
	-- the velocity of a part's striking end (Body.Tip: the fist, the foot)
	function driver.PartVelocity(_self: Driver, part: BasePart): Vector3
		local t = os.clock()
		local pos = (Body.Tip(part)).Position
		local prev = tracked[part]
		tracked[part] = { pos = pos, t = t }
		if not prev or t - prev.t <= 1e-4 or t - prev.t > 0.2 then
			return part:GetVelocityAtPosition(pos)
		end
		return (pos - prev.pos) / (t - prev.t)
	end
	function driver.PartSpeed(self: Driver, part: BasePart): number
		return self:PartVelocity(part).Magnitude
	end

	function driver.JointCount(self: Driver): number
		return countPosable(self.joints)
	end

	return driver :: Driver
end

-- Waits (up to `timeout`) for the server-built rig to replicate, then returns a driver.
-- `simulate`: this machine runs the fighter's physics (its own player's client, or the server
-- for bots) and drives the muscles.
function Rig.Driver(character: Model, timeout: number?, simulate: boolean?): Driver?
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
	while os.clock() < deadline do
		local joints = getJoints(character)
		if countPosable(joints) >= #JointLimits.Joints and (not simulate or countMuscles(joints) >= #Body.Joints - 1) then
			break
		end
		task.wait(0.1)
	end
	return makeDriver(character, humanoid, simulate == true)
end

-- Non-yielding: a driver for a fighter whose rig is already here, else nil.
function Rig.TryDriver(character: Model, simulate: boolean?): Driver?
	if not character:GetAttribute("KD_Rig") then
		return nil
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if not humanoid then
		return nil
	end
	local d = makeDriver(character, humanoid, simulate == true)
	return if countPosable(d.joints) > 0 then d else nil
end

return Rig

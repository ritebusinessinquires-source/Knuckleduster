--!strict
-- Active ragdoll (Half Punch style). Every fighter is a physics body all the time: each limb is
-- its own physical part hanging from a BallSocketConstraint, and a "muscle" (AlignOrientation)
-- pulls it toward the angle the animator wants. Stance, steps, punches, guards and get-ups are
-- only targets: the limbs get there with weight, momentum and lag, wobble when hit and swing
-- through.
--
-- Nothing else holds the body up: the Humanoid only names the fighter (it sits in its Physics
-- state, applying no forces), and the HumanoidRootPart is a weightless ghost welded to the
-- pelvis. Balance.luau keeps the body standing with a lift force under the pelvis and chest, an
-- upright torque and stepping legs; when it loses its balance the body falls over by itself.
--
-- A fighter's limbs collide with the world, with other fighters and with each other: a fist
-- stops on its own chest, the legs can't scissor through each other. Only joint neighbours (and
-- the forearms against the torso, which a tight guard tucks into the chest) don't collide; the
-- fist at the end of each forearm has its own collider, so it can't go through the body.
--
-- Knocked down, the muscles go slack (a few percent, so elbows and knees don't fold backwards),
-- the joint limits switch on and the balance lets go: the fighter tumbles limp. Getting up
-- tightens the muscles again and the balance lifts the body back up.
--
-- The machine that simulates a fighter (its player's client, or the server for bots) writes the
-- muscle targets and the balance forces; nobody else needs to, because every part's position
-- replicates. The server also sets the limp / standing muscle tone itself, so a body is right
-- whoever simulates it.

local Balance = require(script.Parent.Balance)
local Body = require(script.Parent.Body)
local Config = require(script.Parent.Config)

local Ragdoll = {}

Ragdoll.FistName = "KD_Fist" -- the fist collider on each forearm

-- per joint: cone and twist limit while limp (degrees); muscle strength at strength 1 as a
-- multiple of the gravity torque of everything below the joint; muscle speed (responsiveness)
local JOINTS: { { any } } = {
	{ "Neck", 45, 40, 6, 13 },
	{ "Waist", 35, 30, 6, 12 },
	{ "Shoulder", 115, 70, 7, 15 },
	{ "Elbow", 100, 10, 7, 16 },
	{ "Hip", 85, 25, 9, 20 },
	{ "Knee", 100, 8, 9, 20 },
}
local MIN_TORQUE = 150
-- muscles are sized against standard gravity, not the world's: lowering gravity makes bodies
-- lighter to move around but doesn't weaken them (that's how the build 18 values were tuned)
local SIZING_GRAVITY = 196.2
local DENSITY = 0.7
-- (friction and the slack muscles' strength while knocked down are in Config: admins tune them)
local LIMP_RESPONSIVENESS = 6
-- the pose a slack muscle drifts toward (keeps joints bending the natural way)
local LIMP_POSE: { [string]: Vector3 } = {
	RightElbow = Vector3.new(25, 0, 0),
	LeftElbow = Vector3.new(25, 0, 0),
	RightKnee = Vector3.new(-20, 0, 0),
	LeftKnee = Vector3.new(-20, 0, 0),
}
-- non-neighbouring pairs that never collide: the forearms sit tucked into the chest in a guard
local NEVER_COLLIDE: { { string } } = {
	{ "RightLowerArm", "UpperTorso" },
	{ "LeftLowerArm", "UpperTorso" },
	{ "RightLowerArm", "LowerTorso" },
	{ "LeftLowerArm", "LowerTorso" },
	-- a raised arm doesn't shove its own head about (the fist still can't go through it)
	{ "RightUpperArm", "Head" },
	{ "LeftUpperArm", "Head" },
	{ "RightLowerArm", "Head" },
	{ "LeftLowerArm", "Head" },
}

export type Muscle = {
	name: string,
	motor: Motor6D, -- disabled; holds the joint's C0 / C1
	align: AlignOrientation,
	target: Attachment, -- on the parent part: CFrame = C0 * target rotation
	socket: BallSocketConstraint?,
	base: number, -- torque at strength 1
	speed: number, -- responsiveness at strength 1
}

local function jointInfo(name: string): (number, number, number, number)
	for _, j in JOINTS do
		if string.find(name, j[1], 1, true) then
			return j[2], j[3], j[4], j[5]
		end
	end
	return 45, 20, 6, 14
end

-- A rotation whose X axis (the socket's primary axis) points along `dir`.
local function axisFrame(dir: Vector3): CFrame
	local x = dir.Unit
	local helper = if math.abs(x.Y) < 0.9 then Vector3.yAxis else Vector3.zAxis
	local z = x:Cross(helper).Unit
	local y = z:Cross(x).Unit
	return CFrame.fromMatrix(Vector3.zero, x, y, z)
end

local function isLimbMotor(d: Instance): boolean
	return d:IsA("Motor6D") and d.Name ~= "Root" and d.Part0 ~= nil and d.Part1 ~= nil and not d:FindFirstAncestorOfClass("Accessory")
end

local function noCollide(a: BasePart, b: BasePart)
	local n = Instance.new("NoCollisionConstraint")
	n.Name = "KD_RagNC"
	n.Part0 = a
	n.Part1 = b
	n.Parent = a
end

local function euler(v: Vector3): CFrame
	return CFrame.fromEulerAnglesXYZ(math.rad(v.X), math.rad(v.Y), math.rad(v.Z))
end

-- How deep two boxes overlap (separating-axis test; negative = apart by that much).
local function overlap(a: CFrame, sa: Vector3, b: CFrame, sb: Vector3): number
	local A = { a.RightVector, a.UpVector, -a.LookVector }
	local Bx = { b.RightVector, b.UpVector, -b.LookVector }
	local ha = { sa.X / 2, sa.Y / 2, sa.Z / 2 }
	local hb = { sb.X / 2, sb.Y / 2, sb.Z / 2 }
	local d = b.Position - a.Position
	local axes = { A[1], A[2], A[3], Bx[1], Bx[2], Bx[3] }
	for i = 1, 3 do
		for j = 1, 3 do
			local c = A[i]:Cross(Bx[j])
			if c.Magnitude > 1e-5 then
				table.insert(axes, c.Unit)
			end
		end
	end
	local best = math.huge
	for _, ax in axes do
		local ra, rb = 0, 0
		for i = 1, 3 do
			ra += math.abs(A[i]:Dot(ax)) * ha[i]
			rb += math.abs(Bx[i]:Dot(ax)) * hb[i]
		end
		best = math.min(best, ra + rb - math.abs(d:Dot(ax)))
	end
	return best
end

-- The body's parts at rest, from its joints (HumanoidRootPart at the origin).
local function restFrames(model: Model, motors: { Motor6D }): { [BasePart]: CFrame }
	local root = model:FindFirstChild("HumanoidRootPart")
	local frames: { [BasePart]: CFrame } = {}
	if not (root and root:IsA("BasePart")) then
		return frames
	end
	frames[root] = CFrame.identity
	local all = table.clone(motors)
	local lower = model:FindFirstChild("LowerTorso")
	local rootJ = lower and lower:FindFirstChild("Root")
	if rootJ and rootJ:IsA("Motor6D") then
		table.insert(all, rootJ)
	end
	local progress = true
	while progress do
		progress = false
		for _, m in all do
			local p0, p1 = m.Part0 :: BasePart, m.Part1 :: BasePart
			if frames[p0] and not frames[p1] then
				frames[p1] = frames[p0] * m.C0 * m.C1:Inverse()
				progress = true
			end
		end
	end
	return frames
end

-- The balance's force and torques on a torso part (values set by Balance.luau).
local function balanceActuators(part: BasePart)
	local att = Instance.new("Attachment")
	att.Name = Balance.AttName
	att.Parent = part
	local lift = Instance.new("VectorForce")
	lift.Name = Balance.LiftName
	lift.Attachment0 = att
	lift.RelativeTo = Enum.ActuatorRelativeTo.World
	lift.ApplyAtCenterOfMass = true
	lift.Force = Vector3.zero
	lift.Parent = part
	local upright = Instance.new("AlignOrientation")
	upright.Name = Balance.UprightName
	upright.Mode = Enum.OrientationAlignmentMode.OneAttachment
	upright.Attachment0 = att
	upright.RigidityEnabled = false
	upright.MaxTorque = 0
	upright.Responsiveness = 18
	upright.CFrame = part.CFrame.Rotation
	upright.Parent = part
end

-- A limb's weight and grip: the shins' bottoms are the soles, so they grip harder.
function Ragdoll.SetMaterial(part: BasePart)
	local foot = string.find(part.Name, "LowerLeg", 1, true) ~= nil
	part.CustomPhysicalProperties = PhysicalProperties.new(DENSITY, if foot then Config.FootFriction else Config.BodyFriction, 0.05, if foot then 2 else 1, 1)
end

-- Server: re-applies Config's friction to a set-up body (after an admin changes it).
function Ragdoll.ApplyFriction(model: Model)
	for _, c in model:GetChildren() do
		if c:IsA("BasePart") and c.Name ~= "HumanoidRootPart" then
			Ragdoll.SetMaterial(c)
		end
	end
end

-- Server, once per body (after its Motor6Ds exist and the body stands at rest): turns every limb
-- joint into a ball socket with a muscle, switches the limb Motor6Ds off, gives the parts their
-- weights and collisions, and adds the balance's actuators. The Root joint stays on: the
-- HumanoidRootPart rides the pelvis.
function Ragdoll.Setup(model: Model)
	if model:GetAttribute("KD_RagReady") then
		return
	end
	-- weights first: each muscle's strength follows the weight it carries
	local limbs: { BasePart } = {}
	for _, c in model:GetChildren() do
		if c:IsA("BasePart") then
			if c.Name == "HumanoidRootPart" then
				c.Massless = true
				c.CanCollide = false
				c.CollisionGroup = Body.GhostGroup
			else
				Ragdoll.SetMaterial(c)
				c.Massless = false
				c.CanCollide = true
				c.CollisionGroup = Body.Group
				table.insert(limbs, c)
			end
		end
	end
	local motors: { Motor6D } = {}
	local below: { [BasePart]: { BasePart } } = {}
	for _, d in model:GetDescendants() do
		if isLimbMotor(d) then
			local m = d :: Motor6D
			table.insert(motors, m)
			local p0 = m.Part0 :: BasePart
			below[p0] = below[p0] or {}
			table.insert(below[p0], m.Part1 :: BasePart)
		end
	end
	local rest = restFrames(model, motors)
	local function gather(p: BasePart, out: { BasePart }, depth: number)
		table.insert(out, p)
		local kids = below[p]
		if kids and depth < 8 then
			for _, c in kids do
				gather(c, out, depth + 1)
			end
		end
	end
	local gravity = SIZING_GRAVITY
	local neighbours: { [BasePart]: { [BasePart]: boolean } } = {}
	local function pair(a: BasePart, b: BasePart)
		neighbours[a] = neighbours[a] or {}
		neighbours[b] = neighbours[b] or {}
		neighbours[a][b] = true
		neighbours[b][a] = true
	end
	for _, m in motors do
		local p0, p1 = m.Part0 :: BasePart, m.Part1 :: BasePart
		local cone, twist, strength, speed = jointInfo(m.Name)
		-- gravity torque of everything hanging below this joint, held out sideways
		local parts = {}
		gather(p1, parts, 0)
		local mass, moment = 0, Vector3.zero
		for _, p in parts do
			local pm = p:GetMass()
			mass += pm
			moment += (rest[p] or p.CFrame).Position * pm
		end
		local jointPos = ((rest[p0] or p0.CFrame) * m.C0).Position
		local lever = if mass > 0 then math.max(0.4, (moment / mass - jointPos).Magnitude) else 1
		local torque = math.max(MIN_TORQUE, strength * mass * gravity * lever)
		-- the socket: its axis runs from the joint toward the child part, so the (limp) cone
		-- limit is "how far the limb swings" and the twist limit "how far it rolls"
		local away = -m.C1.Position
		if away.Magnitude < 0.05 then
			away = Vector3.new(0, -1, 0)
		end
		local r1 = axisFrame(away)
		local r0 = (m.C0 * m.C1:Inverse()).Rotation * r1
		local a0 = Instance.new("Attachment")
		a0.Name = `KD_Rag{m.Name}0`
		a0.CFrame = CFrame.new(m.C0.Position) * r0
		a0.Parent = p0
		local a1 = Instance.new("Attachment")
		a1.Name = `KD_Rag{m.Name}1`
		a1.CFrame = CFrame.new(m.C1.Position) * r1
		a1.Parent = p1
		local s = Instance.new("BallSocketConstraint")
		s.Name = `KD_Rag{m.Name}`
		s.Attachment0 = a0
		s.Attachment1 = a1
		s.LimitsEnabled = false -- only while limp: standing, the muscles shape the pose
		s.UpperAngle = cone
		s.TwistLimitsEnabled = false
		s.TwistLowerAngle = -twist
		s.TwistUpperAngle = twist
		s.Restitution = 0
		s.Parent = p1
		-- the muscle: turns the child so that (parent * C0 * target) lines up with (child * C1),
		-- pushing back on the parent (a punch twists the chest, a step rocks the hips)
		local target = Instance.new("Attachment")
		target.Name = `KD_Muscle{m.Name}0`
		target.CFrame = m.C0
		target.Parent = p0
		local own = Instance.new("Attachment")
		own.Name = `KD_Muscle{m.Name}1`
		own.CFrame = m.C1
		own.Parent = p1
		local align = Instance.new("AlignOrientation")
		align.Name = `KD_Muscle{m.Name}`
		align.Mode = Enum.OrientationAlignmentMode.TwoAttachment
		align.Attachment0 = own
		align.Attachment1 = target
		align.RigidityEnabled = false
		align.ReactionTorqueEnabled = true
		align.MaxTorque = torque * Config.MuscleStrength
		align.Responsiveness = math.clamp(speed * Config.MuscleSpeed, 5, 200)
		align:SetAttribute("Base", torque)
		align:SetAttribute("Speed", speed)
		align.Parent = p1
		pair(p0, p1)
		m.Enabled = false -- kept only for its C0 / C1 (editor pedestal, measurements, IK)
	end
	-- own limbs collide, except joint neighbours, the forearms against the torso, the arms against
	-- the head, and anything
	-- that already overlaps at rest (an odd avatar part would otherwise burst the body apart)
	for _, p in NEVER_COLLIDE do
		local a, b = model:FindFirstChild(p[1]), model:FindFirstChild(p[2])
		if a and a:IsA("BasePart") and b and b:IsA("BasePart") then
			pair(a, b)
		end
	end
	for i = 1, #limbs do
		for j = i + 1, #limbs do
			local a, b = limbs[i], limbs[j]
			local touching = neighbours[a] and neighbours[a][b]
			if not touching and rest[a] and rest[b] then
				touching = overlap(rest[a], a.Size, rest[b], b.Size) > 0.02
			end
			if touching then
				noCollide(a, b)
			end
		end
	end
	-- fists: an invisible collider welded over the end of each forearm (the forearm itself may
	-- tuck into the chest in a guard, the fist can't go through the body)
	for _, side in { "Left", "Right" } do
		local arm = model:FindFirstChild(`{side}LowerArm`)
		local upperArm = model:FindFirstChild(`{side}UpperArm`)
		if not (arm and arm:IsA("BasePart")) then
			continue
		end
		local offset = CFrame.new(0, -arm.Size.Y / 2 + Body.FistLength / 2, 0)
		local fist = Instance.new("Part")
		fist.Name = Ragdoll.FistName
		fist.Size = Vector3.new(arm.Size.X, Body.FistLength, arm.Size.Z)
		fist.Transparency = 1
		fist.CanCollide = true
		fist.CanQuery = false
		fist.CanTouch = false
		fist.Massless = true
		fist.CollisionGroup = Body.Group
		fist.CFrame = arm.CFrame * offset
		local weld = Instance.new("Weld")
		weld.Name = "KD_FistWeld"
		weld.Part0 = arm
		weld.Part1 = fist
		weld.C0 = offset
		weld.Parent = fist
		fist.Parent = arm
		if upperArm and upperArm:IsA("BasePart") then
			noCollide(fist, upperArm) -- (its forearm's joint neighbour)
		end
		local restFist = (rest[arm] or arm.CFrame) * offset
		for _, limb in limbs do
			if limb ~= arm and limb ~= upperArm and rest[limb] and overlap(restFist, fist.Size, rest[limb], limb.Size) > 0.02 then
				noCollide(fist, limb)
			end
		end
	end
	-- the balance: a lift and an upright torque under the pelvis and the chest
	for _, name in { "LowerTorso", "UpperTorso" } do
		local part = model:FindFirstChild(name)
		if part and part:IsA("BasePart") then
			balanceActuators(part)
		end
	end
	model:SetAttribute("KD_RagReady", true)
end

-- The body's muscles by joint name (empty until the server has set the body up).
function Ragdoll.Muscles(model: Model): { [string]: Muscle }
	local out: { [string]: Muscle } = {}
	for _, d in model:GetDescendants() do
		if not isLimbMotor(d) then
			continue
		end
		local m = d :: Motor6D
		local p1 = m.Part1 :: BasePart
		local align = p1:FindFirstChild(`KD_Muscle{m.Name}`)
		local socket = p1:FindFirstChild(`KD_Rag{m.Name}`)
		if align and align:IsA("AlignOrientation") and align.Attachment1 then
			local base = align:GetAttribute("Base")
			local speed = align:GetAttribute("Speed")
			out[m.Name] = {
				name = m.Name,
				motor = m,
				align = align,
				target = align.Attachment1 :: Attachment,
				socket = if socket and socket:IsA("BallSocketConstraint") then socket else nil,
				base = if type(base) == "number" then base else 1000,
				speed = if type(speed) == "number" then speed else 14,
			}
		end
	end
	return out
end

local function setLimits(model: Model, on: boolean)
	for _, d in model:GetDescendants() do
		if d:IsA("BallSocketConstraint") and string.sub(d.Name, 1, 6) == "KD_Rag" then
			d.Enabled = true
			d.LimitsEnabled = on
			d.TwistLimitsEnabled = on
		end
	end
end

-- Lets go of the balance (no lift, no upright torque).
function Ragdoll.DropBalance(model: Model)
	for _, name in { "LowerTorso", "UpperTorso" } do
		local part = model:FindFirstChild(name)
		if part then
			local lift = part:FindFirstChild(Balance.LiftName)
			if lift and lift:IsA("VectorForce") then
				lift.Force = Vector3.zero
			end
			local upright = part:FindFirstChild(Balance.UprightName)
			if upright and upright:IsA("AlignOrientation") then
				upright.MaxTorque = 0
			end
		end
	end
end

-- Goes limp: the balance lets go, muscles slack, joint limits on. `simulated`: this machine runs
-- the fighter's physics (it also sets the slack muscles' targets).
function Ragdoll.Engage(model: Model, simulated: boolean)
	setLimits(model, true)
	Ragdoll.DropBalance(model)
	if simulated then
		for name, mu in Ragdoll.Muscles(model) do
			mu.align.MaxTorque = mu.base * Config.LimpTorque
			mu.align.Responsiveness = LIMP_RESPONSIVENESS
			mu.target.CFrame = mu.motor.C0 * euler(LIMP_POSE[name] or Vector3.zero)
		end
	end
end

-- Ends the limp: limits off, muscles at full strength (the animator sets the real targets next
-- frame, and the balance lifts the body back up from where it lies).
function Ragdoll.Release(model: Model, simulated: boolean)
	setLimits(model, false)
	if simulated then
		for name, mu in Ragdoll.Muscles(model) do
			local torque, speed = Ragdoll.RegionTone(name)
			mu.align.MaxTorque = mu.base * Config.MuscleStrength * torque
			mu.align.Responsiveness = math.clamp(mu.speed * Config.MuscleSpeed * speed, 5, 200)
		end
	end
end

-- Muscle multipliers for a strength (1 = the style's normal; low = weak and laggy): torque and
-- responsiveness, applied to each muscle's own base values.
-- A body region's own muscle multipliers (Config.MuscleArms etc.): torque, responsiveness.
function Ragdoll.RegionTone(joint: string): (number, number)
	if string.find(joint, "Shoulder", 1, true) or string.find(joint, "Elbow", 1, true) then
		return Config.MuscleArms, Config.ArmSpeed
	elseif string.find(joint, "Hip", 1, true) or string.find(joint, "Knee", 1, true) then
		return Config.MuscleLegs, 1
	end
	return Config.MuscleTorso, 1
end

function Ragdoll.Tone(strength: number): (number, number)
	local s = math.clamp(strength, 0.05, 3)
	return s * Config.MuscleStrength, math.sqrt(s) * Config.MuscleSpeed
end

function Ragdoll.IsLimp(model: Model): boolean
	local s = model:FindFirstChild("KD_RagLeftKnee", true)
	return s ~= nil and s:IsA("BallSocketConstraint") and s.LimitsEnabled
end

-- Sends a limp body flying: every part gets the velocity (a little scattered) and the chest a
-- tumble. Call on the machine that simulates the fighter.
function Ragdoll.Fling(model: Model, velocity: Vector3)
	local rng = Random.new()
	for _, c in model:GetChildren() do
		if c:IsA("BasePart") and c.Name ~= "HumanoidRootPart" then
			c.AssemblyLinearVelocity = velocity * rng:NextNumber(0.85, 1.15) + rng:NextUnitVector() * 2
		end
	end
	local upper = model:FindFirstChild("UpperTorso")
	if upper and upper:IsA("BasePart") then
		local flat = Vector3.new(velocity.X, 0, velocity.Z)
		-- topple backwards, away from the hit, with some random spin
		local axis = if flat.Magnitude > 0.1 then flat.Unit:Cross(Vector3.yAxis) else rng:NextUnitVector()
		upper.AssemblyAngularVelocity = -axis * math.clamp(velocity.Magnitude * 0.25, 3, 12) + rng:NextUnitVector() * 2
	end
end

-- A struck limb or head snaps away from the hit, the upper body rocks with it, and the muscles
-- pull everything back. Call on the machine that simulates the fighter.
function Ragdoll.HitReact(model: Model, partName: string, velocity: Vector3)
	local part = model:FindFirstChild(partName)
	if part and part:IsA("BasePart") and part.Name ~= "HumanoidRootPart" and velocity.Magnitude == velocity.Magnitude then
		part:ApplyImpulse(velocity * part:GetMass())
		local upper = model:FindFirstChild("UpperTorso")
		if upper and upper:IsA("BasePart") and upper ~= part then
			upper:ApplyImpulse(velocity * upper:GetMass() * 0.6)
		end
		local head = model:FindFirstChild("Head")
		if head and head:IsA("BasePart") and head ~= part then
			head:ApplyImpulse(velocity * head:GetMass() * 0.5) -- the head whips with the body
		end
	end
end

-- Which way up a body lies: -1 face down, 1 face up.
function Ragdoll.Face(model: Model): number
	local upper = model:FindFirstChild("UpperTorso")
	if upper and upper:IsA("BasePart") then
		return if upper.CFrame.LookVector.Y < 0 then -1 else 1
	end
	return 1
end

-- How upright a body is: the lower of the chest's and the hips' up vectors' height (1 standing
-- straight, 0 lying flat, negative upside down).
function Ragdoll.Uprightness(model: Model): number
	local up = 1
	for _, name in { "UpperTorso", "LowerTorso" } do
		local p = model:FindFirstChild(name)
		if p and p:IsA("BasePart") then
			up = math.min(up, p.CFrame.UpVector.Y)
		end
	end
	return up
end

return Ragdoll

--!strict
-- Active ragdoll (Half Punch style). Every fighter is a physics body all the time: each limb is
-- its own physical part hanging from a BallSocketConstraint, and a "muscle" (AlignOrientation)
-- pulls it toward the angle the animator wants. Stance, walk cycle, punches, guards and get-ups
-- are only targets: the limbs get there with weight, momentum and lag, wobble when hit and swing
-- through. Muscle strength follows the style, the move's keyframe stiffness, stamina and hits.
--
-- Each muscle is only a few times stronger than the weight it holds up (Config.MuscleStrength),
-- and not instant (Config.MuscleSpeed), so the physics shows: a weakened guard sags, a punch
-- whips, the chest twists with the arm that throws it and the upper body sways at the waist.
-- Standing fighters' bodies collide with each other (not with their own parts or the world).
--
-- Knocked down, the muscles go slack (a few percent, so elbows and knees don't fold backwards),
-- the joint limits switch on and the limbs collide with the world and other bodies: the fighter
-- tumbles limp. Getting up tightens the muscles again.
--
-- The pelvis (LowerTorso) stays welded to the HumanoidRootPart by the Root Motor6D: the Humanoid
-- walks the root, and the body hangs off it. While limp the root rides the pelvis instead.
--
-- The machine that simulates a fighter (its player's client, or the server for bots) writes the
-- muscle targets; nobody else needs to, because every limb's position replicates. The server
-- also sets the limp / standing muscle tone itself, so a body is right whoever simulates it.

local Body = require(script.Parent.Body)
local Config = require(script.Parent.Config)

local Ragdoll = {}

Ragdoll.Group = Body.RagGroup

-- per joint: cone and twist limit while limp (degrees); muscle strength at strength 1 as a
-- multiple of the gravity torque of everything below the joint; muscle speed (responsiveness)
local JOINTS: { { any } } = {
	{ "Neck", 45, 40, 6, 13 },
	{ "Waist", 35, 30, 5, 11 },
	{ "Shoulder", 115, 70, 7, 15 },
	{ "Elbow", 100, 10, 7, 16 },
	{ "Wrist", 35, 15, 6, 14 },
	{ "Hip", 85, 25, 8, 18 },
	{ "Knee", 100, 8, 8, 18 },
	{ "Ankle", 25, 8, 6, 16 },
}
local MIN_TORQUE = 150
local LIMB_DENSITY = 0.35 -- light limbs: the Humanoid carries the body without sagging
local ROOT_DENSITY = 6
local LIMP_TORQUE = 0.03 -- fraction of a muscle left while knocked down (well under gravity)
local LIMP_RESPONSIVENESS = 6
-- the pose a slack muscle drifts toward (keeps joints bending the natural way)
local LIMP_POSE: { [string]: Vector3 } = {
	RightElbow = Vector3.new(25, 0, 0),
	LeftElbow = Vector3.new(25, 0, 0),
	RightKnee = Vector3.new(-20, 0, 0),
	LeftKnee = Vector3.new(-20, 0, 0),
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

-- `standing`: only while standing (a limp body may land on itself)
local function noCollide(a: Instance?, b: Instance?, standing: boolean?)
	if a and b and a ~= b and a:IsA("BasePart") and b:IsA("BasePart") then
		local n = Instance.new("NoCollisionConstraint")
		n.Name = if standing then "KD_RagNCStand" else "KD_RagNC"
		n.Part0 = a
		n.Part1 = b
		n.Parent = a
	end
end

local function euler(v: Vector3): CFrame
	return CFrame.fromEulerAnglesXYZ(math.rad(v.X), math.rad(v.Y), math.rad(v.Z))
end

local function setParts(model: Model, limp: boolean)
	for _, c in model:GetChildren() do
		if not c:IsA("BasePart") then
			continue
		end
		if c.Name == "HumanoidRootPart" then
			c.CollisionGroup = if limp then Body.GhostGroup else "Default"
			c.CanCollide = not limp
			c.Massless = limp -- limp: the root just rides the pelvis
		else
			-- standing: other fighters' bodies only; limp: the world too
			c.CollisionGroup = if limp then Ragdoll.Group else Body.Group
			c.CanCollide = true
			c.Massless = false
		end
	end
	-- a limp body may land on itself; a standing one never touches itself
	for _, d in model:GetDescendants() do
		if d:IsA("NoCollisionConstraint") and d.Name == "KD_RagNCStand" then
			d.Enabled = not limp
		end
	end
end

-- Server, once per body (after its Motor6Ds exist and the body stands at rest): turns every limb
-- joint into a ball socket with a muscle, switches the limb Motor6Ds off and gives the parts
-- their weights.
function Ragdoll.Setup(model: Model)
	if model:GetAttribute("KD_RagReady") then
		return
	end
	-- weights first: each muscle's strength follows the weight it carries
	local limbs: { BasePart } = {}
	for _, c in model:GetChildren() do
		if c:IsA("BasePart") then
			if c.Name == "HumanoidRootPart" then
				c.CustomPhysicalProperties = PhysicalProperties.new(ROOT_DENSITY, 0.3, 0)
			else
				c.CustomPhysicalProperties = PhysicalProperties.new(LIMB_DENSITY, 0.6, 0.1)
				c.Massless = false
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
	local function gather(p: BasePart, out: { BasePart }, depth: number)
		table.insert(out, p)
		local kids = below[p]
		if kids and depth < 8 then
			for _, c in kids do
				gather(c, out, depth + 1)
			end
		end
	end
	local gravity = workspace.Gravity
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
			moment += p.Position * pm
		end
		local jointPos = (p0.CFrame * m.C0).Position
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
		-- the muscle: turns the child so that (parent * C0 * target) lines up with (child * C1)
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
		-- a limb pushes back on what it hangs from (a punch twists the chest, the head rocks the
		-- torso); joints on the pelvis don't, so the Humanoid isn't fought
		align.ReactionTorqueEnabled = p0.Name ~= "LowerTorso"
		align.MaxTorque = torque * Config.MuscleStrength
		align.Responsiveness = math.clamp(speed * Config.MuscleSpeed, 5, 200)
		align:SetAttribute("Base", torque)
		align:SetAttribute("Speed", speed)
		align.Parent = p1
		noCollide(p0, p1)
		m.Enabled = false -- kept only for its C0 / C1 (editor pedestal, measurements)
	end
	-- a limp body: arms rest against the torso, legs against each other
	local function get(name: string): Instance?
		return model:FindFirstChild(name)
	end
	local limp: { [Instance]: { [Instance]: boolean } } = {}
	local function limpPair(a: Instance?, b: Instance?)
		if a and b then
			limp[a] = limp[a] or {}
			limp[a][b] = true
			noCollide(a, b)
		end
	end
	for _, m in motors do
		limp[m.Part0 :: BasePart] = limp[m.Part0 :: BasePart] or {}
		limp[m.Part0 :: BasePart][m.Part1 :: BasePart] = true
	end
	for _, side in { "Left", "Right" } do
		for _, limb in { "UpperArm", "LowerArm", "Hand" } do
			limpPair(get("UpperTorso"), get(side .. limb))
			limpPair(get("LowerTorso"), get(side .. limb))
		end
		limpPair(get("Head"), get(side .. "UpperArm"))
	end
	for _, a in { "UpperLeg", "LowerLeg", "Foot" } do
		for _, b in { "UpperLeg", "LowerLeg", "Foot" } do
			limpPair(get("Left" .. a), get("Right" .. b))
		end
	end
	-- standing: none of a fighter's own parts touch each other (they still hit other fighters)
	for i = 1, #limbs do
		for j = i + 1, #limbs do
			local a, b = limbs[i], limbs[j]
			if not ((limp[a] and limp[a][b]) or (limp[b] and limp[b][a])) then
				noCollide(a, b, true)
			end
		end
	end
	setParts(model, false)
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

-- Goes limp: muscles slack, joint limits on, limbs collide. `simulated`: this machine runs the
-- fighter's physics (it also sets the slack muscles' targets).
function Ragdoll.Engage(model: Model, simulated: boolean)
	for _, d in model:GetDescendants() do
		if d:IsA("Motor6D") and d.Name == "Root" then
			d.Transform = CFrame.identity -- the root rides the pelvis while limp
		end
	end
	setLimits(model, true)
	setParts(model, true)
	if simulated then
		for name, mu in Ragdoll.Muscles(model) do
			mu.align.MaxTorque = mu.base * LIMP_TORQUE
			mu.align.Responsiveness = LIMP_RESPONSIVENESS
			mu.target.CFrame = mu.motor.C0 * euler(LIMP_POSE[name] or Vector3.zero)
		end
	end
end

-- Ends the limp: limits off, limbs back out of the world's way, muscles at full strength (the
-- animator sets the real targets next frame). `rootFrame` (only on the machine that simulates
-- the fighter) stands the HumanoidRootPart up there while the pelvis stays where it lies.
function Ragdoll.Release(model: Model, rootFrame: CFrame?, simulated: boolean)
	setLimits(model, false)
	setParts(model, false)
	if simulated then
		for _, mu in Ragdoll.Muscles(model) do
			mu.align.MaxTorque = mu.base * Config.MuscleStrength
			mu.align.Responsiveness = math.clamp(mu.speed * Config.MuscleSpeed, 5, 200)
		end
	end
	if rootFrame then
		local root = model:FindFirstChild("HumanoidRootPart")
		local lower = model:FindFirstChild("LowerTorso")
		local rootJ = lower and lower:FindFirstChild("Root")
		if root and root:IsA("BasePart") and lower and lower:IsA("BasePart") and rootJ and rootJ:IsA("Motor6D") then
			rootJ.Transform = (rootFrame * rootJ.C0):Inverse() * (lower.CFrame * rootJ.C1)
			root.CFrame = rootFrame
			root.AssemblyLinearVelocity = Vector3.zero
			root.AssemblyAngularVelocity = Vector3.zero
		end
	end
end

-- Muscle multipliers for a strength (1 = the style's normal; low = weak and laggy): torque and
-- responsiveness, applied to each muscle's own base values.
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
		if c:IsA("BasePart") then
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

-- Where the HumanoidRootPart goes when a lying body starts to get up: standing height above the
-- pelvis, turned so the procedural lying pose lines up with the body (face down: facing where
-- the head points, face up: facing the feet).
function Ragdoll.GetUpFrame(model: Model, humanoid: Humanoid, face: number): CFrame?
	local root = model:FindFirstChild("HumanoidRootPart")
	local lower = model:FindFirstChild("LowerTorso")
	local upper = model:FindFirstChild("UpperTorso")
	if not (root and root:IsA("BasePart") and lower and lower:IsA("BasePart") and upper and upper:IsA("BasePart")) then
		return nil
	end
	local pelvis = lower.Position
	local up = upper.CFrame.UpVector
	local h = Vector3.new(up.X, 0, up.Z)
	if h.Magnitude < 0.25 then
		-- (sitting up or on its head: go by which way the chest faces instead)
		local look = upper.CFrame.LookVector
		h = Vector3.new(look.X, 0, look.Z) * -face
		if h.Magnitude < 0.05 then
			h = Vector3.new(root.CFrame.LookVector.X, 0, root.CFrame.LookVector.Z)
		end
	end
	h = if h.Magnitude > 1e-3 then h.Unit else Vector3.new(0, 0, -1)
	local look = if face < 0 then h else -h
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { model }
	local hit = workspace:Raycast(pelvis + Vector3.new(0, 2, 0), Vector3.new(0, -14, 0), params)
	local floorY = if hit then hit.Position.Y else pelvis.Y - 0.5
	local y = floorY + humanoid.HipHeight + root.Size.Y / 2
	local pos = Vector3.new(pelvis.X, y, pelvis.Z)
	return CFrame.lookAt(pos, pos + look)
end

return Ragdoll

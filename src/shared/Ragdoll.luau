--!strict
-- Physics knockdowns (Half Punch style). A standing fighter is animated procedurally through
-- Motor6D.Transform. When it is knocked down every limb joint lets go: a BallSocketConstraint
-- with human-ish limits takes over each Motor6D, the limbs collide with the floor, props and
-- other bodies, and the fighter tumbles limp. Getting up hands the body back to the procedural
-- animator, starting from wherever the limbs came to rest.
--
-- The server toggles the joints (that replicates). The machine that simulates the fighter (the
-- owning client for players, the server for bots) also calls Engage / Release itself so the
-- change is instant there, sets the Humanoid state and applies the fling.
--
-- The Root joint (HumanoidRootPart -> LowerTorso) stays a Motor6D: while limp the root rides the
-- pelvis (no collisions of its own), so the camera and the network owner follow the body.

local Body = require(script.Parent.Body)

local Ragdoll = {}

Ragdoll.Group = Body.RagGroup

-- cone (degrees the limb may swing away from its rest direction) and twist (+-degrees)
local LIMITS: { { any } } = {
	{ "Neck", 45, 40 },
	{ "Waist", 35, 30 },
	{ "Shoulder", 115, 70 },
	{ "Elbow", 100, 10 },
	{ "Wrist", 35, 15 },
	{ "Hip", 85, 25 },
	{ "Knee", 100, 8 },
	{ "Ankle", 25, 8 },
}

local function limitsFor(name: string): (number, number)
	for _, l in LIMITS do
		if string.find(name, l[1], 1, true) then
			return l[2], l[3]
		end
	end
	return 45, 20
end

-- A rotation whose X axis (the constraint's primary axis) points along `dir`.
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

local function noCollide(a: Instance?, b: Instance?)
	if a and b and a:IsA("BasePart") and b:IsA("BasePart") then
		local n = Instance.new("NoCollisionConstraint")
		n.Name = "KD_RagNC"
		n.Part0 = a
		n.Part1 = b
		n.Parent = a
	end
end

-- Server, once per body (after its Motor6Ds exist): adds a disabled ball socket beside every
-- limb joint, plus no-collision pairs for parts that touch at rest.
function Ragdoll.Setup(model: Model)
	if model:GetAttribute("KD_RagReady") then
		return
	end
	for _, d in model:GetDescendants() do
		if not isLimbMotor(d) then
			continue
		end
		local m = d :: Motor6D
		local p0, p1 = m.Part0 :: BasePart, m.Part1 :: BasePart
		-- the socket's axis runs from the joint toward the child part, so the cone limit is
		-- "how far the limb swings" and the twist limit is "how far it rolls"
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
		local cone, twist = limitsFor(m.Name)
		local s = Instance.new("BallSocketConstraint")
		s.Name = `KD_Rag{m.Name}`
		s.Attachment0 = a0
		s.Attachment1 = a1
		s.LimitsEnabled = true
		s.UpperAngle = cone
		s.TwistLimitsEnabled = true
		s.TwistLowerAngle = -twist
		s.TwistUpperAngle = twist
		s.Restitution = 0
		pcall(function()
			(s :: any).MaxFrictionTorque = 4 -- a little stiffness so limbs don't flail forever
		end)
		s.Enabled = false
		s.Parent = p1
		noCollide(p0, p1)
	end
	-- arms rest against the torso, legs against each other
	local function get(name: string): Instance?
		return model:FindFirstChild(name)
	end
	for _, side in { "Left", "Right" } do
		for _, limb in { "UpperArm", "LowerArm", "Hand" } do
			noCollide(get("UpperTorso"), get(side .. limb))
			noCollide(get("LowerTorso"), get(side .. limb))
		end
		noCollide(get("Head"), get(side .. "UpperArm"))
	end
	for _, a in { "UpperLeg", "LowerLeg", "Foot" } do
		for _, b in { "UpperLeg", "LowerLeg", "Foot" } do
			noCollide(get("Left" .. a), get("Right" .. b))
		end
	end
	model:SetAttribute("KD_RagReady", true)
end

local function setParts(model: Model, limp: boolean)
	for _, c in model:GetChildren() do
		if not c:IsA("BasePart") then
			continue
		end
		if c.Name == "HumanoidRootPart" then
			c.CollisionGroup = if limp then Body.Group else "Default"
			c.CanCollide = not limp
			c.Massless = limp
		else
			c.CollisionGroup = if limp then Ragdoll.Group else Body.Group
			c.CanCollide = limp
			c.Massless = not limp
		end
	end
end

-- Goes limp: limb Motor6Ds off, ball sockets on, limbs collide.
function Ragdoll.Engage(model: Model)
	for _, d in model:GetDescendants() do
		if d:IsA("Motor6D") then
			if d.Name == "Root" then
				d.Transform = CFrame.identity -- the root rides the pelvis while limp
			elseif isLimbMotor(d) then
				d.Enabled = false
			end
		elseif d:IsA("BallSocketConstraint") and string.sub(d.Name, 1, 6) == "KD_Rag" then
			d.Enabled = true
		end
	end
	setParts(model, true)
end

-- Ends the ragdoll. Each Motor6D first takes the rotation its limb has right now, so nothing
-- snaps when the joints come back; the animator then eases from there (Rig driver :Seed()).
-- `rootFrame` (only on the machine that simulates the fighter) stands the HumanoidRootPart up
-- there while the pelvis stays where it lies.
function Ragdoll.Release(model: Model, rootFrame: CFrame?)
	for _, d in model:GetDescendants() do
		if isLimbMotor(d) then
			local m = d :: Motor6D
			local p0, p1 = m.Part0 :: BasePart, m.Part1 :: BasePart
			if string.find(m.Name, "Wrist", 1, true) or string.find(m.Name, "Ankle", 1, true) then
				m.Transform = CFrame.identity -- not animated: hands and feet just straighten
			else
				local rel = (p0.CFrame * m.C0):Inverse() * (p1.CFrame * m.C1)
				m.Transform = rel.Rotation
			end
			m.Enabled = true
		elseif d:IsA("BallSocketConstraint") and string.sub(d.Name, 1, 6) == "KD_Rag" then
			d.Enabled = false
		end
	end
	setParts(model, false)
	if rootFrame then
		local root = model:FindFirstChild("HumanoidRootPart")
		local lower = model:FindFirstChild("LowerTorso")
		local rootJ = lower and lower:FindFirstChild("Root")
		if root and root:IsA("BasePart") and lower and lower:IsA("BasePart") and rootJ and rootJ:IsA("Motor6D") then
			rootJ.Transform = (rootFrame * rootJ.C0):Inverse() * (lower.CFrame * rootJ.C1)
			root.CFrame = rootFrame
		end
		for _, c in model:GetChildren() do
			if c:IsA("BasePart") then
				c.AssemblyLinearVelocity = Vector3.zero
				c.AssemblyAngularVelocity = Vector3.zero
			end
		end
	end
end

function Ragdoll.IsLimp(model: Model): boolean
	local s = model:FindFirstChild("KD_RagLeftKnee", true)
	return s ~= nil and s:IsA("BallSocketConstraint") and s.Enabled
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

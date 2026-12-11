--!strict
-- Fighter bodies. Every fighter is the classic blocky Roblox figure on R15 joints: players keep
-- their own avatar's clothes, face, hair, hats and colours, but the body parts are forced to the
-- default blocky R15 body at classic proportions (no body packages, so no ridged hands or legs
-- and everyone has the same reach).
--
-- Roblox's Avatar Joint Upgrade gives avatar models AnimationConstraint joints; Motorize swaps
-- them for our own Motor6Ds, which Ragdoll.Setup then turns into ball sockets with muscles (an
-- active ragdoll: every limb is simulated, Rig.luau drives the muscles). Standing, only the
-- HumanoidRootPart collides with the world; the limbs are in the KD_Body collision group (they
-- swing through things, but hit queries that use KD_Hit still find them). Knocked down, the
-- limbs move to KD_Rag and land on the floor and on each other.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

local Body = {}

Body.Group = "KD_Body" -- standing limbs: collide with other fighters' bodies, not the world
Body.HitGroup = "KD_Hit" -- spatial queries that must find body parts use this group
Body.RagGroup = "KD_Rag" -- limbs of a knocked-down (limp) body: collide with the world and each other
Body.ChipGroup = "KD_Chip" -- client-side hit debris: lands on the world, ignores fighters
Body.GhostGroup = "KD_Ghost" -- collides with nothing (a limp body's HumanoidRootPart)

-- R15 joints: name, parent part, child part (the Motor6D lives in the child, as on R15)
Body.Joints = {
	{ "Root", "HumanoidRootPart", "LowerTorso" },
	{ "Waist", "LowerTorso", "UpperTorso" },
	{ "Neck", "UpperTorso", "Head" },
	{ "RightShoulder", "UpperTorso", "RightUpperArm" },
	{ "RightElbow", "RightUpperArm", "RightLowerArm" },
	{ "RightWrist", "RightLowerArm", "RightHand" },
	{ "LeftShoulder", "UpperTorso", "LeftUpperArm" },
	{ "LeftElbow", "LeftUpperArm", "LeftLowerArm" },
	{ "LeftWrist", "LeftLowerArm", "LeftHand" },
	{ "RightHip", "LowerTorso", "RightUpperLeg" },
	{ "RightKnee", "RightUpperLeg", "RightLowerLeg" },
	{ "RightAnkle", "RightLowerLeg", "RightFoot" },
	{ "LeftHip", "LowerTorso", "LeftUpperLeg" },
	{ "LeftKnee", "LeftUpperLeg", "LeftLowerLeg" },
	{ "LeftAnkle", "LeftLowerLeg", "LeftFoot" },
}

export type Options = {
	name: string,
	skin: Color3,
	top: Color3, -- shirt / tank top (UpperTorso)
	pants: Color3, -- LowerTorso and legs
	shoes: Color3,
	hands: Color3?, -- defaults to skin (gloves for the icon dummy)
	handScale: number?, -- bigger fists for the icon dummy
	head: BasePart?, -- prepared head (e.g. the player's own, scaled); default is a block head
	face: string?, -- decal texture for the default head
}

-- Fallback body built from plain parts (used only if the avatar body can't be created), in the
-- same classic blocky proportions: 5.2 studs tall, 2-stud torso, 1-stud-thick limbs.
Body.RootHeight = 3 -- HumanoidRootPart centre above the ground when standing
Body.HipHeight = 2

local ROOT = Vector3.new(2, 2, 1)
local LOWER_TORSO = Vector3.new(2, 0.4, 1)
local UPPER_TORSO = Vector3.new(2, 1.6, 1)
local HEAD = Vector3.new(1.2, 1.2, 1.2)
local UPPER_ARM = Vector3.new(1, 0.95, 1)
local LOWER_ARM = Vector3.new(1, 0.75, 1)
local HAND = Vector3.new(1, 0.3, 1)
local UPPER_LEG = Vector3.new(1, 0.95, 1)
local LOWER_LEG = Vector3.new(1, 0.8, 1)
local FOOT = Vector3.new(1, 0.25, 1)

local HEAD_ATTACHMENTS = {
	HatAttachment = function(size: Vector3)
		return CFrame.new(0, size.Y / 2, 0)
	end,
	HairAttachment = function(size: Vector3)
		return CFrame.new(0, size.Y / 2, 0)
	end,
	FaceFrontAttachment = function(size: Vector3)
		return CFrame.new(0, 0, -size.Z / 2)
	end,
	FaceCenterAttachment = function(_size: Vector3)
		return CFrame.identity
	end,
}
Body.HeadAttachments = { "HatAttachment", "HairAttachment", "FaceFrontAttachment", "FaceCenterAttachment" }

local function part(model: Model, name: string, size: Vector3, color: Color3): Part
	local p = Instance.new("Part")
	p.Name = name
	p.Size = size
	p.Color = color
	p.Material = Enum.Material.SmoothPlastic
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.CanCollide = false
	p.CanTouch = false
	p.Massless = true
	p.Parent = model
	return p
end

local function motor(name: string, p0: BasePart, p1: BasePart, c0: CFrame, c1: CFrame)
	local m = Instance.new("Motor6D")
	m.Name = name
	m.Part0 = p0
	m.Part1 = p1
	m.C0 = c0
	m.C1 = c1
	m.Parent = p1
end

local function v(x: number, y: number, z: number): CFrame
	return CFrame.new(x, y, z)
end

function Body.Build(o: Options): Model
	local model = Instance.new("Model")
	model.Name = o.name

	local root = part(model, "HumanoidRootPart", ROOT, o.top)
	root.Transparency = 1
	root.CanCollide = true
	root.Massless = false
	model.PrimaryPart = root

	local lower = part(model, "LowerTorso", LOWER_TORSO, o.pants)
	local upper = part(model, "UpperTorso", UPPER_TORSO, o.top)

	local head: BasePart
	if o.head then
		head = o.head
		head.Name = "Head"
		head.Anchored = false
		head.CanCollide = false
		head.CanTouch = false
		head.Massless = true
		head.Parent = model
	else
		local h = part(model, "Head", HEAD, o.skin)
		local face = Instance.new("Decal")
		face.Name = "face"
		face.Face = Enum.NormalId.Front
		face.Texture = o.face or "rbxasset://textures/face.png"
		face.Parent = h
		for _, name in Body.HeadAttachments do
			local a = Instance.new("Attachment")
			a.Name = name
			a.CFrame = HEAD_ATTACHMENTS[name](HEAD)
			a.Parent = h
		end
		head = h
	end

	local handScale = o.handScale or 1
	local handSize = HAND * handScale
	local handColor = o.hands or o.skin
	for _, side in { "Right", "Left" } do
		local sx = if side == "Right" then 1 else -1
		-- arms hang beside the torso, top flush with the shoulders; pivot near the top
		local ua = part(model, `{side}UpperArm`, UPPER_ARM, o.skin)
		local la = part(model, `{side}LowerArm`, LOWER_ARM, o.skin)
		local hand = part(model, `{side}Hand`, handSize, handColor)
		motor(`{side}Shoulder`, upper, ua, v(1.5 * sx, 0.45, 0), v(0, 0.125, 0))
		motor(`{side}Elbow`, ua, la, v(0, -0.475, 0), v(0, 0.375, 0))
		motor(`{side}Wrist`, la, hand, v(0, -0.375, 0), v(0, handSize.Y / 2, 0))

		local ul = part(model, `{side}UpperLeg`, UPPER_LEG, o.pants)
		local ll = part(model, `{side}LowerLeg`, LOWER_LEG, o.pants)
		local foot = part(model, `{side}Foot`, FOOT, o.shoes)
		motor(`{side}Hip`, lower, ul, v(0.5 * sx, -0.2, 0), v(0, 0.475, 0))
		motor(`{side}Knee`, ul, ll, v(0, -0.475, 0), v(0, 0.4, 0))
		motor(`{side}Ankle`, ll, foot, v(0, -0.4, 0), v(0, 0.125, 0))
	end
	motor("Root", root, lower, v(0, -0.8, 0), CFrame.identity)
	motor("Waist", lower, upper, v(0, 0.2, 0), v(0, -0.8, 0))
	motor("Neck", upper, head, v(0, 0.8, 0), v(0, -head.Size.Y / 2, 0))

	-- place every part at its rest position (Motor6Ds would do this once simulated, but
	-- viewport copies and PivotTo need sensible CFrames straight away)
	root.CFrame = CFrame.new(0, Body.RootHeight, 0)
	local placed: { [BasePart]: boolean } = { [root] = true }
	local motors = {}
	for _, d in model:GetDescendants() do
		if d:IsA("Motor6D") then
			table.insert(motors, d)
		end
	end
	local progress = true
	while progress do
		progress = false
		for _, m in motors do
			local p0, p1 = m.Part0 :: BasePart, m.Part1 :: BasePart
			if placed[p0] and not placed[p1] then
				p1.CFrame = p0.CFrame * m.C0 * m.C1:Inverse()
				placed[p1] = true
				progress = true
			end
		end
	end

	local humanoid = Instance.new("Humanoid")
	humanoid.RigType = Enum.HumanoidRigType.R15
	humanoid.HipHeight = Body.HipHeight
	humanoid.AutomaticScalingEnabled = false
	humanoid.RequiresNeck = false
	humanoid.BreakJointsOnDeath = false
	humanoid.Parent = model
	Body.Prepare(model)
	return model
end

-- Server only. Standing limbs don't touch the world (the HumanoidRootPart does the walking) but
-- do bump into other fighters and shove limp bodies; a fighter's own parts are kept apart by
-- NoCollisionConstraints (Ragdoll.Setup). Queries in KD_Hit find every body part.
local groupsReady = false
function Body.SetupCollisionGroups()
	if groupsReady or not RunService:IsServer() then
		return
	end
	groupsReady = true
	local PhysicsService = game:GetService("PhysicsService")
	local all = { Body.Group, Body.HitGroup, Body.RagGroup, Body.ChipGroup, Body.GhostGroup }
	for _, g in all do
		if not PhysicsService:IsCollisionGroupRegistered(g) then
			PhysicsService:RegisterCollisionGroup(g)
		end
	end
	PhysicsService:CollisionGroupSetCollidable(Body.Group, "Default", false)
	PhysicsService:CollisionGroupSetCollidable(Body.Group, Body.Group, true) -- fighters bump into each other
	PhysicsService:CollisionGroupSetCollidable(Body.Group, Body.HitGroup, true)
	-- limp bodies land on the floor and props, pile on each other and get shoved by walkers
	PhysicsService:CollisionGroupSetCollidable(Body.RagGroup, "Default", true)
	PhysicsService:CollisionGroupSetCollidable(Body.RagGroup, Body.RagGroup, true)
	PhysicsService:CollisionGroupSetCollidable(Body.RagGroup, Body.Group, true)
	PhysicsService:CollisionGroupSetCollidable(Body.RagGroup, Body.HitGroup, true)
	for _, g in all do
		PhysicsService:CollisionGroupSetCollidable(Body.ChipGroup, g, false)
		PhysicsService:CollisionGroupSetCollidable(Body.GhostGroup, g, false)
	end
	PhysicsService:CollisionGroupSetCollidable(Body.GhostGroup, "Default", false)
end

-- Collision and mass setup shared by every fighter body. The Humanoid forces CanCollide on
-- the head and torso, so the collision group is what really keeps limbs out of the world.
function Body.Prepare(model: Model)
	Body.SetupCollisionGroups()
	for _, d in model:GetDescendants() do
		if d:IsA("BasePart") then
			if d.Name == "HumanoidRootPart" and d.Parent == model then
				d.Transparency = 1
				d.CanCollide = true
				d.Massless = false
				d.CollisionGroup = "Default"
				model.PrimaryPart = d
			else
				d.CanCollide = false
				d.CanTouch = false
				d.Massless = true
				d.CollisionGroup = Body.Group
				if d.Parent ~= model then
					d.CanQuery = false -- accessory handles: never hit targets, never collide
					d.CollisionGroup = Body.GhostGroup
				end
			end
		end
	end
end

-- Replaces the avatar's joints (AnimationConstraints from the Avatar Joint Upgrade, or old
-- Motor6Ds) with fresh Motor6Ds built from the R15 rig attachments. Returns how many it made.
function Body.Motorize(model: Model): number
	local made = 0
	for _, j in Body.Joints do
		local name, p0Name, p1Name = j[1], j[2], j[3]
		local p0 = model:FindFirstChild(p0Name)
		local p1 = model:FindFirstChild(p1Name)
		if not (p0 and p0:IsA("BasePart") and p1 and p1:IsA("BasePart")) then
			continue
		end
		local a0 = p0:FindFirstChild(`{name}RigAttachment`)
		local a1 = p1:FindFirstChild(`{name}RigAttachment`)
		local c0, c1
		if a0 and a0:IsA("Attachment") and a1 and a1:IsA("Attachment") then
			c0, c1 = a0.CFrame, a1.CFrame
		else
			-- no rig attachments: keep the offset the parts already have
			c0, c1 = p0.CFrame:ToObjectSpace(p1.CFrame), CFrame.identity
		end
		for _, d in p1:GetChildren() do
			if d.Name == name and (d:IsA("JointInstance") or d:IsA("Constraint")) then
				d:Destroy()
			end
		end
		motor(name, p0, p1, c0, c1)
		made += 1
	end
	-- anything left over from the physics joint rig (ball sockets, stray animation constraints)
	for _, d in model:GetDescendants() do
		if d:IsA("AnimationConstraint") or d:IsA("BallSocketConstraint") or d:IsA("HingeConstraint") then
			if not d:FindFirstAncestorOfClass("Accessory") then
				d:Destroy()
			end
		end
	end
	return made
end

-- Forces the classic blocky body on a description: default R15 body parts and head, classic
-- proportions at standard size. Clothing, face, accessories and colours are kept.
function Body.Classic(desc: HumanoidDescription)
	desc.Head = 0
	desc.Torso = 0
	desc.LeftArm = 0
	desc.RightArm = 0
	desc.LeftLeg = 0
	desc.RightLeg = 0
	desc.HeightScale = 1
	desc.WidthScale = 1
	desc.DepthScale = 1
	desc.HeadScale = 1
	desc.BodyTypeScale = 0
	desc.ProportionScale = 0
	-- newer descriptions also keep body parts as BodyPartDescription children
	for _, c in desc:GetChildren() do
		if c:IsA("BodyPartDescription") then
			pcall(function()
				(c :: any).AssetId = 0
			end)
		end
	end
end

-- Builds a fighter from a HumanoidDescription (forced to the classic body). Returns nil if
-- Roblox can't build it right now; callers fall back to Body.Build.
function Body.FromDescription(desc: HumanoidDescription, name: string): Model?
	Body.Classic(desc)
	local ok, result = pcall(function()
		return Players:CreateHumanoidModelFromDescription(desc, Enum.HumanoidRigType.R15)
	end)
	if not ok or not result then
		warn("[Knuckledust] couldn't build avatar body:", result)
		return nil
	end
	local model = result :: Model
	model.Name = name
	for _, d in model:GetDescendants() do
		if d:IsA("BaseScript") or d:IsA("Animator") then
			d:Destroy() -- Animate would play animation tracks over our transforms
		end
	end
	if Body.Motorize(model) < #Body.Joints then
		warn("[Knuckledust] avatar body is missing joints; using the block body")
		model:Destroy()
		return nil
	end
	local humanoid = model:FindFirstChildOfClass("Humanoid")
	if humanoid then
		humanoid.AutomaticScalingEnabled = false
		humanoid.RequiresNeck = false
		humanoid.BreakJointsOnDeath = false
	end
	Body.Prepare(model)
	return model
end

-- A description with plain body colours and no clothing (bots and the icon dummy).
function Body.Plain(skin: Color3, top: Color3, pants: Color3): HumanoidDescription
	local desc = Instance.new("HumanoidDescription")
	desc.HeadColor = skin
	desc.LeftArmColor = skin
	desc.RightArmColor = skin
	desc.TorsoColor = top
	desc.LeftLegColor = pants
	desc.RightLegColor = pants
	return desc
end

return Body

--!strict
-- Builds Knuckledust's fighter body: smooth blocks in human proportions (no avatar meshes, so
-- no ridged hands or legs), laid out like R15 (upper/lower arms and legs, hands, feet) and
-- joined by our own Motor6Ds. Every joint is animated procedurally through Motor6D.Transform.
--
-- Height 5.4 studs. Legs are half the height, arms reach mid-thigh, the head is ~1/6.5 of the
-- body. Only the HumanoidRootPart collides; every other part is visual (and queryable for hits).

local Body = {}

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

Body.Height = 5.4
Body.RootHeight = 3.025 -- HumanoidRootPart centre above the ground when standing
Body.HipHeight = 2.325

local ROOT = Vector3.new(1.4, 1.4, 0.8)
local LOWER_TORSO = Vector3.new(1.4, 0.65, 0.75)
local UPPER_TORSO = Vector3.new(1.5, 1.2, 0.78)
local HEAD = Vector3.new(0.8, 0.85, 0.8)
local UPPER_ARM = Vector3.new(0.4, 1.1, 0.4)
local LOWER_ARM = Vector3.new(0.36, 0.95, 0.36)
local HAND = Vector3.new(0.38, 0.45, 0.38)
local UPPER_LEG = Vector3.new(0.6, 1.3, 0.6)
local LOWER_LEG = Vector3.new(0.5, 1.25, 0.5)
local FOOT = Vector3.new(0.5, 0.25, 0.9)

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
		local ua = part(model, `{side}UpperArm`, UPPER_ARM, o.skin)
		local la = part(model, `{side}LowerArm`, LOWER_ARM, o.skin)
		local hand = part(model, `{side}Hand`, handSize, handColor)
		motor(`{side}Shoulder`, upper, ua, v(0.95 * sx, 0.38, 0), v(0, 0.35, 0))
		motor(`{side}Elbow`, ua, la, v(0, -0.55, 0), v(0, 0.45, 0))
		motor(`{side}Wrist`, la, hand, v(0, -0.45, 0), v(0, handSize.Y / 2 - 0.025, 0))

		local ul = part(model, `{side}UpperLeg`, UPPER_LEG, o.pants)
		local ll = part(model, `{side}LowerLeg`, LOWER_LEG, o.pants)
		local foot = part(model, `{side}Foot`, FOOT, o.shoes)
		motor(`{side}Hip`, lower, ul, v(0.36 * sx, -0.325, 0), v(0, 0.625, 0))
		motor(`{side}Knee`, ul, ll, v(0, -0.625, 0), v(0, 0.6, 0))
		motor(`{side}Ankle`, ll, foot, v(0, -0.6, 0), v(0, 0.125, 0.15))
	end
	motor("Root", root, lower, CFrame.identity, CFrame.identity)
	motor("Waist", lower, upper, v(0, 0.325, 0), v(0, -0.6, 0))
	motor("Neck", upper, head, v(0, 0.6, 0), v(0, -head.Size.Y / 2, 0))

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
	return model
end

-- Scales a head (and its accessory attachments) to body proportions. Returns the factor.
function Body.FitHead(head: BasePart): number
	local f = HEAD.Y / math.max(0.1, head.Size.Y)
	head.Size *= f
	for _, d in head:GetDescendants() do
		if d:IsA("Attachment") then
			d.Position *= f
		end
	end
	return f
end

-- Scales an accessory by `f` so it still fits a head scaled by the same factor.
function Body.ScaleAccessory(acc: Accessory, f: number)
	local handle = acc:FindFirstChild("Handle")
	if not handle or not handle:IsA("BasePart") then
		return
	end
	handle.Size *= f
	for _, d in handle:GetDescendants() do
		if d:IsA("Attachment") then
			d.Position *= f
		elseif d:IsA("SpecialMesh") then
			d.Scale *= f
			d.Offset *= f
		end
	end
	handle.CanCollide = false
	handle.CanTouch = false
	handle.CanQuery = false
	handle.Massless = true
end

return Body

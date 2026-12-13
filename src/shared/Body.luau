--!strict
-- Fighter bodies: a stretched-out R6 figure on R15 joints. Every fighter is built from blocks in
-- R6's look (a 2-stud-wide torso, 1-stud-thick arms and legs) made taller (about 6.4 studs) and
-- rounded, so each limb reads as one smooth shape that stretches round its joints. It is split at every
-- R15 joint except the wrists and ankles: head, chest, hips,
-- upper and lower arms (the hand is the end of the forearm), upper and lower legs (the foot is the
-- end of the shin). Players keep their own avatar's head, face, hats and hair, body colours and
-- classic clothing (shirt, pants, T-shirt), painted onto the blocks the way R6 shows them.
--
-- The joints are Motor6Ds that Ragdoll.Setup turns into ball sockets with muscles (an active
-- ragdoll: every limb is simulated, Rig.luau drives the muscles, Balance.luau keeps it on its
-- feet). Every limb collides with the world, other fighters and the fighter's own other limbs
-- (KD_Body); the HumanoidRootPart is a weightless ghost riding the pelvis (KD_Ghost).

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

local Config = require(script.Parent.Config)

local Body = {}

Body.Group = "KD_Body" -- body parts: collide with the world, other fighters and their own limbs
Body.HitGroup = "KD_Hit" -- spatial queries that must find body parts use this group
Body.RagGroup = "KD_Rag" -- (older builds' limp limbs; same rules as KD_Body)
Body.ChipGroup = "KD_Chip" -- client-side hit debris: lands on the world, ignores fighters
Body.GhostGroup = "KD_Ghost" -- collides with nothing (the HumanoidRootPart, accessories, wraps)
Body.ProbeGroup = "KD_Probe" -- queries that must see the world only (the balance's floor probe)

-- R15 joints without wrists and ankles: name, parent part, child part (the Motor6D lives in the
-- child, as on R15)
Body.Joints = {
	{ "Root", "HumanoidRootPart", "LowerTorso" },
	{ "Waist", "LowerTorso", "UpperTorso" },
	{ "Neck", "UpperTorso", "Head" },
	{ "RightShoulder", "UpperTorso", "RightUpperArm" },
	{ "RightElbow", "RightUpperArm", "RightLowerArm" },
	{ "LeftShoulder", "UpperTorso", "LeftUpperArm" },
	{ "LeftElbow", "LeftUpperArm", "LeftLowerArm" },
	{ "RightHip", "LowerTorso", "RightUpperLeg" },
	{ "RightKnee", "RightUpperLeg", "RightLowerLeg" },
	{ "LeftHip", "LowerTorso", "LeftUpperLeg" },
	{ "LeftKnee", "LeftUpperLeg", "LeftLowerLeg" },
}

-- Proportions --------------------------------------------------------------------------------

Body.RootHeight = 3 -- HumanoidRootPart centre above the ground (legs straight)
Body.HipHeight = 2
Body.Height = 6.4 -- soles to the top of the head, standing straight

local TORSO_W, DEPTH = 2, 1 -- torso width, body depth
local ARM, LEG = 1, 0.94 -- arm and leg thickness (a hair of space between the legs, so they don't rub)
local UPPER_TORSO_H, LOWER_TORSO_H = 1.7, 0.7
local UPPER_ARM_H, LOWER_ARM_H = 1.6, 1.4
local UPPER_LEG_H, LOWER_LEG_H = 1.4, 1.4
-- The shoulders turn about a point half an arm's thickness below the top of the arm, on its
-- centre line (as R6): an arm raised out to the side or forward then meets the chest flush, its
-- top level with the shoulders, instead of standing off it. The hips turn about the top of the
-- leg (as R15), which keeps the legs out of each other. (Body.Dims works these out.)
local HEAD = Vector3.new(1.2, 1.2, 1.2)
local ROOT = Vector3.new(2, 2, 1)

Body.FistLength = 0.6 -- the striking end of a forearm (the fist) or a shin (the foot)
Body.FistInset = 0.3 -- the fist's centre, this far up from the end of the forearm

local SIZES: { [string]: Vector3 } = {
	UpperTorso = Vector3.new(TORSO_W, UPPER_TORSO_H, DEPTH),
	LowerTorso = Vector3.new(TORSO_W, LOWER_TORSO_H, DEPTH),
	RightUpperArm = Vector3.new(ARM, UPPER_ARM_H, ARM),
	RightLowerArm = Vector3.new(ARM, LOWER_ARM_H, ARM),
	LeftUpperArm = Vector3.new(ARM, UPPER_ARM_H, ARM),
	LeftLowerArm = Vector3.new(ARM, LOWER_ARM_H, ARM),
	RightUpperLeg = Vector3.new(LEG, UPPER_LEG_H, DEPTH),
	RightLowerLeg = Vector3.new(LEG, LOWER_LEG_H, DEPTH),
	LeftUpperLeg = Vector3.new(LEG, UPPER_LEG_H, DEPTH),
	LeftLowerLeg = Vector3.new(LEG, LOWER_LEG_H, DEPTH),
}
Body.Sizes = SIZES

-- Per-fighter proportions (a build's Height and Weight stats, shared/Builds): `height` stretches
-- every length of the torso, arms and legs; `width` thickens them side to side and front to back.
-- The head keeps its size. Balance, the poser and the hit checks measure the body they're given
-- (Rig.Measure), so a taller or wider fighter needs nothing else.
export type Dims = {
	height: number,
	width: number,
	torsoW: number,
	depth: number,
	arm: number,
	leg: number,
	upperTorso: number,
	lowerTorso: number,
	upperArm: number,
	lowerArm: number,
	upperLeg: number,
	lowerLeg: number,
	shoulderPivot: number,
	rootHeight: number, -- HumanoidRootPart centre above the soles (legs straight)
	rootToPelvis: number,
	hipHeight: number,
	sizes: { [string]: Vector3 },
}

Body.MinScale, Body.MaxScale = 0.7, 1.35

function Body.Dims(height: number?, width: number?): Dims
	local h = math.clamp(height or 1, Body.MinScale, Body.MaxScale)
	local w = math.clamp(width or 1, Body.MinScale, Body.MaxScale)
	local torsoW, depth, arm, leg = TORSO_W * w, DEPTH * w, ARM * w, LEG * w
	local ut, lt = UPPER_TORSO_H * h, LOWER_TORSO_H * h
	local ua, la = UPPER_ARM_H * h, LOWER_ARM_H * h
	local ul, ll = UPPER_LEG_H * h, LOWER_LEG_H * h
	local rootHeight = Body.RootHeight * h
	local sizes: { [string]: Vector3 } = {}
	for name, base in SIZES do
		sizes[name] = Vector3.new(base.X * w, base.Y * h, base.Z * w)
	end
	return {
		height = h,
		width = w,
		torsoW = torsoW,
		depth = depth,
		arm = arm,
		leg = leg,
		upperTorso = ut,
		lowerTorso = lt,
		upperArm = ua,
		lowerArm = la,
		upperLeg = ul,
		lowerLeg = ll,
		shoulderPivot = math.min(arm / 2, ua * 0.4),
		rootHeight = rootHeight,
		rootToPelvis = ul + ll + lt / 2 - rootHeight,
		hipHeight = Body.HipHeight * h,
		sizes = sizes,
	}
end

-- A built body's proportions (1, 1 for anything else).
function Body.ScaleOf(model: Model): (number, number)
	local h, w = model:GetAttribute("KD_Height"), model:GetAttribute("KD_Width")
	return if type(h) == "number" then h else 1, if type(w) == "number" then w else 1
end

-- How high a body's HumanoidRootPart stands above the ground (legs straight).
function Body.RootHeightOf(model: Model): number
	local h = Body.ScaleOf(model)
	return Body.RootHeight * h
end

-- What strikes for each kind of attack (move `hand` / `striker`). Forearms and shins strike with
-- their ends (Body.Tip).
Body.Strikers = {
	Left = { "LeftLowerArm" },
	Right = { "RightLowerArm" },
	Kick = { "RightLowerLeg" },
	Head = { "Head" },
	Torso = { "UpperTorso" },
} :: { [string]: { string } }

-- The striking end of a part, as a box: the fist of a forearm, the foot of a shin, otherwise the
-- whole part.
function Body.Tip(part: BasePart): (CFrame, Vector3)
	local n = part.Name
	if string.find(n, "LowerArm", 1, true) or string.find(n, "LowerLeg", 1, true) then
		local s = part.Size
		return part.CFrame * CFrame.new(0, -s.Y / 2 + Body.FistLength / 2, 0), Vector3.new(s.X, Body.FistLength, s.Z)
	end
	return part.CFrame, part.Size
end

-- Where the fist is on a forearm (part space).
function Body.FistOffset(forearm: BasePart): CFrame
	return CFrame.new(0, -forearm.Size.Y / 2 + Body.FistInset, 0)
end

-- Rounded blocks -----------------------------------------------------------------------------
-- Each arm, each leg and the torso reads as one stretched, rounded shape that bends at its
-- joints. Every block wears a mesh (SpecialMesh) at its own size; physics still sees the plain
-- box. The body's outer ends (the top of the chest, shoulders, fists, feet) and every edge along
-- a limb are rounded; where two blocks meet at a joint (waist, elbows, hips, knees) both are
-- square, so a straight limb has no seam. One side of each joint carries a half-round "knuckle"
-- that hides inside the other block while the limb is straight and fills the outside of the bend
-- when it bends. The meshes come from tools/make_body_meshes.py and were uploaded to the game's
-- group. `core` is the block's size in the mesh; a knuckle makes a mesh lopsided, and `center` is
-- where the mesh's middle sits in the block's own space.

export type RoundMesh = {
	id: string,
	core: Vector3,
	center: Vector3,
	radius: number,
	roundTop: boolean,
	roundBottom: boolean,
}

local function roundMesh(id: string, core: Vector3, centerY: number, radius: number, top: boolean, bottom: boolean): RoundMesh
	return { id = `rbxassetid://{id}`, core = core, center = Vector3.new(0, centerY, 0), radius = radius, roundTop = top, roundBottom = bottom }
end

Body.RoundMeshes = {
	UpperTorso = roundMesh("82813082781429", Vector3.new(2, 1.7, 1), -0.24, 0.22, true, false), -- waist knuckle below
	LowerTorso = roundMesh("133638795781250", Vector3.new(2, 0.7, 1), 0, 0.22, false, false),
	UpperArm = roundMesh("113888434193461", Vector3.new(1, 1.3, 1), -0.24, 0.2, true, false), -- elbow knuckle below
	LowerArm = roundMesh("132402508983207", Vector3.new(1, 1.3, 1), 0, 0.2, false, true),
	UpperLeg = roundMesh("91703329047168", Vector3.new(0.94, 1.4, 1), 0, 0.2, false, false), -- hip and knee knuckles
	LowerLeg = roundMesh("102753105488552", Vector3.new(0.94, 1.4, 1), 0, 0.2, false, true),
	Band = roundMesh("71407204395324", Vector3.new(1, 1.3, 1), 0, 0.2, true, true), -- hand wraps
} :: { [string]: RoundMesh }

-- Which mesh a body part (or a hand wrap) wears, if any.
function Body.RoundMeshFor(p: BasePart): RoundMesh?
	local n = p.Name
	if n == "KD_Wrap" then
		return Body.RoundMeshes.Band
	end
	for _, kind in { "UpperTorso", "LowerTorso", "UpperArm", "LowerArm", "UpperLeg", "LowerLeg" } do
		if string.find(n, kind, 1, true) then
			return Body.RoundMeshes[kind]
		end
	end
	return nil
end

-- Gives a block its mesh (or refits it after a resize). The mesh sits a hair inside the block's
-- faces so painted clothing never flickers against it.
function Body.Round(p: BasePart)
	local info = Body.RoundMeshFor(p)
	if not info or p:IsA("MeshPart") then
		return -- (a skinned block is its own mesh)
	end
	local found = p:FindFirstChild("KD_Round")
	local mesh: SpecialMesh
	if found and found:IsA("SpecialMesh") then
		mesh = found
	else
		mesh = Instance.new("SpecialMesh")
		mesh.Name = "KD_Round"
		mesh.MeshType = Enum.MeshType.FileMesh
		mesh.Parent = p
	end
	mesh.MeshId = info.id
	local scale = (p.Size - Vector3.new(0.01, 0.01, 0.01)) / info.core
	mesh.Scale = scale
	mesh.Offset = scale * info.center
end

-- Skinned bodies -----------------------------------------------------------------------------
-- The torso, arms and legs are one stretched surface: each block is a MeshPart whose mesh is
-- skinned to its own joint and its neighbours' (tools/make_skinned_body.py). Near the waist, the
-- elbows, the hips and the knees a block's vertices follow the neighbouring part partly (half and
-- half right at the joint), so when a joint bends both blocks stretch round the bend together:
-- no seam, no ridge. Roblox binds a mesh joint to the connected part of the same name in the same
-- model (the body's ball sockets connect them), so the engine does the bending; nothing runs per
-- frame. The server makes one MeshPart per block at start (Body.LoadSkins) with box collisions,
-- so physics sees the same boxes as before; if that fails the body falls back to rounded blocks.

Body.SkinMeshes = { -- block -> mesh id (model asset 92655860146869, "KD_SkinnedBody3")
	LowerTorso = "122676385869370",
	UpperTorso = "129023852550348",
	RightUpperArm = "128380010046900",
	RightLowerArm = "134832880633872",
	RightUpperLeg = "78954140273135",
	RightLowerLeg = "102332204225641",
	LeftUpperArm = "120532277793706",
	LeftLowerArm = "81098918391993",
	LeftUpperLeg = "114880087741935",
	LeftLowerLeg = "94744210556564",
} :: { [string]: string }
-- (Every vertex's texture coordinate is the image's middle: the Humanoid paints body colours
-- through a texture it composites from the parts' UVs, and build 27's meshes, with no UVs, each
-- showed a blend of the neighbouring parts' colours - the left arm came out half shirt.)
Body.SkinModel = 92655860146869

local skinTemplates: { [string]: MeshPart }? = nil

-- One MeshPart from a mesh id, colliding as a box.
local function makeMeshPart(id: string): MeshPart?
	local ok, result = pcall(function()
		return game:GetService("AssetService"):CreateMeshPartAsync(Content.fromAssetId(tonumber(id) :: number), {
			CollisionFidelity = Enum.CollisionFidelity.Box,
			RenderFidelity = Enum.RenderFidelity.Automatic,
		})
	end)
	if ok and typeof(result) == "Instance" and result:IsA("MeshPart") then
		return result
	end
	warn("[Knuckledust] skinned mesh", id, "didn't load:", result)
	return nil
end

-- The uploaded model itself, as a fallback (its MeshParts collide by their hulls).
local function fromModel(): { [string]: MeshPart }?
	local ok, model = pcall(function()
		return game:GetService("InsertService"):LoadAsset(Body.SkinModel)
	end)
	if not (ok and model) then
		return nil
	end
	local out: { [string]: MeshPart } = {}
	for name in Body.SkinMeshes do
		local mp = model:FindFirstChild(`KD_{name}`, true)
		if not (mp and mp:IsA("MeshPart")) then
			model:Destroy()
			return nil
		end
		for _, d in mp:GetChildren() do
			d:Destroy() -- the importer's Motor6Ds
		end
		mp.Parent = nil
		out[name] = mp
	end
	model:Destroy()
	return out
end

-- Server, once at start (yields a moment): makes the skinned block templates. Returns whether
-- bodies will be skinned. Every block or none: a block's mesh needs its neighbours' joints.
function Body.LoadSkins(): boolean
	if skinTemplates or not RunService:IsServer() then
		return skinTemplates ~= nil
	end
	local made: { [string]: MeshPart } = {}
	local pending = 0
	for name, id in Body.SkinMeshes do
		pending += 1
		task.spawn(function()
			local mp = makeMeshPart(id)
			if mp then
				made[name] = mp
			end
			pending -= 1
		end)
	end
	local deadline = os.clock() + 10
	while pending > 0 and os.clock() < deadline do
		task.wait(0.05)
	end
	local complete = true
	for name in Body.SkinMeshes do
		if not made[name] then
			complete = false
		end
	end
	if not complete then
		local loaded = fromModel()
		if loaded then
			made = loaded
			complete = true
		end
	end
	if complete then
		for name, mp in made do
			mp.Name = name
			mp.Anchored = false
			mp.Material = Enum.Material.SmoothPlastic
		end
		skinTemplates = made
	else
		warn("[Knuckledust] skinned body meshes didn't load; fighters use rounded blocks")
	end
	return complete
end

function Body.Skinned(): boolean
	return skinTemplates ~= nil
end

-- Options ------------------------------------------------------------------------------------

export type Colors = {
	head: Color3,
	upperTorso: Color3,
	lowerTorso: Color3,
	leftArm: Color3,
	rightArm: Color3,
	leftLeg: Color3,
	rightLeg: Color3,
}

export type Clothing = {
	shirt: string?, -- classic shirt template (image)
	pants: string?, -- classic pants template (image)
	graphic: string?, -- T-shirt image
}

export type Options = {
	name: string,
	colors: Colors,
	head: BasePart?, -- prepared head (the player's own); default is a classic head shape
	face: string?, -- decal texture for the default head
	clothing: Clothing?,
	accessories: { Accessory }?,
	height: number?, -- proportions (Body.Dims): 1 is the standard body
	width: number?,
}

-- Plain outfit colours: skin (head and arms), a top (chest) and trousers (hips and legs).
function Body.Colors(skin: Color3, top: Color3, pants: Color3): Colors
	return {
		head = skin,
		upperTorso = top,
		lowerTorso = pants,
		leftArm = skin,
		rightArm = skin,
		leftLeg = pants,
		rightLeg = pants,
	}
end

-- Building -----------------------------------------------------------------------------------

local HEAD_ATTACHMENTS: { [string]: CFrame } = {
	HatAttachment = CFrame.new(0, HEAD.Y / 2, 0),
	HairAttachment = CFrame.new(0, HEAD.Y / 2, 0),
	FaceFrontAttachment = CFrame.new(0, 0, -HEAD.Z / 2),
	FaceCenterAttachment = CFrame.identity,
}

-- Accessory attachment points on the body (same names as R15, so avatar accessories fit).
local function bodyAttachments(d: Dims): { { any } }
	return {
		{ "UpperTorso", "NeckAttachment", Vector3.new(0, d.upperTorso / 2, 0) },
		{ "UpperTorso", "BodyFrontAttachment", Vector3.new(0, 0, -d.depth / 2) },
		{ "UpperTorso", "BodyBackAttachment", Vector3.new(0, 0, d.depth / 2) },
		{ "UpperTorso", "LeftCollarAttachment", Vector3.new(-d.torsoW / 2, d.upperTorso / 2, 0) },
		{ "UpperTorso", "RightCollarAttachment", Vector3.new(d.torsoW / 2, d.upperTorso / 2, 0) },
		{ "LowerTorso", "WaistCenterAttachment", Vector3.new(0, -d.lowerTorso / 2 + 0.2, 0) },
		{ "LowerTorso", "WaistFrontAttachment", Vector3.new(0, -d.lowerTorso / 2 + 0.2, -d.depth / 2) },
		{ "LowerTorso", "WaistBackAttachment", Vector3.new(0, -d.lowerTorso / 2 + 0.2, d.depth / 2) },
		{ "LeftUpperArm", "LeftShoulderAttachment", Vector3.new(0, d.upperArm / 2, 0) },
		{ "RightUpperArm", "RightShoulderAttachment", Vector3.new(0, d.upperArm / 2, 0) },
		{ "LeftLowerArm", "LeftGripAttachment", Vector3.new(0, -d.lowerArm / 2, 0) },
		{ "RightLowerArm", "RightGripAttachment", Vector3.new(0, -d.lowerArm / 2, 0) },
		{ "LeftLowerLeg", "LeftFootAttachment", Vector3.new(0, -d.lowerLeg / 2, 0) },
		{ "RightLowerLeg", "RightFootAttachment", Vector3.new(0, -d.lowerLeg / 2, 0) },
	}
end

local function part(model: Model, name: string, size: Vector3, color: Color3): BasePart
	local template = skinTemplates and skinTemplates[name]
	local p: BasePart
	if template then
		p = template:Clone()
	else
		local block = Instance.new("Part")
		block.TopSurface = Enum.SurfaceType.Smooth
		block.BottomSurface = Enum.SurfaceType.Smooth
		p = block
	end
	p.Name = name
	p.Size = size
	p.Color = color
	p.Material = Enum.Material.SmoothPlastic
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

-- The classic rounded head (an R6 head mesh on a head-sized part).
local function classicHead(model: Model, color: Color3, face: string?): BasePart
	local h = part(model, "Head", HEAD, color)
	local mesh = Instance.new("SpecialMesh")
	mesh.MeshType = Enum.MeshType.Head
	mesh.Scale = HEAD
	mesh.Parent = h
	local decal = Instance.new("Decal")
	decal.Name = "face"
	decal.Face = Enum.NormalId.Front
	decal.Texture = face or "rbxasset://textures/face.png"
	decal.Parent = h
	for name, cf in HEAD_ATTACHMENTS do
		local a = Instance.new("Attachment")
		a.Name = name
		a.CFrame = cf
		a.Parent = h
	end
	return h
end

-- Fits an avatar accessory onto the body by its attachment (the same names as R15). Layered
-- (3D) clothing can't fit blocks and is dropped, as are accessories with nowhere to go.
local function attachAccessory(model: Model, acc: Accessory)
	local handle = acc:FindFirstChild("Handle")
	if not (handle and handle:IsA("BasePart")) or handle:FindFirstChildOfClass("WrapLayer") then
		acc:Destroy()
		return
	end
	for _, d in handle:GetChildren() do
		if d:IsA("JointInstance") or d:IsA("WeldConstraint") or d:IsA("RigidConstraint") then
			d:Destroy()
		end
	end
	for _, a in handle:GetChildren() do
		if not a:IsA("Attachment") then
			continue
		end
		for _, p in model:GetChildren() do
			local target = if p:IsA("BasePart") then p:FindFirstChild(a.Name) else nil
			if target and target:IsA("Attachment") then
				local w = Instance.new("Weld")
				w.Name = "AccessoryWeld"
				w.Part0 = handle
				w.Part1 = p :: BasePart
				w.C0 = a.CFrame
				w.C1 = target.CFrame
				w.Parent = handle
				handle.Anchored = false
				handle.CFrame = (p :: BasePart).CFrame * target.CFrame * a.CFrame:Inverse()
				acc.Parent = model
				return
			end
		end
	end
	acc:Destroy()
end

function Body.Build(o: Options): Model
	local model = Instance.new("Model")
	model.Name = o.name
	local c = o.colors
	local d = Body.Dims(o.height, o.width)
	model:SetAttribute("KD_Height", d.height)
	model:SetAttribute("KD_Width", d.width)
	local sizes = d.sizes

	local root = part(model, "HumanoidRootPart", Vector3.new(ROOT.X * d.width, ROOT.Y * d.height, ROOT.Z * d.width), c.upperTorso)
	root.Transparency = 1
	model.PrimaryPart = root

	local lower = part(model, "LowerTorso", sizes.LowerTorso, c.lowerTorso)
	local upper = part(model, "UpperTorso", sizes.UpperTorso, c.upperTorso)

	local head: BasePart
	if o.head then
		head = o.head
		head.Name = "Head"
		head.Anchored = false
		head.Parent = model
	else
		head = classicHead(model, c.head, o.face)
	end
	-- the neck sits on the shoulders' top (an avatar head says where its neck is)
	local neckAtt = head:FindFirstChild("NeckRigAttachment")
	local neckC1 = if neckAtt and neckAtt:IsA("Attachment") then CFrame.new(neckAtt.Position) else v(0, -head.Size.Y / 2, 0)

	for _, side in { "Right", "Left" } do
		local sx = if side == "Right" then 1 else -1
		local armColor = if side == "Right" then c.rightArm else c.leftArm
		local legColor = if side == "Right" then c.rightLeg else c.leftLeg
		-- arms hang beside the chest, tops flush with the shoulders
		local ua = part(model, `{side}UpperArm`, sizes[`{side}UpperArm`], armColor)
		local la = part(model, `{side}LowerArm`, sizes[`{side}LowerArm`], armColor)
		motor(`{side}Shoulder`, upper, ua, v((d.torsoW + d.arm) / 2 * sx, d.upperTorso / 2 - d.shoulderPivot, 0), v(0, d.upperArm / 2 - d.shoulderPivot, 0))
		motor(`{side}Elbow`, ua, la, v(0, -d.upperArm / 2, 0), v(0, d.lowerArm / 2, 0))
		-- legs under the hips, side by side
		local ul = part(model, `{side}UpperLeg`, sizes[`{side}UpperLeg`], legColor)
		local ll = part(model, `{side}LowerLeg`, sizes[`{side}LowerLeg`], legColor)
		motor(`{side}Hip`, lower, ul, v(d.torsoW / 4 * sx, -d.lowerTorso / 2, 0), v(0, d.upperLeg / 2, 0))
		motor(`{side}Knee`, ul, ll, v(0, -d.upperLeg / 2, 0), v(0, d.lowerLeg / 2, 0))
	end
	motor("Root", root, lower, v(0, d.rootToPelvis, 0), CFrame.identity)
	motor("Waist", lower, upper, v(0, d.lowerTorso / 2, 0), v(0, -d.upperTorso / 2, 0))
	motor("Neck", upper, head, v(0, d.upperTorso / 2, 0), neckC1)

	for name in SIZES do
		local p = model:FindFirstChild(name)
		if p and p:IsA("BasePart") then
			Body.Round(p)
		end
	end

	for _, a in bodyAttachments(d) do
		local p = model:FindFirstChild(a[1])
		if p then
			local att = Instance.new("Attachment")
			att.Name = a[2]
			att.Position = a[3]
			att.Parent = p
		end
	end

	-- place every part at its rest position (Motor6Ds would do this once simulated, but
	-- viewport copies and PivotTo need sensible CFrames straight away)
	root.CFrame = CFrame.new(0, d.rootHeight, 0)
	local placed: { [BasePart]: boolean } = { [root] = true }
	local motors = {}
	for _, inst in model:GetDescendants() do
		if inst:IsA("Motor6D") then
			table.insert(motors, inst)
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

	if o.clothing then
		Body.Dress(model, o.clothing)
	end
	local accessories: { Accessory } = o.accessories or {}
	for _, acc in accessories do
		attachAccessory(model, acc)
	end

	local humanoid = Instance.new("Humanoid")
	humanoid.RigType = Enum.HumanoidRigType.R15
	humanoid.HipHeight = d.hipHeight
	humanoid.AutomaticScalingEnabled = false
	humanoid.RequiresNeck = false
	humanoid.BreakJointsOnDeath = false
	humanoid.Parent = model
	Body.Prepare(model)
	return model
end

-- Clothing -----------------------------------------------------------------------------------
-- Classic clothing templates (585 x 559) shown the way R6 shows them: each face of the torso, arms
-- and legs shows its square of the template, split between the two parts of a limb at the joint.
-- Pants go on first, the shirt over them, a T-shirt on the chest last.
--
-- A skinned body wears its clothes wrapped (Config.ClothWrap 2): each square is a Texture on the
-- block's face. On a MeshPart a Texture lies on the mesh's own surface, so it covers the rounded
-- edges and bends with the skin: where a joint stretches (the waist leaning over, a thigh lifted
-- to sit) the cloth stretches with it instead of the skin showing through a gap. A Texture repeats
-- from the middle of the face on a mesh part, so its tile size sets the picture's scale and its
-- offset picks the square of the template that lands on the face.
--
-- Rounded-block bodies (and ClothWrap 0) get flat pictures instead: a SurfaceGui on each face with
-- the square cropped out of the template, stretched out to the box's edge so no skin shows along
-- the bevels (a flat picture can't bend round the curve or a joint).

local TEMPLATE = Vector2.new(585, 559)
type Rect = { number } -- x, y, w, h in template pixels

local TORSO_RECTS: { [string]: Rect } = {
	Top = { 231, 8, 128, 64 },
	Front = { 231, 74, 128, 128 },
	Bottom = { 231, 204, 128, 64 },
	Right = { 165, 74, 64, 128 },
	Left = { 361, 74, 64, 128 },
	Back = { 427, 74, 128, 128 },
}
local LIMB_RECTS: { [string]: { [string]: Rect } } = {
	Right = {
		Top = { 217, 289, 64, 64 },
		Bottom = { 217, 485, 64, 64 },
		Left = { 19, 355, 64, 128 },
		Back = { 85, 355, 64, 128 },
		Right = { 151, 355, 64, 128 },
		Front = { 217, 355, 64, 128 },
	},
	Left = {
		Top = { 308, 289, 64, 64 },
		Bottom = { 308, 485, 64, 64 },
		Front = { 308, 355, 64, 128 },
		Left = { 374, 355, 64, 128 },
		Back = { 440, 355, 64, 128 },
		Right = { 506, 355, 64, 128 },
	},
}
local SIDE_FACES = { "Front", "Back", "Left", "Right" }

type Layer = { image: string, rects: { [string]: Rect }, sheet: Vector2 }

-- A face's width and height (studs) as it is seen.
local function faceSize(p: BasePart, face: string): (number, number)
	local size = p.Size
	if face == "Left" or face == "Right" then
		return size.Z, size.Y
	elseif face == "Top" or face == "Bottom" then
		return size.X, size.Z
	end
	return size.X, size.Y
end

-- The picture area of a face: a SurfaceGui covering the whole face (bevels included).
local function faceGui(p: BasePart, face: string): GuiObject
	local name = `KD_Cloth{face}`
	local g = p:FindFirstChild(name)
	local area = g and g:FindFirstChild("Area")
	if g and g:IsA("SurfaceGui") and area and area:IsA("Frame") then
		return area
	end
	local s = Instance.new("SurfaceGui")
	s.Name = name
	s.Face = (Enum.NormalId :: any)[face]
	s.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	s.PixelsPerStud = 48
	s.LightInfluence = 1
	s.ClipsDescendants = true
	local f = Instance.new("Frame")
	f.Name = "Area"
	f.BackgroundTransparency = 1
	f.BorderSizePixel = 0
	f.ClipsDescendants = true
	f.Size = UDim2.fromScale(1, 1)
	f.Parent = s
	s.Parent = p
	return f
end

-- Rows v0..v1 (0 = top, 1 = bottom) of a rectangle of a sheet, in sheet pixels: x, y, w, h.
local function rows(r: Rect, v0: number, v1: number): (number, number, number, number)
	return r[1], r[2] + r[4] * v0, r[3], r[4] * (v1 - v0)
end

-- Flat: shows rows v0..v1 of a rectangle of an image across a face's SurfaceGui.
local function flatCrop(p: BasePart, face: string, image: string, sheet: Vector2, r: Rect, v0: number, v1: number, z: number)
	local x, top, w, h = rows(r, v0, v1)
	local img = Instance.new("ImageLabel")
	img.Name = "Layer"
	img.BackgroundTransparency = 1
	img.BorderSizePixel = 0
	img.Image = image
	img.Size = UDim2.fromScale(sheet.X / w, sheet.Y / h)
	img.Position = UDim2.fromScale(-x / w, -top / h)
	img.ZIndex = z
	img.Parent = faceGui(p, face)
end

-- Where a Texture's tiling has to start for sheet pixel `px` to sit at the face's near edge (U:
-- left, V: top): the tile starts from the middle of the face (a mesh part), `span` studs across
-- the face show `pixels` pixels. Config.ClothFlip reverses the sign.
function Body.WrapOffset(px: number, pixels: number, span: number, tile: number): number
	local sign = if Config.ClothFlip >= 0.5 then -1 else 1
	return (sign * (px * span / pixels + span / 2)) % tile
end

-- Wrapped: a Texture on a face showing rows v0..v1 of a rectangle of an image, laid on the mesh.
local function wrapCrop(p: BasePart, face: string, image: string, sheet: Vector2, r: Rect, v0: number, v1: number, z: number)
	local x, top, w, h = rows(r, v0, v1)
	local fw, fh = faceSize(p, face)
	local t = Instance.new("Texture")
	t.Name = `KD_ClothWrap{face}`
	t.Face = (Enum.NormalId :: any)[face]
	t.Texture = image
	t.StudsPerTileU = fw * sheet.X / w
	t.StudsPerTileV = fh * sheet.Y / h
	t.OffsetStudsU = Body.WrapOffset(x, w, fw, t.StudsPerTileU)
	t.OffsetStudsV = Body.WrapOffset(top, h, fh, t.StudsPerTileV)
	t.ZIndex = z
	t.Parent = p
end

-- Which ways a part shows clothing: flat pictures, wrapped textures (only on a skinned block).
local function clothModes(p: BasePart): (boolean, boolean)
	local mode = math.floor(Config.ClothWrap + 0.5)
	if not p:IsA("MeshPart") then
		return true, false
	end
	return mode <= 1, mode >= 1
end

local function crop(p: BasePart, face: string, image: string, sheet: Vector2, r: Rect, v0: number, v1: number, z: number)
	local flat, wrap = clothModes(p)
	if flat then
		flatCrop(p, face, image, sheet, r, v0, v1, z)
	end
	if wrap then
		wrapCrop(p, face, image, sheet, r, v0, v1, z)
	end
end

-- Paints one body region (torso, an arm or a leg) split over its two parts: the upper part shows
-- the top `split` of each side and the region's top, the lower part the rest and its bottom.
local function paintRegion(upperPart: BasePart?, lowerPart: BasePart?, split: number, layers: { Layer }, showTop: boolean, showBottom: boolean)
	for z, layer in layers do
		for _, face in SIDE_FACES do
			local r = layer.rects[face]
			if r then
				if upperPart then
					crop(upperPart, face, layer.image, layer.sheet, r, 0, split, z)
				end
				if lowerPart then
					crop(lowerPart, face, layer.image, layer.sheet, r, split, 1, z)
				end
			end
		end
		if showTop and upperPart and layer.rects.Top then
			crop(upperPart, "Top", layer.image, layer.sheet, layer.rects.Top, 0, 1, z)
		end
		if showBottom and lowerPart and layer.rects.Bottom then
			crop(lowerPart, "Bottom", layer.image, layer.sheet, layer.rects.Bottom, 0, 1, z)
		end
	end
end

local function child(model: Model, name: string): BasePart?
	local p = model:FindFirstChild(name)
	return if p and p:IsA("BasePart") then p else nil
end

local CLOTHED = { "UpperTorso", "LowerTorso" }
for _, side in { "Right", "Left" } do
	for _, kind in { "UpperArm", "LowerArm", "UpperLeg", "LowerLeg" } do
		table.insert(CLOTHED, side .. kind)
	end
end

-- Paints classic clothing onto a body built by Body.Build (anything painted before comes off
-- first). The templates are kept on the model, so Body.Redress can paint them again.
function Body.Dress(model: Model, clothing: Clothing)
	for _, name in CLOTHED do
		local p = child(model, name)
		if p then
			for _, c in p:GetChildren() do
				if string.sub(c.Name, 1, 8) == "KD_Cloth" then
					c:Destroy()
				end
			end
		end
	end
	model:SetAttribute("KD_Shirt", clothing.shirt or "")
	model:SetAttribute("KD_Pants", clothing.pants or "")
	model:SetAttribute("KD_Graphic", clothing.graphic or "")

	local upper, lower = child(model, "UpperTorso"), child(model, "LowerTorso")
	local torsoSplit = if upper and lower then upper.Size.Y / (upper.Size.Y + lower.Size.Y) else 0.7
	local torso: { Layer } = {}
	if clothing.pants and clothing.pants ~= "" then
		table.insert(torso, { image = clothing.pants, rects = TORSO_RECTS, sheet = TEMPLATE })
	end
	if clothing.shirt and clothing.shirt ~= "" then
		table.insert(torso, { image = clothing.shirt, rects = TORSO_RECTS, sheet = TEMPLATE })
	end
	if clothing.graphic and clothing.graphic ~= "" then
		-- a T-shirt covers the chest's front, like R6
		table.insert(torso, { image = clothing.graphic, rects = { Front = { 0, 0, 1, 1 } }, sheet = Vector2.new(1, 1) })
	end
	if #torso > 0 then
		-- the hips' underside too: it shows between the legs, and stretches when a thigh lifts
		paintRegion(upper, lower, torsoSplit, torso, true, true)
	end
	for _, side in { "Right", "Left" } do
		if clothing.shirt and clothing.shirt ~= "" then
			local ua, la = child(model, `{side}UpperArm`), child(model, `{side}LowerArm`)
			local split = if ua and la then ua.Size.Y / (ua.Size.Y + la.Size.Y) else 0.5
			paintRegion(ua, la, split, { { image = clothing.shirt, rects = LIMB_RECTS[side], sheet = TEMPLATE } }, true, true)
		end
		if clothing.pants and clothing.pants ~= "" then
			local ul, ll = child(model, `{side}UpperLeg`), child(model, `{side}LowerLeg`)
			local split = if ul and ll then ul.Size.Y / (ul.Size.Y + ll.Size.Y) else 0.5
			paintRegion(ul, ll, split, { { image = clothing.pants, rects = LIMB_RECTS[side], sheet = TEMPLATE } }, false, true)
		end
	end
end

-- Paints a dressed body's clothes again (after the clothing settings change).
function Body.Redress(model: Model)
	local function get(name: string): string?
		local v = model:GetAttribute(name)
		return if type(v) == "string" and v ~= "" then v else nil
	end
	local clothing: Clothing = { shirt = get("KD_Shirt"), pants = get("KD_Pants"), graphic = get("KD_Graphic") }
	if clothing.shirt or clothing.pants or clothing.graphic then
		Body.Dress(model, clothing)
	end
end

-- Hand wraps (a cosmetic) and the icon dummy's boxing gloves: a rounded band around each fist.
-- `color` nil takes them off.
function Body.SetWraps(model: Model, color: Color3?, scale: number?)
	for _, side in { "Left", "Right" } do
		local arm = child(model, `{side}LowerArm`)
		if not arm then
			continue
		end
		local old = arm:FindFirstChild("KD_Wrap")
		if old then
			old:Destroy()
		end
		if not color then
			continue
		end
		local k = scale or 1
		local grow = 0.08 + (k - 1) * 0.8
		local band = Instance.new("Part")
		band.Name = "KD_Wrap"
		band.Size = Vector3.new(arm.Size.X + grow, Body.FistLength * k, arm.Size.Z + grow)
		band.Color = color
		band.Material = Enum.Material.Fabric
		band.CanCollide = false
		band.CanQuery = false
		band.CanTouch = false
		band.Massless = true
		band.CollisionGroup = Body.GhostGroup
		Body.Round(band) -- (a squashed, fully rounded block: a band)
		local offset = CFrame.new(0, -arm.Size.Y / 2 + band.Size.Y / 2 - 0.02 - (k - 1) * 0.3, 0)
		band.CFrame = arm.CFrame * offset
		local w = Instance.new("Weld")
		w.Name = "KD_WrapWeld"
		w.Part0 = arm
		w.Part1 = band
		w.C0 = offset
		w.Parent = band
		band.Parent = arm
	end
end

-- Collisions ---------------------------------------------------------------------------------

-- Server only. Body parts collide with the world, with other fighters and with their own other
-- limbs (Ragdoll.Setup adds NoCollisionConstraints between joint neighbours). Queries in KD_Hit
-- find every body part; queries in KD_Probe see only the world.
local groupsReady = false
function Body.SetupCollisionGroups()
	if groupsReady or not RunService:IsServer() then
		return
	end
	groupsReady = true
	local PhysicsService = game:GetService("PhysicsService")
	local all = { Body.Group, Body.HitGroup, Body.RagGroup, Body.ChipGroup, Body.GhostGroup, Body.ProbeGroup }
	for _, g in all do
		if not PhysicsService:IsCollisionGroupRegistered(g) then
			PhysicsService:RegisterCollisionGroup(g)
		end
	end
	for _, g in { Body.Group, Body.RagGroup } do
		PhysicsService:CollisionGroupSetCollidable(g, "Default", true)
		PhysicsService:CollisionGroupSetCollidable(g, Body.Group, true)
		PhysicsService:CollisionGroupSetCollidable(g, Body.RagGroup, true)
		PhysicsService:CollisionGroupSetCollidable(g, Body.HitGroup, true)
	end
	for _, g in all do
		PhysicsService:CollisionGroupSetCollidable(Body.ChipGroup, g, false)
		PhysicsService:CollisionGroupSetCollidable(Body.GhostGroup, g, false)
		PhysicsService:CollisionGroupSetCollidable(Body.ProbeGroup, g, false)
	end
	PhysicsService:CollisionGroupSetCollidable(Body.GhostGroup, "Default", false)
	PhysicsService:CollisionGroupSetCollidable(Body.ProbeGroup, "Default", true)
end

-- Collision and mass setup shared by every fighter body (Ragdoll.Setup gives a fighter's limbs
-- their weight and collisions; until then, and for display copies, they are weightless and
-- don't collide). The HumanoidRootPart never collides: it rides the pelvis.
function Body.Prepare(model: Model)
	Body.SetupCollisionGroups()
	for _, d in model:GetDescendants() do
		if d:IsA("BasePart") then
			if d.Name == "HumanoidRootPart" and d.Parent == model then
				d.Transparency = 1
				d.CanCollide = false
				d.Massless = true
				d.CollisionGroup = Body.GhostGroup
				model.PrimaryPart = d
			else
				d.CanCollide = false
				d.CanTouch = false
				d.Massless = true
				d.CollisionGroup = Body.Group
				if d.Parent ~= model then
					d.CanQuery = false -- accessory handles, wraps: never hit targets, never collide
					d.CollisionGroup = Body.GhostGroup
				end
			end
		end
	end
end

-- Avatars ------------------------------------------------------------------------------------

-- Forces the classic head and standard scale on a description (the body itself is always our
-- block body). Clothing, face, accessories and colours are kept.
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

-- Builds a fighter from a HumanoidDescription: Roblox builds the avatar, and its head (with face,
-- hats and hair), accessories, body colours and classic clothing go onto our block body.
-- `colors` overrides the description's body colours (bots); `height` and `width` are the body's
-- proportions (Body.Dims). Returns nil if Roblox can't build
-- the avatar right now; callers fall back to Body.Build.
function Body.FromDescription(desc: HumanoidDescription, name: string, colors: Colors?, height: number?, width: number?): Model?
	Body.Classic(desc)
	local ok, result = pcall(function()
		return Players:CreateHumanoidModelFromDescription(desc, Enum.HumanoidRigType.R15)
	end)
	if not ok or not result then
		warn("[Knuckledust] couldn't build avatar:", result)
		return nil
	end
	local avatar = result :: Model
	local head = avatar:FindFirstChild("Head")
	if not (head and head:IsA("BasePart")) then
		avatar:Destroy()
		return nil
	end
	local function template(class: string, prop: string): string?
		local c = avatar:FindFirstChildOfClass(class)
		local value = c and (c :: any)[prop]
		return if type(value) == "string" and value ~= "" then value else nil
	end
	local clothing: Clothing = {
		shirt = template("Shirt", "ShirtTemplate"),
		pants = template("Pants", "PantsTemplate"),
		graphic = template("ShirtGraphic", "Graphic"),
	}
	local accessories: { Accessory } = {}
	for _, c in avatar:GetChildren() do
		if c:IsA("Accessory") then
			c.Parent = nil
			table.insert(accessories, c)
		end
	end
	head.Parent = nil
	for _, d in head:GetDescendants() do
		-- joints and rig pieces that tied it to the avatar's torso
		if d:IsA("JointInstance") or d:IsA("Constraint") or d:IsA("WrapTarget") or d:IsA("Script") or d:IsA("LocalScript") then
			d:Destroy()
		end
	end
	head.Color = if colors then colors.head else desc.HeadColor
	local model = Body.Build({
		name = name,
		colors = colors or {
			head = desc.HeadColor,
			upperTorso = desc.TorsoColor,
			lowerTorso = desc.TorsoColor,
			leftArm = desc.LeftArmColor,
			rightArm = desc.RightArmColor,
			leftLeg = desc.LeftLegColor,
			rightLeg = desc.RightLegColor,
		},
		head = head,
		clothing = clothing,
		accessories = accessories,
		height = height,
		width = width,
	})
	avatar:Destroy()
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

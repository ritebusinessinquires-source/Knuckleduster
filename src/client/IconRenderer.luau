--!strict
-- Renders pose icons into ViewportFrames: the server's cartoony "KD_IconDummy" posed with
-- PoseFK, a black see-through silhouette as the target and a burst where the strike lands.
-- Each icon scene is built once and cloned into every frame that shows it.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Body = require(Shared.Body)
local Icons = require(Shared.Icons)
local PoseFK = require(Shared.PoseFK)

local IconRenderer = {}

local scenes: { [string]: Model } = {}
local template: Model? = nil

local ROOT_Y = Body.RootHeight
local SILHOUETTE_POSE = {
	RightShoulder = Vector3.new(8, 0, 6),
	RightElbow = Vector3.new(10),
	LeftShoulder = Vector3.new(8, 0, -6),
	LeftElbow = Vector3.new(10),
	RightHip = Vector3.new(0, 0, 4),
	RightKnee = Vector3.new(-5),
	LeftHip = Vector3.new(0, 0, -4),
	LeftKnee = Vector3.new(-5),
}

local function getTemplate(): Model?
	if template then
		return template
	end
	local t = ReplicatedStorage:FindFirstChild("KD_IconDummy")
	if t and t:IsA("Model") then
		template = t
	end
	return template
end

local function freshRig(): PoseFK.Rig?
	local t = getTemplate()
	if not t then
		return nil
	end
	local m = t:Clone()
	return PoseFK.Prepare(m)
end

local function makeSilhouette(rig: PoseFK.Rig)
	for _, d in rig.model:GetDescendants() do
		if d:IsA("BasePart") then
			d.Color = Color3.new(0, 0, 0)
			d.Material = Enum.Material.SmoothPlastic
			d.Transparency = if d.Name == "HumanoidRootPart" then 1 else 0.45
		elseif d:IsA("Decal") or d:IsA("Accessory") or d:IsA("Clothing") or d:IsA("SurfaceGui") then
			d:Destroy()
		end
	end
end

local function burst(parent: Instance, at: Vector3, facing: Vector3)
	local cf = CFrame.lookAt(at, at + facing)
	for i = 0, 2 do
		local p = Instance.new("Part")
		p.Anchored = true
		p.CanCollide = false
		p.CanQuery = false
		p.Material = Enum.Material.Neon
		p.Color = if i == 2 then Color3.fromRGB(255, 255, 255) else Color3.fromRGB(255, 205, 40)
		p.Size = if i == 2 then Vector3.new(0.45, 0.45, 0.2) else Vector3.new(1.3, 0.35, 0.1)
		p.CFrame = cf * CFrame.Angles(0, 0, math.rad(i * 60 + 15))
		p.Parent = parent
	end
end

local function buildScene(id: string): Model?
	local icon = Icons.ById[id] or Icons.ById[Icons.Default]
	local rig = freshRig()
	if not rig then
		return nil
	end
	local scene = Instance.new("Model")
	scene.Name = `Icon_{icon.id}`
	rig.model.Parent = scene
	local rootCf = CFrame.new(0, ROOT_Y + (icon.raise or 0), 0)
		* CFrame.Angles(0, math.rad(icon.yaw or 0), 0)
		* CFrame.Angles(math.rad(-(icon.lean or 0)), 0, 0)
		* CFrame.Angles(0, 0, math.rad(icon.tilt or 0))
	PoseFK.Apply(rig, icon.pose, rootCf)

	local dist = icon.dist or 3
	if icon.target then
		local target = freshRig()
		if target then
			makeSilhouette(target)
			local cf
			if icon.target == "Down" then
				-- lying face up, head toward the attacker (seen side-on by the camera)
				cf = CFrame.new(0, 0.52, -dist) * CFrame.Angles(math.rad(90), 0, 0)
			else
				local recoil = if icon.hit then 12 else 0
				cf = CFrame.new(0, ROOT_Y, -dist) * CFrame.Angles(0, math.rad(180), 0) * CFrame.Angles(math.rad(-recoil), 0, 0)
			end
			PoseFK.Apply(target, SILHOUETTE_POSE, cf)
			target.model.Parent = scene
		end
	end
	if icon.hit and icon.striker then
		local part = rig.model:FindFirstChild(icon.striker)
		if part and part:IsA("BasePart") then
			local tip = (Body.Tip(part)).Position -- (the fist or the foot)
			local toward = Vector3.new(0, ROOT_Y, -dist) - tip
			toward = if toward.Magnitude > 0.01 then toward.Unit else Vector3.new(0, 0, -1)
			burst(scene, tip + toward * 0.45, toward)
		end
	end
	local floor = Instance.new("Part")
	floor.Anchored = true
	floor.Shape = Enum.PartType.Cylinder
	floor.Size = Vector3.new(0.2, 7, 7)
	floor.CFrame = CFrame.new(0, -0.1, -dist / 2) * CFrame.Angles(0, 0, math.rad(90))
	floor.Color = Color3.fromRGB(70, 86, 130) -- (slate, like the cards)
	floor.Material = Enum.Material.SmoothPlastic
	floor.Transparency = 0.3
	floor.Parent = scene
	scene:SetAttribute("Dist", dist)
	return scene
end

local function sceneFor(id: string): Model?
	local s = scenes[id]
	if s then
		return s
	end
	local built = buildScene(id)
	if built then
		scenes[id] = built
	end
	return built
end

-- Shows `iconId` in `vp` (replaces whatever it showed).
function IconRenderer.Set(vp: ViewportFrame, iconId: string?)
	local id = if iconId and Icons.ById[iconId] then iconId else Icons.Default
	if vp:GetAttribute("IconId") == id and vp:FindFirstChild("Scene") then
		return
	end
	vp:SetAttribute("IconId", id)
	local old = vp:FindFirstChild("Scene")
	if old then
		old:Destroy()
	end
	local cam = vp:FindFirstChild("IconCam") :: Camera?
	if not cam then
		local c = Instance.new("Camera")
		c.Name = "IconCam"
		c.FieldOfView = 38
		c.Parent = vp
		vp.CurrentCamera = c
		cam = c
	end
	local scene = sceneFor(id)
	if not scene then
		-- template not replicated yet: retry shortly
		task.delay(1, function()
			if vp.Parent and vp:GetAttribute("IconId") == id and not vp:FindFirstChild("Scene") then
				vp:SetAttribute("IconId", nil)
				IconRenderer.Set(vp, id)
			end
		end)
		return
	end
	local copy = scene:Clone()
	copy.Name = "Scene"
	copy.Parent = vp
	local dist = (scene:GetAttribute("Dist") or 3) :: number
	local center = Vector3.new(0, Body.Height / 2, -dist / 2)
	local camPos = center + Vector3.new(10.5, 1.7, 1.8 - dist * 0.15)
	;(cam :: Camera).CFrame = CFrame.lookAt(camPos, center)
end

-- For animated previews (client/MovesPanel): a fresh posable dummy (nil until the server's
-- template has replicated), a see-through target and the pose it stands in.
IconRenderer.FreshRig = freshRig
IconRenderer.MakeSilhouette = makeSilhouette
IconRenderer.SilhouettePose = SILHOUETTE_POSE

-- A ready-to-parent icon frame.
function IconRenderer.Create(iconId: string?, props: { [string]: any }?): ViewportFrame
	local vp = Instance.new("ViewportFrame")
	vp.BackgroundColor3 = Color3.fromRGB(24, 40, 66) -- (the navy of the menu's wells)
	vp.BackgroundTransparency = 0
	vp.Ambient = Color3.fromRGB(170, 170, 180)
	vp.LightColor = Color3.fromRGB(255, 250, 240)
	vp.LightDirection = Vector3.new(-1, -2, -1)
	vp.BorderSizePixel = 0
	if props then
		for k, v in props do
			(vp :: any)[k] = v
		end
	end
	IconRenderer.Set(vp, iconId)
	return vp
end

return IconRenderer

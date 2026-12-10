--!strict
-- Builds the arenas from code at server start: Pit, Rooftop, Bar and the Training gym.
-- Keeping maps in code means the place file stays tiny and every map is reviewable in git.

local ServerStorage = game:GetService("ServerStorage")
local Workspace = game:GetService("Workspace")

local MapBuilder = {}

export type MapInfo = {
	name: string,
	display: string,
	spawns: { CFrame },
	center: Vector3,
	model: Model,
}

MapBuilder.Maps = {} :: { [string]: MapInfo }
MapBuilder.Order = { "Pit", "Rooftop", "Bar" }
MapBuilder.Training = nil :: MapInfo?
MapBuilder.DummySpots = {} :: { CFrame }
MapBuilder.BotSpot = CFrame.new()

local root: Folder

local function part(parent: Instance, props: { [string]: any }): BasePart
	local class = props.Class or "Part"
	local p = Instance.new(class) :: BasePart
	p.Anchored = true
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	for k, v in props do
		if k ~= "Class" then
			(p :: any)[k] = v
		end
	end
	p.Parent = parent
	return p
end

local function wall(parent: Instance, cf: CFrame, size: Vector3)
	part(parent, { Name = "Boundary", CFrame = cf, Size = size, Transparency = 1, CanCollide = true, CastShadow = false })
end

local function ring(center: Vector3, radius: number, count: number, y: number): { CFrame }
	local out = {}
	for i = 1, count do
		local a = (i / count) * math.pi * 2
		local pos = center + Vector3.new(math.cos(a) * radius, y, math.sin(a) * radius)
		table.insert(out, CFrame.lookAt(pos, Vector3.new(center.X, pos.Y, center.Z)))
	end
	return out
end

local function sign(parent: Instance, cf: CFrame, text: string, color: Color3)
	local board = part(parent, {
		Name = "Sign",
		CFrame = cf,
		Size = Vector3.new(18, 5, 0.6),
		Color = Color3.fromRGB(35, 30, 28),
		Material = Enum.Material.WoodPlanks,
	})
	local gui = Instance.new("SurfaceGui")
	gui.Face = Enum.NormalId.Front
	gui.PixelsPerStud = 40
	gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	gui.Parent = board
	local label = Instance.new("TextLabel")
	label.BackgroundTransparency = 1
	label.Size = UDim2.fromScale(1, 1)
	label.Font = Enum.Font.GothamBlack
	label.TextScaled = true
	label.TextColor3 = color
	label.Text = text
	label.Parent = gui
end

local function torch(parent: Instance, pos: Vector3)
	part(parent, { Name = "Post", Size = Vector3.new(1, 7, 1), CFrame = CFrame.new(pos + Vector3.new(0, 3.5, 0)), Color = Color3.fromRGB(90, 60, 40), Material = Enum.Material.Wood })
	local flame = part(parent, {
		Name = "Flame",
		Size = Vector3.new(1.2, 1.2, 1.2),
		CFrame = CFrame.new(pos + Vector3.new(0, 7.6, 0)),
		Color = Color3.fromRGB(255, 150, 60),
		Material = Enum.Material.Neon,
		CanCollide = false,
	})
	local light = Instance.new("PointLight")
	light.Color = Color3.fromRGB(255, 170, 90)
	light.Range = 22
	light.Brightness = 1.6
	light.Parent = flame
	local fire = Instance.new("Fire")
	fire.Size = 3
	fire.Heat = 4
	fire.Parent = flame
end

-- Pit: small sand circle, no edges; the default map -----------------------------------------
local function buildPit(): MapInfo
	local center = Vector3.new(0, 0, 0)
	local model = Instance.new("Model")
	model.Name = "Pit"
	part(model, { Name = "Ground", Size = Vector3.new(240, 2, 240), CFrame = CFrame.new(center + Vector3.new(0, -1, 0)), Color = Color3.fromRGB(120, 96, 70), Material = Enum.Material.Ground })
	part(model, {
		Class = "Part",
		Name = "Sand",
		Shape = Enum.PartType.Cylinder,
		Size = Vector3.new(0.4, 76, 76),
		CFrame = CFrame.new(center + Vector3.new(0, 0.0, 0)) * CFrame.Angles(0, 0, math.rad(90)),
		Color = Color3.fromRGB(222, 190, 140),
		Material = Enum.Material.Sand,
	})
	-- low timber barrier and invisible boundary at the rim
	local n = 28
	for i = 1, n do
		local a = (i / n) * math.pi * 2
		local pos = center + Vector3.new(math.cos(a) * 40, 1.2, math.sin(a) * 40)
		part(model, {
			Name = "Barrier",
			Size = Vector3.new(9.4, 2.4, 1.2),
			CFrame = CFrame.lookAt(pos, Vector3.new(center.X, pos.Y, center.Z)) * CFrame.Angles(0, math.rad(90), 0),
			Color = Color3.fromRGB(110, 75, 50),
			Material = Enum.Material.Wood,
		})
		wall(model, CFrame.lookAt(pos + Vector3.new(0, 10, 0), Vector3.new(center.X, pos.Y + 10, center.Z)) * CFrame.Angles(0, math.rad(90), 0), Vector3.new(9.6, 24, 1))
	end
	for _, cf in ring(center, 44, 8, 0) do
		torch(model, cf.Position)
	end
	-- crowd stands
	for i = 1, 4 do
		local a = i * math.pi / 2 + math.pi / 4
		local pos = center + Vector3.new(math.cos(a) * 62, 0, math.sin(a) * 62)
		for row = 0, 3 do
			local p = pos + Vector3.new(math.cos(a) * row * 3, 1 + row * 1.5, math.sin(a) * row * 3)
			part(model, {
				Name = "Stand",
				Size = Vector3.new(26, 2 + row * 3, 3),
				CFrame = CFrame.lookAt(Vector3.new(p.X, (2 + row * 3) / 2, p.Z), Vector3.new(center.X, (2 + row * 3) / 2, center.Z)),
				Color = Color3.fromRGB(80 + row * 10, 60, 45),
				Material = Enum.Material.WoodPlanks,
			})
		end
	end
	sign(model, CFrame.new(center + Vector3.new(0, 10, -70)), "THE PIT", Color3.fromRGB(255, 170, 80))
	model.Parent = root
	return { name = "Pit", display = "The Pit", spawns = ring(center, 22, 8, 3.5), center = center, model = model }
end

-- Rooftop: two levels joined by stairs and railings ------------------------------------------
local function buildRooftop(): MapInfo
	local c = Vector3.new(600, 0, 0)
	local model = Instance.new("Model")
	model.Name = "Rooftop"
	local concrete = Color3.fromRGB(120, 120, 128)
	part(model, { Name = "Street", Size = Vector3.new(110, 2, 110), CFrame = CFrame.new(c + Vector3.new(0, -1, 0)), Color = Color3.fromRGB(60, 60, 66), Material = Enum.Material.Asphalt })
	-- the building; its roof is the upper level (y = 22)
	local roofY = 22
	local bPos = c + Vector3.new(0, roofY / 2, -18)
	part(model, { Name = "Building", Size = Vector3.new(56, roofY, 40), CFrame = CFrame.new(bPos), Color = Color3.fromRGB(150, 95, 75), Material = Enum.Material.Brick })
	part(model, { Name = "Roof", Size = Vector3.new(56, 0.6, 40), CFrame = CFrame.new(c + Vector3.new(0, roofY + 0.3, -18)), Color = concrete, Material = Enum.Material.Concrete })
	-- railings along the roof edge with gaps so people can be knocked off
	local railColor = Color3.fromRGB(40, 40, 44)
	local function rail(cf: CFrame, len: number)
		part(model, { Name = "Rail", Size = Vector3.new(len, 0.4, 0.4), CFrame = cf + Vector3.new(0, 3, 0), Color = railColor, Material = Enum.Material.Metal })
		part(model, { Name = "RailBase", Size = Vector3.new(len, 1, 0.5), CFrame = cf + Vector3.new(0, 0.5, 0), Color = railColor, Material = Enum.Material.Metal })
	end
	local top = roofY + 0.6
	rail(CFrame.new(c + Vector3.new(-14, top, 2)), 24)
	rail(CFrame.new(c + Vector3.new(18, top, 2)), 16)
	rail(CFrame.new(c + Vector3.new(0, top, -38)), 56)
	rail(CFrame.new(c + Vector3.new(-28, top, -18)) * CFrame.Angles(0, math.rad(90), 0), 40)
	-- ramp stairs up the east side: ground at z = +10, roof landing at z = -36
	local rampLen = 46
	local rampAngle = math.atan(roofY / rampLen)
	local slopeLen = math.sqrt(rampLen ^ 2 + roofY ^ 2)
	local rampCf = CFrame.new(c + Vector3.new(45, roofY / 2 - 0.4, -13)) * CFrame.Angles(rampAngle, 0, 0)
	part(model, { Name = "Stairs", Size = Vector3.new(10, 1, slopeLen), CFrame = rampCf, Color = concrete, Material = Enum.Material.Concrete })
	for i = 0, 22 do
		local z = 10 - i * (rampLen / 22)
		local y = roofY * (10 - z) / rampLen
		part(model, { Name = "Step", Size = Vector3.new(10, 0.4, 1.6), CFrame = CFrame.new(c + Vector3.new(45, y + 0.2, z)), Color = Color3.fromRGB(100, 100, 108), Material = Enum.Material.Concrete, CanCollide = false })
	end
	part(model, { Name = "StairRail", Size = Vector3.new(0.4, 0.4, slopeLen), CFrame = rampCf * CFrame.new(5, 3.5, 0), Color = railColor, Material = Enum.Material.Metal })
	part(model, { Name = "Landing", Size = Vector3.new(24, 0.6, 9), CFrame = CFrame.new(c + Vector3.new(39, roofY + 0.3, -37)), Color = concrete, Material = Enum.Material.Concrete })
	-- rooftop clutter
	part(model, { Name = "AC", Size = Vector3.new(6, 4, 5), CFrame = CFrame.new(c + Vector3.new(-12, top + 2, -28)), Color = Color3.fromRGB(180, 180, 185), Material = Enum.Material.DiamondPlate })
	part(model, { Name = "WaterTank", Shape = Enum.PartType.Cylinder, Size = Vector3.new(8, 7, 7), CFrame = CFrame.new(c + Vector3.new(16, top + 4, -30)) * CFrame.Angles(0, 0, math.rad(90)), Color = Color3.fromRGB(110, 80, 60), Material = Enum.Material.Wood })
	-- street boundary
	for _, d in { Vector3.new(55, 0, 0), Vector3.new(-55, 0, 0), Vector3.new(0, 0, 55), Vector3.new(0, 0, -55) } do
		local size = if d.X ~= 0 then Vector3.new(1, 80, 110) else Vector3.new(110, 80, 1)
		wall(model, CFrame.new(c + d + Vector3.new(0, 40, 0)), size)
	end
	for _, x in { -40, -20, 0, 20, 40 } do
		local lamp = part(model, { Name = "Lamp", Size = Vector3.new(1, 1, 1), CFrame = CFrame.new(c + Vector3.new(x, 14, 30)), Color = Color3.fromRGB(255, 230, 170), Material = Enum.Material.Neon, CanCollide = false })
		part(model, { Name = "LampPost", Size = Vector3.new(0.6, 14, 0.6), CFrame = CFrame.new(c + Vector3.new(x, 7, 30)), Color = railColor, Material = Enum.Material.Metal })
		local light = Instance.new("PointLight")
		light.Range = 26
		light.Brightness = 1.2
		light.Parent = lamp
	end
	sign(model, CFrame.new(c + Vector3.new(0, 14, 2.4)), "ROOFTOP", Color3.fromRGB(120, 220, 255))
	model.Parent = root
	local spawns = {}
	for i = 0, 3 do
		table.insert(spawns, CFrame.lookAt(c + Vector3.new(-20 + i * 12, top + 3.5, -18), c + Vector3.new(0, top + 3.5, -18)))
		table.insert(spawns, CFrame.lookAt(c + Vector3.new(-30 + i * 18, 3.5, 22), c + Vector3.new(0, 3.5, 0)))
	end
	return { name = "Rooftop", display = "Rooftop", spawns = spawns, center = c, model = model }
end

-- Bar: tables and chairs as physics props ----------------------------------------------------
local propTemplates: Folder

local function weldModel(m: Model)
	local primary = m.PrimaryPart :: BasePart
	for _, p in m:GetDescendants() do
		if p:IsA("BasePart") and p ~= primary then
			local w = Instance.new("WeldConstraint")
			w.Part0 = primary
			w.Part1 = p
			w.Parent = p
		end
	end
	for _, p in m:GetDescendants() do
		if p:IsA("BasePart") then
			p.Anchored = false
		end
	end
end

local function table_(at: CFrame): Model
	local m = Instance.new("Model")
	m.Name = "Table"
	local wood = Color3.fromRGB(120, 80, 50)
	local top = part(m, { Name = "Top", Size = Vector3.new(6, 0.5, 4), CFrame = at * CFrame.new(0, 3, 0), Color = wood, Material = Enum.Material.Wood })
	for _, o in { Vector3.new(2.6, 0, 1.6), Vector3.new(-2.6, 0, 1.6), Vector3.new(2.6, 0, -1.6), Vector3.new(-2.6, 0, -1.6) } do
		part(m, { Name = "Leg", Size = Vector3.new(0.4, 2.75, 0.4), CFrame = at * CFrame.new(o + Vector3.new(0, 1.375, 0)), Color = wood, Material = Enum.Material.Wood })
	end
	m.PrimaryPart = top
	weldModel(m)
	return m
end

local function chair(at: CFrame): Model
	local m = Instance.new("Model")
	m.Name = "Chair"
	local wood = Color3.fromRGB(95, 62, 40)
	local seat = part(m, { Name = "Seat", Size = Vector3.new(2, 0.4, 2), CFrame = at * CFrame.new(0, 1.9, 0), Color = wood, Material = Enum.Material.Wood })
	part(m, { Name = "Back", Size = Vector3.new(2, 2, 0.3), CFrame = at * CFrame.new(0, 3.1, 0.85), Color = wood, Material = Enum.Material.Wood })
	for _, o in { Vector3.new(0.8, 0, 0.8), Vector3.new(-0.8, 0, 0.8), Vector3.new(0.8, 0, -0.8), Vector3.new(-0.8, 0, -0.8) } do
		part(m, { Name = "Leg", Size = Vector3.new(0.3, 1.7, 0.3), CFrame = at * CFrame.new(o + Vector3.new(0, 0.85, 0)), Color = wood, Material = Enum.Material.Wood })
	end
	m.PrimaryPart = seat
	weldModel(m)
	return m
end

local function buildBar(): MapInfo
	local c = Vector3.new(-600, 0, 0)
	local model = Instance.new("Model")
	model.Name = "Bar"
	local W, D, H = 84, 64, 18
	part(model, { Name = "Floor", Size = Vector3.new(W, 2, D), CFrame = CFrame.new(c + Vector3.new(0, -1, 0)), Color = Color3.fromRGB(110, 72, 45), Material = Enum.Material.WoodPlanks })
	local wallColor = Color3.fromRGB(90, 50, 45)
	for _, w in {
		{ Vector3.new(0, H / 2, -D / 2), Vector3.new(W, H, 1) },
		{ Vector3.new(0, H / 2, D / 2), Vector3.new(W, H, 1) },
		{ Vector3.new(-W / 2, H / 2, 0), Vector3.new(1, H, D) },
		{ Vector3.new(W / 2, H / 2, 0), Vector3.new(1, H, D) },
	} do
		part(model, { Name = "Wall", Size = w[2], CFrame = CFrame.new(c + w[1]), Color = wallColor, Material = Enum.Material.Brick })
		wall(model, CFrame.new(c + w[1] + Vector3.new(0, H, 0)), w[2] + Vector3.new(0, H, 0))
	end
	-- beams (open ceiling keeps the camera free)
	for i = -3, 3 do
		part(model, { Name = "Beam", Size = Vector3.new(1, 1, D), CFrame = CFrame.new(c + Vector3.new(i * 12, H, 0)), Color = Color3.fromRGB(60, 40, 28), Material = Enum.Material.Wood })
	end
	-- bar counter along the back wall
	part(model, { Name = "Counter", Size = Vector3.new(50, 4, 3), CFrame = CFrame.new(c + Vector3.new(0, 2, -D / 2 + 6)), Color = Color3.fromRGB(70, 42, 28), Material = Enum.Material.Wood })
	part(model, { Name = "CounterTop", Size = Vector3.new(51, 0.4, 3.6), CFrame = CFrame.new(c + Vector3.new(0, 4.2, -D / 2 + 6)), Color = Color3.fromRGB(40, 28, 22), Material = Enum.Material.Marble })
	part(model, { Name = "Shelf", Size = Vector3.new(40, 0.5, 2), CFrame = CFrame.new(c + Vector3.new(0, 8, -D / 2 + 1.5)), Color = Color3.fromRGB(70, 42, 28), Material = Enum.Material.Wood })
	for i = -9, 9 do
		part(model, {
			Name = "Bottle",
			Size = Vector3.new(0.5, 1.4, 0.5),
			CFrame = CFrame.new(c + Vector3.new(i * 2, 9, -D / 2 + 1.5)),
			Color = Color3.fromHSV((i + 10) / 20, 0.6, 0.7),
			Material = Enum.Material.Glass,
			Transparency = 0.2,
			CanCollide = false,
		})
	end
	for _, x in { -24, -8, 8, 24 } do
		local lamp = part(model, { Name = "Lamp", Size = Vector3.new(2, 1, 2), CFrame = CFrame.new(c + Vector3.new(x, H - 3, 4)), Color = Color3.fromRGB(255, 200, 120), Material = Enum.Material.Neon, CanCollide = false })
		local light = Instance.new("PointLight")
		light.Range = 28
		light.Brightness = 1.4
		light.Color = Color3.fromRGB(255, 200, 140)
		light.Parent = lamp
	end
	sign(model, CFrame.new(c + Vector3.new(0, 13, -D / 2 + 0.8)), "THE KNUCKLE BAR", Color3.fromRGB(255, 120, 120))
	model.Parent = root

	-- props live in ServerStorage and are re-cloned every round
	propTemplates = Instance.new("Folder")
	propTemplates.Name = "BarProps"
	for _, pos in { Vector3.new(-20, 0, 6), Vector3.new(0, 0, 10), Vector3.new(20, 0, 6), Vector3.new(-12, 0, 20), Vector3.new(12, 0, 20) } do
		table_(CFrame.new(c + pos)).Parent = propTemplates
		for _, o in { Vector3.new(4.5, 0, 0), Vector3.new(-4.5, 0, 0) } do
			chair(CFrame.lookAt(c + pos + o, c + pos)).Parent = propTemplates
		end
	end
	for i = -5, 5, 2 do
		chair(CFrame.new(c + Vector3.new(i * 4, 0, -D / 2 + 10.5))).Parent = propTemplates
	end
	propTemplates.Parent = ServerStorage

	local spawns = {}
	for i = 0, 7 do
		local x = -30 + (i % 4) * 20
		local z = if i < 4 then -10 else 26
		table.insert(spawns, CFrame.lookAt(c + Vector3.new(x, 3.5, z), c + Vector3.new(0, 3.5, 8)))
	end
	return { name = "Bar", display = "The Knuckle Bar", spawns = spawns, center = c, model = model }
end

function MapBuilder.ResetProps(mapName: string)
	if mapName ~= "Bar" or not propTemplates then
		return
	end
	local map = MapBuilder.Maps.Bar
	local existing = map.model:FindFirstChild("Props")
	if existing then
		existing:Destroy()
	end
	local props = propTemplates:Clone()
	props.Name = "Props"
	props.Parent = map.model
end

-- Training gym ----------------------------------------------------------------------------
local function buildTraining(): MapInfo
	local c = Vector3.new(0, 0, 600)
	local model = Instance.new("Model")
	model.Name = "Training"
	part(model, { Name = "Floor", Size = Vector3.new(130, 2, 130), CFrame = CFrame.new(c + Vector3.new(0, -1, 0)), Color = Color3.fromRGB(60, 66, 78), Material = Enum.Material.SmoothPlastic })
	for i = -6, 6 do
		part(model, { Name = "Line", Size = Vector3.new(0.3, 0.05, 130), CFrame = CFrame.new(c + Vector3.new(i * 10, 0.03, 0)), Color = Color3.fromRGB(85, 92, 108), Material = Enum.Material.SmoothPlastic, CanCollide = false })
		part(model, { Name = "Line", Size = Vector3.new(130, 0.05, 0.3), CFrame = CFrame.new(c + Vector3.new(0, 0.03, i * 10)), Color = Color3.fromRGB(85, 92, 108), Material = Enum.Material.SmoothPlastic, CanCollide = false })
	end
	for _, d in { Vector3.new(65, 0, 0), Vector3.new(-65, 0, 0), Vector3.new(0, 0, 65), Vector3.new(0, 0, -65) } do
		local size = if d.X ~= 0 then Vector3.new(1, 14, 130) else Vector3.new(130, 14, 1)
		part(model, { Name = "Wall", Size = size, CFrame = CFrame.new(c + d + Vector3.new(0, 7, 0)), Color = Color3.fromRGB(45, 50, 60), Material = Enum.Material.Concrete })
		wall(model, CFrame.new(c + d + Vector3.new(0, 40, 0)), size + Vector3.new(0, 52, 0))
	end
	-- pads for the dummies and the sparring bot
	local spots = {}
	for i, x in { -24, -8, 8 } do
		local pos = c + Vector3.new(x, 0, -20)
		part(model, { Name = "Pad", Shape = Enum.PartType.Cylinder, Size = Vector3.new(0.3, 8, 8), CFrame = CFrame.new(pos + Vector3.new(0, 0.1, 0)) * CFrame.Angles(0, 0, math.rad(90)), Color = Color3.fromRGB(255, 140, 60), Material = Enum.Material.SmoothPlastic, CanCollide = false })
		spots[i] = CFrame.lookAt(pos + Vector3.new(0, 3.5, 0), pos + Vector3.new(0, 3.5, 10))
	end
	MapBuilder.DummySpots = spots
	MapBuilder.BotSpot = CFrame.new(c + Vector3.new(28, 3.5, -20))
	part(model, { Name = "SparPad", Shape = Enum.PartType.Cylinder, Size = Vector3.new(0.3, 26, 26), CFrame = CFrame.new(c + Vector3.new(28, 0.1, -14)) * CFrame.Angles(0, 0, math.rad(90)), Color = Color3.fromRGB(90, 160, 255), Material = Enum.Material.SmoothPlastic, CanCollide = false })
	-- a ledge to test fall damage
	part(model, { Name = "Ledge", Size = Vector3.new(16, 18, 16), CFrame = CFrame.new(c + Vector3.new(-44, 9, 40)), Color = Color3.fromRGB(80, 86, 100), Material = Enum.Material.Concrete })
	part(model, { Name = "LedgeRamp", Size = Vector3.new(math.sqrt(38 ^ 2 + 18 ^ 2), 1, 8), CFrame = CFrame.new(c + Vector3.new(-17, 8.6, 40)) * CFrame.Angles(0, 0, -math.atan(18 / 38)), Color = Color3.fromRGB(80, 86, 100), Material = Enum.Material.Concrete })
	sign(model, CFrame.new(c + Vector3.new(0, 9, -64.2)), "TRAINING GYM", Color3.fromRGB(120, 220, 255))
	sign(model, CFrame.new(c + Vector3.new(-44, 21, 31.6)), "FALL TEST", Color3.fromRGB(255, 220, 120))
	model.Parent = root
	local spawns = {}
	for i = 0, 7 do
		table.insert(spawns, CFrame.lookAt(c + Vector3.new(-21 + i * 6, 3.5, 10), c + Vector3.new(-21 + i * 6, 3.5, -20)))
	end
	return { name = "Training", display = "Training Gym", spawns = spawns, center = c, model = model }
end

function MapBuilder.Build()
	root = Instance.new("Folder")
	root.Name = "Maps"
	root.Parent = Workspace
	MapBuilder.Maps.Pit = buildPit()
	MapBuilder.Maps.Rooftop = buildRooftop()
	MapBuilder.Maps.Bar = buildBar()
	MapBuilder.Training = buildTraining()
	MapBuilder.ResetProps("Bar")
end

function MapBuilder.Get(name: string): MapInfo
	return MapBuilder.Maps[name] or MapBuilder.Maps.Pit
end

return MapBuilder

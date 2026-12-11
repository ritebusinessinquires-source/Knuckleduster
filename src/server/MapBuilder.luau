--!strict
-- Builds the arenas from code at server start: the Courtyard (key "Pit"), Rooftop, Bar, the
-- Training gym and the admin test room.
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
MapBuilder.Admin = nil :: MapInfo?
MapBuilder.AdminDummySpots = {} :: { CFrame }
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

-- Courtyard (map key "Pit"): Half Punch's castle courtyard. Sandstone tiles inside a spiked
-- wooden railing, grey stone walls with arches and torches, grass tufts and rocks. Default map.
local function wallTorch(parent: Instance, pos: Vector3, facing: Vector3)
	local cf = CFrame.lookAt(pos, pos + facing)
	part(parent, { Name = "Bracket", Size = Vector3.new(0.5, 0.5, 1.6), CFrame = cf * CFrame.new(0, 0, -0.8), Color = Color3.fromRGB(45, 40, 38), Material = Enum.Material.Metal })
	part(parent, { Name = "TorchStick", Size = Vector3.new(0.45, 1.8, 0.45), CFrame = cf * CFrame.new(0, 0.7, -1.5), Color = Color3.fromRGB(90, 60, 40), Material = Enum.Material.Wood })
	local flame = part(parent, {
		Name = "Flame",
		Size = Vector3.new(0.8, 0.8, 0.8),
		CFrame = cf * CFrame.new(0, 1.9, -1.5),
		Color = Color3.fromRGB(255, 150, 60),
		Material = Enum.Material.Neon,
		CanCollide = false,
	})
	local light = Instance.new("PointLight")
	light.Color = Color3.fromRGB(255, 170, 90)
	light.Range = 18
	light.Brightness = 1.4
	light.Parent = flame
	local fire = Instance.new("Fire")
	fire.Size = 2.5
	fire.Heat = 4
	fire.Parent = flame
end

local function buildPit(): MapInfo
	local center = Vector3.new(0, 0, 0)
	local model = Instance.new("Model")
	model.Name = "Pit"
	local rng = Random.new(7)
	local sandstone = Color3.fromRGB(226, 206, 168)
	local grout = Color3.fromRGB(168, 148, 116)
	local timber = Color3.fromRGB(66, 46, 34)
	local stone = Color3.fromRGB(132, 130, 126)

	-- ground: grout slab with sandstone tiles on top (the gaps read as tile lines)
	part(model, { Name = "Ground", Size = Vector3.new(160, 2, 160), CFrame = CFrame.new(center + Vector3.new(0, -1, 0)), Color = grout, Material = Enum.Material.Sandstone })
	local TILE = 8
	for ix = -9, 9 do
		for iz = -9, 9 do
			local shade = rng:NextNumber(-10, 10)
			part(model, {
				Name = "Tile",
				Size = Vector3.new(TILE - 0.18, 0.1, TILE - 0.18),
				CFrame = CFrame.new(center + Vector3.new(ix * TILE, 0.05, iz * TILE)),
				Color = Color3.fromRGB(sandstone.R * 255 + shade, sandstone.G * 255 + shade, sandstone.B * 255 + shade),
				Material = Enum.Material.Sandstone,
				CastShadow = false,
			})
		end
	end
	-- cracks
	for _ = 1, 40 do
		local pos = center + Vector3.new(rng:NextNumber(-60, 60), 0.11, rng:NextNumber(-60, 60))
		local yaw = rng:NextNumber(0, math.pi)
		for seg = 0, rng:NextInteger(1, 3) do
			local len = rng:NextNumber(1.2, 3.5)
			yaw += rng:NextNumber(-0.7, 0.7)
			local dir = Vector3.new(math.cos(yaw), 0, math.sin(yaw))
			part(model, {
				Name = "Crack",
				Size = Vector3.new(0.09, 0.02, len),
				CFrame = CFrame.lookAt(pos + dir * len / 2, pos + dir * len),
				Color = Color3.fromRGB(120, 100, 76),
				Material = Enum.Material.SmoothPlastic,
				CanCollide = false,
				CanQuery = false,
				CastShadow = false,
			})
			pos += dir * len
			if seg > 3 then
				break
			end
		end
	end

	-- the ring: dark timber railing on square posts with spiked caps (and an invisible wall)
	local HALF = 40
	local POST_EVERY = 8
	for side = 0, 3 do
		local a = side * math.pi / 2
		local along = Vector3.new(math.cos(a), 0, math.sin(a))
		local out = Vector3.new(-along.Z, 0, along.X)
		local mid = center + out * HALF
		for _, y in { 1.5, 3.3 } do
			part(model, {
				Name = "Rail",
				Size = Vector3.new(HALF * 2, 0.45, 0.35),
				CFrame = CFrame.lookAt(mid + Vector3.new(0, y, 0), mid + Vector3.new(0, y, 0) + out),
				Color = timber,
				Material = Enum.Material.Wood,
			})
		end
		for i = -HALF / POST_EVERY, HALF / POST_EVERY - 1 do
			local pos = mid + along * (i * POST_EVERY)
			part(model, { Name = "Post", Size = Vector3.new(1.1, 4.4, 1.1), CFrame = CFrame.new(pos + Vector3.new(0, 2.2, 0)), Color = timber, Material = Enum.Material.Wood })
			part(model, { Name = "PostCap", Size = Vector3.new(1.3, 0.3, 1.3), CFrame = CFrame.new(pos + Vector3.new(0, 4.55, 0)), Color = Color3.fromRGB(52, 36, 27), Material = Enum.Material.Wood })
			part(model, {
				Name = "Spike",
				Size = Vector3.new(0.6, 0.6, 0.6),
				CFrame = CFrame.new(pos + Vector3.new(0, 5.05, 0)) * CFrame.Angles(math.rad(45), 0, math.rad(35)),
				Color = Color3.fromRGB(190, 186, 170),
				Material = Enum.Material.Metal,
				CanCollide = false,
			})
		end
		wall(model, CFrame.lookAt(mid + Vector3.new(0, 12, 0), mid + Vector3.new(0, 12, 0) + out) * CFrame.new(0, 0, -0.8), Vector3.new(HALF * 2 + 2, 24, 1))
	end

	-- castle walls: grey stone with dark arches and torches between them
	local WALL = 70
	for side = 0, 3 do
		local a = side * math.pi / 2
		local along = Vector3.new(math.cos(a), 0, math.sin(a))
		local out = Vector3.new(-along.Z, 0, along.X)
		local mid = center + out * WALL
		local face = CFrame.lookAt(mid + Vector3.new(0, 11, 0), mid + Vector3.new(0, 11, 0) - out)
		part(model, { Name = "CastleWall", Size = Vector3.new(WALL * 2 + 6, 22, 4), CFrame = face, Color = stone, Material = Enum.Material.Cobblestone })
		part(model, { Name = "Walkway", Size = Vector3.new(WALL * 2 + 6, 1, 6), CFrame = face * CFrame.new(0, 11.5, 1), Color = Color3.fromRGB(116, 114, 110), Material = Enum.Material.Slate })
		for i = -4, 4 do
			-- battlements
			part(model, { Name = "Merlon", Size = Vector3.new(3, 2.4, 1.2), CFrame = face * CFrame.new(i * 16 + 4, 13.2, 2.6), Color = stone, Material = Enum.Material.Cobblestone })
		end
		for i = -3, 3 do
			local x = i * 18
			-- arch: a dark recess with a rounded top
			part(model, { Name = "Arch", Size = Vector3.new(7, 9, 0.6), CFrame = face * CFrame.new(x, -6.5, -2.1), Color = Color3.fromRGB(34, 32, 32), Material = Enum.Material.Slate })
			part(model, {
				Name = "ArchTop",
				Shape = Enum.PartType.Cylinder,
				Size = Vector3.new(0.6, 7, 7),
				CFrame = face * CFrame.new(x, -2, -2.1) * CFrame.Angles(0, math.rad(90), 0),
				Color = Color3.fromRGB(34, 32, 32),
				Material = Enum.Material.Slate,
			})
			part(model, { Name = "ArchRim", Size = Vector3.new(8.4, 0.8, 0.8), CFrame = face * CFrame.new(x, -11, -2.2), Color = Color3.fromRGB(110, 108, 104), Material = Enum.Material.Slate })
			if i < 3 then
				wallTorch(model, (face * CFrame.new(x + 9, -3, -2)).Position, -out)
			end
		end
	end

	-- grass tufts and rocks around the edges, a few pebbles on the floor
	local function tuft(pos: Vector3)
		for _ = 1, 3 do
			local h = rng:NextNumber(0.5, 1.1)
			part(model, {
				Name = "Grass",
				Size = Vector3.new(0.12, h, 0.35),
				CFrame = CFrame.new(pos + Vector3.new(rng:NextNumber(-0.3, 0.3), h / 2, rng:NextNumber(-0.3, 0.3)))
					* CFrame.Angles(rng:NextNumber(-0.4, 0.4), rng:NextNumber(0, 6.3), rng:NextNumber(-0.4, 0.4)),
				Color = Color3.fromRGB(rng:NextInteger(80, 110), rng:NextInteger(120, 150), 60),
				Material = Enum.Material.Grass,
				CanCollide = false,
				CanQuery = false,
				CastShadow = false,
			})
		end
	end
	local function rock(pos: Vector3, size: number, solid: boolean)
		part(model, {
			Name = "Rock",
			Size = Vector3.new(size, size * rng:NextNumber(0.6, 1), size * rng:NextNumber(0.7, 1.2)),
			CFrame = CFrame.new(pos + Vector3.new(0, size * 0.3, 0)) * CFrame.Angles(rng:NextNumber(0, 6.3), rng:NextNumber(0, 6.3), rng:NextNumber(0, 6.3)),
			Color = Color3.fromRGB(rng:NextInteger(105, 135), rng:NextInteger(103, 130), rng:NextInteger(98, 122)),
			Material = Enum.Material.Slate,
			CanCollide = solid,
		})
	end
	for _ = 1, 70 do
		local side = rng:NextInteger(0, 3)
		local t = rng:NextNumber(-HALF - 20, HALF + 20)
		local d = rng:NextNumber(HALF + 1.5, WALL - 3)
		local p = if side == 0 then Vector3.new(t, 0, d) elseif side == 1 then Vector3.new(t, 0, -d) elseif side == 2 then Vector3.new(d, 0, t) else Vector3.new(-d, 0, t)
		if rng:NextNumber() < 0.6 then
			tuft(center + p)
		else
			rock(center + p, rng:NextNumber(0.8, 2.2), true)
		end
	end
	for _ = 1, 24 do
		local p = Vector3.new(rng:NextNumber(-HALF + 2, HALF - 2), 0, rng:NextNumber(-HALF + 2, HALF - 2))
		if rng:NextNumber() < 0.5 then
			tuft(center + p)
		else
			rock(center + p, rng:NextNumber(0.35, 0.6), false)
		end
	end
	for _, c in { Vector3.new(1, 0, 1), Vector3.new(-1, 0, 1), Vector3.new(1, 0, -1), Vector3.new(-1, 0, -1) } do
		torch(model, center + c * (HALF + 5))
	end
	sign(model, CFrame.new(center + Vector3.new(0, 17, -WALL + 2.2)), "THE COURTYARD", Color3.fromRGB(236, 196, 104))
	model.Parent = root
	return { name = "Pit", display = "The Courtyard", spawns = ring(center, 22, 8, 3.5), center = center, model = model }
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

-- Admin test room -------------------------------------------------------------------------
-- An empty box with a grid floor and a row of training dummies, for admins to try physics changes
-- (F2) on. Only admins can go there (the Admin button; RoundService).
local function buildAdmin(): MapInfo
	local c = Vector3.new(0, 0, -600)
	local model = Instance.new("Model")
	model.Name = "AdminRoom"
	local size = 90
	part(model, { Name = "Floor", Size = Vector3.new(size, 2, size), CFrame = CFrame.new(c + Vector3.new(0, -1, 0)), Color = Color3.fromRGB(70, 74, 84), Material = Enum.Material.SmoothPlastic })
	-- a 5-stud grid, to judge how far a hit throws a body
	for i = -9, 9 do
		local major = i % 2 == 0
		local col = if major then Color3.fromRGB(110, 116, 130) else Color3.fromRGB(88, 93, 106)
		part(model, { Name = "Line", Size = Vector3.new(0.2, 0.05, size), CFrame = CFrame.new(c + Vector3.new(i * 5, 0.03, 0)), Color = col, Material = Enum.Material.SmoothPlastic, CanCollide = false })
		part(model, { Name = "Line", Size = Vector3.new(size, 0.05, 0.2), CFrame = CFrame.new(c + Vector3.new(0, 0.03, i * 5)), Color = col, Material = Enum.Material.SmoothPlastic, CanCollide = false })
	end
	local half = size / 2
	for _, d in { Vector3.new(half, 0, 0), Vector3.new(-half, 0, 0), Vector3.new(0, 0, half), Vector3.new(0, 0, -half) } do
		local wallSize = if d.X ~= 0 then Vector3.new(1, 16, size) else Vector3.new(size, 16, 1)
		part(model, { Name = "Wall", Size = wallSize, CFrame = CFrame.new(c + d + Vector3.new(0, 8, 0)), Color = Color3.fromRGB(52, 56, 66), Material = Enum.Material.SmoothPlastic })
		wall(model, CFrame.new(c + d + Vector3.new(0, 40, 0)), wallSize + Vector3.new(0, 50, 0))
	end
	-- four dummies in a row facing the spawns
	local spots = {}
	for i, x in { -18, -6, 6, 18 } do
		local pos = c + Vector3.new(x, 0, -14)
		part(model, { Name = "Pad", Shape = Enum.PartType.Cylinder, Size = Vector3.new(0.3, 7, 7), CFrame = CFrame.new(pos + Vector3.new(0, 0.1, 0)) * CFrame.Angles(0, 0, math.rad(90)), Color = Color3.fromRGB(255, 140, 60), Material = Enum.Material.SmoothPlastic, CanCollide = false })
		spots[i] = CFrame.lookAt(pos + Vector3.new(0, 3.5, 0), pos + Vector3.new(0, 3.5, 10))
	end
	MapBuilder.AdminDummySpots = spots
	sign(model, CFrame.new(c + Vector3.new(0, 10, -half + 0.8)), "ADMIN ROOM", Color3.fromRGB(255, 170, 80))
	model.Parent = root
	local spawns = {}
	for i = 0, 3 do
		table.insert(spawns, CFrame.lookAt(c + Vector3.new(-9 + i * 6, 3.5, 4), c + Vector3.new(-9 + i * 6, 3.5, -14)))
	end
	return { name = "Admin", display = "Admin Room", spawns = spawns, center = c, model = model }
end

function MapBuilder.Build()
	root = Instance.new("Folder")
	root.Name = "Maps"
	root.Parent = Workspace
	MapBuilder.Maps.Pit = buildPit()
	MapBuilder.Maps.Rooftop = buildRooftop()
	MapBuilder.Maps.Bar = buildBar()
	MapBuilder.Training = buildTraining()
	MapBuilder.Admin = buildAdmin()
	MapBuilder.ResetProps("Bar")
end

function MapBuilder.Get(name: string): MapInfo
	return MapBuilder.Maps[name] or MapBuilder.Maps.Pit
end

return MapBuilder

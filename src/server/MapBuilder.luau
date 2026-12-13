--!strict
-- Builds the arenas from code at server start: the Courtyard (key "Pit"), Rooftop, Bar, the
-- Training gym, the tutorial ring and the admin test room. Each stands in its own backdrop
-- (countryside or city stretching off into the haze: nobody fights on a platform floating in the
-- sky). The arenas have breakable props (crates, barrels, chairs, tables: server/PropService) and
-- hazards (server/HazardService): the Rooftop's open edges and steam vent, the Courtyard's fire
-- pit, the Bar's fireplace and fuse box.
-- Keeping maps in code means the place file stays tiny and every map is reviewable in git.

local CollectionService = game:GetService("CollectionService")
local Lighting = game:GetService("Lighting")
local Workspace = game:GetService("Workspace")

local PropService = require(script.Parent.PropService)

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
MapBuilder.Tutorial = nil :: MapInfo?
MapBuilder.TutorialDummySpots = {} :: { CFrame }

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
	-- (lettered on both faces: it reads right from either side)
	for _, face in { Enum.NormalId.Front, Enum.NormalId.Back } do
		local gui = Instance.new("SurfaceGui")
		gui.Face = face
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

-- Breakable props ------------------------------------------------------------------------------

-- A stack of crates standing at `at`: `count` of them, two side by side and the rest on top
-- (a hair apart: crates that start overlapping shove each other about, and touching faces flicker).
local function crateStack(map: string, at: CFrame, count: number)
	local k = PropService.Crate
	local wide = k.size + k.post * 2 -- across the corner posts
	local tall = k.size + k.lip * 2 -- post foot to post top
	local spots = { CFrame.new(-wide / 2 - 0.05, 0, 0), CFrame.new(wide / 2 + 0.05, 0, 0), CFrame.new(0, tall + 0.03, 0) * CFrame.Angles(0, math.rad(20), 0) }
	for i = 1, math.min(count, #spots) do
		PropService.Spot(map, "Crate", at * spots[i])
	end
end

-- Backdrops ------------------------------------------------------------------------------------
-- What lies outside each arena: ground running off to the horizon and things on it, fading into
-- the haze (Lighting's Atmosphere), so nobody fights on a platform floating in the sky. All
-- scenery: anchored, out of reach behind the walls, cheap shapes. The maps are 2000 studs apart,
-- so each backdrop has a 1900-stud square to itself.

local BACKDROP = 1900

-- The ground under and around a map, its top just under the arena's floor.
local function backdropGround(parent: Instance, c: Vector3, color: Color3, material: Enum.Material)
	part(parent, { Name = "Backdrop", Size = Vector3.new(BACKDROP, 2, BACKDROP), CFrame = CFrame.new(c + Vector3.new(0, -1.4, 0)), Color = color, Material = material })
end

local function scenery(parent: Instance, props: { [string]: any }): BasePart
	props.CanTouch = false
	return part(parent, props)
end

-- A random point in the ring between radii r0 and r1 around c (on the ground).
local function ringPoint(rng: Random, c: Vector3, r0: number, r1: number): Vector3
	local a = rng:NextNumber(0, math.pi * 2)
	local r = math.sqrt(rng:NextNumber(r0 * r0, r1 * r1))
	return c + Vector3.new(math.cos(a) * r, 0, math.sin(a) * r)
end

local function tree(parent: Instance, rng: Random, pos: Vector3, scale: number)
	local h = rng:NextNumber(7, 11) * scale
	scenery(parent, {
		Name = "Trunk",
		Shape = Enum.PartType.Cylinder,
		Size = Vector3.new(h, 1.4 * scale, 1.4 * scale),
		CFrame = CFrame.new(pos + Vector3.new(0, h / 2, 0)) * CFrame.Angles(0, 0, math.rad(90)),
		Color = Color3.fromRGB(92, 66, 46),
		Material = Enum.Material.Wood,
	})
	local green = Color3.fromRGB(rng:NextInteger(52, 78), rng:NextInteger(104, 132), rng:NextInteger(44, 62))
	for k = 0, 1 do
		local d = rng:NextNumber(7, 10) * scale * (1 - k * 0.3)
		scenery(parent, {
			Name = "Leaves",
			Shape = Enum.PartType.Ball,
			Size = Vector3.new(d, d, d),
			CFrame = CFrame.new(pos + Vector3.new(rng:NextNumber(-1, 1) * scale, h + k * d * 0.45, rng:NextNumber(-1, 1) * scale)),
			Color = green,
			Material = Enum.Material.Grass,
			CastShadow = k == 0,
		})
	end
end

-- A grassy hill: most of a ball sunk into the ground.
local function hill(parent: Instance, pos: Vector3, radius: number, color: Color3)
	scenery(parent, {
		Name = "Hill",
		Shape = Enum.PartType.Ball,
		Size = Vector3.new(radius * 2, radius * 2, radius * 2),
		CFrame = CFrame.new(pos - Vector3.new(0, radius * 0.62, 0)),
		Color = color,
		Material = Enum.Material.Grass,
		CastShadow = false,
	})
end

-- A mountain: a cube stood on one corner (half of it under the ground), a snow cap on the peak.
local function mountain(parent: Instance, rng: Random, pos: Vector3, size: number)
	local tilt = CFrame.Angles(0, rng:NextNumber(0, math.pi * 2), 0) * CFrame.Angles(math.rad(35.264), 0, math.rad(45)) -- (a corner straight up)
	scenery(parent, {
		Name = "Mountain",
		Size = Vector3.new(size, size, size),
		CFrame = CFrame.new(pos) * tilt,
		Color = Color3.fromRGB(rng:NextInteger(104, 124), rng:NextInteger(106, 122), rng:NextInteger(112, 128)),
		Material = Enum.Material.Rock,
		CastShadow = false,
	})
	-- (a cube 0.3 the size, sharing the peak: its middle 0.7 of the way up the half-diagonal)
	local cap = size * 0.3
	scenery(parent, {
		Name = "Snow",
		Size = Vector3.new(cap, cap, cap) * 1.02,
		CFrame = CFrame.new(pos + Vector3.new(0, size * 0.866 * 0.7, 0)) * tilt,
		Color = Color3.fromRGB(236, 240, 245),
		Material = Enum.Material.Snow,
		CastShadow = false,
	})
end

-- Fields, woods, hills and mountains all round, leaving `clear` studs around the middle free.
-- `avoid(pos)`: no trees there (something else stands there).
local function countryside(parent: Instance, c: Vector3, rng: Random, clear: number, avoid: ((Vector3) -> boolean)?)
	backdropGround(parent, c, Color3.fromRGB(96, 132, 72), Enum.Material.Grass)
	for _ = 1, 70 do
		local pos = ringPoint(rng, c, clear + 8, clear + 230)
		if not (avoid and avoid(pos)) then
			tree(parent, rng, pos, rng:NextNumber(1, 1.7))
		end
	end
	for _ = 1, 12 do
		hill(parent, ringPoint(rng, c, clear + 200, 520), rng:NextNumber(50, 120), Color3.fromRGB(rng:NextInteger(86, 106), rng:NextInteger(124, 144), rng:NextInteger(66, 80)))
	end
	for i = 1, 9 do
		local a = (i / 9) * math.pi * 2 + rng:NextNumber(-0.25, 0.25)
		local r = rng:NextNumber(620, 780)
		mountain(parent, rng, c + Vector3.new(math.cos(a) * r, 0, math.sin(a) * r), rng:NextNumber(150, 240))
	end
end

local TONES: { { color: Color3, material: Enum.Material } } = {
	{ color = Color3.fromRGB(150, 96, 76), material = Enum.Material.Brick },
	{ color = Color3.fromRGB(176, 170, 160), material = Enum.Material.Concrete },
	{ color = Color3.fromRGB(120, 118, 124), material = Enum.Material.Concrete },
	{ color = Color3.fromRGB(196, 182, 150), material = Enum.Material.Sandstone },
	{ color = Color3.fromRGB(96, 104, 116), material = Enum.Material.Slate },
}

-- A building with rows of windows on the side facing `look` (a point; usually the arena).
local function building(parent: Instance, rng: Random, base: Vector3, look: Vector3, w: number, d: number, h: number)
	local flat = Vector3.new(look.X, base.Y, look.Z)
	local cf = CFrame.lookAt(base, flat) * CFrame.new(0, h / 2, 0)
	local tone = TONES[rng:NextInteger(1, #TONES)]
	scenery(parent, { Name = "Building", Size = Vector3.new(w, h, d), CFrame = cf, Color = tone.color, Material = tone.material })
	scenery(parent, { Name = "Cornice", Size = Vector3.new(w + 0.8, 0.8, d + 0.8), CFrame = cf * CFrame.new(0, h / 2, 0), Color = tone.color:Lerp(Color3.new(0, 0, 0), 0.25), Material = tone.material })
	local floors = math.min(14, math.floor((h - 4) / 5))
	for k = 1, floors do
		scenery(parent, {
			Name = "Windows",
			Size = Vector3.new(w - 2.4, 2, 0.3),
			CFrame = cf * CFrame.new(0, -h / 2 + 1.5 + k * 5, -d / 2 - 0.1),
			Color = Color3.fromRGB(58, 72, 92),
			Material = Enum.Material.Glass,
			Reflectance = 0.15,
			CastShadow = false,
		})
	end
end

-- A city block all round: a sidewalk, buildings shoulder to shoulder just outside the arena
-- (`inner` studs from the middle: they hide the invisible walls), towers further off.
local function city(parent: Instance, c: Vector3, rng: Random, inner: number)
	backdropGround(parent, c, Color3.fromRGB(64, 64, 70), Enum.Material.Asphalt)
	for side = 0, 3 do
		local a = side * math.pi / 2
		local along = Vector3.new(math.cos(a), 0, math.sin(a))
		local out = Vector3.new(-along.Z, 0, along.X)
		-- sidewalk along the arena's edge
		scenery(parent, {
			Name = "Sidewalk",
			Size = Vector3.new(inner * 2 + 20, 0.6, 9.5),
			CFrame = CFrame.lookAt(c + out * (inner + 4.75) + Vector3.new(0, -0.1, 0), c + out * (inner + 4.75) + Vector3.new(0, -0.1, 0) + out),
			Color = Color3.fromRGB(150, 148, 144),
			Material = Enum.Material.Concrete,
		})
		-- buildings shoulder to shoulder, a street out from the middle of each side
		local t = -inner - 30
		while t < inner + 30 do
			local w = rng:NextNumber(14, 26)
			if math.abs(t + w / 2) > 9 then
				local d = rng:NextNumber(18, 30)
				local base = c + along * (t + w / 2) + out * (inner + 9 + d / 2)
				building(parent, rng, base, base - out * 50, w - 0.4, d, rng:NextNumber(28, 80))
			end
			t += w
		end
		-- down that street: more buildings either side, fading off
		for k = 1, 6 do
			for _, s in { -1, 1 } do
				local h = rng:NextNumber(30, 110)
				local pos = c + out * (inner + 50 + k * 34) + along * (s * 24)
				building(parent, rng, pos, pos - along * s, 30, 28, h)
			end
		end
	end
	-- the skyline
	for _ = 1, 40 do
		local pos = ringPoint(rng, c, 300, 760)
		local w = rng:NextNumber(30, 60)
		building(parent, rng, pos, c, w, w, rng:NextNumber(80, 300))
	end
end

-- Hazards ----------------------------------------------------------------------------------

-- The invisible box a hazard hurts inside (server/HazardService reads the tag). It sits in the
-- hazard's own model with the parts that move or glow.
local function hazardZone(parent: Instance, kind: string, cf: CFrame, size: Vector3): BasePart
	local z = part(parent, {
		Name = "HazardZone",
		CFrame = cf,
		Size = size,
		Transparency = 1,
		CanCollide = false,
		CanQuery = false,
		CanTouch = false,
		CastShadow = false,
	})
	z:SetAttribute("KD_HazardKind", kind)
	CollectionService:AddTag(z, "KD_Hazard")
	return z
end

local function flames(at: BasePart, size: number)
	local fire = Instance.new("Fire")
	fire.Size = size
	fire.Heat = size * 1.5
	fire.Color = Color3.fromRGB(255, 140, 40)
	fire.SecondaryColor = Color3.fromRGB(255, 60, 20)
	fire.Parent = at
	local embers = Instance.new("ParticleEmitter")
	embers.Texture = "rbxasset://textures/particles/sparkles_main.dds"
	embers.Color = ColorSequence.new(Color3.fromRGB(255, 190, 90), Color3.fromRGB(255, 80, 20))
	embers.LightEmission = 1
	embers.LightInfluence = 0
	embers.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.35), NumberSequenceKeypoint.new(1, 0) })
	embers.Lifetime = NumberRange.new(0.8, 1.6)
	embers.Rate = 14
	embers.Speed = NumberRange.new(4, 9)
	embers.SpreadAngle = Vector2.new(25, 25)
	embers.Acceleration = Vector3.new(0, 4, 0)
	embers.Drag = 1
	embers.EmissionDirection = Enum.NormalId.Top
	embers.Parent = at
	local light = Instance.new("PointLight")
	light.Color = Color3.fromRGB(255, 150, 70)
	light.Range = size * 3
	light.Brightness = 2
	light.Parent = at
end

-- A fire pit: a ring of stones round a bed of coals with flames on it.
local function firePit(parent: Instance, pos: Vector3, radius: number)
	local m = Instance.new("Model")
	m.Name = "FirePit"
	for i = 0, 9 do
		local a = i / 10 * math.pi * 2
		part(m, {
			Name = "PitStone",
			Size = Vector3.new(1.6, 1.1, radius * 0.7),
			CFrame = CFrame.new(pos + Vector3.new(math.cos(a) * radius, 0.55, math.sin(a) * radius)) * CFrame.Angles(0, -a, 0),
			Color = Color3.fromRGB(96, 92, 88),
			Material = Enum.Material.Slate,
		})
	end
	local coals = part(m, {
		Name = "Coals",
		Shape = Enum.PartType.Cylinder,
		Size = Vector3.new(0.3, radius * 2 - 0.6, radius * 2 - 0.6),
		CFrame = CFrame.new(pos + Vector3.new(0, 0.2, 0)) * CFrame.Angles(0, 0, math.rad(90)),
		Color = Color3.fromRGB(255, 96, 30),
		Material = Enum.Material.Neon,
		CanCollide = false,
	})
	flames(coals, radius * 2.2)
	hazardZone(m, "Fire", CFrame.new(pos + Vector3.new(0, 2.2, 0)), Vector3.new(radius * 1.8, 4.4, radius * 1.8))
	m.Parent = parent
end

-- A steam vent: a grille in a metal box that hisses, then blasts up (and along `look`).
local function steamVent(parent: Instance, cf: CFrame)
	local m = Instance.new("Model")
	m.Name = "SteamVent"
	part(m, { Name = "VentBox", Size = Vector3.new(4.4, 0.8, 4.4), CFrame = cf * CFrame.new(0, 0.4, 0), Color = Color3.fromRGB(150, 150, 156), Material = Enum.Material.DiamondPlate })
	local grille = part(m, {
		Name = "Grate",
		Size = Vector3.new(3.4, 0.1, 3.4),
		CFrame = cf * CFrame.new(0, 0.85, 0),
		Color = Color3.fromRGB(70, 66, 62),
		Material = Enum.Material.DiamondPlate,
		CanCollide = false,
	})
	local steam = Instance.new("ParticleEmitter")
	steam.Name = "Steam"
	steam.Texture = "rbxasset://textures/particles/smoke_main.dds"
	steam.Color = ColorSequence.new(Color3.fromRGB(235, 235, 240))
	steam.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.3), NumberSequenceKeypoint.new(1, 1) })
	steam.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 1.5), NumberSequenceKeypoint.new(1, 5) })
	steam.Lifetime = NumberRange.new(0.6, 1.1)
	steam.Speed = NumberRange.new(4, 8)
	steam.SpreadAngle = Vector2.new(12, 12)
	steam.EmissionDirection = Enum.NormalId.Top
	steam.Enabled = false
	steam.Parent = grille
	hazardZone(m, "Vent", cf * CFrame.new(0, 3.4, 0), Vector3.new(4.4, 5.2, 4.4))
	m.Parent = parent
end

-- A fuse box on a wall (facing `out`): sparks, and a jolt for whoever touches it.
local function fuseBox(parent: Instance, pos: Vector3, out: Vector3)
	local m = Instance.new("Model")
	m.Name = "FuseBox"
	local face = CFrame.lookAt(pos, pos + out)
	local box = part(m, { Name = "Box", Size = Vector3.new(3, 4, 0.8), CFrame = face, Color = Color3.fromRGB(120, 124, 120), Material = Enum.Material.Metal })
	part(m, { Name = "Bolt", Size = Vector3.new(0.9, 1.4, 0.1), CFrame = face * CFrame.new(0, 0.6, -0.45), Color = Color3.fromRGB(255, 220, 40), Material = Enum.Material.Neon, CanCollide = false })
	part(m, { Name = "Cable", Size = Vector3.new(0.3, 6, 0.3), CFrame = face * CFrame.new(0.9, 4.9, 0.1), Color = Color3.fromRGB(30, 30, 30), Material = Enum.Material.SmoothPlastic })
	local sparks = Instance.new("ParticleEmitter")
	sparks.Texture = "rbxasset://textures/particles/sparkles_main.dds"
	sparks.Color = ColorSequence.new(Color3.fromRGB(255, 250, 200), Color3.fromRGB(120, 200, 255))
	sparks.LightEmission = 1
	sparks.LightInfluence = 0
	sparks.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.4), NumberSequenceKeypoint.new(1, 0) })
	sparks.Lifetime = NumberRange.new(0.2, 0.5)
	sparks.Rate = 18
	sparks.Speed = NumberRange.new(6, 14)
	sparks.SpreadAngle = Vector2.new(70, 70)
	sparks.Acceleration = Vector3.new(0, -40, 0)
	sparks.EmissionDirection = Enum.NormalId.Front
	sparks.Parent = box
	local light = Instance.new("PointLight")
	light.Color = Color3.fromRGB(150, 210, 255)
	light.Range = 10
	light.Brightness = 1.5
	light.Parent = box
	hazardZone(m, "Shock", face * CFrame.new(0, -0.5, -1.4), Vector3.new(4, 6, 3))
	m.Parent = parent
end

-- A fireplace set into a wall (facing `out`): a stone surround, a hearth and a fire.
local function fireplace(parent: Instance, pos: Vector3, out: Vector3)
	local m = Instance.new("Model")
	m.Name = "Fireplace"
	local face = CFrame.lookAt(pos, pos + out)
	local stone = Color3.fromRGB(110, 104, 98)
	for _, x in { -4.8, 4.8 } do
		part(m, { Name = "Jamb", Size = Vector3.new(1.6, 8, 2), CFrame = face * CFrame.new(x, 4, -1), Color = stone, Material = Enum.Material.Cobblestone })
	end
	part(m, { Name = "Mantel", Size = Vector3.new(12, 1.4, 2.6), CFrame = face * CFrame.new(0, 8.6, -1.2), Color = Color3.fromRGB(70, 46, 32), Material = Enum.Material.Wood })
	part(m, { Name = "Back", Size = Vector3.new(8, 8, 0.6), CFrame = face * CFrame.new(0, 4, 0.2), Color = Color3.fromRGB(30, 26, 24), Material = Enum.Material.Slate })
	local hearth = part(m, {
		Name = "Hearth",
		Size = Vector3.new(8, 0.3, 3.6),
		CFrame = face * CFrame.new(0, 0.15, -1.6),
		Color = Color3.fromRGB(255, 96, 30),
		Material = Enum.Material.Neon,
		CanCollide = false,
	})
	flames(hearth, 6)
	hazardZone(m, "Fire", face * CFrame.new(0, 2.5, -1.8), Vector3.new(7.6, 5, 3.6))
	m.Parent = parent
end

-- Courtyard (map key "Pit"): a castle courtyard. Sandstone tiles inside a spiked wooden
-- railing, grey stone walls with arches and torches, grass tufts and rocks, a fire pit and two
-- spike traps. Default map.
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

	-- outside the walls: round towers on the corners, the keep behind the north wall, then the
	-- countryside
	for _, c in { Vector3.new(1, 0, 1), Vector3.new(-1, 0, 1), Vector3.new(1, 0, -1), Vector3.new(-1, 0, -1) } do
		local base = center + c * WALL
		scenery(model, { Name = "Tower", Shape = Enum.PartType.Cylinder, Size = Vector3.new(34, 18, 18), CFrame = CFrame.new(base + Vector3.new(0, 17, 0)) * CFrame.Angles(0, 0, math.rad(90)), Color = stone, Material = Enum.Material.Cobblestone })
		scenery(model, { Name = "TowerTop", Shape = Enum.PartType.Cylinder, Size = Vector3.new(2, 20, 20), CFrame = CFrame.new(base + Vector3.new(0, 35, 0)) * CFrame.Angles(0, 0, math.rad(90)), Color = Color3.fromRGB(116, 114, 110), Material = Enum.Material.Slate })
		for k = 0, 7 do
			local a = k * math.pi / 4
			scenery(model, { Name = "Merlon", Size = Vector3.new(2.6, 2.4, 1.4), CFrame = CFrame.new(base + Vector3.new(math.cos(a) * 9.3, 37.2, math.sin(a) * 9.3)) * CFrame.Angles(0, -a + math.pi / 2, 0), Color = stone, Material = Enum.Material.Cobblestone })
		end
		for k = 0, 2 do
			scenery(model, { Name = "Roof", Shape = Enum.PartType.Cylinder, Size = Vector3.new(3, 14 - k * 4.5, 14 - k * 4.5), CFrame = CFrame.new(base + Vector3.new(0, 38.5 + k * 3, 0)) * CFrame.Angles(0, 0, math.rad(90)), Color = Color3.fromRGB(70, 52, 60), Material = Enum.Material.Slate })
		end
	end
	local keep = center + Vector3.new(0, 0, -WALL - 26)
	scenery(model, { Name = "Keep", Size = Vector3.new(40, 46, 26), CFrame = CFrame.new(keep + Vector3.new(0, 23, 0)), Color = stone, Material = Enum.Material.Cobblestone })
	for i = -3, 3 do
		scenery(model, { Name = "Merlon", Size = Vector3.new(3, 2.6, 1.4), CFrame = CFrame.new(keep + Vector3.new(i * 6, 47.3, 12.3)), Color = stone, Material = Enum.Material.Cobblestone })
		scenery(model, { Name = "Merlon", Size = Vector3.new(3, 2.6, 1.4), CFrame = CFrame.new(keep + Vector3.new(i * 6, 47.3, -12.3)), Color = stone, Material = Enum.Material.Cobblestone })
	end
	for _, x in { -12, 12 } do
		scenery(model, { Name = "KeepWindow", Size = Vector3.new(2.4, 5, 0.4), CFrame = CFrame.new(keep + Vector3.new(x, 34, 13.1)), Color = Color3.fromRGB(30, 28, 28), Material = Enum.Material.Slate })
	end
	scenery(model, { Name = "Flagpole", Size = Vector3.new(0.5, 12, 0.5), CFrame = CFrame.new(keep + Vector3.new(0, 52, 0)), Color = Color3.fromRGB(60, 50, 40), Material = Enum.Material.Wood })
	scenery(model, { Name = "Flag", Size = Vector3.new(5, 3, 0.15), CFrame = CFrame.new(keep + Vector3.new(2.7, 56.2, 0)), Color = Color3.fromRGB(170, 40, 36), Material = Enum.Material.Fabric })
	countryside(model, center, Random.new(11), WALL + 12, function(pos: Vector3): boolean
		local d = pos - keep
		return math.abs(d.X) < 28 and math.abs(d.Z) < 20
	end)

	-- breakable props: crate stacks in the corners of the ring, barrels by the rails, two market
	-- tables with stools
	for _, c in { Vector3.new(1, 0, 1), Vector3.new(-1, 0, 1), Vector3.new(1, 0, -1), Vector3.new(-1, 0, -1) } do
		crateStack("Pit", CFrame.lookAt(center + c * 32, center), 3)
	end
	for _, d in { Vector3.new(0, 0, 1), Vector3.new(0, 0, -1), Vector3.new(1, 0, 0), Vector3.new(-1, 0, 0) } do
		local side = Vector3.new(d.Z, 0, -d.X)
		PropService.Spot("Pit", "Barrel", CFrame.new(center + d * 36 + side * 1.4))
		PropService.Spot("Pit", "Barrel", CFrame.new(center + d * 36 - side * 1.4))
	end
	for _, at in { Vector3.new(28, 0, -12), Vector3.new(-28, 0, 12) } do
		local pos = center + at
		PropService.Spot("Pit", "Table", CFrame.lookAt(pos, pos + Vector3.new(0, 0, 1)))
		for _, o in { Vector3.new(0, 0, 3.6), Vector3.new(0, 0, -3.6) } do
			PropService.Spot("Pit", "Chair", CFrame.lookAt(pos + o, pos))
		end
	end
	-- hazard: a fire pit in the middle of the ring (it sets you on fire)
	firePit(model, center, 3.4)
	model.Parent = root
	return { name = "Pit", display = "The Courtyard", spawns = ring(center, 22, 8, 3.5), center = center, model = model }
end

-- Rooftop: two levels joined by stairs and railings ------------------------------------------
local function buildRooftop(): MapInfo
	local c = Vector3.new(2000, 0, 0)
	local model = Instance.new("Model")
	model.Name = "Rooftop"
	local concrete = Color3.fromRGB(120, 120, 128)
	part(model, { Name = "Street", Size = Vector3.new(110, 2, 110), CFrame = CFrame.new(c + Vector3.new(0, -1, 0)), Color = Color3.fromRGB(60, 60, 66), Material = Enum.Material.Asphalt })
	-- the building; its roof is the upper level (y = 22)
	local roofY = 22
	local bPos = c + Vector3.new(0, roofY / 2, -18)
	part(model, { Name = "Building", Size = Vector3.new(56, roofY, 40), CFrame = CFrame.new(bPos), Color = Color3.fromRGB(150, 95, 75), Material = Enum.Material.Brick })
	part(model, { Name = "Roof", Size = Vector3.new(56, 0.6, 40), CFrame = CFrame.new(c + Vector3.new(0, roofY + 0.3, -18)), Color = concrete, Material = Enum.Material.Concrete })
	-- the roof edge: railings only at the corners, and between them nothing but a knee-high
	-- yellow lip. Thrown over it you fall to the street, and a fall that far kills
	-- (Config.LethalFall).
	local railColor = Color3.fromRGB(40, 40, 44)
	local function rail(cf: CFrame, len: number)
		part(model, { Name = "Rail", Size = Vector3.new(len, 0.4, 0.4), CFrame = cf + Vector3.new(0, 3, 0), Color = railColor, Material = Enum.Material.Metal })
		part(model, { Name = "RailBase", Size = Vector3.new(len, 1, 0.5), CFrame = cf + Vector3.new(0, 0.5, 0), Color = railColor, Material = Enum.Material.Metal })
	end
	local function lip(cf: CFrame, len: number)
		part(model, { Name = "Ledge", Size = Vector3.new(len, 0.5, 0.6), CFrame = cf + Vector3.new(0, 0.25, 0), Color = Color3.fromRGB(230, 190, 40), Material = Enum.Material.SmoothPlastic })
	end
	local top = roofY + 0.6
	local side = CFrame.Angles(0, math.rad(90), 0)
	-- front (z = 2): corners railed, 36 studs open in the middle
	rail(CFrame.new(c + Vector3.new(-22, top, 1.75)), 8)
	rail(CFrame.new(c + Vector3.new(22, top, 1.75)), 8)
	lip(CFrame.new(c + Vector3.new(0, top, 1.7)), 36)
	-- back (z = -38)
	rail(CFrame.new(c + Vector3.new(-17, top, -37.75)), 18)
	rail(CFrame.new(c + Vector3.new(17, top, -37.75)), 18)
	lip(CFrame.new(c + Vector3.new(0, top, -37.7)), 16)
	-- west (x = -28)
	rail(CFrame.new(c + Vector3.new(-27.75, top, -32)) * side, 12)
	rail(CFrame.new(c + Vector3.new(-27.75, top, -4)) * side, 12)
	lip(CFrame.new(c + Vector3.new(-27.7, top, -18)) * side, 16)
	-- east (x = 28): open from the stair landing to the front corner
	lip(CFrame.new(c + Vector3.new(27.7, top, -15)) * side, 34)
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
	-- street boundary: the fronts of the buildings all round (city(), below), the sidewalk in
	-- front of them included (and across the side streets)
	for _, d in { Vector3.new(64.5, 0, 0), Vector3.new(-64.5, 0, 0), Vector3.new(0, 0, 64.5), Vector3.new(0, 0, -64.5) } do
		local size = if d.X ~= 0 then Vector3.new(1, 80, 130) else Vector3.new(130, 80, 1)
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
	-- a steam vent near the open front edge: it blasts whoever stands on it up and that way
	steamVent(model, CFrame.lookAt(c + Vector3.new(-6, top, -9), c + Vector3.new(-6, top, 2)))
	city(model, c, Random.new(23), 55)

	-- breakable props: crates by the AC unit, barrels by the water tank, a table and chairs on the
	-- roof; crates, barrels and two cafe tables down on the street
	crateStack("Rooftop", CFrame.new(c + Vector3.new(-21, top, -33)), 3)
	PropService.Spot("Rooftop", "Barrel", CFrame.new(c + Vector3.new(22, top, -24)))
	PropService.Spot("Rooftop", "Barrel", CFrame.new(c + Vector3.new(24.5, top, -21)))
	PropService.Spot("Rooftop", "Table", CFrame.new(c + Vector3.new(6, top, -6)))
	PropService.Spot("Rooftop", "Chair", CFrame.lookAt(c + Vector3.new(1.5, top, -6), c + Vector3.new(6, top, -6)))
	PropService.Spot("Rooftop", "Chair", CFrame.lookAt(c + Vector3.new(10.5, top, -6), c + Vector3.new(6, top, -6)))
	crateStack("Rooftop", CFrame.new(c + Vector3.new(-46, 0, -46)), 3)
	crateStack("Rooftop", CFrame.lookAt(c + Vector3.new(-46, 0, 44), c), 2)
	for _, x in { -44, -41.5 } do
		PropService.Spot("Rooftop", "Barrel", CFrame.new(c + Vector3.new(x, 0, 8)))
	end
	for _, pos in { Vector3.new(30, 0, 44), Vector3.new(-8, 0, 44) } do
		PropService.Spot("Rooftop", "Table", CFrame.new(c + pos))
		for _, o in { Vector3.new(4.5, 0, 0), Vector3.new(-4.5, 0, 0) } do
			PropService.Spot("Rooftop", "Chair", CFrame.lookAt(c + pos + o, c + pos))
		end
	end
	model.Parent = root
	local spawns = {}
	for i = 0, 3 do
		table.insert(spawns, CFrame.lookAt(c + Vector3.new(-20 + i * 12, top + 3.5, -18), c + Vector3.new(0, top + 3.5, -18)))
		table.insert(spawns, CFrame.lookAt(c + Vector3.new(-30 + i * 18, 3.5, 22), c + Vector3.new(0, 3.5, 0)))
	end
	return { name = "Rooftop", display = "Rooftop", spawns = spawns, center = c, model = model }
end

-- Bar ------------------------------------------------------------------------------------
local function buildBar(): MapInfo
	local c = Vector3.new(-2000, 0, 0)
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
	-- hazards: a fireplace in the west wall, a sparking fuse box on the east wall
	fireplace(model, c + Vector3.new(-W / 2 + 0.6, 0, 10), Vector3.new(1, 0, 0))
	fuseBox(model, c + Vector3.new(W / 2 - 0.9, 4, -4), Vector3.new(-1, 0, 0))
	model.Parent = root

	-- tables with a chair either side, chairs along the counter, crates and barrels in the corners
	for _, pos in { Vector3.new(-20, 0, 6), Vector3.new(0, 0, 10), Vector3.new(20, 0, 6), Vector3.new(-12, 0, 20), Vector3.new(12, 0, 20) } do
		PropService.Spot("Bar", "Table", CFrame.new(c + pos))
		for _, o in { Vector3.new(4.5, 0, 0), Vector3.new(-4.5, 0, 0) } do
			PropService.Spot("Bar", "Chair", CFrame.lookAt(c + pos + o, c + pos))
		end
	end
	for i = -5, 5, 2 do
		PropService.Spot("Bar", "Chair", CFrame.new(c + Vector3.new(i * 4, 0, -D / 2 + 10.5)))
	end
	for _, x in { -1, 1 } do
		crateStack(model.Name, CFrame.new(c + Vector3.new(x * 34, 0, -D / 2 + 4)), 3)
		PropService.Spot("Bar", "Barrel", CFrame.new(c + Vector3.new(x * 38, 0, D / 2 - 4)))
		PropService.Spot("Bar", "Barrel", CFrame.new(c + Vector3.new(x * 35, 0, D / 2 - 3.5)))
	end
	city(model, c, Random.new(31), 52)

	local spawns = {}
	for i = 0, 7 do
		local x = -30 + (i % 4) * 20
		local z = if i < 4 then -10 else 26
		table.insert(spawns, CFrame.lookAt(c + Vector3.new(x, 3.5, z), c + Vector3.new(0, 3.5, 8)))
	end
	return { name = "Bar", display = "The Knuckle Bar", spawns = spawns, center = c, model = model }
end

-- Every breakable prop on the map back where it started (the start of a round).
function MapBuilder.ResetProps(mapName: string)
	PropService.Reset(mapName)
end

-- Training gym ----------------------------------------------------------------------------
local function buildTraining(): MapInfo
	local c = Vector3.new(0, 0, 2000)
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
	countryside(model, c, Random.new(41), 75)

	-- breakable props to throw people into: a row of crates along the east wall, barrels, a table
	-- and chairs
	for _, z in { -12, -4, 4, 12 } do
		crateStack("Training", CFrame.lookAt(c + Vector3.new(60, 0, z), c + Vector3.new(0, 0, z)), if z == -4 or z == 12 then 3 else 2)
	end
	for _, pos in { Vector3.new(-56, 0, -44), Vector3.new(-53, 0, -46), Vector3.new(-56, 0, -48) } do
		PropService.Spot("Training", "Barrel", CFrame.new(c + pos))
	end
	PropService.Spot("Training", "Table", CFrame.new(c + Vector3.new(40, 0, 40)))
	for _, o in { Vector3.new(4.5, 0, 0), Vector3.new(-4.5, 0, 0) } do
		PropService.Spot("Training", "Chair", CFrame.lookAt(c + Vector3.new(40, 0, 40) + o, c + Vector3.new(40, 0, 40)))
	end
	model.Parent = root
	local spawns = {}
	for i = 0, 7 do
		table.insert(spawns, CFrame.lookAt(c + Vector3.new(-21 + i * 6, 3.5, 10), c + Vector3.new(-21 + i * 6, 3.5, -20)))
	end
	return { name = "Training", display = "Training Gym", spawns = spawns, center = c, model = model }
end

-- Tutorial ring ---------------------------------------------------------------------------
-- Where the tutorial plays (client/Tutorial; RoundService moves a player in and out): a boxing
-- ring out in the fields, ropes all round, three training dummies on pads across from where you
-- start and room for a run-up to the flying kick. No hazards and nothing to break.
local function buildTutorial(): MapInfo
	local c = Vector3.new(2000, 0, 2000)
	local model = Instance.new("Model")
	model.Name = "Tutorial"
	local HALF = 21 -- ropes this far from the middle
	part(model, { Name = "Floor", Size = Vector3.new(HALF * 2 + 6, 2, HALF * 2 + 6), CFrame = CFrame.new(c + Vector3.new(0, -1, 0)), Color = Color3.fromRGB(46, 58, 104), Material = Enum.Material.Fabric })
	part(model, { Name = "Canvas", Size = Vector3.new(HALF * 2, 0.06, HALF * 2), CFrame = CFrame.new(c + Vector3.new(0, 0.03, 0)), Color = Color3.fromRGB(226, 216, 192), Material = Enum.Material.Fabric, CanCollide = false })
	part(model, {
		Name = "CenterMark",
		Shape = Enum.PartType.Cylinder,
		Size = Vector3.new(0.05, 9, 9),
		CFrame = CFrame.new(c + Vector3.new(0, 0.07, 0)) * CFrame.Angles(0, 0, math.rad(90)),
		Color = Color3.fromRGB(150, 40, 40),
		Material = Enum.Material.Fabric,
		CanCollide = false,
	})
	-- corner posts (red and blue corners, white neutrals) and three ropes a side
	local corners = { Vector3.new(HALF, 0, HALF), Vector3.new(-HALF, 0, HALF), Vector3.new(-HALF, 0, -HALF), Vector3.new(HALF, 0, -HALF) }
	local padColors = { Color3.fromRGB(200, 40, 40), Color3.fromRGB(235, 235, 235), Color3.fromRGB(40, 80, 200), Color3.fromRGB(235, 235, 235) }
	for i, o in corners do
		part(model, { Name = "Post", Size = Vector3.new(0.9, 5.6, 0.9), CFrame = CFrame.new(c + o + Vector3.new(0, 2.8, 0)), Color = Color3.fromRGB(196, 186, 160), Material = Enum.Material.Metal })
		part(model, { Name = "CornerPad", Size = Vector3.new(1.3, 3.4, 1.3), CFrame = CFrame.new(c + o + Vector3.new(0, 3, 0)), Color = padColors[i], Material = Enum.Material.Fabric, CanCollide = false })
	end
	local ropeColors = { Color3.fromRGB(200, 40, 40), Color3.fromRGB(240, 240, 240), Color3.fromRGB(40, 80, 200) }
	for i = 1, 4 do
		local a, b = corners[i], corners[i % 4 + 1]
		local mid = c + (a + b) / 2
		local along = (b - a).Unit
		for k, y in { 1.6, 2.9, 4.2 } do
			part(model, {
				Name = "Rope",
				Shape = Enum.PartType.Cylinder,
				Size = Vector3.new(HALF * 2, 0.3, 0.3),
				CFrame = CFrame.fromMatrix(mid + Vector3.new(0, y, 0), along, Vector3.yAxis),
				Color = ropeColors[k],
				Material = Enum.Material.Fabric,
				CanCollide = false,
			})
		end
		-- (the ropes keep you in: an invisible wall just behind them)
		local out = Vector3.new(along.Z, 0, -along.X)
		if out:Dot(mid - c) < 0 then
			out = -out
		end
		wall(model, CFrame.lookAt(mid + out * 0.8 + Vector3.new(0, 20, 0), mid + out * 2 + Vector3.new(0, 20, 0)), Vector3.new(HALF * 2 + 4, 40, 1))
	end
	-- the dummies' pads, across the ring from where you start
	local spots = {}
	for i, x in { -9, 0, 9 } do
		local pos = c + Vector3.new(x, 0, -10)
		part(model, { Name = "Pad", Shape = Enum.PartType.Cylinder, Size = Vector3.new(0.3, 6, 6), CFrame = CFrame.new(pos + Vector3.new(0, 0.1, 0)) * CFrame.Angles(0, 0, math.rad(90)), Color = Color3.fromRGB(255, 140, 60), Material = Enum.Material.SmoothPlastic, CanCollide = false })
		spots[i] = CFrame.lookAt(pos + Vector3.new(0, 3.5, 0), pos + Vector3.new(0, 3.5, 10))
	end
	MapBuilder.TutorialDummySpots = spots
	sign(model, CFrame.new(c + Vector3.new(0, 9, -HALF - 4)), "TUTORIAL", Color3.fromRGB(236, 196, 104))
	for _, x in { -6, 6 } do
		part(model, { Name = "SignPost", Size = Vector3.new(0.6, 7, 0.6), CFrame = CFrame.new(c + Vector3.new(x, 3.5, -HALF - 4)), Color = Color3.fromRGB(70, 50, 36), Material = Enum.Material.Wood })
	end
	countryside(model, c, Random.new(61), HALF + 12)
	model.Parent = root
	local spawns = {}
	for i = 0, 4 do
		local pos = c + Vector3.new(-10 + i * 5, 3.5, 11)
		table.insert(spawns, CFrame.lookAt(pos, pos + Vector3.new(0, 0, -1)))
	end
	return { name = "Tutorial", display = "Tutorial", spawns = spawns, center = c, model = model }
end

-- Admin test room -------------------------------------------------------------------------
-- An empty box with a grid floor and a row of training dummies, for admins to try physics changes
-- (F2) on. Only admins can go there (the Admin button; RoundService).
local function buildAdmin(): MapInfo
	local c = Vector3.new(0, 0, -2000)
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
	countryside(model, c, Random.new(53), half + 10)

	-- breakable props behind the dummies (knock a dummy into them), a table and chairs, barrels
	for _, x in { -30, -15, 0, 15, 30 } do
		crateStack("Admin", CFrame.lookAt(c + Vector3.new(x, 0, -38), c + Vector3.new(x, 0, 0)), if x == 0 then 3 else 2)
	end
	PropService.Spot("Admin", "Table", CFrame.new(c + Vector3.new(30, 0, 26)))
	for _, o in { Vector3.new(4.5, 0, 0), Vector3.new(-4.5, 0, 0) } do
		PropService.Spot("Admin", "Chair", CFrame.lookAt(c + Vector3.new(30, 0, 26) + o, c + Vector3.new(30, 0, 26)))
	end
	for _, pos in { Vector3.new(-34, 0, 30), Vector3.new(-31, 0, 32) } do
		PropService.Spot("Admin", "Barrel", CFrame.new(c + pos))
	end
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
	MapBuilder.Tutorial = buildTutorial()
	MapBuilder.Admin = buildAdmin()
	-- haze: the backdrops fade into it at the horizon instead of ending
	local air = Lighting:FindFirstChildOfClass("Atmosphere") or Instance.new("Atmosphere")
	air.Density = 0.34
	air.Offset = 0.12
	air.Color = Color3.fromRGB(200, 196, 188)
	air.Decay = Color3.fromRGB(116, 124, 138)
	air.Glare = 0.1
	air.Haze = 1.4
	air.Parent = Lighting
end

function MapBuilder.Get(name: string): MapInfo
	return MapBuilder.Maps[name] or MapBuilder.Maps.Pit
end

return MapBuilder

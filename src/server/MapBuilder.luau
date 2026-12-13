--!strict
-- Builds the arenas from code at server start: the Courtyard (key "Pit"), the Rooftop, the Office
-- tower, the Foundry, the Training gym, the tutorial ring and the admin test room. Each stands in
-- its own backdrop (countryside or city stretching off into the haze: nobody fights on a platform
-- floating in the sky). The arenas have breakable props (crates, barrels, chairs, tables:
-- server/PropService), glass that smashes (the Office's: server/WindowService) and hazards
-- (server/HazardService): the Rooftop's open edges and steam vent, the Office's windows and the
-- long drop behind them, the Courtyard's fire pit, the Foundry's belts into the furnace's fire,
-- its steam vents and fuse box.
-- Keeping maps in code means the place file stays tiny and every map is reviewable in git.

local CollectionService = game:GetService("CollectionService")
local Lighting = game:GetService("Lighting")
local Workspace = game:GetService("Workspace")

local PropService = require(script.Parent.PropService)
local WindowService = require(script.Parent.WindowService)

local MapBuilder = {}

export type MapInfo = {
	name: string,
	display: string,
	spawns: { CFrame },
	center: Vector3,
	model: Model,
}

MapBuilder.Maps = {} :: { [string]: MapInfo }
MapBuilder.Order = { "Pit", "Rooftop", "Office", "Foundry" }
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

-- The ground under and around a map, its top just under the arena's floor. (Thick: a body
-- falling off a tower lands on it at 200 studs/s and must not go through.)
local function backdropGround(parent: Instance, c: Vector3, color: Color3, material: Enum.Material)
	part(parent, { Name = "Backdrop", Size = Vector3.new(BACKDROP, 20, BACKDROP), CFrame = CFrame.new(c + Vector3.new(0, -10.4, 0)), Color = color, Material = material })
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
	if h > 120 then
		-- a tower: glass from the lobby up
		scenery(parent, {
			Name = "Glass",
			Size = Vector3.new(w - 2.4, h - 12, 0.3),
			CFrame = cf * CFrame.new(0, 4, -d / 2 - 0.1),
			Color = Color3.fromRGB(70, 92, 116),
			Material = Enum.Material.Glass,
			Reflectance = 0.2,
			CastShadow = false,
		})
		return
	end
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
-- (`inner` studs from the middle: they hide the invisible walls), towers further off. `c` is on
-- the street. `opts.tall` scales every building's height (downtown: towers); `opts.clear` =
-- {lo, hi} (world heights): no roof between them, so none can catch a body thrown off the map
-- before the fall kills it (a roof that would be there is lowered under `lo`).
type CityOpts = { tall: number?, clear: { number }? }
local function city(parent: Instance, c: Vector3, rng: Random, inner: number, opts: CityOpts?)
	local tall = opts and opts.tall or 1
	local clear = opts and opts.clear
	local function height(lo: number, hi: number): number
		local h = rng:NextNumber(lo, hi) * tall
		if clear and c.Y + h > clear[1] and c.Y + h < clear[2] then
			h = clear[1] - c.Y - rng:NextNumber(4, 24)
		end
		return h
	end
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
				building(parent, rng, base, base - out * 50, w - 0.4, d, height(28, 80))
			end
			t += w
		end
		-- down that street: more buildings either side, fading off
		for k = 1, 6 do
			for _, s in { -1, 1 } do
				local h = height(30, 110)
				local pos = c + out * (inner + 50 + k * 34) + along * (s * 24)
				building(parent, rng, pos, pos - along * s, 30, 28, h)
			end
		end
	end
	-- the skyline
	for _ = 1, 40 do
		local pos = ringPoint(rng, c, 300, 760)
		local w = rng:NextNumber(30, 60)
		building(parent, rng, pos, c, w, w, height(80, 300))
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

-- Rooftop ----------------------------------------------------------------------------------
-- The roof of a tall building, the street 110 studs down. Railings only at the corners; between
-- them a knee-high yellow lip and then nothing: thrown over the edge, a body falls to the street
-- and dies (Config.LethalFall). A stairwell hut, a water tank on stilts, AC units, a skylight and a
-- billboard to slam into; a steam vent near the front edge blasts whoever is on it toward the
-- drop. All round, across the streets, the roofs of the next blocks: every one of them well below
-- (a deadly drop too) or a tower going up past this one.
local ROOF_DROP = 110

local function buildRooftop(): MapInfo
	local c = Vector3.new(2000, 0, 0)
	local model = Instance.new("Model")
	model.Name = "Rooftop"
	local HX, HZ = 36, 28
	local concrete = Color3.fromRGB(120, 120, 128)
	local railColor = Color3.fromRGB(40, 40, 44)
	local brick = Color3.fromRGB(150, 95, 75)

	-- the building: its roof is the arena (top at y = 0)
	part(model, { Name = "Roof", Size = Vector3.new(HX * 2, 1, HZ * 2), CFrame = CFrame.new(c + Vector3.new(0, -0.5, 0)), Color = concrete, Material = Enum.Material.Concrete })
	part(model, { Name = "Building", Size = Vector3.new(HX * 2 - 0.6, ROOF_DROP - 1, HZ * 2 - 0.6), CFrame = CFrame.new(c + Vector3.new(0, -(ROOF_DROP + 1) / 2, 0)), Color = brick, Material = Enum.Material.Brick })
	part(model, { Name = "Cornice", Size = Vector3.new(HX * 2 + 0.8, 1.2, HZ * 2 + 0.8), CFrame = CFrame.new(c + Vector3.new(0, -1.6, 0)), Color = Color3.fromRGB(110, 70, 56), Material = Enum.Material.Concrete })
	-- rows of windows down every face
	local faces: { { at: Vector3, len: number } } = {
		{ at = Vector3.new(0, 0, HZ), len = HX * 2 },
		{ at = Vector3.new(0, 0, -HZ), len = HX * 2 },
		{ at = Vector3.new(HX, 0, 0), len = HZ * 2 },
		{ at = Vector3.new(-HX, 0, 0), len = HZ * 2 },
	}
	for _, f in faces do
		local out = f.at.Unit
		for y = -ROOF_DROP + 8, -7, 7 do
			local pos = c + f.at - out * 0.2 + Vector3.new(0, y, 0)
			scenery(model, {
				Name = "Windows",
				Size = Vector3.new(f.len - 5, 2.6, 0.3),
				CFrame = CFrame.lookAt(pos, pos + out),
				Color = Color3.fromRGB(58, 72, 92),
				Material = Enum.Material.Glass,
				Reflectance = 0.15,
				CastShadow = false,
			})
		end
	end

	-- the roof edge: railings round the corners, a yellow lip between them (and the drop)
	local function rail(from: Vector3, to: Vector3)
		local mid = (from + to) / 2
		local len = (to - from).Magnitude
		local cf = CFrame.lookAt(mid, mid + (to - from)) * CFrame.Angles(0, math.rad(90), 0)
		part(model, { Name = "Rail", Size = Vector3.new(len, 0.4, 0.4), CFrame = cf + Vector3.new(0, 3.2, 0), Color = railColor, Material = Enum.Material.Metal })
		part(model, { Name = "RailMid", Size = Vector3.new(len, 0.25, 0.25), CFrame = cf + Vector3.new(0, 1.8, 0), Color = railColor, Material = Enum.Material.Metal })
		for k = 0, 2 do
			part(model, { Name = "RailPost", Size = Vector3.new(0.35, 3.2, 0.35), CFrame = CFrame.new(from:Lerp(to, k / 2) + Vector3.new(0, 1.6, 0)), Color = railColor, Material = Enum.Material.Metal })
		end
	end
	local function lip(from: Vector3, to: Vector3)
		local mid = (from + to) / 2
		local cf = CFrame.lookAt(mid, mid + (to - from)) * CFrame.Angles(0, math.rad(90), 0)
		part(model, { Name = "Ledge", Size = Vector3.new((to - from).Magnitude, 0.5, 0.6), CFrame = cf + Vector3.new(0, 0.25, 0), Color = Color3.fromRGB(230, 190, 40), Material = Enum.Material.SmoothPlastic })
	end
	local RAILED = 10 -- studs of railing each way from a corner
	local ex, ez = HX - 0.3, HZ - 0.3
	for _, sx in { -1, 1 } do
		for _, sz in { -1, 1 } do
			local corner = c + Vector3.new(sx * ex, 0, sz * ez)
			rail(corner, corner - Vector3.new(sx * RAILED, 0, 0))
			rail(corner, corner - Vector3.new(0, 0, sz * RAILED))
		end
	end
	for _, sz in { -1, 1 } do
		lip(c + Vector3.new(-ex + RAILED, 0, sz * ez), c + Vector3.new(ex - RAILED, 0, sz * ez))
	end
	for _, sx in { -1, 1 } do
		lip(c + Vector3.new(sx * ex, 0, -ez + RAILED), c + Vector3.new(sx * ex, 0, ez - RAILED))
	end

	-- the stairwell hut (the way down: its door is locked)
	local hut = c + Vector3.new(-24, 0, -17)
	part(model, { Name = "Stairwell", Size = Vector3.new(10, 9, 8), CFrame = CFrame.new(hut + Vector3.new(0, 4.5, 0)), Color = brick, Material = Enum.Material.Brick })
	part(model, { Name = "StairwellRoof", Size = Vector3.new(11, 0.6, 9), CFrame = CFrame.new(hut + Vector3.new(0, 9.3, 0)), Color = concrete, Material = Enum.Material.Concrete })
	part(model, { Name = "Door", Size = Vector3.new(0.2, 7, 3.6), CFrame = CFrame.new(hut + Vector3.new(5.05, 3.5, 0.5)), Color = Color3.fromRGB(70, 74, 80), Material = Enum.Material.DiamondPlate })
	local lamp = part(model, { Name = "DoorLamp", Size = Vector3.new(0.6, 0.6, 1.2), CFrame = CFrame.new(hut + Vector3.new(5.3, 7.8, 0.5)), Color = Color3.fromRGB(255, 230, 170), Material = Enum.Material.Neon, CanCollide = false })
	local light = Instance.new("PointLight")
	light.Range = 18
	light.Brightness = 1.2
	light.Color = Color3.fromRGB(255, 220, 170)
	light.Parent = lamp

	-- the water tank on its stilts (you can be thrown under it, or into a leg)
	local tank = c + Vector3.new(24, 0, -17)
	for _, o in { Vector3.new(3, 0, 3), Vector3.new(-3, 0, 3), Vector3.new(3, 0, -3), Vector3.new(-3, 0, -3) } do
		part(model, { Name = "TankLeg", Size = Vector3.new(0.8, 8, 0.8), CFrame = CFrame.new(tank + o + Vector3.new(0, 4, 0)), Color = railColor, Material = Enum.Material.Metal })
	end
	part(model, { Name = "TankDeck", Size = Vector3.new(8.4, 0.6, 8.4), CFrame = CFrame.new(tank + Vector3.new(0, 8.3, 0)), Color = Color3.fromRGB(70, 60, 50), Material = Enum.Material.WoodPlanks })
	local up = CFrame.Angles(0, 0, math.rad(90))
	part(model, { Name = "WaterTank", Shape = Enum.PartType.Cylinder, Size = Vector3.new(9, 7.6, 7.6), CFrame = CFrame.new(tank + Vector3.new(0, 13.1, 0)) * up, Color = Color3.fromRGB(110, 80, 60), Material = Enum.Material.Wood })
	part(model, { Name = "TankLid", Shape = Enum.PartType.Cylinder, Size = Vector3.new(0.6, 8.2, 8.2), CFrame = CFrame.new(tank + Vector3.new(0, 17.9, 0)) * up, Color = Color3.fromRGB(80, 60, 46), Material = Enum.Material.Wood })
	for _, y in { 10.4, 15.6 } do
		part(model, { Name = "Hoop", Shape = Enum.PartType.Cylinder, Size = Vector3.new(0.3, 7.8, 7.8), CFrame = CFrame.new(tank + Vector3.new(0, y, 0)) * up, Color = Color3.fromRGB(60, 58, 56), Material = Enum.Material.Metal })
	end

	-- AC units, a skylight, vent pipes, the billboard
	for _, x in { -4, 6 } do
		local at = c + Vector3.new(x, 0, -22)
		part(model, { Name = "AC", Size = Vector3.new(6, 4, 5), CFrame = CFrame.new(at + Vector3.new(0, 2, 0)), Color = Color3.fromRGB(180, 180, 185), Material = Enum.Material.DiamondPlate })
		part(model, { Name = "Fan", Shape = Enum.PartType.Cylinder, Size = Vector3.new(0.3, 3.4, 3.4), CFrame = CFrame.new(at + Vector3.new(0, 4.15, 0)) * up, Color = Color3.fromRGB(50, 52, 56), Material = Enum.Material.Metal })
	end
	local sky = c + Vector3.new(-20, 0, 8)
	part(model, { Name = "SkylightFrame", Size = Vector3.new(8, 1.4, 8), CFrame = CFrame.new(sky + Vector3.new(0, 0.7, 0)), Color = concrete, Material = Enum.Material.Concrete })
	part(model, { Name = "Skylight", Size = Vector3.new(7.2, 0.2, 7.2), CFrame = CFrame.new(sky + Vector3.new(0, 1.5, 0)), Color = Color3.fromRGB(150, 190, 210), Material = Enum.Material.Glass, Transparency = 0.4 })
	for _, o in { Vector3.new(30, 0, -24), Vector3.new(31.6, 0, -21.6) } do
		part(model, { Name = "VentPipe", Shape = Enum.PartType.Cylinder, Size = Vector3.new(2.6, 1, 1), CFrame = CFrame.new(c + o + Vector3.new(0, 1.3, 0)) * up, Color = Color3.fromRGB(150, 150, 156), Material = Enum.Material.Metal })
	end
	for _, x in { -7, 7 } do
		part(model, { Name = "BillboardPost", Size = Vector3.new(0.8, 10, 0.8), CFrame = CFrame.new(c + Vector3.new(x, 5, -HZ + 1.5)), Color = railColor, Material = Enum.Material.Metal })
	end
	sign(model, CFrame.new(c + Vector3.new(0, 10, -HZ + 1.2)), "ROOFTOP", Color3.fromRGB(120, 220, 255))
	-- a steam vent near the open front edge: it blasts whoever stands on it up and over
	steamVent(model, CFrame.lookAt(c + Vector3.new(12, 0, 18), c + Vector3.new(12, 0, HZ)))
	-- the next blocks across the streets: roofs well below this one, towers above it
	city(model, c + Vector3.new(0, -ROOF_DROP, 0), Random.new(23), 58, { tall = 1.5, clear = { -34, 26 } })

	-- breakable props: crates by the stairwell and in a corner, barrels by the water tank and in
	-- the other corner, a table and chairs
	crateStack("Rooftop", CFrame.lookAt(c + Vector3.new(-24, 0, -8), c), 3)
	crateStack("Rooftop", CFrame.lookAt(c + Vector3.new(-29, 0, 21), c), 2)
	PropService.Spot("Rooftop", "Barrel", CFrame.new(c + Vector3.new(17, 0, -24)))
	PropService.Spot("Rooftop", "Barrel", CFrame.new(c + Vector3.new(19.6, 0, -25.4)))
	PropService.Spot("Rooftop", "Barrel", CFrame.new(c + Vector3.new(30, 0, 21)))
	local tablePos = c + Vector3.new(22, 0, 6)
	PropService.Spot("Rooftop", "Table", CFrame.new(tablePos))
	for _, o in { Vector3.new(4.5, 0, 0), Vector3.new(-4.5, 0, 0) } do
		PropService.Spot("Rooftop", "Chair", CFrame.lookAt(tablePos + o, tablePos))
	end
	model.Parent = root
	return { name = "Rooftop", display = "Rooftop", spawns = ring(c + Vector3.new(0, 0, 2), 13, 8, 3.5), center = c, model = model }
end

-- Glass that breaks (server/WindowService): a pane is one anchored part, its thin side along
-- `cf`'s Z, tagged for the service with the map it is on.
local GLASS = Color3.fromRGB(170, 205, 225)
local function pane(parent: Instance, map: string, cf: CFrame, size: Vector3, transparency: number)
	local p = part(parent, {
		Name = "Window",
		CFrame = cf,
		Size = size,
		Color = GLASS,
		Material = Enum.Material.Glass,
		Transparency = transparency,
		Reflectance = 0.1,
		CastShadow = false,
	})
	p:SetAttribute("KD_Map", map)
	CollectionService:AddTag(p, WindowService.Tag)
end

-- A wall of glass panes on the floor from `a` to `b`, `count` panes between thin steel posts,
-- `tall` high; pane number `door` (if any) left open.
local function glassWall(parent: Instance, map: string, a: Vector3, b: Vector3, count: number, tall: number, transparency: number, door: number?)
	local step = (b - a) / count
	local across = step.Unit
	local steel = Color3.fromRGB(58, 62, 68)
	for i = 0, count do
		part(parent, { Name = "Mullion", Size = Vector3.new(0.5, tall, 0.5), CFrame = CFrame.new(a + step * i + Vector3.new(0, tall / 2, 0)), Color = steel, Material = Enum.Material.Metal })
	end
	for i = 1, count do
		if i == door then
			continue
		end
		local mid = a + step * (i - 0.5)
		local frame = CFrame.fromMatrix(mid, across, Vector3.yAxis)
		part(parent, { Name = "Sill", Size = Vector3.new(step.Magnitude, 0.5, 0.6), CFrame = frame * CFrame.new(0, 0.25, 0), Color = steel, Material = Enum.Material.Metal })
		part(parent, { Name = "Head", Size = Vector3.new(step.Magnitude, 0.4, 0.6), CFrame = frame * CFrame.new(0, tall - 0.2, 0), Color = steel, Material = Enum.Material.Metal })
		pane(parent, map, frame * CFrame.new(0, 0.5 + (tall - 0.9) / 2, 0), Vector3.new(step.Magnitude - 0.5, tall - 0.9, 0.3), transparency)
	end
end

-- A potted plant.
local function plant(parent: Instance, pos: Vector3)
	part(parent, {
		Name = "Pot",
		Shape = Enum.PartType.Cylinder,
		Size = Vector3.new(2, 2.2, 2.2),
		CFrame = CFrame.new(pos + Vector3.new(0, 1, 0)) * CFrame.Angles(0, 0, math.rad(90)),
		Color = Color3.fromRGB(196, 190, 180),
		Material = Enum.Material.CeramicTiles,
	})
	for k, o in { Vector3.new(0, 3.2, 0), Vector3.new(0.6, 2.6, 0.4), Vector3.new(-0.5, 2.8, -0.5) } do
		local d = 2.4 - k * 0.3
		part(parent, {
			Name = "Leaves",
			Shape = Enum.PartType.Ball,
			Size = Vector3.new(d, d, d),
			CFrame = CFrame.new(pos + o),
			Color = Color3.fromRGB(62, 120, 58),
			Material = Enum.Material.Grass,
			CanCollide = false,
			CastShadow = false,
		})
	end
end

-- Office ------------------------------------------------------------------------------------
-- One floor of an office tower, 200 studs above the street. Carpet tiles, two blocks of cubicles,
-- a glass-walled meeting room, a kitchen and lounge, the lift core in the middle; floor-to-ceiling
-- glass all round and nothing behind it but the drop. Throw someone hard into a pane and they
-- smash through it and fall to their death (server/WindowService, Config.LethalFall); the meeting
-- room's glass breaks the same way. Downtown all round: towers going up past this floor, the
-- street far below.
local OFFICE_DROP = 200

-- Six desks back to back along a spine partition, three a side, at `at`: each cell opens away
-- from the spine, with a desk, a monitor and a chair (a prop).
local function cubicles(model: Model, at: Vector3)
	local fabric = Color3.fromRGB(104, 112, 126)
	local trim = Color3.fromRGB(176, 178, 182)
	local desk = Color3.fromRGB(196, 178, 150)
	local CELL, TALL = 9, 5
	local function partition(cf: CFrame, len: number)
		part(model, { Name = "Partition", Size = Vector3.new(len, TALL, 0.4), CFrame = cf * CFrame.new(0, TALL / 2, 0), Color = fabric, Material = Enum.Material.Fabric })
		part(model, { Name = "PartitionTrim", Size = Vector3.new(len + 0.1, 0.15, 0.5), CFrame = cf * CFrame.new(0, TALL + 0.075, 0), Color = trim, Material = Enum.Material.Metal })
	end
	partition(CFrame.new(at), CELL * 3)
	for i = 0, 3 do
		partition(CFrame.new(at + Vector3.new((i - 1.5) * CELL, 0, 0)) * CFrame.Angles(0, math.rad(90), 0), CELL * 2)
	end
	for _, side in { -1, 1 } do
		for col = -1, 1 do
			local base = at + Vector3.new(col * CELL, 0, 0)
			-- (looking out of the spine, into the cell: -Z of `cell` is into it)
			local cell = CFrame.lookAt(base, base + Vector3.new(0, 0, side))
			part(model, { Name = "Desk", Size = Vector3.new(7.4, 0.3, 3.2), CFrame = cell * CFrame.new(0, 2.65, -2), Color = desk, Material = Enum.Material.Wood })
			for _, x in { -3.5, 3.5 } do
				part(model, { Name = "DeskSide", Size = Vector3.new(0.25, 2.5, 3), CFrame = cell * CFrame.new(x, 1.25, -2), Color = Color3.fromRGB(150, 150, 154), Material = Enum.Material.Metal })
			end
			part(model, { Name = "Monitor", Size = Vector3.new(2.6, 1.6, 0.2), CFrame = cell * CFrame.new(0, 3.95, -0.9), Color = Color3.fromRGB(30, 30, 34), Material = Enum.Material.SmoothPlastic })
			part(model, {
				Name = "Screen",
				Size = Vector3.new(2.3, 1.3, 0.05),
				CFrame = cell * CFrame.new(0, 3.95, -1.02),
				Color = Color3.fromRGB(90, 140, 190),
				Material = Enum.Material.Neon,
				CanCollide = false,
			})
			part(model, { Name = "MonitorStand", Size = Vector3.new(0.3, 0.6, 0.3), CFrame = cell * CFrame.new(0, 3.1, -0.9), Color = Color3.fromRGB(30, 30, 34), Material = Enum.Material.Metal })
			part(model, { Name = "Keyboard", Size = Vector3.new(1.8, 0.1, 0.6), CFrame = cell * CFrame.new(0, 2.85, -2.5), Color = Color3.fromRGB(40, 40, 44), Material = Enum.Material.SmoothPlastic, CanCollide = false })
			local seat = (cell * CFrame.new(0, 0, -5.4)).Position
			PropService.Spot("Office", "Chair", CFrame.lookAt(seat, base))
		end
	end
end

local function buildOffice(): MapInfo
	local c = Vector3.new(-2000, 0, 0)
	local model = Instance.new("Model")
	model.Name = "Office"
	local rng = Random.new(19)
	local HX, HZ, H = 64, 48, 20 -- the glass line this far from the middle; floor to ceiling
	local concrete = Color3.fromRGB(150, 150, 154)
	local towerGlass = Color3.fromRGB(52, 66, 84)
	local steel = Color3.fromRGB(58, 62, 68)

	-- the floor slab, carpet tiles on it, the ceiling and its lights
	part(model, { Name = "Slab", Size = Vector3.new(HX * 2 + 0.6, 2, HZ * 2 + 0.6), CFrame = CFrame.new(c + Vector3.new(0, -1, 0)), Color = concrete, Material = Enum.Material.Concrete })
	local TILE = 8
	for ix = -HX / TILE, HX / TILE - 1 do
		for iz = -HZ / TILE, HZ / TILE - 1 do
			local shade = if (ix + iz) % 2 == 0 then 0 else 8
			part(model, {
				Name = "Carpet",
				Size = Vector3.new(TILE - 0.06, 0.04, TILE - 0.06),
				CFrame = CFrame.new(c + Vector3.new((ix + 0.5) * TILE, 0.02, (iz + 0.5) * TILE)),
				Color = Color3.fromRGB(70 + shade + rng:NextInteger(0, 4), 76 + shade, 88 + shade),
				Material = Enum.Material.Carpet,
				CanCollide = false,
				CanQuery = false,
				CastShadow = false,
			})
		end
	end
	part(model, { Name = "Ceiling", Size = Vector3.new(HX * 2 + 0.6, 2, HZ * 2 + 0.6), CFrame = CFrame.new(c + Vector3.new(0, H + 1, 0)), Color = Color3.fromRGB(214, 212, 206), Material = Enum.Material.Plaster })
	for ix = -3, 3 do
		for iz = -2, 2 do
			local panel = part(model, {
				Name = "LightPanel",
				Size = Vector3.new(6, 0.2, 2),
				CFrame = CFrame.new(c + Vector3.new(ix * 17, H - 0.1, iz * 18 + 1)),
				Color = Color3.fromRGB(246, 246, 236),
				Material = Enum.Material.Neon,
				CanCollide = false,
				CastShadow = false,
			})
			if (ix + iz) % 2 == 0 then
				local light = Instance.new("SurfaceLight")
				light.Face = Enum.NormalId.Bottom
				light.Range = 20
				light.Brightness = 0.9
				light.Angle = 120
				light.Color = Color3.fromRGB(255, 250, 236)
				light.Parent = panel
			end
		end
	end

	-- the outer wall: floor-to-ceiling glass all round (it smashes), a corner column at each corner
	local corners = { Vector3.new(-HX, 0, -HZ), Vector3.new(HX, 0, -HZ), Vector3.new(HX, 0, HZ), Vector3.new(-HX, 0, HZ) }
	for i, a in corners do
		local b = corners[i % 4 + 1]
		local count = math.floor((b - a).Magnitude / 8 + 0.5)
		glassWall(model, "Office", c + a, c + b, count, H, 0.62)
		part(model, { Name = "Column", Size = Vector3.new(2, H, 2), CFrame = CFrame.new(c + a + Vector3.new(0, H / 2, 0)), Color = concrete, Material = Enum.Material.Concrete })
	end

	-- the lift core in the middle: three lift doors either side, the floor number
	local CX, CZ = 14, 9
	part(model, { Name = "Core", Size = Vector3.new(CX * 2, H, CZ * 2), CFrame = CFrame.new(c + Vector3.new(0, H / 2, 0)), Color = Color3.fromRGB(196, 190, 180), Material = Enum.Material.Plaster })
	for _, side in { -1, 1 } do
		for _, x in { -8, 0, 8 } do
			local at = c + Vector3.new(x, 0, side * (CZ + 0.1))
			part(model, { Name = "LiftFrame", Size = Vector3.new(5, 8, 0.2), CFrame = CFrame.new(at + Vector3.new(0, 4, 0)), Color = steel, Material = Enum.Material.Metal })
			for _, dx in { -1, 1 } do
				part(model, { Name = "LiftDoor", Size = Vector3.new(1.95, 7.4, 0.2), CFrame = CFrame.new(at + Vector3.new(dx * 1.02, 3.7, side * 0.1)), Color = Color3.fromRGB(176, 180, 186), Material = Enum.Material.Metal })
			end
			part(model, { Name = "LiftLight", Size = Vector3.new(1, 0.4, 0.1), CFrame = CFrame.new(at + Vector3.new(0, 8.6, side * 0.1)), Color = Color3.fromRGB(255, 190, 90), Material = Enum.Material.Neon, CanCollide = false })
		end
	end
	sign(model, CFrame.lookAt(c + Vector3.new(0, 12.5, CZ + 0.4), c + Vector3.new(0, 12.5, CZ + 5)), "FLOOR 52", Color3.fromRGB(236, 196, 104))
	sign(model, CFrame.lookAt(c + Vector3.new(0, 12.5, -CZ - 0.4), c + Vector3.new(0, 12.5, -CZ - 5)), "FLOOR 52", Color3.fromRGB(236, 196, 104))
	for _, x in { -40, 40 } do
		for _, z in { -8, 8 } do
			part(model, { Name = "Column", Size = Vector3.new(2.4, H, 2.4), CFrame = CFrame.new(c + Vector3.new(x, H / 2, z)), Color = concrete, Material = Enum.Material.Concrete })
		end
	end

	-- the west half: two blocks of cubicles, crates of supplies by the windows between them
	cubicles(model, c + Vector3.new(-38, 0, -26))
	cubicles(model, c + Vector3.new(-38, 0, 26))
	crateStack("Office", CFrame.lookAt(c + Vector3.new(-55, 0, 2), c), 3)
	-- a copier against the core
	part(model, { Name = "Copier", Size = Vector3.new(3, 3.6, 4.4), CFrame = CFrame.new(c + Vector3.new(-CX - 1.6, 1.8, 0)), Color = Color3.fromRGB(206, 206, 202), Material = Enum.Material.SmoothPlastic })
	part(model, { Name = "CopierPanel", Size = Vector3.new(0.1, 0.6, 1.4), CFrame = CFrame.new(c + Vector3.new(-CX - 3.15, 3.2, 1)), Color = Color3.fromRGB(110, 200, 140), Material = Enum.Material.Neon, CanCollide = false })

	-- the meeting room (north east): glass walls that break too, a long table, chairs
	local R0, R1 = Vector3.new(22, 0, -40), Vector3.new(52, 0, -16)
	glassWall(model, "Office", c + Vector3.new(R0.X, 0, R1.Z), c + Vector3.new(R1.X, 0, R1.Z), 5, H, 0.72, 3) -- (the door)
	glassWall(model, "Office", c + Vector3.new(R0.X, 0, R0.Z), c + Vector3.new(R0.X, 0, R1.Z), 4, H, 0.72)
	glassWall(model, "Office", c + Vector3.new(R0.X, 0, R0.Z), c + Vector3.new(R1.X, 0, R0.Z), 5, H, 0.72)
	glassWall(model, "Office", c + Vector3.new(R1.X, 0, R0.Z), c + Vector3.new(R1.X, 0, R1.Z), 4, H, 0.72)
	local room = c + (R0 + R1) / 2
	for _, dx in { -3, 3 } do
		local t = room + Vector3.new(dx, 0, 0)
		PropService.Spot("Office", "Table", CFrame.new(t))
		for _, dz in { -3.4, 3.4 } do
			PropService.Spot("Office", "Chair", CFrame.lookAt(t + Vector3.new(0, 0, dz), t))
		end
	end
	for _, dx in { -8, 8 } do
		PropService.Spot("Office", "Chair", CFrame.lookAt(room + Vector3.new(dx, 0, 0), room))
	end
	plant(model, room + Vector3.new(-12, 0, -9))
	plant(model, room + Vector3.new(12, 0, -9))

	-- the kitchen and lounge (south east): a counter, a fridge, a vending machine and a water
	-- cooler by the core, lunch tables, a sofa against the windows
	local white = Color3.fromRGB(232, 232, 228)
	part(model, { Name = "Counter", Size = Vector3.new(20, 3.4, 3.6), CFrame = CFrame.new(c + Vector3.new(38, 1.7, 22)), Color = Color3.fromRGB(110, 86, 64), Material = Enum.Material.Wood })
	part(model, { Name = "CounterTop", Size = Vector3.new(20.4, 0.3, 4), CFrame = CFrame.new(c + Vector3.new(38, 3.55, 22)), Color = white, Material = Enum.Material.Marble })
	part(model, { Name = "CoffeeMachine", Size = Vector3.new(1.4, 1.8, 1.2), CFrame = CFrame.new(c + Vector3.new(32, 4.6, 22)), Color = Color3.fromRGB(40, 40, 44), Material = Enum.Material.Metal })
	part(model, { Name = "Fridge", Size = Vector3.new(3.6, 8, 3.6), CFrame = CFrame.new(c + Vector3.new(50.2, 4, 22)), Color = white, Material = Enum.Material.Metal })
	part(model, { Name = "VendingMachine", Size = Vector3.new(3, 8, 4), CFrame = CFrame.new(c + Vector3.new(CX + 1.6, 4, -4)), Color = Color3.fromRGB(170, 40, 40), Material = Enum.Material.Metal })
	part(model, { Name = "VendingFront", Size = Vector3.new(0.1, 5, 2.6), CFrame = CFrame.new(c + Vector3.new(CX + 3.15, 4.6, -4)), Color = Color3.fromRGB(255, 220, 190), Material = Enum.Material.Neon, CanCollide = false })
	part(model, { Name = "Cooler", Size = Vector3.new(1.6, 3.4, 1.6), CFrame = CFrame.new(c + Vector3.new(CX + 1.4, 1.7, 4)), Color = white, Material = Enum.Material.SmoothPlastic })
	part(model, {
		Name = "CoolerBottle",
		Shape = Enum.PartType.Cylinder,
		Size = Vector3.new(1.8, 1.4, 1.4),
		CFrame = CFrame.new(c + Vector3.new(CX + 1.4, 4.3, 4)) * CFrame.Angles(0, 0, math.rad(90)),
		Color = Color3.fromRGB(120, 180, 230),
		Material = Enum.Material.Glass,
		Transparency = 0.3,
	})
	for _, x in { 30, 46 } do
		local t = c + Vector3.new(x, 0, 34)
		PropService.Spot("Office", "Table", CFrame.new(t))
		for _, dx in { -4.5, 4.5 } do
			PropService.Spot("Office", "Chair", CFrame.lookAt(t + Vector3.new(dx, 0, 0), t))
		end
	end
	local sofa = c + Vector3.new(38, 0, HZ - 4)
	local cushion = Color3.fromRGB(150, 84, 64)
	part(model, { Name = "Sofa", Size = Vector3.new(10, 1.6, 3.4), CFrame = CFrame.new(sofa + Vector3.new(0, 0.8, 0)), Color = cushion, Material = Enum.Material.Fabric })
	part(model, { Name = "SofaBack", Size = Vector3.new(10, 2.2, 0.9), CFrame = CFrame.new(sofa + Vector3.new(0, 2.7, 1.25)), Color = cushion, Material = Enum.Material.Fabric })
	for _, dx in { -5.45, 5.45 } do
		part(model, { Name = "SofaArm", Size = Vector3.new(0.9, 2.4, 3.4), CFrame = CFrame.new(sofa + Vector3.new(dx, 1.2, 0)), Color = cushion, Material = Enum.Material.Fabric })
	end
	crateStack("Office", CFrame.lookAt(c + Vector3.new(57, 0, -6), c), 2)
	for _, o in { Vector3.new(-HX + 3, 0, -HZ + 3), Vector3.new(HX - 3, 0, HZ - 3), Vector3.new(-HX + 3, 0, HZ - 3), Vector3.new(HX - 3, 0, -HZ + 3), Vector3.new(-CX - 2, 0, CZ + 2), Vector3.new(CX + 2, 0, -CZ - 2) } do
		plant(model, c + o)
	end

	-- outside: the tower's glass running down to the street and on up past the ceiling, a band at
	-- every floor
	local inset = Vector3.new(HX * 2 - 1, 0, HZ * 2 - 1)
	part(model, { Name = "Tower", Size = inset + Vector3.new(0, OFFICE_DROP - 2, 0), CFrame = CFrame.new(c + Vector3.new(0, -OFFICE_DROP / 2 - 1, 0)), Color = towerGlass, Material = Enum.Material.Glass, Reflectance = 0.25 })
	part(model, { Name = "Tower", Size = inset + Vector3.new(0, 100, 0), CFrame = CFrame.new(c + Vector3.new(0, H + 2 + 50, 0)), Color = towerGlass, Material = Enum.Material.Glass, Reflectance = 0.25 })
	part(model, { Name = "Crown", Size = inset - Vector3.new(12, 0, 12) + Vector3.new(0, 8, 0), CFrame = CFrame.new(c + Vector3.new(0, H + 106, 0)), Color = concrete, Material = Enum.Material.Concrete })
	part(model, { Name = "Mast", Size = Vector3.new(1, 40, 1), CFrame = CFrame.new(c + Vector3.new(0, H + 130, 0)), Color = steel, Material = Enum.Material.Metal })
	local band = Vector3.new(HX * 2 - 0.4, 1.2, HZ * 2 - 0.4)
	for y = -OFFICE_DROP + 20, H + 100, 20 do
		if y > -10 and y < H + 10 then
			continue -- (this floor)
		end
		scenery(model, { Name = "FloorBand", Size = band, CFrame = CFrame.new(c + Vector3.new(0, y, 0)), Color = concrete, Material = Enum.Material.Concrete, CastShadow = false })
	end
	city(model, c + Vector3.new(0, -OFFICE_DROP, 0), Random.new(31), 84, { tall = 2.4, clear = { -40, 24 } })
	model.Parent = root

	local spawns = {}
	for _, p in { Vector3.new(0, 0, -28), Vector3.new(-12, 0, -28), Vector3.new(12, 0, -28), Vector3.new(0, 0, 28), Vector3.new(-12, 0, 28), Vector3.new(12, 0, 28), Vector3.new(-40, 0, 0), Vector3.new(40, 0, 0) } do
		local pos = c + p + Vector3.new(0, 3.5, 0)
		table.insert(spawns, CFrame.lookAt(pos, c + Vector3.new(0, 3.5, 0)))
	end
	return { name = "Office", display = "Office Tower", spawns = spawns, center = c, model = model }
end

-- Foundry ----------------------------------------------------------------------------------
-- A steel works: a tall hall of brick and corrugated metal. Two conveyor belts carry whatever
-- lands on them (a body thrown on one, a crate) into the furnace's glowing mouths, where it catches
-- fire (server/HazardService: fire burns you to death). Steam vents in the floor that blast you
-- toward the belts, a sparking fuse box on the wall, an overhead crane with a load hanging off it,
-- racks, crates and barrels. Factories and the city outside the high windows.
local BELT_SPEED = 9 -- studs/s, toward the furnace

local function buildFoundry(): MapInfo
	local c = Vector3.new(2000, 0, -2000)
	local model = Instance.new("Model")
	model.Name = "Foundry"
	local HX, HZ, H = 60, 42, 32
	local steel = Color3.fromRGB(86, 90, 96)
	local brick = Color3.fromRGB(122, 68, 52)
	local yellow = Color3.fromRGB(236, 190, 40)
	local up = CFrame.Angles(0, 0, math.rad(90))

	part(model, { Name = "Floor", Size = Vector3.new(HX * 2, 2, HZ * 2), CFrame = CFrame.new(c + Vector3.new(0, -1, 0)), Color = Color3.fromRGB(104, 104, 108), Material = Enum.Material.Concrete })
	-- the walls: brick to 6 studs, corrugated metal above, a band of high windows, the roof
	for side = 0, 3 do
		local a = side * math.pi / 2
		local along = Vector3.new(math.cos(a), 0, math.sin(a))
		local out = Vector3.new(-along.Z, 0, along.X)
		local half = if math.abs(out.X) > 0.5 then HX else HZ
		local len = (if math.abs(out.X) > 0.5 then HZ else HX) * 2 + 2
		local base = c + out * (half + 0.5)
		local face = CFrame.lookAt(base, base + out)
		part(model, { Name = "WallBase", Size = Vector3.new(len, 6, 1.2), CFrame = face * CFrame.new(0, 3, 0), Color = brick, Material = Enum.Material.Brick })
		part(model, { Name = "Wall", Size = Vector3.new(len, 16, 1), CFrame = face * CFrame.new(0, 14, 0), Color = Color3.fromRGB(120, 126, 132), Material = Enum.Material.CorrodedMetal })
		part(model, { Name = "HighWindows", Size = Vector3.new(len, 5, 0.4), CFrame = face * CFrame.new(0, 24.5, 0), Color = Color3.fromRGB(150, 176, 190), Material = Enum.Material.Glass, Transparency = 0.45, CastShadow = false })
		part(model, { Name = "Wall", Size = Vector3.new(len, H - 27, 1), CFrame = face * CFrame.new(0, 27 + (H - 27) / 2, 0), Color = Color3.fromRGB(120, 126, 132), Material = Enum.Material.CorrodedMetal })
	end
	part(model, { Name = "Roof", Size = Vector3.new(HX * 2 + 3, 1.5, HZ * 2 + 3), CFrame = CFrame.new(c + Vector3.new(0, H + 0.75, 0)), Color = Color3.fromRGB(70, 72, 78), Material = Enum.Material.Metal })
	for i = -4, 4 do
		part(model, { Name = "Truss", Size = Vector3.new(1, 2, HZ * 2), CFrame = CFrame.new(c + Vector3.new(i * 13, H - 1, 0)), Color = steel, Material = Enum.Material.Metal })
	end
	for _, z in { -24, 0, 24 } do
		local strip = part(model, {
			Name = "LightStrip",
			Size = Vector3.new(HX * 2 - 10, 0.3, 1.2),
			CFrame = CFrame.new(c + Vector3.new(0, H - 2.2, z)),
			Color = Color3.fromRGB(255, 244, 220),
			Material = Enum.Material.Neon,
			CanCollide = false,
			CastShadow = false,
		})
		local light = Instance.new("SurfaceLight")
		light.Face = Enum.NormalId.Bottom
		light.Range = 34
		light.Brightness = 1.2
		light.Angle = 150
		light.Color = Color3.fromRGB(255, 236, 210)
		light.Parent = strip
	end

	-- the furnace along the north wall: two glowing mouths, one at the end of each belt (fire)
	local fz = -HZ -- its back, against the wall
	local DEPTH, TALL = 10, 20
	local MOUTH_W, MOUTH_H, MOUTH_D = 9, 7, 7
	local function block(x0: number, x1: number, y0: number, y1: number, z0: number, z1: number, name: string?)
		part(model, {
			Name = name or "Furnace",
			Size = Vector3.new(x1 - x0, y1 - y0, z1 - z0),
			CFrame = CFrame.new(c + Vector3.new((x0 + x1) / 2, (y0 + y1) / 2, (z0 + z1) / 2)),
			Color = Color3.fromRGB(92, 54, 44),
			Material = Enum.Material.Brick,
		})
	end
	local front = fz + DEPTH
	block(-32, -20 - MOUTH_W / 2, 0, TALL, fz, front)
	block(-20 + MOUTH_W / 2, 20 - MOUTH_W / 2, 0, TALL, fz, front)
	block(20 + MOUTH_W / 2, 32, 0, TALL, fz, front)
	for _, x in { -20, 20 } do
		block(x - MOUTH_W / 2, x + MOUTH_W / 2, MOUTH_H, TALL, fz, front) -- (over the mouth)
		block(x - MOUTH_W / 2, x + MOUTH_W / 2, 0, MOUTH_H, fz, front - MOUTH_D) -- (its back)
		local glow = part(model, {
			Name = "Melt",
			Size = Vector3.new(MOUTH_W, MOUTH_H, 0.4),
			CFrame = CFrame.new(c + Vector3.new(x, MOUTH_H / 2, front - MOUTH_D + 0.2)),
			Color = Color3.fromRGB(255, 110, 30),
			Material = Enum.Material.Neon,
			CanCollide = false,
		})
		flames(glow, 7)
		part(model, { Name = "MouthTrim", Size = Vector3.new(MOUTH_W + 1, 0.8, 0.6), CFrame = CFrame.new(c + Vector3.new(x, MOUTH_H + 0.4, front + 0.3)), Color = steel, Material = Enum.Material.Metal })
		hazardZone(model, "Fire", CFrame.new(c + Vector3.new(x, MOUTH_H / 2, front - MOUTH_D / 2 + 0.5)), Vector3.new(MOUTH_W - 0.4, MOUTH_H, MOUTH_D + 1))
	end
	part(model, { Name = "FurnaceBand", Size = Vector3.new(64.4, 1, DEPTH + 0.4), CFrame = CFrame.new(c + Vector3.new(0, TALL - 3, fz + DEPTH / 2)), Color = steel, Material = Enum.Material.Metal })
	local stack = part(model, { Name = "Chimney", Shape = Enum.PartType.Cylinder, Size = Vector3.new(50, 8, 8), CFrame = CFrame.new(c + Vector3.new(0, TALL + 25, fz + 5)) * up, Color = Color3.fromRGB(80, 50, 42), Material = Enum.Material.Brick })
	local smoke = Instance.new("ParticleEmitter")
	smoke.Texture = "rbxasset://textures/particles/smoke_main.dds"
	smoke.Color = ColorSequence.new(Color3.fromRGB(70, 68, 66))
	smoke.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.4), NumberSequenceKeypoint.new(1, 1) })
	smoke.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 4), NumberSequenceKeypoint.new(1, 14) })
	smoke.Lifetime = NumberRange.new(4, 7)
	smoke.Rate = 6
	smoke.Speed = NumberRange.new(6, 10)
	smoke.SpreadAngle = Vector2.new(10, 10)
	smoke.EmissionDirection = Enum.NormalId.Right -- (the cylinder's axis: up)
	smoke.Parent = stack
	sign(model, CFrame.new(c + Vector3.new(0, 14, front + 0.4)), "THE FOUNDRY", Color3.fromRGB(255, 160, 80))

	-- the belts: from the south end of the hall into the mouths, carrying whatever is on them
	local south = 30
	local len = south - (front - MOUTH_D + 0.6)
	local mid = (south + front - MOUTH_D + 0.6) / 2
	for _, x in { -20, 20 } do
		part(model, { Name = "BeltFrame", Size = Vector3.new(9, 1.1, len), CFrame = CFrame.new(c + Vector3.new(x, 0.55, mid)), Color = steel, Material = Enum.Material.Metal })
		local belt = part(model, { Name = "Belt", Size = Vector3.new(8, 0.3, len), CFrame = CFrame.new(c + Vector3.new(x, 1.25, mid)), Color = Color3.fromRGB(34, 34, 36), Material = Enum.Material.Rubber })
		belt.AssemblyLinearVelocity = Vector3.new(0, 0, -BELT_SPEED)
		part(model, { Name = "Roller", Shape = Enum.PartType.Cylinder, Size = Vector3.new(9.2, 1.5, 1.5), CFrame = CFrame.new(c + Vector3.new(x, 0.75, south + 0.4)), Color = steel, Material = Enum.Material.Metal })
		for _, dx in { -5.1, 5.1 } do
			scenery(model, {
				Name = "SafetyLine",
				Size = Vector3.new(0.6, 0.04, len - 2),
				CFrame = CFrame.new(c + Vector3.new(x + dx, 0.02, mid + 1)),
				Color = yellow,
				Material = Enum.Material.SmoothPlastic,
				CanCollide = false,
				CanQuery = false,
			})
		end
	end

	-- steam vents that blast you toward the belts; a fuse box on the east wall
	steamVent(model, CFrame.lookAt(c + Vector3.new(-36, 0, -6), c + Vector3.new(-20, 0, -6)))
	steamVent(model, CFrame.lookAt(c + Vector3.new(36, 0, -6), c + Vector3.new(20, 0, -6)))
	fuseBox(model, c + Vector3.new(HX - 0.4, 4, 18), Vector3.new(-1, 0, 0))

	-- the overhead crane, a steel beam hanging off it
	part(model, { Name = "CraneBeam", Size = Vector3.new(HX * 2, 2, 2.4), CFrame = CFrame.new(c + Vector3.new(0, 26, 10)), Color = yellow, Material = Enum.Material.Metal })
	part(model, { Name = "Trolley", Size = Vector3.new(4, 2, 4), CFrame = CFrame.new(c + Vector3.new(8, 24, 10)), Color = Color3.fromRGB(60, 60, 64), Material = Enum.Material.Metal })
	part(model, { Name = "Cable", Size = Vector3.new(0.3, 8, 0.3), CFrame = CFrame.new(c + Vector3.new(8, 19, 10)), Color = Color3.fromRGB(30, 30, 32), Material = Enum.Material.Metal, CanCollide = false })
	part(model, { Name = "Hook", Size = Vector3.new(1.6, 2, 1.2), CFrame = CFrame.new(c + Vector3.new(8, 14, 10)), Color = yellow, Material = Enum.Material.Metal })
	part(model, { Name = "Load", Size = Vector3.new(14, 1.4, 1.4), CFrame = CFrame.new(c + Vector3.new(8, 12.3, 10)), Color = steel, Material = Enum.Material.Metal })

	-- racks against the south wall, stacked steel by the west wall
	for _, x in { -40, 0, 40 } do
		local at = c + Vector3.new(x, 0, HZ - 2)
		for _, dx in { -6.8, 6.8 } do
			part(model, { Name = "RackPost", Size = Vector3.new(0.5, 12, 3), CFrame = CFrame.new(at + Vector3.new(dx, 6, 0)), Color = Color3.fromRGB(40, 90, 160), Material = Enum.Material.Metal })
		end
		for _, y in { 4, 8, 12 } do
			part(model, { Name = "RackShelf", Size = Vector3.new(14, 0.4, 3), CFrame = CFrame.new(at + Vector3.new(0, y, 0)), Color = Color3.fromRGB(196, 130, 40), Material = Enum.Material.Metal })
			for k = -1, 1 do
				part(model, { Name = "Box", Size = Vector3.new(3, 2.4, 2.4), CFrame = CFrame.new(at + Vector3.new(k * 4.2, y + 1.4, 0)), Color = Color3.fromRGB(176, 140, 96), Material = Enum.Material.Cardboard })
			end
		end
	end
	for k = 0, 3 do
		part(model, { Name = "Girder", Size = Vector3.new(1.2, 1.2, 16), CFrame = CFrame.new(c + Vector3.new(-HX + 3 + (k % 2) * 1.3, 0.6 + math.floor(k / 2) * 1.2, -4)), Color = steel, Material = Enum.Material.Metal })
	end
	city(model, c, Random.new(71), 70)
	model.Parent = root

	-- breakable props: crates and barrels everywhere, a workbench with stools
	crateStack("Foundry", CFrame.lookAt(c + Vector3.new(-50, 0, 32), c), 3)
	crateStack("Foundry", CFrame.lookAt(c + Vector3.new(50, 0, 32), c), 3)
	crateStack("Foundry", CFrame.lookAt(c + Vector3.new(-6, 0, 30), c), 2)
	for _, o in { Vector3.new(-48, 0, -30), Vector3.new(-45.4, 0, -31.4), Vector3.new(-48, 0, -33), Vector3.new(48, 0, -30), Vector3.new(45.4, 0, -31.4), Vector3.new(6, 0, 30), Vector3.new(8.6, 0, 31.4) } do
		PropService.Spot("Foundry", "Barrel", CFrame.new(c + o))
	end
	local bench = c + Vector3.new(46, 0, 8)
	PropService.Spot("Foundry", "Table", CFrame.new(bench))
	for _, o in { Vector3.new(0, 0, 3.4), Vector3.new(0, 0, -3.4) } do
		PropService.Spot("Foundry", "Chair", CFrame.lookAt(bench + o, bench))
	end

	local spawns = {}
	for _, p in { Vector3.new(-8, 0, 12), Vector3.new(8, 0, 12), Vector3.new(-8, 0, -12), Vector3.new(8, 0, -12), Vector3.new(-42, 0, 14), Vector3.new(-42, 0, -14), Vector3.new(42, 0, 22), Vector3.new(42, 0, -14) } do
		local pos = c + p + Vector3.new(0, 3.5, 0)
		table.insert(spawns, CFrame.lookAt(pos, c + Vector3.new(0, 3.5, 0)))
	end
	return { name = "Foundry", display = "The Foundry", spawns = spawns, center = c, model = model }
end

-- Every breakable prop on the map back where it started, and every pane of glass whole (the
-- start of a round).
function MapBuilder.ResetProps(mapName: string)
	PropService.Reset(mapName)
	WindowService.Reset(mapName)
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
	MapBuilder.Maps.Office = buildOffice()
	MapBuilder.Maps.Foundry = buildFoundry()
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

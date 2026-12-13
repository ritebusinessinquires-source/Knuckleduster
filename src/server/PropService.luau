--!strict
-- Breakable props: crates, barrels, chairs and tables on every map (MapBuilder places them with
-- PropService.Spot). Each is a few welded parts, free to be knocked about by physics; fists, feet
-- and bodies slammed into it take off its health (server/SlamService finds the hits) and at 0 it
-- splinters (the clients throw the splinters: HUD's "Break" effect) and is gone for
-- Config.PropRespawn seconds. Every prop on a map comes back fresh at the start of each round.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Remotes = require(Shared.Remotes)

local PropService = {}

-- Every live prop sits in here (one folder, so the hit checks can look at props only).
local folder = Instance.new("Folder")
folder.Name = "KD_Props"
folder.Parent = Workspace
PropService.Folder = folder

type Spot = { map: string, kind: string, at: CFrame, model: Model?, brokenAt: number? }
local spots: { Spot } = {}
local spotOf: { [Model]: Spot } = {}

local EffectRemote: RemoteEvent? = nil
local function effect(kind: string, pos: Vector3, amount: number, color: Color3)
	if not EffectRemote then
		EffectRemote = Remotes.Event("Effect")
	end
	(EffectRemote :: RemoteEvent):FireAllClients(kind, pos, amount, color)
end

-- Building ---------------------------------------------------------------------------------

local function part(parent: Instance, props: { [string]: any }): BasePart
	local p = Instance.new(props.Class or "Part") :: BasePart
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Anchored = true -- (until the model is welded)
	for k, v in props do
		if k ~= "Class" and k ~= "Density" then
			(p :: any)[k] = v
		end
	end
	-- light wood: a body knocks a prop about, a fist can shove a chair
	p.CustomPhysicalProperties = PhysicalProperties.new(props.Density or 0.4, 0.5, 0.2)
	p.Parent = parent
	return p
end

-- Welds every part to the primary one and lets the model go.
local function weld(m: Model)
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

local WOOD = Color3.fromRGB(120, 80, 50)

-- A 3-stud wooden crate: planks with darker corner posts and bands. No two faces lie in one
-- plane (that flickers: z-fighting): the bands stand 0.1 out from the planks and stop short of the
-- crate's top and bottom, the posts stand 0.2 out and reach past both (they're its feet).
PropService.Crate = { size = 3, band = 0.1, post = 0.2, lip = 0.08 }
local function crate(at: CFrame): Model
	local m = Instance.new("Model")
	local k = PropService.Crate
	local s, band, out, lip = k.size, k.band, k.post, k.lip
	local postW, bandH = 0.45, 0.3
	local light, dark = Color3.fromRGB(176, 132, 82), Color3.fromRGB(110, 76, 46)
	local body = part(m, { Name = "Body", Size = Vector3.new(s, s, s), CFrame = at * CFrame.new(0, s / 2 + lip, 0), Color = light, Material = Enum.Material.WoodPlanks })
	local c = s / 2 + out - postW / 2
	for _, x in { -1, 1 } do
		for _, z in { -1, 1 } do
			part(m, { Name = "Post", Size = Vector3.new(postW, s + lip * 2, postW), CFrame = body.CFrame * CFrame.new(x * c, 0, z * c), Color = dark, Material = Enum.Material.Wood })
		end
	end
	for _, y in { -1, 1 } do
		part(m, {
			Name = "Band",
			Size = Vector3.new(s + band * 2, bandH, s + band * 2),
			CFrame = body.CFrame * CFrame.new(0, y * (s / 2 - lip - bandH / 2), 0),
			Color = dark,
			Material = Enum.Material.Wood,
		})
	end
	m.PrimaryPart = body
	return m
end

-- A barrel: a wooden drum with two iron hoops.
local function barrel(at: CFrame): Model
	local m = Instance.new("Model")
	local h, d = 3.4, 2.4
	local up = at * CFrame.new(0, h / 2, 0) * CFrame.Angles(0, 0, math.rad(90))
	local body = part(m, { Name = "Body", Shape = Enum.PartType.Cylinder, Size = Vector3.new(h, d, d), CFrame = up, Color = Color3.fromRGB(128, 84, 48), Material = Enum.Material.Wood, Density = 0.6 })
	for _, x in { -1, 1 } do
		part(m, {
			Name = "Hoop",
			Shape = Enum.PartType.Cylinder,
			Size = Vector3.new(0.25, d + 0.14, d + 0.14),
			CFrame = up * CFrame.new(x * h * 0.3, 0, 0),
			Color = Color3.fromRGB(60, 58, 56),
			Material = Enum.Material.Metal,
		})
	end
	m.PrimaryPart = body
	return m
end

local function chair(at: CFrame): Model
	local m = Instance.new("Model")
	local wood = Color3.fromRGB(95, 62, 40)
	local seat = part(m, { Name = "Seat", Size = Vector3.new(2, 0.4, 2), CFrame = at * CFrame.new(0, 1.9, 0), Color = wood, Material = Enum.Material.Wood })
	part(m, { Name = "Back", Size = Vector3.new(2, 2, 0.3), CFrame = at * CFrame.new(0, 3.1, 0.85), Color = wood, Material = Enum.Material.Wood })
	for _, o in { Vector3.new(0.8, 0, 0.8), Vector3.new(-0.8, 0, 0.8), Vector3.new(0.8, 0, -0.8), Vector3.new(-0.8, 0, -0.8) } do
		part(m, { Name = "Leg", Size = Vector3.new(0.3, 1.7, 0.3), CFrame = at * CFrame.new(o + Vector3.new(0, 0.85, 0)), Color = wood, Material = Enum.Material.Wood })
	end
	m.PrimaryPart = seat
	return m
end

local function table_(at: CFrame): Model
	local m = Instance.new("Model")
	local top = part(m, { Name = "Top", Size = Vector3.new(6, 0.5, 4), CFrame = at * CFrame.new(0, 3, 0), Color = WOOD, Material = Enum.Material.Wood })
	for _, o in { Vector3.new(2.6, 0, 1.6), Vector3.new(-2.6, 0, 1.6), Vector3.new(2.6, 0, -1.6), Vector3.new(-2.6, 0, -1.6) } do
		part(m, { Name = "Leg", Size = Vector3.new(0.4, 2.75, 0.4), CFrame = at * CFrame.new(o + Vector3.new(0, 1.375, 0)), Color = WOOD, Material = Enum.Material.Wood })
	end
	m.PrimaryPart = top
	return m
end

local BUILDERS: { [string]: (CFrame) -> Model } = {
	Crate = crate,
	Barrel = barrel,
	Chair = chair,
	Table = table_,
}
PropService.Kinds = { "Crate", "Barrel", "Chair", "Table" }

local function health(kind: string): number
	local v = (Config.PropHealth :: any)[kind]
	return if type(v) == "number" then v else 40
end

local function spawnAt(spot: Spot)
	local build = BUILDERS[spot.kind]
	if not build then
		return
	end
	local m = build(spot.at)
	m.Name = spot.kind
	m:SetAttribute("KD_Prop", spot.kind)
	m:SetAttribute("KD_PropHealth", health(spot.kind))
	m:SetAttribute("KD_Map", spot.map)
	weld(m)
	m.Parent = folder
	spot.model = m
	spot.brokenAt = nil
	spotOf[m] = spot
end

-- Places a prop on a map (standing at `at`, which is on the floor) and keeps its spot, so it
-- comes back after it breaks.
function PropService.Spot(map: string, kind: string, at: CFrame)
	local spot: Spot = { map = map, kind = kind, at = at }
	table.insert(spots, spot)
	spawnAt(spot)
end

-- Every prop on a map back where it started, whole (the start of a round).
function PropService.Reset(map: string)
	for _, spot in spots do
		if spot.map == map then
			local m = spot.model
			if m then
				spotOf[m] = nil
				m:Destroy()
			end
			spawnAt(spot)
		end
	end
end

-- The live prop a part belongs to, if any.
function PropService.Of(inst: Instance): Model?
	local m = inst:FindFirstAncestorOfClass("Model")
	while m and m.Parent ~= folder do
		m = m:FindFirstAncestorOfClass("Model")
	end
	return if m and spotOf[m] then m else nil
end

local function colorOf(m: Model): Color3
	local p = m.PrimaryPart
	return if p then p.Color else WOOD
end

-- Takes `amount` off a prop's health; at 0 it splinters. Returns whether it broke.
function PropService.Damage(m: Model, amount: number, at: Vector3): boolean
	local spot = spotOf[m]
	if not spot or amount <= 0 then
		return false
	end
	local hp = (m:GetAttribute("KD_PropHealth") :: number?) or 0
	hp -= amount
	if hp > 0 then
		m:SetAttribute("KD_PropHealth", hp)
		effect("PropHit", at, amount, colorOf(m))
		return false
	end
	local cf, size = m:GetBoundingBox()
	effect("Break", cf.Position, size.Magnitude, colorOf(m))
	spotOf[m] = nil
	spot.model = nil
	spot.brokenAt = os.clock()
	m:Destroy()
	return true
end

-- Is anybody standing where a prop would come back? (It waits for them to move.)
local blockParams = OverlapParams.new()
blockParams.FilterType = Enum.RaycastFilterType.Exclude
blockParams.FilterDescendantsInstances = { folder }

local function blocked(spot: Spot): boolean
	for _, p in Workspace:GetPartBoundsInBox(spot.at * CFrame.new(0, 2, 0), Vector3.new(7, 4, 5), blockParams) do
		local m = p:FindFirstAncestorOfClass("Model")
		if m and m:GetAttribute("KD_Fighter") then
			return true
		end
	end
	return false
end

function PropService.Start()
	task.spawn(function()
		while true do
			task.wait(1)
			local t = os.clock()
			for _, spot in spots do
				local m = spot.model
				local primary = m and m.PrimaryPart
				if m and (not m.Parent or not primary or primary.Position.Y < spot.at.Position.Y - 40) then
					-- fell out of the world, or off the map (off the roof, out of a window), or lost
					-- its parts: counts as broken
					spotOf[m] = nil
					m:Destroy()
					spot.model = nil
					spot.brokenAt = t
				end
				local broke = spot.brokenAt
				if not spot.model and broke and t - broke >= Config.PropRespawn and not blocked(spot) then
					spawnAt(spot)
				end
			end
		end
	end)
end

return PropService

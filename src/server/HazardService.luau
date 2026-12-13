--!strict
-- Map hazards. MapBuilder builds them and tags each one's danger zone (an invisible box) with
-- KD_Hazard and the attribute KD_HazardKind; this hurts whatever fighter is in a zone:
--
--   Fire  (the Courtyard's fire pit, the Foundry's furnace mouths, where its conveyor belts
--         carry whatever is on them): touching it sets you on fire. You
--         burn on after you leave it (Config.Hazards.Fire.burnTime from the last touch), losing
--         a share of your health every half second: from full health, enough to kill you. The
--         body burns where everyone can see it (flames on every part, smoke, a glow).
--   Shock (the Foundry's fuse box): a jolt that throws you off it.
--   Vent  (the Rooftop's steam vent, the Foundry's two): hisses, then blasts whoever is over it
--         up and along (toward the roof's edge, onto the belts).
--
-- The Rooftop's open edges and the Office's windows (server/WindowService) need nothing here: a
-- fall that far kills (Config.LethalFall, in the fall damage). Whoever is holding you, or hit you in the last few seconds, gets the credit for
-- throwing you in (CombatService.WorldCredit); for a burn that's settled when it catches, so
-- burning to death later still counts for them.

local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Remotes = require(Shared.Remotes)

local CombatService = require(script.Parent.CombatService)

local HazardService = {}

HazardService.Tag = "KD_Hazard"

local NAMES = { Fire = "Burned", Shock = "Shocked", Vent = "Steam vent" }
local CHECK = 0.1 -- s between checks of who's in a zone

type Zone = {
	part: BasePart,
	kind: string,
	phase: string, -- "idle" / "warn" / "up" for the cyclic kind (Vent); always "up" otherwise
	phaseEnds: number,
	hit: { [Model]: number }, -- fighter -> when it can be hurt by this zone again
}

local zones: { Zone } = {}
local overlap = OverlapParams.new()
overlap.FilterType = Enum.RaycastFilterType.Include
local EffectRemote: RemoteEvent

local function settings(kind: string): { [string]: number }
	return (Config.Hazards :: any)[kind] or {}
end

-- The moving bits of a cyclic hazard: a "Grate" glows in the warning, "Steam" emitters blow
-- during the blast.
local function show(z: Zone, phase: string)
	local model = z.part.Parent
	if not model then
		return
	end
	for _, d in model:GetDescendants() do
		if d:IsA("BasePart") and d.Name == "Grate" then
			d.Material = if phase == "warn" then Enum.Material.Neon else Enum.Material.DiamondPlate
			d.Color = if phase == "warn" then Color3.fromRGB(255, 110, 40) else Color3.fromRGB(70, 66, 62)
		elseif d:IsA("ParticleEmitter") and d.Name == "Steam" then
			d.Enabled = phase ~= "idle"
			d.Rate = if phase == "up" then 220 else 25
			d.Speed = if phase == "up" then NumberRange.new(40, 60) else NumberRange.new(4, 8)
		end
	end
end

local function advance(z: Zone, t: number)
	if z.kind ~= "Vent" then
		return
	end
	if t < z.phaseEnds then
		return
	end
	local s = settings(z.kind)
	if z.phase == "idle" then
		z.phase, z.phaseEnds = "warn", t + (s.warn or 1)
		EffectRemote:FireAllClients("HazardWarn", z.part.Position, 0, nil, z.kind)
	elseif z.phase == "warn" then
		z.phase, z.phaseEnds = "up", t + (s.up or 0.8)
		table.clear(z.hit)
		EffectRemote:FireAllClients("HazardFire", z.part.Position, 0, nil, z.kind)
	else
		z.phase, z.phaseEnds = "idle", t + (s.idle or 4)
	end
	show(z, z.phase)
end

-- The body part of `m` nearest the zone's middle (what took the hit), and where.
local function nearestPart(m: Model, at: Vector3): (string?, Vector3)
	local best, bestD, pos = nil, math.huge, at
	for _, p in m:GetChildren() do
		if p:IsA("BasePart") and p.Name ~= "HumanoidRootPart" then
			local d = (p.Position - at).Magnitude
			if d < bestD then
				best, bestD, pos = p.Name, d, p.Position
			end
		end
	end
	return best, pos
end

-- Burning --------------------------------------------------------------------------------

type Burn = {
	f: CombatService.Fighter,
	ends: number, -- burnTime after the last touch of a fire
	nextTick: number,
	credit: CombatService.Fighter?, -- who threw them in (settled when it caught)
	info: CombatService.MoveInfo,
	fx: { Instance },
}

local burning: { [Model]: Burn } = {}
local FIRE_TEXTURE = "rbxasset://textures/particles/fire_main.dds"
local SMOKE_TEXTURE = "rbxasset://textures/particles/smoke_main.dds"

local function key(t: number, v: number): NumberSequenceKeypoint
	return NumberSequenceKeypoint.new(t, v)
end

-- Flames on every body part (licking up off it, trailing as the body moves), smoke rising off
-- the chest and a flickering glow: everyone sees who's on fire.
local function setAlight(model: Model): { Instance }
	local out: { Instance } = {}
	for _, p in model:GetChildren() do
		if not p:IsA("BasePart") or p.Name == "HumanoidRootPart" then
			continue
		end
		local torso = p.Name == "UpperTorso" or p.Name == "LowerTorso"
		local size = math.clamp(math.min(p.Size.X, p.Size.Z) * 1.1, 0.7, 1.8)
		local e = Instance.new("ParticleEmitter")
		e.Name = "KD_Burning"
		e.Texture = FIRE_TEXTURE
		e.Color = ColorSequence.new({
			ColorSequenceKeypoint.new(0, Color3.fromRGB(255, 236, 150)),
			ColorSequenceKeypoint.new(0.35, Color3.fromRGB(255, 140, 40)),
			ColorSequenceKeypoint.new(1, Color3.fromRGB(200, 40, 10)),
		})
		e.LightEmission = 1
		e.LightInfluence = 0
		e.Size = NumberSequence.new({ key(0, size * 0.7), key(0.45, size), key(1, size * 0.15) })
		e.Transparency = NumberSequence.new({ key(0, 0.25), key(0.7, 0.45), key(1, 1) })
		e.Lifetime = NumberRange.new(0.35, 0.7)
		e.Rate = if torso then 26 else 15
		e.Speed = NumberRange.new(1.5, 3.5)
		e.SpreadAngle = Vector2.new(12, 12)
		e.EmissionDirection = Enum.NormalId.Top
		e.Acceleration = Vector3.new(0, 9, 0)
		e.Rotation = NumberRange.new(-30, 30)
		e.RotSpeed = NumberRange.new(-60, 60)
		e.Shape = Enum.ParticleEmitterShape.Box
		e.ShapeStyle = Enum.ParticleEmitterShapeStyle.Volume
		e.ZOffset = 0.4
		e.Parent = p
		table.insert(out, e)
		if p.Name == "UpperTorso" then
			local smoke = Instance.new("ParticleEmitter")
			smoke.Name = "KD_Burning"
			smoke.Texture = SMOKE_TEXTURE
			smoke.Color = ColorSequence.new(Color3.fromRGB(60, 52, 48), Color3.fromRGB(110, 104, 100))
			smoke.LightInfluence = 0.6
			smoke.Size = NumberSequence.new({ key(0, 1.2), key(1, 4) })
			smoke.Transparency = NumberSequence.new({ key(0, 0.55), key(1, 1) })
			smoke.Lifetime = NumberRange.new(1.2, 2)
			smoke.Rate = 10
			smoke.Speed = NumberRange.new(3, 6)
			smoke.SpreadAngle = Vector2.new(15, 15)
			smoke.EmissionDirection = Enum.NormalId.Top
			smoke.Acceleration = Vector3.new(0, 3, 0)
			smoke.Rotation = NumberRange.new(0, 360)
			smoke.RotSpeed = NumberRange.new(-20, 20)
			smoke.ZOffset = -0.5
			smoke.Parent = p
			table.insert(out, smoke)
			local light = Instance.new("PointLight")
			light.Name = "KD_Burning"
			light.Color = Color3.fromRGB(255, 140, 50)
			light.Range = 12
			light.Brightness = 2.5
			light.Parent = p
			table.insert(out, light)
		end
	end
	model:SetAttribute("KD_Burning", true)
	return out
end

local function extinguish(model: Model)
	local b = burning[model]
	if not b then
		return
	end
	burning[model] = nil
	for _, inst in b.fx do
		inst:Destroy()
	end
	if model.Parent then
		model:SetAttribute("KD_Burning", nil)
	end
end

-- A touch of fire: alight (or burning on for longer). A fresh throw into it takes the credit.
local function ignite(f: CombatService.Fighter, t: number)
	local s = settings("Fire")
	local credit, info = CombatService.WorldCredit(f, NAMES.Fire)
	local b = burning[f.model]
	if not b then
		b = {
			f = f,
			ends = 0,
			nextTick = t + (s.tick or 0.5),
			credit = nil,
			info = { name = NAMES.Fire, author = 0 },
			fx = setAlight(f.model),
		}
		burning[f.model] = b
	end
	b.ends = t + (s.burnTime or 10)
	if credit and info then
		b.credit, b.info = credit, info
	end
end

local function burnStep(t: number)
	local s = settings("Fire")
	local tick = s.tick or 0.5
	for model, b in burning do
		local f = b.f
		if not model.Parent or f.respawning or f.out == "Dead" or t >= b.ends or CombatService.Get(model) ~= f then
			extinguish(model)
			continue
		end
		if t < b.nextTick then
			continue
		end
		b.nextTick = t + tick
		local credit = b.credit
		if credit and not credit.model.Parent then
			credit = nil -- (they left)
		end
		-- a share of the body's own health every tick: from full health, death before it burns out
		local damage = f.maxHealth * (s.burnShare or 0.1) * tick
		CombatService.ApplyDamage(f, damage, credit, b.info, nil, nil, s.daze or 0.2)
		EffectRemote:FireAllClients("BurnTick", f.root.Position, damage, nil)
	end
end

local function hurt(z: Zone, f: CombatService.Fighter, t: number)
	local s = settings(z.kind)
	if z.kind == "Fire" then
		ignite(f, t)
	end
	local partName, pos = nearestPart(f.model, z.part.Position)
	local push: Vector3? = nil
	if z.kind == "Shock" then
		local away = f.root.Position - z.part.Position
		away = Vector3.new(away.X, 0, away.Z)
		local dir = if away.Magnitude > 0.1 then away.Unit else z.part.CFrame.LookVector
		push = dir * (s.push or 40) + Vector3.new(0, (s.push or 40) * 0.4, 0)
	elseif z.kind == "Vent" then
		push = Vector3.new(0, s.launch or 48, 0) + z.part.CFrame.LookVector * (s.throw or 20)
	end
	z.hit[f.model] = t + (s.every or math.huge)
	CombatService.WorldDamage(f, s.damage or 5, NAMES[z.kind] or z.kind, pos, partName, if z.kind == "Fire" then "Burn" elseif z.kind == "Shock" then "Shock" else "Slam", push)
end

local nextCheck = 0
local function step()
	local t = os.clock()
	for _, z in zones do
		advance(z, t)
	end
	burnStep(t)
	if t < nextCheck then
		return
	end
	nextCheck = t + CHECK
	local models: { Instance } = {}
	local byModel: { [Model]: CombatService.Fighter } = {}
	for model, f in CombatService.All() do
		if model.Parent and not f.respawning and f.out ~= "Dead" then
			table.insert(models, model)
			byModel[model] = f
		end
	end
	if #models == 0 then
		return
	end
	overlap.FilterDescendantsInstances = models
	for _, z in zones do
		if z.phase ~= "up" or not z.part.Parent then
			continue
		end
		local inside: { [Model]: boolean } = {}
		for _, p in Workspace:GetPartBoundsInBox(z.part.CFrame, z.part.Size, overlap) do
			local m = p:FindFirstAncestorOfClass("Model")
			while m and not byModel[m] do
				m = m:FindFirstAncestorOfClass("Model")
			end
			if m and not inside[m] then
				inside[m] = true
				if t >= (z.hit[m] or 0) then
					hurt(z, byModel[m], t)
				end
			end
		end
		for m, expiry in z.hit do
			if t >= expiry and not inside[m] then
				z.hit[m] = nil
			end
		end
	end
end

local function add(part: Instance)
	if not part:IsA("BasePart") then
		return
	end
	local kind = part:GetAttribute("KD_HazardKind")
	if type(kind) ~= "string" then
		return
	end
	local cyclic = kind == "Vent"
	local z: Zone = {
		part = part,
		kind = kind,
		phase = if cyclic then "idle" else "up",
		-- (the traps don't all go off together)
		phaseEnds = os.clock() + (if cyclic then math.random() * (settings(kind).idle or 4) else 0),
		hit = {},
	}
	table.insert(zones, z)
	if cyclic then
		show(z, "idle")
	end
end

function HazardService.Start()
	EffectRemote = Remotes.Event("Effect")
	for _, p in CollectionService:GetTagged(HazardService.Tag) do
		add(p)
	end
	CollectionService:GetInstanceAddedSignal(HazardService.Tag):Connect(add)
	RunService.Heartbeat:Connect(step)
end

return HazardService

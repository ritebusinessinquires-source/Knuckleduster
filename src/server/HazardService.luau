--!strict
-- Map hazards. MapBuilder builds them and tags each one's danger zone (an invisible box) with
-- KD_Hazard and the attribute KD_HazardKind; this hurts whatever fighter is in a zone:
--
--   Fire   (the Courtyard's fire pit, the Bar's fireplace): burns while you're in it.
--   Shock  (the Bar's fuse box): a jolt that throws you off it.
--   Spikes (the Courtyard's floor traps): every few seconds the grate glows, then spikes shoot
--          up and launch whoever is standing on it.
--   Vent   (the Rooftop's steam vent): hisses, then blasts whoever is over it up and toward the
--          roof's edge.
--
-- The Rooftop's open edges need nothing here: a fall that far kills (Config.LethalFall, in the
-- fall damage). All of it goes through CombatService.WorldDamage, so whoever is holding you, or
-- hit you in the last few seconds, gets the credit for throwing you in.

local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Remotes = require(Shared.Remotes)

local CombatService = require(script.Parent.CombatService)

local HazardService = {}

HazardService.Tag = "KD_Hazard"

local NAMES = { Fire = "Burned", Shock = "Shocked", Spikes = "Spiked", Vent = "Steam vent" }
local CHECK = 0.1 -- s between checks of who's in a zone

type Zone = {
	part: BasePart,
	kind: string,
	phase: string, -- "idle" / "warn" / "up" for the cyclic kinds (Spikes, Vent); always "up" otherwise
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

-- The moving bits of a cyclic hazard: parts named "Spike" rise from below the floor, a "Grate"
-- glows in the warning, "Steam" emitters blow during the blast.
local function show(z: Zone, phase: string)
	local model = z.part.Parent
	if not model then
		return
	end
	for _, d in model:GetDescendants() do
		if d:IsA("BasePart") and d.Name == "Spike" then
			local low = d:GetAttribute("KD_Low")
			local high = d:GetAttribute("KD_High")
			if typeof(low) == "CFrame" and typeof(high) == "CFrame" then
				local up = phase == "up"
				TweenService:Create(d, TweenInfo.new(if up then 0.08 else 0.4, Enum.EasingStyle.Quad), { CFrame = if up then high else low }):Play()
			end
		elseif d:IsA("BasePart") and d.Name == "Grate" then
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
	if z.kind ~= "Spikes" and z.kind ~= "Vent" then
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

local function hurt(z: Zone, f: CombatService.Fighter, t: number)
	local s = settings(z.kind)
	local partName, pos = nearestPart(f.model, z.part.Position)
	local push: Vector3? = nil
	if z.kind == "Shock" then
		local away = f.root.Position - z.part.Position
		away = Vector3.new(away.X, 0, away.Z)
		local dir = if away.Magnitude > 0.1 then away.Unit else z.part.CFrame.LookVector
		push = dir * (s.push or 40) + Vector3.new(0, (s.push or 40) * 0.4, 0)
	elseif z.kind == "Spikes" then
		push = Vector3.new(0, s.launch or 50, 0)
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
	local cyclic = kind == "Spikes" or kind == "Vent"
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

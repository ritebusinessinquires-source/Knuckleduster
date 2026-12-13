--!strict
-- Builds: a rolled set of trade-off stats for your fighter (Menu > Build). Six stats run from
-- -Builds.Max to +Builds.Max points. A roll moves points between them at random, so most builds
-- even out (more strength, less speed...), and rarer tiers get a few points on top. What a point
-- does is in Config.BuildEffects.

local Config = require(script.Parent.Config)

local Builds = {}

Builds.Max = 3

export type Build = {
	Strength: number,
	Speed: number,
	Weight: number,
	Reach: number,
	Toughness: number,
	Height: number,
	tier: string,
	name: string,
}

Builds.Stats = {
	{ id = "Strength", name = "Strength", desc = "stronger muscles: faster swings, so harder hits" },
	{ id = "Speed", name = "Speed", desc = "walks and runs faster" },
	{ id = "Height", name = "Height", desc = "a taller body: longer arms and legs, heavier (hits harder), a bigger target" },
	{ id = "Weight", name = "Weight", desc = "a wider, heavier body: hits harder, knocked back less, a little slower" },
	{ id = "Reach", name = "Reach", desc = "steps in further behind every strike" },
	{ id = "Toughness", name = "Toughness", desc = "takes more punishment before going out" },
}

Builds.Tiers = {
	{ name = "Common", bonus = 0, weight = 60 },
	{ name = "Rare", bonus = 1, weight = 27 },
	{ name = "Epic", bonus = 2, weight = 10 },
	{ name = "Legendary", bonus = 3, weight = 3 },
}

local ARCHETYPE = {
	Strength = "Bruiser",
	Speed = "Speedster",
	Weight = "Heavyweight",
	Reach = "Lanky",
	Toughness = "Iron Jaw",
	Height = "Giant",
}

local function ids(): { string }
	local out = {}
	for _, s in Builds.Stats do
		table.insert(out, s.id)
	end
	return out
end

function Builds.Plain(): Build
	return { Strength = 0, Speed = 0, Weight = 0, Reach = 0, Toughness = 0, Height = 0, tier = "Common", name = "Balanced" }
end

-- The name a build goes by: its best stat's archetype ("Balanced" when nothing stands out).
function Builds.Name(b: Build): string
	local best, bestV = nil :: string?, 0
	for _, id in ids() do
		local v = (b :: any)[id] :: number
		if v > bestV then
			best, bestV = id, v
		end
	end
	return if best then ARCHETYPE[best] else "Balanced"
end

-- A fresh roll. `rand` returns 0..1.
function Builds.Roll(rand: () -> number): Build
	local b = Builds.Plain()
	local stats = ids()
	local function pickIndex(n: number): number
		return math.clamp(math.floor(rand() * n) + 1, 1, n)
	end
	-- tier
	local total = 0
	for _, t in Builds.Tiers do
		total += t.weight
	end
	local roll = rand() * total
	local tier = Builds.Tiers[1]
	for _, t in Builds.Tiers do
		roll -= t.weight
		if roll <= 0 then
			tier = t
			break
		end
	end
	-- trade-offs: points move from one stat to another
	local moves = 2 + pickIndex(5) -- 3..7
	for _ = 1, moves do
		local a = stats[pickIndex(#stats)]
		local c = stats[pickIndex(#stats)]
		local bb = b :: any
		if a ~= c and bb[a] < Builds.Max and bb[c] > -Builds.Max then
			bb[a] += 1
			bb[c] -= 1
		end
	end
	-- the tier's bonus points on top
	for _ = 1, tier.bonus do
		for _ = 1, 8 do
			local a = stats[pickIndex(#stats)]
			local bb = b :: any
			if bb[a] < Builds.Max then
				bb[a] += 1
				break
			end
		end
	end
	b.tier = tier.name
	b.name = Builds.Name(b)
	return b
end

-- A stored build (profile data: never trusted blindly) as a clean Build.
function Builds.Sanitize(raw: any): Build
	local b = Builds.Plain()
	if type(raw) ~= "table" then
		return b
	end
	for _, id in ids() do
		local v = raw[id]
		if type(v) == "number" and v == v then
			(b :: any)[id] = math.clamp(math.floor(v + 0.5), -Builds.Max, Builds.Max)
		end
	end
	for _, t in Builds.Tiers do
		if raw.tier == t.name then
			b.tier = t.name
		end
	end
	b.name = Builds.Name(b)
	return b
end

export type Effects = {
	muscle: number, -- x joint strength
	speed: number, -- x walking / running speed
	knockTaken: number, -- x knockback taken
	knockDealt: number, -- x knockback dealt
	step: number, -- x step-in and lunge speed behind strikes
	reach: number, -- studs added to the server's hit reach check
	health: number, -- x health
	daze: number, -- x consciousness lost per hit
	height: number, -- x body height (shared/Body Dims)
	width: number, -- x body width and depth
	mass: number, -- x body mass (height x width x depth): damage is mass and speed (shared/HitMath)
}

function Builds.Effects(b: Build): Effects
	local e = Config.BuildEffects
	local height = math.clamp(1 + e.Height * b.Height, 0.7, 1.35)
	local width = math.clamp(1 + e.Width * b.Weight, 0.7, 1.35)
	return {
		muscle = 1 + e.Muscle * b.Strength,
		speed = math.max(0.5, (1 + e.Speed * b.Speed) * (1 - e.WeightSlow * b.Weight)),
		knockTaken = math.max(0.3, 1 - e.KnockTaken * b.Weight),
		knockDealt = 1 + e.KnockDealt * b.Weight,
		step = math.max(0.3, 1 + e.Step * b.Reach),
		reach = e.Reach * b.Reach,
		health = math.max(0.4, 1 + e.Health * b.Toughness),
		daze = math.max(0.4, 1 - e.Daze * b.Toughness),
		height = height,
		width = width,
		mass = height * width * width,
	}
end

-- "Strength +2 · Speed -1 ..." for the stats that aren't zero.
function Builds.Summary(b: Build): string
	local parts = {}
	for _, s in Builds.Stats do
		local v = (b :: any)[s.id] :: number
		if v ~= 0 then
			table.insert(parts, string.format("%s %+d", s.name, v))
		end
	end
	return if #parts > 0 then table.concat(parts, " · ") else "no strengths, no weaknesses"
end

return Builds

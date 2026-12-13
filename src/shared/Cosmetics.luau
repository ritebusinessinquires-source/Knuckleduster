--!strict
-- Purely visual items. Nothing here changes damage, balance or stamina (no pay-to-win).

local Config = require(script.Parent.Config)
local Types = require(script.Parent.Types)

type Move = Types.Move

local Cosmetics = {}

export type Item = {
	id: string,
	kind: "Wraps" | "Aura" | "HitFx" | "Taunt",
	name: string,
	price: number,
	color: Color3,
}

local function item(id: string, kind: any, name: string, price: number, color: Color3): Item
	return { id = id, kind = kind, name = name, price = price, color = color }
end

Cosmetics.List = {
	item("Wraps.Red", "Wraps", "Red Wraps", 150, Color3.fromRGB(200, 45, 45)),
	item("Wraps.Black", "Wraps", "Black Wraps", 150, Color3.fromRGB(30, 30, 34)),
	item("Wraps.Gold", "Wraps", "Gold Wraps", 600, Color3.fromRGB(240, 190, 60)),
	item("Aura.Ember", "Aura", "Ember Aura", 900, Color3.fromRGB(255, 120, 40)),
	item("Aura.Frost", "Aura", "Frost Aura", 900, Color3.fromRGB(120, 200, 255)),
	item("HitFx.Spark", "HitFx", "Spark Hits", 0, Color3.fromRGB(255, 220, 120)),
	item("HitFx.Ink", "HitFx", "Ink Hits", 300, Color3.fromRGB(70, 40, 120)),
	item("HitFx.Confetti", "HitFx", "Confetti Hits", 500, Color3.fromRGB(80, 220, 160)),
	item("Taunt.Bow", "Taunt", "Bow", 0, Color3.new(1, 1, 1)),
	item("Taunt.Flex", "Taunt", "Flex", 250, Color3.new(1, 1, 1)),
	item("Taunt.Shrug", "Taunt", "Shrug", 250, Color3.new(1, 1, 1)),
} :: { Item }

Cosmetics.ById = {} :: { [string]: Item }
for _, it in Cosmetics.List do
	Cosmetics.ById[it.id] = it
end

local function V(x: number, y: number?, z: number?): Vector3
	return Vector3.new(x, y or 0, z or 0)
end

-- Taunts are ordinary moves with no active frames.
local function taunt(id: string, name: string, frames: { { any } }): Move
	local kfs = {}
	for _, f in frames do
		table.insert(kfs, { t = f[1], pose = f[2], ease = "Sine" })
	end
	return {
		id = id,
		name = name,
		author = 0,
		hand = "Right",
		keyframes = kfs,
		cooldown = 1,
		version = Config.SchemaVersion,
		icon = name, -- Bow / Flex / Shrug icons share the taunt's name
	}
end

Cosmetics.Taunts = {
	["Taunt.Bow"] = taunt("Taunt.Bow", "Bow", {
		{ 0, {} },
		{ 0.3, { RightShoulder = V(40, 0, -40), RightElbow = V(110), LeftShoulder = V(-20, 0, -15), LeftElbow = V(20) } },
		{ 1.1, { RightShoulder = V(40, 0, -40), RightElbow = V(110), LeftShoulder = V(-20, 0, -15), LeftElbow = V(20) } },
		{ 1.4, {} },
	}),
	["Taunt.Flex"] = taunt("Taunt.Flex", "Flex", {
		{ 0, {} },
		{ 0.3, { RightShoulder = V(0, 0, 90), RightElbow = V(140), LeftShoulder = V(0, 0, -90), LeftElbow = V(140) } },
		{ 0.7, { RightShoulder = V(0, 0, 100), RightElbow = V(150), LeftShoulder = V(0, 0, -100), LeftElbow = V(150) } },
		{ 1.1, { RightShoulder = V(0, 0, 90), RightElbow = V(140), LeftShoulder = V(0, 0, -90), LeftElbow = V(140) } },
		{ 1.4, {} },
	}),
	["Taunt.Shrug"] = taunt("Taunt.Shrug", "Shrug", {
		{ 0, {} },
		{ 0.3, { RightShoulder = V(20, 0, 30), RightElbow = V(90), LeftShoulder = V(20, 0, -30), LeftElbow = V(90) } },
		{ 0.9, { RightShoulder = V(20, 0, 35), RightElbow = V(95), LeftShoulder = V(20, 0, -35), LeftElbow = V(95) } },
		{ 1.2, {} },
	}),
} :: { [string]: Move }

-- Side-grade upgrades bought with Cash. A fighter has at most MaxUpgradePoints spread across
-- them, so they trade one strength for another and never decide a fight.
Cosmetics.MaxUpgradePoints = 3
Cosmetics.UpgradePrice = 300
Cosmetics.Upgrades = {
	QuickUp = { name = "Quick Up", desc = "Get up 0.15 s faster per point" },
	IronGrip = { name = "Iron Grip", desc = "One more press to shake off your grabs per point" },
}

return Cosmetics

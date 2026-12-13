--!strict
-- Aura cosmetics: layered particles that wrap the whole body and stay on it.
--
-- Layers (the order artists build them in, see docs/GDD.md "Auras"):
--   * a body layer on every body part: short-lived particles born inside the part's box and
--     locked to it, so the aura clings to the limbs as they move (flames for Ember, frosty
--     wisps for Frost);
--   * a soft glow behind the torso (big, faint, additive, drawn behind the body);
--   * rising flames or sinking mist that trail in the world as the body moves;
--   * sparks / ice crystals;
--   * a faint tinted Highlight over the body and a light on the torso.
-- Additive layers use LightEmission (bright on dark backgrounds) and ignore the scene's light.
-- All of it is about 150-200 live particles per fighter, far under the engine's budget.

local Aura = {}

Aura.Tag = "KD_Aura" -- every instance an aura adds is named this (Aura.Clear removes them)

local BODY = {
	"Head",
	"UpperTorso",
	"LowerTorso",
	"LeftUpperArm",
	"LeftLowerArm",
	"RightUpperArm",
	"RightLowerArm",
	"LeftUpperLeg",
	"LeftLowerLeg",
	"RightUpperLeg",
	"RightLowerLeg",
}
local TORSO = { UpperTorso = true, LowerTorso = true }

local TEX = {
	fire = "rbxasset://textures/particles/fire_main.dds",
	glow = "rbxasset://textures/particles/explosion01_implosion_main.dds",
	spark = "rbxasset://textures/particles/sparkles_main.dds",
	smoke = "rbxasset://textures/particles/smoke_main.dds",
}

local function seq(points: { { number } }): NumberSequence
	local kps = {}
	for _, p in points do
		table.insert(kps, NumberSequenceKeypoint.new(p[1], p[2]))
	end
	return NumberSequence.new(kps)
end

local function shade(c: Color3, k: number): Color3
	return Color3.new(math.clamp(c.R * k, 0, 1), math.clamp(c.G * k, 0, 1), math.clamp(c.B * k, 0, 1))
end

local function tint(c: Color3, to: Color3, a: number): Color3
	return c:Lerp(to, a)
end

type Props = { [string]: any }

local function emitter(parent: Instance, props: Props): ParticleEmitter
	local e = Instance.new("ParticleEmitter")
	e.Name = Aura.Tag
	e.LightInfluence = 0
	e.Shape = Enum.ParticleEmitterShape.Box
	e.ShapeStyle = Enum.ParticleEmitterShapeStyle.Volume
	for k, v in props do
		(e :: any)[k] = v
	end
	e.Parent = parent
	return e
end

local function rateFor(part: BasePart, base: number): number
	if TORSO[part.Name] then
		return base * 1.6
	elseif part.Name == "Head" then
		return base * 0.75
	end
	return base
end

-- Ember: flames licking up every limb, a warm glow, rising flames and embers.
local function ember(model: Model, c: Color3)
	local hot = tint(c, Color3.new(1, 0.95, 0.8), 0.7)
	local dark = shade(c, 0.45)
	for _, name in BODY do
		local p = model:FindFirstChild(name)
		if p and p:IsA("BasePart") then
			emitter(p, {
				Texture = TEX.fire,
				EmissionDirection = Enum.NormalId.Top,
				Speed = NumberRange.new(1.5, 3.5),
				SpreadAngle = Vector2.new(15, 15),
				Acceleration = Vector3.new(0, 5, 0),
				Lifetime = NumberRange.new(0.3, 0.55),
				Rate = rateFor(p, 16),
				Orientation = Enum.ParticleOrientation.FacingCameraWorldUp,
				Rotation = NumberRange.new(-15, 15),
				RotSpeed = NumberRange.new(-40, 40),
				Size = seq({ { 0, 0.7 }, { 0.4, 1.05 }, { 1, 0.15 } }),
				Transparency = seq({ { 0, 1 }, { 0.15, 0.25 }, { 0.7, 0.5 }, { 1, 1 } }),
				Color = ColorSequence.new({ ColorSequenceKeypoint.new(0, hot), ColorSequenceKeypoint.new(0.35, c), ColorSequenceKeypoint.new(1, dark) }),
				LightEmission = 0.9,
				Brightness = 2.5,
				ZOffset = 0.4,
				LockedToPart = true,
			})
		end
	end
	local upper = model:FindFirstChild("UpperTorso")
	local lower = model:FindFirstChild("LowerTorso")
	for _, t in { upper, lower } do
		if t and t:IsA("BasePart") then
			emitter(t, { -- glow behind the body
				Texture = TEX.glow,
				Speed = NumberRange.new(0),
				Lifetime = NumberRange.new(0.6, 0.9),
				Rate = 8,
				Rotation = NumberRange.new(0, 360),
				Size = seq({ { 0, 3 }, { 0.5, 4.2 }, { 1, 4.6 } }),
				Transparency = seq({ { 0, 1 }, { 0.2, 0.78 }, { 0.8, 0.82 }, { 1, 1 } }),
				Color = ColorSequence.new(c),
				LightEmission = 1,
				Brightness = 2,
				ZOffset = -1,
				LockedToPart = true,
			})
		end
	end
	if upper and upper:IsA("BasePart") then
		emitter(upper, { -- flames rising off the shoulders, left behind as you move
			Texture = TEX.fire,
			ShapeStyle = Enum.ParticleEmitterShapeStyle.Surface,
			EmissionDirection = Enum.NormalId.Top,
			Speed = NumberRange.new(2, 4),
			Acceleration = Vector3.new(0, 10, 0),
			Drag = 1,
			Lifetime = NumberRange.new(0.5, 0.8),
			Rate = 22,
			Rotation = NumberRange.new(-20, 20),
			Size = seq({ { 0, 1.4 }, { 1, 0.2 } }),
			Transparency = seq({ { 0, 0.4 }, { 0.6, 0.6 }, { 1, 1 } }),
			Color = ColorSequence.new(hot, c),
			LightEmission = 1,
			Brightness = 2,
			LockedToPart = false,
			VelocityInheritance = 0.3,
		})
	end
	for _, name in { "UpperTorso", "LeftLowerLeg", "RightLowerLeg" } do
		local p = model:FindFirstChild(name)
		if p and p:IsA("BasePart") then
			emitter(p, { -- embers
				Texture = TEX.spark,
				Speed = NumberRange.new(2, 6),
				SpreadAngle = Vector2.new(60, 60),
				EmissionDirection = Enum.NormalId.Top,
				Acceleration = Vector3.new(0, 4, 0),
				Drag = 1.5,
				Lifetime = NumberRange.new(0.6, 1.2),
				Rate = 9,
				Size = seq({ { 0, 0.3 }, { 1, 0 } }),
				RotSpeed = NumberRange.new(-180, 180),
				Color = ColorSequence.new(hot),
				LightEmission = 1,
				Brightness = 4,
				LockedToPart = false,
				VelocityInheritance = 0.4,
			})
		end
	end
end

-- Frost: icy wisps clinging to every limb, a cold glow, glinting crystals and mist that sinks.
local function frost(model: Model, c: Color3)
	local pale = tint(c, Color3.new(1, 1, 1), 0.7)
	local deep = shade(c, 0.55)
	for _, name in BODY do
		local p = model:FindFirstChild(name)
		if p and p:IsA("BasePart") then
			emitter(p, {
				Texture = TEX.glow,
				Speed = NumberRange.new(0.3, 1),
				EmissionDirection = Enum.NormalId.Top,
				Acceleration = Vector3.new(0, 1.5, 0),
				Lifetime = NumberRange.new(0.5, 0.9),
				Rate = rateFor(p, 12),
				Rotation = NumberRange.new(0, 360),
				Size = seq({ { 0, 0.9 }, { 0.5, 1.3 }, { 1, 0.4 } }),
				Transparency = seq({ { 0, 1 }, { 0.2, 0.45 }, { 0.8, 0.6 }, { 1, 1 } }),
				Color = ColorSequence.new({ ColorSequenceKeypoint.new(0, pale), ColorSequenceKeypoint.new(0.5, c), ColorSequenceKeypoint.new(1, deep) }),
				LightEmission = 0.7,
				Brightness = 2,
				ZOffset = 0.3,
				LockedToPart = true,
			})
			if not TORSO[name] and name ~= "Head" then
				emitter(p, { -- glinting crystals
					Texture = TEX.spark,
					Speed = NumberRange.new(0.2, 0.6),
					Lifetime = NumberRange.new(0.6, 1),
					Rate = 4,
					Rotation = NumberRange.new(0, 360),
					RotSpeed = NumberRange.new(-90, 90),
					Size = seq({ { 0, 0 }, { 0.3, 0.35 }, { 1, 0 } }),
					Color = ColorSequence.new(pale),
					LightEmission = 1,
					Brightness = 3,
					ZOffset = 0.5,
					LockedToPart = true,
				})
			end
		end
	end
	local upper = model:FindFirstChild("UpperTorso")
	local lower = model:FindFirstChild("LowerTorso")
	for _, t in { upper, lower } do
		if t and t:IsA("BasePart") then
			emitter(t, {
				Texture = TEX.glow,
				Speed = NumberRange.new(0),
				Lifetime = NumberRange.new(0.6, 0.9),
				Rate = 8,
				Rotation = NumberRange.new(0, 360),
				Size = seq({ { 0, 3 }, { 0.5, 4.2 }, { 1, 4.6 } }),
				Transparency = seq({ { 0, 1 }, { 0.2, 0.8 }, { 0.8, 0.84 }, { 1, 1 } }),
				Color = ColorSequence.new(c),
				LightEmission = 1,
				Brightness = 2,
				ZOffset = -1,
				LockedToPart = true,
			})
		end
	end
	for _, name in { "LowerTorso", "LeftLowerLeg", "RightLowerLeg" } do
		local p = model:FindFirstChild(name)
		if p and p:IsA("BasePart") then
			emitter(p, { -- cold mist sinking off the body, left behind as you move
				Texture = TEX.smoke,
				Speed = NumberRange.new(0.5, 1.5),
				SpreadAngle = Vector2.new(180, 180),
				Acceleration = Vector3.new(0, -1.5, 0),
				Lifetime = NumberRange.new(1, 1.6),
				Rate = 6,
				Rotation = NumberRange.new(0, 360),
				Size = seq({ { 0, 1.2 }, { 1, 3 } }),
				Transparency = seq({ { 0, 0.75 }, { 1, 1 } }),
				Color = ColorSequence.new(pale),
				LightEmission = 0.3,
				LockedToPart = false,
				VelocityInheritance = 0.3,
			})
		end
	end
end

local STYLES: { [string]: (Model, Color3) -> () } = {
	["Aura.Ember"] = ember,
	["Aura.Frost"] = frost,
}

-- Takes every aura instance off a fighter.
function Aura.Clear(model: Model)
	for _, d in model:GetDescendants() do
		if d.Name == Aura.Tag and (d:IsA("ParticleEmitter") or d:IsA("Highlight") or d:IsA("PointLight")) then
			d:Destroy()
		end
	end
end

-- Puts aura `id` (a Cosmetics item id, coloured `color`) on a fighter, or takes it off (nil).
function Aura.Apply(model: Model, id: string?, color: Color3?)
	Aura.Clear(model)
	if not id or not color then
		return
	end
	local style: (Model, Color3) -> () = STYLES[id] or ember
	style(model, color)
	local glow = Instance.new("Highlight")
	glow.Name = Aura.Tag
	glow.FillColor = color
	glow.FillTransparency = 0.82
	glow.OutlineColor = tint(color, Color3.new(1, 1, 1), 0.35)
	glow.OutlineTransparency = 0.45
	glow.DepthMode = Enum.HighlightDepthMode.Occluded
	glow.Adornee = model
	glow.Parent = model
	local torso = model:FindFirstChild("UpperTorso")
	if torso then
		local light = Instance.new("PointLight")
		light.Name = Aura.Tag
		light.Color = color
		light.Range = 12
		light.Brightness = 1.6
		light.Shadows = false
		light.Parent = torso
	end
end

return Aura

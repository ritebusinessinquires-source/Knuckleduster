--!strict
-- Dust off punches. Every punch or kick that lands (the server's "Hit" effect) knocks a quick
-- sandy puff out of the spot it hit, with a spray of grit that arcs out and drops, and the struck
-- part goes on shedding fine sand and a little dust that falls away for a second or so after.
-- The puff makes a dry, sandy hiss (Sfx "Dust") under the hit's own sound, which HUD plays, and
-- on harder hits the falling sand patters a beat later. A prop that's hit gives a smaller puff
-- tinted by what it's made of; a throw gives only a small puff.
--
-- Where it goes: the hit's position is the centre of the part it landed on (server/CombatService),
-- so the puff is moved out to that part's surface on the side of whatever hit it (the nearest part
-- of another fighter, or failing that the side facing the camera) and bursts out that way. The
-- puff and grit hang on attachments in Workspace.Terrain, so they stay where the hit was; the
-- shedding hangs on an attachment on the struck part, so as the body is knocked away it leaves a
-- trail of sand behind it. A part hit again while it's still shedding keeps the one stream going.
--
-- It is kept light so it never hides the fight (an earlier build took punch sparks out for being
-- too much): soft, mostly see-through clouds that are gone in under a second, at most 16 puffs
-- and streams alive at once, nothing for hits more than 150 studs from the camera, fewer particles
-- far off and at low graphics quality, and every instance it makes removes itself. HUD draws the
-- slam, fall, break and shatter debris; none of that is repeated here.

local CollectionService = game:GetService("CollectionService")
local Debris = game:GetService("Debris")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Remotes = require(Shared.Remotes)

local Device = require(script.Parent.Device)
local Sfx = require(script.Parent.Sfx)

local Dust = {}

local MAX_ACTIVE = 16 -- puffs and shedding parts alive at once (a pile-up can't fill the screen)
local MAX_DISTANCE = 150 -- studs from the camera: further off there is nothing worth drawing
local FAR = 70 -- studs: past this a hit gets fewer particles (they're only a few pixels anyway)
local FIND_RADIUS = 3 -- studs: the struck part is the fighter part nearest the hit within this
local STRIKER_RADIUS = 4.5 -- studs: the nearest part of another fighter is taken as what hit it
local REACH = 8 -- studs from a fighter's root to the furthest part of it (a ragdoll sprawls)
local LIFE_MAX = 1.2 -- s, the longest any particle here lives (cleanup waits this out)
local FALL_SOUND_DELAY = 0.12 -- s after the hit (the same sound twice within 30 ms plays once)

local SAND_LIGHT = Color3.fromRGB(214, 190, 150)
local SAND_DARK = Color3.fromRGB(165, 145, 115)
local GRIT_LIGHT = Color3.fromRGB(190, 166, 126)
local GRIT_DARK = Color3.fromRGB(138, 118, 90)
local SMOKE = "rbxasset://textures/particles/smoke_main.dds"
-- (the stock sparkle, tinted sand and drawn this small, reads as a speck of grit)
local GRAIN = "rbxasset://textures/particles/sparkles_main.dds"

local active = 0

-- Graphics quality ------------------------------------------------------------------------

local qualityScale = 1
local qualityAt = -math.huge

-- How much of the dust to draw (x particle counts): all of it at the top graphics quality, a
-- little over a third at the lowest. Read now and then, not every hit.
local function quality(): number
	local now = os.clock()
	if now - qualityAt < 2 then
		return qualityScale
	end
	qualityAt = now
	local ok, level = pcall(function(): number
		return UserSettings().GameSettings.SavedQualityLevel.Value
	end)
	if not ok or type(level) ~= "number" or level <= 0 then
		-- Automatic: the engine picks a level and won't say which (phones usually end up low)
		qualityScale = if Device.HasTouch() then 0.6 else 0.85
	else
		qualityScale = math.clamp(0.3 + level * 0.07, 0.35, 1) -- level 1: 0.37, 5: 0.65, 10: 1
	end
	return qualityScale
end

-- Particles -------------------------------------------------------------------------------

local function seq(points: { { number } }): NumberSequence
	local kps: { NumberSequenceKeypoint } = {}
	for _, p in points do
		table.insert(kps, NumberSequenceKeypoint.new(p[1], p[2], p[3] or 0))
	end
	return NumberSequence.new(kps)
end

-- Lit by the scene like the ground it came off (no glow), and never emitting on its own: every
-- particle here is either burst out with Emit or trickled by a Rate set later.
local function emitter(parent: Instance, texture: string, light: Color3, dark: Color3): ParticleEmitter
	local e = Instance.new("ParticleEmitter")
	e.Name = "KD_Dust"
	e.Texture = texture
	e.Color = ColorSequence.new(light, dark)
	e.LightEmission = 0
	e.LightInfluence = 1
	e.Rate = 0
	e.Rotation = NumberRange.new(0, 360)
	e.EmissionDirection = Enum.NormalId.Top
	e.Parent = parent
	return e
end

-- Holds a slot for one puff or one shedding part until its last particle is gone.
local function release(after: number)
	task.delay(after, function()
		active -= 1
	end)
end

-- The puff knocked out of where the hit landed: a few soft clouds that burst out of the spot
-- (the attachment's up is away from the struck surface), swell as they slow and settle a little,
-- and a spray of grit that arcs out and drops. `s` is the hit's power, `count` scales how many
-- particles, `scale` their size, and `tint` shades the sand toward a prop's colour.
local function puff(at: CFrame, s: number, damage: number, count: number, scale: number, tint: Color3?)
	if active >= MAX_ACTIVE then
		return
	end
	active += 1
	local a = Instance.new("Attachment")
	a.Name = "KD_Dust"
	a.Parent = Workspace.Terrain
	a.WorldCFrame = at

	local light, dark = SAND_LIGHT, SAND_DARK
	local gritLight, gritDark = GRIT_LIGHT, GRIT_DARK
	if tint then
		light, dark = light:Lerp(tint, 0.35), dark:Lerp(tint, 0.35)
		gritLight, gritDark = gritLight:Lerp(tint, 0.5), gritDark:Lerp(tint, 0.5)
	end
	local fast = 0.7 + 0.35 * s -- (a harder hit throws it further)

	-- Soft clouds: never more than about half opaque (a jab's fainter), gone within 0.8 s.
	local size = (0.55 + 0.45 * s) * scale
	local thickest = 0.55 - 0.12 * math.min(s, 1)
	local cloud = emitter(a, SMOKE, light, dark)
	cloud.Size = seq({
		{ 0, 0.45 * size, 0.15 * size },
		{ 0.25, 1.1 * size, 0.2 * size },
		{ 1, 1.8 * size, 0.3 * size },
	})
	cloud.Transparency = seq({ { 0, thickest + 0.12 }, { 0.12, thickest }, { 0.6, 0.75 }, { 1, 1 } })
	cloud.Lifetime = NumberRange.new(0.35, 0.8)
	cloud.Speed = NumberRange.new(4 * fast, 10 * fast)
	cloud.Drag = 5
	cloud.Acceleration = Vector3.new(0, -2.5, 0) -- (sand settles; it doesn't rise like smoke)
	cloud.SpreadAngle = Vector2.new(65, 65)
	cloud.RotSpeed = NumberRange.new(-80, 80)
	cloud.ZOffset = 0.35 -- (drawn just in front of the body it came off, not half inside it)
	cloud:Emit(math.clamp(math.round((3 + 4 * s + math.clamp(damage / 30, 0, 3)) * count), 2, 11))

	-- Grit: tiny opaque-ish grains, out fast and wide, then pulled down.
	local grain = 0.85 + 0.25 * s
	local grit = emitter(a, GRAIN, gritLight, gritDark)
	grit.Size = seq({ { 0, 0.16 * grain * scale, 0.04 * scale }, { 1, 0.1 * grain * scale } })
	grit.Transparency = seq({ { 0, 0.05 }, { 0.75, 0.15 }, { 1, 1 } })
	grit.Lifetime = NumberRange.new(0.6, 1.1)
	grit.Speed = NumberRange.new(8 * fast, 18 * fast)
	grit.Drag = 4
	grit.Acceleration = Vector3.new(0, -30, 0)
	grit.SpreadAngle = Vector2.new(75, 75)
	grit.RotSpeed = NumberRange.new(-360, 360)
	grit:Emit(math.clamp(math.round((5 + 9 * s + math.clamp(damage / 12, 0, 6)) * count), 3, 20))

	Debris:AddItem(a, LIFE_MAX + 0.1)
	release(LIFE_MAX + 0.1)
end

-- Shedding: fine sand and a little dust falling off the struck part for a second or so, tailing
-- off toward the end. One stream per part: a part hit again while it's shedding moves the stream
-- to the new spot and runs it on, instead of stacking another.
type Shed = {
	attachment: Attachment,
	grains: ParticleEmitter,
	dust: ParticleEmitter,
	grainRate: number,
	dustRate: number,
	length: number,
	stopAt: number,
}
local sheds: { [BasePart]: Shed } = {}

local function shed(part: BasePart, at: Vector3, s: number, count: number)
	local length = 0.9 + 0.45 * math.min(s, 1.2) -- s: a jab ~1.1, a full-power hit ~1.35
	local grainRate = (12 + 24 * s) * count -- per second at the start
	local dustRate = (3 + 5 * s) * count
	local stopAt = os.clock() + length
	local cur = sheds[part]
	if cur and cur.attachment.Parent then
		cur.attachment.Position = part.CFrame:PointToObjectSpace(at)
		cur.grainRate = math.max(cur.grainRate, grainRate)
		cur.dustRate = math.max(cur.dustRate, dustRate)
		cur.length = length
		cur.stopAt = math.max(cur.stopAt, stopAt)
		return
	end
	if active >= MAX_ACTIVE then
		return
	end
	active += 1
	local a = Instance.new("Attachment")
	a.Name = "KD_Dust"
	a.Position = part.CFrame:PointToObjectSpace(at)
	a.Parent = part

	-- Grains: dribble out every way, then fall. They're left behind where they were shed
	-- (not locked to the part), so a body knocked flying trails them.
	local grains = emitter(a, GRAIN, GRIT_LIGHT, GRIT_DARK)
	grains.Size = seq({ { 0, 0.11, 0.03 }, { 1, 0.07 } })
	grains.Transparency = seq({ { 0, 0.1 }, { 0.8, 0.25 }, { 1, 1 } })
	grains.Lifetime = NumberRange.new(0.6, 1.2)
	grains.Speed = NumberRange.new(0.5, 2.5)
	grains.SpreadAngle = Vector2.new(180, 180)
	grains.Drag = 3
	grains.Acceleration = Vector3.new(0, -24, 0)
	grains.RotSpeed = NumberRange.new(-200, 200)

	-- A little dust with them: faint, slow, sinking.
	local dust = emitter(a, SMOKE, SAND_LIGHT, SAND_DARK)
	dust.Size = seq({ { 0, 0.35, 0.1 }, { 1, 1.1, 0.2 } })
	dust.Transparency = seq({ { 0, 0.85 }, { 0.3, 0.74 }, { 1, 1 } })
	dust.Lifetime = NumberRange.new(0.5, 0.9)
	dust.Speed = NumberRange.new(0.3, 1.2)
	dust.SpreadAngle = Vector2.new(180, 180)
	dust.Drag = 2
	dust.Acceleration = Vector3.new(0, -4, 0)
	dust.RotSpeed = NumberRange.new(-40, 40)
	dust.ZOffset = 0.2

	local sh: Shed = {
		attachment = a,
		grains = grains,
		dust = dust,
		grainRate = grainRate,
		dustRate = dustRate,
		length = length,
		stopAt = stopAt,
	}
	sheds[part] = sh
	task.spawn(function()
		-- full flow for the first part, then easing off to a fifth over the last 55%
		while sheds[part] == sh and a.Parent do
			local left = sh.stopAt - os.clock()
			if left <= 0 then
				break
			end
			local k = math.clamp(left / (0.55 * sh.length), 0.2, 1)
			grains.Rate = sh.grainRate * k
			dust.Rate = sh.dustRate * k
			task.wait(0.1)
		end
		if sheds[part] == sh then
			sheds[part] = nil
		end
		grains.Enabled = false
		dust.Enabled = false
		-- (the last grains finish falling before the attachment goes)
		Debris:AddItem(a, LIFE_MAX + 0.1)
		release(LIFE_MAX + 0.1)
	end)
end

-- Finding where it landed -----------------------------------------------------------------

-- The fighter part (one a hit can land on) nearest a spot within `radius`, and the fighter it
-- belongs to; `skip` leaves one fighter out (the one that was hit, when looking for what hit it).
local function nearestPart(pos: Vector3, radius: number, skip: Instance?): (BasePart?, Instance?)
	local best: BasePart? = nil
	local bestModel: Instance? = nil
	local bestDist = radius
	for _, m in CollectionService:GetTagged("KD_Fighter") do
		local root = m:FindFirstChild("HumanoidRootPart")
		local near = not (root and root:IsA("BasePart")) or (root.Position - pos).Magnitude < radius + REACH
		if m ~= skip and near then
			for name in Config.HitParts do
				local p = m:FindFirstChild(name)
				if p and p:IsA("BasePart") then
					local d = (p.Position - pos).Magnitude
					if d < bestDist then
						best, bestModel, bestDist = p, m, d
					end
				end
			end
		end
	end
	return best, bestModel
end

-- Where a line out of a part's centre leaves its box (a little inside it: limbs are rounded).
local function surfacePoint(part: BasePart, dir: Vector3): Vector3
	local cf = part.CFrame
	local d = cf:VectorToObjectSpace(dir)
	local half = part.Size / 2
	local t = math.huge
	if math.abs(d.X) > 1e-3 then
		t = math.min(t, half.X / math.abs(d.X))
	end
	if math.abs(d.Y) > 1e-3 then
		t = math.min(t, half.Y / math.abs(d.Y))
	end
	if math.abs(d.Z) > 1e-3 then
		t = math.min(t, half.Z / math.abs(d.Z))
	end
	if t == math.huge then
		t = 0
	end
	return cf.Position + dir * t * 0.85
end

-- A frame at `pos` whose up is `dir` (an emitter on an attachment sprays along its up).
local function facing(pos: Vector3, dir: Vector3): CFrame
	local right = dir:Cross(Vector3.yAxis)
	if right.Magnitude < 1e-3 then
		right = Vector3.xAxis
	end
	return CFrame.fromMatrix(pos, right.Unit, dir)
end

local function toCamera(from: Vector3): Vector3
	local cam = Workspace.CurrentCamera
	local v = if cam then cam.CFrame.Position - from else Vector3.zero
	return if v.Magnitude > 1e-3 then v.Unit else Vector3.yAxis
end

-- How far a hit is from the camera, and the share of particles it gets for that and for the
-- graphics quality (nil: too far to draw at all).
local function budget(pos: Vector3): number?
	local cam = Workspace.CurrentCamera
	local dist = if cam then (cam.CFrame.Position - pos).Magnitude else 0
	if dist > MAX_DISTANCE then
		return nil
	end
	return quality() * (if dist > FAR then 0.6 else 1)
end

-- Effects ---------------------------------------------------------------------------------

local function onHit(pos: Vector3, damage: number, detail: unknown, power: unknown)
	local count = budget(pos)
	if not count then
		return
	end
	local p = if type(power) == "number" and power == power then power else math.clamp(damage / 40, 0.2, 1.2)
	local s = math.clamp(p, 0.25, 1.5)
	if detail == "Throw" then
		-- a throw (no damage of its own): only a small puff off the body as it goes, and a
		-- quiet hiss under the throw's whoosh
		puff(facing(pos, Vector3.yAxis), 0.4, 0, 0.5 * count, 0.7)
		Sfx.At("Dust", pos, { volume = 0.45, vary = 0.08 })
		return
	end

	local part, model = nearestPart(pos, FIND_RADIUS)
	local center = if part then part.Position else pos
	local striker = if model then nearestPart(center, STRIKER_RADIUS, model) else nil
	local away = if striker then striker.Position - center else Vector3.zero
	local dir = if away.Magnitude > 1e-3 then away.Unit else toCamera(center)
	local contact = if part then surfacePoint(part, dir) else pos

	puff(facing(contact, dir), s, damage, count, 1)
	-- (a tap tickles a little higher, a full-power hit hisses deeper and louder)
	Sfx.At("Dust", contact, { volume = math.clamp(0.45 + 0.5 * p, 0.6, 1.2), pitch = 1.1 - 0.15 * s, vary = 0.08 })
	if part then
		shed(part, contact + dir * 0.08, s, count)
		if s >= 0.5 then
			-- the sand pattering off them, a beat after the hit's own hiss
			task.delay(FALL_SOUND_DELAY, function()
				if part.Parent then
					Sfx.On("Dust", part, { volume = 0.3 + 0.2 * math.min(s, 1.2), pitch = 0.85, vary = 0.06 })
				end
			end)
		end
	end
end

-- A prop hit (not broken): a smaller puff off it, shaded toward its colour, toward the camera
-- and a little up (there's no telling which side was hit).
local function onPropHit(pos: Vector3, damage: number, color: unknown)
	local count = budget(pos)
	if not count then
		return
	end
	local s = math.clamp(0.3 + damage / 40, 0.3, 1)
	local tint = if typeof(color) == "Color3" then color else nil
	local dir = (toCamera(pos) + Vector3.yAxis * 0.6).Unit
	puff(facing(pos, dir), s, damage, 0.6 * count, 0.75, tint)
	Sfx.At("Dust", pos, { volume = 0.5, pitch = 1.1, vary = 0.1 })
end

-- Client, once (Main runs it): listens to the server's effects.
function Dust.Start()
	Remotes.Event("Effect").OnClientEvent:Connect(function(kind, pos, damage, color, detail, power)
		if typeof(pos) ~= "Vector3" then
			return
		end
		local dmg = if type(damage) == "number" and damage == damage then math.max(damage, 0) else 0
		if kind == "Hit" then
			onHit(pos, dmg, detail, power)
		elseif kind == "PropHit" then
			onPropHit(pos, dmg, color)
		end
	end)
end

return Dust

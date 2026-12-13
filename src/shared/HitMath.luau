--!strict
-- Damage comes from mass and speed alone: how heavy the body that hits is, and how fast it hits.
-- Nothing else counts: not which move threw it, which part of the body struck or was struck, nor
-- a fist rather than a shin. A punch, a kick, a headbutt or a body falling on someone is the
-- attacker's weight behind the part that landed, at that part's speed against the part it hit;
-- a body slammed into a wall or the floor is its own weight at the speed it hit; a body slammed
-- into a prop is the two weights together (the prop gives way, so it hurts less).
--
-- A fighter of the standard build (Config.FullPowerMass) landing a hit at Config.FullPowerSpeed
-- does Config.FullPowerDamage. Damage goes with the mass, and grows with the speed to the power
-- Config.PowerCurve (2 = kinetic energy; 2.5 by default: half as fast does well under a quarter).
-- Past 60% of Config.MaxHitDamage the curve bends and creeps toward it without reaching it: no
-- hit is unbounded. Knockback rides on the damage (Config.KnockbackPerDamage), up to
-- Config.MaxKnockback. (Where a hit lands still matters for what it does to you, not for how
-- much: a head hit takes far more consciousness, and every hit hurts the part it lands on.)

local Config = require(script.Parent.Config)

local HitMath = {}

local KNEE = 0.6 -- fraction of MaxHitDamage where the curve starts to bend

-- Damage from a body of `mass` hitting at `speed` studs/s.
function HitMath.Damage(mass: number, speed: number): number
	local max = Config.MaxHitDamage
	local full = Config.FullPowerSpeed
	local standard = Config.FullPowerMass
	if not (speed > 0) or not (mass > 0) or not (max > 0) or not (full > 0) or not (standard > 0) then
		return 0
	end
	local raw = Config.FullPowerDamage * (mass / standard) * (speed / full) ^ math.max(0.5, Config.PowerCurve)
	local knee = max * KNEE
	if raw <= knee then
		return raw
	end
	-- past the knee: the same slope at first, flattening toward the cap
	local room = max - knee
	return knee + room * (1 - math.exp(-(raw - knee) / room))
end

-- The mass of a body (a fighter's model, a prop): all its parts that have weight.
function HitMath.Mass(model: Instance): number
	local m = 0
	for _, p in model:GetChildren() do
		if p:IsA("BasePart") and not p.Massless then
			m += p.Mass
		end
	end
	return m
end

-- Two bodies hitting each other where one gives way (a body slammed into a prop that flies off):
-- the collision only has their reduced mass, m1 m2 / (m1 + m2), behind it.
function HitMath.Together(m1: number, m2: number): number
	if not (m1 > 0) or not (m2 > 0) then
		return 0
	end
	return m1 * m2 / (m1 + m2)
end

-- Knockback speed (studs/s) for a hit of this much damage.
function HitMath.Knockback(damage: number): number
	return math.min(math.max(0, damage) * Config.KnockbackPerDamage, Config.MaxKnockback)
end

-- Which way a hit knocks the victim (a unit vector). `away` points from the attacker to the
-- victim; `swing` is the striker's velocity against the part it hit (nil: none known). The knock
-- follows the swing in all three directions (Config.KnockbackSwing of it): a hook from the side
-- knocks them sideways, an uppercut lifts them, a straight punch drives them back, an overhand
-- or a hammer fist drives them down into the floor (Gang Beasts style: they buckle and crumple).
-- The rest points straight away from the attacker along the floor. Never back toward the attacker.
function HitMath.Direction(away: Vector3, swing: Vector3?): Vector3
	local a = Vector3.new(away.X, 0, away.Z)
	a = if a.Magnitude > 0.01 then a.Unit else Vector3.new(0, 0, -1)
	if not swing or swing.Magnitude < 2 then
		return a -- (barely moving: no direction to go by)
	end
	local s = swing.Unit
	local back = s:Dot(a)
	if back < 0 then
		s -= a * back -- (drop the part that would pull the victim in)
	end
	if s.Magnitude < 0.05 then
		return a -- (straight back at the attacker)
	end
	local d = a:Lerp(s.Unit, math.clamp(Config.KnockbackSwing, 0, 1))
	return if d.Magnitude > 0.01 then d.Unit else a
end

-- How hard a hit landed, for its sound: the striker's speed against Config.FullPowerSpeed (1 = a
-- full-power hit), times its mass against the standard build's (`mass`: a standard build). 0 for
-- nothing, at most 2.
function HitMath.Power(speed: number, mass: number?): number
	local full = Config.FullPowerSpeed
	local standard = Config.FullPowerMass
	if not (speed > 0) or not (full > 0) or not (standard > 0) then
		return 0
	end
	local m = if mass and mass > 0 then mass / standard else 1
	return math.clamp(speed / full * m, 0, 2)
end

-- A hit's sound follows its power: a tap is high and light, a full-power hit deep and loud, and a
-- haymaker past full power deeper still. Playback speed (1 = as recorded) and a volume scale.
function HitMath.SoundPitch(power: number): number
	local p = math.clamp(if power == power then power else 0, 0, 2)
	return math.clamp(1.3 - 0.42 * p, 0.74, 1.3)
end

function HitMath.SoundVolume(power: number): number
	local p = math.clamp(if power == power then power else 0, 0, 2)
	return math.clamp(0.45 + 0.65 * p, 0.45, 1.5)
end

return HitMath

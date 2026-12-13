--!strict
-- Damage and knockback from the speed of the punch. The speed is the striking fist's (or foot's)
-- speed relative to the part it lands on, as measured by whoever simulates the attacker.
--
-- Power grows much faster than speed (Config.PowerCurve: 2.5 by default): a hit landing at
-- Config.FullPowerSpeed does Config.FullPowerDamage x the part's multiplier (and the kick /
-- held-hand / hurt-limb factors), half as fast does well under a quarter of that. So one clean,
-- fast hit to the body or the head can take a fighter's whole health (Config.MaxHealth), while
-- jabs and glancing hits only wear them down. Past 60% of Config.MaxHitDamage the curve bends and
-- creeps toward it without reaching it: no hit is unbounded. Knockback rides on the damage
-- (Config.KnockbackPerDamage), up to Config.MaxKnockback.

local Config = require(script.Parent.Config)

local HitMath = {}

local KNEE = 0.6 -- fraction of MaxHitDamage where the curve starts to bend

function HitMath.Damage(speed: number, multiplier: number): number
	local max = Config.MaxHitDamage
	local full = Config.FullPowerSpeed
	if not (speed > 0) or not (multiplier > 0) or not (max > 0) or not (full > 0) then
		return 0
	end
	local raw = Config.FullPowerDamage * multiplier * (speed / full) ^ math.max(0.5, Config.PowerCurve)
	local knee = max * KNEE
	if raw <= knee then
		return raw
	end
	-- past the knee: the same slope at first, flattening toward the cap
	local room = max - knee
	return knee + room * (1 - math.exp(-(raw - knee) / room))
end

-- Knockback speed (studs/s) for a hit of this much damage.
function HitMath.Knockback(damage: number): number
	return math.min(math.max(0, damage) * Config.KnockbackPerDamage, Config.MaxKnockback)
end

-- Which way a hit knocks the victim (a unit vector). `away` points from the attacker to the
-- victim; `swing` is the striker's velocity against the part it hit (nil: none known). The knock
-- follows the swing in all three directions (Config.KnockbackSwing of it): a hook from the side
-- knocks them sideways, an uppercut lifts them, a straight punch drives them back. The rest
-- points straight away from the attacker along the floor. Never back toward the attacker, and
-- never down (a downward blow only presses the body into the floor: its sideways part counts).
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
	if s.Y < 0 then
		s = Vector3.new(s.X, 0, s.Z) -- (nor into the floor)
	end
	if s.Magnitude < 0.05 then
		return a -- (straight down, or straight back at the attacker)
	end
	local d = a:Lerp(s.Unit, math.clamp(Config.KnockbackSwing, 0, 1))
	return if d.Magnitude > 0.01 then d.Unit else a
end

return HitMath

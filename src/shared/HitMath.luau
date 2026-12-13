--!strict
-- Damage and knockback from the speed of the punch. The speed is the striking fist's (or foot's)
-- speed relative to the part it lands on, as measured by whoever simulates the attacker.
--
-- Damage = speed x Config.DamageScale x the part's multiplier (and the kick / held-hand factor),
-- straight up to KNEE of Config.MaxHitDamage; past that it bends over and creeps toward
-- MaxHitDamage without reaching it. So a faster punch always does more, and no punch does more
-- than the cap. Knockback rides on the damage (Config.KnockbackPerDamage), so it follows the
-- speed too.

local Config = require(script.Parent.Config)

local HitMath = {}

local KNEE = 0.6 -- fraction of MaxHitDamage where the straight line starts to bend

function HitMath.Damage(speed: number, multiplier: number): number
	local max = Config.MaxHitDamage
	if not (speed > 0) or not (multiplier > 0) or not (max > 0) then
		return 0
	end
	local raw = speed * Config.DamageScale * multiplier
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
	return math.max(0, damage) * Config.KnockbackPerDamage
end

-- Which way a hit knocks the victim along the floor (a unit vector). `away` points from the
-- attacker to the victim; `swing` is the striker's velocity against the part it hit (nil: none
-- known). The knock follows the swing (Config.KnockbackSwing of it: a hook from the side knocks
-- them sideways), the rest straight away, and never back toward the attacker.
function HitMath.Direction(away: Vector3, swing: Vector3?): Vector3
	local a = Vector3.new(away.X, 0, away.Z)
	a = if a.Magnitude > 0.01 then a.Unit else Vector3.new(0, 0, -1)
	if not swing then
		return a
	end
	local s = Vector3.new(swing.X, 0, swing.Z)
	if s.Magnitude < 2 then
		return a -- (straight up or down, or barely moving: no direction to go by)
	end
	s = s.Unit
	local back = s:Dot(a)
	if back < 0 then
		s -= a * back -- (drop the part that would pull the victim in)
		if s.Magnitude < 0.05 then
			return a
		end
		s = s.Unit
	end
	local d = a:Lerp(s, math.clamp(Config.KnockbackSwing, 0, 1))
	return if d.Magnitude > 0.01 then d.Unit else a
end

return HitMath

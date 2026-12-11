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

return HitMath

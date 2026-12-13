--!strict
-- Injuries: every hit also hurts the part of the body it lands on, and a hurt part works worse.
--   * a hurt arm's muscles are weaker (it swings slower and holds a pose less firmly) and its
--     punches do less damage
--   * a hurt leg's muscles are weaker, its kicks do less damage, and the legs walk slower and
--     can't push the body around as hard (it gets shoved and dragged more easily)
--   * a hurt body (torso) gets its stamina back slower
--   * a hurt head comes round slower (consciousness comes back slower)
-- Hurt stays hurt until the fighter respawns, like health. Health itself is never shown: it is
-- the fighter's overall state in the background, and a hit that takes the last of it kills the
-- fighter wherever it lands (server/CombatService.luau).
--
-- The server keeps each fighter's injuries and publishes them as attributes on its model
-- ("InjuryLeftArm" etc., 0 unhurt .. 1 as hurt as it gets) for the machine that simulates the
-- body and for the HUD's body icon, which colours each part by how hurt it is.

local Config = require(script.Parent.Config)

local Injury = {}

export type State = { [string]: number }

Injury.Regions = { "Head", "Torso", "LeftArm", "RightArm", "LeftLeg", "RightLeg" }
Injury.Limbs = { "LeftArm", "RightArm", "LeftLeg", "RightLeg" }

function Injury.New(): State
	local s: State = {}
	for _, r in Injury.Regions do
		s[r] = 0
	end
	return s
end

-- The region a body part belongs to (nil for no part: throws, falls).
function Injury.Region(partName: string?): string?
	if not partName then
		return nil
	elseif partName == "Head" then
		return "Head"
	elseif string.find(partName, "Torso", 1, true) or partName == "HumanoidRootPart" then
		return "Torso"
	end
	local side = if string.sub(partName, 1, 4) == "Left" then "Left" elseif string.sub(partName, 1, 5) == "Right" then "Right" else nil
	if not side then
		return nil
	elseif string.find(partName, "Arm", 1, true) or string.find(partName, "Hand", 1, true) then
		return side .. "Arm"
	elseif string.find(partName, "Leg", 1, true) or string.find(partName, "Foot", 1, true) then
		return side .. "Leg"
	end
	return nil
end

-- Damage that leaves a region as hurt as it gets.
local function toughness(region: string): number
	local I = Config.Injury
	if region == "Head" then
		return I.Head
	elseif region == "Torso" then
		return I.Torso
	elseif string.find(region, "Arm", 1, true) then
		return I.Arm
	end
	return I.Leg
end

-- A hit of `damage` on `partName`: hurts its region. Returns the region (nil if none).
function Injury.Add(state: State, partName: string?, damage: number): string?
	local region = Injury.Region(partName)
	if not region or not (damage > 0) then
		return nil
	end
	state[region] = math.min(1, (state[region] or 0) + damage / math.max(1, toughness(region)))
	return region
end

function Injury.Attribute(region: string): string
	return "Injury" .. region
end

-- A fighter's injuries as its model publishes them.
function Injury.Read(model: Instance): State
	local s: State = {}
	for _, r in Injury.Regions do
		local v = model:GetAttribute("Injury" .. r)
		s[r] = if type(v) == "number" then math.clamp(v, 0, 1) else 0
	end
	return s
end

-- Muscle multiplier for a limb ("LeftArm", "RightLeg", ...).
function Injury.Tone(state: State, limb: string): number
	local level = state[limb] or 0
	local weak = if string.find(limb, "Arm", 1, true) then Config.Injury.ArmWeak else Config.Injury.LegWeak
	return 1 - math.clamp(weak, 0, 0.95) * level
end

-- What striking with a hurt limb leaves of the hit's damage. `striker` is a move's hand or
-- striker ("Left", "Right", "Kick", "Head", "Torso").
function Injury.StrikeScale(state: State, striker: string?): number
	local I = Config.Injury
	if striker == "Left" or striker == "Right" then
		return 1 - math.clamp(I.ArmDamage, 0, 0.95) * (state[striker .. "Arm"] or 0)
	elseif striker == "Kick" then
		return 1 - math.clamp(I.LegDamage, 0, 0.95) * (state.RightLeg or 0) -- (kicks land with the right shin)
	end
	return 1
end

-- What striking with a body part (any: a knee, a shoulder, a fist) leaves of the hit's damage:
-- a hurt arm or leg hits softer.
function Injury.StrikeWith(state: State, partName: string): number
	local region = Injury.Region(partName)
	local I = Config.Injury
	if not region then
		return 1
	elseif string.find(region, "Arm", 1, true) then
		return 1 - math.clamp(I.ArmDamage, 0, 0.95) * (state[region] or 0)
	elseif string.find(region, "Leg", 1, true) then
		return 1 - math.clamp(I.LegDamage, 0, 0.95) * (state[region] or 0)
	end
	return 1
end

-- The worse leg sets the pace.
local function worseLeg(state: State): number
	return math.max(state.LeftLeg or 0, state.RightLeg or 0)
end

-- Walking speed multiplier.
function Injury.WalkScale(state: State): number
	return 1 - math.clamp(Config.Injury.LegSlow, 0, 0.9) * worseLeg(state)
end

-- How hard the legs can still push the body around (multiplies Balance's drive acceleration).
function Injury.Drive(state: State): number
	return 1 - math.clamp(Config.Injury.LegDrive, 0, 0.9) * worseLeg(state)
end

-- Stamina regeneration multiplier.
function Injury.StaminaRegen(state: State): number
	return 1 - math.clamp(Config.Injury.TorsoTire, 0, 0.95) * (state.Torso or 0)
end

-- Consciousness regeneration multiplier.
function Injury.Recovery(state: State): number
	return 1 - math.clamp(Config.Injury.HeadDaze, 0, 0.95) * (state.Head or 0)
end

return Injury

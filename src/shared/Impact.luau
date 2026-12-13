--!strict
-- Body impacts: any part of a fighter's body that runs into another fighter's body fast enough
-- hurts it, not only the fist or foot a move strikes with: a knee or a shin in a flying flip, a
-- headbutt, a shoulder, a body coming down on someone. Whoever simulates the striking body scans
-- it every frame (client/FighterController for your own, server/BotService for bots); the server
-- checks each claim and applies it (CombatService.ApplyImpact).
--
-- Damage comes from the speed like any hit (shared/HitMath): the striking part's speed relative
-- to the part it runs into, x the struck part's multiplier (Config.PartMultipliers) x the striking
-- part's (Config.ImpactStrikers: a shin hits like a kick, a shoulder much softer). Only the faster
-- of the two parts strikes (running into someone hurts them, being run into doesn't hurt them),
-- a slow contact is only a bump (Config.ImpactMinSpeed), and one fighter's impacts on another come
-- at most every Config.ImpactCooldown seconds.

local Workspace = game:GetService("Workspace")

local Config = require(script.Parent.Config)

local Impact = {}

-- every part that can strike (there are no separate hands or feet: the forearm ends in the fist,
-- the shin in the foot)
Impact.Parts = {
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

export type Contact = {
	victim: Model,
	part: BasePart, -- the struck part
	striker: BasePart, -- ours
	rel: Vector3, -- the striker's velocity against the struck part, at the contact
	speed: number,
}

local KINDS = { "UpperArm", "LowerArm", "UpperLeg", "LowerLeg" }

-- What kind of striking part this is: "Head", "Torso", "UpperArm", "LowerArm", "UpperLeg",
-- "LowerLeg"; nil for anything else.
function Impact.Kind(partName: string): string?
	if partName == "Head" then
		return "Head"
	elseif partName == "UpperTorso" or partName == "LowerTorso" then
		return "Torso"
	end
	local side = if string.sub(partName, 1, 4) == "Left" then 4 elseif string.sub(partName, 1, 5) == "Right" then 5 else nil
	if not side then
		return nil
	end
	local rest = string.sub(partName, side + 1)
	for _, k in KINDS do
		if rest == k then
			return k
		end
	end
	return nil
end

-- What hits with this part are worth (x the struck part's multiplier); 0 for parts that don't strike.
function Impact.StrikerScale(partName: string): number
	local kind = Impact.Kind(partName)
	local v = if kind then (Config.ImpactStrikers :: any)[kind] else nil
	return if type(v) == "number" then math.max(0, v) else 0
end

-- The kill feed's name for a hit with this part.
function Impact.Name(partName: string, airborne: boolean): string
	local kind = Impact.Kind(partName)
	local name = if kind == "Head"
		then "Headbutt"
		elseif kind == "Torso" then "Body Slam"
		elseif kind == "UpperArm" then "Shoulder"
		elseif kind == "LowerArm" then "Forearm"
		elseif kind == "UpperLeg" then "Knee"
		else "Kick"
	return if airborne then "Flying " .. name else name
end

-- Damage for a body slammed into a wall at `speed` studs/s (into the surface); 0 below
-- Config.SlamMinSpeed (server/SlamService).
function Impact.SlamDamage(speed: number): number
	if speed < Config.SlamMinSpeed then
		return 0
	end
	return math.min(Config.MaxSlamDamage, Config.SlamDamage + (speed - Config.SlamMinSpeed) * Config.SlamDamagePerSpeed)
end

-- Damage a launched body takes slamming down onto the floor at `speed` studs/s (downward).
-- `held`: its holder drove it down (it hurts from Config.HeldSlamMinSpeed).
function Impact.FloorSlamDamage(speed: number, held: boolean?): number
	local min = if held then Config.HeldSlamMinSpeed else Config.FloorSlamMinSpeed
	if speed < min then
		return 0
	end
	return math.min(Config.MaxFloorSlamDamage, Config.FloorSlamDamage + (speed - min) * Config.FloorSlamDamagePerSpeed)
end

-- Damage a prop takes from a hit at `speed` studs/s (relative); `body`: a whole body slammed into
-- it rather than a fist or a foot.
function Impact.PropDamage(speed: number, body: boolean): number
	if speed < Config.PropMinSpeed then
		return 0
	end
	return speed * Config.PropDamagePerSpeed * (if body then Config.PropBodyScale else 1)
end

-- The point of `s` nearest `p`'s centre (where the two meet, near enough).
local function nearestPoint(s: BasePart, p: BasePart): Vector3
	local lp = s.CFrame:PointToObjectSpace(p.Position)
	local h = s.Size / 2
	return s.CFrame:PointToWorldSpace(Vector3.new(math.clamp(lp.X, -h.X, h.X), math.clamp(lp.Y, -h.Y, h.Y), math.clamp(lp.Z, -h.Z, h.Z)))
end

-- The parts of `model` running into other fighters' bodies at Config.ImpactMinSpeed or more:
-- the fastest contact per fighter. `exclude`: our parts with hit checks of their own (a move's
-- striking limb, held fists). `skip(m)`: fighters to leave alone (cooling down, held, ...).
function Impact.Scan(model: Model, overlap: OverlapParams, exclude: { [string]: boolean }?, skip: ((Model) -> boolean)?): { Contact }
	local min = Config.ImpactMinSpeed
	local best: { [Model]: Contact } = {}
	for _, name in Impact.Parts do
		if exclude and exclude[name] then
			continue
		end
		local s = model:FindFirstChild(name)
		if not (s and s:IsA("BasePart")) then
			continue
		end
		-- (quick out: the part isn't moving fast enough anywhere along it)
		if s.AssemblyLinearVelocity.Magnitude + s.AssemblyAngularVelocity.Magnitude * s.Size.Magnitude * 0.5 < min then
			continue
		end
		for _, p in Workspace:GetPartBoundsInBox(s.CFrame, s.Size + Vector3.new(0.4, 0.4, 0.4), overlap) do
			local m = p:FindFirstAncestorOfClass("Model")
			if not m or m == model or not m:GetAttribute("KD_Fighter") or not Config.PartMultipliers[p.Name] then
				continue
			end
			if skip and skip(m) then
				continue
			end
			local point = nearestPoint(s, p)
			local mine = s:GetVelocityAtPosition(point)
			local theirs = p:GetVelocityAtPosition(point)
			local rel = mine - theirs
			local speed = rel.Magnitude
			if speed < min or mine.Magnitude < theirs.Magnitude then
				continue -- (a bump, or they ran into us: theirs is the hit, if anyone's)
			end
			local toward = p.Position - point
			if toward.Magnitude > 0.05 and rel:Dot(toward) <= 0 then
				continue -- (sliding off or pulling away)
			end
			local c = best[m]
			if not c or speed > c.speed then
				best[m] = { victim = m, part = p, striker = s, rel = rel, speed = speed }
			end
		end
	end
	local out: { Contact } = {}
	for _, c in best do
		table.insert(out, c)
	end
	return out
end

return Impact

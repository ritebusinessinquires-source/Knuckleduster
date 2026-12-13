--!strict
-- Live physics tuning for the admin menu (client/AdminPanel, server/AdminService): which Config
-- values can be changed while a server runs, their ranges, and how a change is applied.
--
-- The server owns the values. An admin's change goes to the server, which applies it to its own
-- Config and publishes it as an attribute of ReplicatedStorage.KD_Tuning (only values that differ
-- from the defaults are there); every client applies them from there. Every machine reads Config
-- live, so a change takes effect at once for the bodies it simulates (each player's own client,
-- the server for bots). Nothing is saved: a new server starts from Config.luau's numbers.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Config = require(script.Parent.Config)

local Tuning = {}

Tuning.FolderName = "KD_Tuning"

export type Knob = {
	id: string, -- attribute name: the Config path with "_" for "."
	path: string, -- Config path ("Balance.UprightTorque"), or "Gravity" for Workspace.Gravity
	label: string,
	section: string,
	min: number,
	max: number,
	step: number,
}

local knobs: { Knob } = {}
local byId: { [string]: Knob } = {}

local function knob(section: string, path: string, label: string, min: number, max: number, step: number)
	local id = (string.gsub(path, "%.", "_"))
	local k: Knob = { id = id, path = path, label = label, section = section, min = min, max = max, step = step }
	table.insert(knobs, k)
	byId[id] = k
end

-- Muscles: what moves the limbs toward their poses
knob("Muscles", "MuscleStrength", "Strength (all muscles)", 0.2, 10, 0.1)
knob("Muscles", "MuscleSpeed", "Speed (all muscles)", 0.2, 5, 0.05)
knob("Muscles", "MuscleArms", "Arm strength", 0.1, 5, 0.05)
knob("Muscles", "ArmSpeed", "Arm speed", 0.2, 4, 0.05)
knob("Muscles", "MuscleLegs", "Leg strength", 0.1, 5, 0.05)
knob("Muscles", "MuscleTorso", "Waist and neck strength", 0.1, 5, 0.05)
knob("Muscles", "DazedStrength", "Strength left when almost knocked out", 0, 1, 0.01)
-- Hits
knob("Hits", "HitReact", "Struck limb snaps away", 0, 5, 0.05)
knob("Hits", "HitLooseFactor", "Strength right after being hit", 0, 1, 0.01)
knob("Hits", "HitLooseTime", "Looseness after a hit (s)", 0, 2, 0.01)
knob("Hits", "KnockbackPerDamage", "Knockback per damage", 0, 5, 0.05)
knob("Hits", "MaxKnockback", "Most knockback one hit can do (studs/s)", 10, 300, 5)
knob("Hits", "KnockbackSwing", "Knockback follows the fist's swing (share)", 0, 1, 0.05)
knob("Hits", "KnockdownFling", "Knockdown fling", 0, 5, 0.05)
knob("Hits", "KnockdownLift", "Knockdown lift (studs/s)", 0, 60, 0.5)
knob("Hits", "FullPowerSpeed", "Full-power hit speed (studs/s)", 15, 150, 1)
knob("Hits", "FullPowerDamage", "Full-power hit damage (x part: head 1.6)", 5, 400, 5)
knob("Hits", "PowerCurve", "Damage grows with speed to the power", 1, 4, 0.1)
knob("Hits", "MaxHitDamage", "Most damage one hit can do", 5, 400, 5)
knob("Hits", "HandDamageScale", "Held-hand damage (vs moves)", 0.1, 2, 0.05)
knob("Hits", "MinContactSpeed", "Slowest move hit (studs/s)", 0, 40, 0.5)
knob("Hits", "HandMinSpeed", "Slowest held-hand hit (studs/s)", 0, 60, 0.5)
knob("Hits", "KnockdownHit", "Hit that knocks you down at once (damage)", 1, 300, 1)
knob("Hits", "KnockoutHit", "Hit that leaves you unconscious (damage)", 1, 300, 1)
knob("Hits", "RespawnTime", "Knocked out or dead: seconds before you respawn", 1, 15, 0.5)
knob("Hits", "MaxHealth", "Health, hidden (applies at once; refills on respawning)", 10, 500, 5)
-- Punches: weight behind them
knob("Punches", "PunchHipTurn", "Hips turn into the punch (deg)", 0, 60, 1)
knob("Punches", "PunchChestTurn", "Chest twists into the punch (deg)", 0, 60, 1)
knob("Punches", "PunchLean", "Lean into the punch (deg)", 0, 30, 0.5)
knob("Punches", "KickLean", "Lean back from a kick (deg at hip height)", 0, 30, 0.5)
knob("Punches", "PunchCoil", "Wind-up coil (of the turn)", 0, 1, 0.05)
knob("Punches", "PunchStep", "Step into the punch (studs/s)", 0, 30, 0.5)
-- Ragdoll
knob("Ragdoll", "LimpTorque", "Muscle left when knocked down", 0, 0.5, 0.005)
knob("Ragdoll", "BodyFriction", "Body friction", 0, 2, 0.01)
knob("Ragdoll", "FootFriction", "Foot friction", 0, 2, 0.01)
-- Balance: what holds the body up, and when it gives
knob("Balance", "Balance.UprightTorque", "Hip upright torque", 0, 4, 0.05)
knob("Balance", "Balance.ChestTorque", "Chest upright torque", 0, 4, 0.05)
knob("Balance", "Balance.GetUpRise", "Getting up: fastest rise (studs/s)", 2, 30, 0.5)
knob("Balance", "Balance.UprightSpeed", "Upright speed", 2, 60, 0.5)
knob("Balance", "Balance.LiftGain", "Lift stiffness", 20, 500, 5)
knob("Balance", "Balance.StandHeight", "Stand height (of straight legs)", 0.75, 1.02, 0.005)
knob("Balance", "Balance.CentreGain", "Pull hips back over feet", 0, 50, 0.5)
knob("Balance", "Balance.FallRadius", "Fall radius (studs)", 0.1, 4, 0.05)
knob("Balance", "Balance.FallFade", "Fall fade (studs)", 0.1, 4, 0.05)
knob("Balance", "Balance.FallTilt", "Chest tilt where support fades (deg)", 5, 85, 1)
knob("Balance", "Balance.FallTiltLimit", "Chest tilt where support is gone (deg)", 10, 90, 1)
knob("Balance", "Balance.Grace", "Can't fall after getting up (s)", 0, 4, 0.05)
-- Stepping
knob("Stepping", "Balance.CaptureTime", "Look-ahead for steps (s)", 0, 0.5, 0.01)
knob("Stepping", "Balance.StepError", "Off-balance before a step (studs)", 0.05, 1.5, 0.01)
knob("Stepping", "Balance.FootDrift", "Foot drift before it steps back (studs)", 0.1, 2, 0.05)
knob("Stepping", "Balance.StepTime", "Step time standing (s)", 0.08, 0.8, 0.01)
knob("Stepping", "Balance.MinStepTime", "Quickest step (s)", 0.05, 0.6, 0.01)
knob("Stepping", "Balance.MaxStep", "Longest step (studs)", 0.5, 5, 0.05)
knob("Stepping", "Balance.StepLift", "Foot lift (studs)", 0, 1.5, 0.05)
knob("Stepping", "Balance.StanceWidth", "Stance width (studs)", 0, 1, 0.01)
knob("Stepping", "Balance.Stagger", "Lead foot forward (studs)", -0.5, 1, 0.01)
knob("Stepping", "Balance.CrouchHeight", "Crouched hip height (share of standing)", 0.55, 0.95, 0.01)
knob("Stepping", "Balance.CrouchLean", "Crouched forward lean (deg)", 0, 40, 1)
knob("Movement", "CrouchSpeed", "Crouched walking speed (share)", 0.1, 1, 0.05)
-- Movement
knob("Movement", "Balance.WalkScale", "Walk speed", 0.2, 1.5, 0.05)
knob("Movement", "Balance.DriveGain", "How hard the body chases walk speed", 1, 30, 0.5)
knob("Movement", "Balance.DriveAccel", "Most acceleration (studs/s²)", 10, 300, 5)
knob("Movement", "RunSpeedMult", "Run speed (Shift)", 1, 2.2, 0.05)
knob("Movement", "TurnRate", "Turn speed (deg/s)", 30, 900, 10)
-- Jump flip (Space)
knob("Jump", "JumpVelocity", "Jump speed (studs/s up)", 0, 120, 1)
knob("Jump", "FlipSpeed", "Flip spin speed at the start (deg/s)", 0, 1440, 10)
knob("Jump", "FlipDoubleTime", "Flip speeds up: seconds to double", 0.05, 2, 0.01)
knob("Jump", "FlipMaxSpeed", "Fastest flip spin (deg/s)", 0, 2880, 10)
knob("Jump", "FlipKneeBend", "Knee bend in the air (deg)", 0, 90, 1)
knob("Jump", "FlipLegSpread", "Legs swing apart with the spin (deg)", 0, 110, 1)
knob("Jump", "AirLegTone", "Leg muscles in the air (low = loose hinges)", 0.05, 1.5, 0.05)
knob("Jump", "AirKickPush", "Jump kick forward throw (studs/s)", 0, 40, 1)
knob("Jump", "Balance.AirTorque", "Spin torque", 0, 6, 0.05)
knob("Jump", "Balance.AirSpeed", "Spin responsiveness", 2, 100, 1)
knob("Jump", "Balance.LandGrace", "Can't fall after a clean landing (s)", 0, 2, 0.05)
knob("Jump", "Balance.LandLift", "Landing cushion (x gravity)", 1, 12, 0.1)
-- Hands
knob("Hands", "HandSensitivity", "Mouse hand sensitivity", 0.0005, 0.015, 0.0001)
knob("Hands", "HandRange", "Hand reach", 0.5, 2, 0.05)
knob("Hands", "HandAnchorTravel", "Held fist leaves where it started over (mouse travel)", 0.05, 3, 0.05)
knob("Hands", "HandMaxHeight", "Highest fist (studs above the head)", -1.5, 2, 0.05)
knob("Hands", "ElbowSwing", "Elbow follows the mouse swing", 0, 3, 0.05)
knob("Hands", "ElbowSwingSpeed", "Mouse speed for the full elbow turn", 0.5, 15, 0.1)
-- Grabs
knob("Grabs", "GripReachTime", "A grab press reaches for (s)", 0.2, 5, 0.1)
knob("Grabs", "GripPull", "One-hand assist (studs/s², never lifts a body on its feet)", 0, 400, 1)
knob("Grabs", "GripTwoHands", "Both hands pull x", 1, 4, 0.05)
knob("Grabs", "GripLift", "Both hands lift (x body weight)", 0, 4, 0.05)
knob("Grabs", "GripHeldWeight", "Held limp body's weight (share)", 0, 1, 0.05)
knob("Grabs", "GripHoldForce", "Joint strength, fist to hold (studs/s² x mass)", 50, 2000, 10)
knob("Grabs", "GripHoldSpeed", "Joint closes a gap at most (studs/s)", 2, 100, 1)
knob("Grabs", "GripJoinDelay", "Joint waits after the handover (s)", 0, 1, 0.05)
knob("Grabs", "GripResponsiveness", "How hard the assist moves the held body", 5, 200, 1)
knob("Grabs", "GripLead", "Aim ahead of a fist over the network (s)", 0, 0.5, 0.01)
knob("Grabs", "GripHeldDrive", "Held by one hand: drive left (share)", 0, 1, 0.05)
knob("Grabs", "GripHeldDrive2", "Held by both hands: drive left (share)", 0, 1, 0.05)
knob("Grabs", "GripArmTone", "Held arm's muscle strength (share)", 0.05, 1, 0.05)
knob("Grabs", "GripArmDamage", "Held arm's hit damage (share)", 0, 1, 0.05)
knob("Grabs", "GripSlip", "Torn this far from the hold, a hand slips off (studs)", 1, 30, 0.5)
knob("Grabs", "GripSlipTime", "...after this long (s)", 0.1, 5, 0.1)
knob("Grabs", "GripKnockOff", "Hit on a holding arm that knocks it off (damage)", 0, 100, 1)
knob("Grabs", "GripDrain", "Holding stamina per second per hand", 0, 30, 0.5)
knob("Grabs", "GripLimpLift", "One hand lifts a limp body (x body weight)", 0, 2, 0.05)
knob("Grabs", "GripLiftOff", "Lifted this far off your feet: you go limp (studs)", 0.1, 3, 0.05)
knob("Grabs", "GripLetGoDown", "Held while down: can get up this long after release (s)", 0, 3, 0.05)
-- Impacts: any body part running into someone hurts (shared/Impact.luau)
knob("Impacts", "ImpactMinSpeed", "Slowest contact that hurts (studs/s)", 5, 80, 1)
knob("Impacts", "ImpactDownedSpeed", "...against a body on the floor (studs/s)", 5, 120, 1)
knob("Impacts", "ImpactCooldown", "Seconds between impacts on the same fighter", 0.05, 2, 0.05)
knob("Impacts", "ImpactStrikers.Head", "Headbutt power (x part)", 0, 2, 0.05)
knob("Impacts", "ImpactStrikers.Torso", "Body slam power (x part)", 0, 2, 0.05)
knob("Impacts", "ImpactStrikers.UpperArm", "Shoulder / elbow power (x part)", 0, 2, 0.05)
knob("Impacts", "ImpactStrikers.LowerArm", "Forearm / fist power outside moves (x part)", 0, 2, 0.05)
knob("Impacts", "ImpactStrikers.UpperLeg", "Knee power (x part)", 0, 2, 0.05)
knob("Impacts", "ImpactStrikers.LowerLeg", "Shin / foot power (x part)", 0, 2, 0.05)
-- Slams and props (server/SlamService, server/PropService)
knob("Slams", "SlamMinSpeed", "Slowest slam into a wall that hurts (studs/s)", 10, 120, 1)
knob("Slams", "SlamDamage", "Slam damage at that speed", 0, 60, 1)
knob("Slams", "SlamDamagePerSpeed", "...plus per stud/s faster", 0, 4, 0.05)
knob("Slams", "MaxSlamDamage", "Most damage one slam can do", 0, 150, 1)
knob("Slams", "SlamAnySpeed", "Slam into a wall that hurts anyone (studs/s)", 20, 200, 1)
knob("Slams", "FloorSlamMinSpeed", "Slowest slam down onto the floor that hurts (studs/s)", 10, 120, 1)
knob("Slams", "HeldSlamMinSpeed", "...when its holder drives it down (studs/s)", 5, 120, 1)
knob("Slams", "SlamCushionTime", "Landing on a body you just let go of still breaks your fall for (s)", 0, 3, 0.1)
knob("Slams", "FloorSlamDamage", "Floor slam damage at that speed", 0, 60, 1)
knob("Slams", "FloorSlamDamagePerSpeed", "...plus per stud/s faster", 0, 4, 0.05)
knob("Slams", "MaxFloorSlamDamage", "Most damage one floor slam can do", 0, 150, 1)
knob("Slams", "PropSlamScale", "Slam into a prop: share of a wall slam's damage", 0, 2, 0.05)
knob("Slams", "PropMinSpeed", "Slowest hit that hurts a prop (studs/s)", 0, 60, 1)
knob("Slams", "PropDamagePerSpeed", "Prop damage per stud/s of the hit", 0, 5, 0.05)
knob("Slams", "PropBodyScale", "A body slammed into a prop hits it x (vs a fist)", 0.5, 5, 0.05)
knob("Slams", "PropHealth.Crate", "Crate health", 5, 300, 5)
knob("Slams", "PropHealth.Barrel", "Barrel health", 5, 300, 5)
knob("Slams", "PropHealth.Chair", "Chair health", 5, 300, 5)
knob("Slams", "PropHealth.Table", "Table health", 5, 300, 5)
knob("Slams", "PropRespawn", "A broken prop comes back after (s)", 3, 300, 1)
-- Injuries: hurt parts work worse (shared/Injury.luau)
knob("Injuries", "Injury.Arm", "Damage that fully hurts an arm", 10, 400, 5)
knob("Injuries", "Injury.Leg", "Damage that fully hurts a leg", 10, 400, 5)
knob("Injuries", "Injury.Head", "Damage that fully hurts the head", 10, 400, 5)
knob("Injuries", "Injury.Torso", "Damage that fully hurts the body", 10, 400, 5)
knob("Injuries", "Injury.ArmWeak", "Hurt arm: muscle strength lost (share)", 0, 0.95, 0.05)
knob("Injuries", "Injury.ArmDamage", "Hurt arm: punch damage lost (share)", 0, 0.95, 0.05)
knob("Injuries", "Injury.LegWeak", "Hurt leg: muscle strength lost (share)", 0, 0.95, 0.05)
knob("Injuries", "Injury.LegSlow", "Hurt leg: walking speed lost (share)", 0, 0.9, 0.05)
knob("Injuries", "Injury.LegDrive", "Hurt leg: drive lost, shoved easier (share)", 0, 0.9, 0.05)
-- World
knob("World", "Gravity", "Gravity", 20, 400, 1)
-- Clothing (Body.Dress)
knob("Clothing", "ClothWrap", "Clothing: 0 flat pictures, 1 both, 2 wrapped round the body", 0, 2, 1)
knob("Clothing", "ClothFlip", "Wrapped clothing scrambled? Set 1 to flip it", 0, 1, 1)

Tuning.Knobs = knobs

-- The admin menu's categories (its tabs), each a few of the sections above, in order.
Tuning.Categories = {
	{ name = "Combat", sections = { "Hits", "Punches", "Impacts", "Slams" } },
	{ name = "Body", sections = { "Muscles", "Ragdoll", "Injuries" } },
	{ name = "Balance", sections = { "Balance", "Stepping" } },
	{ name = "Moving", sections = { "Movement", "Jump" } },
	{ name = "Hands", sections = { "Hands" } },
	{ name = "Grabs", sections = { "Grabs" } },
	{ name = "World", sections = { "World", "Clothing" } },
} :: { { name: string, sections: { string } } }

local categoryOf: { [string]: string } = {}
for _, c in Tuning.Categories do
	for _, s in c.sections do
		categoryOf[s] = c.name
	end
end

-- The category (tab) a section sits under; sections not listed fall under the last one.
function Tuning.CategoryOf(section: string): string
	return categoryOf[section] or Tuning.Categories[#Tuning.Categories].name
end

local function read(path: string): number
	if path == "Gravity" then
		return Workspace.Gravity
	end
	local a, b = string.match(path, "^(%w+)%.(%w+)$")
	if a and b then
		return (Config :: any)[a][b]
	end
	return (Config :: any)[path]
end

local function write(path: string, v: number)
	if path == "Gravity" then
		Workspace.Gravity = v
		return
	end
	local a, b = string.match(path, "^(%w+)%.(%w+)$")
	if a and b then
		(Config :: any)[a][b] = v
	else
		(Config :: any)[path] = v
	end
end

-- Config's own numbers (taken before anything changes them)
local defaults: { [string]: number } = {}
for _, k in knobs do
	defaults[k.id] = read(k.path)
end

local changed = Instance.new("BindableEvent")
Tuning.Changed = changed.Event -- (id, value) on this machine, after the value is in Config

function Tuning.Knob(id: string): Knob?
	return byId[id]
end

function Tuning.Get(id: string): number
	local k = byId[id]
	return if k then read(k.path) else 0
end

function Tuning.Default(id: string): number
	return defaults[id] or 0
end

function Tuning.IsDefault(id: string): boolean
	local k = byId[id]
	return k == nil or math.abs(read(k.path) - defaults[id]) < 1e-6
end

-- True while any value differs from Config.luau's.
function Tuning.Active(): boolean
	for _, k in knobs do
		if not Tuning.IsDefault(k.id) then
			return true
		end
	end
	return false
end

-- Puts a value into this machine's Config (no checks, no publishing).
function Tuning.Apply(id: string, value: number)
	local k = byId[id]
	if not k then
		return
	end
	write(k.path, value)
	changed:Fire(id, value)
end

local folder: Folder? = nil

-- Server: an admin's change. Clamps it to the knob's range, applies it and publishes it to every
-- client. `value` nil puts the default back. Returns the value used.
function Tuning.Set(id: string, value: number?): number?
	local k = byId[id]
	if not k or not RunService:IsServer() then
		return nil
	end
	local v = if value == nil then defaults[id] else value
	if v ~= v or v == math.huge or v == -math.huge then
		return nil
	end
	if value ~= nil then
		v = math.clamp(v, k.min, k.max)
	end
	Tuning.Apply(id, v)
	if folder then
		folder:SetAttribute(id, if math.abs(v - defaults[id]) < 1e-6 then nil else v)
	end
	return v
end

-- Server: everything back to Config.luau's numbers.
function Tuning.ResetAll()
	for _, k in knobs do
		if not Tuning.IsDefault(k.id) then
			Tuning.Set(k.id, nil)
		end
	end
end

-- Server, once: creates the folder clients follow.
function Tuning.Serve()
	if folder or not RunService:IsServer() then
		return
	end
	local f = Instance.new("Folder")
	f.Name = Tuning.FolderName
	f.Parent = ReplicatedStorage
	folder = f
end

local touched: { [string]: number } = {}

-- Client: marks a value as just changed on this machine (an admin dragging a slider), so the
-- server's echoes of the values sent a moment earlier don't pull it back meanwhile.
function Tuning.Touch(id: string)
	touched[id] = os.clock()
end

-- Client, once: applies the server's values now and whenever they change.
function Tuning.Follow()
	if RunService:IsServer() then
		return
	end
	task.spawn(function()
		local f = ReplicatedStorage:WaitForChild(Tuning.FolderName)
		local function pull(id: string)
			if not byId[id] or os.clock() - (touched[id] or -math.huge) < 0.5 then
				return
			end
			local v = f:GetAttribute(id)
			Tuning.Apply(id, if type(v) == "number" then v else defaults[id])
		end
		for id in f:GetAttributes() do
			pull(id)
		end
		f.AttributeChanged:Connect(pull)
	end)
end

local function fmt(v: number): string
	return string.format("%g", v)
end

-- Every value that differs from Config.luau, as lines of Luau to paste back into Config.
function Tuning.Diff(): string
	local lines = { `-- Knuckledust build {Config.BuildNumber}: tuned values` }
	for _, k in knobs do
		if not Tuning.IsDefault(k.id) then
			local target = if k.path == "Gravity" then "Workspace.Gravity" else `Config.{k.path}`
			table.insert(lines, `{target} = {fmt(read(k.path))} -- was {fmt(defaults[k.id])}`)
		end
	end
	if #lines == 1 then
		table.insert(lines, "-- (everything is at its default)")
	end
	return table.concat(lines, "\n")
end

return Tuning

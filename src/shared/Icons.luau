--!strict
-- Pose icons: a cartoony training dummy frozen mid-move, optionally striking a black see-through
-- silhouette. Every class and pool move has one (move cards, the hotbar, the spin reel).
-- Poses use the same joint conventions as moves (see JointLimits): written for the right side,
-- `L(...)` mirrors onto the left.

local Types = require(script.Parent.Types)

type Pose = Types.Pose

export type Icon = {
	id: string,
	name: string,
	pose: Pose,
	target: ("Stand" | "Down")?, -- silhouette in front of the dummy
	hit: boolean, -- draw an impact burst at the striker
	striker: string?, -- part the burst sits on
	dist: number?, -- dummy -> silhouette distance (studs)
	lean: number?, -- degrees, + = forward
	yaw: number?, -- degrees, + = turn left (right side forward)
	tilt: number?, -- degrees sideways
	raise: number?, -- studs the whole dummy is lifted
}

local Icons = {}

local function V(x: number, y: number?, z: number?): Vector3
	return Vector3.new(x, y or 0, z or 0)
end

local function M(v: Vector3): Vector3
	return Vector3.new(v.X, -v.Y, -v.Z)
end

local GUARD_SH, GUARD_EL = V(50, 0, -10), V(100)
local HIP, KNEE = V(0, 0, 4), V(-8)

-- Builds a full pose. Missing limbs take the guard / standing defaults.
type Spec = { rs: Vector3?, re: Vector3?, ls: Vector3?, le: Vector3?, rh: Vector3?, rk: Vector3?, lh: Vector3?, lk: Vector3? }
local function P(s: Spec): Pose
	return {
		RightShoulder = s.rs or GUARD_SH,
		RightElbow = s.re or GUARD_EL,
		LeftShoulder = s.ls or M(GUARD_SH),
		LeftElbow = s.le or M(GUARD_EL),
		RightHip = s.rh or HIP,
		RightKnee = s.rk or KNEE,
		LeftHip = s.lh or M(HIP),
		LeftKnee = s.lk or KNEE,
	}
end

-- Left-arm helpers take right-side numbers.
local function L(v: Vector3): Vector3
	return M(v)
end

Icons.List = {
	-- punches
	{ id = "Jab", name = "Jab", pose = P({ ls = L(V(92, 0, -6)), le = L(V(5)) }), target = "Stand", hit = true, striker = "LeftLowerArm", lean = 6, yaw = -12 },
	{ id = "Cross", name = "Cross", pose = P({ rs = V(92, 0, -6), re = V(5) }), target = "Stand", hit = true, striker = "RightLowerArm", lean = 8, yaw = 22 },
	{ id = "DoublePunch", name = "Double Punch", pose = P({ rs = V(92, 0, -10), re = V(5), ls = L(V(92, 0, -10)), le = L(V(5)) }), target = "Stand", hit = true, striker = "RightLowerArm", lean = 10 },
	{ id = "Hook", name = "Hook", pose = P({ rs = V(0, 60, 85), re = V(90) }), target = "Stand", hit = true, striker = "RightLowerArm", dist = 2.6, yaw = 30, lean = 6 },
	{ id = "LeadHook", name = "Lead Hook", pose = P({ ls = L(V(0, 60, 85)), le = L(V(90)) }), target = "Stand", hit = true, striker = "LeftLowerArm", dist = 2.6, yaw = -30, lean = 6 },
	{ id = "Uppercut", name = "Uppercut", pose = P({ rs = V(115, 0, -15), re = V(100), rk = V(-25), lk = V(-25) }), target = "Stand", hit = true, striker = "RightLowerArm", dist = 2.3, yaw = 15 },
	{ id = "Overhand", name = "Overhand", pose = P({ rs = V(150, 0, 20), re = V(40) }), target = "Stand", hit = true, striker = "RightLowerArm", dist = 2.6, lean = 22, yaw = 18 },
	{ id = "Haymaker", name = "Haymaker", pose = P({ rs = V(30, 80, 95), re = V(35), ls = L(V(20, 0, -40)), le = L(V(60)) }), target = "Stand", hit = true, striker = "RightLowerArm", dist = 2.8, yaw = 35, lean = 12 },
	{ id = "Windup", name = "Wind Up", pose = P({ rs = V(-40, 0, 45), re = V(120), ls = L(V(70, 0, -10)), le = L(V(40)) }), hit = false, yaw = -30, lean = -5 },
	{ id = "Backfist", name = "Backfist", pose = P({ rs = V(0, 0, 88), re = V(10) }), target = "Stand", hit = true, striker = "RightLowerArm", dist = 3.2, yaw = 90 },
	{ id = "PalmStrike", name = "Palm Strike", pose = P({ rs = V(95, 0, -4), re = V(0) }), target = "Stand", hit = true, striker = "RightLowerArm", lean = 14, yaw = 15 },
	{ id = "DoublePalm", name = "Double Palm", pose = P({ rs = V(92, 0, -14), re = V(5), ls = L(V(92, 0, -14)), le = L(V(5)) }), target = "Stand", hit = true, striker = "LeftLowerArm", lean = 14 },
	{ id = "ElbowStrike", name = "Elbow Strike", pose = P({ rs = V(80, 60, 40), re = V(150) }), target = "Stand", hit = true, striker = "RightLowerArm", dist = 2.2, yaw = 30, lean = 8 },
	{ id = "HammerFist", name = "Hammer Fist", pose = P({ rs = V(170, 0, 10), re = V(30) }), target = "Stand", hit = true, striker = "RightLowerArm", dist = 2.3, lean = 15 },
	{ id = "ForearmSmash", name = "Forearm Smash", pose = P({ rs = V(90, 40, 0), re = V(90) }), target = "Stand", hit = true, striker = "RightLowerArm", dist = 2.3, lean = 16, yaw = 20 },
	{ id = "Clothesline", name = "Clothesline", pose = P({ rs = V(0, 0, 90), re = V(0) }), target = "Stand", hit = true, striker = "RightLowerArm", dist = 2.4, yaw = 40, lean = 6 },
	-- kicks
	{ id = "FrontKick", name = "Front Kick", pose = P({ rh = V(85, 0, 5), rk = V(-5) }), target = "Stand", hit = true, striker = "RightLowerLeg", dist = 3.4, lean = -10 },
	{ id = "PushKick", name = "Push Kick", pose = P({ rh = V(95, 0, 5), rk = V(-10) }), target = "Stand", hit = true, striker = "RightLowerLeg", dist = 3.7, lean = -22 },
	{ id = "Roundhouse", name = "Roundhouse", pose = P({ rh = V(30, 0, 85), rk = V(-15) }), target = "Stand", hit = true, striker = "RightLowerLeg", dist = 3.6, yaw = 80, tilt = -10 },
	{ id = "HighKick", name = "High Kick", pose = P({ rh = V(122, 0, 10), rk = V(-5) }), target = "Stand", hit = true, striker = "RightLowerLeg", dist = 3.3, lean = -28 },
	{ id = "LowKick", name = "Low Kick", pose = P({ rh = V(35, 0, 45), rk = V(-10) }), target = "Stand", hit = true, striker = "RightLowerLeg", dist = 2.6, yaw = 40 },
	{ id = "Knee", name = "Knee", pose = P({ rs = V(80, 0, -30), re = V(90), ls = L(V(80, 0, -30)), le = L(V(90)), rh = V(110, 0, 5), rk = V(-140) }), target = "Stand", hit = true, striker = "RightLowerLeg", dist = 2.1, lean = 8 },
	{ id = "Stomp", name = "Stomp", pose = P({ rh = V(40, 0, 5), rk = V(-30) }), target = "Down", hit = true, striker = "RightLowerLeg", dist = 2.4, lean = 12, raise = 0.4 },
	{ id = "Dropkick", name = "Dropkick", pose = P({ rh = V(90, 0, 5), rk = V(-5), lh = M(V(90, 0, 5)), lk = V(-5), rs = V(40, 0, 60), re = V(20), ls = L(V(40, 0, 60)), le = L(V(20)) }), target = "Stand", hit = true, striker = "RightLowerLeg", dist = 3.6, lean = -65, raise = 1.2 },
	{ id = "SideKick", name = "Side Kick", pose = P({ rh = V(10, 0, 88), rk = V(-5), ls = L(V(40, 0, -30)), le = L(V(90)) }), target = "Stand", hit = true, striker = "RightLowerLeg", dist = 3.6, yaw = 90, tilt = -25 },
	-- low and movement
	{ id = "Slide", name = "Slide", pose = P({ rh = V(80, 0, 5), rk = V(-5), lh = M(V(10, 0, 5)), lk = V(-110), rs = V(-20, 0, 40), re = V(20), ls = L(V(60, 0, 10)), le = L(V(40)) }), target = "Stand", hit = true, striker = "RightLowerLeg", dist = 2.8, lean = -55, raise = -1.6 },
	{ id = "Sweep", name = "Leg Sweep", pose = P({ rh = V(10, 0, 80), rk = V(-5), lh = M(V(60, 0, 5)), lk = V(-120), rs = V(30, 0, 50), re = V(30), ls = L(V(80, 0, -10)), le = L(V(60)) }), target = "Stand", hit = true, striker = "RightLowerLeg", dist = 2.8, yaw = 60, raise = -1.4, lean = 15 },
	{ id = "Spear", name = "Spear", pose = P({ rs = V(70, 0, 10), re = V(40), ls = L(V(70, 0, 10)), le = L(V(40)), rh = V(60, 0, 5), rk = V(-70), lh = M(V(-30, 0, 5)), lk = V(-20) }), target = "Stand", hit = true, striker = "UpperTorso", dist = 2.2, lean = 55, raise = -0.8 },
	-- body
	{ id = "Headbutt", name = "Headbutt", pose = P({ rs = V(60, 0, -20), re = V(100), ls = L(V(60, 0, -20)), le = L(V(100)) }), target = "Stand", hit = true, striker = "Head", dist = 2.3, lean = 35 },
	{ id = "ShoulderCharge", name = "Shoulder Charge", pose = P({ rs = V(20, 0, 10), re = V(70), rh = V(30, 0, 5), rk = V(-30), lh = M(V(-25, 0, 5)) }), target = "Stand", hit = true, striker = "RightUpperArm", dist = 2.6, yaw = 70, lean = 25 },
	{ id = "CollarTie", name = "Collar Tie", pose = P({ rs = V(95, 0, -25), re = V(40), ls = L(V(95, 0, -25)), le = L(V(40)) }), target = "Stand", hit = false, dist = 2.0, lean = 10 },
	-- defense and taunts
	{ id = "Guard", name = "Guard", pose = P({ rs = V(70, 0, -25), re = V(135), ls = L(V(70, 0, -25)), le = L(V(135)) }), hit = false },
	{ id = "Slip", name = "Slip", pose = P({ rk = V(-30), lk = V(-30) }), target = "Stand", hit = false, dist = 3.0, lean = 12, tilt = 22 },
	{ id = "Flex", name = "Flex", pose = P({ rs = V(-10, 0, 85), re = V(125), ls = L(V(-10, 0, 85)), le = L(V(125)) }), hit = false },
	{ id = "Bow", name = "Bow", pose = P({ rs = V(10, 0, 4), re = V(5), ls = L(V(10, 0, 4)), le = L(V(5)) }), hit = false, lean = 45 },
	{ id = "Shrug", name = "Shrug", pose = P({ rs = V(10, 0, 40), re = V(95), ls = L(V(10, 0, 40)), le = L(V(95)) }), hit = false },
	{ id = "ComeHere", name = "Come Here", pose = P({ rs = V(80, 0, -10), re = V(100), ls = L(V(0, 0, 4)), le = L(V(5)) }), target = "Stand", hit = false, dist = 4 },
	{ id = "Point", name = "Point", pose = P({ rs = V(92, 0, 8), re = V(0), ls = L(V(0, 0, 4)), le = L(V(5)) }), target = "Stand", hit = false, dist = 4, yaw = 15 },
} :: { Icon }

Icons.ById = {} :: { [string]: Icon }
for _, icon in Icons.List do
	Icons.ById[icon.id] = icon
end

Icons.Default = "Jab"

-- Fallback icon for a move without one, from its striking limb.
function Icons.For(move: Types.Move?): string
	if move and move.icon and Icons.ById[move.icon] then
		return move.icon
	end
	if move and move.striker == "Head" then
		return "Headbutt"
	elseif move and move.striker == "Torso" then
		return "ShoulderCharge"
	elseif move and move.hand == "Kick" then
		return "FrontKick"
	elseif move and move.hand == "Left" then
		return "Jab"
	end
	return "Cross"
end

return Icons

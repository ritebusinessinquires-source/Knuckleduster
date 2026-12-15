
local shim = loadmodule("tests/shim.luau", setmetatable({}, { __index = _G }))("src/shared")
local Vector2 = shim.Vector2
local Vector3 = shim.Vector3
local Styles = shim.require("Styles")
local MoveValidator = shim.require("MoveValidator")
local MoveMath = shim.require("MoveMath")
local MoveCodec = shim.require("MoveCodec")
local Config = shim.require("Config")
local Icons = shim.require("Icons")

local failures = 0
local maxBudget = 0
for _, style in Styles.List do
	local count = 0
	for binding, id in style.bindings do
		assert(style.moves[id], "binding " .. binding .. " -> missing move " .. id)
	end
	for id, move in style.moves do
		count += 1
		local raw = MoveCodec.Decode(MoveCodec.Encode(move))
		local ok, why, stats = MoveValidator.Validate(raw)
		local s = stats or MoveMath.Analyze(move)
		print(string.format("%-24s speed %6.1f reach %4.2f active %4.2f budget %6.2f stam %5.1f %s", id, s.peakSpeed, s.reach, s.activeTime, s.budget, s.staminaCost, ok and "OK" or ("FAIL: " .. tostring(why))))
		if not ok then failures += 1 end
		if s.budget > maxBudget then maxBudget = s.budget end
	end
	assert(count >= 6 and count <= 10, style.id .. " should have 6 to 10 moves")
	for _, binding in Styles.Bindings do
		assert(style.bindings[binding], style.id .. " is missing binding " .. binding)
	end
	for id, move in style.moves do
		assert(move.icon and Icons.ById[move.icon], id .. " has no valid icon")
	end
end
assert(#Styles.SlotKeys == 4 and Styles.SlotKeys[1] == "R" and Styles.SlotKeys[4] == "X", "hotbar keys are R T C X")
for _, key in Styles.SlotKeys do
	assert(key ~= "Q" and key ~= "E", "Q and E are the grab keys only")
end

-- grips (shared/Grip.luau): one hand drags but never lifts, both hands lift
do
	_G.game = { -- (Grip reads gravity from Workspace)
		GetService = function(_, name)
			return { Gravity = 108, Name = name }
		end,
	}
	local Grip = shim.require("Grip")
	_G.game = nil
	local mass = 10
	-- held, the legs can't out-drive the grip (a tug of war the grip wins), with one hand or two
	assert(Config.Balance.DriveAccel * Config.GripHeldDrive < Config.GripPull, "one hand must out-pull a held body's legs")
	assert(Config.Balance.DriveAccel * Config.GripHeldDrive2 < Config.GripPull * Config.GripTwoHands, "both hands must out-pull a held body's legs")
	assert(Config.GripArmTone < 1, "a held arm is weaker (it swings slower, so it hits softer)")
	assert(Config.GripLimpLift < 1, "one hand can't lift a whole limp body")
	assert(Grip.Pull == nil, "the hold is a joint now: no spring pull")
	-- the joint: strong enough to carry a body and beat its legs, but capped (jammed bodies give
	-- instead of exploding apart), closing gaps slowly enough not to fling, and waiting for the
	-- handover
	assert(Config.GripHoldForce > 108 * 2 and Config.GripHoldForce > Config.Balance.DriveAccel * Config.GripHeldDrive, "the joint carries a body and out-pulls its legs")
	assert(Config.GripHoldForce < 5000, "the joint is capped")
	assert(Config.GripHoldSpeed > 0 and Config.GripHoldSpeed <= 40, "the joint never snaps a gap shut")
	assert(Config.GripJoinDelay >= 0.1 and Config.GripJoinDelay <= 1, "the joint waits for the handover, briefly")
	for _, gone in { "GripStiffness", "GripSlack", "GripDamping", "GripReaction" } do
		assert((Config :: any)[gone] == nil, `{gone} is gone (the joint carries the pull)`)
	end
	-- the hold itself (an AlignPosition) is capped per axis the same way
	local lim1 = Grip.Limits(mass, 1, false)
	assert(lim1.Y == 0 and math.abs(lim1.X - Config.GripPull * mass) < 1e-6 and lim1.X == lim1.Z, "one hand on a body on its feet: drags, never lifts")
	local limL = Grip.Limits(mass, 1, true)
	assert(math.abs(limL.Y - Config.GripLimpLift * 108 * mass) < 1e-6, "one hand on a limp body lifts a share of it")
	local lim2 = Grip.Limits(mass, 2, false)
	assert(math.abs(lim2.Y * 2 - Config.GripLift * 108 * mass) < 1e-6 and math.abs(lim2.X * 2 - Config.GripPull * Config.GripTwoHands * mass) < 1e-6, "two hands share the bigger caps")
	-- held limp, a body is light (easy to lift and swing), and the lift is capped by what it weighs
	-- then: one hand carries a light limp body, and the two bodies can never take off together
	local w = Config.GripHeldWeight
	assert(w > 0 and w <= 0.5, "a held limp body weighs a little, not nothing")
	local limL1 = Grip.Limits(mass, 1, true, w)
	assert(limL1.Y >= w * 108 * mass and limL1.Y <= Config.GripLift * w * 108 * mass + 1e-6, "one hand carries a light limp body, capped by its weight")
	local limL2 = Grip.Limits(mass, 2, true, w)
	assert(limL2.Y * 2 <= Config.GripLift * w * 108 * mass + 1e-6, "both hands' lift is capped by what it weighs")
	assert(Config.GripLift * w < 1 + w, "the lift can't raise both bodies (equal weights) off the floor")
	assert(Config.GripLift < 2, "both hands lifting a body on its feet can't raise both bodies")
	assert(Grip.Limits(mass, 1, true, 1) == Grip.Limits(mass, 1, true), "full weight: the caps are unchanged")
	assert(limL1.X == Grip.Limits(mass, 1, true).X, "the weight changes only the lift")
	-- crouch (Ctrl): down low but within reach of the legs, and slower
	assert(Config.Balance.CrouchHeight > 0.55 and Config.Balance.CrouchHeight < Config.Balance.StandHeight, "a crouch sits lower than standing, but the legs still reach")
	assert(Config.CrouchSpeed > 0 and Config.CrouchSpeed < 1 and Config.CrouchTime > 0, "crouched you walk slower")
	-- one hand drags a limp body along the floor (it beats the body's friction on the floor) and
	-- two can carry one: a hold that sticks, not one that stretches until it slips off
	assert(Config.GripPull > Config.BodyFriction * 108 * 1.3, "one hand must drag a limp body along the floor")
	assert(Config.GripLift > 1, "both hands must carry a body")
	-- a fist over the network is aimed at a little ahead along its travel (never wildly far); a
	-- local one exactly
	local fistAt, fistV = Vector3.new(1, 2, 3), Vector3.new(10, 0, 0)
	assert(Grip.Aim(fistAt, fistV, false) == fistAt, "a local fist is aimed at exactly")
	local led = Grip.Aim(fistAt, fistV, true)
	assert(math.abs((led - fistAt).X - 10 * Config.GripLead) < 1e-6, "a remote fist is led along its travel")
	assert((Grip.Aim(fistAt, Vector3.new(0, 0, 1e4), true) - fistAt).Magnitude <= 3 + 1e-6, "the lead is capped")
	assert(Config.GripSlip >= 8 and Config.GripSlipTime >= 0.5, "a grip doesn't slip off in a normal fight")
	print(string.format("grips ok (one hand: drag %.0f vs held legs %.0f, lift 0; two hands: lift %.2fx body weight)", lim1.X / mass, Config.Balance.DriveAccel * Config.GripHeldDrive, lim2.Y * 2 / (108 * mass)))
end

-- wrapped clothing (Body.Dress): a Texture's offset puts the chosen square of the template on the
-- face. On a mesh part the tiling starts from the middle of the face; ClothFlip reverses which
-- way the offset runs.
do
	_G.game = {
		GetService = function(_, name)
			return { Gravity = 108, Name = name }
		end,
	}
	local Body = shim.require("Body")
	_G.game = nil
	assert(Config.ClothWrap == 2 and Config.ClothFlip == 0, "skinned bodies wear wrapped clothes")
	local function near(a: number, b: number): boolean
		local d = math.abs(a - b) % 1
		return math.min(d, 1 - d) < 1e-6
	end
	-- the torso's front square (231..359 of 585 px) across a 2-stud face
	local px, pixels, span = 231, 128, 2
	local tile = span * 585 / pixels
	for flip = 0, 1 do
		Config.ClothFlip = flip
		local sign = if flip == 1 then -1 else 1
		local o = Body.WrapOffset(px, pixels, span, tile)
		assert(o >= 0 and o < tile, "offset stays within one tile")
		-- sheet position (0..1) at a point u studs from the face's middle
		local function at(u: number): number
			return (u + sign * o) / tile
		end
		assert(near(at(-span / 2), px / 585), "the face's near edge shows the square's first pixel")
		assert(near(at(span / 2), (px + pixels) / 585), "the far edge shows its last")
		-- a whole picture (a T-shirt) lands the same whichever way the offset runs
		assert(near(Body.WrapOffset(0, 1, span, span) / span, 0.5), "a whole picture starts at the edge")
	end
	Config.ClothFlip = 0
	print("wrapped clothing ok")
end

-- icons
assert(#Icons.List >= 30, "need at least 30 pose icons, have " .. #Icons.List)
local JointLimits = shim.require("JointLimits")
for _, icon in Icons.List do
	for _, j in JointLimits.Joints do
		local v = icon.pose[j]
		assert(v, icon.id .. " missing joint " .. j)
		local c = JointLimits.Clamp(j, v)
		assert(c == v, icon.id .. " " .. j .. " outside joint limits " .. tostring(v))
	end
end
-- icon survives the codec + validator; junk icon ids are dropped
do
	local raw = MoveCodec.Decode(MoveCodec.Encode(Styles.FindMove("Boxer.Hook")))
	raw.icon = "Roundhouse"
	local ok, why = MoveValidator.Validate(raw)
	assert(ok, why)
	local san = MoveValidator.Sanitize(raw)
	assert(san.icon == "Roundhouse", "icon kept")
	raw.icon = "NotAnIcon"
	san = MoveValidator.Sanitize(raw)
	assert(san.icon == nil, "bad icon dropped")
end
print("icons", #Icons.List)
print("max preset budget", maxBudget, "cap", Config.Validation.PowerBudget)

-- negative cases
local function expectFail(label, raw)
	local ok, why = MoveValidator.Validate(raw)
	if ok then print("EXPECTED FAIL but passed: " .. label); failures += 1 else print("rejected (" .. label .. "): " .. why) end
end
local base = MoveCodec.Encode(Styles.FindMove("Boxer.Jab"))
local function copy() return MoveCodec.Decode(base) end
-- (the jab: stance, cock back, active wind-up, extend, hold, stance)
local m = copy(); m.keyframes[2].t = 0.03; m.keyframes[3].t = 0.06; expectFail("short windup", m)
m = copy(); m.cooldown = 0.1; expectFail("cooldown", m)
m = copy(); m.keyframes = { m.keyframes[1] }; expectFail("1 keyframe", m)
m = copy(); m.keyframes[#m.keyframes].t = 2.5; expectFail("too long", m)
m = copy(); m.name = "   "; expectFail("blank name", m)
m = copy(); m.hand = "Tail"; expectFail("bad hand", m)
m = copy(); m.keyframes[3].pose.Spine = Vector3.new(1, 2, 3); expectFail("bad joint", m)
m = copy(); for i = 3, 4 do m.keyframes[i].active = true end; m.keyframes[4].t = 0.6; m.keyframes[5].t = 1.0; m.keyframes[6].t = 1.2; expectFail("long active", m)
-- (the clothesline: stance, swing back, out, active, hold to 0.4, sweep, stance)
m = MoveCodec.Decode(MoveCodec.Encode(Styles.FindMove("Grappler.Clothesline"))); m.lunge = 40; m.keyframes[5].t = 0.5; m.keyframes[6].t = 0.58; m.keyframes[7].t = 0.74; expectFail("power budget", m)
-- clamping
m = copy(); m.keyframes[3].pose.LeftElbow = Vector3.new(500, 0, 0)
local ok = MoveValidator.Validate(m)
assert(ok and ok.keyframes[3].pose.LeftElbow.X == 150, "elbow clamp")

-- arm IK: the hand centre lands on reachable targets, for both arms
do
	local FighterPoser = shim.require("FighterPoser")
	local body = FighterPoser.DefaultBody
	local function rot(v, deg)
		-- Euler XYZ (Rx * Ry * Rz) applied to v
		local ax, ay, az = math.rad(deg.X), math.rad(deg.Y), math.rad(deg.Z)
		local x, y, z = v.X, v.Y, v.Z
		x, y = x * math.cos(az) - y * math.sin(az), x * math.sin(az) + y * math.cos(az)
		x, z = x * math.cos(ay) + z * math.sin(ay), -x * math.sin(ay) + z * math.cos(ay)
		y, z = y * math.cos(ax) - z * math.sin(ax), y * math.sin(ax) + z * math.cos(ax)
		return Vector3.new(x, y, z)
	end
	local function handAt(hand, sh, el)
		local s = body.shoulders[hand]
		local upper = rot(Vector3.new(0, -body.l1, 0), sh)
		local fore = rot(rot(Vector3.new(0, -body.l2, 0), el), sh)
		return s + upper + fore
	end
	local function offset(x, y)
		return { X = x, Y = y, Magnitude = math.sqrt(x * x + y * y) }
	end
	for _, hand in { "Left", "Right" } do
		local cases = {
			{ offset(0, 0), false },
			{ offset(0.4, 0.2), false },
			{ offset(-0.3, -0.3), false },
			{ offset(0.2, 0.5), false },
			{ offset(-1.3, 0), false }, -- full sweep across
			{ offset(1.3, 0.8), false },
			{ offset(0, -1.3), false },
			{ offset(0, 1), true }, -- Alt: straight punch
			{ offset(0.3, -0.5), true },
		}
		for _, case in cases do
			local o = case[1]
			local target = FighterPoser.HandTarget(body, hand, o, case[2])
			local sh, el = FighterPoser.ReachPoint(body, hand, target)
			local got = handAt(hand, JointLimits.Clamp(hand .. "Shoulder", sh), JointLimits.Clamp(hand .. "Elbow", el))
			local s = body.shoulders[hand]
			local want, have = target - s, got - s
			local reachable = want.Magnitude <= (body.l1 + body.l2) * 0.98
			-- reachable: the hand lands on the target; too far: the straight arm points at it
			local err = if reachable then (got - target).Magnitude else (want.Unit - have.Unit).Magnitude
			if err > 0.05 then
				print("IK miss", hand, tostring(target), tostring(got), err)
				failures += 1
			end
		end
	end
	-- held fists: the elbow points out to the side (the arm bends inward), not down
	for _, hand in { "Left", "Right" } do
		local out = if hand == "Left" then -1 else 1
		-- (offsets toward this hand's own side: across-the-body sweeps may drop the elbow)
		for _, o in { offset(0, 0), offset(0.3 * out, 0.2), offset(0, 0.4), offset(0, -0.4), offset(0.5 * out, 0) } do
			local target = FighterPoser.HandTarget(body, hand, o, false)
			local sh, el = FighterPoser.ReachPoint(body, hand, target)
			sh, el = JointLimits.Clamp(hand .. "Shoulder", sh), JointLimits.Clamp(hand .. "Elbow", el)
			local upper = rot(Vector3.new(0, -body.l1, 0), sh)
			local fore = rot(rot(Vector3.new(0, -body.l2, 0), el), sh)
			-- the way the elbow points: opposite to the way the forearm folds off the upper arm
			local u, f = upper.Unit, fore.Unit
			local fold = f - u * f:Dot(u)
			local point = -fold.Unit
			-- (0.5: on the way out to the side the elbow also points back a little)
			if fold.Magnitude < 0.1 or point.X * out < 0.5 then
				print("elbow not out", hand, o.X, o.Y, tostring(point))
				failures += 1
			end
		end
	end
	-- the elbow follows the mouse's swing: up behind an overhand (mouse down), down under an
	-- uppercut (mouse up), out for a hook across the body, never clearly inward; the fist still
	-- lands where the mouse put it (as far as the joint allows)
	local function elbowDir(hand, target, swing)
		local sh, el = FighterPoser.ReachPoint(body, hand, target, swing)
		sh, el = JointLimits.Clamp(hand .. "Shoulder", sh), JointLimits.Clamp(hand .. "Elbow", el)
		local upper = rot(Vector3.new(0, -body.l1, 0), sh)
		local fore = rot(rot(Vector3.new(0, -body.l2, 0), el), sh)
		local u, f = upper.Unit, fore.Unit
		local fold = f - u * f:Dot(u)
		local s0 = body.shoulders[hand]
		return -fold.Unit, (s0 + upper + fore - target).Magnitude
	end
	local function v2(x, y)
		return { X = x, Y = y, Magnitude = math.sqrt(x * x + y * y) }
	end
	local swingBad = 0
	for _, hand in { "Left", "Right" } do
		local out = if hand == "Left" then -1 else 1
		for _, o in { offset(0, 0), offset(0.3 * out, 0.2), offset(-0.3 * out, 0), offset(0, 0.3) } do
			local target = FighterPoser.HandTarget(body, hand, o, false)
			local base = elbowDir(hand, target, nil)
			local still = elbowDir(hand, target, v2(0, 0))
			local over = elbowDir(hand, target, v2(0, -1)) -- mouse down: overhand
			local upper = elbowDir(hand, target, v2(0, 1)) -- mouse up: uppercut
			local hook = elbowDir(hand, target, v2(-out, 0)) -- across the body
			if (still - base).Magnitude > 1e-6 then
				print("elbow moves with no swing", hand)
				swingBad += 1
			end
			if over.Y < base.Y + 0.2 then
				print("overhand should raise the elbow", hand, o.X, o.Y, base.Y, over.Y)
				swingBad += 1
			end
			if upper.Y > base.Y - 0.2 then
				print("uppercut should drop the elbow", hand, o.X, o.Y, base.Y, upper.Y)
				swingBad += 1
			end
			if hook.X * out < base.X * out - 0.02 or hook.Y < base.Y - 0.02 then
				print("hook should keep the elbow out and up", hand, o.X, o.Y, tostring(base), tostring(hook))
				swingBad += 1
			end
		end
		-- every swing direction: the fist lands on target and the elbow never points inward
		for _, o in { offset(0, 0), offset(0.5, 0.3), offset(-0.5, -0.3), offset(0.2, -0.6) } do
			local target = FighterPoser.HandTarget(body, hand, o, false)
			local _, baseMiss = elbowDir(hand, target, nil) -- (some far-across targets are past the joint's range)
			for a = 0, 330, 30 do
				local sw = v2(math.cos(math.rad(a)), math.sin(math.rad(a)))
				local dir, miss = elbowDir(hand, target, sw)
				if miss > math.max(0.05, baseMiss + 0.02) then
					print("swing IK miss", hand, o.X, o.Y, a, miss)
					swingBad += 1
				elseif dir.X * out < -0.2 then -- (down is fine; a hair inside, far across the body)
					print("elbow turned inward", hand, o.X, o.Y, a, tostring(dir))
					swingBad += 1
				end
			end
		end
	end
	failures += swingBad
	if swingBad == 0 then
		print("elbow swing ok")
	end
	-- full sweep to the fist's own side: the arm straight out to the side (shoulder height), and
	-- it opens out steadily on the way there; never much above the head; never into the face
	local reachAll = body.l1 + body.l2
	local head, hs = body.head, body.headSize
	local top = head.Y + hs.Y / 2 + Config.HandMaxHeight
	local reachBad = 0
	for _, hand in { "Left", "Right" } do
		local out = if hand == "Left" then -1 else 1
		local s0 = body.shoulders[hand]
		for _, u in { 1, 1.3 } do
			local target = FighterPoser.HandTarget(body, hand, offset(u * out, 0), false)
			local rel = target - s0
			local _, el = FighterPoser.ReachPoint(body, hand, target)
			if rel.X * out < reachAll * 0.95 or math.abs(rel.Y) > reachAll * 0.05 or el.X > 8 then
				print("full sweep out should straighten the arm out to the side", hand, u, tostring(rel), el.X)
				reachBad += 1
			end
		end
		local last = -math.huge
		for i = 0, 10 do
			local rel = FighterPoser.HandTarget(body, hand, offset(i / 10 * out, 0), false) - s0
			if rel.X * out < last - 1e-6 then
				print("sweeping out should open the arm steadily", hand, i / 10)
				reachBad += 1
			end
			last = rel.X * out
		end
		for _, thrust in { false, true } do
			for ix = -13, 13 do
				for iy = -13, 13 do
					local o = offset(ix / 10, iy / 10)
					local p = FighterPoser.HandTarget(body, hand, o, thrust)
					if p.Y > top + 1e-6 then
						print("fist above the head", hand, o.X, o.Y, thrust, p.Y, top)
						reachBad += 1
					end
					local inside = math.abs(p.X - head.X) < hs.X / 2 + 0.5
						and math.abs(p.Y - head.Y) < hs.Y / 2 + 0.5
						and math.abs(p.Z - head.Z) < hs.Z / 2 + 0.5
					if inside then
						print("fist inside its own head", hand, o.X, o.Y, thrust, tostring(p))
						reachBad += 1
					end
				end
			end
		end
	end
	failures += reachBad
	if reachBad == 0 then
		print("held fist reach ok")
	end
	-- neutral fists sit in front of the chin, inside the shoulders
	local n = FighterPoser.HandTarget(body, "Right", offset(0, 0), false)
	local reach = body.l1 + body.l2
	assert(n.Z < -0.5 and n.X < body.shoulders.Right.X and n.Y > body.shoulders.Right.Y, "neutral fist placement")
	assert((n - body.shoulders.Right).Magnitude < reach * 0.8, "neutral fist leaves room to punch")
	print("arm IK ok")
end

-- bots cover up with their fists in front of the face (in front of it, near its height, inside
-- the shoulders): the arms block by being in the way
do
	local FighterPoser = shim.require("FighterPoser")
	local body = FighterPoser.DefaultBody
	local head = body.head
	for _, hand in { "Left", "Right" } do
		local p = FighterPoser.CoverTarget(body, hand)
		local side = if hand == "Left" then -1 else 1
		assert(p.Z < head.Z - 0.4, `cover {hand}: in front of the face ({p})`)
		assert(math.abs(p.Y - head.Y) < 0.9, `cover {hand}: at face height ({p}, head {head})`)
		assert(p.X * side > -0.2 and p.X * side < 1.2, `cover {hand}: on its own side, inside the shoulders ({p})`)
	end
	print("cover ok")
end

-- hands rest down, also while attacking: a move moves only the joints it keys (the other arm
-- stays down). There's no guard pose: a bot covering up puts its fists in front of its face
do
	local FighterPoser = shim.require("FighterPoser")
	local Styles2 = shim.require("Styles")
	for _, style in Styles2.List do
		local state = FighterPoser.NewState(style)
		local idle = FighterPoser.Compute(state, 1 / 60)
		assert(idle.RightShoulder.X < 20 and idle.RightElbow.X < 30, `{style.id}: hands down when idle`)
		assert((style :: any).guard == nil and (style.stats :: any).guardReduction == nil, `{style.id}: no guard left`)
		-- a one-handed move: the hand it doesn't key stays down the whole way through
		local jab = style.moves[style.bindings.Basic1]
		local keyed = {}
		for _, kf in jab.keyframes do
			for joint in kf.pose do
				keyed[joint] = true
			end
		end
		local free = if keyed.LeftShoulder then "Right" else "Left"
		assert(not keyed[`{free}Shoulder`], `{style.id}: Basic1 is one-handed`)
		state.move = jab
		for i = 0, 10 do
			state.moveTime = i * 0.05
			local pose = FighterPoser.Compute(state, 0.05)
			assert(pose[`{free}Shoulder`].X < 30, `{style.id}: the arm a move doesn't use stays down`)
		end
	end
	print("hands down ok")
end

-- weight behind punches: the body coils, turns into the punch and unwinds; the punching arm is
-- swung back by the turn so the fist still goes where the fighter faces
do
	local FighterPoser = shim.require("FighterPoser")
	local MoveRunner = shim.require("MoveRunner")
	local Styles2 = shim.require("Styles")
	local function rot(v, deg)
		local ax, ay, az = math.rad(deg.X), math.rad(deg.Y), math.rad(deg.Z)
		local x, y, z = v.X, v.Y, v.Z
		x, y = x * math.cos(az) - y * math.sin(az), x * math.sin(az) + y * math.cos(az)
		x, z = x * math.cos(ay) + z * math.sin(ay), -x * math.sin(ay) + z * math.cos(ay)
		y, z = y * math.cos(ax) - z * math.sin(ax), y * math.sin(ax) + z * math.cos(ax)
		return Vector3.new(x, y, z)
	end
	local function yawRot(v, deg)
		local c, s2 = math.cos(math.rad(deg)), math.sin(math.rad(deg))
		return Vector3.new(c * v.X + s2 * v.Z, v.Y, -s2 * v.X + c * v.Z)
	end
	-- SwingArm is an exact swing about the vertical: same arm, turned
	for _, a in { Vector3.new(80, 10, -15), Vector3.new(30, -40, 60), Vector3.new(120, 20, -30), Vector3.new(60, 0, 5) } do
		for _, psi in { -40, -15, 10, 35 } do
			local b = FighterPoser.SwingArm("RightShoulder", a, psi)
			for _, v in { Vector3.new(0, -1, 0), Vector3.new(0, 0, -1) } do
				local want = yawRot(rot(v, a), psi)
				local got = rot(v, b)
				assert((want - got).Magnitude < 1e-3, `SwingArm {tostring(a)} by {psi}`)
			end
		end
	end
	local punches, kicks = 0, 0
	for _, style in Styles2.List do
		for _, move in style.moves do
			local dur = MoveRunner.Duration(move)
			if not FighterPoser.IsPunch(move) then
				kicks += 1
				for i = 0, 20 do
					assert(FighterPoser.PunchDrive(move, dur * i / 20) == 0, `{move.id}: no punch drive`)
				end
				continue
			end
			local a0 = MoveRunner.FirstActive(move)
			if not a0 then
				continue
			end
			punches += 1
			local lowest, highest = 0, 0
			for i = 0, 40 do
				local d = FighterPoser.PunchDrive(move, dur * i / 40)
				lowest, highest = math.min(lowest, d), math.max(highest, d)
			end
			assert(lowest < -0.1 and highest > 0.99, `{move.id}: coils then turns in`)
			assert(FighterPoser.PunchDrive(move, dur) == 0, `{move.id}: unwinds by the end`)
			-- the turn goes the right way and the punching arm still points where it was keyed
			local state = FighterPoser.NewState(style)
			state.move = move
			local side = if move.hand == "Right" then 1 else -1
			for i = 1, 19 do
				state.moveTime = dur * i / 20
				local pose = FighterPoser.Compute(state, 1 / 60)
				local d = FighterPoser.PunchDrive(move, state.moveTime)
				if d > 0.5 then
					assert(state.hipYaw * side > 0, `{move.id}: hips turn into the punch`)
				end
				local joint = `{move.hand}Shoulder`
				local keyedPose = MoveRunner.Sample(move, state.moveTime)
				local k = keyedPose[joint]
				if k then
					local turned = pose.Waist.Y - state.turnLead * 0.7 + state.hipYaw
					local want = rot(Vector3.new(0, -1, 0), k)
					local got = yawRot(rot(Vector3.new(0, -1, 0), pose[joint]), turned)
					assert((want - got).Magnitude < 0.02, `{move.id}: the arm keeps its aim`)
					local c = JointLimits.Clamp(joint, pose[joint])
					assert((c - pose[joint]).Magnitude < 1, `{move.id}: swung arm inside its joint limits {tostring(pose[joint])}`)
				end
			end
		end
	end
	assert(punches >= 20 and kicks >= 8, "found the preset punches and kicks")
	print(`punch weight ok ({punches} punches)`)
end

-- injuries: a hit hurts the part it lands on; hurt parts work worse, never stop working
do
	local Injury = shim.require("Injury")
	local s = Injury.New()
	assert(Injury.Region("LeftLowerArm") == "LeftArm" and Injury.Region("RightUpperLeg") == "RightLeg", "limbs by side")
	assert(Injury.Region("UpperTorso") == "Torso" and Injury.Region("HumanoidRootPart") == "Torso" and Injury.Region("Head") == "Head", "head and body")
	assert(Injury.Region(nil) == nil and Injury.Region("Handle") == nil, "no part, no region")
	for p in Config.HitParts do
		assert(Injury.Region(p) ~= nil, p .. " (a part hits can land on) is in a region")
	end
	local FighterPoser = shim.require("FighterPoser")
	assert(FighterPoser.GetUpStrength(0) < 1 and FighterPoser.GetUpStrength(0.5) == 2, "get-up muscles tighten gradually, then hold at double")
	assert(Injury.Add(s, "RightLowerArm", 20) == "RightArm" and s.RightArm > 0 and s.LeftArm == 0, "only the struck arm")
	assert(Injury.Add(s, nil, 50) == nil, "throws and falls hurt no one part")
	local before = Injury.Tone(s, "RightArm")
	assert(before < 1 and Injury.Tone(s, "LeftArm") == 1, "the hurt arm is weaker, the other isn't")
	for _ = 1, 50 do
		Injury.Add(s, "RightLowerArm", 30)
		Injury.Add(s, "LeftLowerLeg", 30)
		Injury.Add(s, "Head", 30)
		Injury.Add(s, "UpperTorso", 30)
	end
	assert(s.RightArm == 1 and s.LeftLeg == 1, "hurt tops out")
	for _, limb in Injury.Limbs do
		assert(Injury.Tone(s, limb) > 0.04, limb .. " never goes dead")
	end
	assert(Injury.Tone(s, "RightArm") < before, "more hurt, weaker")
	assert(Injury.WalkScale(s) < 1 and Injury.WalkScale(s) > 0.1 and Injury.Drive(s) < 1 and Injury.Drive(s) > 0.1, "a hurt leg slows, never stops")
	assert(Injury.StaminaRegen(s) < 1 and Injury.Recovery(s) < 1, "a hurt body tires, a hurt head comes round slower")
	-- how many solid arm hits (about 15 damage each) before an arm is badly hurt (over half)
	local hits = math.ceil(Config.Injury.Arm * 0.5 / 15)
	assert(hits >= 2 and hits <= 6, "an arm gets badly hurt after a few solid hits")
	print(string.format("injuries ok (an arm badly hurt after ~%d solid hits; fully hurt: arm strength x%.2f, walking x%.2f)", hits, Injury.Tone(s, "RightArm"), Injury.WalkScale(s)))
end

-- damage from mass and speed alone: power grows much faster than speed, always rising, never
-- past the cap, and in step with the mass; one clean full-power hit kills, jabs don't, wherever
-- they land and whatever threw them; knockback follows, capped
do
	local HitMath = shim.require("HitMath")
	local M = Config.FullPowerMass -- (a standard build)
	local prev = 0
	for speed = 0, 160, 2 do -- (MaxContactSpeed plus a victim running into it)
		local d = HitMath.Damage(M * 1.6, speed)
		assert(d >= prev, "damage rises with speed")
		assert(d < Config.MaxHitDamage, "damage stays under the cap")
		if speed > 0 then
			assert(d > prev, "every bit of extra speed adds damage")
		end
		prev = d
	end
	local full = Config.FullPowerSpeed
	assert(math.abs(HitMath.Damage(M, full) - Config.FullPowerDamage) < 1e-6, "a standard build at full speed does FullPowerDamage")
	assert(HitMath.Damage(M, full) >= Config.MaxHealth, "a full-power hit kills")
	local jab = 35 -- (about a jab's speed)
	assert(HitMath.Damage(M, jab) < Config.MaxHealth * 0.4, "a jab is a fraction of your health")
	assert(HitMath.Damage(M, full / 2) < HitMath.Damage(M, full) / 4, "half as fast does under a quarter of the damage")
	assert(math.abs(HitMath.Damage(M * 0.5, jab) * 2 - HitMath.Damage(M, jab)) < 1e-6, "half the mass, half the damage")
	local light, heavy = M * 0.7 * 0.7 * 0.7, M * 1.35 * 1.35 * 1.35 -- (the smallest and biggest builds)
	assert(HitMath.Damage(light, jab) < HitMath.Damage(M, jab) and HitMath.Damage(heavy, jab) > HitMath.Damage(M, jab), "heavier builds hit harder")
	assert(HitMath.Damage(M, 0 / 0) == 0 and HitMath.Damage(M, -5) == 0 and HitMath.Damage(0, 50) == 0 and HitMath.Damage(0 / 0, 50) == 0, "bad speeds and masses do nothing")
	assert(math.abs(HitMath.Together(M, M) - M / 2) < 1e-9 and HitMath.Together(M, 1e9) > M * 0.999 and HitMath.Together(M, 0) == 0, "two bodies together: the reduced mass")
	assert(HitMath.Knockback(HitMath.Damage(M, 40)) > HitMath.Knockback(HitMath.Damage(M, 25)), "faster punches knock back further")
	assert(HitMath.Knockback(HitMath.Damage(M * 1.6, 160)) <= Config.MaxKnockback, "knockback is capped")
	-- a hit's sound follows its power: harder is deeper and louder, and nothing breaks it
	assert(HitMath.Power(full) == 1 and HitMath.Power(full / 2) == 0.5 and math.abs(HitMath.Power(full, M * 1.4) - 1.4) < 1e-9, "power is speed over full power, x the mass over the standard build's")
	assert(HitMath.Power(0 / 0) == 0 and HitMath.Power(-3) == 0 and HitMath.Power(1e9) == 2, "power is clamped")
	assert(HitMath.SoundPitch(0.3) > HitMath.SoundPitch(1) and HitMath.SoundPitch(1) > HitMath.SoundPitch(1.6), "harder hits sound deeper")
	assert(HitMath.SoundVolume(0.3) < HitMath.SoundVolume(1), "harder hits sound louder")
	for _, p in { 0, 0.2, 1, 2, 5, -1, 0 / 0 } do
		local pitch, vol = HitMath.SoundPitch(p), HitMath.SoundVolume(p)
		assert(pitch >= 0.7 and pitch <= 1.35 and vol > 0 and vol <= 1.5, "pitch and volume stay sane")
	end
	print(`hit sounds ok (tap pitch {HitMath.SoundPitch(0.3)}, full power {HitMath.SoundPitch(1)}, haymaker {HitMath.SoundPitch(1.6)})`)
	-- big hits floor you (no sliding away on your feet), bigger ones leave you unconscious, and
	-- a jab doesn't floor you
	assert(Config.KnockdownHit <= Config.KnockoutHit and Config.KnockoutHit < Config.MaxHealth, "knockdown <= unconscious < dead")
	assert(HitMath.Damage(M, 55) >= Config.KnockdownHit, "a clean hook floors you")
	-- body impacts: any part that runs into someone hurts, by the striker's mass and speed alone
	_G.game = { GetService = function() return {} end } -- (Impact queries the Workspace; only its pure parts run here)
	local Impact = shim.require("Impact")
	_G.game = nil
	assert(Impact.Kind("RightUpperLeg") == "UpperLeg" and Impact.Kind("LeftLowerLeg") == "LowerLeg" and Impact.Kind("Head") == "Head" and Impact.Kind("LowerTorso") == "Torso", "striking parts by kind")
	assert(Impact.Kind("HumanoidRootPart") == nil and Impact.Kind("RightUpperLegX") == nil, "the root (and anything else) never strikes")
	for _, name in Impact.Parts do
		assert(Impact.Kind(name) ~= nil, name .. " can strike")
		assert(Config.HitParts[name] ~= nil, name .. " can also be struck")
	end
	assert(Impact.Name("RightUpperLeg", true) == "Flying Knee" and Impact.Name("Head", false) == "Headbutt", "kill feed names")
	local knee = HitMath.Damage(M, 45)
	local bump = HitMath.Damage(M, Config.ImpactMinSpeed)
	assert(knee >= Config.KnockdownHit, "a flying knee at 45 floors you")
	assert(bump < 10, "a bump at the slowest speed that counts barely hurts")
	assert(Config.ImpactDownedSpeed > Config.ImpactMinSpeed, "stepping over a body on the floor doesn't hurt it")
	print(string.format("impacts ok (anything at 45: %.0f, at 30: %.0f, a bump: %.1f)", knee, HitMath.Damage(M, 30), bump))
	-- slams (server/SlamService): a throw into a wall floors you, a body knocked slowly into one
	-- isn't hurt; props break from a punch or two, at once from a thrown body
	assert(Impact.SlamDamage(M, Config.SlamMinSpeed - 1) == 0, "slower than SlamMinSpeed doesn't hurt")
	local thrown = Impact.SlamDamage(M, Config.ThrowSpeed)
	assert(thrown >= Config.KnockdownHit and thrown < Config.MaxHealth, "a throw into a wall floors you, doesn't kill a fresh fighter")
	assert(math.abs(thrown - HitMath.Damage(M, Config.ThrowSpeed)) < 1e-9, "a slam is a hit like any other")
	assert(Impact.SlamDamage(M, 1000) <= Config.MaxHitDamage, "slams are capped")
	assert(Config.SlamMinSpeed > 16 * Config.RunSpeedMult, "running into a wall isn't a slam (and a launched check covers charges)")
	assert(Impact.PropDamage(M, Config.PropMinSpeed - 1) == 0, "a nudge doesn't hurt a prop")
	local punch = Impact.PropDamage(M, 40)
	assert(punch < Config.PropHealth.Table and punch * 2 >= Config.PropHealth.Crate, "a crate takes a couple of good punches, a table more")
	assert(Impact.PropDamage(M, Config.ThrowSpeed) >= Config.PropHealth.Crate, "a body thrown into a crate smashes it")
	local intoChair = Impact.SlamDamage(HitMath.Together(M, 3), Config.ThrowSpeed)
	assert(intoChair > 0 and intoChair < thrown / 2, "a light prop gives: thrown into one hurts far less than a wall")
	print(string.format("slams ok (thrown into a wall %.0f, into a 3-mass chair %.0f; a 40 studs/s punch takes %.0f off a prop)", thrown, intoChair, punch))
	print(string.format("power: jab (35) %.0f, hook (55) %.0f, full power (%d) %.0f of %d health; smallest build's hook %.0f, biggest %.0f",
		HitMath.Damage(M, jab), HitMath.Damage(M, 55), full, HitMath.Damage(M, full), Config.MaxHealth, HitMath.Damage(light, 55), HitMath.Damage(heavy, 55)))
	print("hit math ok")
	-- knockback direction: the attacker faces -Z with the victim in front; a hook sweeping right
	-- (+X) knocks the victim right, not on along the attacker's facing. (Checked with the knock
	-- following the swing almost fully: the tuned share, Config.KnockbackSwing, only scales it.)
	local tunedSwing = Config.KnockbackSwing
	Config.KnockbackSwing = 0.95
	local away = Vector3.new(0, 0, -1)
	local hook = HitMath.Direction(away, Vector3.new(40, 3, -8))
	assert(hook.X > 0.6 and hook.X > -hook.Z and hook.Y < 0.2, "a hook to the right knocks the victim right " .. tostring(hook))
	assert(math.abs(hook.Magnitude - 1) < 1e-6, "unit length")
	-- an uppercut (the fist going up, drifting a little sideways) lifts them, not sideways
	local upper = HitMath.Direction(away, Vector3.new(6, 45, -4))
	assert(upper.Y > 0.8 and math.abs(upper.X) < 0.3, "an uppercut lifts the victim " .. tostring(upper))
	local chop = HitMath.Direction(away, Vector3.new(0, -50, -5)) -- (an overhand coming down)
	assert(chop.Y < -0.8, "an overhand drives the victim down into the floor " .. tostring(chop))
	local straight = HitMath.Direction(away, Vector3.new(0, 0, -50))
	assert(straight.Z < -0.999, "a straight punch knocks straight away")
	local pull = HitMath.Direction(away, Vector3.new(10, 0, 40)) -- (fist coming back toward the attacker)
	assert(pull.Z <= 1e-9, "never back toward the attacker " .. tostring(pull))
	assert(HitMath.Direction(away, nil).Z < -0.999 and HitMath.Direction(away, Vector3.new(0, 1, 0)).Z < -0.999, "no swing (or barely one): straight away")
	assert(HitMath.Direction(away, Vector3.new(0, -30, 0)).Y < -0.9, "a hammer fist straight down slams them down")
	print(string.format("knockback direction ok (hook to the right -> (%.2f, %.2f, %.2f), uppercut -> (%.2f, %.2f, %.2f), overhand -> (%.2f, %.2f, %.2f))", hook.X, hook.Y, hook.Z, upper.X, upper.Y, upper.Z, chop.X, chop.Y, chop.Z))
	-- class uppercuts launch whatever the fist did on contact (Move.knock), and their hit goes
	-- live only once the fist is out of the dip on its way up (not while it may still be dropping)
	local MR = shim.require("MoveRunner")
	local uppercuts = 0
	for _, style in Styles.List do
		for id, move in style.moves do
			if string.find(id, "Uppercut", 1, true) then
				uppercuts += 1
				local k = move.knock
				assert(k and k.Y > 0.9, id .. " should launch upward")
				-- the attacker faces -Z: right is +X, forward is -Z
				local d = HitMath.Direction(away, Vector3.new(k.X, k.Y, -k.Z) * 50)
				assert(d.Y > 0.9, id .. " knocks upward " .. tostring(d))
				local a0 = MR.FirstActive(move) :: number
				local sh = MR.Sample(move, a0).RightShoulder or MR.Sample(move, a0).LeftShoulder
				assert(sh and sh.X > 30, id .. " goes live on the way up, not in the dip")
			end
		end
	end
	assert(uppercuts >= 4, "the classes' uppercuts")
	print("uppercuts launch ok (" .. uppercuts .. ")")
	-- as tuned: the knock still leans the way of the swing, never back at the attacker
	Config.KnockbackSwing = tunedSwing
	local tunedHook = HitMath.Direction(away, Vector3.new(40, 3, -8))
	local tunedUpper = HitMath.Direction(away, Vector3.new(0, 50, 0))
	assert((tunedSwing <= 0 or tunedHook.X > 0) and tunedHook.Z <= 1e-9 and tunedUpper.Y >= 0, "the tuned knock leans with the swing")
	print(string.format("as tuned (KnockbackSwing %.2f): hook -> (%.2f, %.2f, %.2f), uppercut lifts at %.0f deg", tunedSwing, tunedHook.X, tunedHook.Y, tunedHook.Z, math.deg(math.asin(math.clamp(tunedUpper.Y, -1, 1)))))
end

-- get-ups: every frame of the push-up / rise is a legal pose, and it ends on the standing pose
do
	local FighterPoser = shim.require("FighterPoser")
	local Styles2 = shim.require("Styles")
	local style = Styles2.ById[Styles2.Default]
	for _, face in { -1, 1 } do
		local state = FighterPoser.NewState(style)
		state.downed = true
		state.getUpFace = face
		for i = 0, 20 do
			state.getUp = i / 20
			local pose = FighterPoser.Compute(state, 0)
			for joint, v in pose do
				if v.X ~= v.X or v.Y ~= v.Y or v.Z ~= v.Z then
					print("get-up NaN", face, i, joint)
					failures += 1
				elseif JointLimits.IsJoint(joint) then
					local c = JointLimits.Clamp(joint, v)
					if (c - v).Magnitude > 0.5 then
						print("get-up pose outside joint limits", face, i / 20, joint, tostring(v))
						failures += 1
					end
				elseif math.abs(v.X) > 70 or math.abs(v.Y) > 70 or math.abs(v.Z) > 70 then
					print("get-up torso/neck beyond 70 degrees", face, i / 20, joint, tostring(v))
					failures += 1
				end
			end
		end
		state.getUp = 1
		local last = FighterPoser.Compute(state, 0)
		state.getUp = nil
		state.downed = false
		local standing = FighterPoser.Compute(state, 0)
		for joint, v in standing do
			local l = last[joint]
			if not l or (l - v).Magnitude > 0.01 then
				print("get-up doesn't end standing", face, joint)
				failures += 1
			end
		end
	end
	print("get-up ok")
end

-- leg IK: Solve then forward kinematics lands on reachable targets; unreachable ones straighten
-- the leg toward them
do
	local LegIK = shim.require("LegIK")
	local thigh, shin = 1.25, 1.3
	local misses = 0
	for x = -0.8, 0.8, 0.4 do
		for y = -2.5, -0.6, 0.38 do
			for z = -1.2, 1.2, 0.4 do
				local target = Vector3.new(x, y, z)
				local rx, rz, flex, reach = LegIK.Solve(target, thigh, shin)
				local got = LegIK.Ankle(rx, rz, flex, thigh, shin)
				if rx ~= rx or rz ~= rz or flex ~= flex then
					print("leg IK NaN", tostring(target))
					misses += 1
				elseif y > -1.3 then
					continue -- (deep folds: no hip twist, so sideways reach is short; never stepped)
				elseif math.abs(reach - target.Magnitude) < 1e-6 and (got - target).Magnitude > 1e-3 then
					print("leg IK miss", tostring(target), tostring(got))
					misses += 1
				elseif (got.Unit - target.Unit).Magnitude > 1e-3 then
					print("leg IK wrong direction", tostring(target), tostring(got))
					misses += 1
				end
			end
		end
	end
	-- straight down = straight leg, no hip angles
	local rx, rz, flex = LegIK.Solve(Vector3.new(0, -(thigh + shin), 0), thigh, shin)
	if math.abs(rx) > 0.06 or math.abs(rz) > 1e-3 or flex > 0.1 then
		print("leg IK straight-down pose wrong", rx, rz, flex)
		misses += 1
	end
	-- a foot ahead of the hip swings the thigh forward (+X), a foot outward rolls it (+Z)
	local fx = LegIK.Solve(Vector3.new(0, -2, -0.8), thigh, shin)
	local _, sz = LegIK.Solve(Vector3.new(0.6, -2, 0), thigh, shin)
	if fx <= 0 or sz <= 0 then
		print("leg IK signs wrong", fx, sz)
		misses += 1
	end
	if math.abs(LegIK.HipHeight(0, thigh, shin, 1) - (thigh + shin)) > 1e-6 then
		print("leg IK hip height wrong")
		misses += 1
	end
	failures += misses
	if misses == 0 then
		print("leg IK ok")
	end
end

-- jump flips: in the air the pose is the plain default pose with the legs a little bent (arms
-- straight down, chest and head square, even if the guard was up), the legs hinge apart with the
-- spin, a move played up there moves only what it keys (jump kicks: the other leg tucks), and the
-- spin signs Balance uses tip the head the way the key says (W forward = -Z, D right = +X)
do
	local FighterPoser = shim.require("FighterPoser")
	local Styles2 = shim.require("Styles")
	local MoveRunner = shim.require("MoveRunner")
	local bad = 0
	local function check(ok, ...)
		if not ok then
			print(...)
			bad += 1
		end
	end
	local function inLimits(pose, what)
		for joint, v in pose do
			if JointLimits.IsJoint(joint) and (JointLimits.Clamp(joint, v) - v).Magnitude > 0.5 then
				print(what .. ": outside joint limits", joint, tostring(v))
				bad += 1
			end
		end
	end
	check(math.abs(FighterPoser.LegLift(Vector3.zero)) < 1e-6, "leg lift: hanging straight down is 0")
	check(math.abs(FighterPoser.LegLift(Vector3.new(90, 0, 0)) - 90) < 1e-6, "leg lift: hip X 90 is level")
	check(math.abs(FighterPoser.LegLift(Vector3.new(0, 0, 90)) - 90) < 1e-6, "leg lift: hip Z 90 is level")
	check(math.abs(FighterPoser.LegLift(Vector3.new(0, 0, -45)) - 45) < 1e-6, "leg lift: either side")
	local state = FighterPoser.NewState(Styles2.ById[Styles2.Default])
	state.air = true
	state.hipYaw = 12
	local pose, _, live = FighterPoser.Compute(state, 1 / 60)
	local knee = Config.FlipKneeBend
	for _, joint in { "RightShoulder", "LeftShoulder", "RightElbow", "LeftElbow", "Waist", "Neck" } do
		local v = pose[joint]
		check(v and v.Magnitude < 1e-6, "air pose: " .. joint .. " should be in the default pose", v and tostring(v))
	end
	for _, side in { "Right", "Left" } do
		local hip, kn = pose[side .. "Hip"], pose[side .. "Knee"]
		check(hip and kn and math.abs(hip.X - knee * 0.5) < 1e-6 and math.abs(kn.X + knee) < 1e-6 and hip.Y == 0 and hip.Z == 0,
			"air pose: " .. side .. " leg should bend slightly", hip and tostring(hip), kn and tostring(kn))
	end
	inLimits(pose, "air pose")
	check(knee > 0 and knee <= 45, "air knee bend should be slight", knee)
	check(not live and state.hipYaw == 0 and state.moveLegs == nil, "air pose: no live move, no hip turn, legs not animated by a move")

	-- the legs swing apart with the spin and straighten as they open; letting go closes them
	local S = Config.FlipLegSpread
	local function spin(v, secs)
		state.airSpin = v
		local p
		for _ = 1, math.floor(secs * 60) do
			p = FighterPoser.Compute(state, 1 / 60)
		end
		return p
	end
	local front = spin(Vector2.new(1, 0), 1)
	check(front.RightHip.X > S * 0.8 and front.LeftHip.X < -20 and front.RightKnee.X > -3 and front.LeftKnee.X > -3,
		"W: the legs should split, right leg forward, knees straight", tostring(front.RightHip), tostring(front.LeftHip), tostring(front.RightKnee))
	inLimits(front, "front flip legs")
	local back = spin(Vector2.new(-1, 0), 1)
	check(back.LeftHip.X > S * 0.8 and back.RightHip.X < -20, "S: the split should swap legs", tostring(back.RightHip), tostring(back.LeftHip))
	inLimits(back, "back flip legs")
	local cart = spin(Vector2.new(0, 1), 1)
	check(cart.RightHip.Z > S * 0.5 and cart.LeftHip.Z < -S * 0.5 and cart.RightHip.Z > -cart.LeftHip.Z,
		"D: the legs should straddle, right a little wider", tostring(cart.RightHip), tostring(cart.LeftHip))
	inLimits(cart, "cartwheel legs")
	local both = spin(Vector2.new(-0.71, -0.71), 1)
	inLimits(both, "diagonal spin legs")
	local opening = FighterPoser.Compute(state, 1 / 60) -- (already open: steady)
	check((opening.RightHip - both.RightHip).Magnitude < 1, "the legs should hold their spread while the spin is held")
	local closed = spin(Vector2.zero, 1)
	check(math.abs(closed.RightHip.X - knee * 0.5) < 1 and math.abs(closed.RightKnee.X + knee) < 1 and math.abs(closed.RightHip.Z) < 1,
		"letting go should close the legs again", tostring(closed.RightHip), tostring(closed.RightKnee))
	state.airSpin = Vector2.new(1, 0)
	local first = FighterPoser.Compute(state, 1 / 60)
	check(first.RightHip.X < knee * 0.5 + S * 0.5, "the legs should swing open over a moment, not snap", tostring(first.RightHip))
	state.airSpin = Vector2.zero
	spin(Vector2.zero, 1)

	-- a punch in the air: the punching arm moves, the other stays down, the hips don't turn
	local jab = Styles2.FindMove("Boxer.Jab")
	state.move = jab
	local a0 = MoveRunner.FirstActive(jab) or 0
	state.moveTime = a0 + 0.01
	local jp, _, jlive = FighterPoser.Compute(state, 1 / 60)
	local keyed = {}
	for _, kf in jab.keyframes do
		for joint in kf.pose do
			keyed[joint] = true
		end
	end
	local arm = if keyed.LeftShoulder then "Left" else "Right"
	local other = if arm == "Left" then "Right" else "Left"
	check(jlive, "a punch in the air should be live in its active window")
	check(jp[arm .. "Shoulder"].X > 45, "air punch: the punching arm should come up", tostring(jp[arm .. "Shoulder"]))
	check(jp[other .. "Shoulder"].Magnitude < 1e-6, "air punch: the other arm stays down", tostring(jp[other .. "Shoulder"]))
	check(state.hipYaw == 0 and state.moveLegs == nil, "air punch: no hip turn, the balance doesn't own the legs up there")
	inLimits(jp, "air punch")

	-- a jump kick: the kicking leg goes out as keyed, the other tucks up under the body
	for _, id in { "Brawler.FrontKick", "Kicker.HighKick", "Kicker.Roundhouse", "Boxer.ToeKick" } do
		local kick = Styles2.FindMove(id)
		state.move = kick
		local peak, peakT = -math.huge, 0
		for i = 0, 60 do
			local t = i / 60 * MoveRunner.Duration(kick)
			local mp = MoveRunner.Sample(kick, t)
			local lift = mp.RightHip and FighterPoser.LegLift(mp.RightHip) or -math.huge
			if lift > peak then
				peak, peakT = lift, t
			end
		end
		state.moveTime = peakT
		local kp = FighterPoser.Compute(state, 1 / 60)
		local mp = MoveRunner.Sample(kick, peakT)
		check((kp.RightHip - mp.RightHip).Magnitude < 1e-6, id .. " in the air: the kicking leg follows the move")
		check(kp.LeftHip.X > 30 and kp.LeftKnee.X < -60, id .. " in the air: the other leg should tuck", tostring(kp.LeftHip), tostring(kp.LeftKnee))
		check(kp.Waist.X > 0, id .. " in the air: lean back into the kick")
		inLimits(kp, id .. " in the air")
		-- spinning keeps the legs open instead (a split kick)
		local sk = spin(Vector2.new(1, 0), 0.5)
		state.moveTime = peakT
		sk = FighterPoser.Compute(state, 1 / 60)
		check(sk.LeftHip.X < 0, id .. " while flipping: the other leg should split back, not tuck", tostring(sk.LeftHip))
		inLimits(sk, id .. " split kick")
		spin(Vector2.zero, 1)
	end
	state.move = jab
	state.moveTime = 0.1
	-- landing: back to the normal pose
	state.air = false
	state.move = nil
	local standing = FighterPoser.Compute(state, 1 / 60)
	if (standing.RightShoulder - Styles2.HandsDown.RightShoulder).Magnitude > 3 then
		print("after landing the hands should be back down by the sides", tostring(standing.RightShoulder))
		bad += 1
	end
	-- spin signs (written out: CFrame.Angles(x, 0, z) = Rx(x) * Rz(z))
	local function rx(a, v)
		local c, s = math.cos(a), math.sin(a)
		return Vector3.new(v.X, c * v.Y - s * v.Z, s * v.Y + c * v.Z)
	end
	local function rz(a, v)
		local c, s = math.cos(a), math.sin(a)
		return Vector3.new(c * v.X - s * v.Y, s * v.X + c * v.Y, v.Z)
	end
	local up = Vector3.new(0, 1, 0)
	local w = rx(-0.3, up) -- W: flip.X = 1 -> Angles(-turn, 0, 0)
	local d = rz(-0.3, up) -- D: flip.Y = 1 -> Angles(0, 0, -turn)
	if not (w.Z < -0.2 and math.abs(w.X) < 1e-9) then
		print("W should tip the head forward (-Z)", tostring(w))
		bad += 1
	end
	if not (d.X > 0.2 and math.abs(d.Z) < 1e-9) then
		print("D should tip the head to the right (+X)", tostring(d))
		bad += 1
	end
	-- the jump clears the floor by a few studs (up to about head height x 3) and comes down in
	-- under a second and a half
	local g = 108
	local height = Config.JumpVelocity ^ 2 / (2 * g)
	local air = 2 * Config.JumpVelocity / g
	if height < 3 or height > 18 or air > 1.5 then
		print("jump height / airtime off", height, air)
		bad += 1
	end
	if Config.JumpLandGrace + air > 3 then
		print("the server's fall grace after a jump is too long")
		bad += 1
	end
	-- a held flip starts slow and speeds up (doubling every FlipDoubleTime, as Balance's air mode
	-- does): the first tenth of a second barely turns, the whole jump turns most of a flip to
	-- about one and a half
	local turned, early, t, dt = 0, 0, 0, 1 / 240
	while t < air do
		local speed = math.min(Config.FlipSpeed * 2 ^ (t / Config.FlipDoubleTime), math.max(Config.FlipSpeed, Config.FlipMaxSpeed))
		turned += speed * dt
		t += dt
		if t <= 0.1 then
			early = turned
		end
	end
	if early > 25 then
		print("a flip doesn't start slow", early)
		bad += 1
	end
	if turned < 200 or turned > 560 then
		print("a held flip in one jump isn't most of a turn to one and a half", turned)
		bad += 1
	end
	failures += bad
	if bad == 0 then
		print(string.format("jump flip ok (%.1f studs, %.2f s up, flip %d deg/s rising to %d: %d deg in the first 0.1 s, %d in a jump)", height, air, Config.FlipSpeed, Config.FlipMaxSpeed, early, turned))
	end
end

-- the spin pool: 50 distinct moves, each with an icon, a rarity and a description; each plays
-- (active frames, except Hop Back and Slip which only move you); spins never give a move you own
do
	local MovePool = shim.require("MovePool")
	local MoveRunner = shim.require("MoveRunner")
	local bad = 0
	local seen = {}
	local byRarity = {}
	for _, move in MovePool.List do
		local id = move.id
		if seen[id] then
			print(`pool: {id} twice`)
			bad += 1
		end
		seen[id] = true
		if not (move.icon and Icons.ById[move.icon]) then
			print(`pool: {id} has no valid icon ({tostring(move.icon)})`)
			bad += 1
		end
		local rarity = MovePool.Rarity[id]
		if not (rarity and MovePool.RarityColor[rarity] and MovePool.Weights[rarity]) then
			print(`pool: {id} has no rarity`)
			bad += 1
		else
			byRarity[rarity] = (byRarity[rarity] or 0) + 1
		end
		if type(MovePool.Desc[id]) ~= "string" or #MovePool.Desc[id] < 8 then
			print(`pool: {id} has no description`)
			bad += 1
		end
		if MovePool.Find(id) ~= move then
			print(`pool: Find({id}) doesn't give it back`)
			bad += 1
		end
		local stats = MoveMath.Analyze(move)
		if id ~= "Move.HopBack" and id ~= "Boxer.Slip" and not MoveRunner.FirstActive(move) then
			print(`pool: {id} never goes live`)
			bad += 1
		end
		if not (stats.duration > 0.2 and stats.duration < 2) then
			print(`pool: {id} lasts {stats.duration} s`)
			bad += 1
		end
		if move.trip and move.trip ~= "Legs" and move.trip ~= "Any" then
			print(`pool: {id} trips {move.trip}?`)
			bad += 1
		end
	end
	if #MovePool.List ~= 50 then
		print(`pool: {#MovePool.List} moves, want 50`)
		bad += 1
	end
	for _, r in MovePool.Rarities do
		if not byRarity[r] then
			print(`pool: no {r} moves`)
			bad += 1
		end
	end
	-- spins: only unowned moves, rarer ones less often; nothing left: nil
	local owned = {}
	local seq = 0
	local function rand()
		seq = (seq * 16807 + 12345) % 2147483647
		return seq / 2147483647
	end
	for _ = 1, #MovePool.List do
		local id = MovePool.Pick(owned, rand)
		if not id or owned[id] then
			print(`pool: spin gave {tostring(id)} (owned or nothing)`)
			bad += 1
			break
		end
		owned[id] = true
	end
	if MovePool.Pick(owned, rand) ~= nil then
		print("pool: a spin with everything owned should give nothing")
		bad += 1
	end
	local counts = {}
	for _ = 1, 4000 do
		local id = MovePool.Pick({}, rand)
		local r = id and MovePool.Rarity[id]
		if r then
			counts[r] = (counts[r] or 0) + 1
		end
	end
	if not ((counts.Common or 0) > (counts.Rare or 0) and (counts.Rare or 0) > (counts.Epic or 0) and (counts.Epic or 0) > (counts.Legendary or 0)) then
		print(`pool: spin odds out of order (C {counts.Common} R {counts.Rare} E {counts.Epic} L {counts.Legendary})`)
		bad += 1
	end
	-- spins in the moves: a full turn ends facing front, a part turn swings back
	for _, id in { "Move.TornadoKick", "Move.SpinningBackfist", "Move.SideKick" } do
		local move = MovePool.ById[id]
		local dur = MoveRunner.Duration(move)
		local first, last = MoveRunner.FirstActive(move), MoveRunner.LastActiveEnd(move)
		local endYaw = MovePool.SpinYaw(move, dur - 1e-3, first, last, dur)
		local full = math.abs(move.spin) >= 360
		local want = if full then move.spin else 0
		if math.abs(endYaw - want) > 2 then
			print(`pool: {id} ends turned {endYaw}, want {want}`)
			bad += 1
		end
		local mid = MovePool.SpinYaw(move, last or dur * 0.6, first, last, dur)
		if math.abs(mid) < math.abs(move.spin) * 0.9 then
			print(`pool: {id} only turned {mid} by the end of its strike`)
			bad += 1
		end
	end
	failures += bad
	if bad == 0 then
		print(`spin pool ok ({#MovePool.List} moves; C {byRarity.Common} R {byRarity.Rare} E {byRarity.Epic} L {byRarity.Legendary}; 4000 spins C {counts.Common} R {counts.Rare} E {counts.Epic} L {counts.Legendary})`)
	end
end

-- builds: every roll within bounds, a common roll evens out, rarer tiers add their bonus;
-- anything saved gets cleaned up
do
	local Builds = shim.require("Builds")
	local bad = 0
	local seq = 7
	local function rand()
		seq = (seq * 48271) % 2147483647
		return seq / 2147483647
	end
	local bonus = {}
	for _, tier in Builds.Tiers do
		bonus[tier.name] = tier.bonus
	end
	local tiers = {}
	for _ = 1, 2000 do
		local b = Builds.Roll(rand)
		local sum = 0
		for _, stat in Builds.Stats do
			local v = b[stat.id]
			if type(v) ~= "number" or v ~= math.floor(v) or math.abs(v) > Builds.Max then
				print(`build: {stat.id} = {tostring(v)}`)
				bad += 1
			end
			sum += v
		end
		if bonus[b.tier] == nil then
			print(`build: tier {tostring(b.tier)}`)
			bad += 1
		elseif sum > bonus[b.tier] or sum < bonus[b.tier] - 3 then
			-- (the bonus can be clipped by the cap, never exceeded)
			print(`build: {b.tier} build sums to {sum}`)
			bad += 1
		end
		if b.tier == "Common" and sum ~= 0 then
			print(`build: a common build should even out (sum {sum})`)
			bad += 1
		end
		tiers[b.tier] = (tiers[b.tier] or 0) + 1
		local fx = Builds.Effects(b)
		for k, v in fx do
			local ok = if k == "reach" then math.abs(v) <= 1.5 else (v > 0.29 and v < 2.5)
			if not ok then
				print(`build: effect {k} = {v}`)
				bad += 1
			end
		end
	end
	local clean = Builds.Sanitize({ Strength = 99, Speed = -99, Weight = "x", Reach = 1.4, tier = "Mythic" })
	if clean.Strength ~= Builds.Max or clean.Speed ~= -Builds.Max or clean.Weight ~= 0 or clean.Reach ~= 1 or clean.tier ~= "Common" then
		print("build: Sanitize didn't clamp a bad save")
		bad += 1
	end
	local plain = Builds.Effects(Builds.Plain())
	for k, v in plain do
		if math.abs(v - (if k == "reach" then 0 else 1)) > 1e-9 then
			print(`build: a plain build changes {k} ({v})`)
			bad += 1
		end
	end
	local strong = Builds.Effects(Builds.Sanitize({ Strength = 3, Speed = -3 }))
	if not (strong.muscle > 1 and strong.speed < 1) then
		print("build: strength should be stronger, slow should be slower")
		bad += 1
	end
	failures += bad
	if bad == 0 then
		print(`builds ok (2000 rolls: C {tiers.Common} R {tiers.Rare} E {tiers.Epic} L {tiers.Legendary})`)
	end
end

-- points: +20 knock out, +30 kill, +50 headshot, kept per life; points never give spins.
-- Move spins come from killstreaks: the StreakFirst-th kill in one life, then every StreakEvery
-- after it (3, 5, 7...)
do
	local Points = shim.require("Points")
	local bad = 0
	local life = 0
	for i = 1, 3 do
		local a = Points.Award("KnockOut", false, life)
		life = a.life
		if a.title ~= "KNOCKED OUT" or a.points ~= Config.Points.KnockOut then
			print(`points: knockout {i} gave {a.title} {a.points}`)
			bad += 1
		end
		if (a :: any).spins ~= nil then
			print("points: points shouldn't give spins any more")
			bad += 1
		end
	end
	if life ~= 3 * Config.Points.KnockOut then
		print(`points: three knockouts left {life} points this life`)
		bad += 1
	end
	local kill = Points.Award("Kill", true, 0)
	if kill.title ~= "KILLED" or kill.points ~= Config.Points.Kill + Config.Points.Headshot or #kill.lines ~= 2 then
		print(`points: a headshot kill gave {kill.title} {kill.points} ({#kill.lines} lines)`)
		bad += 1
	end
	local streak = {}
	local total = 0
	for kills = 1, 9 do
		local n = Points.StreakSpins(kills)
		total += n
		if n > 0 then
			table.insert(streak, kills)
		end
	end
	local want = { Config.StreakFirst }
	for k = Config.StreakFirst + Config.StreakEvery, 9, Config.StreakEvery do
		table.insert(want, k)
	end
	if table.concat(streak, ",") ~= table.concat(want, ",") then
		print(`points: killstreak spins at {table.concat(streak, ",")} (want {table.concat(want, ",")})`)
		bad += 1
	end
	if Points.StreakSpins(0) ~= 0 or Points.StreakSpins(Config.StreakFirst - 1) ~= 0 then
		print("points: no spin before the streak starts")
		bad += 1
	end
	failures += bad
	if bad == 0 then
		print(`points ok (headshot kill = {kill.points}; a 9-kill streak = {total} spins at kills {table.concat(streak, ", ")})`)
	end
end

-- builds shape the body: Height makes it taller, Weight wider, inside Body's limits
do
	local Builds = shim.require("Builds")
	local Body = shim.require("Body")
	local bad = 0
	local tall = Builds.Effects(Builds.Sanitize({ Height = Builds.Max }))
	local short = Builds.Effects(Builds.Sanitize({ Height = -Builds.Max }))
	local heavy = Builds.Effects(Builds.Sanitize({ Weight = Builds.Max }))
	if not (tall.height > 1 and short.height < 1 and heavy.width > 1 and tall.width == 1) then
		print(`body: height {short.height}..{tall.height}, width {heavy.width}`)
		bad += 1
	end
	for _, fx in { tall, short, heavy } do
		if fx.height < Body.MinScale or fx.height > Body.MaxScale or fx.width < Body.MinScale or fx.width > Body.MaxScale then
			print("body: a build outside the body's limits")
			bad += 1
		end
	end
	local d1, d2 = Body.Dims(1, 1), Body.Dims(tall.height, 1)
	if not (d2.rootHeight > d1.rootHeight and math.abs(d1.rootHeight - Body.RootHeight) < 1e-6) then
		print(`body: root height {d1.rootHeight} -> {d2.rootHeight}`)
		bad += 1
	end
	failures += bad
	if bad == 0 then
		print(string.format("body scale ok (height x%.2f..x%.2f, width up to x%.2f)", short.height, tall.height, heavy.width))
	end
end

-- floor slams: a launched body slammed down hurts by its mass and how fast it came down; tipping
-- over hurts less than the hit that tipped it
do
	local Impact = shim.require("Impact")
	local M = Config.FullPowerMass
	local bad = 0
	local tip = Impact.FloorSlamDamage(M, 25)
	local below = Impact.FloorSlamDamage(M, Config.FloorSlamMinSpeed - 1)
	local low = Impact.FloorSlamDamage(M, Config.FloorSlamMinSpeed)
	local jump = Impact.FloorSlamDamage(M, Config.JumpVelocity) -- (dropped from the top of a jump, or a jump slam)
	local huge = Impact.FloorSlamDamage(M, 500)
	if below ~= 0 or low <= 0 or jump <= low or tip >= Config.KnockdownHit or huge > Config.MaxHitDamage then
		print(`floor slam: below the gate {below}, slowest {low}, tipping {tip}, from a jump {jump}, huge {huge}`)
		bad += 1
	end
	if jump < Config.KnockdownHit then
		print(`floor slam: a jump slam ({jump}) should knock down (at {Config.KnockdownHit})`)
		bad += 1
	end
	if Impact.FloorSlamDamage(M * 1.5, Config.JumpVelocity) <= jump then
		print("floor slam: a heavier body should slam harder")
		bad += 1
	end
	if Config.LethalFall <= Config.FallSafeHeight or Config.LethalFall > 22 then
		print("floor slam: a fall off the roof (22 studs) should kill; a normal fall shouldn't")
		bad += 1
	end
	failures += bad
	if bad == 0 then
		print(string.format("floor slams ok (tipping over %.0f, from a jump %.0f; falls of %d+ studs kill)", tip, jump, Config.LethalFall))
	end
end

-- analytics funnels (shared/Funnels): the onboarding steps line up with the tutorial's ten, the
-- named steps sit where the server logs them, and a client can only report steps that exist
do
	local Funnels = shim.require("Funnels")
	local bad = 0
	local O = Funnels.Onboarding
	if Funnels.TutorialFirst + Funnels.TutorialSteps ~= Funnels.TutorialDone or O[Funnels.TutorialDone] ~= "Tutorial finished" then
		print("funnels: the tutorial's steps don't end at 'Tutorial finished'")
		bad += 1
	end
	if O[1] ~= "Joined" or O[2] ~= "Tutorial started" or O[Funnels.FirstKnockout] ~= "First knockout" or #O ~= Funnels.FirstKnockout then
		print("funnels: the onboarding steps the server logs by number have moved")
		bad += 1
	end
	for funnel, steps in Funnels.FromClient do
		local all = Funnels.Recurring[funnel]
		for step in steps do
			if not all or not table.find(all, step) then
				print(`funnels: a client may report {funnel}/{step}, which isn't a step`)
				bad += 1
			end
		end
		if all and steps[all[#all]] then
			print(`funnels: a client may not report {funnel}'s last step (the purchase or the result)`)
			bad += 1
		end
	end
	-- Playtime: Joined, then a step per minute mark, none further apart than a session lasts
	local P = Funnels.Recurring.Playtime
	local last = 0
	for i, m in Funnels.PlaytimeMinutes do
		if m <= last or (m - last) * 60 >= Funnels.SessionTime or P[i + 1] ~= `{m} min` then
			print(`funnels: playtime's {m} min mark is out of order, too far after the last or misnamed`)
			bad += 1
		end
		last = m
	end
	if P[1] ~= "Joined" or #P ~= #Funnels.PlaytimeMinutes + 1 then
		print("funnels: playtime doesn't start at Joined")
		bad += 1
	end
	-- the server-only funnels: a client reports none of their steps
	for _, funnel in { "Playtime", "Fight", "MapVote" } do
		if Funnels.FromClient[funnel] then
			print(`funnels: a client may report {funnel}, which only the server sees`)
			bad += 1
		end
	end
	-- the server logs these steps by name
	for funnel, names in { Fight = { "In the arena", "Landed a hit", "Knocked someone down", "Knocked someone out", "Killstreak of 3" }, MapVote = { "Shown", "Voted" }, Build = { "Opened", "Rolled", "Rolled again" }, Codes = { "Opened", "Redeemed" }, Daily = { "Offered", "Shown", "Claimed" } } do
		local all = Funnels.Recurring[funnel]
		if not all or table.concat(all, "|") ~= table.concat(names, "|") then
			print(`funnels: {funnel}'s steps have moved from where the server logs them`)
			bad += 1
		end
	end
	failures += bad
	if bad == 0 then
		local n = 0
		for _ in Funnels.Recurring do
			n += 1
		end
		print(`funnels ok ({#O} onboarding steps, {n} recurring funnels, {#P} playtime steps)`)
	end
end

-- the daily reward (shared/Daily, Config.DailyRewards): the streak goes up a day at a time, a
-- missed day starts it over, a second claim the same day is refused, and Day 7 comes round again
do
	local Daily = shim.require("Daily")
	local bad = 0
	local function expect(what: string, got: any, want: any)
		if got ~= want then
			print(`daily: {what}: got {tostring(got)}, want {tostring(want)}`)
			bad += 1
		end
	end
	local R = Config.DailyRewards
	expect("seven days", #R, 7)
	for i, r in R do
		local spins, cash = r.spins or 0, r.cash or 0
		if spins < 0 or cash < 0 or spins + cash <= 0 or spins ~= math.floor(spins) or cash ~= math.floor(cash) then
			print(`daily: day {i} pays nothing (or a fraction)`)
			bad += 1
		end
	end
	if (R[7].spins or 0) < (R[3].spins or 0) or (R[7].cash or 0) < (R[1].cash or 0) then
		print("daily: Day 7 isn't the best day")
		bad += 1
	end
	local T0 = 20000 -- a day number
	-- never claimed: Day 1, due
	local s, ok = Daily.Status(0, 0, T0)
	expect("first ever: streak", s, 1)
	expect("first ever: due", ok, true)
	-- claimed yesterday on Day 3: Day 4, due
	s, ok = Daily.Status(T0 - 1, 3, T0)
	expect("next day: streak", s, 4)
	expect("next day: due", ok, true)
	-- claimed today already: not due, the streak as it is
	s, ok = Daily.Status(T0, 4, T0)
	expect("same day: streak", s, 4)
	expect("same day: due", ok, false)
	-- missed a day: back to Day 1
	s, ok = Daily.Status(T0 - 2, 6, T0)
	expect("missed a day: streak", s, 1)
	expect("missed a day: due", ok, true)
	-- a last claim in the future (a clock that jumped): treated as had today, nothing paid twice
	s, ok = Daily.Status(T0 + 3, 2, T0)
	expect("future claim: due", ok, false)
	-- the week goes round
	expect("index of day 1", Daily.Index(1), 1)
	expect("index of day 7", Daily.Index(7), 7)
	expect("index of day 8", Daily.Index(8), 1)
	expect("index of day 15", Daily.Index(15), 1)
	expect("index of streak 0", Daily.Index(0), 1)
	expect("reward of day 9", Daily.Reward(9), R[2])
	-- UTC days and the countdown
	expect("today", Daily.Today(T0 * 86400 + 5), T0)
	expect("today at the last second", Daily.Today(T0 * 86400 + 86399), T0)
	expect("seconds left at midnight", Daily.SecondsLeft(T0 * 86400), 86400)
	expect("seconds left a second before", Daily.SecondsLeft(T0 * 86400 + 86399), 1)
	-- a week of claims, one a day, then a missed day
	local last, streak, paid = 0, 0, 0
	for day = T0, T0 + 8 do
		local st, due = Daily.Status(last, streak, day)
		if due then
			last, streak = day, st
			local r = Daily.Reward(st)
			paid += (r.cash or 0)
		end
		local _, again = Daily.Status(last, streak, day)
		if again then
			print(`daily: day {day - T0 + 1} could be claimed twice`)
			bad += 1
		end
	end
	expect("nine days in a row: streak", streak, 9)
	local st2 = Daily.Status(last, streak, T0 + 10)
	expect("after a missed day", st2, 1)
	failures += bad
	if bad == 0 then
		print(`daily ok ({#R} days, {paid} cash over nine days in a row)`)
	end
end

if failures > 0 then error(failures .. " failures") end
print("ALL TESTS PASSED")

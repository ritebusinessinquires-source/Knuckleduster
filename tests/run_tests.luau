
local shim = loadmodule("tests/shim.luau", setmetatable({}, { __index = _G }))("src/shared")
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
assert(#Styles.SlotKeys == 4 and Styles.SlotKeys[1] == "E" and Styles.SlotKeys[4] == "C", "hotbar keys are E R T C")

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
local m = copy(); m.keyframes[2].t = 0.05; expectFail("short windup", m)
m = copy(); m.cooldown = 0.1; expectFail("cooldown", m)
m = copy(); m.keyframes = { m.keyframes[1] }; expectFail("1 keyframe", m)
m = copy(); m.keyframes[5].t = 2.5; expectFail("too long", m)
m = copy(); m.name = "   "; expectFail("blank name", m)
m = copy(); m.hand = "Tail"; expectFail("bad hand", m)
m = copy(); m.keyframes[3].pose.Spine = Vector3.new(1, 2, 3); expectFail("bad joint", m)
m = copy(); for i = 2, 4 do m.keyframes[i].active = true end; m.keyframes[4].t = 0.6; m.keyframes[5].t = 1.0; expectFail("long active", m)
m = MoveCodec.Decode(MoveCodec.Encode(Styles.FindMove("Grappler.Clothesline"))); m.lunge = 40; m.keyframes[3].t = 0.5; m.keyframes[4].t = 0.7; expectFail("power budget", m)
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

-- hands rest down, also while attacking: a move moves only the joints it keys (the other arm
-- stays down), the guard raises both while it's held and they drop the moment it's let go
do
	local FighterPoser = shim.require("FighterPoser")
	local Styles2 = shim.require("Styles")
	for _, style in Styles2.List do
		local state = FighterPoser.NewState(style)
		local idle = FighterPoser.Compute(state, 1 / 60)
		assert(idle.RightShoulder.X < 20 and idle.RightElbow.X < 30, `{style.id}: hands down when idle`)
		state.guarding = true
		local guard = FighterPoser.Compute(state, 1 / 60)
		assert(guard.RightShoulder.X > 50, `{style.id}: guard raises the fists`)
		state.guarding = false
		local after = FighterPoser.Compute(state, 1 / 60)
		assert(after.RightShoulder.X < 20, `{style.id}: hands drop as soon as the guard ends`)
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

-- damage from punch speed: straight at first, always rising, never past the cap; knockback follows
do
	local HitMath = shim.require("HitMath")
	local prev = 0
	for speed = 0, 400, 2 do
		local d = HitMath.Damage(speed, 1.6)
		assert(d >= prev, "damage rises with speed")
		assert(d < Config.MaxHitDamage, "damage stays under the cap")
		if speed > 0 then
			assert(d > prev, "every bit of extra speed adds damage")
		end
		prev = d
	end
	assert(math.abs(HitMath.Damage(20, 1) - 20 * Config.DamageScale) < 1e-6, "slow punches: speed x scale")
	assert(HitMath.Damage(0 / 0, 1) == 0 and HitMath.Damage(-5, 1) == 0, "bad speeds do nothing")
	assert(HitMath.Knockback(HitMath.Damage(80, 1)) > HitMath.Knockback(HitMath.Damage(40, 1)), "faster punches knock back further")
	print("hit math ok")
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
-- straight down, chest and head square, even if a move or the guard was up), and the spin signs
-- Balance uses tip the head the way the key says (W forward = -Z, D right = +X)
do
	local FighterPoser = shim.require("FighterPoser")
	local Styles2 = shim.require("Styles")
	local bad = 0
	local state = FighterPoser.NewState(Styles2.ById[Styles2.Default])
	state.air = true
	state.guarding = true
	state.move = Styles2.FindMove("Boxer.Jab")
	state.moveTime = 0.1
	state.hipYaw = 12
	local pose, _, live = FighterPoser.Compute(state, 1 / 60)
	local knee = Config.FlipKneeBend
	for _, joint in { "RightShoulder", "LeftShoulder", "RightElbow", "LeftElbow", "Waist", "Neck" } do
		local v = pose[joint]
		if not v or v.Magnitude > 1e-6 then
			print("air pose: " .. joint .. " should be in the default pose", v and tostring(v))
			bad += 1
		end
	end
	for _, side in { "Right", "Left" } do
		local hip, kn = pose[side .. "Hip"], pose[side .. "Knee"]
		if not hip or not kn or math.abs(hip.X - knee * 0.5) > 1e-6 or math.abs(kn.X + knee) > 1e-6 or hip.Y ~= 0 or hip.Z ~= 0 then
			print("air pose: " .. side .. " leg should bend slightly", hip and tostring(hip), kn and tostring(kn))
			bad += 1
		end
	end
	for joint, v in pose do
		if JointLimits.IsJoint(joint) and (JointLimits.Clamp(joint, v) - v).Magnitude > 0.5 then
			print("air pose outside joint limits", joint, tostring(v))
			bad += 1
		end
	end
	if knee <= 0 or knee > 45 then
		print("air knee bend should be slight", knee)
		bad += 1
	end
	if live or state.hipYaw ~= 0 or state.moveLegs ~= nil then
		print("air pose: no live move, no hip turn, legs not animated by a move")
		bad += 1
	end
	-- landing: back to the normal pose
	state.air = false
	state.move = nil
	state.guarding = false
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
	-- the jump clears the floor by a few studs and comes down in under a second and a half
	local g = 108
	local height = Config.JumpVelocity ^ 2 / (2 * g)
	local air = 2 * Config.JumpVelocity / g
	if height < 3 or height > 12 or air > 1.5 then
		print("jump height / airtime off", height, air)
		bad += 1
	end
	if Config.JumpLandGrace + air > 3 then
		print("the server's fall grace after a jump is too long")
		bad += 1
	end
	failures += bad
	if bad == 0 then
		print(string.format("jump flip ok (%.1f studs, %.2f s up, %d deg/s spin)", height, air, Config.FlipSpeed))
	end
end

if failures > 0 then error(failures .. " failures") end
print("ALL TESTS PASSED")

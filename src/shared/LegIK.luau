--!strict
-- Two-bone leg IK for the balance controller (Balance.luau), kept free of Roblox services so the
-- tests can run it.
--
-- Joint conventions (R15, Euler XYZ = Rx * Ry * Rz, rest pose = legs hanging straight down the
-- hip joint's -Y): the hip's +X swings the thigh forward (-Z), +Z swings it toward +X; the knee's
-- -X bends the shin backward. So with no hip twist the thigh points along
--   (sin rz, -cos rz cos rx, -cos rz sin rx)
-- and the knee bends in the thigh's own Y/Z plane.

local LegIK = {}

-- Hip (rx, rz) and knee flex (all radians, flex >= 0) that put the ankle at `d`: the ankle
-- relative to the hip pivot, in the hip joint's frame. Out-of-reach targets straighten the leg
-- toward them; targets too close fold it as far as it goes. Returns the reach actually used.
-- There is no hip twist, so a deeply folded leg can't put the foot far out to the side (the
-- standing legs never fold that far: the pelvis stays well above the ankles).
function LegIK.Solve(d: Vector3, thigh: number, shin: number): (number, number, number, number)
	local len = d.Magnitude
	local dir = if len > 1e-4 then d / len else Vector3.new(0, -1, 0)
	local reach = math.clamp(len, math.abs(thigh - shin) + 0.05, (thigh + shin) * 0.999)
	local t = dir * reach
	-- knee: law of cosines (flex 0 = straight)
	local cosF = (reach * reach - thigh * thigh - shin * shin) / (2 * thigh * shin)
	local flex = math.acos(math.clamp(cosF, -1, 1))
	-- the leg's own frame: ankle at (0, wy, wz) once the knee bends
	local wy = -thigh - shin * math.cos(flex)
	local wz = shin * math.sin(flex)
	-- hip roll (rz) from the sideways part: t.x = -wy * sin rz
	local a = -wy
	local rz = if a > 1e-4 then math.asin(math.clamp(t.X / a, -1, 1)) else 0
	-- hip pitch (rx): rotate (b, wz) in the Y/Z plane onto (t.y, t.z)
	local b = wy * math.cos(rz)
	local rx = math.atan2(t.Z, t.Y) - math.atan2(wz, b)
	-- wrap to (-pi, pi]
	rx = (rx + math.pi) % (2 * math.pi) - math.pi
	return rx, rz, flex, reach
end

-- Forward kinematics for the same convention (used by the tests): ankle position relative to the
-- hip pivot for hip (rx, rz) and knee flex.
function LegIK.Ankle(rx: number, rz: number, flex: number, thigh: number, shin: number): Vector3
	local wy = -thigh - shin * math.cos(flex)
	local wz = shin * math.sin(flex)
	-- Rz then Rx applied to (0, wy, wz)
	local x = -wy * math.sin(rz)
	local y = wy * math.cos(rz)
	local z = wz
	return Vector3.new(x, y * math.cos(rx) - z * math.sin(rx), y * math.sin(rx) + z * math.cos(rx))
end

-- Height above the ankles that a hip can sit at with its foot `r` studs away sideways and the
-- leg at most `extend` (0..1) of its full length.
function LegIK.HipHeight(r: number, thigh: number, shin: number, extend: number): number
	local l = (thigh + shin) * extend
	return math.sqrt(math.max(0, l * l - r * r))
end

return LegIK

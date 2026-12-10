
local shim = loadmodule("tests/shim.luau", setmetatable({}, { __index = _G }))("src/shared")
local Vector3 = shim.Vector3
local Styles = shim.require("Styles")
local MoveValidator = shim.require("MoveValidator")
local MoveMath = shim.require("MoveMath")
local MoveCodec = shim.require("MoveCodec")
local Config = shim.require("Config")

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
	assert(count >= 6 and count <= 8, style.id .. " should have 6 to 8 moves")
end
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

if failures > 0 then error(failures .. " failures") end
print("ALL TESTS PASSED")

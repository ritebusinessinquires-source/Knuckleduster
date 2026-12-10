--!strict
-- Move validation rules from the GDD. Runs on the client for instant inline feedback in the
-- editor and on the server (authoritative) on save, on load and before any move is used.
-- The name text filter is applied separately on the server (TextService).

local Types = require(script.Parent.Types)
local Config = require(script.Parent.Config)
local JointLimits = require(script.Parent.JointLimits)
local MoveMath = require(script.Parent.MoveMath)
local MoveRunner = require(script.Parent.MoveRunner)
local Icons = require(script.Parent.Icons)

type Move = Types.Move
type Keyframe = Types.Keyframe

local MoveValidator = {}

local V = Config.Validation
local HANDS = { Left = true, Right = true, Kick = true }
local STRIKERS = { Head = true, Torso = true }
local EASES = { Linear = true, Sine = true, Quad = true, Back = true }

local function isNum(v: any): boolean
	return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

-- Rebuilds a move from untrusted input, keeping only known fields with the right types.
-- Returns nil and a reason if the shape is wrong. Joint angles are clamped, not rejected.
function MoveValidator.Sanitize(raw: any): (Move?, string?)
	if type(raw) ~= "table" then
		return nil, "Move data is missing."
	end
	if type(raw.name) ~= "string" then
		return nil, "Move needs a name."
	end
	if not HANDS[raw.hand] then
		return nil, "Pick Left, Right or Kick for the striking limb."
	end
	if raw.striker ~= nil and not STRIKERS[raw.striker] then
		return nil, "Unknown striker."
	end
	if not isNum(raw.cooldown) then
		return nil, "Cooldown must be a number."
	end
	if raw.lunge ~= nil and not isNum(raw.lunge) then
		return nil, "Lunge must be a number."
	end
	if type(raw.keyframes) ~= "table" then
		return nil, "Move needs keyframes."
	end
	local count = 0
	for _ in raw.keyframes do
		count += 1
	end
	if count > V.MaxKeyframes then
		return nil, `Use at most {V.MaxKeyframes} keyframes.`
	end
	local keyframes: { Keyframe } = {}
	for i = 1, count do
		local k = raw.keyframes[i]
		if type(k) ~= "table" or not isNum(k.t) or type(k.pose) ~= "table" then
			return nil, `Keyframe {i} is malformed.`
		end
		local pose = {}
		local joints = 0
		for joint, angles in k.pose do
			if type(joint) ~= "string" or not JointLimits.IsJoint(joint) then
				return nil, `Keyframe {i} has an unknown joint.`
			end
			if typeof(angles) ~= "Vector3" then
				return nil, `Keyframe {i} has bad angles for {joint}.`
			end
			pose[joint] = JointLimits.Clamp(joint, angles)
			joints += 1
		end
		if joints > #JointLimits.Joints then
			return nil, `Keyframe {i} has too many joints.`
		end
		local strength = k.strength
		if strength ~= nil and not isNum(strength) then
			return nil, `Keyframe {i} strength must be a number.`
		end
		local ease = k.ease
		if ease ~= nil and not EASES[ease] then
			ease = nil
		end
		table.insert(keyframes, {
			t = math.floor(k.t * 1000 + 0.5) / 1000,
			pose = pose,
			active = k.active == true,
			strength = if strength ~= nil then math.clamp(strength, 0, 1) else nil,
			ease = ease,
		})
	end
	local move: Move = {
		id = if type(raw.id) == "string" then string.sub(raw.id, 1, 40) else "",
		name = string.sub(raw.name, 1, V.MaxNameLength * 4),
		author = if isNum(raw.author) then raw.author else 0,
		hand = raw.hand,
		keyframes = keyframes,
		cooldown = raw.cooldown,
		version = Config.SchemaVersion,
		lunge = raw.lunge,
		striker = raw.striker,
		code = if type(raw.code) == "string" then string.sub(raw.code, 1, 12) else nil,
		icon = if type(raw.icon) == "string" and Icons.ById[raw.icon] then raw.icon else nil,
	}
	return move, nil
end

-- Checks the GDD rules on an already sanitized move. Returns ok, reason, stats.
function MoveValidator.Check(move: Move): (boolean, string?, MoveMath.Stats?)
	local name = move.name:gsub("^%s+", ""):gsub("%s+$", "")
	if #name == 0 then
		return false, "Give the move a name."
	end
	if utf8.len(name) == nil or (utf8.len(name) :: number) > V.MaxNameLength then
		return false, `Names are at most {V.MaxNameLength} characters.`
	end
	local kfs = move.keyframes
	if #kfs < V.MinKeyframes or #kfs > V.MaxKeyframes then
		return false, `Moves need {V.MinKeyframes} to {V.MaxKeyframes} keyframes.`
	end
	if math.abs(kfs[1].t) > 1e-6 then
		return false, "The first keyframe must be at 0 s."
	end
	for i = 2, #kfs do
		if kfs[i].t - kfs[i - 1].t < 0.02 then
			return false, `Keyframes {i - 1} and {i} are too close together (min 0.02 s).`
		end
	end
	local duration = MoveRunner.Duration(move)
	if duration < V.MinDuration - 1e-6 or duration > V.MaxDuration + 1e-6 then
		return false, `Total duration must be {V.MinDuration} to {V.MaxDuration} s (now {string.format("%.2f", duration)} s).`
	end
	local first = MoveRunner.FirstActive(move)
	if first and first < V.MinWindup - 1e-6 then
		return false, `Wind up for at least {V.MinWindup} s before the first active frame.`
	end
	local active = MoveRunner.ActiveTime(move)
	if active > V.MaxActive + 1e-6 then
		return false, `Active window is {string.format("%.2f", active)} s; the limit is {V.MaxActive} s.`
	end
	if move.cooldown < V.MinCooldown - 1e-6 or move.cooldown > V.MaxCooldown then
		return false, `Cooldown must be {V.MinCooldown} to {V.MaxCooldown} s.`
	end
	local lunge = move.lunge or 0
	if lunge < V.MinLunge or lunge > V.MaxLunge then
		return false, `Lunge must be {V.MinLunge} to {V.MaxLunge}.`
	end
	local stats = MoveMath.Analyze(move)
	if stats.budget > V.PowerBudget then
		return false,
			`Too strong: power {math.floor(stats.budget)} is over the cap of {V.PowerBudget}. Make it slower, shorter-reaching or shorten the active window.`,
			stats
	end
	return true, nil, stats
end

function MoveValidator.Validate(raw: any): (Move?, string?, MoveMath.Stats?)
	local move, reason = MoveValidator.Sanitize(raw)
	if not move then
		return nil, reason
	end
	local ok, why, stats = MoveValidator.Check(move)
	if not ok then
		return nil, why, stats
	end
	return move, nil, stats
end

return MoveValidator

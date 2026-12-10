--!strict
-- Converts moves to and from plain tables (DataStores cannot hold Vector3).

local Types = require(script.Parent.Types)

type Move = Types.Move

local MoveCodec = {}

local function round(n: number): number
	return math.floor(n * 10 + 0.5) / 10
end

function MoveCodec.Encode(move: Move): { [string]: any }
	local kfs = {}
	for _, kf in move.keyframes do
		local pose = {}
		for joint, v in kf.pose do
			pose[joint] = { round(v.X), round(v.Y), round(v.Z) }
		end
		table.insert(kfs, {
			t = kf.t,
			pose = pose,
			active = if kf.active then true else nil,
			strength = kf.strength,
			ease = kf.ease,
		})
	end
	return {
		id = move.id,
		name = move.name,
		author = move.author,
		hand = move.hand,
		keyframes = kfs,
		cooldown = move.cooldown,
		version = move.version,
		lunge = move.lunge,
		striker = move.striker,
		code = move.code,
		icon = move.icon,
	}
end

-- Decodes into the raw shape MoveValidator.Sanitize expects (still untrusted until validated).
function MoveCodec.Decode(data: any): any
	if type(data) ~= "table" or type(data.keyframes) ~= "table" then
		return nil
	end
	local kfs = {}
	for i, kf in data.keyframes do
		if type(kf) ~= "table" or type(kf.pose) ~= "table" then
			return nil
		end
		local pose = {}
		for joint, v in kf.pose do
			if type(v) == "table" and type(v[1]) == "number" and type(v[2]) == "number" and type(v[3]) == "number" then
				pose[joint] = Vector3.new(v[1], v[2], v[3])
			end
		end
		kfs[i] = {
			t = kf.t,
			pose = pose,
			active = kf.active,
			strength = kf.strength,
			ease = kf.ease,
		}
	end
	return {
		id = data.id,
		name = data.name,
		author = data.author,
		hand = data.hand,
		keyframes = kfs,
		cooldown = data.cooldown,
		version = data.version,
		lunge = data.lunge,
		striker = data.striker,
		code = data.code,
		icon = data.icon,
	}
end

function MoveCodec.Clone(move: Move): Move
	return MoveCodec.Decode(MoveCodec.Encode(move)) :: Move
end

return MoveCodec

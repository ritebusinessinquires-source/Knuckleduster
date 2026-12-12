--!strict
-- Move editor drafts. In the editor every keyframe holds every joint (it poses the whole dummy):
-- joints the source move doesn't key are filled with the stance. Saving keeps only the joints the
-- move moves off that stance somewhere (plus the striking limb, always), so in a fight the arm or
-- leg a move doesn't use does what it normally does (hangs, guards, steps), exactly like the
-- class moves. A class move copied into the editor and saved unchanged plays the same as the
-- class move.

local JointLimits = require(script.Parent.JointLimits)
local MoveRunner = require(script.Parent.MoveRunner)
local Types = require(script.Parent.Types)

type Move = Types.Move
type Pose = Types.Pose

local MoveDraft = {}

-- (how far a joint may sit from the stance and still count as untouched, degrees)
local SAME = 0.05

-- The striking limb's joints.
function MoveDraft.StrikeJoints(hand: string): { [string]: boolean }
	if hand == "Kick" then
		return { RightHip = true, RightKnee = true }
	end
	return { [`{hand}Shoulder`] = true, [`{hand}Elbow`] = true }
end

-- Every joint at each of the move's keyframes: its own value where it keys (or carries) one,
-- the stance where it doesn't.
function MoveDraft.Fill(move: Move, stance: Pose): { Pose }
	local out: { Pose } = {}
	for _, k in move.keyframes do
		local sampled = MoveRunner.Sample(move, k.t)
		local pose: Pose = {}
		for _, j in JointLimits.Joints do
			pose[j] = sampled[j] or stance[j] or Vector3.zero
		end
		table.insert(out, pose)
	end
	return out
end

-- Which joints a draft (filled with `stance`) actually uses.
function MoveDraft.Used(poses: { Pose }, stance: Pose, hand: string): { [string]: boolean }
	local keep = MoveDraft.StrikeJoints(hand)
	for _, j in JointLimits.Joints do
		if keep[j] then
			continue
		end
		local fill = stance[j]
		for _, pose in poses do
			local v = pose[j]
			if v and (not fill or (v - fill).Magnitude > SAME) then
				keep[j] = true
				break
			end
		end
	end
	return keep
end

return MoveDraft

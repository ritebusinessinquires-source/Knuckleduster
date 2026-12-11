--!strict
-- Forward kinematics for display-only R15 copies (editor pedestal, move icons): the model's
-- joints are recorded, physics is stripped, and poses are applied by placing anchored parts.

local JointLimits = require(script.Parent.JointLimits)
local Types = require(script.Parent.Types)

type Pose = Types.Pose

local PoseFK = {}

export type JointRec = { part0: BasePart, part1: BasePart, c0: CFrame, c1: CFrame, name: string }
export type Rig = { model: Model, root: BasePart, recs: { JointRec } }

local STRIP = { "BaseScript", "Constraint", "JointInstance", "WeldConstraint", "NoCollisionConstraint", "BillboardGui", "ParticleEmitter", "Sound" }

-- Records joints, then removes scripts/constraints/joints and anchors every part.
function PoseFK.Prepare(model: Model): Rig?
	local root = model:FindFirstChild("HumanoidRootPart")
	if not root or not root:IsA("BasePart") then
		return nil
	end
	local recs: { JointRec } = {}
	for _, d in model:GetDescendants() do
		if d:IsA("JointInstance") and d.Part0 and d.Part1 then
			table.insert(recs, { part0 = d.Part0 :: BasePart, part1 = d.Part1 :: BasePart, c0 = d.C0, c1 = d.C1, name = d.Name })
		elseif d:IsA("AnimationConstraint") then
			-- Avatar Joint Upgrade rigs: Attachment0 = parent side, Attachment1 = child side
			local a0, a1 = d.Attachment0, d.Attachment1
			local p0 = a0 and a0.Parent
			local p1 = a1 and a1.Parent
			if a0 and a1 and p0 and p1 and p0:IsA("BasePart") and p1:IsA("BasePart") then
				table.insert(recs, { part0 = p0, part1 = p1, c0 = a0.CFrame, c1 = a1.CFrame, name = d.Name })
			end
		elseif d:IsA("WeldConstraint") and d.Part0 and d.Part1 then
			local p0, p1 = d.Part0 :: BasePart, d.Part1 :: BasePart
			table.insert(recs, { part0 = p0, part1 = p1, c0 = p0.CFrame:ToObjectSpace(p1.CFrame), c1 = CFrame.identity, name = "Weld" })
		end
	end
	for _, d in model:GetDescendants() do
		local strip = false
		for _, class in STRIP do
			if d:IsA(class) then
				strip = true
				break
			end
		end
		if strip then
			d:Destroy()
		elseif d:IsA("BasePart") then
			d.Anchored = true
			d.CanCollide = false
			d.CanQuery = false
			d.CanTouch = false
		end
	end
	local h = model:FindFirstChildOfClass("Humanoid")
	if h then
		h.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None
	end
	return { model = model, root = root, recs = recs }
end

-- Places every part for `pose` with the root at `rootCf`.
function PoseFK.Apply(rig: Rig, pose: Pose, rootCf: CFrame)
	rig.root.CFrame = rootCf
	local placed: { [BasePart]: boolean } = { [rig.root] = true }
	local progress = true
	while progress do
		progress = false
		for _, r in rig.recs do
			local tf = CFrame.identity
			local angles = pose[r.name]
			if angles and JointLimits.IsJoint(r.name) then
				tf = CFrame.fromEulerAnglesXYZ(math.rad(angles.X), math.rad(angles.Y), math.rad(angles.Z))
			end
			if placed[r.part0] and not placed[r.part1] then
				r.part1.CFrame = r.part0.CFrame * r.c0 * tf * r.c1:Inverse()
				placed[r.part1] = true
				progress = true
			elseif placed[r.part1] and not placed[r.part0] then
				r.part0.CFrame = r.part1.CFrame * r.c1 * tf:Inverse() * r.c0:Inverse()
				placed[r.part0] = true
				progress = true
			end
		end
	end
end

return PoseFK

--!strict
-- Short horizontal velocity burst that a grounded Humanoid can't immediately cancel.
-- Vertical velocity is added directly so gravity still applies.

local Impulse = {}

function Impulse.Apply(root: BasePart, velocity: Vector3, duration: number?)
	local flat = Vector3.new(velocity.X, 0, velocity.Z)
	if velocity.Y ~= 0 then
		root.AssemblyLinearVelocity += Vector3.new(0, velocity.Y, 0)
	end
	if flat.Magnitude < 0.5 then
		return
	end
	local att = Instance.new("Attachment")
	att.Name = "KD_ImpulseAtt"
	att.Parent = root
	local lv = Instance.new("LinearVelocity")
	lv.Name = "KD_Impulse"
	lv.Attachment0 = att
	lv.RelativeTo = Enum.ActuatorRelativeTo.World
	lv.VelocityConstraintMode = Enum.VelocityConstraintMode.Plane
	lv.PrimaryTangentAxis = Vector3.xAxis
	lv.SecondaryTangentAxis = Vector3.zAxis
	lv.PlaneVelocity = Vector2.new(flat.X, flat.Z)
	lv.MaxForce = root.AssemblyMass * 4000
	lv.Parent = root
	task.delay(duration or 0.2, function()
		lv:Destroy()
		att:Destroy()
	end)
end

return Impulse

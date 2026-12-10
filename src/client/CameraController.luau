--!strict
-- Over-the-shoulder fight camera. Mouse (locked to centre), right stick and touch-drag all
-- rotate it; the fighter faces where the camera looks. Attack gestures read the same mouse /
-- stick input, so swinging the camera while attacking is how you aim a hook or uppercut.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local State = require(script.Parent.State)

local CameraController = {}

local player = Players.LocalPlayer
local yaw = 0
local pitch = -12
local distance = 12
local SENS_MOUSE = 0.22
local SENS_TOUCH = 0.3
local SENS_PAD = 220 -- degrees per second at full tilt

CameraController.Yaw = function(): number
	return yaw
end

-- Gamepad right stick is "attack direction" while a trigger is held (see InputController).
CameraController.StickLocked = false
CameraController.Shake = 0

local padStick = Vector2.zero
local cameraTouches: { [InputObject]: Vector2 } = {}

local function focusPart(): BasePart?
	local char = player.Character
	if not char then
		return nil
	end
	local downed = char:GetAttribute("Downed") == true
	local p = char:FindFirstChild(if downed then "UpperTorso" else "HumanoidRootPart")
	if p and p:IsA("BasePart") then
		return p
	end
	return nil
end

local rayParams = RaycastParams.new()
rayParams.FilterType = Enum.RaycastFilterType.Exclude

function CameraController.Start()
	local camera = Workspace.CurrentCamera
	camera.CameraType = Enum.CameraType.Scriptable
	Workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(function()
		camera = Workspace.CurrentCamera
		camera.CameraType = Enum.CameraType.Scriptable
	end)

	UserInputService.InputChanged:Connect(function(input, processed)
		if input.UserInputType == Enum.UserInputType.MouseMovement then
			if not State.UIOpen then
				yaw -= input.Delta.X * SENS_MOUSE
				pitch = math.clamp(pitch - input.Delta.Y * SENS_MOUSE, -65, 50)
			end
		elseif input.UserInputType == Enum.UserInputType.MouseWheel and not processed and not State.UIOpen then
			distance = math.clamp(distance - input.Position.Z * 1.5, 6, 22)
		elseif input.KeyCode == Enum.KeyCode.Thumbstick2 then
			padStick = Vector2.new(input.Position.X, input.Position.Y)
		elseif input.UserInputType == Enum.UserInputType.Touch then
			local last = cameraTouches[input]
			if last then
				local pos = Vector2.new(input.Position.X, input.Position.Y)
				local d = pos - last
				cameraTouches[input] = pos
				yaw -= d.X * SENS_TOUCH
				pitch = math.clamp(pitch - d.Y * SENS_TOUCH, -65, 50)
			end
		end
	end)
	UserInputService.InputBegan:Connect(function(input, processed)
		if input.UserInputType == Enum.UserInputType.Touch and not processed and not State.UIOpen then
			cameraTouches[input] = Vector2.new(input.Position.X, input.Position.Y)
		end
	end)
	UserInputService.InputEnded:Connect(function(input)
		cameraTouches[input] = nil
	end)

	RunService:BindToRenderStep("KD_Camera", Enum.RenderPriority.Camera.Value + 1, function(dt)
		if State.InEditor then
			return
		end
		camera.CameraType = Enum.CameraType.Scriptable
		local mouseLocked = not State.UIOpen and not UserInputService.TouchEnabled
		UserInputService.MouseBehavior = if mouseLocked then Enum.MouseBehavior.LockCenter else Enum.MouseBehavior.Default
		UserInputService.MouseIconEnabled = not mouseLocked
		if not CameraController.StickLocked and padStick.Magnitude > 0.15 and not State.UIOpen then
			yaw -= padStick.X * SENS_PAD * dt
			pitch = math.clamp(pitch + padStick.Y * SENS_PAD * 0.6 * dt, -65, 50)
		end
		local focus = focusPart()
		if not focus then
			return
		end
		local rot = CFrame.Angles(0, math.rad(yaw), 0) * CFrame.Angles(math.rad(pitch), 0, 0)
		local pivot = focus.Position + Vector3.new(0, 2.2, 0)
		local shoulder = rot * Vector3.new(1.8, 0.6, 0)
		local desired = pivot + shoulder + rot * Vector3.new(0, 0, distance)
		local char = player.Character
		local ignore: { Instance } = {}
		if char then
			table.insert(ignore, char)
		end
		local others = Workspace:FindFirstChild("Bots")
		if others then
			table.insert(ignore, others)
		end
		rayParams.FilterDescendantsInstances = ignore
		local origin = pivot + shoulder * 0.5
		local hit = Workspace:Raycast(origin, desired - origin, rayParams)
		local camPos = if hit then hit.Position + hit.Normal * 0.4 else desired
		local shake = CameraController.Shake
		if shake > 0 then
			CameraController.Shake = math.max(0, shake - dt * 3)
			camPos += Vector3.new(math.random() - 0.5, math.random() - 0.5, math.random() - 0.5) * shake
		end
		camera.CFrame = CFrame.lookAt(camPos, camPos + rot.LookVector)
		camera.Focus = CFrame.new(pivot)
	end)
end

-- Horizontal look direction for the fighter to face.
function CameraController.Facing(): CFrame
	return CFrame.Angles(0, math.rad(yaw), 0)
end

return CameraController

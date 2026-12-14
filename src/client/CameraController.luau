--!strict
-- Over-the-shoulder fight camera. Mouse (locked to centre), right stick and touch-drag rotate
-- it, and the fighter turns toward where it looks at a limited rate (FighterController). While
-- a fist is held the mouse moves the fist instead (MouseSink), and so does the right stick while
-- a trigger is held (StickSink), so the camera stays put. A touch drag turns it unless it began
-- on a button, on Roblox's movement thumbstick, or on a fist pad (IgnoreTouch).
-- Lock-on pulls the camera (and so the body) toward an opponent, marked with a dot at the middle
-- of their body: hold either mouse button (or trigger, or touch fist pad) to lock onto whoever
-- you face until you let go, or press L (R3, the touch Lock-on button) to toggle it.

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local Sfx = require(script.Parent.Sfx)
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

function CameraController.SetYaw(value: number)
	yaw = value
end

-- Set by FighterController: gets mouse movement first and returns true if it used it.
CameraController.MouseSink = nil :: ((delta: Vector2) -> boolean)?
-- Set by InputController: gets the right stick (raw, -1..1, +Y up) every frame first and returns
-- true if it used it (a trigger is held: the stick swings the fist).
CameraController.StickSink = nil :: ((stick: Vector2, dt: number) -> boolean)?

-- Lock-on ----------------------------------------------------------------------------------
local LOCK_RANGE = 35
local LOCK_KEEP_RANGE = 45
local LOCK_PULL = 240 -- degrees/s at most
local lockTarget: Model? = nil
local lockMarker: BillboardGui? = nil
local held = false -- the lock lasts while a mouse button is held (else it's L's toggle)

local function rootOf(m: Model?): BasePart?
	local r = m and m:FindFirstChild("HumanoidRootPart")
	return if r and r:IsA("BasePart") then r else nil
end

-- the lock-on marker: a small dot drawn over the middle of the target's body, seen through walls
local function marker(target: Model): BillboardGui?
	local part = target:FindFirstChild("UpperTorso") or rootOf(target)
	if not (part and part:IsA("BasePart")) then
		return nil
	end
	local bb = Instance.new("BillboardGui")
	bb.Name = "KD_LockOn"
	bb.AlwaysOnTop = true
	bb.LightInfluence = 0
	bb.Size = UDim2.fromOffset(16, 16)
	bb.Adornee = part
	bb.ResetOnSpawn = false
	local dot = Instance.new("Frame")
	dot.AnchorPoint = Vector2.new(0.5, 0.5)
	dot.Position = UDim2.fromScale(0.5, 0.5)
	dot.Size = UDim2.fromScale(2.2, 2.2) -- (pops in from bigger)
	dot.BackgroundColor3 = Color3.fromRGB(255, 70, 60)
	dot.BorderSizePixel = 0
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0.5, 0)
	corner.Parent = dot
	local stroke = Instance.new("UIStroke")
	stroke.Color = Color3.fromRGB(255, 255, 255)
	stroke.Thickness = 2
	stroke.Parent = dot
	dot.Parent = bb
	bb.Parent = player:FindFirstChildOfClass("PlayerGui")
	TweenService:Create(dot, TweenInfo.new(0.15, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Size = UDim2.fromOffset(12, 12) }):Play()
	return bb
end

local function setLock(target: Model?)
	if lockMarker then
		lockMarker:Destroy()
		lockMarker = nil
	end
	local was = lockTarget
	lockTarget = target
	if target then
		lockMarker = marker(target)
		if target ~= was then
			Sfx.Play("LockOn", { volume = 0.7 })
		end
	elseif was then
		Sfx.Play("LockOff", { volume = 0.6 })
	end
end

-- The opponent most nearly straight ahead along `look` (within reach), if any.
local function pick(look: Vector3): Model?
	local me = player.Character
	local myRoot = rootOf(me)
	if not myRoot then
		return nil
	end
	local flatLook = Vector3.new(look.X, 0, look.Z)
	if flatLook.Magnitude < 1e-3 then
		return nil
	end
	flatLook = flatLook.Unit
	local best, bestScore = nil, -math.huge
	for _, m in CollectionService:GetTagged("KD_Fighter") do
		if m:IsA("Model") and m ~= me and m:GetAttribute("Out") == nil then
			local r = rootOf(m)
			if r then
				local off = r.Position - myRoot.Position
				local flat = Vector3.new(off.X, 0, off.Z)
				local dist = flat.Magnitude
				if dist < LOCK_RANGE and dist > 0.5 then
					local dot = flatLook:Dot(flat.Unit)
					-- straight ahead counts most; nearer breaks ties
					local score = dot - dist / LOCK_RANGE * 0.25
					if dot > 0.5 and score > bestScore then
						best, bestScore = m, score
					end
				end
			end
		end
	end
	return best
end

-- Toggles lock-on (L, R3, the touch Lock-on button); returns whether it is now on.
function CameraController.ToggleLock(): boolean
	if lockTarget then
		held = false
		setLock(nil)
		return false
	end
	local best = pick(Workspace.CurrentCamera.CFrame.LookVector)
	setLock(best)
	return best ~= nil
end

-- A mouse button (trigger, fist pad) held (true) / all let go (false): lock onto the fighter
-- you're facing for as long as one is down. A lock L already made stays.
function CameraController.HoldLock(on: boolean)
	if on then
		if lockTarget then
			return
		end
		local myRoot = rootOf(player.Character)
		local look = if myRoot then myRoot.CFrame.LookVector else Workspace.CurrentCamera.CFrame.LookVector
		local best = pick(look) or pick(Workspace.CurrentCamera.CFrame.LookVector)
		if best then
			held = true
			setLock(best)
		end
	elseif held then
		held = false
		setLock(nil)
	end
end

function CameraController.LockTarget(): Model?
	return lockTarget
end

CameraController.Shake = 0

local padStick = Vector2.zero
local cameraTouches: { [InputObject]: Vector2 } = {}
local ignoredTouches: { [InputObject]: boolean } = {} -- touches the camera must never take (a thumb on a fist pad)
local thumbstickTouch: InputObject? = nil -- the finger on Roblox's movement thumbstick

-- A touch that drives something else (a fist pad): the camera lets it go and never takes it.
function CameraController.IgnoreTouch(input: InputObject)
	ignoredTouches[input] = true
	cameraTouches[input] = nil
end

-- Whether a touch starts on Roblox's movement thumbstick (the dynamic one takes the lower left of
-- the screen and doesn't sink its touches, so the camera has to leave them alone itself, as
-- Roblox's own camera does).
local function onThumbstick(pos: Vector3): boolean
	local playerGui = player:FindFirstChildOfClass("PlayerGui")
	local touchGui = playerGui and playerGui:FindFirstChild("TouchGui")
	local frame = touchGui and touchGui:FindFirstChild("TouchControlFrame")
	if not (touchGui and touchGui:IsA("ScreenGui") and touchGui.Enabled and frame and frame:IsA("GuiObject") and frame.Visible) then
		return false
	end
	for _, name in { "DynamicThumbstickFrame", "ThumbstickFrame" } do
		local stick = frame:FindFirstChild(name)
		if stick and stick:IsA("GuiObject") and stick.Visible then
			local a = stick.AbsolutePosition
			local b = a + stick.AbsoluteSize
			if pos.X >= a.X and pos.Y >= a.Y and pos.X <= b.X and pos.Y <= b.Y then
				return true
			end
		end
	end
	return false
end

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
			local sink = CameraController.MouseSink
			if not State.UIOpen and not State.MouseFree and not (sink and sink(Vector2.new(input.Delta.X, input.Delta.Y))) then
				yaw -= input.Delta.X * SENS_MOUSE
				pitch = math.clamp(pitch - input.Delta.Y * SENS_MOUSE, -65, 50)
			end
		elseif input.UserInputType == Enum.UserInputType.MouseWheel and not processed and not State.UIOpen then
			distance = math.clamp(distance - input.Position.Z * 1.5, 6, 22)
		elseif input.KeyCode == Enum.KeyCode.Thumbstick2 then
			padStick = Vector2.new(input.Position.X, input.Position.Y)
		elseif input.UserInputType == Enum.UserInputType.Touch then
			local last = cameraTouches[input]
			if last and not ignoredTouches[input] then
				local pos = Vector2.new(input.Position.X, input.Position.Y)
				local d = pos - last
				cameraTouches[input] = pos
				yaw -= d.X * SENS_TOUCH
				pitch = math.clamp(pitch - d.Y * SENS_TOUCH, -65, 50)
			end
		end
	end)
	UserInputService.InputBegan:Connect(function(input, processed)
		if input.UserInputType ~= Enum.UserInputType.Touch or processed or State.UIOpen or ignoredTouches[input] then
			return
		end
		local stick = thumbstickTouch
		if stick and stick.UserInputState ~= Enum.UserInputState.Begin and stick.UserInputState ~= Enum.UserInputState.Change then
			thumbstickTouch = nil -- (its end went missing)
		end
		if thumbstickTouch == nil and onThumbstick(input.Position) then
			thumbstickTouch = input -- (moving, not looking)
			return
		end
		cameraTouches[input] = Vector2.new(input.Position.X, input.Position.Y)
	end)
	UserInputService.InputEnded:Connect(function(input)
		cameraTouches[input] = nil
		ignoredTouches[input] = nil
		if input == thumbstickTouch then
			thumbstickTouch = nil
		end
		if input.KeyCode == Enum.KeyCode.Thumbstick2 then
			padStick = Vector2.zero
		end
	end)
	UserInputService.GamepadDisconnected:Connect(function()
		padStick = Vector2.zero
	end)

	RunService:BindToRenderStep("KD_Camera", Enum.RenderPriority.Camera.Value + 1, function(dt)
		camera.CameraType = Enum.CameraType.Scriptable
		local mouseLocked = not State.UIOpen and not State.MouseFree and not UserInputService.TouchEnabled
		UserInputService.MouseBehavior = if mouseLocked then Enum.MouseBehavior.LockCenter else Enum.MouseBehavior.Default
		UserInputService.MouseIconEnabled = not mouseLocked
		if not State.UIOpen then
			-- a held trigger gives the right stick to the fist (StickSink); otherwise it looks
			local sink = CameraController.StickSink
			if not (sink and sink(padStick, dt)) and padStick.Magnitude > 0.15 then
				yaw -= padStick.X * SENS_PAD * dt
				pitch = math.clamp(pitch + padStick.Y * SENS_PAD * 0.6 * dt, -65, 50)
			end
		end
		local focus = focusPart()
		if not focus then
			return
		end
		-- lock-on pulls the camera (and so the body) toward the target; the mouse can still look
		local target = lockTarget
		if target then
			local tr = rootOf(target)
			if not tr or not target.Parent or (tr.Position - focus.Position).Magnitude > LOCK_KEEP_RANGE then
				setLock(nil)
			else
				local off = tr.Position - focus.Position
				if Vector3.new(off.X, 0, off.Z).Magnitude > 0.5 then
					local want = math.deg(math.atan2(-off.X, -off.Z))
					local diff = ((want - yaw + 180) % 360) - 180
					yaw += math.clamp(diff * 6, -LOCK_PULL, LOCK_PULL) * dt
				end
			end
		end
		local rot = CFrame.Angles(0, math.rad(yaw), 0) * CFrame.Angles(math.rad(pitch), 0, 0)
		local pivot = focus.Position + Vector3.new(0, 2.8, 0) -- (about the head of the 6.4-stud body)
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

return CameraController

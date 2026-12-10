--!strict
-- Maps PC, controller and touch input to fighter actions using the GDD default bindings.
-- Attack + direction picks the move: forward = no/down gesture, side = horizontal, up = upward.

local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")

local CameraController = require(script.Parent.CameraController)
local FighterController = require(script.Parent.FighterController)
local State = require(script.Parent.State)
local UI = require(script.Parent.UI)

local InputController = {}

local player = Players.LocalPlayer
local T = UI.Theme

-- Hooks set by the HUD (menu / editor toggles)
InputController.OnMenu = function() end
InputController.OnEditor = function() end

local function dirFrom(v: Vector2, deadzone: number): string
	if v.Magnitude < deadzone then
		return "Forward"
	end
	if -v.Y > math.abs(v.X) * 0.8 then
		return "Up"
	end
	if math.abs(v.X) > math.abs(v.Y) then
		return "Side"
	end
	return "Forward"
end
InputController.DirFrom = dirFrom

local function attack(hand: string, dir: string)
	if player.Character and player.Character:GetAttribute("Grabbed") == true then
		FighterController.Mash()
		return
	end
	local binding = `{hand}.{dir}`
	if hand == "Kick" and dir == "Up" then
		binding = "Kick.Side"
	end
	FighterController.Use(binding)
end

-- PC mouse gesture: sum mouse movement for a short window after the click.
local gesture: { hand: string, delta: Vector2 }? = nil
local GESTURE_TIME = 0.07

local function beginGesture(hand: string)
	if gesture then
		return
	end
	local g = { hand = hand, delta = Vector2.zero }
	gesture = g
	task.delay(GESTURE_TIME, function()
		gesture = nil
		-- mouse delta Y is positive downward; flip so "up" is negative Y like screen space
		attack(g.hand, dirFrom(g.delta, 6))
	end)
end

local padRight = Vector2.zero
local triggersHeld = 0

local KEY_ACTIONS: { [Enum.KeyCode]: () -> () } = {
	[Enum.KeyCode.G] = function()
		FighterController.Grab()
	end,
	[Enum.KeyCode.Space] = function()
		FighterController.Dodge()
	end,
	[Enum.KeyCode.One] = function()
		FighterController.Use("Slot1")
	end,
	[Enum.KeyCode.Two] = function()
		FighterController.Use("Slot2")
	end,
	[Enum.KeyCode.Three] = function()
		FighterController.Use("Slot3")
	end,
	[Enum.KeyCode.Four] = function()
		FighterController.Use("Slot4")
	end,
	[Enum.KeyCode.Five] = function()
		FighterController.Use("Test")
	end,
	[Enum.KeyCode.T] = function()
		FighterController.Use("Taunt")
	end,
	[Enum.KeyCode.X] = function()
		FighterController.Mash()
	end,
	[Enum.KeyCode.M] = function()
		InputController.OnMenu()
	end,
	[Enum.KeyCode.E] = function()
		InputController.OnEditor()
	end,
	-- controller
	[Enum.KeyCode.ButtonR1] = function()
		FighterController.Grab()
	end,
	[Enum.KeyCode.ButtonA] = function()
		FighterController.Dodge()
	end,
	[Enum.KeyCode.ButtonX] = function()
		FighterController.Mash()
	end,
	[Enum.KeyCode.ButtonY] = function()
		FighterController.Use("Taunt")
	end,
	[Enum.KeyCode.DPadUp] = function()
		FighterController.Use("Slot1")
	end,
	[Enum.KeyCode.DPadRight] = function()
		FighterController.Use("Slot2")
	end,
	[Enum.KeyCode.DPadDown] = function()
		FighterController.Use("Slot3")
	end,
	[Enum.KeyCode.DPadLeft] = function()
		FighterController.Use("Slot4")
	end,
	[Enum.KeyCode.ButtonSelect] = function()
		InputController.OnMenu()
	end,
}

local function padDir(): string
	-- stick Y is positive up; convert to screen space (up = negative)
	return dirFrom(Vector2.new(padRight.X, -padRight.Y), 0.4)
end

local function buildTouchControls()
	local gui = UI.new("ScreenGui", {
		Name = "KD_Touch",
		ResetOnSpawn = false,
		IgnoreGuiInset = true,
		DisplayOrder = 5,
		Parent = player:WaitForChild("PlayerGui"),
	})
	local holder = UI.new("Frame", {
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(1, -16, 1, -16),
		Size = UDim2.fromOffset(300, 260),
		Parent = gui,
	})
	local function round(text: string, pos: UDim2, size: number, color: Color3?): TextButton
		local b = UI.button(text, {
			Size = UDim2.fromOffset(size, size),
			Position = pos,
			AnchorPoint = Vector2.new(0.5, 0.5),
			BackgroundColor3 = color or T.Panel,
			BackgroundTransparency = 0.25,
			TextSize = if size > 70 then 20 else 14,
			Parent = holder,
		})
		UI.corner(size).Parent = b
		UI.stroke(T.Accent, 2, 0.3).Parent = b
		return b
	end
	-- swipe-aware attack buttons
	local function swipeButton(b: TextButton, hand: string)
		local starts: { [InputObject]: Vector2 } = {}
		b.InputBegan:Connect(function(input)
			if input.UserInputType == Enum.UserInputType.Touch then
				starts[input] = Vector2.new(input.Position.X, input.Position.Y)
			end
		end)
		b.InputEnded:Connect(function(input)
			local s = starts[input]
			if s then
				starts[input] = nil
				attack(hand, dirFrom(Vector2.new(input.Position.X, input.Position.Y) - s, 22))
			end
		end)
	end
	swipeButton(round("L", UDim2.fromOffset(170, 190), 84, T.Panel2), "Left")
	swipeButton(round("R", UDim2.fromOffset(262, 150), 84, T.Panel2), "Right")
	swipeButton(round("Kick", UDim2.fromOffset(262, 58), 64), "Kick")
	local guard = round("Guard", UDim2.fromOffset(80, 214), 62)
	guard.InputBegan:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.Touch then
			FighterController.SetGuard(true)
		end
	end)
	guard.InputEnded:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.Touch then
			FighterController.SetGuard(false)
		end
	end)
	round("Grab", UDim2.fromOffset(170, 96), 58).Activated:Connect(FighterController.Grab)
	round("Dodge", UDim2.fromOffset(80, 136), 58).Activated:Connect(FighterController.Dodge)
	-- radial slot menu
	local slotsBtn = round("Moves", UDim2.fromOffset(176, 24), 54, T.Accent)
	slotsBtn.TextColor3 = T.Bg
	local radial = UI.new("Frame", {
		BackgroundTransparency = 1,
		Size = UDim2.fromOffset(200, 200),
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromOffset(176, 24),
		Visible = false,
		Parent = holder,
	})
	for i = 1, 4 do
		local a = math.rad(-90 + (i - 1) * 90 - 45)
		local b = UI.button(tostring(i), {
			Size = UDim2.fromOffset(50, 50),
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.new(0.5, math.cos(a) * 70, 0.5, math.sin(a) * 70),
			Parent = radial,
		})
		UI.corner(25).Parent = b
		b.Activated:Connect(function()
			radial.Visible = false
			FighterController.Use(`Slot{i}`)
		end)
	end
	slotsBtn.Activated:Connect(function()
		radial.Visible = not radial.Visible
	end)
	State.UIChanged:Connect(function(open)
		gui.Enabled = not open
	end)
end

function InputController.Start()
	UserInputService.InputBegan:Connect(function(input, processed)
		if State.InEditor then
			return
		end
		local t = input.UserInputType
		if t == Enum.UserInputType.MouseButton1 and not processed and not State.UIOpen then
			beginGesture("Left")
			return
		elseif t == Enum.UserInputType.MouseButton2 and not processed and not State.UIOpen then
			beginGesture("Right")
			return
		end
		if processed or State.UIOpen then
			if input.KeyCode == Enum.KeyCode.M or input.KeyCode == Enum.KeyCode.ButtonSelect then
				InputController.OnMenu()
			end
			return
		end
		local key = input.KeyCode
		if key == Enum.KeyCode.F or key == Enum.KeyCode.ButtonL1 then
			FighterController.SetGuard(true)
		elseif key == Enum.KeyCode.Q then
			beginGesture("Kick")
		elseif key == Enum.KeyCode.ButtonB then
			attack("Kick", padDir())
		elseif key == Enum.KeyCode.ButtonL2 or key == Enum.KeyCode.ButtonR2 then
			triggersHeld += 1
			CameraController.StickLocked = true
			attack(if key == Enum.KeyCode.ButtonL2 then "Left" else "Right", padDir())
		else
			local action = KEY_ACTIONS[key]
			if action then
				action()
			end
		end
	end)
	UserInputService.InputEnded:Connect(function(input)
		local key = input.KeyCode
		if key == Enum.KeyCode.F or key == Enum.KeyCode.ButtonL1 then
			FighterController.SetGuard(false)
		elseif key == Enum.KeyCode.ButtonL2 or key == Enum.KeyCode.ButtonR2 then
			triggersHeld = math.max(0, triggersHeld - 1)
			CameraController.StickLocked = triggersHeld > 0
		end
	end)
	UserInputService.InputChanged:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseMovement then
			local g = gesture
			if g then
				g.delta += Vector2.new(input.Delta.X, input.Delta.Y)
			end
		elseif input.KeyCode == Enum.KeyCode.Thumbstick2 then
			padRight = Vector2.new(input.Position.X, input.Position.Y)
		end
	end)
	if UserInputService.TouchEnabled then
		task.spawn(buildTouchControls)
	end
end

return InputController

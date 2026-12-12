--!strict
-- Maps PC, controller and touch input to fighter actions.
-- PC (Half Sword-style hands): hold LMB / RMB to raise your left / right fist and move it with
-- the mouse; both = high guard; double-click = jab; Alt + mouse = straight punch.
-- Mouse (no button held) turns. E/R/T/C hotbar, Q kick (stomp on a downed foe), F guard,
-- G grab, Space jump (WASD flips you in the air; Q, a click or the hotbar attacks up there: jump
-- kicks), V dodge, Shift run, Z lock-on, B taunt, M menu, H controls panel, K collapse. Knocked down: hold any direction to push up and rise (let go and
-- you drop again). Controller: A jump, L1 + A dodge.

local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")

local CameraController = require(script.Parent.CameraController)
local FighterController = require(script.Parent.FighterController)
local State = require(script.Parent.State)
local UI = require(script.Parent.UI)

local InputController = {}

local player = Players.LocalPlayer
local T = UI.Theme

-- Hooks set by the HUD (menu toggle, controls panel). The move editor only opens from the menu
-- / HUD button.
InputController.OnMenu = function() end
InputController.OnHelp = function() end

local function grabbed(): boolean
	return player.Character ~= nil and player.Character:GetAttribute("Grabbed") == true
end

-- Every attack input mashes out of a grab instead.
local function use(binding: string)
	if grabbed() then
		FighterController.Mash()
		return
	end
	FighterController.Use(binding)
end
InputController.Use = use

-- Basic attack: alternates the class's two basic strikes into a quick combo.
local lastBasic = 0
local nextBasic = 1
local function basic()
	local t = os.clock()
	if t - lastBasic > 0.9 then
		nextBasic = 1
	end
	lastBasic = t
	use(`Basic{nextBasic}`)
	nextBasic = if nextBasic == 1 then 2 else 1
end
InputController.Basic = basic

local triggersHeld = 0

local KEY_ACTIONS: { [Enum.KeyCode]: () -> () } = {
	-- hotbar: E R T C (1-4 also work)
	[Enum.KeyCode.E] = function()
		use("Slot1")
	end,
	[Enum.KeyCode.R] = function()
		use("Slot2")
	end,
	[Enum.KeyCode.T] = function()
		use("Slot3")
	end,
	[Enum.KeyCode.C] = function()
		use("Slot4")
	end,
	[Enum.KeyCode.One] = function()
		use("Slot1")
	end,
	[Enum.KeyCode.Two] = function()
		use("Slot2")
	end,
	[Enum.KeyCode.Three] = function()
		use("Slot3")
	end,
	[Enum.KeyCode.Four] = function()
		use("Slot4")
	end,
	[Enum.KeyCode.Q] = function()
		use("Kick")
	end,
	[Enum.KeyCode.G] = function()
		FighterController.Grab()
	end,
	[Enum.KeyCode.Space] = function()
		FighterController.Jump()
	end,
	[Enum.KeyCode.V] = function()
		FighterController.Dodge()
	end,
	[Enum.KeyCode.Five] = function()
		use("Test")
	end,
	[Enum.KeyCode.B] = function()
		use("Taunt")
	end,
	[Enum.KeyCode.X] = function()
		FighterController.Mash()
	end,
	[Enum.KeyCode.Z] = function()
		FighterController.Notify(if CameraController.ToggleLock() then "Lock-on: ON" else "Lock-on: OFF")
	end,
	[Enum.KeyCode.ButtonR3] = function()
		FighterController.Notify(if CameraController.ToggleLock() then "Lock-on: ON" else "Lock-on: OFF")
	end,
	[Enum.KeyCode.M] = function()
		InputController.OnMenu()
	end,
	[Enum.KeyCode.H] = function()
		InputController.OnHelp()
	end,
	[Enum.KeyCode.K] = function()
		FighterController.GiveUp()
	end,
	-- controller
	[Enum.KeyCode.ButtonX] = function()
		use("Slot1")
	end,
	[Enum.KeyCode.ButtonY] = function()
		use("Slot2")
	end,
	[Enum.KeyCode.DPadLeft] = function()
		use("Slot3")
	end,
	[Enum.KeyCode.DPadRight] = function()
		use("Slot4")
	end,
	[Enum.KeyCode.ButtonB] = function()
		use("Kick")
	end,
	[Enum.KeyCode.ButtonR1] = function()
		FighterController.Grab()
	end,
	[Enum.KeyCode.ButtonA] = function()
		-- A jumps; with the guard (L1) held it dodges instead
		if UserInputService:IsGamepadButtonDown(Enum.UserInputType.Gamepad1, Enum.KeyCode.ButtonL1) then
			FighterController.Dodge()
		else
			FighterController.Jump()
		end
	end,
	[Enum.KeyCode.DPadUp] = function()
		use("Taunt")
	end,
	[Enum.KeyCode.DPadDown] = function()
		use("Test")
	end,
	[Enum.KeyCode.ButtonSelect] = function()
		InputController.OnMenu()
	end,
}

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
	round("Punch", UDim2.fromOffset(220, 180), 96, T.Panel2).Activated:Connect(basic)
	round("Kick", UDim2.fromOffset(262, 70), 64).Activated:Connect(function()
		use("Kick")
	end)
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
	round("Grab", UDim2.fromOffset(160, 86), 58).Activated:Connect(FighterController.Grab)
	round("Dodge", UDim2.fromOffset(80, 136), 58).Activated:Connect(FighterController.Dodge)
	round("Jump", UDim2.fromOffset(80, 56), 58).Activated:Connect(FighterController.Jump)
	-- hotbar moves are tapped on the HUD hotbar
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
		if (t == Enum.UserInputType.MouseButton1 or t == Enum.UserInputType.MouseButton2) and not processed and not State.UIOpen and not State.MouseFree then
			if grabbed() then
				FighterController.Mash()
			else
				-- hold = raise that fist and move it with the mouse; double-click = jab
				FighterController.SetHand(if t == Enum.UserInputType.MouseButton1 then "Left" else "Right", true)
			end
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
		elseif key == Enum.KeyCode.LeftShift or key == Enum.KeyCode.ButtonL3 then
			FighterController.SetRun(true)
		elseif key == Enum.KeyCode.LeftAlt or key == Enum.KeyCode.RightAlt then
			FighterController.SetThrust(true)
		elseif key == Enum.KeyCode.ButtonR2 then
			triggersHeld += 1
			CameraController.StickLocked = true
			basic()
		elseif key == Enum.KeyCode.ButtonL2 then
			triggersHeld += 1
			CameraController.StickLocked = true
			use("Basic2")
		else
			local action = KEY_ACTIONS[key]
			if action then
				action()
			end
		end
	end)
	UserInputService.InputEnded:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 then
			FighterController.SetHand("Left", false)
		elseif input.UserInputType == Enum.UserInputType.MouseButton2 then
			FighterController.SetHand("Right", false)
		end
		local key = input.KeyCode
		if key == Enum.KeyCode.F or key == Enum.KeyCode.ButtonL1 then
			FighterController.SetGuard(false)
		elseif key == Enum.KeyCode.LeftShift or key == Enum.KeyCode.ButtonL3 then
			FighterController.SetRun(false)
		elseif key == Enum.KeyCode.LeftAlt or key == Enum.KeyCode.RightAlt then
			FighterController.SetThrust(false)
		elseif key == Enum.KeyCode.ButtonL2 or key == Enum.KeyCode.ButtonR2 then
			triggersHeld = math.max(0, triggersHeld - 1)
			CameraController.StickLocked = triggersHeld > 0
		end
	end)
	if UserInputService.TouchEnabled then
		task.spawn(buildTouchControls)
	end
end

return InputController

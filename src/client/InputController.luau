--!strict
-- Maps PC, controller and touch input to fighter actions.
-- PC (Half Sword-style hands): hold LMB / RMB to raise your left / right fist and move it with
-- the mouse; both = high guard; double-click = jab; Alt + mouse = straight punch.
-- Mouse (no button held) turns. Q / E are the grab keys and nothing else: hold Q to grab with
-- the left hand, E with the right (both = a two-handed grip that can lift); let go to let go;
-- held yourself, they shake you free. R/T/C/X hotbar, Z kick (stomp on a downed foe), F guard,
-- Space jump (WASD flips you in the air; Z, a click or the hotbar attacks up there: jump kicks),
-- V dodge, Shift run, middle mouse or L lock-on, B taunt, M menu, H controls panel, K collapse,
-- G respawn when knocked out or dead. Knocked down: hold any direction to push up and rise (let
-- go and you drop again). Controller: A jump, L1 + A dodge, R1 (held) grab with both hands.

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

-- Held and knocked down, every attack input mashes to break free (standing, you fight back).
local function use(binding: string)
	local c = player.Character
	if c and c:GetAttribute("Grabbed") == true and c:GetAttribute("Downed") == true then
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

local function toggleLock()
	FighterController.Notify(if CameraController.ToggleLock() then "Lock-on: ON" else "Lock-on: OFF")
end

-- Held keys: Q / E grab with the left / right hand (press reaches, release lets go).
local GRAB_KEYS: { [Enum.KeyCode]: string } = {
	[Enum.KeyCode.Q] = "Left",
	[Enum.KeyCode.E] = "Right",
}

local KEY_ACTIONS: { [Enum.KeyCode]: () -> () } = {
	-- hotbar: R T C X (1-4 also work)
	[Enum.KeyCode.R] = function()
		use("Slot1")
	end,
	[Enum.KeyCode.T] = function()
		use("Slot2")
	end,
	[Enum.KeyCode.C] = function()
		use("Slot3")
	end,
	[Enum.KeyCode.X] = function()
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
	[Enum.KeyCode.Z] = function()
		use("Kick")
	end,
	[Enum.KeyCode.G] = function()
		FighterController.Respawn() -- (knocked out or dead: respawn now)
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
	[Enum.KeyCode.L] = toggleLock,
	[Enum.KeyCode.ButtonR3] = toggleLock,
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
	-- Grab: hold for a two-handed grip (tap while held to shake free, or while out to respawn)
	local grab = round("Grab", UDim2.fromOffset(160, 86), 58)
	grab.InputBegan:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.Touch then
			FighterController.GrabBoth(true)
		end
	end)
	grab.InputEnded:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.Touch then
			FighterController.GrabBoth(false)
		end
	end)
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
			-- hold = raise that fist and move it with the mouse; double-click = jab
			FighterController.SetHand(if t == Enum.UserInputType.MouseButton1 then "Left" else "Right", true)
			return
		end
		if t == Enum.UserInputType.MouseButton3 and not processed and not State.UIOpen then
			toggleLock()
			return
		end
		if processed or State.UIOpen then
			if input.KeyCode == Enum.KeyCode.M or input.KeyCode == Enum.KeyCode.ButtonSelect then
				InputController.OnMenu()
			end
			return
		end
		local key = input.KeyCode
		local grabHand = GRAB_KEYS[key]
		if grabHand then
			FighterController.GrabHand(grabHand, true)
		elseif key == Enum.KeyCode.ButtonR1 then
			FighterController.GrabBoth(true)
		elseif key == Enum.KeyCode.F or key == Enum.KeyCode.ButtonL1 then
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
		local grabHand = GRAB_KEYS[key]
		if grabHand then
			FighterController.GrabHand(grabHand, false)
		elseif key == Enum.KeyCode.ButtonR1 then
			FighterController.GrabBoth(false)
		elseif key == Enum.KeyCode.F or key == Enum.KeyCode.ButtonL1 then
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
	-- (alt-tabbed away mid-grab: the key's release never arrives, so let go)
	UserInputService.WindowFocusReleased:Connect(function()
		FighterController.GrabBoth(false)
	end)
	if UserInputService.TouchEnabled then
		task.spawn(buildTouchControls)
	end
end

return InputController

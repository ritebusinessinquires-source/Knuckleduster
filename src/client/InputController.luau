--!strict
-- Maps PC, controller and touch input to fighter actions.
-- PC (Half Sword-style hands): hold LMB / RMB to raise your left / right fist and move it with
-- the mouse (it starts where it is); both = both fists together; double-click = jab; Alt +
-- mouse = straight punch. There is no guard button: to block, put an arm in the way.
-- Mouse (no button held) turns. Q / E are the grab keys and nothing else: press Q and the left
-- hand reaches out for a moment and grabs what it touches (E: the right; both = a two-handed grip
-- that can lift); press again to let go; held yourself, they shake you free. R/T/C/X hotbar, Z kick (stomp on a downed foe),
-- Space jump (WASD flips you in the air; Z, a click or the hotbar attacks up there: jump kicks),
-- Shift run, hold Ctrl crouch, hold either mouse button to lock onto whoever you face (L toggles
-- lock-on), middle mouse frees the cursor (press again to take it back), B taunt, M menu, H
-- controls panel, K collapse,
-- G respawn when knocked out or dead. Knocked down: hold any direction to push up and rise (let
-- go and you drop again). Controller: A jump, R1 grab / let go with both hands. There is no
-- dodge: movement moves (slides, hops, dashes) are won from Move spins.

local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")

local CameraController = require(script.Parent.CameraController)
local FighterController = require(script.Parent.FighterController)
local State = require(script.Parent.State)
local UI = require(script.Parent.UI)

local InputController = {}

local player = Players.LocalPlayer
local T = UI.Theme

-- Hooks set by the HUD (menu toggle, controls panel).
InputController.OnMenu = function() end
InputController.OnHelp = function() end
InputController.OnBack = function() end -- (controller B with a menu open: Main closes it)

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

-- Basic attack: alternates the two basic strikes into a quick combo.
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

-- Middle mouse: let the cursor go (held fists drop) or take it back.
local function toggleCursor()
	if State.ToggleCursor() then
		FighterController.SetHand("Left", false)
		FighterController.SetHand("Right", false)
		CameraController.HoldLock(false)
		FighterController.Notify("Cursor free · middle mouse to take it back")
	else
		FighterController.Notify("Cursor locked")
	end
end

-- Either mouse button held = lock onto the fighter you face until both are let go. It waits a
-- moment (LOCK_HOLD) so a click or a double-click jab doesn't flick the lock on and off, and
-- keeps looking while the button stays down: someone stepping in front of you gets locked onto.
local LOCK_HOLD = 0.2
local mouseHeld = { Left = false, Right = false }
local holdToken = 0
local function setMouseHeld(hand: string, on: boolean)
	local any = mouseHeld.Left or mouseHeld.Right
	mouseHeld[hand] = on
	local now = mouseHeld.Left or mouseHeld.Right
	if now and not any then
		holdToken += 1
		local token = holdToken
		task.spawn(function()
			task.wait(LOCK_HOLD)
			while token == holdToken and not CameraController.LockTarget() do
				CameraController.HoldLock(true)
				task.wait(0.15)
			end
		end)
	elseif any and not now then
		holdToken += 1
		CameraController.HoldLock(false)
	end
end

-- Q / E grab with the left / right hand (press reaches and grabs, press again lets go).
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
		FighterController.Jump()
	end,
	[Enum.KeyCode.DPadUp] = function()
		use("Taunt")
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
	-- Grab: both hands reach and grab; tap again to let go (held: shake free; out: respawn)
	round("Grab", UDim2.fromOffset(160, 86), 58).Activated:Connect(FighterController.GrabBoth)
	round("Jump", UDim2.fromOffset(80, 96), 58).Activated:Connect(FighterController.Jump)
	-- hotbar moves are tapped on the HUD hotbar
	State.UIChanged:Connect(function(open)
		gui.Enabled = not open
	end)
end

function InputController.Start()
	UserInputService.InputBegan:Connect(function(input, processed)
		local t = input.UserInputType
		if (t == Enum.UserInputType.MouseButton1 or t == Enum.UserInputType.MouseButton2) and not processed and not State.UIOpen and not State.MouseFree then
			-- hold = raise that fist and move it with the mouse; double-click = jab
			local hand = if t == Enum.UserInputType.MouseButton1 then "Left" else "Right"
			FighterController.SetHand(hand, true)
			setMouseHeld(hand, true)
			return
		end
		if t == Enum.UserInputType.MouseButton3 and not State.UIOpen then
			toggleCursor()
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
			FighterController.GrabHand(grabHand)
		elseif key == Enum.KeyCode.ButtonR1 then
			FighterController.GrabBoth()
		elseif key == Enum.KeyCode.LeftShift or key == Enum.KeyCode.ButtonL3 then
			FighterController.SetRun(true)
		elseif key == Enum.KeyCode.LeftControl or key == Enum.KeyCode.RightControl then
			FighterController.SetCrouch(true)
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
			setMouseHeld("Left", false)
		elseif input.UserInputType == Enum.UserInputType.MouseButton2 then
			FighterController.SetHand("Right", false)
			setMouseHeld("Right", false)
		end
		local key = input.KeyCode
		if key == Enum.KeyCode.LeftShift or key == Enum.KeyCode.ButtonL3 then
			FighterController.SetRun(false)
		elseif key == Enum.KeyCode.LeftControl or key == Enum.KeyCode.RightControl then
			FighterController.SetCrouch(false)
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

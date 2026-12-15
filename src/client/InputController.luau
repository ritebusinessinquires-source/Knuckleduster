--!strict
-- Maps PC, controller and touch input to fighter actions.
-- PC (Half Sword-style hands): hold LMB / RMB to raise your left / right fist and move it with
-- the mouse (it starts where it is); both = both fists together; double-click = jab; Alt +
-- mouse = straight punch. There is no guard button: to block, put an arm in the way.
-- Mouse (no button held) turns. Q / E are the grab keys and nothing else: press Q and the left
-- hand reaches out for a moment and grabs what it touches (E: the right; both = a two-handed grip
-- that can lift); press again to let go; held yourself, they shake you free. R/T/C/X hotbar, Z
-- kick (stomp on a downed foe), Space jump (WASD flips you in the air; Z, a click or the hotbar
-- attacks up there: jump kicks), Shift run, hold Ctrl crouch, hold either mouse button to lock
-- onto whoever you face (L toggles lock-on), middle mouse frees the cursor (press again to take
-- it back), B taunt, M menu, H controls panel, K collapse, G respawn when knocked out or dead.
-- Knocked down: hold any direction to push up and rise (let go and you drop again).
-- Controller (Xbox names): left stick move, right stick look. Hold LT / RT = hold LMB / RMB:
-- that fist comes up and the right stick swings it the way the mouse does (the camera stays put)
-- and you lock onto whoever you face; both = both fists; a quick tap jabs. LB / RB = Q / E (both
-- = a two-handed grip); knocked out or dead, either respawns. A jump (the left stick flips you),
-- B kick, X / Y moves 1 / 2, D-pad left / right moves 3 / 4, D-pad up taunt, hold D-pad down
-- crouch, L3 run on / off, R3 lock-on, Select menu (while the map vote is up, Select first
-- puts the selection on the vote: Main). With a menu open (or a button selected) the
-- buttons belong to Roblox's menu selection: B backs out (OnBack), Select toggles the menu, and
-- nothing reaches the fighter.
-- Touch: Roblox's thumbstick moves (lower left); drag anywhere else to look. Bottom right: fist
-- pads L and R (hold = raise that fist like the mouse button, drag = swing it, tap = jab), Kick,
-- Jump, Grab (both hands; again lets go; knocked out or dead it respawns) and Run / Crouch /
-- Lock-on switches. Moves are tapped on the HUD hotbar. Hidden while a menu is open.
-- There is no dodge: movement moves (slides, hops, dashes) are won from Move spins.

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local CameraController = require(script.Parent.CameraController)
local Device = require(script.Parent.Device)
local FighterController = require(script.Parent.FighterController)
local State = require(script.Parent.State)
local UI = require(script.Parent.UI)
local UIAssets = require(script.Parent.UIAssets)

local InputController = {}

local player = Players.LocalPlayer
local T = UI.Theme

-- Hooks set by Main (menu toggle, controls panel). OnMenu's `pad` is true for a controller's
-- Select (Main sends it to the map vote first while one is open).
InputController.OnMenu = function(_pad: boolean?) end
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

local function toggleLock()
	FighterController.Notify(if CameraController.ToggleLock() then "Lock-on: ON" else "Lock-on: OFF")
end

-- L3 and the touch Run switch: running stays on until pressed again (Shift is held instead).
local function toggleRun()
	local on = not FighterController.Running()
	FighterController.SetRun(on)
	FighterController.Notify(if on then "Run: ON" else "Run: OFF")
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
-- (Triggers and touch fist pads hold a hand the same way.)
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

-- A trigger or a touch fist pad raises that fist exactly as its mouse button does (and locks on
-- the same way), except that a quick tap jabs at once. Held and knocked down, it mashes free.
local function raiseFist(hand: string)
	local c = player.Character
	if c and c:GetAttribute("Grabbed") == true and c:GetAttribute("Downed") == true then
		FighterController.Mash()
		return
	end
	FighterController.SetHand(hand, true, true)
	setMouseHeld(hand, true)
end

local function lowerFist(hand: string)
	FighterController.SetHand(hand, false, true)
	setMouseHeld(hand, false)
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
	[Enum.KeyCode.M] = function()
		InputController.OnMenu()
	end,
	[Enum.KeyCode.H] = function()
		InputController.OnHelp()
	end,
	[Enum.KeyCode.K] = function()
		FighterController.GiveUp()
	end,
}

-- Controller ---------------------------------------------------------------------------------

-- The right stick swings a held fist at a mouse-like rate: past a small deadzone the deflection
-- is eased in (squared: fine aim near the middle, a fast swing at full tilt) and fed to the same
-- path as the mouse, as this many mouse pixels per second at full tilt (~0.3 s across the whole
-- reach, about a quick flick of the mouse).
local PAD_SWING = 2400
local PAD_DEADZONE = 0.12

local PAD_FISTS: { [Enum.KeyCode]: string } = {
	[Enum.KeyCode.ButtonL2] = "Left",
	[Enum.KeyCode.ButtonR2] = "Right",
}
local PAD_GRABS: { [Enum.KeyCode]: string } = {
	[Enum.KeyCode.ButtonL1] = "Left",
	[Enum.KeyCode.ButtonR1] = "Right",
}
local PAD_ACTIONS: { [Enum.KeyCode]: () -> () } = {
	[Enum.KeyCode.ButtonA] = function()
		FighterController.Jump()
	end,
	[Enum.KeyCode.ButtonB] = function()
		use("Kick")
	end,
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
	[Enum.KeyCode.DPadUp] = function()
		use("Taunt")
	end,
	[Enum.KeyCode.ButtonL3] = toggleRun,
	[Enum.KeyCode.ButtonR3] = toggleLock,
}
local padFists = { Left = false, Right = false } -- a trigger holds this fist up
local padCrouch = false -- D-pad down is holding the crouch

local function isPad(t: Enum.UserInputType): boolean
	return string.sub(t.Name, 1, 7) == "Gamepad"
end

-- A menu is open, or Roblox's menu selection is on a button: the controller's buttons are the
-- menu's (A presses, the stick and D-pad move between buttons), not the fighter's.
local function padMenu(): boolean
	return State.UIOpen or GuiService.SelectedObject ~= nil
end

-- (`processed` isn't checked: Roblox's default controls sink A for their own jump, which our
-- unpowered Humanoid ignores; with no menu open the buttons are all ours. Roblox's own system
-- menu (Start) keeps them all.)
local function padBegan(key: Enum.KeyCode)
	if GuiService.MenuIsOpen then
		return
	end
	if key == Enum.KeyCode.ButtonSelect then
		InputController.OnMenu(true)
		return
	end
	if padMenu() then
		if key == Enum.KeyCode.ButtonB then
			InputController.OnBack()
		end
		return
	end
	if UserInputService:GetFocusedTextBox() then
		return
	end
	local fist = PAD_FISTS[key]
	if fist then
		padFists[fist] = true
		raiseFist(fist)
		return
	end
	local grab = PAD_GRABS[key]
	if grab then
		-- knocked out or dead, either bumper respawns (Respawn says whether we're out)
		if not FighterController.Respawn() then
			FighterController.GrabHand(grab)
		end
		return
	end
	if key == Enum.KeyCode.DPadDown then
		padCrouch = true
		FighterController.SetCrouch(true)
		return
	end
	local action = PAD_ACTIONS[key]
	if action then
		action()
	end
end

-- (a release always counts, menu or not: a fist raised before the menu opened comes down)
local function padEnded(key: Enum.KeyCode)
	local fist = PAD_FISTS[key]
	if fist and padFists[fist] then
		padFists[fist] = false
		lowerFist(fist)
	elseif key == Enum.KeyCode.DPadDown and padCrouch then
		padCrouch = false
		FighterController.SetCrouch(false)
	end
end

-- CameraController.StickSink: while a trigger is held the right stick is that fist's (both
-- triggers: both fists), and the camera doesn't turn.
local function stickSink(stick: Vector2, dt: number): boolean
	if not (padFists.Left or padFists.Right) then
		return false
	end
	local m = stick.Magnitude
	if m > PAD_DEADZONE then
		local k = math.min(1, (m - PAD_DEADZONE) / (1 - PAD_DEADZONE))
		local d = stick / m * (k * k * PAD_SWING * dt)
		local hand = if padFists.Left and padFists.Right then nil elseif padFists.Left then "Left" else "Right"
		FighterController.SwingDelta(Vector2.new(d.X, -d.Y), hand) -- (stick up = fist up, as mouse up is)
	end
	return true
end

-- Touch --------------------------------------------------------------------------------------

local TOUCH_SWING = 2.2 -- mouse pixels per pixel a thumb drags from a fist pad (a thumb travels less than a mouse)
local AMBER = Color3.fromRGB(255, 214, 72) -- (a switch that's on, a hand that holds: the menu's yellow accent)
local PRESS = TweenInfo.new(0.07, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)

-- A finger down on a touch button; `hand` is set for a fist pad (its drag swings that fist).
type Press = { button: ImageButton, hand: string?, last: Vector2 }
local presses: { [InputObject]: Press } = {}

local function pressLook(b: ImageButton, down: boolean)
	local scale = b:FindFirstChildOfClass("UIScale")
	if scale then
		TweenService:Create(scale, PRESS, { Scale = if down then 0.9 else 1 }):Play()
	end
	b.ImageColor3 = if down then Color3.fromRGB(185, 185, 185) else Color3.new(1, 1, 1)
end

local function release(input: InputObject)
	local p = presses[input]
	if not p then
		return
	end
	presses[input] = nil
	pressLook(p.button, false)
	local hand = p.hand
	if hand then
		lowerFist(hand)
	end
end

-- One touch button: a round slate button (or a square plate for the small switches) with an
-- outlined icon on it, or the word when the art isn't there. Returns the button and its icon or
-- word (tinted yellow when it's on).
local function touchButton(parent: GuiObject, name: string, icon: string, at: Vector2, size: number, round: boolean): (ImageButton, GuiObject)
	local b: ImageButton = UI.new("ImageButton", {
		Name = name,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromOffset(at.X, at.Y),
		Size = UDim2.fromOffset(size, size),
		BackgroundTransparency = 1,
		ImageTransparency = 0.15, -- (a little of the fight shows through)
		AutoButtonColor = false,
		Selectable = false,
		Parent = parent,
	})
	UI.new("UIScale", { Parent = b })
	-- (Button's corners are 32 px: scaled down so a small switch stays mostly face)
	if not UIAssets.SetFrame(b, if round then "Round" else "Button", if round then nil else 0.4) then
		b.BackgroundColor3 = T.Panel
		b.BackgroundTransparency = 0.35
		UI.corner(if round then size else 10).Parent = b
		UI.stroke(Color3.fromRGB(150, 150, 150), 2, 0.3).Parent = b
	end
	-- (the round frame's dark face is the inner ~74%: the icon sits well inside it)
	local glyphSize = math.floor(size * (if round then 0.48 else 0.6))
	local glyph: ImageLabel = UI.new("ImageLabel", {
		Name = "Icon",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(glyphSize, glyphSize),
		BackgroundTransparency = 1,
		Parent = b,
	})
	if UIAssets.SetIcon(glyph, icon) then
		return b, glyph
	end
	glyph:Destroy()
	local word = UI.label(name, {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(0.9, 0.5),
		Font = T.Bold,
		TextSize = if size >= 80 then 18 else 13,
		TextScaled = size < 60,
		TextXAlignment = Enum.TextXAlignment.Center,
		TextColor3 = Color3.new(1, 1, 1),
		TextStrokeTransparency = 0.3,
		Parent = b,
	})
	return b, word
end

-- Tints an icon (or the fallback word) yellow while what it stands for is on.
local function tint(g: GuiObject, on: boolean)
	local color = if on then AMBER else Color3.new(1, 1, 1)
	if g:IsA("ImageLabel") then
		g.ImageColor3 = color
	elseif g:IsA("TextLabel") then
		g.TextColor3 = color
	end
end

-- A touch starting on `b` runs `action` at once (on the press, not the release: a fight can't
-- wait for the finger to lift); with `hand`, it holds that fist up until the finger lifts and
-- its drag swings the fist.
local function onPress(b: ImageButton, action: (() -> ())?, hand: string?)
	b.InputBegan:Connect(function(input)
		if input.UserInputType ~= Enum.UserInputType.Touch or input.UserInputState ~= Enum.UserInputState.Begin or presses[input] then
			return
		end
		CameraController.IgnoreTouch(input) -- (the drag is the fist's, not the camera's)
		presses[input] = { button = b, hand = hand, last = Vector2.new(input.Position.X, input.Position.Y) }
		pressLook(b, true)
		if hand then
			raiseFist(hand)
		elseif action then
			action()
		end
	end)
end

local function buildTouchControls()
	local gui: ScreenGui = UI.new("ScreenGui", {
		Name = "KD_Touch",
		ResetOnSpawn = false,
		DisplayOrder = 5,
	})
	gui.ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets -- (clear of notches, the home bar and Roblox's buttons)
	gui.Parent = player:WaitForChild("PlayerGui")
	-- laid out at full size in a 300 x 280 box at the bottom right; smaller screens shrink it
	local holder = UI.new("Frame", {
		Name = "Controls",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(1, -10, 1, -10),
		Size = UDim2.fromOffset(300, 280),
		Parent = gui,
	})
	local fit = UI.new("UIScale", { Parent = holder })
	local function refit()
		local camera = Workspace.CurrentCamera
		local view = if camera then camera.ViewportSize else Vector2.new(1000, 500)
		-- (a phone held sideways is ~390 px tall: the pads stay thumb-sized, ~80 px)
		fit.Scale = math.clamp(math.min(view.X / 1000, view.Y / 500), 0.75, 1)
	end
	local viewConn: RBXScriptConnection? = nil
	local function watchCamera()
		if viewConn then
			viewConn:Disconnect()
		end
		local camera = Workspace.CurrentCamera
		if camera then
			viewConn = camera:GetPropertyChangedSignal("ViewportSize"):Connect(refit)
		end
		refit()
	end
	Workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(watchCamera)
	watchCamera()

	-- the fist pads, where the right thumb rests: R in the corner, L beside it
	for _, pad in { { hand = "Right", at = Vector2.new(240, 222), size = 104 }, { hand = "Left", at = Vector2.new(122, 232), size = 96 } } do
		local b = touchButton(holder, if pad.hand == "Left" then "Left fist" else "Right fist", "Punch", pad.at, pad.size, true)
		local icon = b:FindFirstChild("Icon")
		if icon and icon:IsA("GuiObject") then
			icon.Position = UDim2.fromScale(0.5, 0.42) -- (room for the letter under it)
		end
		UI.label(if pad.hand == "Left" then "L" else "R", {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.74),
			Size = UDim2.fromOffset(24, 18),
			Font = T.Bold,
			TextSize = 16,
			TextXAlignment = Enum.TextXAlignment.Center,
			TextColor3 = Color3.new(1, 1, 1),
			TextStrokeTransparency = 0.3,
			Parent = b,
		})
		onPress(b, nil, pad.hand)
	end
	-- the round action buttons above them
	local kick = touchButton(holder, "Kick", "Kick", Vector2.new(70, 120), 62, true)
	onPress(kick, function()
		use("Kick")
	end)
	-- Grab: both hands reach and grab; tap again to let go (held: shake free; out: respawn)
	local grab, grabIcon = touchButton(holder, "Grab", "Grab", Vector2.new(160, 112), 62, true)
	onPress(grab, FighterController.GrabBoth)
	local jump = touchButton(holder, "Jump", "Jump", Vector2.new(252, 110), 66, true)
	onPress(jump, FighterController.Jump)
	-- the switches along the top: square plates that glow yellow while on
	local run, runIcon = touchButton(holder, "Run", "Run", Vector2.new(150, 30), 54, false)
	onPress(run, toggleRun)
	local crouch, crouchIcon = touchButton(holder, "Crouch", "Crouch", Vector2.new(210, 30), 54, false)
	onPress(crouch, function()
		FighterController.SetCrouch(not FighterController.Crouching())
	end)
	local lock, lockIcon = touchButton(holder, "Lock-on", "Lock", Vector2.new(270, 30), 54, false)
	onPress(lock, toggleLock)
	-- hotbar moves are tapped on the HUD hotbar

	-- a fist pad's drag swings its fist (it can leave the pad: it's the same thumb until it lifts)
	UserInputService.InputChanged:Connect(function(input)
		local p = presses[input]
		if not p then
			return
		end
		local hand = p.hand
		if not hand then
			return
		end
		local pos = Vector2.new(input.Position.X, input.Position.Y)
		local d = pos - p.last
		p.last = pos
		if not State.UIOpen then
			FighterController.SwingDelta(d * TOUCH_SWING, hand)
		end
	end)
	UserInputService.InputEnded:Connect(release)

	-- the switches show what's on (whatever turned it on: Shift, Ctrl, L and held fists count too),
	-- Grab shows a hand that holds and turns into Respawn while you're out
	local shown: { [ImageButton]: boolean } = {}
	local function showSwitch(b: ImageButton, icon: GuiObject, on: boolean)
		if shown[b] == on then
			return
		end
		shown[b] = on
		UIAssets.SetFrame(b, if on then "ButtonHot" else "Button", 0.4)
		tint(icon, on)
	end
	local grabShowsOut: boolean? = nil
	local nextLook = 0
	RunService.Heartbeat:Connect(function()
		local t = os.clock()
		if t < nextLook or not gui.Enabled then
			return
		end
		nextLook = t + 0.1
		for input in presses do
			-- (a touch whose end never came: let it go rather than leave a fist up)
			if input.UserInputState == Enum.UserInputState.End or input.UserInputState == Enum.UserInputState.Cancel then
				release(input)
			end
		end
		showSwitch(run, runIcon, FighterController.Running())
		showSwitch(crouch, crouchIcon, FighterController.Crouching())
		showSwitch(lock, lockIcon, CameraController.LockTarget() ~= nil)
		local c = player.Character
		local out = c ~= nil and c:GetAttribute("Out") ~= nil
		if out ~= grabShowsOut then
			grabShowsOut = out
			if grabIcon:IsA("ImageLabel") then
				UIAssets.SetIcon(grabIcon, if out then "Respawn" else "Grab")
			elseif grabIcon:IsA("TextLabel") then
				grabIcon.Text = if out then "Respawn" else "Grab"
			end
		end
		tint(grabIcon, not out and (FighterController.Gripping("Left") or FighterController.Gripping("Right")))
	end)

	-- hidden while a menu is open, and while a controller is in use (Roblox hides its thumbstick then too)
	local function refreshShown()
		gui.Enabled = not State.UIOpen and Device.Kind() ~= "Gamepad"
	end
	State.UIChanged:Connect(refreshShown)
	Device.Changed:Connect(refreshShown)
	refreshShown()
end

function InputController.Start()
	-- (Select opens our menu, which picks its own first button: Roblox mustn't grab a HUD button)
	GuiService.AutoSelectGuiEnabled = false
	CameraController.StickSink = stickSink
	-- The cursor let go (the map vote, a side panel): a fist held with the mouse can't follow it
	-- any more, so it comes down, as it does for middle mouse.
	State.MouseFreeChanged:Connect(function(free: boolean)
		if free and Device.Kind() == "Keyboard" then
			for hand, on in mouseHeld do
				if on then
					FighterController.SetHand(hand, false)
					setMouseHeld(hand, false)
				end
			end
		end
	end)
	UserInputService.InputBegan:Connect(function(input, processed)
		local t = input.UserInputType
		if isPad(t) then
			padBegan(input.KeyCode)
			return
		end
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
			if input.KeyCode == Enum.KeyCode.M then
				InputController.OnMenu()
			end
			return
		end
		local key = input.KeyCode
		local grabHand = GRAB_KEYS[key]
		if grabHand then
			FighterController.GrabHand(grabHand)
		elseif key == Enum.KeyCode.LeftShift then
			FighterController.SetRun(true)
		elseif key == Enum.KeyCode.LeftControl or key == Enum.KeyCode.RightControl then
			FighterController.SetCrouch(true)
		elseif key == Enum.KeyCode.LeftAlt or key == Enum.KeyCode.RightAlt then
			FighterController.SetThrust(true)
		else
			local action = KEY_ACTIONS[key]
			if action then
				action()
			end
		end
	end)
	UserInputService.InputEnded:Connect(function(input)
		if isPad(input.UserInputType) then
			padEnded(input.KeyCode)
			return
		end
		if input.UserInputType == Enum.UserInputType.MouseButton1 then
			FighterController.SetHand("Left", false)
			setMouseHeld("Left", false)
		elseif input.UserInputType == Enum.UserInputType.MouseButton2 then
			FighterController.SetHand("Right", false)
			setMouseHeld("Right", false)
		end
		local key = input.KeyCode
		if key == Enum.KeyCode.LeftShift then
			FighterController.SetRun(false)
		elseif key == Enum.KeyCode.LeftControl or key == Enum.KeyCode.RightControl then
			FighterController.SetCrouch(false)
		elseif key == Enum.KeyCode.LeftAlt or key == Enum.KeyCode.RightAlt then
			FighterController.SetThrust(false)
		end
	end)
	-- a menu closing hands the controller's buttons back to the fighter: nothing stays selected
	State.UIChanged:Connect(function(open)
		if not open then
			GuiService.SelectedObject = nil
		end
	end)
	UserInputService.GamepadDisconnected:Connect(function()
		for _, hand in { "Left", "Right" } do
			if padFists[hand] then
				padFists[hand] = false
				lowerFist(hand)
			end
		end
		if padCrouch then
			padCrouch = false
			FighterController.SetCrouch(false)
		end
	end)
	if UserInputService.TouchEnabled then
		task.spawn(buildTouchControls)
	end
end

return InputController

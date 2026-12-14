--!strict
-- Which kind of input the player is using right now (keyboard and mouse, a controller or a touch
-- screen), and what each action's button is called on it, for prompts and the controls panel.
-- Device.Kind() follows the last input used; Device.Changed fires when it switches.

local UserInputService = game:GetService("UserInputService")

export type Kind = string -- "Keyboard", "Gamepad" or "Touch"

local Device = {}

local changed = Instance.new("BindableEvent")
Device.Changed = changed.Event -- (kind: Kind)

local function classify(t: Enum.UserInputType): Kind?
	if t == Enum.UserInputType.Touch then
		return "Touch"
	elseif string.sub(t.Name, 1, 7) == "Gamepad" then
		return "Gamepad"
	elseif
		t == Enum.UserInputType.Keyboard
		or t == Enum.UserInputType.MouseButton1
		or t == Enum.UserInputType.MouseButton2
		or t == Enum.UserInputType.MouseButton3
		or t == Enum.UserInputType.MouseWheel
		or t == Enum.UserInputType.MouseMovement
	then
		return "Keyboard"
	end
	return nil
end

local function initial(): Kind
	local last = classify(UserInputService:GetLastInputType())
	if last then
		return last
	elseif UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled then
		return "Touch"
	elseif UserInputService.GamepadEnabled and not UserInputService.KeyboardEnabled then
		return "Gamepad"
	end
	return "Keyboard"
end

local current: Kind = initial()

UserInputService.LastInputTypeChanged:Connect(function(t)
	local k = classify(t)
	if k and k ~= current then
		current = k
		changed:Fire(k)
	end
end)

function Device.Kind(): Kind
	return current
end

-- A touch screen is there (phones and tablets), whatever was used last.
function Device.HasTouch(): boolean
	return UserInputService.TouchEnabled
end

-- Each action's button on each kind of input ("" = there is none: a touch button or the rail).
-- The controller names are Xbox's (LT / RT triggers, LB / RB bumpers, Select = the View button).
local LABELS: { [string]: { [string]: string } } = {
	Menu = { Keyboard = "M", Gamepad = "Select", Touch = "" },
	Help = { Keyboard = "H", Gamepad = "", Touch = "" },
	Admin = { Keyboard = "F2", Gamepad = "", Touch = "" },
	Respawn = { Keyboard = "G", Gamepad = "RB", Touch = "Grab" },
	GiveUp = { Keyboard = "K", Gamepad = "", Touch = "" },
	Back = { Keyboard = "M", Gamepad = "B", Touch = "" },
	LeftFist = { Keyboard = "LMB", Gamepad = "LT", Touch = "L" },
	RightFist = { Keyboard = "RMB", Gamepad = "RT", Touch = "R" },
	Swing = { Keyboard = "Mouse", Gamepad = "Right stick", Touch = "Drag" },
	GrabLeft = { Keyboard = "Q", Gamepad = "LB", Touch = "Grab" },
	GrabRight = { Keyboard = "E", Gamepad = "RB", Touch = "Grab" },
	Jump = { Keyboard = "Space", Gamepad = "A", Touch = "Jump" },
	Kick = { Keyboard = "Z", Gamepad = "B", Touch = "Kick" },
	Slot1 = { Keyboard = "R", Gamepad = "X", Touch = "" },
	Slot2 = { Keyboard = "T", Gamepad = "Y", Touch = "" },
	Slot3 = { Keyboard = "C", Gamepad = "◀", Touch = "" },
	Slot4 = { Keyboard = "X", Gamepad = "▶", Touch = "" },
	Taunt = { Keyboard = "B", Gamepad = "▲", Touch = "" },
	Run = { Keyboard = "Shift", Gamepad = "L3", Touch = "Run" },
	Crouch = { Keyboard = "Ctrl", Gamepad = "▼", Touch = "Crouch" },
	Lock = { Keyboard = "L", Gamepad = "R3", Touch = "Lock" },
}

function Device.Label(action: string, kind: Kind?): string
	local row = LABELS[action]
	return if row then row[kind or current] or "" else ""
end

-- The controls panel's lines for each kind of input (◀ ▶ ▲ ▼ are the D-pad).
local HELP: { [string]: { string } } = {
	Keyboard = {
		"Hold LMB / RMB — move left / right fist (it starts where it is), locked onto whoever you face",
		"Move the mouse — swing the held fist",
		"Double-click LMB / RMB — jab",
		"LMB + RMB — both fists together (block: arms in front of your head)",
		"Alt + mouse — straight punch",
		"R T C X — your moves (spin for them in Moves) · Z kick",
		"Q / E — grab with left / right hand (again: let go)",
		"Holding someone: hold that hand's mouse button to move them",
		"Both hands can lift · lifted or tipped over, they go limp (and light) · attack to throw · you can jump and flip with them",
		"Space jump — hold WASD to flip (it speeds up)",
		"In the air: Z jump kick · click to punch",
		"Shift run · hold Ctrl crouch · L lock-on · B taunt",
		"Middle mouse — free the cursor (again: take it back)",
		"On the ground: hold a direction to get up",
		"Knocked out or dead: G respawns you now",
		"K — collapse (go limp on purpose)",
		"M menu (Moves, Build, Shop, Codes) · H hide this panel",
	},
	Gamepad = {
		"Left stick move · right stick look",
		"Hold LT / RT — raise left / right fist (it starts where it is), locked onto whoever you face",
		"Right stick while holding — swing the held fist (the camera stays put)",
		"Tap LT / RT — jab",
		"LT + RT — both fists together (block: arms in front of your head)",
		"X Y ◀ ▶ — your moves (spin for them in Moves) · B kick",
		"LB / RB — grab with left / right hand (again: let go)",
		"Holding someone: hold that hand's trigger to move them",
		"Both hands can lift · attack to throw",
		"A jump — hold the left stick to flip (it speeds up)",
		"In the air: B jump kick · a trigger punches",
		"L3 run on / off · hold ▼ crouch · R3 lock-on · ▲ taunt",
		"On the ground: hold a direction to get up",
		"Knocked out or dead: RB (or LB) respawns you now",
		"Select — menu · B closes it",
	},
	Touch = {
		"Left thumb — move · drag anywhere else — look",
		"Hold the L / R fist pad — raise that fist, locked onto whoever you face",
		"Drag your thumb from the pad — swing the fist · tap a pad — jab",
		"Kick · Jump · Grab (both hands; tap again: let go) — the round buttons",
		"Run · Crouch · Lock-on — the switches above them",
		"Your moves — tap them on the hotbar",
		"Holding someone: hold that hand's pad and drag to move them · attack to throw",
		"Jump, then hold a direction to flip (it speeds up)",
		"In the air: Kick = jump kick · a fist pad punches",
		"On the ground: hold a direction to get up",
		"Knocked out or dead: tap Grab to respawn now",
		"Menu — the buttons down the left side",
	},
}

function Device.Help(kind: Kind?): { string }
	return HELP[kind or current]
end

return Device

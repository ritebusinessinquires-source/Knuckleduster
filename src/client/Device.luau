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
local LABELS: { [string]: { [string]: string } } = {
	Menu = { Keyboard = "M", Gamepad = "Select", Touch = "" },
	Help = { Keyboard = "H", Gamepad = "", Touch = "" },
	Admin = { Keyboard = "F2", Gamepad = "", Touch = "" },
	Respawn = { Keyboard = "G", Gamepad = "R1", Touch = "Grab" },
	GiveUp = { Keyboard = "K", Gamepad = "", Touch = "" },
	Back = { Keyboard = "M", Gamepad = "B", Touch = "" },
}

function Device.Label(action: string, kind: Kind?): string
	local row = LABELS[action]
	return if row then row[kind or current] or "" else ""
end

-- The controls panel's lines for each kind of input.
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
		"Left stick move / Right stick look",
		"RT / LT — right / left hand jab",
		"X Y ◀ ▶ — your moves · B kick",
		"R1 grab / let go · A jump",
		"B in the air: jump kick",
		"L3 run · R3 lock-on",
		"On the ground: hold a direction to get up",
		"Knocked out or dead: R1 respawns you now",
		"Select — menu",
	},
	Touch = {
		"Left of the screen — move · drag elsewhere — look",
		"Punch / Kick / Grab / Jump — the buttons on the right",
		"On the ground: hold a direction to get up",
		"Knocked out or dead: tap Grab to respawn now",
	},
}

function Device.Help(kind: Kind?): { string }
	return HELP[kind or current]
end

return Device

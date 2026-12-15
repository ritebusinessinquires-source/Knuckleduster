--!strict
-- The tutorial: a teal card (client/UI) beside the HUD's left rail walks a new player
-- through
--   1. their Moves: spinning for starter moves (the server makes sure there are spins for it)
--      and putting one on a key (equipping is free),
--   2. the basics on a training dummy: a raised fist swung with the mouse (the right stick on a
--      controller, a thumb on a touch screen), locking on, a jab, a kick, their new move, a grab,
--   3. an advanced move: run, jump and kick in the air to fly at the dummy leg first.
-- Each step names the buttons of the device in use (client/Device) and changes when it does.
-- It plays in its own ring (MapBuilder's tutorial ring: dummies, no hazards); the server moves
-- the player in when it starts and back to the arena when it ends. Each step waits for the player
-- to do it. It plays by itself for a player who hasn't finished or skipped it (a new player
-- spawns in the ring), and Menu > Codes or the menu's "?" replays it (Menu > Codes skips it while
-- it plays). Finishing pays Config.TutorialCash once (server/ShopService).
-- While the card shows, the menu keeps clear of it (Menu.Reserve). On a touch screen it sits at
-- the top, off the thumbstick. With a controller, the card's button is selected when there's
-- one to press, and stays selected until it's pressed. It pops up and shuts with a sound and
-- ticks off each step.
-- Each step points the way (client/Spotlight): the button to press next glows yellow and, in the
-- menu steps, the rest of the screen dims round it; in the fighting steps the nearest dummy is
-- outlined yellow, and on a touch screen the pad to use glows. The last card's Fight! button gets
-- the spotlight too. Each finished step is an onboarding funnel step (client/Funnel).

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Remotes = require(Shared.Remotes)

local CameraController = require(script.Parent.CameraController)
local Device = require(script.Parent.Device)
local FighterController = require(script.Parent.FighterController)
local Funnel = require(script.Parent.Funnel)
local Menu = require(script.Parent.Menu)
local MovesPanel = require(script.Parent.MovesPanel)
local Sfx = require(script.Parent.Sfx)
local Spotlight = require(script.Parent.Spotlight)
local State = require(script.Parent.State)
local UI = require(script.Parent.UI)

local Tutorial = {}

local player = Players.LocalPlayer
local T = UI.Theme

type Says = { [string]: string } -- what a step says for each kind of input (Device.Kind())

type Step = {
	title: string,
	text: Says,
	enter: (() -> ())?,
	done: () -> boolean,
	spot: (() -> GuiObject?)?, -- the button to press (Spotlight), found again every frame
	dim: boolean?, -- dim the rest of the screen round it
	dummy: boolean?, -- outline the nearest dummy
}

local gui: ScreenGui? = nil
local card: Frame? = nil
local running = 0 -- which run is live (a restart or a skip ends the old one)

-- what the player has done since the step began (set by the signals below)
local seen = {
	won = 0,
	equipped = false,
	holdHits = 0,
	locked = false,
	jab = false,
	kick = false,
	slot = false,
	airKickAt = -math.huge,
	flyingHit = false,
	airKicks = 0,
}

local function resetSeen()
	seen.won = 0
	seen.equipped = false
	seen.holdHits = 0
	seen.locked = false
	seen.jab = false
	seen.kick = false
	seen.slot = false
	seen.airKickAt = -math.huge
	seen.flyingHit = false
	seen.airKicks = 0
end

local function profile(): { [string]: any }
	return State.Profile or {}
end

local function count(t: { [any]: any }?): number
	local n = 0
	if t then
		for _ in t do
			n += 1
		end
	end
	return n
end

local function anyEquipped(): boolean
	for _, id in profile().slots or {} do
		if type(id) == "string" and id ~= "" then
			return true
		end
	end
	return false
end

local function invoke(action: string): { [string]: any }
	local ok, r = pcall(function()
		return Remotes.Function("Tutorial"):InvokeServer(action)
	end)
	return if ok and type(r) == "table" then r else { ok = false }
end

-- Pointers (client/Spotlight) ----------------------------------------------------------------

-- A GuiObject by name somewhere on one of the player's screens.
local function onScreen(screen: string, name: string): GuiObject?
	local playerGui = player:FindFirstChildOfClass("PlayerGui")
	local g = playerGui and playerGui:FindFirstChild(screen)
	local found = g and g:FindFirstChild(name, true)
	return if found and found:IsA("GuiObject") then found else nil
end

-- The way into Moves: the menu's Moves tab while it's open, else the rail's Moves button.
local function movesButton(): GuiObject?
	if Menu.IsOpen() then
		return onScreen("KD_Menu", "TabMoves")
	end
	return onScreen("KD_HUD", "RailMoves")
end

local function inMoves(): boolean
	return Menu.IsOpen() and Menu.Tab() == "Moves"
end

-- A touch screen's pad (client/InputController names them); nothing on other devices.
local function pad(name: string): GuiObject?
	return if Device.Kind() == "Touch" then onScreen("KD_Touch", name) else nil
end

-- The hotbar slot holding a move (the first one).
local function equippedSlot(): GuiObject?
	for i, id in profile().slots or {} do
		if type(id) == "string" and id ~= "" then
			return onScreen("KD_HUD", `Slot{i}`)
		end
	end
	return nil
end

-- The training dummy nearest the player (the tutorial ring's), within reach of the ring.
local function nearestDummy(): Instance?
	local char = player.Character
	local root = char and char:FindFirstChild("HumanoidRootPart")
	if not root or not root:IsA("BasePart") then
		return nil
	end
	local best: Model? = nil
	local bestD = 90
	for _, folderName in { "Bots", "TrainingBots" } do
		local folder = Workspace:FindFirstChild(folderName)
		for _, m in if folder then folder:GetChildren() else {} do
			local r = m:FindFirstChild("HumanoidRootPart")
			if m:IsA("Model") and m.Name == "Training Dummy" and r and r:IsA("BasePart") then
				local d = (r.Position - root.Position).Magnitude
				if d < bestD then
					best, bestD = m, d
				end
			end
		end
	end
	return best
end

-- The same words whatever the input.
local function same(text: string): Says
	return { Keyboard = text, Gamepad = text, Touch = text }
end

-- A button's name on the keyboard and on a controller.
local function K(action: string): string
	return Device.Label(action, "Keyboard")
end

local function P(action: string): string
	return Device.Label(action, "Gamepad")
end

-- The four move keys, "R, T, C or X".
local function slots(kind: string): string
	return `{Device.Label("Slot1", kind)}, {Device.Label("Slot2", kind)}, {Device.Label("Slot3", kind)} or {Device.Label("Slot4", kind)}`
end

local STEPS: { Step } = {
	{
		title = "Open your Moves",
		text = {
			Keyboard = `Press {K("Menu")} (or the Moves button on the left) to open your moves.`,
			Gamepad = `Press {P("Menu")} to open the menu on Moves (LB / RB switch tabs).`,
			Touch = "Tap the Moves button on the left to open your moves.",
		},
		done = function()
			return Menu.IsOpen() and Menu.Tab() == "Moves"
		end,
		spot = movesButton,
		dim = true,
	},
	{
		title = "Spin for starter moves",
		text = {
			Keyboard = "Press SPIN to win a move. Use the spins you have: your first ones are on us.",
			Gamepad = `Select SPIN and press {P("Jump")} to win a move. Use the spins you have: your first ones are on us.`,
			Touch = "Tap SPIN to win a move. Use the spins you have: your first ones are on us.",
		},
		enter = function()
			if not Menu.IsOpen() then
				Menu.Open("Moves")
			end
		end,
		done = function()
			local spins = profile().spins or 0
			return not MovesPanel.Busy() and (seen.won >= 2 or (seen.won >= 1 and spins <= 0) or (spins <= 0 and count(profile().ownedMoves) > 0))
		end,
		spot = function()
			if MovesPanel.Busy() then
				return nil -- (the reel dims the screen itself)
			end
			return if inMoves() then onScreen("KD_Menu", "Spin") else movesButton()
		end,
		dim = true,
	},
	{
		title = "Equip a move",
		text = {
			Keyboard = `Click a move you won, then a key under the preview ({slots("Keyboard")}). Equipping is free.`,
			Gamepad = `Pick a move you won, then a button under the preview ({slots("Gamepad")}). Equipping is free.`,
			Touch = "Tap a move you won, then a slot under the preview (1 to 4): your hotbar's slots. Equipping is free.",
		},
		done = function()
			return seen.equipped or anyEquipped()
		end,
		spot = function()
			if not inMoves() then
				return movesButton()
			end
			-- the keys under the preview once a won move is in it, else a won move to pick
			local keys = onScreen("KD_Menu", "Keys")
			if keys and keys:FindFirstChild("Key1", true) then
				return keys
			end
			for id in profile().ownedMoves or {} do
				local card = onScreen("KD_Menu", `Move{id}`)
				if card then
					return card
				end
			end
			return nil
		end,
		dim = true,
	},
	{
		title = "Swing a fist",
		text = {
			Keyboard = "Walk up to a dummy. Hold the LEFT or RIGHT mouse button and move the mouse: that fist follows it. Hit the dummy twice.",
			Gamepad = `Walk up to a dummy. Hold {P("LeftFist")} or {P("RightFist")} and move the right stick: that fist follows it. Hit the dummy twice.`,
			Touch = "Walk up to a dummy. Hold the L or R fist pad and drag your thumb: that fist follows it. Hit the dummy twice.",
		},
		enter = function()
			if Menu.IsOpen() then
				Menu.Close() -- (the moves are done: on to the fighting)
			end
		end,
		done = function()
			return seen.holdHits >= 2
		end,
		spot = function()
			return pad("Right fist")
		end,
		dummy = true,
	},
	{
		title = "Lock on",
		text = {
			Keyboard = "Hold a mouse button while facing the dummy: a red dot marks who you're locked onto, and you keep facing them until you let go.",
			Gamepad = `Hold {P("LeftFist")} or {P("RightFist")} while facing the dummy: a red dot marks who you're locked onto, and you keep facing them until you let go.`,
			Touch = "Hold a fist pad while facing the dummy: a red dot marks who you're locked onto, and you keep facing them until you let go.",
		},
		done = function()
			return seen.locked
		end,
		spot = function()
			return pad("Right fist")
		end,
		dummy = true,
	},
	{
		title = "Jab",
		text = {
			Keyboard = "Double-click a mouse button for a quick jab.",
			Gamepad = `Tap {P("LeftFist")} or {P("RightFist")} for a quick jab.`,
			Touch = "Tap a fist pad for a quick jab.",
		},
		done = function()
			return seen.jab
		end,
		spot = function()
			return pad("Right fist")
		end,
		dummy = true,
	},
	{
		title = "Kick",
		text = {
			Keyboard = `Press {K("Kick")} to kick.`,
			Gamepad = `Press {P("Kick")} to kick.`,
			Touch = "Tap Kick to kick.",
		},
		done = function()
			return seen.kick
		end,
		spot = function()
			return pad("Kick")
		end,
		dummy = true,
	},
	{
		title = "Your new move",
		text = {
			Keyboard = `Press the key you put your move on ({slots("Keyboard")}) to use it.`,
			Gamepad = `Press the button you put your move on ({slots("Gamepad")}) to use it.`,
			Touch = "Tap your move on the hotbar to use it.",
		},
		done = function()
			return seen.slot or not anyEquipped()
		end,
		spot = equippedSlot,
		dummy = true,
	},
	{
		title = "Grab",
		text = {
			Keyboard = `Get close and press {K("GrabLeft")} (left hand) or {K("GrabRight")} (right hand) to grab the dummy. Press it again to let go.`,
			Gamepad = `Get close and press {P("GrabLeft")} (left hand) or {P("GrabRight")} (right hand) to grab the dummy. Press it again to let go.`,
			Touch = "Get close and tap Grab to grab the dummy with both hands. Tap it again to let go.",
		},
		done = function()
			return FighterController.Gripping("Left") or FighterController.Gripping("Right")
		end,
		spot = function()
			return pad("Grab")
		end,
		dummy = true,
	},
	{
		title = "Advanced: flying kick",
		text = {
			Keyboard = `Back off a few steps. Run at the dummy (hold {K("Run")}), jump ({K("Jump")}), then press {K("Kick")} in the air: you fly at them leg first. Land it!`,
			Gamepad = `Back off a few steps. Run at the dummy ({P("Run")} turns running on), jump ({P("Jump")}), then press {P("Kick")} in the air: you fly at them leg first. Land it!`,
			Touch = "Back off a few steps. Switch Run on and run at the dummy, tap Jump, then Kick in the air: you fly at them leg first. Land it!",
		},
		done = function()
			return seen.flyingHit or seen.airKicks >= 4 -- (four tries: good enough)
		end,
		spot = function()
			-- (on a touch screen: Jump, then Kick once in the air)
			return pad(if FighterController.Airborne() then "Kick" else "Jump")
		end,
		dummy = true,
	},
}

-- The card --------------------------------------------------------------------------------

local CARD_W = 300
local PAD = 18 -- inside the card's border
local LEFT = 100 -- px from the left edge: clear of the HUD's rail (client/HUD: 10 + 76 + 14)
local LEFT_TOUCH = 70 -- (10 + 52 + 8)

local stepLabel: TextLabel
local titleLabel: TextLabel
local bodyLabel: TextLabel
local barTrack: Frame
local barFill: Frame
local mainButton: TextButton
local skipButton: TextButton
local pop: UIScale

-- What the card shows now (its text is picked for the device when it's laid out).
type Shown = { step: string, title: string, says: Says, progress: number, button: string? }
local shown: Shown? = nil
local mainAction: (() -> ())? = nil

local layout: () -> () -- (below)

local function build()
	if gui then
		return
	end
	local g = UI.new("ScreenGui", {
		Name = "KD_Tutorial",
		ResetOnSpawn = false,
		DisplayOrder = 15, -- (over the menu: the first steps are in it)
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		Enabled = false,
		Parent = player:WaitForChild("PlayerGui"),
	})
	UI.autoScale(g)
	gui = g
	local c = UI.new("Frame", {
		Name = "Card",
		BackgroundColor3 = T.Panel,
		BorderSizePixel = 0,
		Size = UDim2.fromOffset(CARD_W, 200),
		Parent = g,
	})
	UI.steelFrame(c, "Panel", 0.6)
	UI.pad(PAD).Parent = c
	pop = UI.new("UIScale", { Name = "Pop", Parent = c })
	card = c
	stepLabel = UI.label("TUTORIAL", { Font = T.Title, TextSize = 13, TextColor3 = T.OnPanelSub, Size = UDim2.new(1, -30, 0, 16), Parent = c })
	UI.icon("Training", { AnchorPoint = Vector2.new(1, 0), Position = UDim2.fromScale(1, 0), Size = UDim2.fromOffset(26, 26), Parent = c })
	titleLabel = UI.label("", { Font = T.Title, TextSize = 24, TextWrapped = true, Parent = c })
	UI.goldText(titleLabel)
	bodyLabel = UI.label("", { TextSize = 15, TextColor3 = T.OnPanel, TextWrapped = true, TextYAlignment = Enum.TextYAlignment.Top, Parent = c })
	barTrack, barFill = UI.track({ Size = UDim2.new(1, 0, 0, 10), Parent = c })
	-- (built with words, so the icon sits beside them; fill() sets what it says)
	mainButton = UI.iconButton("Play", "Fight!", { Name = "Go", Size = UDim2.new(0.5, -4, 0, 34), Font = T.Title, Role = "Go", Parent = c })
	skipButton = UI.iconButton("GiveUp", "Skip tutorial", {
		Name = "Skip",
		AnchorPoint = Vector2.new(1, 0),
		Size = UDim2.new(0.5, -4, 0, 34),
		TextSize = 13,
		Parent = c,
	}, function()
		Tutorial.Skip()
	end)
	-- (its place is in design px: it moves when the screen's scale changes)
	UI.onScale(function()
		if card and card.Parent then
			layout()
		end
	end)
end

-- Fit the card to its words (measured: the frame can't size itself to its contents), and
-- put it where it goes for the device: right of the rail half way down, or at the top on a touch
-- screen, where a thumb on the stick won't cover it.
function layout()
	local c = card :: Frame
	local touch = Device.Kind() == "Touch"
	local btnH = if touch then 68 else 34
	local inner = CARD_W - 2 * PAD
	local titleH = math.ceil(UI.textSize(titleLabel.Text, 24, T.Title, inner).Y)
	local bodyH = math.ceil(UI.textSize(bodyLabel.Text, 15, T.Body, inner).Y)
	local y = 20
	titleLabel.Position = UDim2.fromOffset(0, y)
	titleLabel.Size = UDim2.new(1, 0, 0, titleH)
	y += titleH + 6
	bodyLabel.Position = UDim2.fromOffset(0, y)
	bodyLabel.Size = UDim2.new(1, 0, 0, bodyH)
	y += bodyH + 12
	barTrack.Position = UDim2.fromOffset(0, y)
	y += 10 + 12
	mainButton.Position = UDim2.fromOffset(0, y)
	mainButton.Size = UDim2.new(0.5, -4, 0, btnH)
	skipButton.Position = UDim2.new(1, 0, 0, y)
	skipButton.Size = UDim2.new(0.5, -4, 0, btnH)
	y += btnH
	c.Size = UDim2.fromOffset(CARD_W, y + 2 * PAD)
	if touch then
		c.AnchorPoint = Vector2.new(0, 0)
		c.Position = UDim2.fromOffset(math.floor(LEFT_TOUCH * UI.screenScale() + 0.5), 8)
	else
		c.AnchorPoint = Vector2.new(0, 0.5)
		c.Position = UDim2.new(0, math.floor(LEFT * UI.screenScale() + 0.5), 0.5, 0)
	end
	Menu.Reserve((if touch then LEFT_TOUCH else LEFT) + CARD_W + 8)
end

-- Put what's shown on the card in the words for the device in use.
local function fill()
	local s = shown
	if not s then
		return
	end
	stepLabel.Text = s.step
	titleLabel.Text = s.title
	bodyLabel.Text = s.says[Device.Kind()] or s.says.Keyboard or ""
	mainButton.Visible = s.button ~= nil
	mainButton.Text = s.button or ""
	layout()
	-- a button to press: a controller's selection goes onto it
	if s.button ~= nil and Device.Kind() == "Gamepad" then
		GuiService.SelectedObject = mainButton
	end
end

local function show(step: string, title: string, says: Says, progress: number, button: string?, action: (() -> ())?)
	build()
	shown = { step = step, title = title, says = says, progress = progress, button = button }
	mainAction = action
	fill()
	TweenService:Create(barFill, TweenInfo.new(0.3), { Size = UDim2.fromScale(math.clamp(progress, 0, 1), 1) }):Play()
	local g = gui :: ScreenGui
	if not g.Enabled then
		g.Enabled = true
		Sfx.Play("Open")
	end
	pop.Scale = 0.92
	TweenService:Create(pop, TweenInfo.new(0.18, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Scale = 1 }):Play()
end

local function hide()
	shown = nil -- (first: with nothing shown, the selection isn't held on the card's button)
	Spotlight.Clear()
	local g = gui
	if g and g.Enabled then
		g.Enabled = false
		Sfx.Play("Close")
		local sel = GuiService.SelectedObject
		if sel and sel:IsDescendantOf(g) then
			GuiService.SelectedObject = nil
		end
	end
	Menu.Reserve(0)
end

-- Running it ------------------------------------------------------------------------------

-- Waits until `cond` holds; false if this run was ended meanwhile.
local function waitUntil(run: number, cond: () -> boolean): boolean
	while running == run do
		if cond() then
			return true
		end
		task.wait(0.15)
	end
	return false
end

local function run(id: number)
	-- welcome (no button: it just plays), and into the tutorial ring (spins to spin with, the
	-- first time)
	show("TUTORIAL", "Welcome, fighter", same("Win your first moves, then learn to fight. It takes about two minutes and pays " .. Config.TutorialCash .. " Cash."), 0, nil, nil)
	invoke("Start")
	local shownAt = os.clock()
	if not waitUntil(id, function()
		return os.clock() - shownAt > 3.5
	end) then
		return
	end
	for i, step in STEPS do
		resetSeen()
		show(`STEP {i} OF {#STEPS}`, step.title, step.text, (i - 1) / #STEPS, nil, nil)
		Spotlight.Set(step.spot, step.dim)
		Spotlight.World(if step.dummy then nearestDummy else nil)
		if step.enter then
			step.enter()
		end
		if not waitUntil(id, step.done) then
			return
		end
		Spotlight.Clear()
		Funnel.Step("Onboarding", i)
		Sfx.Play("Points")
		task.wait(0.5)
		if running ~= id then
			return
		end
	end
	local r = invoke("Done")
	Sfx.Reward("Legendary")
	local paid = if r.ok and r.cash then ` +{r.cash} Cash.` else ""
	local finished = false
	show("TUTORIAL COMPLETE", "You're ready!", same(`Now go win some fights.{paid} Level up and go on killstreaks for more Move spins; the Training gym is open whenever you want to practise.`), 1, "Fight!", function()
		finished = true
	end)
	Spotlight.Set(function()
		return mainButton
	end, true)
	waitUntil(id, function()
		return finished
	end)
	if running == id then
		running += 1
		hide()
		invoke("Leave") -- (back to the arena)
	end
end

function Tutorial.Start()
	running += 1
	local id = running
	task.spawn(run, id)
end

function Tutorial.Skip()
	running += 1
	hide()
	-- (marks it seen if it isn't done, and takes you back to the arena either way)
	task.spawn(invoke, "Skip")
end

function Tutorial.Running(): boolean
	return gui ~= nil and gui.Enabled
end

function Tutorial.Begin()
	build()
	mainButton.Activated:Connect(function()
		local action = mainAction
		if action then
			action()
		end
	end)
	Menu.OnSkipTutorial = Tutorial.Skip
	Menu.TutorialRunning = Tutorial.Running
	-- a new device: the card's words (and its place) for it
	Device.Changed:Connect(function()
		if shown then
			fill()
		end
	end)
	-- With a controller, the selection stays on the card's button while it shows one: it's the only
	-- way on (B, or a menu closing, lets go of it, and it comes straight back).
	GuiService:GetPropertyChangedSignal("SelectedObject"):Connect(function()
		if GuiService.SelectedObject ~= nil then
			return
		end
		task.defer(function()
			local s, g = shown, gui
			local up = s ~= nil and s.button ~= nil and g ~= nil and g.Enabled
			if up and GuiService.SelectedObject == nil and Device.Kind() == "Gamepad" and not Menu.IsOpen() then
				GuiService.SelectedObject = mainButton
			end
		end)
	end)
	MovesPanel.Won.Event:Connect(function()
		seen.won += 1
	end)
	MovesPanel.Equipped.Event:Connect(function()
		seen.equipped = true
	end)
	FighterController.MoveStarted:Connect(function(binding: string)
		if binding == "Basic1" or binding == "Basic2" then
			seen.jab = true
		elseif binding == "Kick" then
			seen.kick = true
			if FighterController.Airborne() then
				seen.airKickAt = os.clock()
				seen.airKicks += 1
			end
		elseif string.sub(binding, 1, 4) == "Slot" then
			seen.slot = true
		end
	end)
	FighterController.HitSent:Connect(function(_victim: Model, binding: string)
		if binding == "HoldLeft" or binding == "HoldRight" then
			seen.holdHits += 1
		elseif binding == "Kick" and os.clock() - seen.airKickAt < 2 then
			seen.flyingHit = true
		end
	end)
	task.spawn(function()
		while true do
			if CameraController.LockTarget() ~= nil then
				seen.locked = true
			end
			task.wait(0.1)
		end
	end)
	-- a new player (or one who left halfway through): it plays as soon as the profile is here
	local offered = false
	local function check()
		local p = State.Profile
		if offered or not p then
			return
		end
		offered = true
		if p.tutorial == "" or p.tutorial == "started" then
			task.delay(1, Tutorial.Start)
		end
	end
	State.ProfileChanged:Connect(check)
	check()
end

return Tutorial

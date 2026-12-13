--!strict
-- The tutorial: a card at the left of the screen walks a new player through
--   1. their Moves: spinning for starter moves (the server makes sure there are spins for it)
--      and putting one on a key (equipping is free),
--   2. the basics on a training dummy: a held fist swung with the mouse, both fists locked on,
--      a jab, a kick, their new move, a grab,
--   3. an advanced move: run, jump and kick in the air to fly at the dummy leg first.
-- It plays in its own ring (MapBuilder's tutorial ring: dummies, no hazards); the server moves
-- the player in when it starts and back to the arena when it ends. Each step waits for the player
-- to do it. It plays by itself for a player who hasn't finished or skipped it (a new player
-- spawns in the ring), and Menu > Codes or the menu's "?" replays it. Finishing pays
-- Config.TutorialCash once (server/ShopService).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Remotes = require(Shared.Remotes)

local CameraController = require(script.Parent.CameraController)
local FighterController = require(script.Parent.FighterController)
local Menu = require(script.Parent.Menu)
local MovesPanel = require(script.Parent.MovesPanel)
local Sfx = require(script.Parent.Sfx)
local State = require(script.Parent.State)
local UI = require(script.Parent.UI)

local Tutorial = {}

local player = Players.LocalPlayer
local T = UI.Theme

type Step = {
	title: string,
	text: string,
	enter: (() -> ())?,
	done: () -> boolean,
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

local STEPS: { Step } = {
	{
		title = "Open your Moves",
		text = "Press M (or the Moves button at the top) to open your moves.",
		done = function()
			return Menu.IsOpen() and Menu.Tab() == "Moves"
		end,
	},
	{
		title = "Spin for starter moves",
		text = "Press SPIN to win a move. Use the spins you have: your first ones are on us.",
		enter = function()
			if not Menu.IsOpen() then
				Menu.Open("Moves")
			end
		end,
		done = function()
			local spins = profile().spins or 0
			return not MovesPanel.Busy() and (seen.won >= 2 or (seen.won >= 1 and spins <= 0) or (spins <= 0 and count(profile().ownedMoves) > 0))
		end,
	},
	{
		title = "Equip a move",
		text = "Click a move you won, then a key under the preview (R, T, C or X). Equipping is free.",
		done = function()
			return seen.equipped or anyEquipped()
		end,
	},
	{
		title = "Swing a fist",
		text = "Walk up to a dummy. Hold the LEFT or RIGHT mouse button and move the mouse: that fist follows it. Hit the dummy twice.",
		enter = function()
			if Menu.IsOpen() then
				Menu.Close() -- (the moves are done: on to the fighting)
			end
		end,
		done = function()
			return seen.holdHits >= 2
		end,
	},
	{
		title = "Lock on",
		text = "Hold BOTH mouse buttons while facing the dummy: a red dot marks who you're locked onto, and you keep facing them until you let go.",
		done = function()
			return seen.locked
		end,
	},
	{
		title = "Jab",
		text = "Double-click a mouse button for a quick jab.",
		done = function()
			return seen.jab
		end,
	},
	{
		title = "Kick",
		text = "Press Z to kick.",
		done = function()
			return seen.kick
		end,
	},
	{
		title = "Your new move",
		text = "Press the key you put your move on (R, T, C or X) to use it.",
		done = function()
			return seen.slot or not anyEquipped()
		end,
	},
	{
		title = "Grab",
		text = "Get close and press Q (left hand) or E (right hand) to grab the dummy. Press it again to let go.",
		done = function()
			return FighterController.Gripping("Left") or FighterController.Gripping("Right")
		end,
	},
	{
		title = "Advanced: flying kick",
		text = "Back off a few steps. Run at the dummy (hold Shift), jump (Space), then press Z in the air: you fly at them leg first. Land it!",
		done = function()
			return seen.flyingHit or seen.airKicks >= 4 -- (four tries: good enough)
		end,
	},
}

-- The card --------------------------------------------------------------------------------

local stepLabel: TextLabel
local titleLabel: TextLabel
local bodyLabel: TextLabel
local barFill: Frame
local mainButton: TextButton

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
	gui = g
	local c = UI.panel({
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0, 14, 0.5, 0),
		Size = UDim2.fromOffset(320, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		Parent = g,
	})
	UI.goldFrame(c, 2)
	UI.pad(14).Parent = c
	UI.list(Enum.FillDirection.Vertical, 6).Parent = c
	card = c
	stepLabel = UI.label("TUTORIAL", { Font = T.Bold, TextSize = 12, TextColor3 = T.Sub, LayoutOrder = 1, Parent = c })
	titleLabel = UI.label("", { Font = T.Fancy, TextSize = 24, Size = UDim2.new(1, 0, 0, 28), LayoutOrder = 2, Parent = c })
	UI.goldText(titleLabel)
	bodyLabel = UI.label("", {
		TextSize = 15,
		TextWrapped = true,
		AutomaticSize = Enum.AutomaticSize.Y,
		Size = UDim2.new(1, 0, 0, 20),
		TextYAlignment = Enum.TextYAlignment.Top,
		LayoutOrder = 3,
		Parent = c,
	})
	local bar = UI.new("Frame", {
		BackgroundColor3 = T.Bg,
		BorderSizePixel = 0,
		Size = UDim2.new(1, 0, 0, 6),
		LayoutOrder = 4,
		Parent = c,
	}, { UI.corner(3) :: Instance })
	barFill = UI.new("Frame", { BackgroundColor3 = T.Accent, BorderSizePixel = 0, Size = UDim2.fromScale(0, 1), Parent = bar }, { UI.corner(3) :: Instance })
	local row = UI.new("Frame", { BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 34), LayoutOrder = 5, Parent = c })
	mainButton = UI.button("", { Size = UDim2.new(0.55, -4, 1, 0), Font = T.Title, Parent = row })
	UI.accent(mainButton)
	UI.button("Skip tutorial", {
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.fromScale(1, 0),
		Size = UDim2.new(0.45, -4, 1, 0),
		TextSize = 13,
		Parent = row,
	}, function()
		Tutorial.Skip()
	end)
end

local mainAction: (() -> ())? = nil
local function show(step: string, title: string, text: string, progress: number, button: string?, action: (() -> ())?)
	build()
	stepLabel.Text = step
	titleLabel.Text = title
	bodyLabel.Text = text
	TweenService:Create(barFill, TweenInfo.new(0.3), { Size = UDim2.fromScale(math.clamp(progress, 0, 1), 1) }):Play()
	mainButton.Visible = button ~= nil
	mainButton.Text = button or ""
	mainAction = action
	local g = gui :: ScreenGui
	if not g.Enabled then
		g.Enabled = true
		Sfx.Play("Open")
	end
	local c = card :: Frame
	local scale = c:FindFirstChildOfClass("UIScale") or UI.new("UIScale", { Parent = c })
	scale.Scale = 0.92
	TweenService:Create(scale, TweenInfo.new(0.18, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Scale = 1 }):Play()
end

local function hide()
	if gui and gui.Enabled then
		gui.Enabled = false
	end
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
	show("TUTORIAL", "Welcome, fighter", "Win your first moves, then learn to fight. It takes about two minutes and pays " .. Config.TutorialCash .. " Cash.", 0, nil, nil)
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
		if step.enter then
			step.enter()
		end
		if not waitUntil(id, step.done) then
			return
		end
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
	show("TUTORIAL COMPLETE", "You're ready!", `Now go win some fights.{paid} Level up and go on killstreaks for more Move spins; the Training gym is open whenever you want to practise.`, 1, "Fight!", function()
		finished = true
	end)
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

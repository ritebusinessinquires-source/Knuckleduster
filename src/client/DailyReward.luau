--!strict
-- The daily reward window: seven day cards in a row (shared/Config.DailyRewards), the days of
-- this week's streak already had in green with a tick, today's in yellow (it pulses while it's
-- waiting) and the days to come in slate. CLAIM takes today's (ClaimDaily: the server checks it's
-- due and pays it); once it's had, a countdown to the next one shows instead. Miss a day and the
-- streak starts over at Day 1 (shared/Daily); after Day 7 it goes round again.
-- It opens by itself once a visit when a reward is waiting (not over the tutorial or a menu),
-- and from the rail's Daily button any time; the rail button wears a red "!" while one waits.
-- Controller: it opens with CLAIM (or Close) selected; B closes it (Main).

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Daily = require(Shared.Daily)
local Remotes = require(Shared.Remotes)

local Device = require(script.Parent.Device)
local Funnel = require(script.Parent.Funnel)
local Sfx = require(script.Parent.Sfx)
local State = require(script.Parent.State)
local UI = require(script.Parent.UI)

local DailyReward = {}

local player = Players.LocalPlayer
local T = UI.Theme

DailyReward.Toast = function(_text: string, _color: Color3?) end -- set by Main (HUD.Toast)
DailyReward.OnBadge = function(_on: boolean) end -- set by Main: the rail button's red "!"
DailyReward.OnOpen = function() end -- set by Main: shut what this would cover (the menu)
DailyReward.Blocked = function(): boolean -- set by Main: true while it mustn't pop up by itself
	return false
end

-- The window at the 1280 x 720 design size (UI.autoScale shrinks it on a small screen; a touch
-- screen gets it a fifth bigger, so CLAIM and Close stay thumb-sized on a phone).
local W, H = 700, 320
local PAD = 22
local TOP = 44
local CARD_W, CARD_H, CARD_GAP = 84, 124, 8

local gui: ScreenGui
local window: Frame
local pop: UIScale
local content: Frame? = nil
local countdown: TextLabel? = nil
local claimButton: TextButton? = nil
local busy = false
local popped = false -- it has opened by itself this visit
local gotAt = os.clock() -- when the profile we have came (its nextIn counts from then)
local refetching = false

type DailyView = { streak: number, claimable: boolean, nextIn: number }

local function view(): DailyView?
	local p = State.Profile
	local d = p and p.daily
	if type(d) == "table" and type(d.streak) == "number" and type(d.nextIn) == "number" then
		return d :: any
	end
	return nil
end

-- What a day's reward is, in a word or two ("75 Cash", "1 Spin", "2 Spins +250").
local function rewardText(r: { spins: number?, cash: number? }): string
	local parts = {}
	if r.spins and r.spins > 0 then
		table.insert(parts, if r.spins == 1 then "1 Spin" else `{r.spins} Spins`)
	end
	if r.cash and r.cash > 0 then
		table.insert(parts, if #parts > 0 then `+{r.cash}` else `{r.cash} Cash`)
	end
	return table.concat(parts, "\n")
end

local function secondsLeft(): number
	local d = view()
	if not d then
		return 0
	end
	return math.max(0, d.nextIn - (os.clock() - gotAt))
end

local function clock(sec: number): string
	local s = math.floor(sec)
	local h = s // 3600
	local m = (s % 3600) // 60
	if h > 0 then
		return `{h}h {m}m`
	end
	return `{m}m {s % 60}s`
end

-- One day's card. `state`: "had" (claimed this week), "today" or "later".
local function card(parent: Instance, day: number, state: string): Frame
	local r = Config.DailyRewards[day]
	local c = UI.new("Frame", {
		Name = `Day{day}`,
		BackgroundColor3 = T.Panel2,
		BorderSizePixel = 0,
		Size = UDim2.fromOffset(CARD_W, CARD_H),
		LayoutOrder = day,
		Parent = parent,
	})
	UI.steelFrame(c, "Rarity", 0.5)
	UI.tint(c, if state == "had" then T.Good elseif state == "today" then T.Accent else T.Panel2)
	local dayLabel = UI.label(if state == "today" then "TODAY" else `DAY {day}`, {
		Name = "Day",
		Font = T.Title,
		TextSize = 15,
		TextXAlignment = Enum.TextXAlignment.Center,
		Position = UDim2.fromOffset(0, 8),
		Size = UDim2.new(1, 0, 0, 18),
		ZIndex = 3,
		Parent = c,
	})
	UI.goldText(dayLabel)
	UI.icon(if (r.spins or 0) > 0 then "Spin" else "Coin", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(0.5, 0, 0, 56),
		Size = UDim2.fromOffset(if day == #Config.DailyRewards then 48 else 40, if day == #Config.DailyRewards then 48 else 40),
		ZIndex = 3,
		Parent = c,
	})
	local text = rewardText(r)
	local amount = UI.label(text, {
		Name = "Amount",
		Font = T.Title,
		TextSize = if string.find(text, "\n") then 13 else 15,
		TextXAlignment = Enum.TextXAlignment.Center,
		TextYAlignment = Enum.TextYAlignment.Center,
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 0, 1, -6),
		Size = UDim2.new(1, 0, 0, 32),
		ZIndex = 3,
		Parent = c,
	})
	UI.outline(amount, 2)
	if state == "had" then
		UI.icon("Check", {
			Name = "Had",
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.new(1, -8, 0, 8),
			Size = UDim2.fromOffset(30, 30),
			ZIndex = 4,
			Parent = c,
		})
	elseif state == "today" then
		local beat = UI.new("UIScale", { Parent = c })
		TweenService:Create(beat, TweenInfo.new(0.7, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true), { Scale = 1.07 }):Play()
	end
	return c
end

local claim: () -> ()

-- Draw the inside for the profile we have.
local function draw()
	local old = content
	if old then
		old:Destroy()
	end
	countdown = nil
	claimButton = nil
	local d = view()
	local f = UI.new("Frame", { Name = "Content", BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1), Parent = window })
	content = f

	local title = UI.plate("DAILY REWARD", {
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.fromScale(0.5, 0),
		Size = UDim2.fromOffset(300, TOP),
		Font = T.Fancy,
		TextSize = 20,
		Parent = f,
	}, "Header")
	UI.goldText(title)
	UI.iconButton("Close", "", {
		Name = "Close",
		Role = "Bad",
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.fromScale(1, 0),
		Size = UDim2.fromOffset(TOP, TOP),
		Sound = false, -- (Close plays its own)
		Parent = f,
	}, function()
		DailyReward.Close()
	end)

	local streak = if d then d.streak else 1
	local claimable = d ~= nil and d.claimable
	local had = if claimable then streak - 1 else streak -- days of the streak already had
	local sub = if claimable
		then (if streak > 1 then `Day {streak} of your streak! Come back every day: miss one and it starts over.` else "Come back every day for a bigger reward. Miss a day and it starts over.")
		else `{had}-day streak! Come back tomorrow for Day {had + 1}. Miss a day and it starts over.`
	UI.label(sub, {
		Name = "Streak",
		Font = T.Bold,
		TextSize = 14,
		TextColor3 = T.OnPanel,
		TextXAlignment = Enum.TextXAlignment.Center,
		TextWrapped = true,
		Position = UDim2.fromOffset(0, TOP + 6),
		Size = UDim2.new(1, 0, 0, 22),
		Parent = f,
	})

	local row = UI.new("Frame", {
		Name = "Days",
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(0, TOP + 36),
		Size = UDim2.new(1, 0, 0, CARD_H),
		Parent = f,
	}, {
		UI.list(Enum.FillDirection.Horizontal, CARD_GAP, Enum.HorizontalAlignment.Center) :: Instance,
	})
	-- this week's place in the streak: today's card, the ones before it had, the ones after to come
	local todayIdx = Daily.Index(if claimable then streak else math.max(streak, 1))
	for day = 1, #Config.DailyRewards do
		local state = if day < todayIdx then "had" elseif day > todayIdx then "later" elseif claimable then "today" else "had"
		if not d then
			state = "later"
		end
		card(row, day, state)
	end

	local foot = TOP + 36 + CARD_H + 14
	if claimable then
		local r = Daily.Reward(streak)
		claimButton = UI.iconButton(if (r.spins or 0) > 0 then "Spin" else "Coin", "CLAIM", {
			Name = "Claim",
			Role = "Go",
			AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.new(0.5, 0, 0, foot),
			Size = UDim2.fromOffset(220, 52),
			TextSize = 24,
			Sound = false, -- (the reward plays its own)
			Parent = f,
		}, function()
			claim()
		end)
	else
		local l = UI.plate(if d then `Next reward in {clock(secondsLeft())}` else "Loading...", {
			Name = "Next",
			AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.new(0.5, 0, 0, foot + 4),
			Size = UDim2.fromOffset(300, 42),
			TextSize = 18,
			Parent = f,
		}, "Inset")
		countdown = l
	end
end

local function badge()
	local d = view()
	DailyReward.OnBadge(d ~= nil and d.claimable)
end

local function selectInside()
	if Device.Kind() ~= "Gamepad" or not window.Visible then
		return
	end
	local b = claimButton or (content and content:FindFirstChild("Close"))
	if b and b:IsA("GuiObject") then
		GuiService.SelectedObject = b
	end
end

claim = function()
	if busy then
		return
	end
	busy = true
	local ok, r = pcall(function()
		return Remotes.Function("ClaimDaily"):InvokeServer()
	end)
	busy = false
	if not ok or type(r) ~= "table" then
		DailyReward.Toast("Couldn't reach the server. Try again.", T.Bad)
		Sfx.Play("Error")
		return
	end
	if not r.ok then
		DailyReward.Toast(r.reason or "Failed.", T.Bad)
		Sfx.Play("Error")
		return
	end
	local got = {}
	if (r.spins or 0) > 0 then
		table.insert(got, if r.spins == 1 then "+1 Spin" else `+{r.spins} Spins`)
	end
	if (r.cash or 0) > 0 then
		table.insert(got, `+{r.cash} Cash`)
	end
	DailyReward.Toast(`Day {r.streak} reward: {table.concat(got, ", ")}!`, T.Good)
	Sfx.Reward(if Daily.Index(r.streak) == #Config.DailyRewards then "Legendary" elseif (r.spins or 0) > 0 then "Rare" else "Common")
	-- (the server sends the new profile; until it comes, show it as had)
	local p = State.Profile
	if p and type(p.daily) == "table" then
		p.daily.claimable = false
		p.daily.streak = r.streak
	end
	badge()
	if window.Visible then
		draw()
		selectInside()
	end
end

function DailyReward.Open()
	DailyReward.OnOpen()
	local opening = not window.Visible
	if opening then
		Sfx.Play("Open")
		pop.Scale = 0.9
		TweenService:Create(pop, TweenInfo.new(0.18, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Scale = 1 }):Play()
		Funnel.Step("Daily", "Shown")
	end
	window.Visible = true
	State.SetUIOpen(true)
	draw()
	selectInside()
end

-- `sound`: "Close" unless said (Main passes "Back" for a controller's B).
function DailyReward.Close(sound: string?)
	if not window or not window.Visible then
		return
	end
	Sfx.Play(sound or "Close")
	window.Visible = false
	State.SetUIOpen(false)
	local sel = GuiService.SelectedObject
	if sel and sel:IsDescendantOf(gui) then
		GuiService.SelectedObject = nil
	end
end

function DailyReward.Toggle()
	if DailyReward.IsOpen() then
		DailyReward.Close()
	else
		DailyReward.Open()
	end
end

function DailyReward.IsOpen(): boolean
	local w: Frame? = window -- (nil until Start)
	return w ~= nil and w.Visible
end

-- Ask the server for the profile again (the day turned over while we watched the countdown).
local function refetch()
	if refetching then
		return
	end
	refetching = true
	task.spawn(function()
		local ok, v = pcall(function()
			return Remotes.Function("GetProfile"):InvokeServer()
		end)
		refetching = false
		if ok and type(v) == "table" then
			State.Profile = v
			gotAt = os.clock()
			badge()
			if window.Visible then
				draw()
				selectInside()
			end
		end
	end)
end

-- Open by itself once a visit, the first time a reward is waiting and nothing's in the way.
local function maybePop()
	if popped then
		return
	end
	local d = view()
	if not d or not d.claimable then
		return
	end
	if DailyReward.Blocked() or State.UIOpen or DailyReward.IsOpen() then
		return
	end
	popped = true
	DailyReward.Open()
end

function DailyReward.Start()
	gui = UI.new("ScreenGui", {
		Name = "KD_Daily",
		ResetOnSpawn = false,
		DisplayOrder = 12,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		Parent = player:WaitForChild("PlayerGui"),
	})
	UI.autoScale(gui)
	-- (the touch size is a scale on a holder: the window's own scale is its pop as it opens)
	local holder = UI.new("Frame", {
		Name = "Holder",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(W, H),
		Parent = gui,
	})
	local touchScale = UI.new("UIScale", { Name = "Touch", Parent = holder })
	window = UI.new("Frame", {
		Name = "Window",
		BackgroundColor3 = T.Panel,
		BorderSizePixel = 0,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(1, 1),
		Visible = false,
		Active = true, -- (clicks on the window stay off the camera)
		-- a controller's selection stays inside
		SelectionGroup = true,
		SelectionBehaviorUp = Enum.SelectionBehavior.Stop,
		SelectionBehaviorDown = Enum.SelectionBehavior.Stop,
		SelectionBehaviorLeft = Enum.SelectionBehavior.Stop,
		SelectionBehaviorRight = Enum.SelectionBehavior.Stop,
		Parent = holder,
	})
	UI.steelFrame(window, "Panel", 0.8)
	UI.pad(PAD).Parent = window
	pop = UI.new("UIScale", { Name = "Pop", Parent = window })
	local function fit()
		touchScale.Scale = if Device.Kind() == "Touch" then 1.2 else 1
	end
	fit()
	Device.Changed:Connect(fit)
	draw()

	State.ProfileChanged:Connect(function()
		gotAt = os.clock()
		badge()
		if window.Visible and not busy then
			draw()
			selectInside()
		end
		task.delay(4, maybePop) -- (a moment after joining: let the world and the hint come first)
	end)
	State.UIChanged:Connect(function(open: boolean)
		if not open then
			task.delay(1, maybePop)
		end
	end)
	-- the countdown, and a fresh profile when it runs out
	task.spawn(function()
		while true do
			task.wait(1)
			local d = view()
			if d and not d.claimable then
				local left = secondsLeft()
				local l = countdown
				if l and window.Visible then
					l.Text = `Next reward in {clock(left)}`
				end
				if left <= 0 then
					refetch()
				end
			end
			-- (blocked a while ago: the tutorial ending doesn't say so, so look again now and then)
			if not popped then
				maybePop()
			end
		end
	end)
	badge()
end

return DailyReward

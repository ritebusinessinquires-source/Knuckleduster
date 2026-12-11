--!strict
-- In-fight HUD: balance and stamina, round timer and scores, kill feed with "Copy move",
-- map vote, round results, prompts, slot bar, overhead name/balance tags and hit effects.

local Debris = game:GetService("Debris")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Icons = require(Shared.Icons)
local Remotes = require(Shared.Remotes)
local Styles = require(Shared.Styles)

local FighterController = require(script.Parent.FighterController)
local IconRenderer = require(script.Parent.IconRenderer)
local State = require(script.Parent.State)
local UI = require(script.Parent.UI)

local HUD = {}

local player = Players.LocalPlayer
local T = UI.Theme

HUD.OnMenu = function() end
HUD.OnEditor = function() end

local gui: ScreenGui
local toastHolder: Frame

function HUD.Toast(text: string, color: Color3?)
	if not toastHolder then
		return
	end
	local l = UI.label(text, {
		Size = UDim2.new(1, 0, 0, 30),
		TextXAlignment = Enum.TextXAlignment.Center,
		Font = T.Bold,
		TextSize = 18,
		TextColor3 = color or T.Text,
		TextStrokeTransparency = 0.5,
		Parent = toastHolder,
	})
	task.delay(3.5, function()
		TweenService:Create(l, TweenInfo.new(0.4), { TextTransparency = 1, TextStrokeTransparency = 1 }):Play()
		task.wait(0.4)
		l:Destroy()
	end)
	local kids = toastHolder:GetChildren()
	if #kids > 5 then
		for _, k in kids do
			if k:IsA("TextLabel") then
				k:Destroy()
				break
			end
		end
	end
end

local function bar(parent: Instance, y: number, color: Color3, label: string): (Frame, TextLabel)
	local back = UI.new("Frame", {
		BackgroundColor3 = T.Bg,
		BackgroundTransparency = 0.2,
		Size = UDim2.new(1, 0, 0, 18),
		Position = UDim2.fromOffset(0, y),
		BorderSizePixel = 0,
		Parent = parent,
	})
	UI.corner(6).Parent = back
	local fill = UI.new("Frame", { BackgroundColor3 = color, Size = UDim2.fromScale(1, 1), BorderSizePixel = 0, Parent = back })
	UI.corner(6).Parent = fill
	local text = UI.label(label, {
		Size = UDim2.fromScale(1, 1),
		Position = UDim2.fromOffset(8, 0),
		TextSize = 13,
		Font = T.Bold,
		TextStrokeTransparency = 0.6,
		Parent = back,
	})
	return fill, text
end

-- Overhead tags ---------------------------------------------------------------------------

local tags: { [Model]: BillboardGui } = {}

local function addTag(model: Model)
	if tags[model] or model == player.Character then
		return
	end
	local head = model:FindFirstChild("Head") or model:WaitForChild("Head", 10)
	if not head or tags[model] then
		return
	end
	local bb = UI.new("BillboardGui", {
		Name = "KD_Tag",
		Size = UDim2.fromOffset(140, 40),
		StudsOffset = Vector3.new(0, 2.6, 0),
		AlwaysOnTop = true,
		MaxDistance = 90,
		Adornee = head,
		Parent = gui,
	})
	local owner = Players:GetPlayerFromCharacter(model)
	local name = UI.label(if owner then owner.DisplayName else model.Name, {
		Size = UDim2.new(1, 0, 0, 18),
		TextXAlignment = Enum.TextXAlignment.Center,
		Font = T.Bold,
		TextSize = 14,
		TextStrokeTransparency = 0.4,
		Parent = bb,
	})
	local back = UI.new("Frame", {
		BackgroundColor3 = T.Bg,
		BackgroundTransparency = 0.3,
		Size = UDim2.new(0.8, 0, 0, 6),
		Position = UDim2.new(0.1, 0, 0, 22),
		BorderSizePixel = 0,
		Parent = bb,
	})
	local fill = UI.new("Frame", { BackgroundColor3 = T.Accent, Size = UDim2.fromScale(1, 1), BorderSizePixel = 0, Parent = back })
	local function refresh()
		local b = (model:GetAttribute("Balance") or Config.MaxBalance) :: number
		fill.Size = UDim2.fromScale(math.clamp(b / Config.MaxBalance, 0, 1), 1)
		local vip = model:GetAttribute("VIP") == true
		name.TextColor3 = if vip then T.Accent2 else T.Text
		if model:GetAttribute("Downed") then
			fill.BackgroundColor3 = T.Bad
		elseif model:GetAttribute("Guarding") then
			fill.BackgroundColor3 = T.Blue
		else
			fill.BackgroundColor3 = T.Accent
		end
	end
	for _, a in { "Balance", "Downed", "Guarding", "VIP" } do
		model:GetAttributeChangedSignal(a):Connect(refresh)
	end
	refresh()
	tags[model] = bb
	model.AncestryChanged:Connect(function()
		if not model:IsDescendantOf(Workspace) then
			bb:Destroy()
			tags[model] = nil
		end
	end)
end

local function watchFighters()
	local function consider(inst: Instance)
		if inst:IsA("Model") then
			if inst:GetAttribute("KD_Fighter") then
				task.spawn(addTag, inst)
			else
				inst:GetAttributeChangedSignal("KD_Fighter"):Once(function()
					task.spawn(addTag, inst)
				end)
			end
		end
	end
	for _, d in Workspace:GetDescendants() do
		consider(d)
	end
	Workspace.DescendantAdded:Connect(consider)
end

-- Effects ---------------------------------------------------------------------------------

local function burst(pos: Vector3, color: Color3, size: number)
	local p = Instance.new("Part")
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.Transparency = 1
	p.Size = Vector3.one * 0.2
	p.Position = pos
	p.Parent = Workspace
	local e = Instance.new("ParticleEmitter")
	e.Color = ColorSequence.new(color)
	e.LightEmission = 0.7
	e.Speed = NumberRange.new(8, 18)
	e.Lifetime = NumberRange.new(0.15, 0.35)
	e.SpreadAngle = Vector2.new(180, 180)
	e.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, size), NumberSequenceKeypoint.new(1, 0) })
	e.Rate = 0
	e.Parent = p
	e:Emit(math.floor(8 + size * 10))
	Debris:AddItem(p, 1)
end

local function damageNumber(pos: Vector3, damage: number, color: Color3)
	local a = Instance.new("Part")
	a.Anchored = true
	a.CanCollide = false
	a.CanQuery = false
	a.Transparency = 1
	a.Size = Vector3.one * 0.2
	a.Position = pos
	a.Parent = Workspace
	local bb = UI.new("BillboardGui", { Size = UDim2.fromOffset(80, 40), AlwaysOnTop = true, Adornee = a, Parent = a })
	local l = UI.label(tostring(math.floor(damage + 0.5)), {
		Size = UDim2.fromScale(1, 1),
		TextXAlignment = Enum.TextXAlignment.Center,
		Font = T.Title,
		TextSize = math.clamp(16 + damage, 18, 40),
		TextColor3 = color,
		TextStrokeTransparency = 0.2,
		Parent = bb,
	})
	TweenService:Create(bb, TweenInfo.new(0.8), { StudsOffset = Vector3.new(0, 3, 0) }):Play()
	TweenService:Create(l, TweenInfo.new(0.8, Enum.EasingStyle.Quad, Enum.EasingDirection.In), { TextTransparency = 1, TextStrokeTransparency = 1 }):Play()
	Debris:AddItem(a, 0.9)
end

-- Build -----------------------------------------------------------------------------------

function HUD.Start()
	gui = UI.new("ScreenGui", {
		Name = "KD_HUD",
		ResetOnSpawn = false,
		IgnoreGuiInset = false,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		Parent = player:WaitForChild("PlayerGui"),
	})

	-- bottom-left: balance / stamina / style
	local stats = UI.new("Frame", {
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 18, 1, -18),
		Size = UDim2.fromOffset(280, 70),
		Parent = gui,
	})
	local styleLabel = UI.label("BRAWLER", { Font = T.Title, TextSize = 18, TextColor3 = T.Accent, Parent = stats })
	local balFill, balText = bar(stats, 24, T.Accent, "Balance")
	local stamFill, stamText = bar(stats, 46, Color3.fromRGB(150, 215, 90), "Stamina")

	-- top-left buttons
	local buttons = UI.new("Frame", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(18, 12),
		Size = UDim2.fromOffset(400, 36),
		Parent = gui,
	}, { UI.list(Enum.FillDirection.Horizontal, 8) })
	local menuBtn = UI.button("Menu [M]", { Size = UDim2.fromOffset(104, 34), Parent = buttons }, function()
		HUD.OnMenu()
	end)
	UI.accent(menuBtn)
	UI.button("Move Editor", { Size = UDim2.fromOffset(140, 34), Parent = buttons }, function()
		HUD.OnEditor()
	end)
	local trainBtn = UI.button("Training", { Size = UDim2.fromOffset(110, 34), Parent = buttons })
	trainBtn.Activated:Connect(function()
		Remotes.Event("Training"):FireServer(player:GetAttribute("InTraining") ~= true)
	end)
	local function refreshTrain()
		trainBtn.Text = if player:GetAttribute("InTraining") then "Back to Arena" else "Training"
	end
	player:GetAttributeChangedSignal("InTraining"):Connect(refreshTrain)
	refreshTrain()

	-- top centre: round
	local roundPanel = UI.panel({
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 10),
		Size = UDim2.fromOffset(330, 62),
		Parent = gui,
	})
	local roundTitle = UI.label("", {
		Size = UDim2.new(1, 0, 0, 26),
		Position = UDim2.fromOffset(0, 6),
		TextXAlignment = Enum.TextXAlignment.Center,
		Font = T.Title,
		TextSize = 20,
		Parent = roundPanel,
	})
	local roundSub = UI.label("", {
		Size = UDim2.new(1, 0, 0, 20),
		Position = UDim2.fromOffset(0, 34),
		TextXAlignment = Enum.TextXAlignment.Center,
		TextColor3 = T.Sub,
		TextSize = 14,
		Parent = roundPanel,
	})

	-- right: scoreboard + kill feed
	local scores = UI.panel({
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -14, 0, 12),
		Size = UDim2.fromOffset(210, 30),
		AutomaticSize = Enum.AutomaticSize.Y,
		Parent = gui,
	})
	UI.pad(8).Parent = scores
	UI.list(Enum.FillDirection.Vertical, 2).Parent = scores

	local feed = UI.new("Frame", {
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -14, 0, 250),
		Size = UDim2.fromOffset(330, 260),
		Parent = gui,
	}, { UI.list(Enum.FillDirection.Vertical, 4, Enum.HorizontalAlignment.Right) })

	-- centre prompts and toasts
	local prompt = UI.label("", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(0.5, 0, 0.62, 0),
		Size = UDim2.fromOffset(500, 40),
		TextXAlignment = Enum.TextXAlignment.Center,
		Font = T.Title,
		TextSize = 26,
		TextColor3 = T.Accent2,
		TextStrokeTransparency = 0.3,
		Parent = gui,
	})
	toastHolder = UI.new("Frame", {
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 84),
		Size = UDim2.fromOffset(600, 180),
		Parent = gui,
	}, { UI.list(Enum.FillDirection.Vertical, 2, Enum.HorizontalAlignment.Center) })

	-- crosshair
	UI.new("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(6, 6),
		BackgroundColor3 = T.Text,
		BackgroundTransparency = 0.3,
		BorderSizePixel = 0,
		Parent = gui,
	}, { UI.corner(3) })

	-- bottom centre: E R T C hotbar with pose icons (tap on touch screens)
	local slotBar = UI.new("Frame", {
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -12),
		Size = UDim2.fromOffset(4 * 92, 104),
		Parent = gui,
	}, { UI.list(Enum.FillDirection.Horizontal, 8, Enum.HorizontalAlignment.Center) })
	type SlotUI = { icon: ViewportFrame, name: TextLabel, cd: Frame, cdText: TextLabel, custom: Frame, moveId: string? }
	local slotUis: { SlotUI } = {}
	for i, key in Styles.SlotKeys do
		local btn = UI.new("TextButton", {
			Text = "",
			AutoButtonColor = false,
			BackgroundColor3 = T.Panel,
			BackgroundTransparency = 0.1,
			BorderSizePixel = 0,
			Size = UDim2.fromOffset(84, 104),
			LayoutOrder = i,
			Parent = slotBar,
		}, { UI.corner(10), UI.stroke(T.Panel2, 2) })
		local icon = IconRenderer.Create(nil, { Size = UDim2.fromOffset(76, 76), Position = UDim2.fromOffset(4, 4), Parent = btn })
		UI.corner(8).Parent = icon
		UI.label(key, {
			Font = T.Bold,
			TextSize = 18,
			TextColor3 = T.Bg,
			BackgroundColor3 = T.Accent2,
			BackgroundTransparency = 0,
			TextXAlignment = Enum.TextXAlignment.Center,
			Size = UDim2.fromOffset(24, 24),
			Position = UDim2.fromOffset(2, 2),
			ZIndex = 4,
			Parent = btn,
		})
		local custom = UI.new("Frame", { BackgroundColor3 = T.Blue, Size = UDim2.fromOffset(8, 8), Position = UDim2.new(1, -12, 0, 6), ZIndex = 4, Visible = false, Parent = btn }, { UI.corner(4) })
		local name = UI.label("-", { Size = UDim2.new(1, -6, 0, 20), Position = UDim2.fromOffset(3, 81), TextSize = 13, TextXAlignment = Enum.TextXAlignment.Center, TextTruncate = Enum.TextTruncate.AtEnd, Parent = btn })
		local cd = UI.new("Frame", { BackgroundColor3 = Color3.new(0, 0, 0), BackgroundTransparency = 0.35, BorderSizePixel = 0, AnchorPoint = Vector2.new(0, 1), Position = UDim2.fromOffset(4, 80), Size = UDim2.fromOffset(76, 0), ZIndex = 3, Parent = btn })
		local cdText = UI.label("", { Size = UDim2.fromOffset(76, 76), Position = UDim2.fromOffset(4, 4), TextXAlignment = Enum.TextXAlignment.Center, Font = T.Bold, TextSize = 22, ZIndex = 5, Parent = btn })
		btn.Activated:Connect(function()
			FighterController.Use(`Slot{i}`)
		end)
		slotUis[i] = { icon = icon, name = name, cd = cd, cdText = cdText, custom = custom, moveId = nil }
	end
	local function refreshHotbar()
		local p = State.Profile
		for i, ui in slotUis do
			local move = FighterController.Resolve(`Slot{i}`)
			ui.moveId = move and move.id
			ui.name.Text = if move then move.name else "-"
			IconRenderer.Set(ui.icon, Icons.For(move))
			local id = p and p.slots[i]
			ui.custom.Visible = id ~= nil and id ~= "" and move ~= nil and move.id == id
		end
	end
	local nextHotbar = 0
	-- shows only if the character's posable joints weren't found (helps bug reports)
	local rigWarning = UI.label("", {
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 16, 1, -70),
		Size = UDim2.fromOffset(420, 18),
		TextSize = 13,
		TextColor3 = T.Bad,
		Parent = gui,
	})
	RunService.RenderStepped:Connect(function()
		local t = os.clock()
		if t >= nextHotbar then
			nextHotbar = t + 0.5
			refreshHotbar()
			local n = FighterController.RigJoints()
			rigWarning.Text = if n and n < 8 then `Rig problem: only {n}/8 posable joints found` else ""
		end
		for _, ui in slotUis do
			local left, total = FighterController.CooldownLeft(ui.moveId)
			if left > 0 and total > 0 then
				ui.cd.Size = UDim2.fromOffset(76, math.floor(76 * math.clamp(left / total, 0, 1)))
				ui.cdText.Text = string.format("%.1f", left)
			else
				ui.cd.Size = UDim2.fromOffset(76, 0)
				ui.cdText.Text = ""
			end
		end
	end)

	-- vote / results panel
	local votePanel = UI.panel({
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 84),
		Size = UDim2.fromOffset(420, 120),
		Visible = false,
		Parent = gui,
	})
	UI.label("VOTE FOR THE NEXT MAP", { Position = UDim2.fromOffset(0, 8), TextXAlignment = Enum.TextXAlignment.Center, Font = T.Title, TextSize = 16, Parent = votePanel })
	local voteRow = UI.new("Frame", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(12, 40),
		Size = UDim2.new(1, -24, 0, 66),
		Parent = votePanel,
	}, { UI.list(Enum.FillDirection.Horizontal, 8, Enum.HorizontalAlignment.Center) })
	local voteButtons: { [string]: TextButton } = {}
	local myVote: string? = nil
	for _, name in { "Pit", "Rooftop", "Bar" } do
		local b = UI.button(name, { Size = UDim2.fromOffset(124, 60), TextSize = 16, Parent = voteRow })
		b.Activated:Connect(function()
			myVote = name
			Remotes.Event("VoteMap"):FireServer(name)
		end)
		voteButtons[name] = b
	end
	local resultsPanel = UI.panel({
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 212),
		Size = UDim2.fromOffset(420, 40),
		AutomaticSize = Enum.AutomaticSize.Y,
		Visible = false,
		Parent = gui,
	})
	UI.pad(10).Parent = resultsPanel
	UI.list(Enum.FillDirection.Vertical, 3).Parent = resultsPanel

	-- live updates ---------------------------------------------------------------------
	local function refreshProfile()
		local p = State.Profile
		if not p then
			return
		end
		refreshHotbar()
	end
	State.ProfileChanged:Connect(refreshProfile)
	refreshProfile()

	local lastResults = nil
	State.RoundChanged:Connect(function(s)
		if s.phase == "Round" then
			roundTitle.Text = `{string.upper(s.mapDisplay)} · {UI.fmtTime(s.timeLeft)}`
			local mine = 0
			for _, e in s.scores do
				if e.userId == player.UserId then
					mine = e.knockdowns
				end
			end
			roundSub.Text = if player:GetAttribute("InTraining") then "You are in Training" else `Arena FFA · your knockdowns: {mine}`
			votePanel.Visible = false
			myVote = nil
		else
			roundTitle.Text = `INTERMISSION · {s.timeLeft}`
			roundSub.Text = "Vote for the next map"
			votePanel.Visible = true
			for name, b in voteButtons do
				local n = s.votes and s.votes[name] or 0
				b.Text = `{name}\n{n} vote{if n == 1 then "" else "s"}`
				b.BackgroundColor3 = if myVote == name then T.Accent else T.Panel2
				b.TextColor3 = if myVote == name then T.Bg else T.Text
			end
		end
		-- scoreboard
		UI.clear(scores, true)
		UI.label("KNOCKDOWNS", { Font = T.Title, TextSize = 13, TextColor3 = T.Accent, Parent = scores })
		for i, e in s.scores do
			local row = UI.new("Frame", { BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 18), LayoutOrder = i, Parent = scores })
			UI.label(`{i}. {e.name}`, {
				TextSize = 14,
				Size = UDim2.new(1, -30, 1, 0),
				TextTruncate = Enum.TextTruncate.AtEnd,
				TextColor3 = if e.userId == player.UserId then T.Accent2 else T.Text,
				Parent = row,
			})
			UI.label(tostring(e.knockdowns), { TextSize = 14, Font = T.Bold, Size = UDim2.fromScale(1, 1), TextXAlignment = Enum.TextXAlignment.Right, Parent = row })
		end
		if #s.scores == 0 then
			UI.label("No fighters yet", { TextSize = 13, TextColor3 = T.Sub, LayoutOrder = 1, Parent = scores })
		end
		-- results
		if s.roundId ~= lastResults then
			lastResults = s.roundId
			UI.clear(resultsPanel, true)
			if s.results and s.phase == "Intermission" then
				resultsPanel.Visible = true
				UI.label("ROUND RESULTS", { Font = T.Title, TextSize = 16, TextColor3 = T.Accent, Parent = resultsPanel })
				for i, r in s.results do
					if i > 8 then
						break
					end
					UI.label(`{r.place}. {r.name} — {r.knockdowns} KD · +{r.cash} Cash · +{r.xp} XP`, { TextSize = 14, Parent = resultsPanel, LayoutOrder = i })
				end
				task.delay(8, function()
					resultsPanel.Visible = false
				end)
			else
				resultsPanel.Visible = false
			end
		end
	end)

	Remotes.Event("KillFeed").OnClientEvent:Connect(function(e)
		local row = UI.panel({ Size = UDim2.fromOffset(330, 30), Parent = feed })
		local text = if e.attacker then `{e.attacker}  ✊  {e.victim}  ·  {e.move}` else `{e.victim} fell  ·  {e.move}`
		UI.label(text, {
			Size = UDim2.new(1, -78, 1, 0),
			Position = UDim2.fromOffset(10, 0),
			TextSize = 13,
			TextTruncate = Enum.TextTruncate.AtEnd,
			Parent = row,
		})
		if e.code or e.presetId then
			local copy = UI.button("Copy", { Size = UDim2.fromOffset(60, 22), Position = UDim2.new(1, -66, 0, 4), TextSize = 12, Parent = row })
			UI.accent(copy)
			copy.Activated:Connect(function()
				copy.Text = "..."
				local ok, r = pcall(function()
					if e.code then
						return Remotes.Function("RedeemCode"):InvokeServer(e.code)
					end
					return Remotes.Function("CopyPreset"):InvokeServer(e.presetId)
				end)
				if ok and r and r.ok then
					copy.Text = "Copied"
					HUD.Toast(`Copied "{e.move}" to your library.`, T.Good)
				else
					copy.Text = "Copy"
					HUD.Toast(if ok and r then r.reason else "Copy failed.", T.Bad)
				end
			end)
		end
		task.delay(10, function()
			row:Destroy()
		end)
		local rows = {}
		for _, c in feed:GetChildren() do
			if c:IsA("Frame") then
				table.insert(rows, c)
			end
		end
		if #rows > 6 then
			rows[1]:Destroy()
		end
	end)

	Remotes.Event("Notify").OnClientEvent:Connect(function(text)
		if type(text) == "string" then
			HUD.Toast(text, T.Accent2)
		end
	end)
	FighterController.Message:Connect(function(text)
		HUD.Toast(text, T.Sub)
	end)

	Remotes.Event("Effect").OnClientEvent:Connect(function(kind, pos, damage, color)
		if typeof(pos) ~= "Vector3" then
			return
		end
		if kind == "Hit" then
			local c = if typeof(color) == "Color3" then color else T.Accent2
			burst(pos, c, math.clamp((damage or 5) / 25, 0.3, 1.2))
			if type(damage) == "number" and damage >= 1 then
				damageNumber(pos, damage, c)
			end
		elseif kind == "Knockdown" then
			burst(pos, Color3.fromRGB(230, 210, 170), 1.4)
		elseif kind == "Fall" then
			burst(pos, Color3.fromRGB(200, 180, 150), 1)
			if type(damage) == "number" and damage >= 1 then
				damageNumber(pos, damage, T.Bad)
			end
		end
	end)

	RunService.RenderStepped:Connect(function()
		local char = player.Character
		if not char then
			return
		end
		local bal = (char:GetAttribute("Balance") or Config.MaxBalance) :: number
		local stam = (char:GetAttribute("Stamina") or Config.MaxStamina) :: number
		balFill.Size = UDim2.fromScale(math.clamp(bal / Config.MaxBalance, 0, 1), 1)
		stamFill.Size = UDim2.fromScale(math.clamp(stam / Config.MaxStamina, 0, 1), 1)
		balText.Text = `Balance {math.floor(bal)}`
		stamText.Text = if stam < Config.LowStaminaThreshold then "Stamina — exhausted!" else `Stamina {math.floor(stam)}`
		local styleId = (char:GetAttribute("Style") or Styles.Default) :: string
		styleLabel.Text = string.upper(styleId) .. (if char:GetAttribute("Guarding") then "  ·  GUARD" else "")
		if char:GetAttribute("Grabbed") then
			prompt.Text = "GRABBED! Mash X / tap attack to break free"
		elseif char:GetAttribute("Downed") then
			prompt.Text = if char:GetAttribute("CanGetUp") then "DOWN — hold W A S D to get up" else "KNOCKED DOWN"
		elseif char:GetAttribute("Grabbing") then
			prompt.Text = "Attack to throw!"
		else
			prompt.Text = ""
		end
	end)

	State.UIChanged:Connect(function(open)
		slotBar.Visible = not open
	end)

	watchFighters()
end

return HUD

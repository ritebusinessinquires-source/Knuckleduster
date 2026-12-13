--!strict
-- Main menu (M): Moves (spins, equip, preview: client/MovesPanel), Build (roll your fighter's
-- trade-off stats), the Shop and Codes. A gold-framed plank like the HUD's corners; every button
-- clicks, tabs flick, and the window pops open and shut with a sound.

local MarketplaceService = game:GetService("MarketplaceService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Builds = require(Shared.Builds)
local Config = require(Shared.Config)
local Cosmetics = require(Shared.Cosmetics)
local MovePool = require(Shared.MovePool)
local Remotes = require(Shared.Remotes)

local MovesPanel = require(script.Parent.MovesPanel)
local Sfx = require(script.Parent.Sfx)
local State = require(script.Parent.State)
local UI = require(script.Parent.UI)

local Menu = {}

local player = Players.LocalPlayer
local T = UI.Theme

Menu.Toast = function(_text: string, _color: Color3?) end
Menu.OnTutorial = function() end -- set by Main: (re)starts the tutorial
Menu.TabChanged = Instance.new("BindableEvent") -- fires (tab name) whenever a tab is drawn

local gui: ScreenGui
local window: Frame
local scale: UIScale
local body: Frame
local chips: Frame
local tabButtons: { [string]: TextButton } = {}
local currentTab = "Moves"
local TABS = { "Moves", "Build", "Shop", "Codes" }
local TAB_ICONS = { Moves = "🥊", Build = "🎲", Shop = "🛒", Codes = "🎁" }
local renderers: { [string]: (Frame) -> () } = {}
local render: () -> ()

local function invoke(name: string, ...: any): { [string]: any }
	local args = table.pack(...)
	local ok, r = pcall(function()
		return Remotes.Function(name):InvokeServer(table.unpack(args, 1, args.n))
	end)
	if not ok or type(r) ~= "table" then
		return { ok = false, reason = "Server didn't answer; try again." }
	end
	return r
end
Menu.Invoke = invoke

local function report(r: { [string]: any }, okText: string?, okSound: string?)
	if r.ok then
		if okText then
			Menu.Toast(okText, T.Good)
		end
		if okSound then
			Sfx.Play(okSound)
		end
	else
		Menu.Toast(r.reason or "Failed.", T.Bad)
	end
end

local function card(parent: Instance, height: number, order: number?): Frame
	local c = UI.panel({ Size = UDim2.new(1, -8, 0, height), BackgroundColor3 = T.Panel2, LayoutOrder = order or 0, Parent = parent })
	UI.pad(10).Parent = c
	return c
end

local function sectionLabel(text: string, parent: Instance, order: number): TextLabel
	local l = UI.label(text:upper(), {
		Font = T.Title,
		TextSize = 15,
		LayoutOrder = order,
		Size = UDim2.new(1, -8, 0, 24),
		TextYAlignment = Enum.TextYAlignment.Bottom,
		Parent = parent,
	})
	UI.goldText(l)
	return l
end

-- Moves -----------------------------------------------------------------------------------
renderers.Moves = function(frame)
	MovesPanel.Render(frame, {
		invoke = invoke,
		toast = function(text: string, color: Color3?)
			Menu.Toast(text, color)
		end,
		openTab = function(tab: string)
			Menu.Open(tab)
		end,
		overlayParent = window,
	})
end

-- Build -----------------------------------------------------------------------------------
renderers.Build = function(frame)
	local p = State.Profile
	if not p then
		return
	end
	local b = Builds.Sanitize(p.build)
	local fx = Builds.Effects(b)
	local tierColor = MovePool.RarityColor[b.tier] or T.Text
	local top = card(frame, 104, 0)
	top.Size = UDim2.new(1, 0, 0, 104)
	UI.goldFrame(top, 1, T.WoodLight)
	UI.label(b.name:upper(), { Font = T.Title, TextSize = 26, TextColor3 = tierColor, Size = UDim2.new(1, -190, 0, 30), Parent = top })
	UI.label(`{b.tier} build`, { Font = T.Bold, TextSize = 14, TextColor3 = tierColor, Position = UDim2.fromOffset(0, 30), Size = UDim2.new(1, -190, 0, 18), Parent = top })
	UI.label(string.format("Height ×%.2f · Width ×%.2f · Speed ×%.2f · Damage ×%.2f", fx.height, fx.width, fx.speed, fx.damage), {
		TextSize = 13,
		Font = T.Bold,
		TextColor3 = T.Accent2,
		Position = UDim2.fromOffset(0, 52),
		Size = UDim2.new(1, -190, 0, 16),
		TextTruncate = Enum.TextTruncate.AtEnd,
		Parent = top,
	})
	UI.label("Every build trades one thing for another. Rarer builds get extra points.", {
		TextSize = 12,
		TextColor3 = T.Sub,
		Position = UDim2.fromOffset(0, 70),
		Size = UDim2.new(1, -190, 0, 16),
		TextTruncate = Enum.TextTruncate.AtEnd,
		Parent = top,
	})
	local free = (p.buildRolls or 0) <= 0
	local roll = UI.button(if free then "🎲  ROLL (free)" else `🎲  ROLL · {Config.BuildRollPrice} Cash`, {
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, 0, 0.5, 0),
		Size = UDim2.fromOffset(176, 48),
		Font = T.Title,
		TextSize = 15,
		Sound = "Roll",
		Parent = top,
	})
	UI.accent(roll)
	local rolling = false
	roll.Activated:Connect(function()
		if rolling then
			return
		end
		rolling = true
		roll.Text = "Rolling..."
		local r = invoke("RollBuild")
		rolling = false
		if r.ok and r.build then
			local nb = Builds.Sanitize(r.build)
			Menu.Toast(`New build: {nb.name} ({nb.tier})`, MovePool.RarityColor[nb.tier] or T.Good)
			Sfx.Reward(nb.tier)
		else
			report(r, nil)
		end
		render()
	end)

	local list = UI.scroll({ Position = UDim2.fromOffset(0, 114), Size = UDim2.new(1, 0, 1, -114), Parent = frame })
	UI.list(Enum.FillDirection.Vertical, 8).Parent = list
	for i, stat in Builds.Stats do
		local v = (b :: any)[stat.id] :: number
		local row = card(list, 54, i)
		UI.label(stat.name, { Font = T.Bold, TextSize = 16, Size = UDim2.fromOffset(120, 18), Parent = row })
		UI.label(stat.desc, {
			TextSize = 12,
			TextColor3 = T.Sub,
			Position = UDim2.fromOffset(0, 18),
			Size = UDim2.new(0.5, 0, 0, 16),
			TextTruncate = Enum.TextTruncate.AtEnd,
			Parent = row,
		})
		-- -Max..+Max bar, centred
		local bar = UI.new("Frame", {
			BackgroundColor3 = T.Bg,
			AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.new(1, -54, 0.5, 0),
			Size = UDim2.new(0.5, -70, 0, 14),
			Parent = row,
		})
		UI.corner(7).Parent = bar
		UI.new("Frame", { BackgroundColor3 = T.Sub, AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.fromScale(0.5, 0), Size = UDim2.new(0, 2, 1, 0), BorderSizePixel = 0, Parent = bar })
		local frac = math.abs(v) / Builds.Max * 0.5
		if v ~= 0 then
			local fill = UI.new("Frame", {
				BackgroundColor3 = if v > 0 then T.Good else T.Bad,
				BorderSizePixel = 0,
				Position = if v > 0 then UDim2.fromScale(0.5, 0) else UDim2.fromScale(0.5 - frac, 0),
				Size = UDim2.fromScale(frac, 1),
				Parent = bar,
			})
			UI.corner(7).Parent = fill
		end
		UI.label(string.format("%+d", v), {
			Font = T.Title,
			TextSize = 18,
			TextColor3 = if v > 0 then T.Good elseif v < 0 then T.Bad else T.Sub,
			TextXAlignment = Enum.TextXAlignment.Right,
			AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.new(1, 0, 0.5, 0),
			Size = UDim2.fromOffset(44, 24),
			Parent = row,
		})
	end
end

-- Shop ------------------------------------------------------------------------------------
renderers.Shop = function(frame)
	local p = State.Profile
	if not p then
		return
	end
	local list = UI.scroll({ Size = UDim2.fromScale(1, 1), Parent = frame })
	UI.list(Enum.FillDirection.Vertical, 8).Parent = list
	local order = 0
	local function section(text: string)
		order += 1
		sectionLabel(text, list, order)
	end
	local function row(title: string, desc: string, button: string, active: boolean, onClick: () -> (), icon: number?)
		order += 1
		local tall = if icon then 70 else 56
		local c = card(list, tall, order)
		local x = 0
		if icon then
			local img = UI.new("ImageLabel", {
				Image = `rbxassetid://{icon}`,
				BackgroundColor3 = T.Bg,
				AnchorPoint = Vector2.new(0, 0.5),
				Position = UDim2.fromScale(0, 0.5),
				Size = UDim2.fromOffset(50, 50),
				ScaleType = Enum.ScaleType.Fit,
				Parent = c,
			})
			UI.corner(8).Parent = img
			UI.stroke(T.GoldDark, 1).Parent = img
			x = 60
		end
		UI.label(title, { Font = T.Bold, Position = UDim2.new(0, x, 0.5, -19), Size = UDim2.new(1, -170 - x, 0, 18), Parent = c })
		UI.label(desc, {
			Position = UDim2.new(0, x, 0.5, 1),
			TextSize = 12,
			TextColor3 = T.Sub,
			Size = UDim2.new(1, -170 - x, 0, 16),
			TextTruncate = Enum.TextTruncate.AtEnd,
			Parent = c,
		})
		local b = UI.button(button, { AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, 0, 0.5, 0), Size = UDim2.fromOffset(150, 34), TextSize = 13, Parent = c }, onClick)
		if active then
			UI.accent(b)
		end
	end

	section(`Move spins · you have {p.spins or 0}`)
	for _, product in Config.SpinProducts do
		local id = product.id
		local label = if id == 0 then "Coming soon" elseif product.robux then ` {product.robux} Robux` else "Buy"
		row(product.name, `{product.spins} spin{if product.spins == 1 then "" else "s"} for Menu > Moves`, label, id ~= 0, function()
			if id ~= 0 then
				MarketplaceService:PromptProductPurchase(player, id)
			end
		end, product.icon)
	end

	section("Game passes")
	local ids = p.passIds or {}
	local function pass(name: string, title: string, desc: string)
		local id = ids[name] or 0
		local owned = p.passes and p.passes[name]
		local price = Config.GamePassPrices[name]
		local label = if owned then "Owned" elseif id == 0 then "Coming soon" elseif price then `{price} Robux` else "Buy"
		row(title, desc, label, id ~= 0 and not owned, function()
			if id ~= 0 and not owned then
				MarketplaceService:PromptGamePassPurchase(player, id)
			end
		end, Config.GamePassIcons[name])
	end
	pass("VIP", "VIP", "A gold [VIP] tag on your chat messages (cosmetic)")

	section("Cosmetics · purely visual")
	for _, item in Cosmetics.List do
		local owned = p.cosmetics.owned[item.id] == true
		local equipped = p.cosmetics.equipped[item.kind] == item.id
		local label = if equipped then "Unequip" elseif owned then "Equip" else (if item.price > 0 then `{item.price} Cash` else "Free")
		if equipped and item.kind == "Taunt" then
			label = "Equipped"
		end
		row(item.name, `{item.kind}{if item.kind == "Taunt" then " · press T / Y" else ""}`, label, not equipped, function()
			if equipped then
				report(invoke("EquipCosmetic", item.kind, ""), nil)
			elseif owned then
				report(invoke("EquipCosmetic", item.kind, item.id), `{item.name} equipped.`, "Equip")
			else
				report(invoke("BuyItem", "Cosmetic", item.id), `Bought {item.name}!`, "Purchase")
			end
		end)
	end

	section(`Side-grades · {Cosmetics.MaxUpgradePoints} points total, never raw power`)
	for id, up in Cosmetics.Upgrades do
		local lvl = p.upgrades[id] or 0
		row(`{up.name} ({lvl})`, up.desc, `+1 · {Cosmetics.UpgradePrice} Cash`, true, function()
			report(invoke("BuyItem", "Upgrade", id), `{up.name} upgraded.`, "Purchase")
		end)
		if lvl > 0 then
			row(`Refund {up.name}`, "Get half the Cash back and free a point", "Refund", false, function()
				report(invoke("BuyItem", "Refund", id), "Refunded.")
			end)
		end
	end

	order += 1
	UI.label("Spins only unlock moves (level-ups and killstreaks give them too). Nothing for sale changes damage, balance or stamina.", {
		TextSize = 12,
		TextColor3 = T.Sub,
		TextWrapped = true,
		Size = UDim2.new(1, -8, 0, 32),
		LayoutOrder = order,
		Parent = list,
	})
end

-- Codes -----------------------------------------------------------------------------------
renderers.Codes = function(frame)
	local p = State.Profile
	if not p then
		return
	end
	local list = UI.scroll({ Size = UDim2.fromScale(1, 1), Parent = frame })
	UI.list(Enum.FillDirection.Vertical, 10).Parent = list
	sectionLabel("Redeem a code", list, 1)
	local c = card(list, 132, 2)
	UI.goldFrame(c, 1, T.WoodLight)
	UI.label("Codes are posted on the game page and in the group. Each one works once.", {
		TextSize = 13,
		TextColor3 = T.Sub,
		Size = UDim2.new(1, 0, 0, 18),
		Parent = c,
	})
	local box = UI.new("TextBox", {
		PlaceholderText = "Type a code...",
		PlaceholderColor3 = T.Sub,
		Text = "",
		ClearTextOnFocus = false,
		Font = T.Title,
		TextSize = 20,
		TextColor3 = T.Text,
		BackgroundColor3 = T.Bg,
		Position = UDim2.fromOffset(0, 28),
		Size = UDim2.new(1, -170, 0, 46),
		Parent = c,
	})
	UI.corner(8).Parent = box
	UI.stroke(T.GoldDark, 1).Parent = box
	UI.pad(10).Parent = box
	local result = UI.label("", { Font = T.Bold, TextSize = 14, Position = UDim2.fromOffset(0, 84), Size = UDim2.new(1, 0, 0, 20), Parent = c })
	local redeem = UI.button("🎁  REDEEM", {
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, 0, 0, 28),
		Size = UDim2.fromOffset(160, 46),
		Font = T.Title,
		TextSize = 16,
		Parent = c,
	})
	UI.accent(redeem)
	local busy = false
	local function go()
		if busy or box.Text == "" then
			return
		end
		busy = true
		redeem.Text = "..."
		local r = invoke("RedeemCode", box.Text)
		busy = false
		redeem.Text = "🎁  REDEEM"
		if r.ok then
			local got = {}
			if (r.spins or 0) > 0 then
				table.insert(got, `+{r.spins} Move spin{if r.spins == 1 then "" else "s"}`)
			end
			if (r.cash or 0) > 0 then
				table.insert(got, `+{r.cash} Cash`)
			end
			local text = "Redeemed! " .. table.concat(got, " · ")
			result.Text = text
			result.TextColor3 = T.Good
			box.Text = ""
			Menu.Toast(text, T.Good)
			Sfx.Reward("Rare")
		else
			result.Text = r.reason or "That didn't work."
			result.TextColor3 = T.Bad
			Sfx.Play("Error")
		end
	end
	redeem.Activated:Connect(go)
	box.FocusLost:Connect(function(enter)
		if enter then
			go()
		end
	end)
	local used = {}
	for code in p.codes or {} do
		table.insert(used, code)
	end
	table.sort(used)
	if #used > 0 then
		UI.label(`Redeemed: {table.concat(used, ", ")}`, {
			TextSize = 12,
			TextColor3 = T.Sub,
			TextWrapped = true,
			Size = UDim2.new(1, -8, 0, 32),
			LayoutOrder = 3,
			Parent = list,
		})
	end

	sectionLabel("New here?", list, 4)
	local t = card(list, 64, 5)
	UI.label("The tutorial", { Font = T.Bold, TextSize = 16, Size = UDim2.new(1, -180, 0, 20), Parent = t })
	UI.label(`Spin and equip starter moves, learn to fight and a flying kick: +{Config.TutorialCash} Cash the first time.`, {
		TextSize = 12,
		TextColor3 = T.Sub,
		TextWrapped = true,
		Position = UDim2.fromOffset(0, 20),
		Size = UDim2.new(1, -180, 0, 28),
		Parent = t,
	})
	local tb = UI.button(if p.tutorial == "done" then "Replay" else "Start", {
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, 0, 0.5, 0),
		Size = UDim2.fromOffset(150, 36),
		Font = T.Title,
		Parent = t,
	}, function()
		Menu.Close()
		Menu.OnTutorial()
	end)
	if p.tutorial ~= "done" then
		UI.accent(tb)
	end
end

-- Shell -----------------------------------------------------------------------------------

local function chip(text: string, color: Color3, order: number)
	local l = UI.label(text, {
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(0, 24),
		BackgroundTransparency = 0,
		BackgroundColor3 = T.Bg,
		Font = T.Bold,
		TextSize = 13,
		TextColor3 = color,
		LayoutOrder = order,
		Parent = chips,
	})
	UI.corner(12).Parent = l
	UI.stroke(T.GoldDark, 1).Parent = l
	UI.new("UIPadding", { PaddingLeft = UDim.new(0, 10), PaddingRight = UDim.new(0, 10), Parent = l })
end

local function headerText()
	local p = State.Profile
	if not p or not chips then
		return
	end
	UI.clear(chips, true)
	chip(`LV {p.level}  ·  {p.xp}/{p.xpNeeded} XP`, T.Accent2, 1)
	chip(`💰 {p.cash} Cash`, T.Text, 2)
	chip(`🎰 {p.spins or 0} Move spins`, T.Text, 3)
	chip(`💥 {p.stats.knockdowns} Knockdowns`, T.Text, 4)
end

render = function()
	if not window or not window.Visible then
		return
	end
	headerText()
	for name, b in tabButtons do
		local on = name == currentTab
		b.BackgroundColor3 = if on then T.Accent else T.Panel2
		b.TextColor3 = if on then T.Bg else T.Text
	end
	UI.clear(body)
	local f = UI.new("Frame", { BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1), Parent = body })
	renderers[currentTab](f)
	Menu.TabChanged:Fire(currentTab)
end

function Menu.Open(tab: string?)
	if tab and renderers[tab] then
		currentTab = tab
	end
	if not window.Visible then
		Sfx.Play("Open")
		scale.Scale = 0.94
		TweenService:Create(scale, TweenInfo.new(0.16, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Scale = 1 }):Play()
	end
	window.Visible = true
	State.SetUIOpen(true)
	render()
end

function Menu.Close()
	if window.Visible then
		Sfx.Play("Close")
	end
	window.Visible = false
	State.SetUIOpen(false)
end

function Menu.Toggle()
	if window.Visible then
		Menu.Close()
	else
		Menu.Open()
	end
end

function Menu.IsOpen(): boolean
	return window ~= nil and window.Visible
end

function Menu.Tab(): string
	return currentTab
end

function Menu.Start()
	gui = UI.new("ScreenGui", {
		Name = "KD_Menu",
		ResetOnSpawn = false,
		DisplayOrder = 10,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		Parent = player:WaitForChild("PlayerGui"),
	})
	window = UI.panel({
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.52),
		Size = UDim2.new(0.64, 0, 0.8, 0),
		Visible = false,
		Parent = gui,
	})
	UI.goldFrame(window, 3)
	scale = UI.new("UIScale", { Parent = window })
	UI.new("UISizeConstraint", { MinSize = Vector2.new(600, 420), MaxSize = Vector2.new(940, 700), Parent = window })
	UI.pad(14).Parent = window
	local title = UI.label("KNUCKLEDUST", {
		Font = T.Fancy,
		TextSize = 34,
		Size = UDim2.new(1, -100, 0, 34),
		TextStrokeTransparency = 0.6,
		Parent = window,
	})
	UI.goldText(title)
	chips = UI.new("Frame", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(0, 38),
		Size = UDim2.new(1, -100, 0, 24),
		Parent = window,
	}, { UI.list(Enum.FillDirection.Horizontal, 6) :: Instance })
	UI.button("✕", {
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, 0, 0, 0),
		Size = UDim2.fromOffset(38, 34),
		Font = T.Title,
		Sound = false, -- (Close plays its own)
		Parent = window,
	}, Menu.Close)
	local help = UI.button("?", {
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -44, 0, 0),
		Size = UDim2.fromOffset(38, 34),
		Font = T.Title,
		Parent = window,
	}, function()
		Menu.Close()
		Menu.OnTutorial()
	end)
	help.TextColor3 = T.Accent2
	local tabs = UI.new("Frame", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(0, 72),
		Size = UDim2.new(1, 0, 0, 36),
		Parent = window,
	}, { UI.list(Enum.FillDirection.Horizontal, 6) })
	for i, name in TABS do
		tabButtons[name] = UI.button(`{TAB_ICONS[name] or ""}  {name}`, {
			Size = UDim2.fromOffset(124, 36),
			LayoutOrder = i,
			Font = T.Title,
			TextSize = 15,
			Sound = "Tab",
			Parent = tabs,
		}, function()
			if currentTab ~= name then
				currentTab = name
				render()
			end
		end)
	end
	UI.new("Frame", { -- a gold rule under the tabs
		BackgroundColor3 = T.GoldDark,
		BorderSizePixel = 0,
		Position = UDim2.fromOffset(0, 112),
		Size = UDim2.new(1, 0, 0, 2),
		Parent = window,
	})
	body = UI.new("Frame", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(0, 122),
		Size = UDim2.new(1, 0, 1, -122),
		ClipsDescendants = true,
		Parent = window,
	})
	MovesPanel.Rerender = function()
		if currentTab == "Moves" then
			render()
		end
	end
	State.ProfileChanged:Connect(function()
		-- no redraw mid-spin (it would show the prize early), nor on Codes (it would wipe the code
		-- box and its result line): just the header
		if (currentTab == "Moves" and MovesPanel.Busy()) or (currentTab == "Codes" and window.Visible) then
			headerText()
		else
			render()
		end
	end)
	-- a purchase going through
	MarketplaceService.PromptProductPurchaseFinished:Connect(function(userId, _id, bought)
		if bought and userId == player.UserId then
			Sfx.Play("Purchase")
		end
	end)
	MarketplaceService.PromptGamePassPurchaseFinished:Connect(function(who, _id, bought)
		if bought and who == player then
			Sfx.Play("Purchase")
		end
	end)
end

return Menu

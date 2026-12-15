--!strict
-- Main menu (M, Select on a controller, or the rail's Menu button): Moves (spins, equip, preview:
-- client/MovesPanel), Build (roll your fighter's trade-off stats), the Shop and Codes. A teal
-- cartoon window (client/UI): a title plate, the player's level, Cash, spins and knockdowns on dark
-- chips, the tabs down its left side with outlined icons, and the open tab in a sunken well. It
-- opens and shuts with a sound, tabs flick, every button clicks and a refused action buzzes.
-- Controller: it opens with the open tab's button selected, LB / RB switch tabs while it's open,
-- B closes it (Main) with the lighter Back sound, and a redraw puts the selection back on the
-- same button. Touch: the window fills the screen and every button is big enough for a thumb.
-- The window always leaves the HUD's left rail uncovered, and the tutorial card too while it
-- plays (Menu.Reserve). The whole screen shrinks to fit small screens (UI.autoScale).

local ContextActionService = game:GetService("ContextActionService")
local GuiService = game:GetService("GuiService")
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

local Device = require(script.Parent.Device)
local Funnel = require(script.Parent.Funnel)
local MovesPanel = require(script.Parent.MovesPanel)
local Sfx = require(script.Parent.Sfx)
local State = require(script.Parent.State)
local UI = require(script.Parent.UI)

local Menu = {}

local player = Players.LocalPlayer
local T = UI.Theme

Menu.Toast = function(_text: string, _color: Color3?) end
Menu.OnTutorial = function() end -- set by Main: (re)starts the tutorial
Menu.OnSkipTutorial = function() end -- set by Tutorial: ends the one that's playing
Menu.TutorialRunning = function(): boolean -- set by Tutorial
	return false
end
Menu.TabChanged = Instance.new("BindableEvent") -- fires (tab name) whenever a tab is drawn

local gui: ScreenGui
local window: Frame
local pop: UIScale -- the window's little swell as it opens
local limit: UISizeConstraint
local shell: Frame? = nil -- everything inside the window (rebuilt when the device changes size class)
local body: Frame
local chips: Frame
local tabButtons: { [string]: TextButton } = {}
local tabKeys: { TextLabel } = {}
local currentTab = "Moves"
local shownTab: string? = nil -- the tab on show since the window opened (nil while it's shut)
local TABS = { "Moves", "Build", "Shop", "Codes" }
local renderers: { [string]: (Frame) -> () } = {}
local render: () -> ()
local reserve = 0 -- px on the left the window keeps clear (the tutorial card), besides the rail
local big = false -- touch layout: thumb-sized buttons, the window filling the screen

-- Sizes for the two layouts (px at the 1280 x 720 design size; UI.autoScale shrinks them on a
-- phone, down to 0.6: the touch buttons are 68 tall to stay ~40 px under a thumb there).
type Dims = {
	top: number, -- the header row: title plate, help and close
	plate: Vector2,
	chip: number,
	tabW: number,
	tabH: number,
	btn: number, -- a button's height in the tabs
	text: number, -- button lettering
	row: number, -- a shop row
	label: number, -- a section heading's height
}
local NORMAL: Dims = { top = 44, plate = Vector2.new(320, 44), chip = 30, tabW = 150, tabH = 52, btn = 36, text = 15, row = 64, label = 26 }
local TOUCH: Dims = { top = 68, plate = Vector2.new(320, 54), chip = 40, tabW = 168, tabH = 72, btn = 68, text = 19, row = 90, label = 32 }
local PAD = 22 -- inside the window's frame (its frame's border is ~21 px)
local RAIL = 94 -- px the HUD's left rail takes, with a gap (client/HUD: 10 + 76 + 8)
local RAIL_TOUCH = 68 -- (10 + 52 + 6)
local TAB_ACTION = "KD_MenuTabs"

local function dims(): Dims
	return if big then TOUCH else NORMAL
end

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

-- A server answer: a toast either way, the success sound, or the refusal buzz.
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
		Sfx.Play("Error")
	end
end

-- A raised slate card for one item in a list.
local function card(parent: Instance, height: number, order: number?): Frame
	local c = UI.panel({ Size = UDim2.new(1, -10, 0, height), LayoutOrder = order or 0, Parent = parent })
	UI.steelFrame(c, "Card", 0.5)
	UI.pad(10).Parent = c
	return c
end

local function sectionLabel(text: string, parent: Instance, order: number): TextLabel
	local d = dims()
	local l = UI.label(text:upper(), {
		Font = T.Title,
		TextSize = if big then 19 else 15,
		LayoutOrder = order,
		Size = UDim2.new(1, -10, 0, d.label),
		TextYAlignment = Enum.TextYAlignment.Bottom,
		Parent = parent,
	})
	UI.goldText(l)
	return l
end

-- A list that scrolls, with room at its edges for its plates' outlines to show.
local function scrollList(parent: Instance, gap: number, props: { [string]: any }?): ScrollingFrame
	local list = UI.scroll({ Size = UDim2.fromScale(1, 1), Parent = parent })
	if props then
		for k, v in props do
			(list :: any)[k] = v
		end
	end
	UI.new("UIPadding", { PaddingLeft = UDim.new(0, 2), PaddingTop = UDim.new(0, 2), PaddingBottom = UDim.new(0, 4), Parent = list })
	UI.list(Enum.FillDirection.Vertical, gap).Parent = list
	return list
end

-- What a shop row shows at its left: a product's picture, an icon or a colour swatch.
type Art = { image: number?, icon: string?, color: Color3? }

local function thumb(parent: Instance, size: number, art: Art)
	local well = UI.new("Frame", {
		Name = "Thumb",
		BackgroundColor3 = T.Bg,
		BorderSizePixel = 0,
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.fromScale(0, 0.5),
		Size = UDim2.fromOffset(size, size),
		Parent = parent,
	})
	UI.steelFrame(well, "Inset", 0.5)
	if art.image then
		UI.new("ImageLabel", {
			BackgroundTransparency = 1,
			Image = `rbxassetid://{art.image}`,
			ScaleType = Enum.ScaleType.Fit,
			Position = UDim2.fromOffset(3, 3),
			Size = UDim2.new(1, -6, 1, -6),
			Parent = well,
		}, { UI.corner(6) :: Instance })
	elseif art.color then
		UI.new("Frame", {
			BackgroundColor3 = art.color,
			BorderSizePixel = 0,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.new(1, -18, 1, -18),
			Parent = well,
		}, { UI.corner(6) :: Instance, UI.stroke(T.Steel, 1, 0.3) })
	elseif art.icon then
		UI.icon(art.icon, { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.new(1, -14, 1, -14), Parent = well })
	end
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
	local d = dims()
	local b = Builds.Sanitize(p.build)
	local fx = Builds.Effects(b)
	local tierColor = MovePool.RarityColor[b.tier] or T.Text
	local topH = if big then 124 else 104
	local rollW = if big then 220 else 180
	local top = card(frame, topH, 0)
	top.Size = UDim2.new(1, -4, 0, topH)
	top.Position = UDim2.fromOffset(2, 2)
	local textW = -(rollW + 14)
	-- (in the tier's colour, outlined: a blue or purple would sink into the slate card)
	local nameLabel = UI.label(b.name:upper(), { Font = T.Title, TextSize = 26, TextColor3 = tierColor, Size = UDim2.new(1, textW, 0, 30), TextTruncate = Enum.TextTruncate.AtEnd, Parent = top })
	UI.outline(nameLabel, 3)
	local tierLabel = UI.label(`{b.tier} build`, { Font = T.Title, TextSize = 15, TextColor3 = tierColor, Position = UDim2.fromOffset(0, 30), Size = UDim2.new(1, textW, 0, 18), Parent = top })
	UI.outline(tierLabel, 2)
	UI.label(string.format("Height ×%.2f · Width ×%.2f · Mass ×%.2f · Speed ×%.2f", fx.height, fx.width, fx.mass, fx.speed), {
		TextSize = 13,
		Font = T.Bold,
		TextColor3 = T.Accent2,
		Position = UDim2.fromOffset(0, 52),
		Size = UDim2.new(1, textW, 0, 16),
		TextTruncate = Enum.TextTruncate.AtEnd,
		Parent = top,
	})
	UI.label("Every build trades one thing for another. Rarer builds get extra points.", {
		TextSize = 12,
		TextColor3 = T.Sub,
		TextWrapped = true,
		TextYAlignment = Enum.TextYAlignment.Top,
		Position = UDim2.fromOffset(0, 70),
		Size = UDim2.new(1, textW, 1, -70),
		Parent = top,
	})
	local free = (p.buildRolls or 0) <= 0
	local roll = UI.iconButton("Build", if free then "ROLL (free)" else `ROLL · {Config.BuildRollPrice} Cash`, {
		Name = "Roll",
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, 0, 0.5, 0),
		Size = UDim2.fromOffset(rollW, if big then d.btn else 48),
		Font = T.Title,
		TextSize = d.text + 1,
		Sound = "Roll",
		Role = "Go",
		Parent = top,
	})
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

	local list = scrollList(frame, 8, { Position = UDim2.fromOffset(0, topH + 10), Size = UDim2.new(1, 0, 1, -(topH + 10)) })
	local rowH = if big then 64 else 54
	for i, stat in Builds.Stats do
		local v = (b :: any)[stat.id] :: number
		local row = card(list, rowH, i)
		UI.label(stat.name, { Font = T.Bold, TextSize = if big then 18 else 16, Size = UDim2.new(0.5, 0, 0, 20), Parent = row })
		UI.label(stat.desc, {
			TextSize = 12,
			TextColor3 = T.Sub,
			Position = UDim2.fromOffset(0, 20),
			Size = UDim2.new(0.5, 0, 0, 16),
			TextTruncate = Enum.TextTruncate.AtEnd,
			Parent = row,
		})
		-- -Max..+Max on a sunken bar, filled from the middle
		local bar = UI.new("Frame", {
			Name = "Bar",
			BackgroundColor3 = T.Bg,
			BorderSizePixel = 0,
			AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.new(1, -54, 0.5, 0),
			Size = UDim2.new(0.5, -70, 0, 16),
			Parent = row,
		})
		UI.steelFrame(bar, "Inset", 0.35)
		local inside = UI.new("Frame", { BackgroundTransparency = 1, Position = UDim2.fromOffset(3, 3), Size = UDim2.new(1, -6, 1, -6), Parent = bar })
		local frac = math.abs(v) / Builds.Max * 0.5
		if v ~= 0 then
			UI.new("Frame", {
				BackgroundColor3 = if v > 0 then T.Good else T.Bad,
				BorderSizePixel = 0,
				Position = if v > 0 then UDim2.fromScale(0.5, 0) else UDim2.fromScale(0.5 - frac, 0),
				Size = UDim2.fromScale(frac, 1),
				Parent = inside,
			}, { UI.corner(2) :: Instance })
		end
		UI.new("Frame", { BackgroundColor3 = T.Steel, AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.fromScale(0.5, 0), Size = UDim2.new(0, 2, 1, 0), BorderSizePixel = 0, Parent = inside })
		UI.label(string.format("%+d", v), {
			Font = T.Title,
			TextSize = 20,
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
	local d = dims()
	local list = scrollList(frame, 8, { Selectable = false })
	local order = 0
	local function section(text: string)
		order += 1
		sectionLabel(text, list, order)
	end
	-- `key` names the button, so a redraw can put a controller's selection back on it
	local function row(key: string, title: string, desc: string, button: string, active: boolean, onClick: () -> (), art: Art)
		order += 1
		local c = card(list, d.row, order)
		local th = d.row - 20
		thumb(c, th, art)
		local x = th + 12
		local bw = if big then 190 else 150
		local titleSize = if big then 18 else 16
		UI.label(title, {
			Font = T.Bold,
			TextSize = titleSize,
			Position = UDim2.new(0, x, 0.5, -(titleSize + 3)),
			Size = UDim2.new(1, -(bw + 12 + x), 0, titleSize + 2),
			TextTruncate = Enum.TextTruncate.AtEnd,
			Parent = c,
		})
		UI.label(desc, {
			Position = UDim2.new(0, x, 0.5, 1),
			TextSize = if big then 14 else 12,
			TextColor3 = T.Sub,
			Size = UDim2.new(1, -(bw + 12 + x), 0, 16),
			TextTruncate = Enum.TextTruncate.AtEnd,
			Parent = c,
		})
		UI.button(button, {
			Name = key,
			AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.new(1, 0, 0.5, 0),
			Size = UDim2.fromOffset(bw, d.btn),
			TextSize = d.text - 1,
			Role = if active then "Go" else nil,
			Parent = c,
		}, onClick)
	end

	section(`Move spins · you have {p.spins or 0}`)
	for i, product in Config.SpinProducts do
		local id = product.id
		local label = if id == 0 then "Coming soon" elseif product.robux then `{product.robux} Robux` else "Buy"
		row(`Spins{i}`, product.name, `{product.spins} spin{if product.spins == 1 then "" else "s"} for Menu > Moves`, label, id ~= 0, function()
			if id ~= 0 then
				Funnel.Step("Shop", "Prompted")
				MarketplaceService:PromptProductPurchase(player, id)
			else
				Sfx.Play("Error")
			end
		end, { image = product.icon, icon = "Spin" })
	end

	section("Game passes")
	local ids = p.passIds or {}
	local function pass(name: string, title: string, desc: string)
		local id = ids[name] or 0
		local owned = p.passes and p.passes[name]
		local price = Config.GamePassPrices[name]
		local label = if owned then "Owned" elseif id == 0 then "Coming soon" elseif price then `{price} Robux` else "Buy"
		row(`Pass{name}`, title, desc, label, id ~= 0 and not owned, function()
			if id ~= 0 and not owned then
				Funnel.Step("Shop", "Prompted")
				MarketplaceService:PromptGamePassPurchase(player, id)
			else
				Sfx.Play("Error")
			end
		end, { image = Config.GamePassIcons[name], icon = "Star" })
	end
	pass("SkipSpin", "Skip Spin", "A Skip button on the Move spin: see what you won straight away")
	-- (a console has no chat window, so its players are told the tag is for chat elsewhere)
	pass(
		"VIP",
		"VIP",
		if GuiService:IsTenFootInterface()
			then "Gold [VIP] chat tag (cosmetic; no chat on console)"
			else "A gold [VIP] tag on your chat messages (cosmetic)"
	)

	section("Cosmetics · purely visual")
	local tauntKey = Device.Label("Taunt")
	for _, item in Cosmetics.List do
		local owned = p.cosmetics.owned[item.id] == true
		local equipped = p.cosmetics.equipped[item.kind] == item.id
		local label = if equipped then "Unequip" elseif owned then "Equip" else (if item.price > 0 then `{item.price} Cash` else "Free")
		if equipped and item.kind == "Taunt" then
			label = "Equipped"
		end
		local desc = if item.kind == "Taunt" and tauntKey ~= "" then `Taunt · press {tauntKey}` else item.kind
		local art: Art = if item.kind == "Taunt" then { icon = "Taunt" } else { color = item.color }
		row(`Item{item.id}`, item.name, desc, label, not equipped, function()
			if equipped then
				report(invoke("EquipCosmetic", item.kind, ""), nil)
			elseif owned then
				report(invoke("EquipCosmetic", item.kind, item.id), `{item.name} equipped.`, "Equip")
			else
				report(invoke("BuyItem", "Cosmetic", item.id), `Bought {item.name}!`, "Purchase")
			end
		end, art)
	end

	section(`Side-grades · {Cosmetics.MaxUpgradePoints} points total, never raw power`)
	for id, entry in Cosmetics.Upgrades do
		local up = entry :: { name: string, desc: string }
		local lvl = p.upgrades[id] or 0
		row(`Up{id}`, `{up.name} ({lvl})`, up.desc, `+1 · {Cosmetics.UpgradePrice} Cash`, true, function()
			report(invoke("BuyItem", "Upgrade", id), `{up.name} upgraded.`, "Purchase")
		end, { icon = "Plus" })
		if lvl > 0 then
			row(`Refund{id}`, `Refund {up.name}`, "Get half the Cash back and free a point", "Refund", false, function()
				report(invoke("BuyItem", "Refund", id), "Refunded.", "Purchase")
			end, { icon = "Minus" })
		end
	end

	order += 1
	UI.label("Spins only unlock moves (level-ups and killstreaks give them too). Nothing for sale changes damage, balance or stamina.", {
		TextSize = 12,
		TextColor3 = T.Sub,
		TextWrapped = true,
		Size = UDim2.new(1, -10, 0, 32),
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
	local d = dims()
	local list = scrollList(frame, 10, { Selectable = false })
	sectionLabel("Redeem a code", list, 1)
	local boxH = if big then d.btn else 46
	local c = card(list, 28 + boxH + 10 + 20 + 22, 2)
	UI.label("Codes are posted on the game page and in the group. Each one works once.", {
		TextSize = 13,
		TextColor3 = T.Sub,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Size = UDim2.new(1, 0, 0, 18),
		Parent = c,
	})
	local redeemW = if big then 190 else 160
	-- (a text box can't wear the frame image, which would hide what's typed: it sits in a well)
	local well = UI.new("Frame", {
		Name = "Well",
		BackgroundColor3 = T.Bg,
		BorderSizePixel = 0,
		Position = UDim2.fromOffset(0, 28),
		Size = UDim2.new(1, -(redeemW + 10), 0, boxH),
		Parent = c,
	})
	UI.steelFrame(well, "Inset", 0.6)
	local box = UI.new("TextBox", {
		Name = "Code",
		PlaceholderText = "Type a code...",
		PlaceholderColor3 = T.Sub,
		Text = "",
		ClearTextOnFocus = false,
		Font = T.Title,
		TextSize = 20,
		TextColor3 = T.Text,
		TextXAlignment = Enum.TextXAlignment.Left,
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(12, 0),
		Size = UDim2.new(1, -24, 1, 0),
		Parent = well,
	})
	local result = UI.label("", { Font = T.Bold, TextSize = 14, Position = UDim2.fromOffset(0, 28 + boxH + 10), Size = UDim2.new(1, 0, 0, 20), Parent = c })
	local redeem = UI.iconButton("Codes", "REDEEM", {
		Name = "Redeem",
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, 0, 0, 28),
		Size = UDim2.fromOffset(redeemW, boxH),
		Font = T.Title,
		TextSize = d.text + 1,
		Role = "Go",
		Parent = c,
	})
	local busy = false
	local function go()
		if busy then
			return
		end
		if box.Text == "" then
			result.Text = "Type a code first."
			result.TextColor3 = T.Bad
			Sfx.Play("Error")
			return
		end
		busy = true
		redeem.Text = "..."
		local r = invoke("RedeemCode", box.Text)
		busy = false
		redeem.Text = "REDEEM"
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
			Size = UDim2.new(1, -10, 0, 32),
			LayoutOrder = 3,
			Parent = list,
		})
	end

	sectionLabel("New here?", list, 4)
	local tutH = if big then d.btn + 22 else 64
	local t = card(list, tutH, 5)
	local tbW = if big then 190 else 150
	thumb(t, tutH - 20, { icon = "Help" })
	local x = tutH - 20 + 12
	UI.label("The tutorial", { Font = T.Bold, TextSize = 16, Position = UDim2.fromOffset(x, 0), Size = UDim2.new(1, -(tbW + 12 + x), 0, 20), Parent = t })
	UI.label(`Spin and equip starter moves, learn to fight and a flying kick: +{Config.TutorialCash} Cash the first time.`, {
		TextSize = 12,
		TextColor3 = T.Sub,
		TextWrapped = true,
		TextYAlignment = Enum.TextYAlignment.Top,
		Position = UDim2.fromOffset(x, 20),
		Size = UDim2.new(1, -(tbW + 12 + x), 1, -20),
		Parent = t,
	})
	local running = Menu.TutorialRunning()
	UI.iconButton(if running then "GiveUp" else "Play", if running then "Skip" elseif p.tutorial == "done" then "Replay" else "Start", {
		Name = "Tutorial",
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, 0, 0.5, 0),
		Size = UDim2.fromOffset(tbW, if big then d.btn else 38),
		Font = T.Title,
		TextSize = d.text + 1,
		Role = if running then "Bad" elseif p.tutorial ~= "done" then "Go" else nil,
		Parent = t,
	}, function()
		Menu.Close()
		if running then
			Menu.OnSkipTutorial()
		else
			Menu.OnTutorial()
		end
	end)
end

-- Shell -----------------------------------------------------------------------------------

-- A dark chip in the header: an icon and a figure.
local function chip(icon: string, text: string, color: Color3, order: number)
	local d = dims()
	local h = d.chip
	local iconSize = h - 10
	local size = if big then 17 else 14
	local w = math.ceil(UI.textSize(text, size, T.Bold).X)
	local c = UI.new("Frame", {
		Name = "Chip",
		BackgroundColor3 = T.Bg,
		BorderSizePixel = 0,
		Size = UDim2.fromOffset(iconSize + w + 22, h),
		LayoutOrder = order,
		Parent = chips,
	})
	UI.steelFrame(c, "Inset", 0.5)
	UI.icon(icon, { AnchorPoint = Vector2.new(0, 0.5), Position = UDim2.new(0, 5, 0.5, 0), Size = UDim2.fromOffset(iconSize, iconSize), Parent = c })
	UI.label(text, {
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0, iconSize + 11, 0.5, 0),
		Size = UDim2.new(1, -(iconSize + 13), 1, 0),
		Font = T.Bold,
		TextSize = size,
		TextColor3 = color,
		Parent = c,
	})
end

local function headerText()
	local p = State.Profile
	if not p or not chips then
		return
	end
	UI.clear(chips, true)
	-- (a narrow window, on a phone or beside the tutorial card, gets figures without their words)
	local short = big or reserve > 0
	local spins = p.spins or 0
	local kos = p.stats and p.stats.knockdowns or 0
	chip("Star", if short then `LV {p.level}` else `LV {p.level}  ·  {p.xp}/{p.xpNeeded} XP`, T.Accent2, 1)
	chip("Coin", if short then `{p.cash}` else `{p.cash} Cash`, T.Text, 2)
	chip("Spin", if short then `{spins}` else `{spins} Move spin{if spins == 1 then "" else "s"}`, T.Text, 3)
	chip("Trophy", if short then `{kos}` else `{kos} Knockdowns`, T.Text, 4)
end

-- Size and place the window: clear of the rail (and the tutorial card), a box of at most
-- 980 x 700 on a big screen, all of the screen on a touch one. (A UIScale on a ScreenGui shrinks
-- each of its frames about its anchor point, Scale parts and all: so the window's size is worked
-- out in design px from the screen's, not given as a share of it, which would shrink with it.)
local function place()
	local r = math.max(reserve, if big then RAIL_TOUCH else RAIL)
	local s = UI.screenScale()
	local abs = gui.AbsoluteSize
	local screen = if abs.X > 1 and abs.Y > 1 then abs / s else Vector2.new(1280, 720)
	if big then
		window.Size = UDim2.fromOffset(screen.X - (r + 16), screen.Y - 16)
		limit.MaxSize = Vector2.new(100000, 100000)
	else
		window.Size = UDim2.fromOffset(screen.X - (r + 24), screen.Y * 0.88)
		limit.MaxSize = Vector2.new(980, 700)
	end
	-- (centred in what's left right of `r`: its left edge never comes nearer than r + 8)
	window.Position = UDim2.new(0.5, s * r / 2, 0.5, 0)
end

-- Put the controller's selection on the open tab's button.
local function selectTab()
	local b = tabButtons[currentTab]
	if b and window.Visible then
		GuiService.SelectedObject = b
	end
end

local function pick(name: string)
	if currentTab ~= name then
		currentTab = name
		render()
	end
end

-- LB / RB: the tab above or below.
local function stepTab(dir: number)
	local i = table.find(TABS, currentTab) or 1
	local name = TABS[(i - 1 + dir) % #TABS + 1]
	Sfx.Play("Tab")
	pick(name)
	selectTab()
end

-- LB / RB belong to the tabs only while the window is open (they grab with the hands otherwise).
local function bindTabs(on: boolean)
	if on then
		ContextActionService:BindActionAtPriority(TAB_ACTION, function(_name, inputState, input)
			if inputState == Enum.UserInputState.Begin then
				stepTab(if input.KeyCode == Enum.KeyCode.ButtonL1 then -1 else 1)
			end
			return Enum.ContextActionResult.Sink
		end, false, Enum.ContextActionPriority.High.Value, Enum.KeyCode.ButtonL1, Enum.KeyCode.ButtonR1)
	else
		ContextActionService:UnbindAction(TAB_ACTION)
	end
end

-- Build the inside of the window for the layout in use.
local function buildShell()
	local old = shell
	if old then
		old:Destroy()
	end
	table.clear(tabButtons)
	table.clear(tabKeys)
	local d = dims()
	local f = UI.new("Frame", { Name = "Shell", BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1), Parent = window })
	shell = f

	local title = UI.plate("KNUCKLEDUST", {
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, (d.top - d.plate.Y) / 2),
		Size = UDim2.fromOffset(d.plate.X, d.plate.Y),
		Font = T.Fancy,
		TextSize = 20,
		Parent = f,
	}, "Header")
	UI.goldText(title)
	UI.iconButton("Close", "", {
		Name = "Close",
		Role = "Bad",
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, 0, 0, 0),
		Size = UDim2.fromOffset(d.top, d.top),
		Sound = false, -- (Close plays its own)
		Parent = f,
	}, function()
		Menu.Close()
	end)
	UI.iconButton("Help", "", {
		Name = "Help",
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -(d.top + 8), 0, 0),
		Size = UDim2.fromOffset(d.top, d.top),
		Parent = f,
	}, function()
		Menu.Close()
		Menu.OnTutorial()
	end)

	local below = d.top + 8
	local x = d.tabW + 12
	chips = UI.new("Frame", {
		Name = "Chips",
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(x, below),
		Size = UDim2.new(1, -x, 0, d.chip),
		ClipsDescendants = true,
		Parent = f,
	}, { UI.list(Enum.FillDirection.Horizontal, 6) :: Instance })

	-- the tabs, down the left side and centred on it; LB / RB hints over and under them on a
	-- controller
	local column = UI.new("Frame", {
		Name = "Tabs",
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(0, below),
		Size = UDim2.new(0, d.tabW, 1, -below),
		Parent = f,
	})
	local tabList = UI.list(Enum.FillDirection.Vertical, 8, Enum.HorizontalAlignment.Center)
	tabList.VerticalAlignment = Enum.VerticalAlignment.Center
	tabList.Parent = column
	local pad = Device.Kind() == "Gamepad"
	for i, key in { "LB", "RB" } do
		local k = UI.keycap(key, {
			Size = UDim2.fromOffset(30, 20),
			TextSize = 12,
			LayoutOrder = if i == 1 then 0 else #TABS + 1,
			Visible = pad,
			Parent = column,
		})
		table.insert(tabKeys, k)
	end
	for i, name in TABS do
		tabButtons[name] = UI.iconButton(name, string.upper(name), {
			Name = `Tab{name}`,
			Size = UDim2.fromOffset(d.tabW, d.tabH),
			LayoutOrder = i,
			Font = T.Title,
			TextSize = d.text + 3,
			Sound = "Tab",
			Parent = column,
		}, function()
			pick(name)
		end)
	end

	-- the open tab, in a sunken well
	local wellTop = below + d.chip + 8
	local well = UI.new("Frame", {
		Name = "Well",
		BackgroundColor3 = T.Bg,
		BorderSizePixel = 0,
		Position = UDim2.fromOffset(x, wellTop),
		Size = UDim2.new(1, -x, 1, -wellTop),
		Parent = f,
	})
	UI.steelFrame(well, "Inset", 0.6)
	body = UI.new("Frame", {
		Name = "Body",
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(8, 8),
		Size = UDim2.new(1, -16, 1, -16),
		ClipsDescendants = true,
		Parent = well,
	})
end

-- After a redraw: the controller's selection goes back to the button it was on (found by name),
-- or to the open tab's button if that one is gone.
local function reselect(was: string?)
	if Device.Kind() ~= "Gamepad" or not window.Visible then
		return
	end
	if was then
		local again = body:FindFirstChild(was, true)
		if again and again:IsA("GuiObject") and again.Selectable and again.Visible then
			GuiService.SelectedObject = again
			return
		end
		selectTab()
		return
	end
	local sel = GuiService.SelectedObject
	if sel == nil or sel.Parent == nil then
		selectTab()
	end
end

render = function()
	if not window or not window.Visible then
		return
	end
	headerText()
	for name, b in tabButtons do
		UI.setAccent(b, name == currentTab)
	end
	local sel = GuiService.SelectedObject
	local was = if sel and sel:IsDescendantOf(body) then sel.Name else nil
	UI.clear(body)
	local f = UI.new("Frame", { BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1), Parent = body })
	renderers[currentTab](f)
	reselect(was)
	if currentTab ~= shownTab then
		-- (analytics: the Shop and Moves funnels start where their tab is opened)
		shownTab = currentTab
		if currentTab == "Shop" or currentTab == "Moves" then
			Funnel.Step(currentTab, "Opened")
		end
	end
	Menu.TabChanged:Fire(currentTab)
end

-- Draw the tab again, unless a spin is rolling (it would show the prize early): then just the
-- header.
local function refresh()
	if currentTab == "Moves" and MovesPanel.Busy() then
		headerText()
	else
		render()
	end
end

function Menu.Open(tab: string?)
	if tab and renderers[tab] then
		currentTab = tab
	end
	local opening = not window.Visible
	if opening then
		Sfx.Play("Open")
		pop.Scale = 0.94
		TweenService:Create(pop, TweenInfo.new(0.16, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Scale = 1 }):Play()
	end
	window.Visible = true
	State.SetUIOpen(true)
	bindTabs(true)
	render()
	if opening and Device.Kind() == "Gamepad" then
		selectTab()
	end
end

-- `sound` is the one it shuts with: "Close" unless said (Main passes "Back" when a controller's B
-- backs out of it: lighter, so it doesn't sound like a door slammed).
function Menu.Close(sound: string?)
	if window.Visible then
		Sfx.Play(sound or "Close")
	end
	window.Visible = false
	shownTab = nil
	State.SetUIOpen(false)
	bindTabs(false)
	local sel = GuiService.SelectedObject
	if sel and sel:IsDescendantOf(gui) then
		GuiService.SelectedObject = nil
	end
end

function Menu.Toggle()
	if window.Visible then
		Menu.Close()
	else
		Menu.Open()
	end
end

function Menu.IsOpen(): boolean
	local w: Frame? = window -- (nil until Start)
	return w ~= nil and w.Visible
end

function Menu.Tab(): string
	return currentTab
end

-- Keep `px` (design px from the left edge) clear of the window, besides the rail: the tutorial
-- card asks for its room while it shows, and 0 gives it back.
function Menu.Reserve(px: number)
	if px == reserve then
		return
	end
	reserve = px
	if window then
		place()
		headerText()
	end
end

function Menu.Start()
	big = Device.Kind() == "Touch"
	gui = UI.new("ScreenGui", {
		Name = "KD_Menu",
		ResetOnSpawn = false,
		DisplayOrder = 10,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		Parent = player:WaitForChild("PlayerGui"),
	})
	UI.autoScale(gui)
	window = UI.new("Frame", {
		Name = "Window",
		BackgroundColor3 = T.Panel,
		BorderSizePixel = 0,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Visible = false,
		Active = true, -- (clicks and drags on the window stay off the camera)
		-- a controller's selection stays inside, but may step left out of it onto the rail or the
		-- tutorial card
		SelectionGroup = true,
		SelectionBehaviorUp = Enum.SelectionBehavior.Stop,
		SelectionBehaviorDown = Enum.SelectionBehavior.Stop,
		SelectionBehaviorRight = Enum.SelectionBehavior.Stop,
		Parent = gui,
	})
	UI.steelFrame(window, "Panel", 0.8)
	UI.pad(PAD).Parent = window
	pop = UI.new("UIScale", { Name = "Pop", Parent = window })
	limit = UI.new("UISizeConstraint", { Parent = window })
	-- (now, on a new screen size and on a new scale: either can come first when the screen changes)
	UI.onScale(function()
		place()
	end)
	gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(place)
	buildShell()

	-- a phone and a computer get different layouts; a controller shows its tab keys
	Device.Changed:Connect(function(kind: string)
		local wantBig = kind == "Touch"
		local rebuilt = wantBig ~= big
		if rebuilt then
			big = wantBig
			buildShell()
			place()
		end
		for _, k in tabKeys do
			k.Visible = kind == "Gamepad"
		end
		if window.Visible then
			-- (a rebuilt shell has an empty well: it's drawn even mid-spin)
			if rebuilt then
				render()
			else
				refresh()
			end
			if kind == "Gamepad" and GuiService.SelectedObject == nil then
				selectTab()
			end
		end
	end)
	MovesPanel.Rerender = function()
		if currentTab == "Moves" then
			render()
		end
	end
	State.ProfileChanged:Connect(function()
		-- no redraw mid-spin (it would show the prize early), nor on Codes (it would wipe the code
		-- box and its result line): just the header
		if currentTab == "Codes" and window.Visible then
			headerText()
		else
			refresh()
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

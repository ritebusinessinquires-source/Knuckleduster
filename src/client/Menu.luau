--!strict
-- Main menu: Classes, Moves (spins, equip, preview: client/MovesPanel), Build (roll your
-- fighter's trade-off stats) and the Shop.

local MarketplaceService = game:GetService("MarketplaceService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Cosmetics = require(Shared.Cosmetics)
local Builds = require(Shared.Builds)
local MovePool = require(Shared.MovePool)
local Remotes = require(Shared.Remotes)
local Styles = require(Shared.Styles)

local MovesPanel = require(script.Parent.MovesPanel)
local State = require(script.Parent.State)
local UI = require(script.Parent.UI)

local Menu = {}

local player = Players.LocalPlayer
local T = UI.Theme

Menu.Toast = function(_text: string, _color: Color3?) end

local gui: ScreenGui
local window: Frame
local body: Frame
local header: TextLabel
local tabButtons: { [string]: TextButton } = {}
local currentTab = "Styles"
local TABS = { "Styles", "Moves", "Build", "Shop" }
local TAB_NAMES = { Styles = "Classes" }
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

local function report(r: { [string]: any }, okText: string?)
	if r.ok then
		if okText then
			Menu.Toast(okText, T.Good)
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

-- Styles ----------------------------------------------------------------------------------
renderers.Styles = function(frame)
	local p = State.Profile
	local list = UI.scroll({ Size = UDim2.fromScale(1, 1), Parent = frame })
	UI.list(Enum.FillDirection.Vertical, 8).Parent = list
	for _, style in Styles.List do
		local c = card(list, 118, style.order)
		local owned = p and p.styles[style.id]
		local equipped = p and p.style == style.id
		UI.label(style.name, { Font = T.Title, TextSize = 20, TextColor3 = if equipped then T.Accent else T.Text, Parent = c })
		UI.label(style.identity, { Position = UDim2.fromOffset(0, 24), TextColor3 = T.Sub, TextSize = 14, Parent = c })
		UI.label(`Signature: {style.signature}`, { Position = UDim2.fromOffset(0, 44), TextSize = 14, Parent = c })
		local s = style.stats
		UI.label(
			string.format("Walk %.1f · Get-up %.1fs · Kicks x%.2f · Grabs x%.2f · Reach %+.1f", s.walkSpeed, s.getUpTime, s.kickDamage, s.grabStrength, s.reach),
			{ Position = UDim2.fromOffset(0, 64), TextSize = 12, TextColor3 = T.Sub, Parent = c }
		)
		local basics = {}
		for _, binding in { "Basic1", "Basic2", "Kick" } do
			local m = style.moves[style.bindings[binding]]
			if m then
				table.insert(basics, m.name)
			end
		end
		UI.label("Basics: " .. table.concat(basics, " · "), { Position = UDim2.fromOffset(0, 84), TextSize = 13, TextColor3 = T.Accent2, Parent = c })
		local btn = UI.button("", { AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, 0, 0, 0), Size = UDim2.fromOffset(150, 34), Parent = c })
		if equipped then
			btn.Text = "Equipped"
			btn.AutoButtonColor = false
		elseif owned then
			btn.Text = "Equip"
			UI.accent(btn)
			btn.Activated:Connect(function()
				report(invoke("EquipStyle", style.id), `{style.name} equipped.`)
			end)
		else
			btn.Text = if style.price > 0 then `Unlock · {style.price} Cash` else "Unlock"
			if p and p.level < style.levelReq then
				btn.Text = `Level {style.levelReq} required`
				btn.AutoButtonColor = false
			else
				UI.accent(btn)
				btn.Activated:Connect(function()
					report(invoke("BuyItem", "Style", style.id), `{style.name} unlocked!`)
				end)
			end
		end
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
	local b = Builds.Sanitize(p.build)
	local tierColor = MovePool.RarityColor[b.tier] or T.Text
	local top = card(frame, 84, 0)
	top.Size = UDim2.new(1, 0, 0, 84)
	UI.label(b.name:upper(), { Font = T.Title, TextSize = 26, TextColor3 = tierColor, Size = UDim2.new(1, -180, 0, 30), Parent = top })
	UI.label(`{b.tier} build`, { Font = T.Bold, TextSize = 14, TextColor3 = tierColor, Position = UDim2.fromOffset(0, 32), Size = UDim2.new(1, -180, 0, 18), Parent = top })
	UI.label("Every build trades one thing for another. Rarer builds get extra points.", {
		TextSize = 12,
		TextColor3 = T.Sub,
		Position = UDim2.fromOffset(0, 50),
		Size = UDim2.new(1, -180, 0, 16),
		Parent = top,
	})
	local free = (p.buildRolls or 0) <= 0
	local roll = UI.button(if free then "ROLL (free)" else `ROLL · {Config.BuildRollPrice} Cash`, {
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, 0, 0.5, 0),
		Size = UDim2.fromOffset(170, 44),
		Font = T.Title,
		TextSize = 15,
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
		else
			report(r, nil)
		end
		render()
	end)

	local list = UI.new("Frame", { BackgroundTransparency = 1, Position = UDim2.fromOffset(0, 96), Size = UDim2.new(1, 0, 1, -96), Parent = frame })
	UI.list(Enum.FillDirection.Vertical, 8).Parent = list
	for i, stat in Builds.Stats do
		local v = (b :: any)[stat.id] :: number
		local row = card(list, 54, i)
		row.Size = UDim2.new(1, 0, 0, 54)
		UI.label(stat.name, { Font = T.Bold, TextSize = 16, Size = UDim2.fromOffset(110, 18), Parent = row })
		UI.label(stat.desc, { TextSize = 12, TextColor3 = T.Sub, Position = UDim2.fromOffset(0, 18), Size = UDim2.fromOffset(260, 16), TextTruncate = Enum.TextTruncate.AtEnd, Parent = row })
		-- -Max..+Max bar, centred
		local bar = UI.new("Frame", {
			BackgroundColor3 = T.Bg,
			AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.new(1, -54, 0.5, 0),
			Size = UDim2.new(1, -340, 0, 14),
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
		UI.label(text, { Font = T.Title, TextSize = 16, TextColor3 = T.Accent, LayoutOrder = order, Parent = list })
	end
	local function row(title: string, desc: string, button: string, active: boolean, onClick: () -> ())
		order += 1
		local c = card(list, 56, order)
		UI.label(title, { Font = T.Bold, Size = UDim2.new(1, -170, 0, 18), Parent = c })
		UI.label(desc, { Position = UDim2.fromOffset(0, 20), TextSize = 12, TextColor3 = T.Sub, Size = UDim2.new(1, -170, 0, 16), Parent = c })
		local b = UI.button(button, { AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, 0, 0.5, 0), Size = UDim2.fromOffset(150, 32), TextSize = 13, Parent = c }, onClick)
		if active then
			UI.accent(b)
		end
	end

	section("Cosmetics (purely visual)")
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
				report(invoke("EquipCosmetic", item.kind, item.id), `{item.name} equipped.`)
			else
				report(invoke("BuyItem", "Cosmetic", item.id), `Bought {item.name}!`)
			end
		end)
	end

	section(`Side-grades ({Cosmetics.MaxUpgradePoints} points total, never raw power)`)
	for id, up in Cosmetics.Upgrades do
		local lvl = p.upgrades[id] or 0
		row(`{up.name} ({lvl})`, up.desc, `+1 · {Cosmetics.UpgradePrice} Cash`, true, function()
			report(invoke("BuyItem", "Upgrade", id), `{up.name} upgraded.`)
		end)
		if lvl > 0 then
			row(`Refund {up.name}`, "Get half the Cash back and free a point", "Refund", false, function()
				report(invoke("BuyItem", "Refund", id), "Refunded.")
			end)
		end
	end

	section(`Move spins (you have {p.spins or 0})`)
	for _, product in Config.SpinProducts do
		local id = product.id
		local label = if id == 0 then "Coming soon" elseif product.robux then `{product.robux} Robux` else "Buy"
		row(product.name, `{product.spins} spin{if product.spins == 1 then "" else "s"} for Menu > Moves`, label, id ~= 0, function()
			if id ~= 0 then
				MarketplaceService:PromptProductPurchase(player, id)
			end
		end)
	end

	section("Robux")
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
		end)
	end
	pass("VIP", "VIP", "A gold [VIP] tag on your chat messages (cosmetic)")
	UI.label("Spins only unlock moves (every move can also be won from fight points). Nothing for sale changes damage, balance or stamina.", { TextSize = 12, TextColor3 = T.Sub, LayoutOrder = 999, Parent = list })
end

-- Shell -----------------------------------------------------------------------------------

local function headerText()
	local p = State.Profile
	if p then
		header.Text = `Level {p.level} · {p.xp}/{p.xpNeeded} XP · {p.cash} Cash · {p.spins or 0} Move spins · KOs {p.stats.knockdowns}`
	end
end

render = function()
	if not window or not window.Visible then
		return
	end
	headerText()
	for name, b in tabButtons do
		b.BackgroundColor3 = if name == currentTab then T.Accent else T.Panel2
		b.TextColor3 = if name == currentTab then T.Bg else T.Text
	end
	UI.clear(body)
	local f = UI.new("Frame", { BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1), Parent = body })
	renderers[currentTab](f)
end

function Menu.Open(tab: string?)
	if tab then
		currentTab = tab
	end
	window.Visible = true
	State.SetUIOpen(true)
	render()
end

function Menu.Close()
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

function Menu.Start()
	gui = UI.new("ScreenGui", {
		Name = "KD_Menu",
		ResetOnSpawn = false,
		DisplayOrder = 10,
		Parent = player:WaitForChild("PlayerGui"),
	})
	window = UI.panel({
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.52),
		Size = UDim2.new(0.62, 0, 0.78, 0),
		BackgroundColor3 = T.Bg,
		Visible = false,
		Parent = gui,
	})
	UI.new("UISizeConstraint", { MinSize = Vector2.new(560, 400), MaxSize = Vector2.new(900, 680), Parent = window })
	UI.pad(14).Parent = window
	UI.label("KNUCKLEDUST", { Font = T.Title, TextSize = 26, TextColor3 = T.Accent, Size = UDim2.new(1, 0, 0, 30), Parent = window })
	header = UI.label("", { Position = UDim2.fromOffset(0, 32), TextColor3 = T.Sub, TextSize = 14, Parent = window })
	UI.button("✕", { AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, 0, 0, 0), Size = UDim2.fromOffset(36, 32), Parent = window }, Menu.Close)
	local tabs = UI.new("Frame", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(0, 58),
		Size = UDim2.new(1, 0, 0, 34),
		Parent = window,
	}, { UI.list(Enum.FillDirection.Horizontal, 6) })
	for i, name in TABS do
		tabButtons[name] = UI.button(TAB_NAMES[name] or name, { Size = UDim2.fromOffset(110, 32), LayoutOrder = i, Parent = tabs }, function()
			currentTab = name
			render()
		end)
	end
	body = UI.new("Frame", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(0, 102),
		Size = UDim2.new(1, 0, 1, -102),
		ClipsDescendants = true,
		Parent = window,
	})
	MovesPanel.Rerender = function()
		if currentTab == "Moves" then
			render()
		end
	end
	State.ProfileChanged:Connect(function()
		if currentTab == "Moves" and MovesPanel.Busy() then
			headerText() -- (no redraw mid-spin: it would show the prize early)
		else
			render()
		end
	end)
end

return Menu

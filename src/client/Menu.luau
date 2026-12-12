--!strict
-- Main menu: Styles, Move library (equip to slots, share codes), Shop, Codes and the
-- Community board of most-copied moves.

local MarketplaceService = game:GetService("MarketplaceService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Cosmetics = require(Shared.Cosmetics)
local MoveMath = require(Shared.MoveMath)
local Remotes = require(Shared.Remotes)
local Styles = require(Shared.Styles)
local Icons = require(Shared.Icons)

local IconRenderer = require(script.Parent.IconRenderer)
local State = require(script.Parent.State)
local UI = require(script.Parent.UI)

local Menu = {}

local player = Players.LocalPlayer
local T = UI.Theme

Menu.OnEditMove = function(_move: any) end
Menu.Toast = function(_text: string, _color: Color3?) end

local gui: ScreenGui
local window: Frame
local body: Frame
local header: TextLabel
local tabButtons: { [string]: TextButton } = {}
local currentTab = "Styles"
local TABS = { "Styles", "Moves", "Shop", "Codes", "Community" }
local renderers: { [string]: (Frame) -> () } = {}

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
			string.format("Walk %.1f · Get-up %.1fs · Guard %d%% · Kicks x%.2f · Grabs x%.2f · Reach %+.1f", s.walkSpeed, s.getUpTime, s.guardReduction * 100, s.kickDamage, s.grabStrength, s.reach),
			{ Position = UDim2.fromOffset(0, 64), TextSize = 12, TextColor3 = T.Sub, Parent = c }
		)
		local hotbar = {}
		for i, key in Styles.SlotKeys do
			local m = style.moves[style.bindings[`Slot{i}`]]
			table.insert(hotbar, `{key} {m and m.name or "-"}`)
		end
		UI.label("Hotbar: " .. table.concat(hotbar, " · "), { Position = UDim2.fromOffset(0, 84), TextSize = 13, TextColor3 = T.Accent2, Parent = c })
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
		local copy = UI.button("Moves as templates", { AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, 0, 0, 40), Size = UDim2.fromOffset(150, 28), TextSize = 12, Parent = c })
		copy.Activated:Connect(function()
			Menu.ShowPresetPicker(style)
		end)
	end
end

local BINDING_LABELS = {
	Basic1 = "Double-click LMB",
	Basic2 = "Double-click RMB",
	Kick = "Z",
	Stomp = "Z on a downed foe",
	Slot1 = "R",
	Slot2 = "T",
	Slot3 = "C",
	Slot4 = "X",
}

function Menu.ShowPresetPicker(style: any)
	local overlay = UI.panel({ AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.fromOffset(400, 400), ZIndex = 5, Parent = window })
	UI.pad(12).Parent = overlay
	UI.label(`{style.name} moves`, { Font = T.Title, TextSize = 18, Parent = overlay })
	UI.label("Copy one into your library, or edit a copy in the move editor.", { Position = UDim2.fromOffset(0, 22), TextColor3 = T.Sub, TextSize = 13, Parent = overlay })
	local list = UI.scroll({ Position = UDim2.fromOffset(0, 48), Size = UDim2.new(1, 0, 1, -90), Parent = overlay })
	UI.list(Enum.FillDirection.Vertical, 4).Parent = list
	-- the class's keys first, then any move it has that isn't on a key
	local rows: { { id: string, label: string } } = {}
	local seen: { [string]: boolean } = {}
	for _, binding in Styles.Bindings do
		local id = style.bindings[binding]
		if id and style.moves[id] and not seen[id] then
			seen[id] = true
			table.insert(rows, { id = id, label = BINDING_LABELS[binding] or binding })
		end
	end
	local rest: { string } = {}
	for id in style.moves do
		if not seen[id] then
			table.insert(rest, id)
		end
	end
	table.sort(rest)
	for _, id in rest do
		table.insert(rows, { id = id, label = "no key" })
	end
	for i, r in rows do
		local id = r.id
		local move = style.moves[id]
		local row = UI.new("Frame", { BackgroundTransparency = 1, Size = UDim2.new(1, -8, 0, 44), LayoutOrder = i, Parent = list })
		local icon = IconRenderer.Create(Icons.For(move), { Size = UDim2.fromOffset(42, 42), Parent = row })
		UI.corner(6).Parent = icon
		UI.label(`{move.name}  ({r.label})`, { Position = UDim2.fromOffset(50, 0), Size = UDim2.new(1, -196, 1, 0), TextSize = 14, TextWrapped = true, Parent = row })
		UI.button("Copy", { AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, -72, 0, 8), Size = UDim2.fromOffset(62, 28), TextSize = 13, Parent = row }, function()
			report(invoke("CopyPreset", id), `Copied {move.name}.`)
		end)
		UI.button("Edit", { AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, 0, 0, 8), Size = UDim2.fromOffset(62, 28), TextSize = 13, Parent = row }, function()
			-- (a copy: saving it adds it to the library; the class move stays as it is)
			overlay:Destroy()
			Menu.OnEditMove(move)
		end)
	end
	UI.button("Close", { AnchorPoint = Vector2.new(0.5, 1), Position = UDim2.new(0.5, 0, 1, 0), Parent = overlay }, function()
		overlay:Destroy()
	end)
end

-- Moves -----------------------------------------------------------------------------------
renderers.Moves = function(frame)
	local p = State.Profile
	if not p then
		return
	end
	local count = 0
	for _ in p.moves do
		count += 1
	end
	local top = UI.new("Frame", { BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 40), Parent = frame })
	UI.label(`Library {count}/{p.maxMoves}`, { Font = T.Title, TextSize = 18, Size = UDim2.new(0.5, 0, 1, 0), Parent = top })
	local new = UI.button("+ New move", { AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, -8, 0, 4), Size = UDim2.fromOffset(130, 32), Parent = top }, function()
		Menu.OnEditMove(nil)
	end)
	UI.accent(new)
	local list = UI.scroll({ Position = UDim2.fromOffset(0, 44), Size = UDim2.new(1, 0, 1, -44), Parent = frame })
	UI.list(Enum.FillDirection.Vertical, 6).Parent = list
	local ids = {}
	for id in p.moves do
		table.insert(ids, id)
	end
	table.sort(ids, function(a, b)
		return p.moves[a].name < p.moves[b].name
	end)
	if #ids == 0 then
		UI.label("No moves yet. Make one with + New move, copy a class move from Classes, or redeem a share code.", { TextWrapped = true, Size = UDim2.new(1, -8, 0, 44), TextColor3 = T.Sub, Parent = list })
	end
	for i, id in ids do
		local m = p.moves[id]
		local c = card(list, 74, i)
		local stats = MoveMath.Analyze(m)
		local icon = IconRenderer.Create(Icons.For(m), { Size = UDim2.fromOffset(54, 54), Parent = c })
		UI.corner(6).Parent = icon
		local body = UI.new("Frame", { BackgroundTransparency = 1, Position = UDim2.fromOffset(62, 0), Size = UDim2.new(1, -62, 1, 0), Parent = c })
		c = body
		UI.label(m.name, { Font = T.Bold, TextSize = 16, Size = UDim2.new(0.5, 0, 0, 20), Parent = c })
		local codeText = if m.code then `Code {m.code}` else "no code"
		UI.label(
			string.format("%s%s · %.2fs · power %d · %s", m.hand, if m.striker then "/" .. m.striker else "", stats.duration, math.floor(stats.budget), codeText),
			{ Position = UDim2.fromOffset(0, 22), TextSize = 12, TextColor3 = T.Sub, Size = UDim2.new(0.6, 0, 0, 18), Parent = c }
		)
		local slotRow = UI.new("Frame", {
			BackgroundTransparency = 1,
			Position = UDim2.fromOffset(0, 42),
			Size = UDim2.new(0.6, 0, 0, 24),
			Parent = c,
		}, { UI.list(Enum.FillDirection.Horizontal, 4) })
		UI.label("Key", { Size = UDim2.fromOffset(32, 24), TextSize = 12, TextColor3 = T.Sub, Parent = slotRow })
		for slot = 1, Config.CustomSlots do
			local on = p.slots[slot] == id
			local b = UI.button(Styles.SlotKeys[slot] or tostring(slot), { Size = UDim2.fromOffset(28, 24), TextSize = 13, Parent = slotRow }, function()
				report(invoke("EquipSlot", slot, if p.slots[slot] == id then "" else id), nil)
			end)
			if on then
				UI.accent(b)
			end
		end
		local actions = UI.new("Frame", {
			BackgroundTransparency = 1,
			AnchorPoint = Vector2.new(1, 0),
			Position = UDim2.new(1, 0, 0, 8),
			Size = UDim2.fromOffset(240, 36),
			Parent = c,
		}, { UI.list(Enum.FillDirection.Horizontal, 6, Enum.HorizontalAlignment.Right) })
		UI.button("Edit", { Size = UDim2.fromOffset(70, 32), Parent = actions }, function()
			Menu.OnEditMove(m)
		end)
		UI.button("Duplicate", { Size = UDim2.fromOffset(84, 32), TextSize = 13, Parent = actions }, function()
			local copy = table.clone(m)
			copy.id = nil
			copy.code = nil
			copy.name = string.sub(m.name, 1, 19) .. " copy"
			report(invoke("SaveMove", copy), "Duplicated.")
		end)
		local del = UI.button("Delete", { Size = UDim2.fromOffset(70, 32), TextSize = 13, Parent = actions })
		local armed = false
		del.Activated:Connect(function()
			if not armed then
				armed = true
				del.Text = "Sure?"
				del.BackgroundColor3 = T.Bad
				task.delay(3, function()
					armed = false
					if del.Parent then
						del.Text = "Delete"
						del.BackgroundColor3 = T.Panel2
					end
				end)
				return
			end
			report(invoke("DeleteMove", id), "Deleted.")
		end)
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

	section("Move library")
	row(
		"+2 move slots",
		`Free players get {Config.FreeMoveSlots}; you have {p.maxMoves}.`,
		`{Config.CashMoveSlotPrice} Cash`,
		true,
		function()
			report(invoke("BuyItem", "MoveSlots"), "Library expanded.")
		end
	)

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

	section("Robux")
	local ids = p.passIds or {}
	local function pass(name: string, title: string, desc: string)
		local id = ids[name] or 0
		local owned = p.passes and p.passes[name]
		row(title, desc, if owned then "Owned" elseif id == 0 then "Coming soon" else "Buy", id ~= 0 and not owned, function()
			if id ~= 0 and not owned then
				MarketplaceService:PromptGamePassPurchase(player, id)
			end
		end)
	end
	pass("ExtraMoveSlots", "Extra move library", `Up to {Config.PassMoveSlots} saved moves`)
	pass("VIP", "VIP", "Gold name tag, private server discount, chat badge")
	UI.label("No pay-to-win: nothing for sale changes damage, balance or stamina.", { TextSize = 12, TextColor3 = T.Sub, LayoutOrder = 999, Parent = list })
end

-- Codes -----------------------------------------------------------------------------------
renderers.Codes = function(frame)
	UI.label("Enter a move share code", { Font = T.Title, TextSize = 18, Parent = frame })
	UI.label("Every saved move has a 6-character code. Entering one copies the move into your library.", {
		Position = UDim2.fromOffset(0, 26),
		TextColor3 = T.Sub,
		TextSize = 14,
		TextWrapped = true,
		Size = UDim2.new(1, 0, 0, 40),
		Parent = frame,
	})
	local box = UI.new("TextBox", {
		Position = UDim2.fromOffset(0, 74),
		Size = UDim2.fromOffset(220, 40),
		BackgroundColor3 = T.Bg,
		TextColor3 = T.Text,
		PlaceholderText = "ABC123",
		PlaceholderColor3 = T.Sub,
		Font = T.Title,
		TextSize = 22,
		Text = "",
		ClearTextOnFocus = false,
		Parent = frame,
	})
	UI.corner(8).Parent = box
	local status = UI.label("", { Position = UDim2.fromOffset(0, 124), TextSize = 14, Parent = frame })
	local btn = UI.button("Redeem", { Position = UDim2.fromOffset(232, 74), Size = UDim2.fromOffset(120, 40), Parent = frame })
	UI.accent(btn)
	btn.Activated:Connect(function()
		status.Text = "Looking up..."
		status.TextColor3 = T.Sub
		local r = invoke("RedeemCode", box.Text)
		status.Text = if r.ok then `Added "{r.move and r.move.name or "move"}" to your library.` else (r.reason or "Failed.")
		status.TextColor3 = if r.ok then T.Good else T.Bad
	end)
end

-- Community -------------------------------------------------------------------------------
renderers.Community = function(frame)
	UI.label("Most-copied community moves", { Font = T.Title, TextSize = 18, Parent = frame })
	local list = UI.scroll({ Position = UDim2.fromOffset(0, 32), Size = UDim2.new(1, 0, 1, -32), Parent = frame })
	UI.list(Enum.FillDirection.Vertical, 6).Parent = list
	UI.label("Loading...", { TextColor3 = T.Sub, Parent = list })
	task.spawn(function()
		local ok, top = pcall(function()
			return Remotes.Function("TopMoves"):InvokeServer()
		end)
		if not list.Parent then
			return
		end
		UI.clear(list, true)
		if not ok or type(top) ~= "table" or #top == 0 then
			UI.label("No community moves yet. Share your codes!", { TextColor3 = T.Sub, Parent = list })
			return
		end
		for i, e in top do
			local c = card(list, 50, i)
			UI.label(`{i}. {e.name}`, { Font = T.Bold, Size = UDim2.new(1, -120, 0, 18), Parent = c })
			UI.label(`{e.hand} · code {e.code} · copied {e.uses}x`, { Position = UDim2.fromOffset(0, 18), TextSize = 12, TextColor3 = T.Sub, Parent = c })
			UI.button("Copy", { AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, 0, 0.5, 0), Size = UDim2.fromOffset(90, 30), Parent = c }, function()
				report(invoke("RedeemCode", e.code), `Copied {e.name}.`)
			end)
		end
	end)
end

-- Shell -----------------------------------------------------------------------------------

local function render()
	if not window or not window.Visible then
		return
	end
	local p = State.Profile
	if p then
		header.Text = `Level {p.level} · {p.xp}/{p.xpNeeded} XP · {p.cash} Cash · KOs {p.stats.knockdowns} · Wins {p.stats.wins}`
	end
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
	if not State.InEditor then
		State.SetUIOpen(false)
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
		tabButtons[name] = UI.button(if name == "Styles" then "Classes" else name, { Size = UDim2.fromOffset(110, 32), LayoutOrder = i, Parent = tabs }, function()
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
	State.ProfileChanged:Connect(function()
		if currentTab ~= "Codes" and currentTab ~= "Community" then
			render()
		elseif window.Visible and State.Profile then
			local p = State.Profile
			header.Text = `Level {p.level} · {p.xp}/{p.xpNeeded} XP · {p.cash} Cash · KOs {p.stats.knockdowns} · Wins {p.stats.wins}`
		end
	end)
end

return Menu

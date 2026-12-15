--!strict
-- Admin menu (F2 or the rail's Admin button; admins only, see server/AdminService): the admin
-- test room (an empty room with dummies; while you're in it a hit log shows each hit's punch
-- speed, damage and knockback) and the physics tuning sliders. Every slider changes the physics
-- for everyone in the server at once; you can keep walking and fighting with the keys while it is
-- open (it frees the mouse to work the panel but doesn't count as a menu: State.SetMouseFree, not
-- SetUIOpen). The box at the bottom lists every value that differs from the defaults, ready to
-- copy and send back. The sliders sit under category tabs (Combat, Body, Balance, Moving, Hands,
-- Grabs, World: Tuning.Categories), each tab showing how many of its values are changed.
-- A teal window down the right side (client/UI): slate tabs and buttons, sunken slider
-- tracks with a white knob; it opens and shuts with a sound and shrinks to fit a phone.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Remotes = require(Shared.Remotes)
local Tuning = require(Shared.Tuning)

local Device = require(script.Parent.Device)
local Sfx = require(script.Parent.Sfx)
local State = require(script.Parent.State)
local UI = require(script.Parent.UI)
local UIAssets = require(script.Parent.UIAssets)

local T = UI.Theme
local player = Players.LocalPlayer

local AdminPanel = {}

local SEND_INTERVAL = 0.08 -- s between updates sent while dragging

type Row = { knob: Tuning.Knob, frame: Frame, show: (number) -> (), fromX: (number) -> number }

local gui: ScreenGui
local panel: Frame
local copyBox: TextBox
local roomButton: TextButton
local resetDummiesButton: TextButton
local hitLog: Frame
local hitLines: { TextLabel } = {}
local HIT_LOG_LINES = 8
local rows: { [string]: Row } = {}
local tabs: { [string]: TextButton } = {}
local items: { { cat: string, obj: GuiObject } } = {} -- every header and row, by category
local category = ""
local listFrame: ScrollingFrame
local open = false
local dragging: Row? = nil
local queued: { [string]: number } = {}
local lastSend = 0

local function decimals(step: number): number
	return math.max(0, math.ceil(-math.log10(step) - 1e-9))
end

local function fmt(k: Tuning.Knob, v: number): string
	return string.format(`%.{decimals(k.step)}f`, v)
end

local function flush()
	for id, v in queued do
		Remotes.Event("Tune"):FireServer(id, v)
	end
	table.clear(queued)
	lastSend = os.clock()
end

-- Feel it at once on this machine (your own body), and tell the server (everyone else).
local function change(k: Tuning.Knob, v: number)
	v = math.clamp(v, k.min, k.max)
	Tuning.Touch(k.id)
	Tuning.Apply(k.id, v)
	queued[k.id] = v
	if os.clock() - lastSend >= SEND_INTERVAL and not dragging then
		flush()
	end
end

local function reset(k: Tuning.Knob)
	Tuning.Touch(k.id)
	Tuning.Apply(k.id, Tuning.Default(k.id))
	queued[k.id] = nil
	Remotes.Event("Tune"):FireServer(k.id, nil)
end

local function refreshCopy()
	if copyBox then
		copyBox.Text = Tuning.Diff()
	end
end

-- The tabs: the open one lit, each with how many of its values are changed.
local function refreshTabs()
	local changed: { [string]: number } = {}
	for _, k in Tuning.Knobs do
		if not Tuning.IsDefault(k.id) then
			local c = Tuning.CategoryOf(k.section)
			changed[c] = (changed[c] or 0) + 1
		end
	end
	for name, b in tabs do
		local n = changed[name] or 0
		b.Text = if n > 0 then `{name} ({n})` else name
		if name == category then
			UI.accent(b)
		else
			b.BackgroundColor3 = T.Panel2
			b.TextColor3 = if n > 0 then T.Accent2 else T.Text
		end
	end
end

local function showCategory(name: string)
	category = name
	for _, it in items do
		it.obj.Visible = it.cat == name
	end
	if listFrame then
		listFrame.CanvasPosition = Vector2.zero
	end
	refreshTabs()
end

local function makeRow(k: Tuning.Knob, order: number, parent: Instance): Row
	local f = UI.new("Frame", { BackgroundTransparency = 1, Size = UDim2.new(1, -8, 0, 48), LayoutOrder = order, Parent = parent })
	local label = UI.label(k.label, { Size = UDim2.new(1, -118, 0, 20), TextSize = 13, TextTruncate = Enum.TextTruncate.AtEnd, Parent = f })
	local box = UI.new("TextBox", {
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -34, 0, 0),
		Size = UDim2.fromOffset(72, 22),
		BackgroundColor3 = T.Bg,
		BorderSizePixel = 0,
		ClearTextOnFocus = false,
		Font = T.Bold,
		TextSize = 13,
		TextColor3 = T.Text,
		Text = "",
		Parent = f,
	}, { UI.corner(4) :: Instance })
	UI.steelFrame(box, "Inset") -- (a text box gets the bevelled edge: the image would hide its typing)
	UI.iconButton("Respawn", "", {
		Name = "Reset",
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, 0, 0, 0),
		Size = UDim2.fromOffset(28, 22),
		Parent = f,
	}, function()
		reset(k)
	end)
	-- the bar, inside a taller invisible strip that takes the clicks
	local hit = UI.new("Frame", {
		Position = UDim2.new(0, 0, 0, 24),
		Size = UDim2.new(1, 0, 0, 24),
		BackgroundTransparency = 1,
		Active = true,
		Parent = f,
	})
	local track = UI.new("Frame", {
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0, 10, 0.5, 0),
		Size = UDim2.new(1, -20, 0, 10),
		BackgroundColor3 = T.Bg,
		BorderSizePixel = 0,
		Parent = hit,
	})
	UI.steelFrame(track, "Inset", 0.3)
	local inner = UI.new("Frame", { BackgroundTransparency = 1, Position = UDim2.fromOffset(2, 2), Size = UDim2.new(1, -4, 1, -4), Parent = track })
	local fill = UI.new("Frame", { Size = UDim2.fromScale(0, 1), BackgroundColor3 = T.Accent, BorderSizePixel = 0, Parent = inner }, { UI.corner(3) :: Instance })
	local span = k.max - k.min
	-- a tick where the default sits
	UI.new("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(math.clamp((Tuning.Default(k.id) - k.min) / span, 0, 1), 0.5),
		Size = UDim2.new(0, 2, 1, 8),
		BackgroundColor3 = T.Steel,
		BorderSizePixel = 0,
		ZIndex = 2,
		Parent = track,
	})
	-- the knob: a white knob (a yellow dot if the art is missing)
	local dot = UI.new("ImageLabel", {
		Name = "Knob",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0, 0.5),
		Size = UDim2.fromOffset(20, 20),
		ZIndex = 3,
		Parent = track,
	})
	if not UIAssets.SetFrame(dot, "Rivet") then
		dot.BackgroundTransparency = 0
		dot.BackgroundColor3 = T.Accent2
		dot.Size = UDim2.fromOffset(14, 14)
		UI.corner(7).Parent = dot
	end

	local row: Row
	local function show(v: number)
		local a = math.clamp((v - k.min) / span, 0, 1)
		fill.Size = UDim2.fromScale(a, 1)
		dot.Position = UDim2.fromScale(a, 0.5)
		if not box:IsFocused() then
			box.Text = fmt(k, v)
		end
		local color = if Tuning.IsDefault(k.id) then T.Text else T.Accent2
		box.TextColor3 = color
		label.TextColor3 = color
	end
	local function fromX(x: number): number
		local a = math.clamp((x - track.AbsolutePosition.X) / math.max(1, track.AbsoluteSize.X), 0, 1)
		local v = k.min + a * span
		v = math.floor(v / k.step + 0.5) * k.step
		return tonumber(string.format(`%.{decimals(k.step) + 1}f`, math.clamp(v, k.min, k.max))) :: number
	end
	hit.InputBegan:Connect(function(input: InputObject)
		local t = input.UserInputType
		if t == Enum.UserInputType.MouseButton1 or t == Enum.UserInputType.Touch then
			dragging = row
			change(k, fromX(input.Position.X))
		end
	end)
	box.FocusLost:Connect(function()
		local v = tonumber(box.Text)
		if v then
			change(k, v)
			flush()
		end
		show(Tuning.Get(k.id))
	end)
	row = { knob = k, frame = f, show = show, fromX = fromX }
	show(Tuning.Get(k.id))
	return row
end

-- A sunken navy well (lists and the copy box sit in one).
local function well(props: { [string]: any }): Frame
	local w = UI.new("Frame", { BackgroundColor3 = T.Bg, BorderSizePixel = 0 })
	for key, v in props do
		if key ~= "Parent" then
			(w :: any)[key] = v
		end
	end
	UI.steelFrame(w, "Inset", 0.6)
	w.Parent = props.Parent
	return w
end

local function build()
	gui = UI.new("ScreenGui", {
		Name = "KD_Admin",
		ResetOnSpawn = false,
		DisplayOrder = 40,
		Enabled = true,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		Parent = player:WaitForChild("PlayerGui"),
	})
	UI.autoScale(gui)

	panel = UI.new("Frame", {
		Name = "Admin",
		BackgroundColor3 = T.Panel,
		BorderSizePixel = 0,
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -16, 0.5, 0),
		Size = UDim2.fromOffset(420, 640),
		Visible = false,
		Active = true,
		Parent = gui,
	})
	-- nine tenths of the screen's height, in design px (a share of the screen would shrink with
	-- the screen's UIScale, as it scales each frame Scale parts and all)
	local function fitHeight()
		local s = UI.screenScale()
		local h = gui.AbsoluteSize.Y
		panel.Size = UDim2.fromOffset(420, if h > 1 then h / s * 0.9 else 640)
	end
	UI.onScale(function()
		fitHeight()
	end)
	gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(fitHeight)
	UI.steelFrame(panel, "Panel", 0.7)
	UI.pad(20).Parent = panel
	UI.icon("Admin", { Size = UDim2.fromOffset(30, 30), Parent = panel })
	local title = UI.plate("ADMIN", { Position = UDim2.fromOffset(38, 0), Size = UDim2.fromOffset(170, 32), TextSize = 18, Parent = panel }, "Header")
	UI.goldText(title)
	UI.iconButton("Close", "", {
		Name = "Close",
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, 0, 0, 0),
		Size = UDim2.fromOffset(34, 32),
		Sound = false, -- (closing plays its own)
		Parent = panel,
	}, function()
		AdminPanel.Toggle(false)
	end)
	-- the admin test room
	roomButton = UI.iconButton("Admin", "Admin Room", { Position = UDim2.fromOffset(0, 40), Size = UDim2.new(0.5, -4, 0, 32), Parent = panel }, function()
		Remotes.Event("AdminRoom"):FireServer(player:GetAttribute("InAdminRoom") ~= true)
	end)
	UI.accent(roomButton)
	resetDummiesButton = UI.iconButton("Respawn", "Reset dummies", {
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, 0, 0, 40),
		Size = UDim2.new(0.5, -4, 0, 32),
		Parent = panel,
	}, function()
		Remotes.Event("AdminAction"):FireServer("ResetDummies")
	end)
	UI.label("Changes apply to everyone in this server at once. Nothing is saved: copy the box at the bottom and send it. Yellow = changed; the tick puts back the default.", {
		Position = UDim2.fromOffset(0, 78),
		Size = UDim2.new(1, 0, 0, 44),
		TextSize = 12,
		TextColor3 = T.OnPanel,
		TextWrapped = true,
		TextYAlignment = Enum.TextYAlignment.Top,
		Parent = panel,
	})

	-- category tabs, then the open category's sliders (each section under its own heading)
	local FOOT = 180
	local TABS_TOP = 126
	local TAB_ROWS = math.ceil(#Tuning.Categories / 4)
	local tabBar = UI.new("Frame", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(0, TABS_TOP),
		Size = UDim2.new(1, 0, 0, TAB_ROWS * 32),
		Parent = panel,
	})
	UI.new("UIGridLayout", {
		CellSize = UDim2.new(0.25, -4, 0, 28),
		CellPadding = UDim2.fromOffset(4, 4),
		SortOrder = Enum.SortOrder.LayoutOrder,
		Parent = tabBar,
	})
	for i, c in Tuning.Categories do
		tabs[c.name] = UI.button(c.name, { TextSize = 13, LayoutOrder = i, Sound = "Tab", Parent = tabBar }, function()
			showCategory(c.name)
		end)
	end
	local TOP = TABS_TOP + TAB_ROWS * 32 + 6
	local listWell = well({ Position = UDim2.fromOffset(0, TOP), Size = UDim2.new(1, 0, 1, -TOP - FOOT), Parent = panel })
	local list = UI.scroll({ Position = UDim2.fromOffset(8, 6), Size = UDim2.new(1, -12, 1, -12), Parent = listWell })
	listFrame = list
	UI.list(Enum.FillDirection.Vertical, 2).Parent = list
	local order = 0
	for _, c in Tuning.Categories do
		for _, section in c.sections do
			local header = false
			for _, k in Tuning.Knobs do
				if Tuning.CategoryOf(k.section) == c.name and k.section == section then
					if not header then
						header = true
						order += 1
						local l = UI.label(section:upper(), {
							Font = T.Title,
							TextSize = 16,
							TextColor3 = T.Accent,
							TextYAlignment = Enum.TextYAlignment.Bottom,
							Size = UDim2.new(1, -8, 0, 26),
							LayoutOrder = order,
							Parent = list,
						})
						table.insert(items, { cat = c.name, obj = l :: GuiObject })
					end
					order += 1
					local row = makeRow(k, order, list)
					rows[k.id] = row
					table.insert(items, { cat = c.name, obj = row.frame :: GuiObject })
				end
			end
		end
	end
	showCategory(Tuning.Categories[1].name)

	local foot = UI.new("Frame", { BackgroundTransparency = 1, AnchorPoint = Vector2.new(0, 1), Position = UDim2.fromScale(0, 1), Size = UDim2.new(1, 0, 0, FOOT - 8), Parent = panel })
	UI.label("Changed values: click the box, Ctrl+A, Ctrl+C", { Size = UDim2.new(1, 0, 0, 18), TextSize = 13, TextColor3 = T.OnPanel, Parent = foot })
	local copyWell = well({ Position = UDim2.fromOffset(0, 20), Size = UDim2.new(1, 0, 1, -62), Parent = foot })
	copyBox = UI.new("TextBox", {
		Position = UDim2.fromOffset(4, 4),
		Size = UDim2.new(1, -8, 1, -8),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ClearTextOnFocus = false,
		TextEditable = false,
		MultiLine = true,
		TextWrapped = false,
		ClipsDescendants = true,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Top,
		Font = Enum.Font.Code,
		TextSize = 12,
		TextColor3 = T.Text,
		Text = "",
		Parent = copyWell,
	}, { UI.pad(6) :: Instance })
	UI.iconButton("Respawn", "Reset all", { AnchorPoint = Vector2.new(0, 1), Position = UDim2.fromScale(0, 1), Size = UDim2.fromOffset(130, 34), Parent = foot }, function()
		for _, k in Tuning.Knobs do
			if not Tuning.IsDefault(k.id) then
				Tuning.Apply(k.id, Tuning.Default(k.id))
			end
		end
		table.clear(queued)
		Remotes.Event("Tune"):FireServer("*reset")
	end)
	UI.iconButton("Close", if Device.Kind() == "Keyboard" then "Close [F2]" else "Close", {
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.fromScale(1, 1),
		Size = UDim2.fromOffset(130, 34),
		Sound = false, -- (closing plays its own)
		Parent = foot,
	}, function()
		AdminPanel.Toggle(false)
	end)
	refreshCopy()

	-- hit log (left side, right of the HUD's rail, while in the admin room): what each of your
	-- hits measured
	hitLog = UI.new("Frame", {
		Name = "HitLog",
		BackgroundColor3 = T.Panel,
		BorderSizePixel = 0,
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0, 100, 0.5, 0), -- (clear of the HUD's rail: client/HUD)
		Size = UDim2.fromOffset(350, 56 + HIT_LOG_LINES * 20),
		Visible = false,
		Parent = gui,
	})
	UI.steelFrame(hitLog, "Panel", 0.5)
	UI.pad(16).Parent = hitLog
	UI.label("Your hits: punch speed → damage, knockback", { Font = T.Bold, TextSize = 14, TextColor3 = T.Accent, Size = UDim2.new(1, 0, 0, 20), Parent = hitLog })
	for i = 1, HIT_LOG_LINES do
		hitLines[i] = UI.label("", {
			Position = UDim2.fromOffset(0, 4 + i * 20),
			Size = UDim2.new(1, 0, 0, 18),
			Font = Enum.Font.Code,
			TextSize = 13,
			TextTransparency = (i - 1) * 0.08,
			Parent = hitLog,
		})
	end
end

local hits: { string } = {}

local function logHit(damage: number, partName: string, speed: number?, push: number?)
	local line = string.format("%-11s %5.1f studs/s → %4.1f dmg", partName, speed or 0, damage)
	if push then
		line ..= string.format(", %3.0f push", push)
	end
	table.insert(hits, 1, line)
	hits[HIT_LOG_LINES + 1] = nil
	for i, label in hitLines do
		label.Text = hits[i] or ""
	end
end

local function refreshRoom()
	local inRoom = player:GetAttribute("InAdminRoom") == true
	local admin = player:GetAttribute("KD_Admin") == true
	roomButton.Text = if inRoom then "Back to Arena" else "Admin Room"
	local icon = roomButton:FindFirstChild("Icon")
	if icon and icon:IsA("ImageLabel") then
		UI.setIcon(icon, if inRoom then "Arena" else "Admin")
	end
	resetDummiesButton.Visible = inRoom
	hitLog.Visible = inRoom and admin
end

function AdminPanel.Toggle(want: boolean?)
	if player:GetAttribute("KD_Admin") ~= true then
		return
	end
	local was = open
	open = if want == nil then not open else want
	panel.Visible = open
	State.SetMouseFree(open)
	if open ~= was then
		Sfx.Play(if open then "Open" else "Close")
	end
	if not open then
		dragging = nil
		flush()
	end
end

function AdminPanel.Start()
	build()
	local function refreshAdmin()
		local admin = player:GetAttribute("KD_Admin") == true
		if not admin and open then
			AdminPanel.Toggle(false)
		end
		refreshRoom()
	end
	player:GetAttributeChangedSignal("KD_Admin"):Connect(refreshAdmin)
	player:GetAttributeChangedSignal("InAdminRoom"):Connect(refreshRoom)
	refreshAdmin()
	Remotes.Event("HitConfirm").OnClientEvent:Connect(function(_victim: unknown, damage: unknown, partName: unknown, _pos: unknown, speed: unknown, push: unknown)
		if type(damage) == "number" and type(partName) == "string" then
			logHit(damage, partName, if type(speed) == "number" then speed else nil, if type(push) == "number" then push else nil)
		end
	end)

	-- values change here (your sliders) or arrive from the server (another admin, or the echo)
	Tuning.Changed:Connect(function(id: string, value: number)
		local row = rows[id]
		if row then
			row.show(value)
		end
		refreshCopy()
		refreshTabs()
	end)

	UserInputService.InputBegan:Connect(function(input: InputObject)
		if input.KeyCode == Enum.KeyCode.F2 then
			AdminPanel.Toggle()
		end
	end)
	UserInputService.InputChanged:Connect(function(input: InputObject)
		local row = dragging
		local t = input.UserInputType
		if row and (t == Enum.UserInputType.MouseMovement or t == Enum.UserInputType.Touch) then
			change(row.knob, row.fromX(input.Position.X))
		end
	end)
	UserInputService.InputEnded:Connect(function(input: InputObject)
		local t = input.UserInputType
		if dragging and (t == Enum.UserInputType.MouseButton1 or t == Enum.UserInputType.Touch) then
			dragging = nil
			flush()
		end
	end)
	-- while dragging, send the latest values a few times a second
	RunService.Heartbeat:Connect(function()
		if next(queued) and os.clock() - lastSend >= SEND_INTERVAL then
			flush()
		end
	end)
end

return AdminPanel

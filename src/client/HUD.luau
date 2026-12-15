--!strict
-- In-fight HUD, in the cartoon look (client/UI): a rail of icon buttons centred on the left edge
-- (Menu, Moves, Daily (a red "!" while today's reward waits), Controls, and Admin for admins), each with its key on
-- the device in use (client/Device); a controls panel listing that device's controls (H or the
-- Controls button hides it); kill feed; your level and XP bar with the time left on this map (top
-- right); the map vote that pops up for the last seconds of every map cycle (play never stops: no
-- scores, no winners; a controller's Select reaches it); points popups for every enemy you down
-- ("KNOCKED OUT name", "+20 Knock out", "3x KILLSTREAK", "+1 Move spin"); level-up popups; the
-- spins a life's killstreak earned when it ends; the knockdown / get-up prompt; a body-silhouette injury icon (each part coloured
-- by how hurt it is: shared/Injury.luau); the four-move hotbar with each slot's key; and effects.
-- Punches throw up their dust in client/Dust; here only slams into walls or floors (and falls)
-- throw up dust and debris, and breaking props splinter. Health is never shown, and hits pop up
-- no numbers (a killing blow kills you wherever it lands). The HUD scales to fit the screen
-- (UI.autoScale); on a touch screen the rail shrinks to icons and stays above the thumbstick, and
-- the controls panel starts shut and opens at the top centre, out of the way of the touch buttons.

local Debris = game:GetService("Debris")
local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local HitMath = require(Shared.HitMath)
local Icons = require(Shared.Icons)
local Injury = require(Shared.Injury)
local MovePool = require(Shared.MovePool)
local Remotes = require(Shared.Remotes)
local Styles = require(Shared.Styles)

local Device = require(script.Parent.Device)
local FighterController = require(script.Parent.FighterController)
local IconRenderer = require(script.Parent.IconRenderer)
local InputController = require(script.Parent.InputController)
local Sfx = require(script.Parent.Sfx)
local State = require(script.Parent.State)
local UI = require(script.Parent.UI)

local HUD = {}

local player = Players.LocalPlayer
local T = UI.Theme

HUD.OnMenu = function() end
HUD.OnMoves = function() end
HUD.OnAdmin = function() end -- opens the admin menu (client/AdminPanel)
HUD.OnDaily = function() end -- opens the daily reward (client/DailyReward)
HUD.SetDailyBadge = function(_on: boolean) end -- (set once the rail is built)

local gui: ScreenGui
local toastHolder: Frame
local helpPanel: Frame? = nil
local flashFrame: Frame? = nil
local toasts: { GuiObject } = {}
local toastOrder = 0

local SPIN_COLOR = Color3.fromRGB(120, 200, 255)
local STREAK_COLOR = Color3.fromRGB(255, 130, 70)

local voteFocus: (() -> boolean)? = nil

-- A controller's Select while the map vote is up puts the selection on the vote (A votes, B backs
-- out) and returns true; false when there's no vote or the selection is on it already.
function HUD.FocusVote(): boolean
	local focus = voteFocus
	return focus ~= nil and focus()
end

function HUD.ToggleHelp()
	if helpPanel then
		helpPanel.Visible = not helpPanel.Visible
	end
end

function HUD.Flash(strength: number)
	local f = flashFrame
	if not f then
		return
	end
	f.BackgroundTransparency = 1 - math.clamp(strength, 0, 0.9)
	TweenService:Create(f, TweenInfo.new(0.45, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { BackgroundTransparency = 1 }):Play()
end

-- A line on a banner under the top of the screen; it fades after a few seconds, and there are
-- never more than five.
local TOAST_SIZE = 17
local TOAST_WIDTH = 640 -- px: longer lines wrap
function HUD.Toast(text: string, color: Color3?)
	if not toastHolder then
		return
	end
	Sfx.Play(if color == T.Bad then "Error" else "Toast")
	local oneLine = UI.textSize(text, TOAST_SIZE, T.Title)
	local wrapAt = TOAST_WIDTH - 2 * UI.plateEnds(34) - 12
	local bounds = if oneLine.X > wrapAt then UI.textSize(text, TOAST_SIZE, T.Title, wrapAt) else oneLine
	local h = math.max(34, math.ceil(bounds.Y) + 14)
	toastOrder += 1
	-- good news on a green plate, bad on a red one (white lettering); any other colour is the
	-- lettering's, on the usual banner
	local kind = if color == T.Good then "Go" elseif color == T.Bad then "Bad" else nil
	local plate = UI.plate(text, {
		Size = UDim2.fromOffset(math.max(160, math.ceil(bounds.X) + 2 * UI.plateEnds(h) + 12), h),
		TextSize = TOAST_SIZE,
		TextWrapped = true,
		TextTruncate = Enum.TextTruncate.None,
		TextColor3 = if kind then T.Text else color or T.Text,
		LayoutOrder = toastOrder,
		Parent = toastHolder,
	}, kind)
	table.insert(toasts, plate)
	task.delay(3.5, function()
		if plate.Parent then
			UI.fadeOut(plate, 0.4)
			task.wait(0.4)
		end
		local i = table.find(toasts, plate)
		if i then
			table.remove(toasts, i)
		end
		plate:Destroy()
	end)
	while #toasts > 5 do
		local old = table.remove(toasts, 1)
		if old then
			old:Destroy()
		end
	end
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

-- Half Punch hit debris: little red squares fly out of every hit and stay on the floor for a
-- while (client-side only, capped).
local CHIP_LIFE = 20
local CHIP_MAX = 160
local chipFolder: Folder? = nil
local chips: { BasePart } = {}
local chipRng = Random.new()

local function chipBurst(pos: Vector3, count: number, speed: number)
	local folder = chipFolder
	if not folder then
		local f = Instance.new("Folder")
		f.Name = "KD_Chips"
		f.Parent = Workspace
		chipFolder = f
		folder = f
	end
	for _ = 1, count do
		local size = chipRng:NextNumber(0.22, 0.42)
		local c = Instance.new("Part")
		c.Name = "Chip"
		c.Size = Vector3.new(size, 0.1, size)
		c.Color = Color3.fromRGB(chipRng:NextInteger(150, 205), 18, 22)
		c.Material = Enum.Material.SmoothPlastic
		c.CanQuery = false
		c.CanTouch = false
		c.CastShadow = false
		c.CollisionGroup = "KD_Chip"
		c.CFrame = CFrame.new(pos) * CFrame.Angles(chipRng:NextNumber(0, 6.3), chipRng:NextNumber(0, 6.3), 0)
		local dir = chipRng:NextUnitVector()
		c.AssemblyLinearVelocity = Vector3.new(dir.X, math.abs(dir.Y) + 0.4, dir.Z) * speed * chipRng:NextNumber(0.5, 1)
		c.AssemblyAngularVelocity = chipRng:NextUnitVector() * 12
		c.Parent = folder
		table.insert(chips, c)
		-- settle, then freeze (no physics cost while it lies there), then fade out
		task.delay(2.5, function()
			if c.Parent then
				c.Anchored = true
			end
		end)
		task.delay(CHIP_LIFE, function()
			if c.Parent then
				TweenService:Create(c, TweenInfo.new(1), { Transparency = 1 }):Play()
				Debris:AddItem(c, 1.1)
			end
		end)
	end
	while #chips > CHIP_MAX do
		local old = table.remove(chips, 1)
		if old then
			old:Destroy()
		end
	end
	for i = #chips, 1, -1 do
		if not chips[i].Parent then
			table.remove(chips, i)
		end
	end
end

-- Splinters from a prop that breaks: planks of its colour fly out, tumble and lie a while
-- (client-side only, like the chips).
local SPLINTER_LIFE = 8
local function splinterBurst(pos: Vector3, color: Color3, size: number)
	local folder = chipFolder
	if not folder then
		local f = Instance.new("Folder")
		f.Name = "KD_Chips"
		f.Parent = Workspace
		chipFolder = f
		folder = f
	end
	local count = math.clamp(math.floor(size * 2.2), 6, 16)
	for _ = 1, count do
		local c = Instance.new("Part")
		c.Name = "Splinter"
		c.Size = Vector3.new(chipRng:NextNumber(0.2, 0.45), chipRng:NextNumber(0.15, 0.3), chipRng:NextNumber(0.8, 2.2))
		c.Color = color:Lerp(Color3.new(0, 0, 0), chipRng:NextNumber(0, 0.3))
		c.Material = Enum.Material.Wood
		c.CanQuery = false
		c.CanTouch = false
		c.CastShadow = false
		c.CollisionGroup = "KD_Chip"
		c.CFrame = CFrame.new(pos + chipRng:NextUnitVector() * size * 0.15) * CFrame.Angles(chipRng:NextNumber(0, 6.3), chipRng:NextNumber(0, 6.3), 0)
		local dir = chipRng:NextUnitVector()
		c.AssemblyLinearVelocity = Vector3.new(dir.X, math.abs(dir.Y) + 0.5, dir.Z) * chipRng:NextNumber(10, 24)
		c.AssemblyAngularVelocity = chipRng:NextUnitVector() * 14
		c.Parent = folder
		table.insert(chips, c)
		task.delay(SPLINTER_LIFE, function()
			if c.Parent then
				TweenService:Create(c, TweenInfo.new(1), { Transparency = 1 }):Play()
				Debris:AddItem(c, 1.1)
			end
		end)
	end
	while #chips > CHIP_MAX do
		local old = table.remove(chips, 1)
		if old then
			old:Destroy()
		end
	end
end

-- A pane of glass smashed (server/WindowService): shards burst out of it the way the body went
-- through, spin and rain down (client-side only, like the chips).
local SHARD_LIFE = 5
local function shatterBurst(pane: CFrame, size: Vector3, velocity: Vector3, color: Color3)
	local folder = chipFolder
	if not folder then
		local f = Instance.new("Folder")
		f.Name = "KD_Chips"
		f.Parent = Workspace
		chipFolder = f
		folder = f
	end
	local count = math.clamp(math.floor(size.X * size.Y / 4), 12, 34)
	local push = if velocity.Magnitude > 1 then velocity else pane.LookVector * 20
	for _ = 1, count do
		local c = Instance.new("Part")
		c.Name = "Shard"
		local s = chipRng:NextNumber(0.5, 1.6)
		c.Size = Vector3.new(s, s * chipRng:NextNumber(0.6, 1.6), 0.08)
		c.Color = color:Lerp(Color3.new(1, 1, 1), chipRng:NextNumber(0, 0.35))
		c.Material = Enum.Material.Glass
		c.Transparency = 0.35
		c.Reflectance = 0.2
		c.CanQuery = false
		c.CanTouch = false
		c.CastShadow = false
		c.CollisionGroup = "KD_Chip"
		local at = pane * CFrame.new(chipRng:NextNumber(-0.5, 0.5) * size.X, chipRng:NextNumber(-0.5, 0.5) * size.Y, 0)
		c.CFrame = at * CFrame.Angles(chipRng:NextNumber(-0.6, 0.6), chipRng:NextNumber(-0.6, 0.6), chipRng:NextNumber(0, 6.3))
		c.AssemblyLinearVelocity = push * chipRng:NextNumber(0.25, 0.75) + chipRng:NextUnitVector() * 6
		c.AssemblyAngularVelocity = chipRng:NextUnitVector() * 12
		c.Parent = folder
		table.insert(chips, c)
		task.delay(SHARD_LIFE, function()
			if c.Parent then
				TweenService:Create(c, TweenInfo.new(1), { Transparency = 1 }):Play()
				Debris:AddItem(c, 1.1)
			end
		end)
	end
	while #chips > CHIP_MAX do
		local old = table.remove(chips, 1)
		if old then
			old:Destroy()
		end
	end
end

-- Body-silhouette injury icon (bottom-left): each part coloured by how hurt it is, the part you
-- were hit on flashes.
type Silhouette = { frame: Frame, parts: { [string]: Frame } }
local silhouette: Silhouette? = nil

type SilPart = { region: string, x: number, y: number, w: number, h: number }
local SIL_PARTS: { SilPart } = {
	-- (pixels in a 44 x 66 box)
	{ region = "Head", x = 15, y = 0, w = 14, h = 13 },
	{ region = "Torso", x = 11, y = 14, w = 22, h = 22 },
	{ region = "LeftArm", x = 0, y = 14, w = 10, h = 22 },
	{ region = "RightArm", x = 34, y = 14, w = 10, h = 22 },
	{ region = "LeftLeg", x = 11, y = 37, w = 10, h = 29 },
	{ region = "RightLeg", x = 23, y = 37, w = 10, h = 29 },
}

-- unhurt green, through amber, to red as hurt as it gets
local function injuryColor(level: number): Color3
	if level <= 0.5 then
		return T.Good:Lerp(T.Accent2, level * 2)
	end
	return T.Accent2:Lerp(T.Bad, math.min(1, (level - 0.5) * 2))
end

local function flashSilhouette(pos: Vector3)
	local sil = silhouette
	local char = player.Character
	if not sil or not char then
		return
	end
	local best, bestDist = nil :: BasePart?, 2.5
	for _, c in char:GetChildren() do
		if c:IsA("BasePart") and c.Name ~= "HumanoidRootPart" then
			local d = (c.Position - pos).Magnitude
			if d < bestDist then
				best, bestDist = c, d
			end
		end
	end
	if not best then
		return
	end
	local region = Injury.Region(best.Name)
	local f = region and sil.parts[region]
	if f then
		f.BackgroundColor3 = Color3.new(1, 1, 1)
		f:SetAttribute("FlashUntil", os.clock() + 0.25)
	end
end

-- Left rail -------------------------------------------------------------------------------
-- Square purple tiles down the middle of the left edge, each an icon over a short name with its
-- key for the device in use. On a touch screen they're icons only and smaller, and the rail ends
-- above the thumbstick, which has the bottom left of the screen.

local RAIL_SIZE = 76 -- px, a button (client/Menu, Tutorial and AdminPanel keep clear of it)
local RAIL_TOUCH = 52 -- px, a button on a touch screen
local RAIL_GAP = 8
local RAIL_X = 10 -- px from the left edge
local FEED_WIDTH = 320 -- px, a kill feed row
local FEED_TEXT = 13
local TOUCH_FLOOR = 0.58 -- of the screen's height: on a touch screen the rail ends above this

type RailButton = { button: TextButton, icon: ImageLabel, name: TextLabel, key: TextLabel, action: string }

-- `action` names the key hint (Device.Label); "" for none.
local function railButton(parent: Instance, icon: string, name: string, action: string, order: number, onClick: () -> ()): RailButton
	local b = UI.button("", { Name = `Rail{icon}`, Size = UDim2.fromOffset(RAIL_SIZE, RAIL_SIZE), LayoutOrder = order, Role = "Tile", Parent = parent }, onClick)
	local img = UI.icon(icon, { Parent = b })
	local label = UI.label(name, {
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -3),
		Size = UDim2.new(1, -6, 0, 26),
		TextXAlignment = Enum.TextXAlignment.Center,
		Font = T.Title,
		TextSize = 14,
		TextWrapped = true,
		LineHeight = 0.85,
		TextStrokeColor3 = T.Ink,
		TextStrokeTransparency = 0.35,
		Parent = b,
	})
	local key = UI.keycap("", {
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, 5, 0, -5),
		Size = UDim2.fromOffset(22, 19),
		TextSize = 13,
		ZIndex = 3,
		Visible = false,
		Parent = b,
	})
	return { button = b, icon = img, name = label, key = key, action = action }
end

-- Size and place the rail for the device in use, and show each button's key on it.
local function layRail(rail: Frame, buttons: { RailButton })
	local kind = Device.Kind()
	local touch = kind == "Touch"
	local size = if touch then RAIL_TOUCH else RAIL_SIZE
	local shown = 0
	for _, rb in buttons do
		rb.button.Size = UDim2.fromOffset(size, size)
		rb.name.Visible = not touch
		if touch then
			rb.icon.AnchorPoint = Vector2.new(0.5, 0.5)
			rb.icon.Position = UDim2.fromScale(0.5, 0.5)
			rb.icon.Size = UDim2.fromOffset(36, 36)
		else
			rb.icon.AnchorPoint = Vector2.new(0.5, 0)
			rb.icon.Position = UDim2.new(0.5, 0, 0, 6)
			rb.icon.Size = UDim2.fromOffset(42, 42)
		end
		local key = if touch or rb.action == "" then "" else Device.Label(rb.action, kind)
		rb.key.Text = key
		rb.key.Visible = key ~= ""
		if rb.button.Visible then
			shown += 1
		end
	end
	local h = shown * size + math.max(0, shown - 1) * RAIL_GAP
	rail.Size = UDim2.fromOffset(size, h)
	rail.Position = if touch then UDim2.new(0, RAIL_X, TOUCH_FLOOR, -h / 2) else UDim2.new(0, RAIL_X, 0.5, 0)
end

local function buildRail()
	local rail = UI.new("Frame", {
		Name = "Rail",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0, RAIL_X, 0.5, 0),
		Parent = gui,
	}, { UI.list(Enum.FillDirection.Vertical, RAIL_GAP, Enum.HorizontalAlignment.Left) :: Instance })
	local menu = railButton(rail, "Menu", "Menu", "Menu", 1, function()
		HUD.OnMenu()
	end)
	local moves = railButton(rail, "Moves", "Moves", "", 2, function()
		HUD.OnMoves()
	end)
	local daily = railButton(rail, "Daily", "Daily", "", 3, function()
		HUD.OnDaily()
	end)
	-- a red "!" on its corner while today's reward is waiting
	local badge = UI.new("Frame", {
		Name = "Badge",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromOffset(4, 4),
		Size = UDim2.fromOffset(24, 24),
		BackgroundColor3 = T.Bad,
		BorderSizePixel = 0,
		ZIndex = 4,
		Visible = false,
		Parent = daily.button,
	}, {
		UI.new("UICorner", { CornerRadius = UDim.new(1, 0) }) :: Instance,
		UI.new("UIStroke", { Color = T.Ink, Thickness = 2 }) :: Instance,
	})
	UI.outline(UI.label("!", {
		Size = UDim2.fromScale(1, 1),
		TextXAlignment = Enum.TextXAlignment.Center,
		Font = T.Title,
		TextSize = 17,
		ZIndex = 5,
		Parent = badge,
	}), 2)
	local pulse = UI.new("UIScale", { Parent = badge })
	TweenService:Create(pulse, TweenInfo.new(0.6, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true), { Scale = 1.2 }):Play()
	HUD.SetDailyBadge = function(on: boolean)
		badge.Visible = on
	end
	local controls = railButton(rail, "Controls", "Controls", "Help", 4, HUD.ToggleHelp)
	-- admins: the admin menu (test room with dummies, physics tuning)
	local admin = railButton(rail, "Admin", "Admin", "Admin", 5, function()
		HUD.OnAdmin()
	end)
	local buttons = { menu, moves, daily, controls, admin }
	local function refreshAdmin()
		admin.button.Visible = player:GetAttribute("KD_Admin") == true
		layRail(rail, buttons)
	end
	player:GetAttributeChangedSignal("KD_Admin"):Connect(refreshAdmin)
	Device.Changed:Connect(function()
		layRail(rail, buttons)
	end)
	refreshAdmin()
end

-- Controls panel --------------------------------------------------------------------------
-- The controls for the device in use (client/Device), rebuilt when it changes. Right of centre;
-- on a touch screen at the top centre, clear of the touch buttons down the right (on a phone the
-- panel is taller than the room above them). Shut until the rail's Controls button (or H) opens
-- it, on every device.

local HELP_WIDTH = 340
local HELP_PAD_X = 22 -- px inside the window's border
local HELP_PAD_Y = 18

local function buildHelp()
	local help = UI.new("Frame", {
		Name = "Controls",
		BackgroundColor3 = T.Panel,
		BorderSizePixel = 0,
		Size = UDim2.fromOffset(HELP_WIDTH, 120),
		Visible = false,
		Parent = gui,
	})
	helpPanel = help
	local img = UI.steelFrame(help, "Panel", 0.7)
	if img then
		img.ImageTransparency = 0.08 -- (a hint of the fight behind it)
	end
	local body = UI.new("Frame", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(HELP_PAD_X, HELP_PAD_Y),
		Size = UDim2.new(1, -2 * HELP_PAD_X, 0, 80),
		Parent = help,
	})
	local list = UI.list(Enum.FillDirection.Vertical, 3)
	list.Parent = body
	local title = UI.label("KNUCKLEDUST", { Font = T.Fancy, TextSize = 16, Size = UDim2.new(1, 0, 0, 22), LayoutOrder = 0, Parent = body })
	UI.goldText(title)
	UI.label("bare-knuckle fighting  ·  controls", { TextSize = 12, TextColor3 = T.OnPanelSub, Size = UDim2.new(1, 0, 0, 14), LayoutOrder = 1, Parent = body })
	UI.new("Frame", { BackgroundColor3 = T.GoldDark, BorderSizePixel = 0, Size = UDim2.new(1, 0, 0, 2), LayoutOrder = 2, Parent = body })
	local rows = UI.new("Frame", {
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, 10),
		AutomaticSize = Enum.AutomaticSize.Y,
		LayoutOrder = 3,
		Parent = body,
	}, { UI.list(Enum.FillDirection.Vertical, 2) :: Instance })
	-- The panel is as tall as its lines. (Sized by hand, not AutomaticSize: the frame reaches
	-- past the panel's edges and mustn't count. Absolute sizes include the screen's scale, hence
	-- the ratio.)
	local function resize()
		local ratio = body.AbsoluteSize.X / (HELP_WIDTH - 2 * HELP_PAD_X)
		if ratio <= 0 then
			return
		end
		local h = math.ceil(list.AbsoluteContentSize.Y / ratio)
		body.Size = UDim2.new(1, -2 * HELP_PAD_X, 0, h)
		help.Size = UDim2.fromOffset(HELP_WIDTH, h + 2 * HELP_PAD_Y)
	end
	list:GetPropertyChangedSignal("AbsoluteContentSize"):Connect(resize)
	local shown: string? = nil
	local function refresh()
		local kind = Device.Kind()
		if kind == shown then
			return
		end
		shown = kind
		UI.clear(rows, true)
		for i, line in Device.Help(kind) do
			UI.label(line, {
				TextSize = 13,
				TextColor3 = T.OnPanel,
				TextWrapped = true,
				Size = UDim2.new(1, 0, 0, 0),
				AutomaticSize = Enum.AutomaticSize.Y,
				LayoutOrder = i,
				Parent = rows,
			})
		end
		if kind == "Touch" then
			help.AnchorPoint = Vector2.new(0.5, 0)
			help.Position = UDim2.new(0.5, 0, 0, 8)
		else
			help.AnchorPoint = Vector2.new(1, 0.5)
			help.Position = UDim2.new(1, -14, 0.55, 0)
		end
		resize()
	end
	refresh()
	Device.Changed:Connect(refresh)
end

-- Level, XP and map time ------------------------------------------------------------------
-- Top right, in the top bar's strip above the player list: the level on a round gauge,
-- the XP bar, and the time left on this map before it changes.

local function buildCorner()
	local topGui = UI.new("ScreenGui", {
		Name = "KD_TopRight",
		ResetOnSpawn = false,
		IgnoreGuiInset = true,
		DisplayOrder = 2,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		Parent = player:WaitForChild("PlayerGui"),
	})
	UI.autoScale(topGui)
	local corner = UI.new("Frame", {
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -14, 0, 6),
		Size = UDim2.fromOffset(270, 56),
		BackgroundColor3 = T.Panel,
		BorderSizePixel = 0,
		Parent = topGui,
	})
	UI.steelFrame(corner, "Panel")
	local gauge = UI.new("Frame", {
		BackgroundColor3 = T.Panel2,
		Position = UDim2.fromOffset(4, 4),
		Size = UDim2.fromOffset(48, 48),
		ZIndex = 2,
		Parent = corner,
	}, { UI.corner(24) :: Instance })
	UI.steelFrame(gauge, "Round")
	UI.label("LV", {
		Position = UDim2.fromOffset(0, 9),
		Size = UDim2.new(1, 0, 0, 9),
		TextSize = 8,
		Font = T.Bold,
		TextColor3 = T.Sub,
		TextXAlignment = Enum.TextXAlignment.Center,
		ZIndex = 3,
		Parent = gauge,
	})
	local lvBadge = UI.label("1", {
		Position = UDim2.fromOffset(0, 15),
		Size = UDim2.new(1, 0, 0, 22),
		TextXAlignment = Enum.TextXAlignment.Center,
		Font = T.Title,
		TextSize = 20,
		TextColor3 = T.Accent2,
		TextStrokeColor3 = T.Ink,
		TextStrokeTransparency = 0.3,
		ZIndex = 3,
		Parent = gauge,
	})
	local xpBack, xpFill = UI.track({ Position = UDim2.fromOffset(60, 11), Size = UDim2.new(1, -72, 0, 15), Parent = corner })
	local xpText = UI.label("", {
		Size = UDim2.fromScale(1, 1),
		TextXAlignment = Enum.TextXAlignment.Center,
		TextSize = 10,
		Font = T.Bold,
		TextStrokeColor3 = T.Ink,
		TextStrokeTransparency = 0.3,
		ZIndex = 3,
		Parent = xpBack,
	})
	local mapText = UI.label("", {
		Position = UDim2.fromOffset(60, 29),
		Size = UDim2.new(1, -72, 0, 18),
		TextSize = 15,
		Font = T.Title,
		TextStrokeColor3 = T.Ink,
		TextStrokeTransparency = 0.5,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Parent = corner,
	})
	local function refreshLevel()
		local p = State.Profile
		if not p then
			return
		end
		lvBadge.Text = tostring(p.level or 1)
		local need = math.max(1, p.xpNeeded or 1)
		TweenService:Create(xpFill, TweenInfo.new(0.4, Enum.EasingStyle.Quad), { Size = UDim2.fromScale(math.clamp((p.xp or 0) / need, 0, 1), 1) }):Play()
		xpText.Text = `{p.xp or 0} / {need} XP`
	end
	State.ProfileChanged:Connect(refreshLevel)
	refreshLevel()
	local mapEndsAt, mapName = 0, ""
	State.RoundChanged:Connect(function(s)
		mapEndsAt = if type(s.voteEndsAt) == "number" then s.voteEndsAt else 0
		mapName = if type(s.mapDisplay) == "string" then s.mapDisplay else ""
	end)
	RunService.Heartbeat:Connect(function()
		if player:GetAttribute("InTraining") == true then
			mapText.Text = if player:GetAttribute("InTutorial") == true then "Tutorial" else "Training"
			mapText.TextColor3 = T.Text
			return
		end
		local left = math.max(0, mapEndsAt - Workspace:GetServerTimeNow())
		mapText.Text = if mapEndsAt > 0 then `⏱ {UI.fmtTime(left)}  ·  {mapName}` else mapName
		mapText.TextColor3 = if mapEndsAt > 0 and left <= 30 then T.Bad else T.Text
	end)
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
	UI.autoScale(gui)

	-- bottom-left: the body silhouette, on a dark navy well, nothing else
	local silBack = UI.new("Frame", {
		BackgroundColor3 = T.Bg,
		BorderSizePixel = 0,
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, RAIL_X, 1, -12),
		Size = UDim2.fromOffset(62, 84),
		Parent = gui,
	})
	local silImg = UI.steelFrame(silBack, "Inset")
	if silImg then
		silImg.ImageTransparency = 0.2
	end
	local silFrame = UI.new("Frame", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(9, 9),
		Size = UDim2.fromOffset(44, 66),
		Parent = silBack,
	})
	local silParts: { [string]: Frame } = {}
	for _, sp in SIL_PARTS do
		silParts[sp.region] = UI.new("Frame", {
			BackgroundColor3 = T.Good,
			BackgroundTransparency = 0.15,
			BorderSizePixel = 0,
			Position = UDim2.fromOffset(sp.x, sp.y),
			Size = UDim2.fromOffset(sp.w, sp.h),
			Parent = silFrame,
		}, { UI.corner(2) :: Instance, UI.stroke(Color3.new(0, 0, 0), 1, 0.4) })
	end
	silhouette = { frame = silFrame, parts = silParts }

	buildRail()

	-- top right, under the level chip: kill feed (clear of the map vote, which takes the top
	-- middle: a four-map vote is 588 px wide, so it ends 346 px from either edge at 1280 px)
	local feed = UI.new("Frame", {
		Name = "Feed",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(1, 0),
		Size = UDim2.fromOffset(FEED_WIDTH, 260),
		Parent = gui,
	}, { UI.list(Enum.FillDirection.Vertical, 4, Enum.HorizontalAlignment.Right) :: Instance })
	UI.onScale(function(s)
		feed.Position = UDim2.new(1, -14, 0, math.floor(70 * s + 0.5))
	end)

	buildHelp()

	-- build number (servers keep running the version they started with)
	UI.label(`build {Config.BuildNumber}`, {
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(1, -24, 1, -6),
		Size = UDim2.fromOffset(120, 16),
		TextSize = 13,
		TextColor3 = T.Sub,
		TextTransparency = 0.35,
		TextXAlignment = Enum.TextXAlignment.Right,
		Parent = gui,
	})

	buildCorner()

	-- white flash (knockdowns): a screen of its own, unscaled, so it covers every edge
	local flashGui = UI.new("ScreenGui", {
		Name = "KD_Flash",
		ResetOnSpawn = false,
		IgnoreGuiInset = true,
		DisplayOrder = 1,
		Parent = player:WaitForChild("PlayerGui"),
	})
	flashFrame = UI.new("Frame", {
		BackgroundColor3 = Color3.new(1, 1, 1),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Size = UDim2.fromScale(1, 1),
		Active = false,
		Parent = flashGui,
	})

	-- centre prompts and toasts
	local prompt = UI.label("", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(0.5, 0, 0.62, 0),
		Size = UDim2.fromOffset(560, 40),
		TextXAlignment = Enum.TextXAlignment.Center,
		Font = T.Title,
		TextSize = 28,
		TextColor3 = T.Accent2,
		TextStrokeColor3 = T.Ink,
		TextStrokeTransparency = 0.25,
		Parent = gui,
	})
	-- knocked out / dead: a title over the (darkening) screen, with the respawn countdown below
	local outTitle = UI.label("", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(0.5, 0, 0.42, 0),
		Size = UDim2.fromOffset(640, 70),
		TextXAlignment = Enum.TextXAlignment.Center,
		Font = T.Fancy,
		TextSize = 46,
		TextColor3 = T.Bad,
		TextStrokeColor3 = T.Ink,
		TextStrokeTransparency = 0.15,
		Visible = false,
		Parent = gui,
	})
	local riseBack, riseFill = UI.track({
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0.62, 24),
		Size = UDim2.fromOffset(220, 12),
		Visible = false,
		Parent = gui,
	})
	local holder = UI.new("Frame", {
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0),
		Size = UDim2.fromOffset(800, 200),
		Parent = gui,
	}, { UI.list(Enum.FillDirection.Vertical, 4, Enum.HorizontalAlignment.Center) :: Instance })
	toastHolder = holder
	-- (just under the map vote, 148 design px down: scaled by hand, see UI.onScale)
	UI.onScale(function(s)
		holder.Position = UDim2.new(0.5, 0, 0, math.floor(148 * s + 0.5))
	end)

	-- crosshair
	UI.new("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(6, 6),
		BackgroundColor3 = T.Text,
		BackgroundTransparency = 0.3,
		BorderSizePixel = 0,
		Parent = gui,
	}, { UI.corner(3) :: Instance })

	-- bottom centre: the hotbar, a card per move slot with its pose icon on a sunburst
	-- and its key for the device in use (tap them on touch screens)
	local SLOT = Vector2.new(108, 134) -- px, a slot
	local WELL = 90 -- px, the icon's well
	local slotBar = UI.new("Frame", {
		Name = "Hotbar",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -12),
		Size = UDim2.fromOffset(4 * SLOT.X + 3 * 8, SLOT.Y),
		Parent = gui,
	}, { UI.list(Enum.FillDirection.Horizontal, 8, Enum.HorizontalAlignment.Center) :: Instance })
	-- (smaller on a touch screen, out of the way of the touch buttons in the bottom right; it
	-- shrinks round its bottom centre)
	local slotScale = UI.new("UIScale", { Parent = slotBar })
	local function fitSlots()
		slotScale.Scale = if Device.Kind() == "Touch" then 0.78 else 1
	end
	fitSlots()
	Device.Changed:Connect(fitSlots)
	type SlotUI = {
		btn: TextButton,
		well: Frame,
		icon: ViewportFrame,
		name: TextLabel,
		key: TextLabel,
		cd: Frame,
		cdText: TextLabel,
		moveId: string?,
		dyed: Color3?, -- the rarity colour the card wears (nil: an empty slot's slate card)
	}
	local slotUis: { SlotUI } = {}
	for i = 1, #Styles.SlotKeys do
		local btn: TextButton = UI.new("TextButton", {
			Name = `Slot{i}`,
			Text = "",
			AutoButtonColor = false,
			BackgroundColor3 = T.Panel2,
			BorderSizePixel = 0,
			Size = UDim2.fromOffset(SLOT.X, SLOT.Y),
			LayoutOrder = i,
			Parent = slotBar,
		})
		UI.steelFrame(btn, "Button")
		local well = UI.new("Frame", {
			Name = "Well",
			BackgroundColor3 = T.Bg,
			BorderSizePixel = 0,
			Position = UDim2.fromOffset(9, 9),
			Size = UDim2.fromOffset(WELL, WELL),
			Parent = btn,
		})
		UI.steelFrame(well, "Inset")
		local icon = IconRenderer.Create(nil, {
			Size = UDim2.new(1, -6, 1, -6),
			Position = UDim2.fromOffset(3, 3),
			BackgroundTransparency = 1,
			Parent = well,
		})
		local key = UI.keycap(Styles.SlotKeys[i], { Position = UDim2.fromOffset(3, 3), Size = UDim2.fromOffset(26, 23), TextSize = 15, ZIndex = 4, Parent = btn })
		local name = UI.label("-", {
			Size = UDim2.new(1, -10, 0, 22),
			Position = UDim2.fromOffset(5, 9 + WELL + 5),
			TextSize = 16,
			Font = T.Title,
			TextXAlignment = Enum.TextXAlignment.Center,
			TextTruncate = Enum.TextTruncate.AtEnd,
			Parent = btn,
		})
		UI.outline(name, 2)
		local cd = UI.new("Frame", {
			BackgroundColor3 = Color3.new(0, 0, 0),
			BackgroundTransparency = 0.35,
			BorderSizePixel = 0,
			AnchorPoint = Vector2.new(0, 1),
			Position = UDim2.new(0, 3, 1, -3),
			Size = UDim2.new(1, -6, 0, 0),
			ZIndex = 3,
			Parent = well,
		})
		local cdText = UI.label("", {
			Size = UDim2.fromScale(1, 1),
			TextXAlignment = Enum.TextXAlignment.Center,
			Font = T.Title,
			TextSize = 30,
			TextStrokeColor3 = T.Ink,
			TextStrokeTransparency = 0.3,
			ZIndex = 5,
			Parent = well,
		})
		btn.Activated:Connect(function()
			InputController.Use(`Slot{i}`) -- (held and knocked down, a tap mashes free like any attack)
		end)
		slotUis[i] = { btn = btn, well = well, icon = icon, name = name, key = key, cd = cd, cdText = cdText, moveId = nil, dyed = nil }
	end
	-- each slot's key on the device in use (none on a touch screen: the slots are tapped)
	local function refreshSlotKeys()
		local kind = Device.Kind()
		for i, ui in slotUis do
			local key = if kind == "Keyboard" then Styles.SlotKeys[i] or "" else Device.Label(`Slot{i}`, kind)
			ui.key.Text = key
			ui.key.Visible = key ~= ""
		end
	end
	refreshSlotKeys()
	Device.Changed:Connect(refreshSlotKeys)
	local function refreshHotbar()
		for i, ui in slotUis do
			local move = FighterController.Resolve(`Slot{i}`)
			ui.moveId = move and move.id
			ui.name.Text = if move then move.name else "spin in Moves"
			ui.name.TextColor3 = if move then T.Text else T.Sub
			ui.icon.Visible = move ~= nil
			if move then
				IconRenderer.Set(ui.icon, Icons.For(move))
			end
			-- a move's slot is a card in its rarity's colour, its pose on a sunburst; an empty one
			-- is a plain slate card with a sunken well
			local rarity = move and MovePool.Rarity[move.id :: string]
			local color: Color3? = if move then (rarity and MovePool.RarityColor[rarity] or T.Sub) else nil
			if color ~= ui.dyed then
				ui.dyed = color
				UI.steelFrame(ui.btn, if color then "Rarity" else "Button")
				UI.tint(ui.btn, color)
				UI.steelFrame(ui.well, if color then "Burst" else "Inset", 0.5)
				UI.tint(ui.well, color)
			end
		end
	end
	local nextHotbar = 0
	-- shows only if the character's posable joints weren't found (helps bug reports)
	local rigWarning = UI.label("", {
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, RAIL_X + 72, 1, -14),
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
				ui.cd.Size = UDim2.new(1, -6, 0, math.floor((WELL - 6) * math.clamp(left / total, 0, 1)))
				ui.cdText.Text = string.format("%.1f", left)
			else
				ui.cd.Size = UDim2.new(1, -6, 0, 0)
				ui.cdText.Text = ""
			end
		end
	end)

	-- map vote: pops up for the last seconds of each map cycle (Config.VoteTime); play goes on.
	-- A controller reaches it with Select (Main: HUD.FocusVote), shown by a key hint on the
	-- panel; A votes and hands the buttons back to the fight, B backs out without voting.
	local votePanel = UI.new("Frame", {
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 8),
		Size = UDim2.fromOffset(460, 132),
		BackgroundColor3 = T.Panel,
		BorderSizePixel = 0,
		Visible = false,
		-- (a controller's selection stays on the vote until it votes or backs out)
		SelectionGroup = true,
		SelectionBehaviorUp = Enum.SelectionBehavior.Stop,
		SelectionBehaviorDown = Enum.SelectionBehavior.Stop,
		SelectionBehaviorLeft = Enum.SelectionBehavior.Stop,
		SelectionBehaviorRight = Enum.SelectionBehavior.Stop,
		Parent = gui,
	})
	UI.steelFrame(votePanel, "Panel", 0.85)
	local voteKey = UI.keycap(Device.Label("Menu", "Gamepad"), {
		Position = UDim2.fromOffset(26, 22),
		Size = UDim2.fromOffset(18, 18),
		TextSize = 11,
		Visible = Device.Kind() == "Gamepad",
		Parent = votePanel,
	})
	Device.Changed:Connect(function(kind: string)
		voteKey.Visible = kind == "Gamepad"
	end)
	local voteTitle = UI.label("PICK THE NEXT MAP", {
		Position = UDim2.fromOffset(0, 19),
		Size = UDim2.new(1, 0, 0, 24),
		TextXAlignment = Enum.TextXAlignment.Center,
		Font = T.Fancy,
		TextSize = 16,
		Parent = votePanel,
	})
	UI.goldText(voteTitle)
	local voteRow = UI.new("Frame", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(26, 48),
		Size = UDim2.new(1, -52, 0, 58),
		Parent = votePanel,
	}, { UI.list(Enum.FillDirection.Horizontal, 8, Enum.HorizontalAlignment.Center) :: Instance })
	local myVote: string? = nil
	local voteEndsAt = 0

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

	-- (a controller's selection on the vote: let go of it, so the buttons are the fight's again)
	local function leaveVote()
		local sel = GuiService.SelectedObject
		if sel and sel:IsDescendantOf(votePanel) then
			GuiService.SelectedObject = nil
		end
	end
	-- With a mouse, the cursor is free while the vote is up until you pick a map, so you can click
	-- one without middle mouse (middle mouse takes it back to fight on). Not in the tutorial, whose
	-- lessons need the fists.
	local function voteCursor()
		State.SetVoteFree(
			votePanel.Visible
				and myVote == nil
				and Device.Kind() == "Keyboard"
				and player:GetAttribute("InTutorial") ~= true
		)
	end
	Device.Changed:Connect(voteCursor)
	player:GetAttributeChangedSignal("InTutorial"):Connect(voteCursor)
	State.RoundChanged:Connect(function(s)
		if not s.voting then
			leaveVote()
			votePanel.Visible = false
			myVote = nil
			voteCursor()
			return
		end
		local opening = not votePanel.Visible
		if opening then
			Sfx.Play("Bell") -- (the vote opens)
		end
		votePanel.Visible = true
		voteEndsAt = if type(s.voteEndsAt) == "number" then s.voteEndsAt else 0
		-- (the buttons are drawn again with every vote cast: a controller's selection comes back
		-- to the same map's button)
		local sel = GuiService.SelectedObject
		local was = if sel and sel:IsDescendantOf(voteRow) then sel.Name else nil
		UI.clear(voteRow, true)
		local maps = if type(s.maps) == "table" then s.maps else {}
		-- (four maps: the panel widens so every name fits on its button)
		local inner = math.max(436, #maps * 128 + 8 * (#maps - 1))
		votePanel.Size = UDim2.fromOffset(inner + 52, 132)
		local width = math.floor((inner - 8 * (#maps - 1)) / math.max(1, #maps))
		for i, name in maps do
			local n = s.votes and s.votes[name] or 0
			local label = s.displays and s.displays[name] or name
			local here = name == s.map
			local b = UI.button(`{label}{if here then " (now)" else ""}\n{n} vote{if n == 1 then "" else "s"}`, {
				Name = `Vote{name}`,
				Size = UDim2.fromOffset(width, 56),
				TextSize = 15,
				TextWrapped = true,
				LayoutOrder = i,
				Parent = voteRow,
			})
			if myVote == name then
				UI.accent(b)
			end
			b.Activated:Connect(function()
				myVote = name
				Sfx.Play("Vote")
				Remotes.Event("VoteMap"):FireServer(name)
				for _, other in voteRow:GetChildren() do
					if other:IsA("TextButton") then
						UI.setAccent(other, false)
					end
				end
				UI.accent(b)
				leaveVote()
				voteCursor()
			end)
		end
		local again = if was then voteRow:FindFirstChild(was) else nil
		if again and again:IsA("GuiObject") then
			GuiService.SelectedObject = again
		end
		voteCursor()
		if opening and State.MouseFree and Device.Kind() == "Keyboard" then
			FighterController.Notify("Cursor free: pick a map · middle mouse to keep fighting")
		end
	end)
	-- Select on a controller while the vote is up: the selection goes onto the map you voted for
	-- (or the first). False if there's no vote, or the selection is already on it (Select then
	-- opens the menu as usual).
	voteFocus = function(): boolean
		local sel = GuiService.SelectedObject
		if not votePanel.Visible or (sel and sel:IsDescendantOf(votePanel)) then
			return false
		end
		local want = if myVote then voteRow:FindFirstChild(`Vote{myVote}`) else nil
		if not want then
			for _, b in voteRow:GetChildren() do
				if b:IsA("TextButton") and b.LayoutOrder == 1 then
					want = b
				end
			end
		end
		if want and want:IsA("GuiObject") then
			GuiService.SelectedObject = want
			Sfx.Play("Select")
			return true
		end
		return false
	end
	RunService.Heartbeat:Connect(function()
		if votePanel.Visible then
			local left = math.max(0, voteEndsAt - Workspace:GetServerTimeNow())
			voteTitle.Text = `PICK THE NEXT MAP · {math.ceil(left)}`
		end
	end)

	-- points popups: every enemy you down ("KNOCKED OUT name", "+20 Knock out", "+1 Move spin")
	local popups = UI.new("Frame", {
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0.5, 28), -- (under the crosshair: the toasts have the top)
		Size = UDim2.fromOffset(640, 220),
		Parent = gui,
	}, { UI.list(Enum.FillDirection.Vertical, 2, Enum.HorizontalAlignment.Center) :: Instance })
	local function popLine(parent: Instance, text: string, size: number, color: Color3, order: number, font: Enum.Font): TextLabel
		return UI.label(text, {
			Size = UDim2.new(1, 0, 0, size + 4),
			TextXAlignment = Enum.TextXAlignment.Center,
			Font = font,
			TextSize = size,
			TextColor3 = color,
			TextStrokeTransparency = 0.15,
			TextStrokeColor3 = T.Ink,
			LayoutOrder = order,
			Parent = parent,
		})
	end
	local popupOrder = 0
	Remotes.Event("Points").OnClientEvent:Connect(function(e)
		if type(e) ~= "table" then
			return
		end
		popupOrder += 1
		local box = UI.new("Frame", {
			BackgroundTransparency = 1,
			Size = UDim2.new(1, 0, 0, 10),
			AutomaticSize = Enum.AutomaticSize.Y,
			LayoutOrder = popupOrder,
			Parent = popups,
		}, { UI.list(Enum.FillDirection.Vertical, 0, Enum.HorizontalAlignment.Center) :: Instance })
		local scale = UI.new("UIScale", { Scale = 1.6, Parent = box })
		local labels: { TextLabel } = {}
		local title = tostring(e.title or "KNOCKED OUT")
		local victim = tostring(e.victim or "")
		local titleColor = if title == "KILLED" then T.Bad else T.Accent2
		table.insert(labels, popLine(box, `{title}  {victim}`, 30, titleColor, 0, T.Title))
		local lines = if type(e.lines) == "table" then e.lines else {}
		for i, line in lines do
			if type(line) == "table" then
				table.insert(labels, popLine(box, `+{line.points or 0} {line.text or ""}`, 20, T.Text, i, T.Title))
			end
		end
		local streak = if type(e.streak) == "number" then e.streak else 0
		if streak >= 2 then
			table.insert(labels, popLine(box, `{streak}x KILLSTREAK`, 22, STREAK_COLOR, 98, T.Fancy))
		end
		local spins = if type(e.spins) == "number" then e.spins else 0
		-- the thump of the knockout or the crunch of the kill (heard once even if the body's own,
		-- client/FighterSounds, comes at the same moment), then any Move spin's fanfare
		Sfx.Play(if e.title == "KILLED" then "Kill" else "KnockOut", { volume = 0.8 })
		if spins > 0 then
			table.insert(labels, popLine(box, `+{spins} Move spin{if spins == 1 then "" else "s"}`, 22, SPIN_COLOR, 99, T.Title))
			task.delay(0.45, Sfx.Play, "SpinEarned")
		end
		TweenService:Create(scale, TweenInfo.new(0.25, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Scale = 1 }):Play()
		task.delay(2.6, function()
			for _, l in labels do
				TweenService:Create(l, TweenInfo.new(0.5), { TextTransparency = 1, TextStrokeTransparency = 1 }):Play()
			end
			task.wait(0.5)
			box:Destroy()
		end)
		local boxes = {}
		for _, c in popups:GetChildren() do
			if c:IsA("Frame") then
				table.insert(boxes, c)
			end
		end
		if #boxes > 3 then
			table.sort(boxes, function(a, b)
				return a.LayoutOrder < b.LayoutOrder
			end)
			boxes[1]:Destroy()
		end
	end)

	-- level up: a big yellow banner and the Move spin it gave
	Remotes.Event("LevelUp").OnClientEvent:Connect(function(e)
		if type(e) ~= "table" then
			return
		end
		popupOrder += 1
		local box = UI.new("Frame", {
			BackgroundTransparency = 1,
			Size = UDim2.new(1, 0, 0, 10),
			AutomaticSize = Enum.AutomaticSize.Y,
			LayoutOrder = popupOrder,
			Parent = popups,
		}, { UI.list(Enum.FillDirection.Vertical, 0, Enum.HorizontalAlignment.Center) :: Instance })
		local scale = UI.new("UIScale", { Scale = 2, Parent = box })
		local level = tonumber(e.level)
		local labels = {
			popLine(box, `LEVEL UP!  LEVEL {if level then tostring(level) else "?"}`, 34, T.Accent2, 0, T.Title),
		}
		local spins = tonumber(e.spins) or 0
		if spins > 0 then
			table.insert(labels, popLine(box, `+{spins} Move spin{if spins == 1 then "" else "s"}`, 22, SPIN_COLOR, 1, T.Title))
		end
		Sfx.Reward("Epic")
		TweenService:Create(scale, TweenInfo.new(0.35, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Scale = 1 }):Play()
		task.delay(3.4, function()
			for _, l in labels do
				TweenService:Create(l, TweenInfo.new(0.5), { TextTransparency = 1, TextStrokeTransparency = 1 }):Play()
			end
			task.wait(0.5)
			box:Destroy()
		end)
	end)

	-- the life that just ended: spins it earned and its points (under YOU DIED / UNCONSCIOUS)
	local lifeSpins = UI.label("", {
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0.42, 38),
		Size = UDim2.fromOffset(600, 34),
		TextXAlignment = Enum.TextXAlignment.Center,
		Font = T.Title,
		TextSize = 28,
		TextColor3 = SPIN_COLOR,
		TextStrokeColor3 = T.Ink,
		TextStrokeTransparency = 0.2,
		Visible = false,
		Parent = gui,
	})
	local lifePoints = UI.label("", {
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0.42, 72),
		Size = UDim2.fromOffset(600, 22),
		TextXAlignment = Enum.TextXAlignment.Center,
		Font = T.Bold,
		TextSize = 17,
		TextColor3 = T.Text,
		TextStrokeColor3 = T.Ink,
		TextStrokeTransparency = 0.3,
		Visible = false,
		Parent = gui,
	})
	local lifeAt = -math.huge -- (when the last life's summary came: it shows while we are out)
	Remotes.Event("LifeOver").OnClientEvent:Connect(function(e)
		if type(e) ~= "table" then
			return
		end
		local spins = if type(e.spins) == "number" then e.spins else 0
		local points = if type(e.points) == "number" then e.points else 0
		local streak = if type(e.streak) == "number" then e.streak else 0
		lifeSpins.Text = if spins > 0 then `+{spins} MOVE SPIN{if spins == 1 then "" else "S"}` else ""
		lifePoints.Text = `This life: {points} points · {streak} kill{if streak == 1 then "" else "s"} in a row`
		lifeAt = os.clock() -- (the knockout or kill sound plays from the body: client/FighterSounds)
	end)

	-- kill feed lines, on teal banners (the newest at the bottom, six at most, ten seconds each)
	local feedRows: { GuiObject } = {}
	local feedOrder = 0
	Remotes.Event("KillFeed").OnClientEvent:Connect(function(e)
		local text = if e.attacker then `{e.attacker}  ✊  {e.victim}  ·  {e.move}` else `{e.victim} fell  ·  {e.move}`
		if e.out == "Dead" then
			text = `{text}  ·  KILLED`
		elseif e.out == "KO" then
			text = `{text}  ·  UNCONSCIOUS`
		end
		feedOrder += 1
		-- (two long names wrap onto a second line: the row grows, and its cut ends with it)
		local h = 28
		if UI.textSize(text, FEED_TEXT, T.Bold).X > FEED_WIDTH - 2 * UI.plateEnds(h) - 4 then
			h = 44
			local lines = UI.textSize(text, FEED_TEXT, T.Bold, FEED_WIDTH - 2 * UI.plateEnds(h) - 4)
			h = math.max(h, math.ceil(lines.Y) + 12)
		end
		local row = UI.plate(text, {
			Size = UDim2.fromOffset(FEED_WIDTH, h),
			TextSize = FEED_TEXT,
			Font = T.Bold,
			TextWrapped = true,
			TextTruncate = Enum.TextTruncate.None,
			TextXAlignment = Enum.TextXAlignment.Left,
			LayoutOrder = feedOrder,
			Parent = feed,
		})
		table.insert(feedRows, row)
		task.delay(10, function()
			local i = table.find(feedRows, row)
			if i then
				table.remove(feedRows, i)
			end
			row:Destroy()
		end)
		while #feedRows > 6 do
			local old = table.remove(feedRows, 1)
			if old then
				old:Destroy()
			end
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

	Remotes.Event("Effect").OnClientEvent:Connect(function(kind, pos, damage, color, detail, power)
		if typeof(pos) ~= "Vector3" then
			return
		end
		local dmg = if type(damage) == "number" then damage else 0
		-- (every one of them makes a sound here; the dust off punches and prop hits is
		-- client/Dust's, and of the rest only slams and falls throw up dust and debris)
		if kind == "Hit" then
			flashSilhouette(pos)
			-- the sound follows how hard it landed (the server's HitMath.Power: 1 = full power):
			-- a tap is high and light, a full-power hit deep and loud
			local p = if type(power) == "number" then power else math.clamp(dmg / 40, 0.2, 1.2)
			local pitch, loud = HitMath.SoundPitch(p), HitMath.SoundVolume(p)
			if detail == "Throw" then
				Sfx.At("Throw", pos, { volume = loud, vary = 0.05 })
				Sfx.At("BodyThud", pos, { volume = loud, pitch = pitch, vary = 0.04 })
			else
				local name = if detail == "Head"
					then "PunchHead"
					elseif detail == "Kick" then "PunchKick"
					elseif detail == "Arm" then "PunchBlock"
					elseif p >= 0.75 or dmg >= 16 then "PunchHeavy"
					else "PunchLight"
				Sfx.At(name, pos, { volume = loud, pitch = pitch, vary = 0.04 })
				if p >= 0.9 then
					-- a deep thump under the hardest hits, for weight
					Sfx.At("HitHeavy", pos, { volume = 0.45 * loud, pitch = pitch * 0.8 })
				end
			end
		elseif kind == "PropHit" then
			Sfx.At("PropHit", pos, { volume = math.clamp(0.5 + dmg / 20, 0.5, 1.2), vary = 0.1 })
		elseif kind == "Knockdown" or kind == "DummyDown" then
			Sfx.At("Knockdown", pos, { vary = 0.06 })
			local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart")
			local dist = if root and root:IsA("BasePart") then (root.Position - pos).Magnitude else math.huge
			if kind == "Knockdown" and dist < 25 and dist > 2.5 then
				HUD.Flash(0.3) -- someone went down next to you
			end
		elseif kind == "Fall" then
			burst(pos, Color3.fromRGB(200, 180, 150), 1)
			Sfx.At("Land", pos, { volume = 1.2, pitch = 0.85 })
			Sfx.At("BodyThud", pos, { volume = math.clamp(0.6 + dmg / 50, 0.6, 1.4), pitch = math.clamp(1.1 - dmg / 150, 0.75, 1.1), vary = 0.05 })
		elseif kind == "Slam" then
			-- slammed into a wall, a prop or the floor: a puff of dust off it and hit debris
			dmg = if type(damage) == "number" then damage else 10
			Sfx.At("Slam", pos, { volume = math.clamp(0.6 + dmg / 40, 0.6, 1.3), vary = 0.07 })
			burst(pos, Color3.fromRGB(214, 198, 170), math.clamp(dmg / 18, 0.6, 1.8))
			chipBurst(pos, math.clamp(math.floor(dmg / 3), 3, 12), 12 + dmg * 0.3)
			local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart")
			if root and root:IsA("BasePart") and (root.Position - pos).Magnitude < 4 then
				HUD.Flash(0.25) -- (it was us)
			end
		elseif kind == "Burn" then
			-- in the fire (it sets you alight): a whoosh, a sizzle and a spit of embers
			burst(pos, Color3.fromRGB(255, 140, 50), 0.7)
			Sfx.At("SwingHeavy", pos, { volume = 1, pitch = 0.6, vary = 0.08 })
			Sfx.At("Slide", pos, { volume = 0.7, pitch = 1.6, vary = 0.1 })
		elseif kind == "BurnTick" then
			-- someone burning (server/HazardService): a crackle now and then, a hot flash if it's us
			if math.random() < 0.5 then
				Sfx.At("Slide", pos, { volume = 0.35, pitch = 2.2, vary = 0.15 })
			end
			local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart")
			if root and root:IsA("BasePart") and (root.Position - pos).Magnitude < 3 then
				HUD.Flash(0.12)
			end
		elseif kind == "Shock" then
			burst(pos, Color3.fromRGB(150, 210, 255), 1)
			Sfx.At("Block", pos, { volume = 1.1, pitch = 1.8 })
			Sfx.At("HitHeavy", pos, { volume = 0.8, pitch = 1.3 })
		elseif kind == "HazardWarn" then
			-- the steam vent about to blow: it starts to hiss
			Sfx.At("Slide", pos, { volume = 0.6, pitch = 0.55 })
		elseif kind == "HazardFire" then
			Sfx.At("SwingHeavy", pos, { volume = 1.4, pitch = 0.5 })
		elseif kind == "Break" then
			Sfx.At("Break", pos, { vary = 0.08 })
			local c = if typeof(color) == "Color3" then color else Color3.fromRGB(150, 110, 70)
			splinterBurst(pos, c, if type(damage) == "number" then damage else 5)
		elseif kind == "Shatter" then
			-- a window smashed: (pos, the body's velocity, the glass colour, the pane, its size)
			Sfx.At("Shatter", pos, { volume = 1.2, vary = 0.06 })
			Sfx.At("Slam", pos, { volume = 0.6, pitch = 1.3, vary = 0.05 })
			if typeof(detail) == "CFrame" and typeof(power) == "Vector3" and power.Magnitude < 60 then
				local v = if typeof(damage) == "Vector3" and damage.Magnitude < 400 then damage else Vector3.zero
				shatterBurst(detail, power, v, if typeof(color) == "Color3" then color else Color3.fromRGB(170, 205, 225))
			end
			local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart")
			if root and root:IsA("BasePart") and (root.Position - pos).Magnitude < 6 then
				HUD.Flash(0.25) -- (it was us going through)
			end
		elseif kind == "Crack" then
			Sfx.At("GlassCrack", pos, { volume = math.clamp(0.6 + dmg / 30, 0.6, 1.3), vary = 0.08 })
		end
	end)

	local wasDowned = false
	RunService.RenderStepped:Connect(function()
		local char = player.Character
		if not char then
			return
		end
		-- silhouette: each part green -> amber -> red as it gets hurt; grey while down; white
		-- where you were just hit
		-- (our own fall shows the moment we report it; the server's knockdown follows)
		-- (hanging limp in someone's hands isn't down: that comes when they slam you. Let go of,
		-- you still get up the same way: `lying`)
		-- (nor toppling onto the body you're slamming: it breaks your fall)
		local lying = char:GetAttribute("Downed") == true or FighterController.Falling()
		local holding = char:GetAttribute("Grabbing") == true
		local downedNow = (char:GetAttribute("Downed") == true and char:GetAttribute("Hanging") ~= true) or (FighterController.Falling() and not holding)
		local injury = Injury.Read(char)
		local now = os.clock()
		for region, f in silParts do
			local untilT = f:GetAttribute("FlashUntil")
			if not (type(untilT) == "number" and now < untilT) then
				f.BackgroundColor3 = if downedNow then Color3.fromRGB(120, 110, 105) else injuryColor(injury[region] or 0)
			end
		end
		if downedNow and not wasDowned then
			HUD.Flash(0.8) -- your own knockdown: the screen whites out
		end
		wasDowned = downedNow
		local riseT = char:GetAttribute("GetUpT")
		local rising = lying and type(riseT) == "number" and riseT > 0
		riseBack.Visible = rising
		if rising then
			local p = math.clamp((Workspace:GetServerTimeNow() - (riseT :: number)) / Config.GetUpDuration, 0, 1)
			riseFill.Size = UDim2.fromScale(p, 1)
		end
		local out = char:GetAttribute("Out")
		outTitle.Visible = out ~= nil
		local showLife = out ~= nil and os.clock() - lifeAt < 30
		lifeSpins.Visible = showLife and lifeSpins.Text ~= ""
		lifePoints.Visible = showLife
		if out ~= nil then
			outTitle.Text = if out == "Dead" then "YOU DIED" else "UNCONSCIOUS"
			local at = char:GetAttribute("RespawnAt")
			local left = if type(at) == "number" then math.max(0, at - Workspace:GetServerTimeNow()) else Config.RespawnTime
			-- the respawn button on the device in use: "tap Grab", "press RB", "press G"
			local kind = Device.Kind()
			local key = `{if kind == "Touch" then "tap" else "press"} {Device.Label("Respawn", kind)}`
			prompt.Text = if char:GetAttribute("Respawning") == true then "Respawning…" else `Respawning in {math.ceil(left)}  ·  {key} to respawn now`
			riseBack.Visible = false
		elseif lying and not downedNow and char:GetAttribute("Grabbed") == true then
			prompt.Text = "HELD — attack to break free"
		elseif lying then
			prompt.Text = if rising then "Getting up…" elseif char:GetAttribute("CanGetUp") then "DOWN — hold a direction" else "DOWN"
		else
			prompt.Text = ""
		end
	end)

	State.UIChanged:Connect(function(open)
		slotBar.Visible = not open
	end)
end

return HUD

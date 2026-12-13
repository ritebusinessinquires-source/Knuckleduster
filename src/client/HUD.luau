--!strict
-- In-fight HUD (Half Punch look): gold-framed button bar, a controls panel (H), kill feed, your
-- level and XP bar with the time left on this map (top right), the map vote that pops up for the
-- last seconds of every map cycle (play never stops: no scores, no winners), points popups for
-- every enemy you down ("KNOCKED OUT name", "+20 Knock out", "3x KILLSTREAK", "+1 Move spin"),
-- level-up popups, the spins a life's killstreak earned when it ends, the knockdown / get-up
-- prompt, a body-silhouette injury icon (each part coloured by how hurt it is:
-- shared/Injury.luau), the R T C X hotbar and effects. Punches and impacts make no particles; only
-- slams into walls or floors (and falls) throw up dust and debris, and breaking props splinter.
-- Health is never shown, and hits pop up no numbers (a killing blow kills you wherever it lands).

local Debris = game:GetService("Debris")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local HitMath = require(Shared.HitMath)
local Icons = require(Shared.Icons)
local Injury = require(Shared.Injury)
local MovePool = require(Shared.MovePool)
local Remotes = require(Shared.Remotes)
local Styles = require(Shared.Styles)

local FighterController = require(script.Parent.FighterController)
local IconRenderer = require(script.Parent.IconRenderer)
local Sfx = require(script.Parent.Sfx)
local State = require(script.Parent.State)
local UI = require(script.Parent.UI)

local HUD = {}

local player = Players.LocalPlayer
local T = UI.Theme

HUD.OnMenu = function() end
HUD.OnMoves = function() end
HUD.OnAdmin = function() end -- opens the admin menu (client/AdminPanel)

local gui: ScreenGui
local toastHolder: Frame
local helpPanel: Frame? = nil
local flashFrame: Frame? = nil

local GOLD = Color3.fromRGB(226, 182, 88)
local GOLD_DARK = Color3.fromRGB(150, 104, 36)
local WOOD = Color3.fromRGB(46, 32, 24)
local MEDIEVAL = Enum.Font.Fantasy

-- dark plank with a gold frame (the top buttons and corners)
local function goldFrame(g: GuiObject, thickness: number?)
	UI.goldFrame(g, thickness, WOOD)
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

function HUD.Toast(text: string, color: Color3?)
	if not toastHolder then
		return
	end
	Sfx.Play(if color == T.Bad then "Error" else "Toast")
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

local SIL_PARTS = {
	-- name, x, y, w, h (pixels in a 44 x 66 box)
	{ "Head", 15, 0, 14, 13 },
	{ "Torso", 11, 14, 22, 22 },
	{ "LeftArm", 0, 14, 10, 22 },
	{ "RightArm", 34, 14, 10, 22 },
	{ "LeftLeg", 11, 37, 10, 29 },
	{ "RightLeg", 23, 37, 10, 29 },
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

-- Build -----------------------------------------------------------------------------------

function HUD.Start()
	gui = UI.new("ScreenGui", {
		Name = "KD_HUD",
		ResetOnSpawn = false,
		IgnoreGuiInset = false,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		Parent = player:WaitForChild("PlayerGui"),
	})

	-- bottom-left: the body silhouette, nothing else
	local silFrame = UI.new("Frame", {
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 18, 1, -20),
		Size = UDim2.fromOffset(44, 66),
		Parent = gui,
	})
	local silParts: { [string]: Frame } = {}
	for _, sp in SIL_PARTS do
		silParts[sp[1]] = UI.new("Frame", {
			BackgroundColor3 = T.Good,
			BackgroundTransparency = 0.15,
			BorderSizePixel = 0,
			Position = UDim2.fromOffset(sp[2], sp[3]),
			Size = UDim2.fromOffset(sp[4], sp[5]),
			Parent = silFrame,
		}, { UI.corner(2), UI.stroke(Color3.new(0, 0, 0), 1, 0.4) })
	end
	silhouette = { frame = silFrame, parts = silParts }

	-- top centre: gold-framed button bar (Half Punch style)
	local buttons = UI.new("Frame", {
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 8),
		Size = UDim2.fromOffset(700, 38),
		Parent = gui,
	}, { UI.list(Enum.FillDirection.Horizontal, 10, Enum.HorizontalAlignment.Center) })
	local function topButton(text: string, width: number, order: number): TextButton
		local b = UI.button(text, {
			Size = UDim2.fromOffset(width, 34),
			Font = MEDIEVAL,
			TextSize = 18,
			TextColor3 = Color3.fromRGB(255, 240, 210),
			TextStrokeTransparency = 0.5,
			LayoutOrder = order,
			Parent = buttons,
		})
		goldFrame(b)
		return b
	end
	topButton("Menu [M]", 110, 1).Activated:Connect(function()
		HUD.OnMenu()
	end)
	topButton("Moves", 110, 2).Activated:Connect(function()
		HUD.OnMoves()
	end)
	local trainBtn = topButton("Training", 140, 3)
	topButton("Controls [H]", 140, 4).Activated:Connect(function()
		HUD.ToggleHelp()
	end)
	trainBtn.Activated:Connect(function()
		Remotes.Event("Training"):FireServer(player:GetAttribute("InTraining") ~= true)
	end)
	local function refreshTrain()
		trainBtn.Text = if player:GetAttribute("InTraining") then "Back to Arena" else "Training"
	end
	player:GetAttributeChangedSignal("InTraining"):Connect(refreshTrain)
	refreshTrain()
	-- admins: the admin menu (test room with dummies, physics tuning)
	local adminBtn = topButton("Admin [F2]", 120, 5)
	adminBtn.Activated:Connect(function()
		HUD.OnAdmin()
	end)
	local function refreshAdmin()
		adminBtn.Visible = player:GetAttribute("KD_Admin") == true
	end
	player:GetAttributeChangedSignal("KD_Admin"):Connect(refreshAdmin)
	refreshAdmin()

	-- top left: kill feed
	local feed = UI.new("Frame", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(14, 12),
		Size = UDim2.fromOffset(330, 260),
		Parent = gui,
	}, { UI.list(Enum.FillDirection.Vertical, 4, Enum.HorizontalAlignment.Left) })

	-- right: controls panel (H hides it), like Half Punch's
	local help = UI.new("Frame", {
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -14, 0.55, 0),
		Size = UDim2.fromOffset(300, 40),
		AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundColor3 = Color3.fromRGB(14, 12, 12),
		BackgroundTransparency = 0.4,
		BorderSizePixel = 0,
		Parent = gui,
	}, { UI.corner(8), UI.pad(10), UI.list(Enum.FillDirection.Vertical, 3) })
	helpPanel = help
	UI.label("KNUCKLEDUST — bare-knuckle fighting", { Font = MEDIEVAL, TextSize = 17, TextColor3 = GOLD, LayoutOrder = 0, Parent = help })
	UI.label("(controls)", { TextSize = 12, TextColor3 = T.Sub, Size = UDim2.new(1, 0, 0, 14), LayoutOrder = 1, Parent = help })
	local helpRows = UI.new("Frame", { BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 10), AutomaticSize = Enum.AutomaticSize.Y, LayoutOrder = 2, Parent = help }, {
		UI.list(Enum.FillDirection.Vertical, 2),
	})
	local PC_HELP = {
		"Hold LMB / RMB — move left / right fist (it starts where it is), locked onto whoever you face",
		"Move the mouse — swing the held fist",
		"Double-click LMB / RMB — jab",
		"LMB + RMB — both fists together (block: arms in front of your head)",
		"Alt + mouse — straight punch",
		"R T C X — your moves (spin for them in Moves) · Z kick",
		"Q / E — grab with left / right hand (again: let go)",
		"Holding someone: hold that hand's mouse button to move them",
		"Both hands can lift · lifted or tipped over, they go limp (and light) · attack to throw · you can jump and flip with them",
		"Space jump — hold WASD to flip (it speeds up)",
		"In the air: Z jump kick · click to punch",
		"Shift run · hold Ctrl crouch · L lock-on · B taunt",
		"Middle mouse — free the cursor (again: take it back)",
		"On the ground: hold a direction to get up",
		"Knocked out or dead: G respawns you now",
		"K — collapse (go limp on purpose)",
		"M menu (Moves, Build, Shop, Codes) · H hide this panel",
	}
	local PAD_HELP = {
		"Left stick move / Right stick look",
		"RT / LT — right / left hand jab",
		"X Y ◀ ▶ — your moves · B kick",
		"R1 grab / let go · A jump",
		"B in the air: jump kick",
		"L3 run · R3 lock-on",
		"On the ground: hold a direction to get up",
		"Knocked out or dead: R1 respawns you now",
		"Select — menu",
	}
	local shownPad: boolean? = nil
	local function refreshHelp()
		local pad = UserInputService.GamepadEnabled and not UserInputService.KeyboardEnabled
		if pad == shownPad then
			return
		end
		shownPad = pad
		UI.clear(helpRows, true)
		for i, line in (if pad then PAD_HELP else PC_HELP) do
			UI.label(line, { TextSize = 13, Size = UDim2.new(1, 0, 0, 16), TextColor3 = T.Text, LayoutOrder = i, Parent = helpRows })
		end
	end
	refreshHelp()
	UserInputService.LastInputTypeChanged:Connect(refreshHelp)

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

	-- top right (in the top bar's strip, above the player list): level and XP, and the time left
	-- on this map before it changes
	local topGui = UI.new("ScreenGui", {
		Name = "KD_TopRight",
		ResetOnSpawn = false,
		IgnoreGuiInset = true,
		DisplayOrder = 2,
		Parent = player:WaitForChild("PlayerGui"),
	})
	local corner = UI.new("Frame", {
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -14, 0, 6),
		Size = UDim2.fromOffset(262, 48),
		Parent = topGui,
	}, { UI.corner(8) })
	goldFrame(corner, 1)
	local lvBadge = UI.label("1", {
		Position = UDim2.fromOffset(6, 5),
		Size = UDim2.fromOffset(38, 38),
		BackgroundColor3 = GOLD_DARK,
		BackgroundTransparency = 0,
		TextXAlignment = Enum.TextXAlignment.Center,
		Font = MEDIEVAL,
		TextSize = 22,
		TextColor3 = Color3.fromRGB(255, 240, 210),
		TextStrokeTransparency = 0.4,
		Parent = corner,
	})
	UI.corner(19).Parent = lvBadge
	UI.stroke(GOLD, 2).Parent = lvBadge
	UI.label("LV", { Position = UDim2.fromOffset(6, 1), Size = UDim2.fromOffset(38, 10), TextSize = 9, Font = T.Bold, TextColor3 = GOLD, TextXAlignment = Enum.TextXAlignment.Center, ZIndex = 3, Parent = corner })
	local xpBack = UI.new("Frame", {
		Position = UDim2.fromOffset(52, 8),
		Size = UDim2.new(1, -60, 0, 14),
		BackgroundColor3 = Color3.fromRGB(20, 14, 10),
		BorderSizePixel = 0,
		ClipsDescendants = true,
		Parent = corner,
	}, { UI.corner(7), UI.stroke(GOLD_DARK, 1) })
	local xpFill = UI.new("Frame", { BackgroundColor3 = GOLD, BorderSizePixel = 0, Size = UDim2.fromScale(0, 1), Parent = xpBack }, {
		UI.corner(7),
		UI.new("UIGradient", { Color = ColorSequence.new(Color3.fromRGB(255, 226, 140), Color3.fromRGB(214, 140, 40)), Rotation = 90 }),
	})
	local xpText = UI.label("", { Size = UDim2.fromScale(1, 1), TextXAlignment = Enum.TextXAlignment.Center, TextSize = 11, Font = T.Bold, TextStrokeTransparency = 0.3, ZIndex = 3, Parent = xpBack })
	local mapText = UI.label("", {
		Position = UDim2.fromOffset(52, 26),
		Size = UDim2.new(1, -60, 0, 18),
		TextSize = 14,
		Font = T.Bold,
		TextColor3 = Color3.fromRGB(255, 240, 210),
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
			mapText.TextColor3 = Color3.fromRGB(255, 240, 210)
			return
		end
		local left = math.max(0, mapEndsAt - Workspace:GetServerTimeNow())
		mapText.Text = if mapEndsAt > 0 then `⏱ {UI.fmtTime(left)}  ·  {mapName}` else mapName
		mapText.TextColor3 = if mapEndsAt > 0 and left <= 30 then T.Bad else Color3.fromRGB(255, 240, 210)
	end)

	-- white flash (knockdowns)
	flashFrame = UI.new("Frame", {
		BackgroundColor3 = Color3.new(1, 1, 1),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Size = UDim2.fromScale(1, 1),
		ZIndex = 50,
		Active = false,
		Parent = gui,
	})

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
	-- knocked out / dead: a title over the (darkening) screen, with the respawn countdown below
	local outTitle = UI.label("", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(0.5, 0, 0.42, 0),
		Size = UDim2.fromOffset(600, 70),
		TextXAlignment = Enum.TextXAlignment.Center,
		Font = MEDIEVAL,
		TextSize = 56,
		TextColor3 = T.Bad,
		TextStrokeTransparency = 0.2,
		Visible = false,
		Parent = gui,
	})
	local riseBack = UI.new("Frame", {
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0.62, 24),
		Size = UDim2.fromOffset(220, 8),
		BackgroundColor3 = T.Bg,
		BackgroundTransparency = 0.3,
		BorderSizePixel = 0,
		Visible = false,
		Parent = gui,
	}, { UI.corner(4) })
	local riseFill = UI.new("Frame", { BackgroundColor3 = GOLD, BorderSizePixel = 0, Size = UDim2.fromScale(0, 1), Parent = riseBack }, { UI.corner(4) })
	toastHolder = UI.new("Frame", {
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 122),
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

	-- bottom centre: R T C X hotbar with pose icons (tap on touch screens)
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
		for i, ui in slotUis do
			local move = FighterController.Resolve(`Slot{i}`)
			ui.moveId = move and move.id
			ui.name.Text = if move then move.name else "spin in Moves"
			ui.name.TextColor3 = if move then T.Text else T.Sub
			ui.icon.Visible = move ~= nil
			if move then
				IconRenderer.Set(ui.icon, Icons.For(move))
			end
			-- (the dot: the move's rarity)
			local rarity = move and MovePool.Rarity[move.id :: string]
			ui.custom.Visible = rarity ~= nil
			ui.custom.BackgroundColor3 = rarity and MovePool.RarityColor[rarity] or T.Blue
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

	-- map vote: pops up for the last seconds of each map cycle (Config.VoteTime); play goes on
	local votePanel = UI.panel({
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 52),
		Size = UDim2.fromOffset(460, 104),
		Visible = false,
		Parent = gui,
	})
	goldFrame(votePanel, 1)
	local voteTitle = UI.label("PICK THE NEXT MAP", {
		Position = UDim2.fromOffset(0, 6),
		TextXAlignment = Enum.TextXAlignment.Center,
		Font = MEDIEVAL,
		TextSize = 20,
		TextColor3 = GOLD,
		Parent = votePanel,
	})
	local voteRow = UI.new("Frame", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(12, 34),
		Size = UDim2.new(1, -24, 0, 60),
		Parent = votePanel,
	}, { UI.list(Enum.FillDirection.Horizontal, 8, Enum.HorizontalAlignment.Center) })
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

	State.RoundChanged:Connect(function(s)
		if not s.voting then
			votePanel.Visible = false
			myVote = nil
			return
		end
		if not votePanel.Visible then
			Sfx.Play("Bell") -- (the vote opens)
		end
		votePanel.Visible = true
		voteEndsAt = if type(s.voteEndsAt) == "number" then s.voteEndsAt else 0
		UI.clear(voteRow, true)
		local maps = if type(s.maps) == "table" then s.maps else {}
		-- (four maps: the panel widens so every name fits on its button)
		local inner = math.max(436, #maps * 128 + 8 * (#maps - 1))
		votePanel.Size = UDim2.fromOffset(inner + 24, 104)
		local width = math.floor((inner - 8 * (#maps - 1)) / math.max(1, #maps))
		for i, name in maps do
			local n = s.votes and s.votes[name] or 0
			local label = s.displays and s.displays[name] or name
			local here = name == s.map
			local b = UI.button(`{label}{if here then " (now)" else ""}\n{n} vote{if n == 1 then "" else "s"}`, {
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
						other.BackgroundColor3 = T.Panel2
						other.TextColor3 = T.Text
					end
				end
				UI.accent(b)
			end)
		end
	end)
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
		Position = UDim2.new(0.5, 0, 0.26, 0),
		Size = UDim2.fromOffset(520, 220),
		Parent = gui,
	}, { UI.list(Enum.FillDirection.Vertical, 2, Enum.HorizontalAlignment.Center) })
	local SPIN_COLOR = Color3.fromRGB(120, 200, 255)
	local function popLine(parent: Instance, text: string, size: number, color: Color3, order: number, font: Enum.Font): TextLabel
		return UI.label(text, {
			Size = UDim2.new(1, 0, 0, size + 4),
			TextXAlignment = Enum.TextXAlignment.Center,
			Font = font,
			TextSize = size,
			TextColor3 = color,
			TextStrokeTransparency = 0.15,
			TextStrokeColor3 = Color3.fromRGB(20, 8, 4),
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
		}, { UI.list(Enum.FillDirection.Vertical, 0, Enum.HorizontalAlignment.Center) })
		local scale = UI.new("UIScale", { Scale = 1.6, Parent = box })
		local labels: { TextLabel } = {}
		local title = tostring(e.title or "KNOCKED OUT")
		local victim = tostring(e.victim or "")
		local titleColor = if title == "KILLED" then T.Bad else GOLD
		table.insert(labels, popLine(box, `{title}  {victim}`, 30, titleColor, 0, MEDIEVAL))
		local lines = if type(e.lines) == "table" then e.lines else {}
		for i, line in lines do
			if type(line) == "table" then
				table.insert(labels, popLine(box, `+{line.points or 0} {line.text or ""}`, 20, Color3.fromRGB(255, 240, 210), i, T.Title))
			end
		end
		local streak = if type(e.streak) == "number" then e.streak else 0
		if streak >= 2 then
			table.insert(labels, popLine(box, `{streak}x KILLSTREAK`, 24, Color3.fromRGB(255, 120, 70), 98, MEDIEVAL))
		end
		local spins = if type(e.spins) == "number" then e.spins else 0
		if spins > 0 then
			table.insert(labels, popLine(box, `+{spins} Move spin{if spins == 1 then "" else "s"}`, 22, SPIN_COLOR, 99, T.Title))
			Sfx.Play("SpinEarned")
		else
			Sfx.Play("Points")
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

	-- level up: a big gold banner and the Move spin it gave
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
		}, { UI.list(Enum.FillDirection.Vertical, 0, Enum.HorizontalAlignment.Center) })
		local scale = UI.new("UIScale", { Scale = 2, Parent = box })
		local labels = {
			popLine(box, `LEVEL UP!  LEVEL {tonumber(e.level) or "?"}`, 34, GOLD, 0, MEDIEVAL),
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
		lifeAt = os.clock()
		Sfx.Play("KO")
	end)

	Remotes.Event("KillFeed").OnClientEvent:Connect(function(e)
		local row = UI.panel({ Size = UDim2.fromOffset(330, 30), Parent = feed })
		local text = if e.attacker then `{e.attacker}  ✊  {e.victim}  ·  {e.move}` else `{e.victim} fell  ·  {e.move}`
		if e.out == "Dead" then
			text = `{text}  ·  KILLED`
		elseif e.out == "KO" then
			text = `{text}  ·  UNCONSCIOUS`
		end
		UI.label(text, {
			Size = UDim2.new(1, -20, 1, 0),
			Position = UDim2.fromOffset(10, 0),
			TextSize = 13,
			TextTruncate = Enum.TextTruncate.AtEnd,
			Parent = row,
		})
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

	Remotes.Event("Effect").OnClientEvent:Connect(function(kind, pos, damage, color, detail, power)
		if typeof(pos) ~= "Vector3" then
			return
		end
		local dmg = if type(damage) == "number" then damage else 0
		-- (punches, impacts and knockdowns throw up nothing: only slams and falls do; every one
		-- of them makes a sound)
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
			local last = UserInputService:GetLastInputType()
			local key = if last == Enum.UserInputType.Touch
				then "tap Grab"
				elseif string.find(last.Name, "Gamepad", 1, true) then "press R1"
				else "press G"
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

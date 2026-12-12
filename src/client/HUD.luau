--!strict
-- In-fight HUD (Half Punch look): gold-framed button bar, round timer and scores, a controls
-- panel (H), kill feed with "Copy move", map vote, round results, the knockdown / get-up prompt,
-- a body-silhouette damage icon with consciousness and stamina, slot bar, overhead name/consciousness tags
-- and hit effects (red chips that stay on the floor, a white flash on knockdowns).

local Debris = game:GetService("Debris")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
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
HUD.OnAdmin = function() end -- opens the admin menu (client/AdminPanel)

local gui: ScreenGui
local toastHolder: Frame
local helpPanel: Frame? = nil
local flashFrame: Frame? = nil

local GOLD = Color3.fromRGB(226, 182, 88)
local GOLD_DARK = Color3.fromRGB(150, 104, 36)
local WOOD = Color3.fromRGB(46, 32, 24)
local MEDIEVAL = Enum.Font.Fantasy

-- dark plank with a gold frame (Half Punch's top buttons)
local function goldFrame(g: GuiObject, thickness: number?)
	g.BackgroundColor3 = WOOD
	g.BackgroundTransparency = 0.05
	for _, c in g:GetChildren() do
		if c:IsA("UIStroke") then
			c:Destroy()
		end
	end
	local stroke = UI.stroke(GOLD, thickness or 2)
	UI.new("UIGradient", {
		Color = ColorSequence.new({
			ColorSequenceKeypoint.new(0, Color3.fromRGB(255, 226, 140)),
			ColorSequenceKeypoint.new(0.5, GOLD),
			ColorSequenceKeypoint.new(1, GOLD_DARK),
		}),
		Rotation = 90,
		Parent = stroke,
	})
	stroke.Parent = g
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
	local healthBack = UI.new("Frame", {
		BackgroundColor3 = T.Bg,
		BackgroundTransparency = 0.3,
		Size = UDim2.new(0.8, 0, 0, 4),
		Position = UDim2.new(0.1, 0, 0, 29),
		BorderSizePixel = 0,
		Parent = bb,
	})
	local healthFill = UI.new("Frame", { BackgroundColor3 = T.Bad, Size = UDim2.fromScale(1, 1), BorderSizePixel = 0, Parent = healthBack })
	local baseName = name.Text
	local function refresh()
		local b = (model:GetAttribute("Consciousness") or Config.MaxConsciousness) :: number
		fill.Size = UDim2.fromScale(math.clamp(b / Config.MaxConsciousness, 0, 1), 1)
		local h = (model:GetAttribute("Health") or Config.MaxHealth) :: number
		healthFill.Size = UDim2.fromScale(math.clamp(h / Config.MaxHealth, 0, 1), 1)
		local vip = model:GetAttribute("VIP") == true
		name.TextColor3 = if vip then T.Accent2 else T.Text
		local out = model:GetAttribute("Out")
		name.Text = if out == "Dead" then `{baseName}  ·  DEAD` elseif out == "KO" then `{baseName}  ·  KO` else baseName
		if out ~= nil then
			fill.BackgroundColor3 = Color3.fromRGB(90, 85, 80)
		elseif model:GetAttribute("Downed") then
			fill.BackgroundColor3 = T.Bad
		elseif model:GetAttribute("Guarding") then
			fill.BackgroundColor3 = T.Blue
		else
			fill.BackgroundColor3 = T.Accent
		end
	end
	for _, a in { "Consciousness", "Health", "Out", "Downed", "Guarding", "VIP" } do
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

-- Body-silhouette damage icon (bottom-left): tinted by consciousness, the part you were hit on flashes.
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

local function silhouettePart(partName: string): string
	if partName == "Head" then
		return "Head"
	elseif string.find(partName, "Torso") or partName == "HumanoidRootPart" then
		return "Torso"
	end
	local side = if string.sub(partName, 1, 4) == "Left" then "Left" else "Right"
	if string.find(partName, "Arm") or string.find(partName, "Hand") then
		return side .. "Arm"
	end
	return side .. "Leg"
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
	local f = sil.parts[silhouettePart(best.Name)]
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

	-- bottom-left: body silhouette, then consciousness / stamina / style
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

	local stats = UI.new("Frame", {
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 74, 1, -18),
		Size = UDim2.fromOffset(260, 92),
		Parent = gui,
	})
	local styleLabel = UI.label("BRAWLER", { Font = T.Title, TextSize = 18, TextColor3 = T.Accent, Parent = stats })
	local healthFill, healthText = bar(stats, 24, T.Bad, "Health")
	local balFill, balText = bar(stats, 46, T.Accent, "Consciousness")
	local stamFill, stamText = bar(stats, 68, Color3.fromRGB(150, 215, 90), "Stamina")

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
	topButton("Move Editor", 140, 2).Activated:Connect(function()
		HUD.OnEditor()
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

	-- top centre: round
	local roundPanel = UI.panel({
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 52),
		Size = UDim2.fromOffset(330, 62),
		BackgroundTransparency = 0.25,
		Parent = gui,
	})
	goldFrame(roundPanel, 1)
	roundPanel.BackgroundTransparency = 0.25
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
		"Hold LMB / RMB — raise left / right fist",
		"Move the mouse — swing the raised fist",
		"Double-click LMB / RMB — jab",
		"LMB + RMB — high guard",
		"Alt + mouse — straight punch",
		"R T C X — class moves · Z kick",
		"Hold Q / E — grab with left / right hand",
		"Both hands can lift · attack to throw",
		"F guard · V dodge",
		"Space jump — hold WASD to flip (it speeds up)",
		"In the air: Z jump kick · click to punch",
		"Shift run · middle mouse / L lock-on · B taunt",
		"On the ground: hold a direction to get up",
		"Knocked out or dead: G respawns you now",
		"K — collapse (go limp on purpose)",
		"M menu · H hide this panel",
	}
	local PAD_HELP = {
		"Left stick move / Right stick look",
		"RT / LT — right / left hand jab",
		"X Y ◀ ▶ — class moves · B kick",
		"L1 guard · hold R1 grab (both hands) · A jump",
		"L1 + A dodge · B in the air: jump kick",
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
		Position = UDim2.new(0.5, 0, 0, 122),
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
	local VOTE_LABEL = { Pit = "Courtyard", Rooftop = "Rooftop", Bar = "Bar" }
	for _, name in { "Pit", "Rooftop", "Bar" } do
		local b = UI.button(VOTE_LABEL[name], { Size = UDim2.fromOffset(124, 60), TextSize = 16, Parent = voteRow })
		b.Activated:Connect(function()
			myVote = name
			Remotes.Event("VoteMap"):FireServer(name)
		end)
		voteButtons[name] = b
	end
	local resultsPanel = UI.panel({
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 250),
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
				b.Text = `{VOTE_LABEL[name]}\n{n} vote{if n == 1 then "" else "s"}`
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
		if e.out == "Dead" then
			text = `{text}  ·  KILLED`
		elseif e.out == "KO" then
			text = `{text}  ·  KO`
		end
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
			local dmg = if type(damage) == "number" then damage else 5
			burst(pos, c, math.clamp(dmg / 25, 0.3, 1.2))
			chipBurst(pos, math.clamp(math.floor(dmg / 4), 2, 9), 10 + dmg * 0.4)
			flashSilhouette(pos)
			if dmg >= 1 then
				damageNumber(pos, dmg, c)
			end
		elseif kind == "Knockdown" or kind == "DummyDown" then
			burst(pos, Color3.fromRGB(230, 210, 170), 1.4)
			chipBurst(pos, 12, 18)
			local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart")
			local dist = if root and root:IsA("BasePart") then (root.Position - pos).Magnitude else math.huge
			if kind == "Knockdown" and dist < 25 and dist > 2.5 then
				HUD.Flash(0.3) -- someone went down next to you
			end
		elseif kind == "Fall" then
			burst(pos, Color3.fromRGB(200, 180, 150), 1)
			if type(damage) == "number" and damage >= 1 then
				damageNumber(pos, damage, T.Bad)
			end
		end
	end)

	local wasDowned = false
	RunService.RenderStepped:Connect(function()
		local char = player.Character
		if not char then
			return
		end
		local bal = (char:GetAttribute("Consciousness") or Config.MaxConsciousness) :: number
		local stam = (char:GetAttribute("Stamina") or Config.MaxStamina) :: number
		local hp = (char:GetAttribute("Health") or Config.MaxHealth) :: number
		healthFill.Size = UDim2.fromScale(math.clamp(hp / Config.MaxHealth, 0, 1), 1)
		healthText.Text = `Health {math.ceil(hp)}`
		balFill.Size = UDim2.fromScale(math.clamp(bal / Config.MaxConsciousness, 0, 1), 1)
		stamFill.Size = UDim2.fromScale(math.clamp(stam / Config.MaxStamina, 0, 1), 1)
		balText.Text = if bal < Config.DazedBelow then `Consciousness {math.floor(bal)} — dazed!` else `Consciousness {math.floor(bal)}`
		stamText.Text = if stam < Config.LowStaminaThreshold then "Stamina — exhausted!" else `Stamina {math.floor(stam)}`
		local styleId = (char:GetAttribute("Style") or Styles.Default) :: string
		styleLabel.Text = string.upper(styleId) .. (if char:GetAttribute("Guarding") then "  ·  GUARD" else "")
		-- silhouette: green -> amber -> red with consciousness; white where you were just hit
		local frac = math.clamp(bal / Config.MaxConsciousness, 0, 1)
		local tint = if frac > 0.6 then T.Good elseif frac > 0.3 then T.Accent2 else T.Bad
		-- (our own fall shows the moment we report it; the server's knockdown follows)
		local downedNow = char:GetAttribute("Downed") == true or FighterController.Falling()
		if downedNow then
			tint = Color3.fromRGB(120, 110, 105)
		end
		local now = os.clock()
		for _, f in silParts do
			local untilT = f:GetAttribute("FlashUntil")
			if not (type(untilT) == "number" and now < untilT) then
				f.BackgroundColor3 = tint
			end
		end
		if downedNow and not wasDowned then
			HUD.Flash(0.8) -- your own knockdown: the screen whites out
		end
		wasDowned = downedNow
		local riseT = char:GetAttribute("GetUpT")
		local rising = downedNow and type(riseT) == "number" and riseT > 0
		riseBack.Visible = rising
		if rising then
			local p = math.clamp((Workspace:GetServerTimeNow() - (riseT :: number)) / Config.GetUpDuration, 0, 1)
			riseFill.Size = UDim2.fromScale(p, 1)
		end
		local out = char:GetAttribute("Out")
		outTitle.Visible = out ~= nil
		if out ~= nil then
			outTitle.Text = if out == "Dead" then "YOU DIED" else "KNOCKED OUT"
			local at = char:GetAttribute("RespawnAt")
			local left = if type(at) == "number" then math.max(0, at - Workspace:GetServerTimeNow()) else Config.RespawnTime
			local last = UserInputService:GetLastInputType()
			local key = if last == Enum.UserInputType.Touch
				then "tap Grab"
				elseif string.find(last.Name, "Gamepad", 1, true) then "press R1"
				else "press G"
			prompt.Text = if char:GetAttribute("Respawning") == true then "Respawning…" else `Respawning in {math.ceil(left)}  ·  {key} to respawn now`
			riseBack.Visible = false
		elseif char:GetAttribute("Grabbed") then
			local last = UserInputService:GetLastInputType()
			local mash = if last == Enum.UserInputType.Touch
				then "tap Grab"
				elseif string.find(last.Name, "Gamepad", 1, true) then "mash R1"
				else "mash Q / E"
			local hands = char:GetAttribute("GrabHands")
			prompt.Text = if downedNow
				then `HELD{if hands == 2 then " (both hands)" else ""} — {mash} to break free`
				else `HELD — fight back, or {mash} to break free`
		elseif downedNow then
			prompt.Text = if rising then "Getting up…" elseif char:GetAttribute("CanGetUp") then "DOWN — hold a direction" else "DOWN"
		elseif char:GetAttribute("Grabbing") then
			prompt.Text = if char:GetAttribute("GrabHands") == 2 then "Both hands: attack to throw" else "Attack to shove · grab with the other hand to lift"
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

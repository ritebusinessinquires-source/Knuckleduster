--!strict
-- Menu > Moves: the four equipped moves (R / T / C / X on a keyboard, X / Y / ◀ / ▶ on a
-- controller, the hotbar's slots 1-4 on a touch screen), the Move spin and the collection of
-- every pool move (shared/MovePool), as cards in their rarity's colour (client/UI). A spin rolls a reel of move
-- cards that slows onto the move the server picked, then the move plays in the preview. Any
-- owned move can be previewed and put on a key; locked ones show greyed out under a padlock.
-- During a spin the whole screen behind the reel dims (a ScreenGui of its own above the menu);
-- the reel itself stays bright and ticks as each card passes the marker. Its Skip button (the Skip
-- Spin game pass) jumps straight to the result; without the pass it offers the pass, and skips as
-- soon as it's bought. Every card and button ticks under the mouse and clicks; a refused spin or
-- equip buzzes, an equip clanks.

local GuiService = game:GetService("GuiService")
local MarketplaceService = game:GetService("MarketplaceService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Body = require(Shared.Body)
local Config = require(Shared.Config)
local Icons = require(Shared.Icons)
local MoveMath = require(Shared.MoveMath)
local MovePool = require(Shared.MovePool)
local MoveRunner = require(Shared.MoveRunner)
local PoseFK = require(Shared.PoseFK)
local Styles = require(Shared.Styles)
local Types = require(Shared.Types)

local Device = require(script.Parent.Device)
local Funnel = require(script.Parent.Funnel)
local IconRenderer = require(script.Parent.IconRenderer)
local Sfx = require(script.Parent.Sfx)
local State = require(script.Parent.State)
local UI = require(script.Parent.UI)

type Move = Types.Move
type Pose = Types.Pose

local MovesPanel = {}

export type Ctx = {
	invoke: (string, ...any) -> { [string]: any },
	toast: (string, Color3?) -> (),
	openTab: (string) -> (),
	overlayParent: Instance, -- (outlives a re-render of the tab)
}

-- fires (move id) when a spin lands, and (move id, slot) when a move goes on a key
MovesPanel.Won = Instance.new("BindableEvent")
MovesPanel.Equipped = Instance.new("BindableEvent")

local T = UI.Theme
local selected: string? = nil -- the move in the preview
local spinning = false

local RARITY_ORDER = { Common = 1, Rare = 2, Epic = 3, Legendary = 4 }

local function rarityOf(id: string): string
	return MovePool.Rarity[id] or "Common"
end

local function colorOf(id: string): Color3
	return MovePool.RarityColor[rarityOf(id)] or T.Sub
end

local function owns(p: { [string]: any }, id: string): boolean
	return p.ownedMoves ~= nil and p.ownedMoves[id] == true
end

-- Animated preview -----------------------------------------------------------------------------

local GRAVITY = 196.2

local function smooth(a: number): number
	a = math.clamp(a, 0, 1)
	return a * a * (3 - 2 * a)
end

-- How far the move carries the body forward (studs, roughly): the lunge or dash it starts at
-- its first live frame.
local function travel(move: Move, t: number, first: number): number
	local lunge = move.lunge or 0
	if lunge == 0 or t < first then
		return 0
	end
	local dashTime = move.dashTime or 0.18
	local total = lunge * dashTime * 0.6
	return total * smooth((t - first) / dashTime)
end

local function hopHeight(move: Move, t: number, first: number): number
	local hop = move.hop or 0
	if hop <= 0 or t < first then
		return 0
	end
	local s = t - first
	return math.max(0, hop * s - 0.5 * GRAVITY * s * s)
end

-- Full pose for the dummy at time t: the move's joints over the guard and standing legs, and the
-- support leg bent for low moves.
local function fullPose(move: Move, t: number, used: { [string]: boolean }): Pose
	local style = Styles.ById[Styles.Default]
	local pose: Pose = {}
	local sampled = MoveRunner.Sample(move, t)
	for joint, v in style.stance do
		pose[joint] = v
	end
	for joint, v in Styles.LegRest :: Pose do
		pose[joint] = v
	end
	for joint, v in sampled do
		pose[joint] = v
	end
	local low = move.low or 0
	if low > 0 then
		for _, side in { "Left", "Right" } do
			if not used[side .. "Hip"] then
				local hip = pose[side .. "Hip"] or Vector3.zero
				local knee = pose[side .. "Knee"] or Vector3.zero
				pose[side .. "Hip"] = hip + Vector3.new(60 * low, 0, 0)
				pose[side .. "Knee"] = knee + Vector3.new(-100 * low, 0, 0)
			end
		end
	end
	return pose
end

-- Plays `move` on a loop in a viewport (until the viewport goes away).
local function playPreview(vp: ViewportFrame, move: Move)
	local cam = Instance.new("Camera")
	cam.FieldOfView = 40
	cam.Parent = vp
	vp.CurrentCamera = cam

	local duration = MoveRunner.Duration(move)
	local first = MoveRunner.FirstActive(move) or 0
	local last = MoveRunner.LastActiveEnd(move)
	local used: { [string]: boolean } = {}
	for _, j in MoveRunner.Joints(move) do
		used[j] = true
	end
	local reach = math.clamp(travel(move, duration, first), -5, 8)
	local targetZ = -(3 + math.max(0, reach))
	local center = Vector3.new(0, Body.Height / 2, (math.min(0, -reach) + targetZ) / 2)
	local span = math.abs(targetZ - math.max(0, -reach)) + 3
	cam.CFrame = CFrame.lookAt(center + Vector3.new(span * 1.15 + 4, 1.6, 0.6), center)

	local floor = Instance.new("Part")
	floor.Anchored = true
	floor.Size = Vector3.new(6, 0.2, span + 3)
	floor.CFrame = CFrame.new(0, -0.1, center.Z)
	floor.Color = Color3.fromRGB(70, 86, 130) -- (slate, like the cards)
	floor.Material = Enum.Material.SmoothPlastic
	floor.Transparency = 0.3
	floor.Parent = vp

	local rig: PoseFK.Rig? = nil
	local start = os.clock()
	local loop = duration + 0.7
	local conn: RBXScriptConnection
	conn = RunService.RenderStepped:Connect(function()
		if not vp.Parent then
			conn:Disconnect()
			return
		end
		if not rig then
			rig = IconRenderer.FreshRig()
			if not rig then
				return -- (the template hasn't replicated yet)
			end
			rig.model.Parent = vp
			local tr = IconRenderer.FreshRig()
			if tr then
				IconRenderer.MakeSilhouette(tr)
				PoseFK.Apply(tr, IconRenderer.SilhouettePose, CFrame.new(0, Body.RootHeight, targetZ) * CFrame.Angles(0, math.pi, 0))
				tr.model.Parent = vp
			end
		end
		local t = (os.clock() - start) % loop
		local tt = math.min(t, duration)
		local pose = fullPose(move, tt, used)
		local yaw = MovePool.SpinYaw(move, tt, first, last, duration)
		local low = move.low or 0
		local drop = Body.RootHeight * (1 - Config.Balance.CrouchHeight) * low
		local root = CFrame.new(0, Body.RootHeight - drop + hopHeight(move, tt, first), -travel(move, tt, first))
			* CFrame.Angles(0, math.rad(yaw), 0)
		PoseFK.Apply(rig :: PoseFK.Rig, pose, root)
	end)
end

-- The preview: a viewport on a sunburst well (the well takes the props; the viewport is
-- returned).
-- The move plays on a sunburst in its rarity's colour.
local function makePreview(props: { [string]: any }, color: Color3): ViewportFrame
	local well = UI.new("Frame", { Name = "Preview", BackgroundColor3 = color, BorderSizePixel = 0 })
	for k, v in props do
		if k ~= "Parent" then
			(well :: any)[k] = v
		end
	end
	UI.steelFrame(well, "Burst", 0.6)
	UI.tint(well, color)
	local vp = UI.new("ViewportFrame", {
		BackgroundTransparency = 1,
		Ambient = Color3.fromRGB(170, 170, 180),
		LightColor = Color3.fromRGB(255, 250, 240),
		LightDirection = Vector3.new(-1, -2, -1),
		BorderSizePixel = 0,
		Position = UDim2.fromOffset(5, 5),
		Size = UDim2.new(1, -10, 1, -10),
		Parent = well,
	}, { UI.corner(6) :: Instance })
	well.Parent = props.Parent
	return vp
end

-- Move cards (reel, grid and slots) ------------------------------------------------------------

-- The key a slot is on for the device in use (the touch hotbar has no keys: its slot number).
local function slotKey(i: number): string
	local key = Device.Label(`Slot{i}`)
	return if key ~= "" then key else tostring(i)
end

-- A locked move's card: a cool grey, so the owned ones' colours stand out.
local LOCKED = Color3.fromRGB(122, 132, 156)

-- A move's face on a card in its rarity's colour: its pose on a sunburst of the same colour, its
-- name in outlined white lettering, and a padlock over a locked one.
local function cardFace(c: GuiObject, id: string, locked: boolean?)
	local move = MovePool.ById[id]
	local color = if locked then LOCKED else colorOf(id)
	UI.steelFrame(c, "Rarity")
	UI.tint(c, color)
	local burst = UI.new("Frame", {
		Name = "Burst",
		BackgroundColor3 = color,
		BorderSizePixel = 0,
		Position = UDim2.fromOffset(8, 8),
		Size = UDim2.new(1, -16, 1, -32),
		Parent = c,
	})
	UI.steelFrame(burst, "Burst", 0.5)
	UI.tint(burst, color)
	local icon = IconRenderer.Create(Icons.For(move), {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(3, 3),
		Size = UDim2.new(1, -6, 1, -6),
		Parent = burst,
	})
	local name = UI.label(if move then move.name else id, {
		Name = "MoveName",
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 5, 1, -5),
		Size = UDim2.new(1, -10, 0, 18),
		TextSize = 13,
		Font = T.Title,
		TextTruncate = Enum.TextTruncate.AtEnd,
		TextXAlignment = Enum.TextXAlignment.Center,
		TextColor3 = T.Text,
		Parent = c,
	})
	UI.outline(name, 2)
	if locked then
		icon.ImageTransparency = 0.75
		UI.icon("Padlock", { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.new(0.5, 0, 0.5, -12), Size = UDim2.fromOffset(30, 30), Parent = c })
	end
end

-- A move card to press (it previews the move): a button that lights up and clicks.
local function moveButton(id: string, size: UDim2, parent: Instance, locked: boolean?): TextButton
	local c = UI.button("", { Name = `Move{id}`, Size = size, Parent = parent })
	cardFace(c, id, locked)
	return c
end

-- Spin reel ----------------------------------------------------------------------------------

local CARD_W, CARD_GAP = 110, 8
local REEL_PANEL = Vector2.new(720, 280)
-- The reel's visible width, px at the design size. (The reel's screen is scaled like the menu,
-- so its AbsoluteSize is in screen px while the strip moves in design px: the sum is done here.)
local REEL_W = REEL_PANEL.X - 48

local function spinReel(_ctx: Ctx, winner: string, done: () -> ())
	local playerGui = Players.LocalPlayer:WaitForChild("PlayerGui")
	-- a dim layer over everything behind: a screen of its own, not scaled, so it reaches every
	-- edge; the reel goes on another screen just above it (so nothing darkens the reel itself)
	local shade = UI.new("ScreenGui", {
		Name = "KD_Spin",
		ResetOnSpawn = false,
		IgnoreGuiInset = true,
		DisplayOrder = 30,
		Parent = playerGui,
	})
	local dim = UI.new("Frame", {
		BackgroundColor3 = Color3.new(0, 0, 0),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Size = UDim2.fromScale(1, 1),
		Active = true, -- (no clicks through to the menu while it rolls)
		Parent = shade,
	})
	TweenService:Create(dim, TweenInfo.new(0.25), { BackgroundTransparency = 0.45 }):Play()
	local screen = UI.new("ScreenGui", {
		Name = "KD_SpinReel",
		ResetOnSpawn = false,
		DisplayOrder = 31,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		Parent = playerGui,
	})
	UI.autoScale(screen)
	local panel = UI.new("Frame", {
		BackgroundColor3 = T.Panel,
		BorderSizePixel = 0,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(REEL_PANEL.X, REEL_PANEL.Y),
		Parent = screen,
	})
	UI.steelFrame(panel, "Panel", 0.8)
	local heading = UI.plate("MOVE SPIN", {
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 16),
		Size = UDim2.fromOffset(280, 44),
		Font = T.Fancy,
		TextSize = 20,
		Parent = panel,
	}, "Header")
	UI.goldText(heading)
	local holder = UI.new("Frame", {
		BackgroundColor3 = T.Bg,
		BorderSizePixel = 0,
		Position = UDim2.fromOffset(20, 70),
		Size = UDim2.new(1, -40, 0, 148),
		Parent = panel,
	})
	UI.steelFrame(holder, "Inset", 0.6)
	local window = UI.new("Frame", {
		BackgroundTransparency = 1,
		ClipsDescendants = true,
		Position = UDim2.fromOffset(4, 4),
		Size = UDim2.new(1, -8, 1, -8),
		Parent = holder,
	})
	local strip = UI.new("Frame", { BackgroundTransparency = 1, Size = UDim2.new(0, 0, 1, -12), Position = UDim2.fromOffset(0, 6), Parent = window })
	-- random cards, the winner near the end, a few more after it
	local count, winAt = 34, 30
	local rand = Random.new()
	for i = 1, count do
		local id = if i == winAt then winner else MovePool.List[rand:NextInteger(1, #MovePool.List)].id :: string
		local c = UI.new("Frame", {
			BackgroundColor3 = T.Panel2,
			BorderSizePixel = 0,
			Position = UDim2.fromOffset((i - 1) * (CARD_W + CARD_GAP), 0),
			Size = UDim2.new(0, CARD_W, 1, 0),
			Parent = strip,
		})
		cardFace(c, id)
	end
	UI.new("Frame", { -- the marker the winner lands under
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.fromScale(0.5, 0),
		Size = UDim2.new(0, 4, 1, 0),
		BackgroundColor3 = T.Accent,
		BorderSizePixel = 0,
		ZIndex = 5,
		Parent = window,
	})
	for _, edge in { 0, 1 } do -- little yellow pointers above and below the marker
		local tip = UI.new("Frame", {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, edge),
			Size = UDim2.fromOffset(14, 14),
			Rotation = 45,
			BackgroundColor3 = T.Accent,
			BorderSizePixel = 0,
			ZIndex = 6,
			Parent = window,
		}, { UI.stroke(T.Ink, 1) :: Instance })
		UI.corner(2).Parent = tip
	end
	local result = UI.label("", {
		Font = T.Title,
		TextSize = 22,
		TextXAlignment = Enum.TextXAlignment.Center,
		Position = UDim2.new(0, 0, 1, -52),
		Size = UDim2.new(1, 0, 0, 26),
		Parent = panel,
	})
	UI.outline(result, 3)
	-- land the winner's centre (a little off-centre at random) under the marker
	local winCenter = (winAt - 1) * (CARD_W + CARD_GAP) + CARD_W / 2 + rand:NextNumber(-CARD_W * 0.35, CARD_W * 0.35)
	local landAt = UDim2.fromOffset(REEL_W / 2 - winCenter, 6)
	local tween = TweenService:Create(strip, TweenInfo.new(4.2, Enum.EasingStyle.Quint, Enum.EasingDirection.Out), {
		Position = landAt,
	})
	-- Skip (the Skip Spin pass): cancels the roll, so the reel lands at once. Without the pass it
	-- shows a padlock and offers the pass; buying it mid-roll skips straight away.
	local passId = (Config.GamePasses :: any).SkipSpin or 0
	local ownsSkip = State.Profile ~= nil and State.Profile.passes ~= nil and State.Profile.passes.SkipSpin == true
	local landed = false
	local skip = UI.iconButton(if ownsSkip then "Next" else "Padlock", "SKIP", {
		Name = "SkipSpin",
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(1, -18, 1, -14),
		Size = UDim2.fromOffset(124, 40),
		TextSize = 18,
		Visible = ownsSkip or passId ~= 0,
		Parent = panel,
	})
	local function skipNow()
		if not landed then
			landed = true
			tween:Cancel() -- (Completed fires, and the code below lands the reel)
		end
	end
	skip.Activated:Connect(function()
		if ownsSkip then
			skipNow()
		elseif passId ~= 0 then
			Funnel.Step("SkipSpin", "Prompted")
			MarketplaceService:PromptGamePassPurchase(Players.LocalPlayer, passId)
		end
	end)
	local bought = MarketplaceService.PromptGamePassPurchaseFinished:Connect(function(who, id, didBuy)
		if who == Players.LocalPlayer and id == passId and didBuy then
			ownsSkip = true
			local icon = skip:FindFirstChild("Icon")
			if icon and icon:IsA("ImageLabel") then
				UI.setIcon(icon, "Next")
			end
			skipNow()
		end
	end)
	if not ownsSkip and passId ~= 0 then
		Funnel.Step("SkipSpin", "Offered")
	end
	-- a controller's A presses Skip while the reel rolls (the menu's selection comes back after)
	local wasSelected = GuiService.SelectedObject
	if Device.Kind() == "Gamepad" and skip.Visible then
		GuiService.SelectedObject = skip
	end
	Sfx.Play("Roll")
	tween:Play()
	-- a tick each time a card crosses the marker (rising a little as the reel slows)
	local lastCard = -1
	local ticker = RunService.RenderStepped:Connect(function()
		local under = (REEL_W / 2 - strip.Position.X.Offset) // (CARD_W + CARD_GAP)
		if under ~= lastCard then
			if lastCard >= 0 then
				Sfx.Play("Tick", { volume = 0.7, pitch = 1 + math.clamp(under / winAt, 0, 1) * 0.15 })
			end
			lastCard = under
		end
	end)
	if tween.PlaybackState == Enum.PlaybackState.Playing then
		tween.Completed:Wait()
	end
	landed = true
	ticker:Disconnect()
	bought:Disconnect()
	strip.Position = landAt
	skip.Visible = false
	if GuiService.SelectedObject == skip then
		GuiService.SelectedObject = if wasSelected and wasSelected.Parent then wasSelected else nil
	end
	local move = MovePool.ById[winner]
	result.Text = `NEW MOVE: {if move then move.name else winner} · {rarityOf(winner)}`
	result.TextColor3 = colorOf(winner)
	Sfx.Reward(rarityOf(winner))
	MovesPanel.Won:Fire(winner)
	task.wait(1.4)
	TweenService:Create(dim, TweenInfo.new(0.2), { BackgroundTransparency = 1 }):Play()
	UI.fadeOut(panel, 0.2)
	task.wait(0.2)
	screen:Destroy()
	shade:Destroy()
	done()
end

-- The tab ------------------------------------------------------------------------------------

function MovesPanel.Busy(): boolean
	return spinning
end

local function heading(text: string, y: number, parent: Instance)
	local l = UI.label(text, { Font = T.Title, TextSize = 15, Position = UDim2.fromOffset(2, y), Size = UDim2.new(1, -2, 0, 18), Parent = parent })
	UI.goldText(l)
end

function MovesPanel.Render(frame: Frame, ctx: Ctx)
	local p = State.Profile
	if not p then
		return
	end
	-- (a touch screen gets thumb-sized buttons and cards)
	local big = Device.Kind() == "Touch"
	local owned = 0
	for _ in p.ownedMoves or {} do
		owned += 1
	end

	-- left: equipped keys + collection; right: preview + spin, on a slate card
	local left = UI.new("Frame", { BackgroundTransparency = 1, Size = UDim2.new(0.58, -6, 1, 0), Parent = frame })
	local right = UI.new("Frame", {
		Name = "Preview",
		BackgroundColor3 = T.Panel,
		BorderSizePixel = 0,
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -2, 0, 2),
		Size = UDim2.new(0.42, -8, 1, -4),
		Parent = frame,
	})
	UI.steelFrame(right, "Card", 0.5)
	UI.pad(14).Parent = right

	heading("EQUIPPED", 0, left)
	local slotH = if big then 108 else 96
	local slotRow = UI.new("Frame", { BackgroundTransparency = 1, Position = UDim2.fromOffset(0, 22), Size = UDim2.new(1, 0, 0, slotH), Parent = left })
	for i = 1, Config.HotbarSlots do
		local id = p.slots[i]
		local x = UDim2.new((i - 1) / Config.HotbarSlots, 3, 0, 0)
		local size = UDim2.new(1 / Config.HotbarSlots, -6, 1, 0)
		local holder: GuiObject
		if type(id) == "string" and MovePool.ById[id] then
			local c = moveButton(id, size, slotRow)
			c.Name = `Slot{i}`
			c.Position = x
			c.Activated:Connect(function()
				selected = id
				MovesPanel.Rerender()
			end)
			holder = c
		else
			local empty = UI.new("Frame", { BackgroundColor3 = T.Bg, BorderSizePixel = 0, Position = x, Size = size, Parent = slotRow })
			UI.steelFrame(empty, "Inset", 0.6)
			UI.label("empty", { Size = UDim2.fromScale(1, 1), TextXAlignment = Enum.TextXAlignment.Center, TextColor3 = T.Sub, TextSize = 13, Parent = empty })
			holder = empty
		end
		UI.keycap(slotKey(i), {
			Position = UDim2.fromOffset(7, 7),
			Size = UDim2.fromOffset(22, 20),
			TextSize = 13,
			ZIndex = 3,
			Parent = holder,
		})
	end

	local gridTop = 22 + slotH + 10
	heading(`COLLECTION  {owned}/{#MovePool.List}`, gridTop, left)
	local grid = UI.scroll({ Selectable = false, Position = UDim2.fromOffset(0, gridTop + 22), Size = UDim2.new(1, 0, 1, -(gridTop + 22)), Parent = left })
	UI.new("UIPadding", { PaddingLeft = UDim.new(0, 2), PaddingTop = UDim.new(0, 2), PaddingBottom = UDim.new(0, 4), Parent = grid })
	local cell = if big then Vector2.new(96, 108) else Vector2.new(84, 96)
	UI.new("UIGridLayout", {
		CellSize = UDim2.fromOffset(cell.X, cell.Y),
		CellPadding = UDim2.fromOffset(6, 6),
		SortOrder = Enum.SortOrder.LayoutOrder,
		Parent = grid,
	})
	local ids: { string } = {}
	for _, m in MovePool.List do
		table.insert(ids, m.id :: string)
	end
	table.sort(ids, function(a, b)
		local oa, ob = owns(p, a), owns(p, b)
		if oa ~= ob then
			return oa
		end
		local ra, rb = RARITY_ORDER[rarityOf(a)], RARITY_ORDER[rarityOf(b)]
		if ra ~= rb then
			return ra > rb
		end
		return (MovePool.ById[a].name :: string) < (MovePool.ById[b].name :: string)
	end)
	for i, id in ids do
		local locked = not owns(p, id)
		local c = moveButton(id, UDim2.fromOffset(cell.X, cell.Y), grid, locked)
		c.LayoutOrder = i
		c.Activated:Connect(function()
			selected = id
			MovesPanel.Rerender()
		end)
	end

	-- right, from the bottom up: the spin (and the way to the shop), the keys, the move's details,
	-- and the preview in what's left
	if not selected or not MovePool.ById[selected] then
		selected = (type(p.slots[1]) == "string" and MovePool.ById[p.slots[1]] and p.slots[1]) or nil
	end
	local spinH = if big then 68 else 46
	local spinRows = if big then spinH else spinH + 6 + 30
	local spinBtn = UI.iconButton("Spin", `SPIN  ({p.spins or 0} left)`, {
		Name = "Spin",
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 0, 1, if big then 0 else -36),
		Size = UDim2.new(1, if big then -(spinH + 6) else 0, 0, spinH),
		Font = T.Title,
		TextSize = if big then 21 else 18,
		Sound = false, -- (the reel has its own sounds)
		Role = if (p.spins or 0) > 0 then "Go" else nil,
		Parent = right,
	})
	local function shop()
		ctx.openTab("Shop")
	end
	if big then
		UI.iconButton("Shop", "", { Name = "GetSpins", AnchorPoint = Vector2.new(1, 1), Position = UDim2.fromScale(1, 1), Size = UDim2.fromOffset(spinH, spinH), Parent = right }, shop)
	else
		UI.iconButton("Shop", "Get more spins", {
			Name = "GetSpins",
			AnchorPoint = Vector2.new(0, 1),
			Position = UDim2.new(0, 0, 1, 0),
			Size = UDim2.new(1, 0, 0, 30),
			TextSize = 13,
			Parent = right,
		}, shop)
	end
	spinBtn.Activated:Connect(function()
		if spinning then
			return
		end
		if (p.spins or 0) <= 0 then
			ctx.toast(`No Move spins. Level up, go on a killstreak ({Config.StreakFirst} in a row) or get more in the Shop.`, T.Bad)
			Sfx.Play("Error")
			return
		end
		spinning = true
		spinBtn.Text = "Spinning..."
		local r = ctx.invoke("SpinMove")
		if not r.ok then
			spinning = false
			ctx.toast(r.reason or "Spin failed.", T.Bad)
			Sfx.Play("Error")
			MovesPanel.Rerender()
			return
		end
		if not r.id then
			spinning = false
			ctx.toast(`You own every move! +{r.cash or 0} Cash instead.`, T.Good)
			Sfx.Play("Purchase")
			MovesPanel.Rerender()
			return
		end
		spinReel(ctx, r.id, function()
			spinning = false
			selected = r.id
			if r.slot then
				ctx.toast(`Equipped on {slotKey(r.slot)}.`, T.Good)
			end
			MovesPanel.Rerender()
		end)
	end)

	local id = selected
	if not id then
		UI.label("Spin to win your first move, then pick it here to watch it and put it on a key.", {
			TextWrapped = true,
			TextColor3 = T.Sub,
			TextSize = 14,
			Size = UDim2.new(1, 0, 0, 60),
			Parent = right,
		})
		return
	end
	local move = MovePool.ById[id]
	local keysH = if big then 68 else 34
	local INFO_H = 94
	local keysAt = spinRows + 8
	local infoAt = keysAt + keysH + 8
	-- (a phone on its side is too short for the preview over the words: it goes beside them)
	local layer = frame:FindFirstAncestorWhichIsA("LayerCollector")
	local side = big and layer ~= nil and layer.AbsoluteSize.Y / UI.screenScale() < 720
	local vp, info
	if side then
		vp = makePreview({ Size = UDim2.new(0.5, -4, 1, -infoAt), Parent = right }, colorOf(id))
		info = UI.new("Frame", {
			BackgroundTransparency = 1,
			Position = UDim2.new(0.5, 4, 0, 0),
			Size = UDim2.new(0.5, -4, 1, -infoAt),
			Parent = right,
		})
	else
		vp = makePreview({ Size = UDim2.new(1, 0, 1, -(infoAt + INFO_H + 8)), Parent = right }, colorOf(id))
		info = UI.new("Frame", {
			BackgroundTransparency = 1,
			AnchorPoint = Vector2.new(0, 1),
			Position = UDim2.new(0, 0, 1, -infoAt),
			Size = UDim2.new(1, 0, 0, INFO_H),
			Parent = right,
		})
	end
	playPreview(vp, move)
	local nameLabel = UI.label(move.name, { Font = T.Title, TextSize = 20, Size = UDim2.new(1, 0, 0, 22), TextTruncate = Enum.TextTruncate.AtEnd, Parent = info })
	UI.goldText(nameLabel)
	local rarity = UI.label(rarityOf(id):upper(), { Font = T.Title, TextSize = 13, TextColor3 = colorOf(id), Position = UDim2.fromOffset(0, 22), Size = UDim2.new(1, 0, 0, 16), Parent = info })
	UI.outline(rarity, 2)
	local stats = MoveMath.Analyze(move)
	local extra = {}
	if move.trip then
		table.insert(extra, "trips")
	end
	if (move.lunge or 0) >= 30 then
		table.insert(extra, "charge")
	end
	if move.hop then
		table.insert(extra, "airborne")
	end
	if move.spin then
		table.insert(extra, "spin")
	end
	UI.label(MovePool.Desc[id] or "", {
		TextWrapped = true,
		TextSize = 13,
		TextColor3 = T.Text,
		TextYAlignment = Enum.TextYAlignment.Top,
		Position = UDim2.fromOffset(0, 40),
		Size = if side then UDim2.new(1, 0, 1, -76) else UDim2.new(1, 0, 0, 34),
		Parent = info,
	})
	UI.label(
		string.format("%.2fs · cooldown %.1fs%s", stats.duration, move.cooldown or 0, if #extra > 0 then " · " .. table.concat(extra, ", ") else ""),
		{
			TextSize = 12,
			TextColor3 = T.Sub,
			TextWrapped = side,
			TextYAlignment = Enum.TextYAlignment.Bottom,
			AnchorPoint = Vector2.new(0, 1),
			Position = if side then UDim2.fromScale(0, 1) else UDim2.fromOffset(0, 92),
			Size = UDim2.new(1, 0, 0, if side then 32 else 16),
			Parent = info,
		}
	)
	local keys = UI.new("Frame", {
		Name = "Keys",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 0, 1, -keysAt),
		Size = UDim2.new(1, 0, 0, keysH),
		Parent = right,
	})
	if owns(p, id) then
		local kind = Device.Kind()
		UI.label(if kind == "Touch" then "Slot" elseif kind == "Gamepad" then "Button" else "Key", {
			Size = UDim2.new(0, 48, 1, 0),
			TextSize = 13,
			TextColor3 = T.Sub,
			Parent = keys,
		})
		local slots = UI.new("Frame", {
			BackgroundTransparency = 1,
			Position = UDim2.fromOffset(50, 0),
			Size = UDim2.new(1, -50, 1, 0),
			Parent = keys,
		}, { UI.list(Enum.FillDirection.Horizontal, 6) :: Instance })
		for slot = 1, Config.HotbarSlots do
			local on = p.slots[slot] == id
			local b = UI.button(slotKey(slot), {
				Name = `Key{slot}`,
				Size = UDim2.new(1 / Config.HotbarSlots, -5, 1, 0),
				Font = T.Title,
				TextSize = if big then 24 else 17,
				LayoutOrder = slot,
				Parent = slots,
			}, function()
				local r = ctx.invoke("EquipSlot", slot, if on then "" else id)
				if not r.ok then
					ctx.toast(r.reason or "Failed.", T.Bad)
					Sfx.Play("Error")
				elseif not on then
					Sfx.Play("Equip")
					MovesPanel.Equipped:Fire(id, slot)
				end
			end)
			if on then
				UI.accent(b)
			end
		end
	else
		UI.icon("Padlock", { AnchorPoint = Vector2.new(0, 0.5), Position = UDim2.fromScale(0, 0.5), Size = UDim2.fromOffset(24, 24), Parent = keys })
		UI.label("Locked: win it from a spin.", { Position = UDim2.fromOffset(30, 0), Size = UDim2.new(1, -30, 1, 0), TextSize = 13, TextColor3 = T.Sub, Parent = keys })
	end
end

-- Set by Menu: draws the tab again.
MovesPanel.Rerender = function() end

return MovesPanel

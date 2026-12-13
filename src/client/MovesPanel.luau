--!strict
-- Menu > Moves: the four equipped moves (R / T / C / X), the Move spin and the collection of
-- every pool move (shared/MovePool). A spin rolls a reel of move cards that slows onto the move
-- the server picked, then the move plays in the preview. Any owned move can be previewed and
-- put on a key; locked ones show greyed out. During a spin the whole screen behind the reel
-- dims (its own ScreenGui above the menu); the reel itself stays bright and ticks as each card
-- passes the marker.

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
	floor.Color = Color3.fromRGB(70, 74, 86)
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

local function makeViewport(props: { [string]: any }): ViewportFrame
	local vp = UI.new("ViewportFrame", {
		BackgroundColor3 = Color3.fromRGB(40, 44, 56),
		Ambient = Color3.fromRGB(170, 170, 180),
		LightColor = Color3.fromRGB(255, 250, 240),
		LightDirection = Vector3.new(-1, -2, -1),
		BorderSizePixel = 0,
	})
	for k, v in props do
		if k ~= "Parent" then
			(vp :: any)[k] = v
		end
	end
	UI.corner(8).Parent = vp
	vp.Parent = props.Parent
	return vp
end

-- Move card (reel, grid and slots) ---------------------------------------------------------------

local function moveCard(id: string, size: UDim2, parent: Instance, locked: boolean?): TextButton
	local move = MovePool.ById[id]
	local c = UI.new("TextButton", {
		AutoButtonColor = not locked,
		BackgroundColor3 = T.Panel2,
		Text = "",
		Size = size,
		BorderSizePixel = 0,
		Parent = parent,
	})
	UI.corner(8).Parent = c
	UI.stroke(if locked then T.Panel else colorOf(id), 2).Parent = c
	local icon = IconRenderer.Create(Icons.For(move), {
		Position = UDim2.fromOffset(4, 4),
		Size = UDim2.new(1, -8, 1, -26),
		Parent = c,
	})
	UI.corner(6).Parent = icon
	if locked then
		icon.ImageTransparency = 0.75
		icon.BackgroundTransparency = 0.6
	end
	UI.label(if move then move.name else id, {
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 4, 1, -2),
		Size = UDim2.new(1, -8, 0, 20),
		TextSize = 11,
		Font = T.Bold,
		TextScaled = false,
		TextTruncate = Enum.TextTruncate.AtEnd,
		TextXAlignment = Enum.TextXAlignment.Center,
		TextColor3 = if locked then T.Sub else colorOf(id),
		Parent = c,
	})
	return c
end

-- Spin reel ----------------------------------------------------------------------------------

local CARD_W, CARD_GAP = 110, 8

local function spinReel(_ctx: Ctx, winner: string, done: () -> ())
	-- its own screen above the menu: a dim layer over everything behind, the reel on top of it
	-- (a sibling, so nothing darkens the reel itself)
	local screen = UI.new("ScreenGui", {
		Name = "KD_Spin",
		ResetOnSpawn = false,
		IgnoreGuiInset = true,
		DisplayOrder = 30,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		Parent = Players.LocalPlayer:WaitForChild("PlayerGui"),
	})
	local overlay = screen
	local dim = UI.new("Frame", {
		BackgroundColor3 = Color3.new(0, 0, 0),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Size = UDim2.fromScale(1, 1),
		ZIndex = 1,
		Parent = screen,
	})
	TweenService:Create(dim, TweenInfo.new(0.25), { BackgroundTransparency = 0.45 }):Play()
	local panel = UI.panel({
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.new(0.6, 0, 0, 250),
		ZIndex = 2,
		Parent = overlay,
	})
	UI.goldFrame(panel, 3)
	UI.new("UISizeConstraint", { MinSize = Vector2.new(520, 250), MaxSize = Vector2.new(900, 250), Parent = panel })
	local heading = UI.label("MOVE SPIN", {
		Font = T.Fancy,
		TextSize = 30,
		TextXAlignment = Enum.TextXAlignment.Center,
		Position = UDim2.fromOffset(0, 10),
		Size = UDim2.new(1, 0, 0, 32),
		Parent = panel,
	})
	UI.goldText(heading)
	local window = UI.new("Frame", {
		BackgroundColor3 = Color3.fromRGB(16, 13, 12),
		ClipsDescendants = true,
		Position = UDim2.fromOffset(16, 52),
		Size = UDim2.new(1, -32, 0, 140),
		Parent = panel,
	})
	UI.corner(8).Parent = window
	local strip = UI.new("Frame", { BackgroundTransparency = 1, Size = UDim2.new(0, 0, 1, -12), Position = UDim2.fromOffset(0, 6), Parent = window })
	-- random cards, the winner near the end, a few more after it
	local count, winAt = 34, 30
	local rand = Random.new()
	for i = 1, count do
		local id = if i == winAt then winner else MovePool.List[rand:NextInteger(1, #MovePool.List)].id :: string
		local c = moveCard(id, UDim2.new(0, CARD_W, 1, 0), strip)
		c.Position = UDim2.fromOffset((i - 1) * (CARD_W + CARD_GAP), 0)
		c.AutoButtonColor = false
	end
	UI.new("Frame", { -- the marker the winner lands under
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.fromScale(0.5, 0),
		Size = UDim2.new(0, 4, 1, 0),
		BackgroundColor3 = T.Accent2,
		BorderSizePixel = 0,
		ZIndex = 5,
		Parent = window,
	})
	for _, edge in { 0, 1 } do -- little gold pointers above and below the marker
		local tip = UI.new("Frame", {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, edge),
			Size = UDim2.fromOffset(14, 14),
			Rotation = 45,
			BackgroundColor3 = T.Accent2,
			BorderSizePixel = 0,
			ZIndex = 6,
			Parent = window,
		})
		UI.corner(2).Parent = tip
	end
	local result = UI.label("", {
		Font = T.Title,
		TextSize = 20,
		TextXAlignment = Enum.TextXAlignment.Center,
		Position = UDim2.new(0, 0, 1, -50),
		Size = UDim2.new(1, 0, 0, 24),
		Parent = panel,
	})
	-- land the winner's centre (a little off-centre at random) under the marker
	local winCenter = (winAt - 1) * (CARD_W + CARD_GAP) + CARD_W / 2 + rand:NextNumber(-CARD_W * 0.35, CARD_W * 0.35)
	local function finalX(): number
		return window.AbsoluteSize.X / 2 - winCenter
	end
	local tween = TweenService:Create(strip, TweenInfo.new(4.2, Enum.EasingStyle.Quint, Enum.EasingDirection.Out), {
		Position = UDim2.fromOffset(finalX(), 6),
	})
	Sfx.Play("Roll")
	tween:Play()
	-- a tick each time a card crosses the marker (rising a little as the reel slows)
	local lastCard = -1
	local ticker = RunService.RenderStepped:Connect(function()
		local under = (window.AbsoluteSize.X / 2 - strip.Position.X.Offset) // (CARD_W + CARD_GAP)
		if under ~= lastCard then
			if lastCard >= 0 then
				Sfx.Play("Tick", { volume = 0.7, pitch = 1 + math.clamp(under / winAt, 0, 1) * 0.15 })
			end
			lastCard = under
		end
	end)
	tween.Completed:Wait()
	ticker:Disconnect()
	local move = MovePool.ById[winner]
	result.Text = `NEW MOVE: {if move then move.name else winner} · {rarityOf(winner)}`
	result.TextColor3 = colorOf(winner)
	Sfx.Reward(rarityOf(winner))
	MovesPanel.Won:Fire(winner)
	task.wait(1.4)
	TweenService:Create(dim, TweenInfo.new(0.2), { BackgroundTransparency = 1 }):Play()
	task.wait(0.2)
	screen:Destroy()
	done()
end

-- The tab ------------------------------------------------------------------------------------

local KEYS = Styles.SlotKeys

function MovesPanel.Busy(): boolean
	return spinning
end

function MovesPanel.Render(frame: Frame, ctx: Ctx)
	local p = State.Profile
	if not p then
		return
	end
	local owned = 0
	for _ in p.ownedMoves or {} do
		owned += 1
	end

	-- left: equipped keys + collection; right: preview + spin
	local left = UI.new("Frame", { BackgroundTransparency = 1, Size = UDim2.new(0.58, -6, 1, 0), Parent = frame })
	local right = UI.panel({ AnchorPoint = Vector2.new(1, 0), Position = UDim2.fromScale(1, 0), Size = UDim2.new(0.42, -6, 1, 0), BackgroundColor3 = T.Panel2, Parent = frame })
	UI.pad(10).Parent = right

	UI.label("EQUIPPED", { Font = T.Title, TextSize = 14, TextColor3 = T.Sub, Size = UDim2.new(1, 0, 0, 18), Parent = left })
	local slotRow = UI.new("Frame", { BackgroundTransparency = 1, Position = UDim2.fromOffset(0, 20), Size = UDim2.new(1, 0, 0, 96), Parent = left })
	for i = 1, Config.HotbarSlots do
		local id = p.slots[i]
		local x = UDim2.new((i - 1) / Config.HotbarSlots, 3, 0, 0)
		local size = UDim2.new(1 / Config.HotbarSlots, -6, 1, 0)
		local holder: GuiObject
		if type(id) == "string" and MovePool.ById[id] then
			local c = moveCard(id, size, slotRow)
			c.Position = x
			c.Activated:Connect(function()
				selected = id
				MovesPanel.Rerender()
			end)
			holder = c
		else
			local empty = UI.new("Frame", { BackgroundColor3 = T.Panel, Position = x, Size = size, Parent = slotRow })
			UI.corner(8).Parent = empty
			UI.stroke(T.Panel2, 1).Parent = empty
			UI.label("empty", { Size = UDim2.fromScale(1, 1), TextXAlignment = Enum.TextXAlignment.Center, TextColor3 = T.Sub, TextSize = 13, Parent = empty })
			holder = empty
		end
		local key = UI.label(KEYS[i] or tostring(i), {
			Position = UDim2.fromOffset(6, 4),
			Size = UDim2.fromOffset(22, 22),
			BackgroundTransparency = 0,
			BackgroundColor3 = T.Accent,
			TextColor3 = T.Bg,
			Font = T.Title,
			TextSize = 14,
			TextXAlignment = Enum.TextXAlignment.Center,
			ZIndex = 3,
			Parent = holder,
		})
		UI.corner(6).Parent = key
	end

	UI.label(`COLLECTION  {owned}/{#MovePool.List}`, { Font = T.Title, TextSize = 14, TextColor3 = T.Sub, Position = UDim2.fromOffset(0, 124), Size = UDim2.new(1, 0, 0, 18), Parent = left })
	local grid = UI.scroll({ Position = UDim2.fromOffset(0, 146), Size = UDim2.new(1, 0, 1, -146), Parent = left })
	UI.new("UIGridLayout", {
		CellSize = UDim2.fromOffset(84, 96),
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
		local c = moveCard(id, UDim2.fromOffset(84, 96), grid, locked)
		c.LayoutOrder = i
		c.Activated:Connect(function()
			selected = id
			MovesPanel.Rerender()
		end)
	end

	-- preview
	if not selected or not MovePool.ById[selected] then
		selected = (type(p.slots[1]) == "string" and MovePool.ById[p.slots[1]] and p.slots[1]) or nil
	end
	local spinBtn = UI.button(`🎰  SPIN  ({p.spins or 0} left)`, {
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 0, 1, -34),
		Size = UDim2.new(1, 0, 0, 44),
		Font = T.Title,
		TextSize = 18,
		Sound = false, -- (the reel has its own sounds)
		Parent = right,
	})
	if (p.spins or 0) > 0 then
		UI.accent(spinBtn)
	end
	UI.button("Get more spins", {
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 0, 1, 0),
		Size = UDim2.new(1, 0, 0, 28),
		TextSize = 13,
		Parent = right,
	}, function()
		ctx.openTab("Shop")
	end)
	spinBtn.Activated:Connect(function()
		if spinning then
			return
		end
		if (p.spins or 0) <= 0 then
			ctx.toast(`No Move spins. Level up, go on a killstreak ({Config.StreakFirst} in a row) or get more in the Shop.`, T.Bad)
			return
		end
		spinning = true
		spinBtn.Text = "Spinning..."
		local r = ctx.invoke("SpinMove")
		if not r.ok then
			spinning = false
			ctx.toast(r.reason or "Spin failed.", T.Bad)
			MovesPanel.Rerender()
			return
		end
		if not r.id then
			spinning = false
			ctx.toast(`You own every move! +{r.cash or 0} Cash instead.`, T.Good)
			MovesPanel.Rerender()
			return
		end
		spinReel(ctx, r.id, function()
			spinning = false
			selected = r.id
			if r.slot then
				ctx.toast(`Equipped on {KEYS[r.slot] or r.slot}.`, T.Good)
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
	local vp = makeViewport({ Size = UDim2.new(1, 0, 0.5, 0), Parent = right })
	playPreview(vp, move)
	local info = UI.new("Frame", { BackgroundTransparency = 1, Position = UDim2.new(0, 0, 0.5, 6), Size = UDim2.new(1, 0, 0.5, -90), Parent = right })
	UI.label(move.name, { Font = T.Title, TextSize = 18, Size = UDim2.new(1, 0, 0, 22), Parent = info })
	UI.label(rarityOf(id):upper(), { Font = T.Bold, TextSize = 12, TextColor3 = colorOf(id), Position = UDim2.fromOffset(0, 22), Size = UDim2.new(1, 0, 0, 16), Parent = info })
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
		Size = UDim2.new(1, 0, 0, 34),
		Parent = info,
	})
	UI.label(
		string.format("%.2fs · cooldown %.1fs%s", stats.duration, move.cooldown or 0, if #extra > 0 then " · " .. table.concat(extra, ", ") else ""),
		{ TextSize = 12, TextColor3 = T.Sub, Position = UDim2.fromOffset(0, 76), Size = UDim2.new(1, 0, 0, 16), Parent = info }
	)
	local keys = UI.new("Frame", {
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 0, 1, -84),
		Size = UDim2.new(1, 0, 0, 32),
		Parent = right,
	}, { UI.list(Enum.FillDirection.Horizontal, 6) :: Instance })
	if owns(p, id) then
		UI.label("Key", { Size = UDim2.fromOffset(30, 32), TextSize = 13, TextColor3 = T.Sub, Parent = keys })
		for slot = 1, Config.HotbarSlots do
			local on = p.slots[slot] == id
			local b = UI.button(KEYS[slot] or tostring(slot), { Size = UDim2.fromOffset(40, 32), Parent = keys }, function()
				local r = ctx.invoke("EquipSlot", slot, if on then "" else id)
				if not r.ok then
					ctx.toast(r.reason or "Failed.", T.Bad)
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
		UI.label("Locked: win it from a spin.", { Size = UDim2.new(1, 0, 0, 32), TextSize = 13, TextColor3 = T.Sub, Parent = keys })
	end
end

-- Set by Menu: draws the tab again.
MovesPanel.Rerender = function() end

return MovesPanel

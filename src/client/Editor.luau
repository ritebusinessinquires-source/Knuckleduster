--!strict
-- Keyframe move editor. Pose a copy of your fighter on a pedestal (click a limb, drag to rotate
-- its joint, or use the steppers), arrange keyframes on the timeline, mark the active window,
-- preview with a ghost trail of the striking limb, then test in Training or save. Every edit is
-- checked by the same MoveValidator the server uses, so problems show inline before saving.
-- "Start from a class move" loads an editable copy of any class's preset (saving adds it to your
-- library as your own). Joints a move never moves off the stance aren't saved, so in a fight
-- the arm or leg it doesn't use does what it normally does (hangs, guards, steps), exactly like
-- the class moves.

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Body = require(Shared.Body)
local Config = require(Shared.Config)
local JointLimits = require(Shared.JointLimits)
local MoveDraft = require(Shared.MoveDraft)
local MoveMath = require(Shared.MoveMath)
local MoveRunner = require(Shared.MoveRunner)
local MoveValidator = require(Shared.MoveValidator)
local PoseFK = require(Shared.PoseFK)
local Icons = require(Shared.Icons)
local Remotes = require(Shared.Remotes)
local Styles = require(Shared.Styles)
local Types = require(Shared.Types)

local FighterController = require(script.Parent.FighterController)
local IconRenderer = require(script.Parent.IconRenderer)
local State = require(script.Parent.State)
local UI = require(script.Parent.UI)

type Move = Types.Move
type Pose = Types.Pose

local Editor = {}

local player = Players.LocalPlayer
local T = UI.Theme
local V = Config.Validation

Editor.Toast = function(_text: string, _color: Color3?) end
Editor.OnClosed = function() end

type DraftKf = { t: number, pose: Pose, active: boolean, strength: number, ease: string }
type Draft = { id: string?, code: string?, name: string, hand: string, striker: string?, cooldown: number, lunge: number, icon: string?, keyframes: { DraftKf } }

local draft: Draft
local stanceFill: Pose = {} -- what fromMove filled the joints the source move doesn't key with
local selKf = 1
local selJoint = "RightShoulder"
local playing: { start: number, speed: number }? = nil
local showTrail = true
local dirty = true

-- UI refs
local gui: ScreenGui
local vp: ViewportFrame
local world: WorldModel
local cam: Camera
local timeline: Frame
local track: Frame
local propsPanel: Frame
local statusLabel: TextLabel
local statsLabel: TextLabel
local nameBox: TextBox
local jointLabel: TextLabel
local refreshers: { () -> () } = {}
local openIconPicker: () -> ()

-- Viewport dummy --------------------------------------------------------------------------

local dummy: Model? = nil
local trailFolder: Folder
local viewYaw = 200
local viewDist = 10

local JOINT_FOR_PART: { [string]: string } = {
	RightUpperArm = "RightShoulder",
	RightLowerArm = "RightElbow",
	LeftUpperArm = "LeftShoulder",
	LeftLowerArm = "LeftElbow",
	RightUpperLeg = "RightHip",
	RightLowerLeg = "RightKnee",
	LeftUpperLeg = "LeftHip",
	LeftLowerLeg = "LeftKnee",
}

local JOINT_NAMES: { [string]: string } = {
	RightShoulder = "R Shoulder",
	RightElbow = "R Elbow",
	LeftShoulder = "L Shoulder",
	LeftElbow = "L Elbow",
	RightHip = "R Hip",
	RightKnee = "R Knee",
	LeftHip = "L Hip",
	LeftKnee = "L Knee",
}

local STRIKER_PART = { Left = "LeftLowerArm", Right = "RightLowerArm", Kick = "RightLowerLeg", Head = "Head", Torso = "UpperTorso" }

local fkRig: PoseFK.Rig? = nil

local function buildDummy()
	if dummy then
		dummy:Destroy()
		dummy = nil
	end
	fkRig = nil
	local char = player.Character
	if not char then
		return
	end
	char.Archivable = true
	local clone = char:Clone()
	char.Archivable = false
	if not clone then
		return
	end
	for _, d in clone:GetDescendants() do
		if d:IsA("BasePart") then
			d.CollisionGroup = "Default" -- so clicks (raycasts) find the pedestal copy's limbs
		end
	end
	fkRig = PoseFK.Prepare(clone)
	clone.Parent = world
	dummy = clone
end

local function applyPose(pose: Pose)
	if fkRig then
		PoseFK.Apply(fkRig, pose, CFrame.new(0, Body.RootHeight, 0))
	end
end

-- Draft helpers ---------------------------------------------------------------------------

local function baseStance(): Pose
	local styleId = (player.Character and player.Character:GetAttribute("Style") or Styles.Default) :: string
	local style = Styles.ById[styleId] or Styles.ById[Styles.Default]
	local pose: Pose = {}
	for _, j in JointLimits.Joints do
		pose[j] = style.stance[j] or Styles.LegRest[j] or Vector3.zero
	end
	return pose
end

-- The draft as a Move. Joints still at the stance they were filled with in every keyframe are
-- left out (the move doesn't use them: MoveDraft), unless `full` (the editor's own preview poses
-- the whole dummy).
local function toMove(full: boolean?): Move
	local keep: { [string]: boolean }? = nil
	if not full then
		local poses: { Pose } = {}
		for _, k in draft.keyframes do
			table.insert(poses, k.pose)
		end
		keep = MoveDraft.Used(poses, stanceFill, draft.hand)
	end
	local kfs = {}
	for _, k in draft.keyframes do
		local pose: Pose = {}
		for j, v in k.pose do
			if not keep or keep[j] then
				pose[j] = v
			end
		end
		table.insert(kfs, { t = k.t, pose = pose, active = k.active, strength = k.strength, ease = k.ease :: any })
	end
	return {
		id = draft.id or "",
		name = draft.name,
		author = player.UserId,
		hand = draft.hand :: any,
		striker = draft.striker :: any,
		keyframes = kfs,
		cooldown = draft.cooldown,
		version = Config.SchemaVersion,
		lunge = if draft.lunge ~= 0 then draft.lunge else nil,
		code = draft.code,
		icon = draft.icon,
	}
end

local function fromMove(move: Move?): Draft
	local src = move
	if not src then
		local style = Styles.ById[(player.Character and player.Character:GetAttribute("Style") or Styles.Default) :: string] or Styles.ById[Styles.Default]
		src = style.moves[style.bindings.Basic2]
	end
	local m = src :: Move
	local stance = baseStance()
	stanceFill = stance
	local filled = MoveDraft.Fill(m, stance)
	local kfs: { DraftKf } = {}
	for i, k in m.keyframes do
		table.insert(kfs, { t = k.t, pose = filled[i], active = k.active == true, strength = k.strength or 1, ease = k.ease or "Sine" })
	end
	local isOwn = move ~= nil and move.author == player.UserId and State.Profile ~= nil and State.Profile.moves[move.id] ~= nil
	return {
		id = if isOwn then move.id else nil,
		code = if isOwn then move.code else nil,
		name = if move then move.name else "My Move",
		hand = m.hand,
		striker = m.striker,
		cooldown = m.cooldown,
		lunge = m.lunge or 0,
		icon = Icons.For(m),
		keyframes = kfs,
	}
end

local function duration(): number
	return draft.keyframes[#draft.keyframes].t
end

local lastRefresh = 0
local refreshPending = false

local function refreshNow()
	refreshPending = false
	lastRefresh = os.clock()
	dirty = true
	for _, fn in refreshers do
		fn()
	end
end

-- Heavy work (validation, timeline, trail) runs at most ~10 times a second while dragging.
local function changed()
	if os.clock() - lastRefresh > 0.1 then
		refreshNow()
	else
		refreshPending = true
	end
end

-- Ghost trail -----------------------------------------------------------------------------

local function rebuildTrail()
	trailFolder:ClearAllChildren()
	if not showTrail or not dummy then
		return
	end
	local move = toMove(true)
	local strikerName = STRIKER_PART[draft.striker or draft.hand] or "RightLowerArm"
	local part = dummy:FindFirstChild(strikerName)
	if not part or not part:IsA("BasePart") then
		return
	end
	local dur = duration()
	local prev: Vector3? = nil
	local step = 1 / 30
	local t = 0
	while t <= dur + 1e-6 do
		local pose, _, live = MoveRunner.Sample(move, t)
		applyPose(pose)
		local pos = (Body.Tip(part)).Position -- (the fist or the foot)
		if prev then
			local speed = (pos - prev).Magnitude / step
			local a = math.clamp(speed / 80, 0, 1)
			local ball = Instance.new("Part")
			ball.Anchored = true
			ball.CanCollide = false
			ball.CanQuery = false
			ball.Shape = Enum.PartType.Ball
			ball.Material = Enum.Material.Neon
			ball.Size = Vector3.one * (if live then 0.35 else 0.18)
			ball.Color = Color3.fromRGB(80, 170, 255):Lerp(Color3.fromRGB(255, 70, 50), a)
			ball.Transparency = if live then 0.1 else 0.55
			ball.Position = pos
			ball.Parent = trailFolder
		end
		prev = pos
		t += step
	end
end

-- UI pieces -------------------------------------------------------------------------------

local function stepper(parent: Instance, label: string, order: number, get: () -> string, dec: () -> (), inc: () -> ())
	local row = UI.new("Frame", { BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 28), LayoutOrder = order, Parent = parent })
	UI.label(label, { Size = UDim2.new(0.45, 0, 1, 0), TextSize = 13, TextColor3 = T.Sub, Parent = row })
	local minus = UI.button("−", { Position = UDim2.new(0.45, 0, 0, 0), Size = UDim2.fromOffset(30, 26), Parent = row }, function()
		dec()
		changed()
	end)
	local value = UI.label("", { Position = UDim2.new(0.45, 34, 0, 0), Size = UDim2.new(0.55, -68, 1, 0), TextXAlignment = Enum.TextXAlignment.Center, Font = T.Bold, TextSize = 14, Parent = row })
	UI.button("+", { AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, 0, 0, 0), Size = UDim2.fromOffset(30, 26), Parent = row }, function()
		inc()
		changed()
	end)
	local _ = minus
	table.insert(refreshers, function()
		value.Text = get()
	end)
end

local function choice(parent: Instance, label: string, order: number, options: { string }, get: () -> string, set: (string) -> ())
	local row = UI.new("Frame", { BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 28), LayoutOrder = order, Parent = parent })
	UI.label(label, { Size = UDim2.new(0.3, 0, 1, 0), TextSize = 13, TextColor3 = T.Sub, Parent = row })
	local holder = UI.new("Frame", {
		BackgroundTransparency = 1,
		Position = UDim2.new(0.3, 0, 0, 0),
		Size = UDim2.new(0.7, 0, 1, 0),
		Parent = row,
	}, { UI.list(Enum.FillDirection.Horizontal, 4) })
	local buttons = {}
	for i, opt in options do
		buttons[opt] = UI.button(opt, { Size = UDim2.new(1 / #options, -4, 1, 0), TextSize = 12, LayoutOrder = i, Parent = holder }, function()
			set(opt)
			changed()
		end)
	end
	table.insert(refreshers, function()
		local cur = get()
		for opt, b in buttons do
			b.BackgroundColor3 = if opt == cur then T.Accent else T.Panel2
			b.TextColor3 = if opt == cur then T.Bg else T.Text
		end
	end)
end

local function kf(): DraftKf
	selKf = math.clamp(selKf, 1, #draft.keyframes)
	return draft.keyframes[selKf]
end

local function nudge(axis: string, amount: number)
	local k = kf()
	local v = k.pose[selJoint] or Vector3.zero
	local nv = if axis == "X" then v + Vector3.new(amount, 0, 0) elseif axis == "Y" then v + Vector3.new(0, amount, 0) else v + Vector3.new(0, 0, amount)
	k.pose[selJoint] = JointLimits.Clamp(selJoint, nv)
end

local iconPicker: Frame? = nil

-- Grid of every pose icon; picking one sets the draft's icon.
openIconPicker = function()
	if iconPicker then
		iconPicker:Destroy()
		iconPicker = nil
		return
	end
	local overlay = UI.panel({
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(640, 460),
		ZIndex = 20,
		Parent = gui,
	})
	iconPicker = overlay
	UI.pad(12).Parent = overlay
	UI.label("Choose an icon", { Font = T.Title, TextSize = 18, Size = UDim2.new(1, -100, 0, 24), Parent = overlay })
	UI.button("Close", { AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, 0, 0, 0), Size = UDim2.fromOffset(80, 26), Parent = overlay }, function()
		overlay:Destroy()
		iconPicker = nil
	end)
	local grid = UI.scroll({ Position = UDim2.fromOffset(0, 34), Size = UDim2.new(1, 0, 1, -34), Parent = overlay })
	UI.new("UIGridLayout", { CellSize = UDim2.fromOffset(92, 112), CellPadding = UDim2.fromOffset(8, 8), SortOrder = Enum.SortOrder.LayoutOrder, Parent = grid })
	for i, icon in Icons.List do
		local cell = UI.new("TextButton", { Text = "", AutoButtonColor = true, BackgroundColor3 = T.Panel2, BorderSizePixel = 0, LayoutOrder = i, Parent = grid }, { UI.corner(8) })
		local vp = IconRenderer.Create(icon.id, { Size = UDim2.fromOffset(84, 84), Position = UDim2.fromOffset(4, 4), Parent = cell })
		vp.Active = false
		UI.corner(6).Parent = vp
		UI.label(icon.name, { Position = UDim2.fromOffset(0, 90), Size = UDim2.new(1, 0, 0, 18), TextSize = 12, TextXAlignment = Enum.TextXAlignment.Center, Parent = cell })
		if draft and draft.icon == icon.id then
			UI.stroke(T.Accent, 2).Parent = cell
		end
		cell.Activated:Connect(function()
			draft.icon = icon.id
			overlay:Destroy()
			iconPicker = nil
			changed()
		end)
	end
end

-- Every class's moves; picking one loads an editable copy (saving adds it to your library).
local presetPicker: Frame? = nil
local function openPresetPicker()
	if presetPicker then
		presetPicker:Destroy()
		presetPicker = nil
		return
	end
	local overlay = UI.panel({
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(420, 480),
		ZIndex = 20,
		Parent = gui,
	})
	presetPicker = overlay
	UI.pad(12).Parent = overlay
	UI.label("Start from a class move", { Font = T.Title, TextSize = 18, Size = UDim2.new(1, -100, 0, 24), Parent = overlay })
	UI.label("Loads a copy to edit. Save adds it to your library; the class move stays as it is.", {
		Position = UDim2.fromOffset(0, 24),
		Size = UDim2.new(1, 0, 0, 32),
		TextWrapped = true,
		TextSize = 12,
		TextColor3 = T.Sub,
		Parent = overlay,
	})
	UI.button("Close", { AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, 0, 0, 0), Size = UDim2.fromOffset(80, 26), Parent = overlay }, function()
		overlay:Destroy()
		presetPicker = nil
	end)
	local list = UI.scroll({ Position = UDim2.fromOffset(0, 60), Size = UDim2.new(1, 0, 1, -60), Parent = overlay })
	UI.list(Enum.FillDirection.Vertical, 4).Parent = list
	local order = 0
	for _, style in Styles.List do
		order += 1
		UI.label(style.name, { Font = T.Title, TextSize = 14, TextColor3 = T.Accent, Size = UDim2.new(1, -8, 0, 22), LayoutOrder = order, Parent = list })
		-- the class's keys first (as on the hotbar), then anything else it has
		local ids: { string } = {}
		local seen: { [string]: boolean } = {}
		for _, binding in Styles.Bindings do
			local id = style.bindings[binding]
			if id and style.moves[id] and not seen[id] then
				seen[id] = true
				table.insert(ids, id)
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
			table.insert(ids, id)
		end
		for _, id in ids do
			local move = style.moves[id]
			order += 1
			local row = UI.new("Frame", { BackgroundTransparency = 1, Size = UDim2.new(1, -8, 0, 40), LayoutOrder = order, Parent = list })
			local icon = IconRenderer.Create(Icons.For(move), { Size = UDim2.fromOffset(38, 38), Parent = row })
			icon.Active = false
			UI.corner(6).Parent = icon
			local kind = if move.hand == "Kick" then "kick" else `{string.lower(move.hand)} hand`
			UI.label(`{move.name}  ·  {kind}`, { Position = UDim2.fromOffset(46, 0), Size = UDim2.new(1, -130, 1, 0), TextSize = 14, Parent = row })
			UI.button("Edit copy", { AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, 0, 0.5, 0), Size = UDim2.fromOffset(80, 28), TextSize = 12, Parent = row }, function()
				draft = fromMove(move)
				selKf = 1
				playing = nil
				overlay:Destroy()
				presetPicker = nil
				changed()
				Editor.Toast(`Editing a copy of {move.name}. Save to add it to your library.`, T.Accent2)
			end)
		end
	end
end

local function buildProps(parent: Frame)
	local list = UI.scroll({ Size = UDim2.new(1, 0, 1, -112), Parent = parent })
	UI.list(Enum.FillDirection.Vertical, 6).Parent = list
	UI.pad(4).Parent = list
	local order = 0
	local function nextOrder(): number
		order += 1
		return order
	end
	local function section(text: string)
		UI.label(text, { Font = T.Title, TextSize = 14, TextColor3 = T.Accent, LayoutOrder = nextOrder(), Parent = list })
	end

	section("MOVE")
	nameBox = UI.new("TextBox", {
		Size = UDim2.new(1, 0, 0, 30),
		BackgroundColor3 = T.Bg,
		TextColor3 = T.Text,
		PlaceholderText = "Move name",
		Font = T.Bold,
		TextSize = 15,
		ClearTextOnFocus = false,
		LayoutOrder = nextOrder(),
		Parent = list,
	})
	UI.corner(6).Parent = nameBox
	UI.button("Start from a class move…", { Size = UDim2.new(1, 0, 0, 28), TextSize = 13, LayoutOrder = nextOrder(), Parent = list }, function()
		openPresetPicker()
	end)
	nameBox.FocusLost:Connect(function()
		draft.name = string.sub(nameBox.Text, 1, V.MaxNameLength)
		changed()
	end)
	table.insert(refreshers, function()
		if not nameBox:IsFocused() then
			nameBox.Text = draft.name
		end
	end)
	-- icon shown on the hotbar and in the library
	local iconRow = UI.new("Frame", { BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 64), LayoutOrder = nextOrder(), Parent = list })
	local iconVp = IconRenderer.Create(draft and draft.icon, { Size = UDim2.fromOffset(64, 64), Parent = iconRow })
	UI.corner(8).Parent = iconVp
	local iconName = UI.label("", { Position = UDim2.fromOffset(72, 4), Size = UDim2.new(1, -72, 0, 20), TextSize = 14, Parent = iconRow })
	UI.button("Choose icon", { Position = UDim2.fromOffset(72, 30), Size = UDim2.fromOffset(120, 28), TextSize = 13, Parent = iconRow }, function()
		openIconPicker()
	end)
	table.insert(refreshers, function()
		local id = draft.icon or Icons.Default
		IconRenderer.Set(iconVp, id)
		local icon = Icons.ById[id]
		iconName.Text = `Icon: {icon and icon.name or id}`
	end)
	choice(list, "Limb", nextOrder(), { "Left", "Right", "Kick" }, function()
		return draft.hand
	end, function(v)
		draft.hand = v
	end)
	choice(list, "Strike with", nextOrder(), { "Limb", "Head", "Torso" }, function()
		return draft.striker or "Limb"
	end, function(v)
		draft.striker = if v == "Limb" then nil else v
	end)
	stepper(list, "Cooldown", nextOrder(), function()
		return string.format("%.2f s", draft.cooldown)
	end, function()
		draft.cooldown = math.max(V.MinCooldown, draft.cooldown - 0.05)
	end, function()
		draft.cooldown = math.min(V.MaxCooldown, draft.cooldown + 0.05)
	end)
	stepper(list, "Lunge", nextOrder(), function()
		return tostring(draft.lunge)
	end, function()
		draft.lunge = math.max(V.MinLunge, draft.lunge - 2)
	end, function()
		draft.lunge = math.min(V.MaxLunge, draft.lunge + 2)
	end)

	section("JOINT")
	local grid = UI.new("Frame", { BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 64), LayoutOrder = nextOrder(), Parent = list })
	UI.new("UIGridLayout", { CellSize = UDim2.new(0.25, -4, 0, 28), CellPadding = UDim2.fromOffset(4, 4), SortOrder = Enum.SortOrder.LayoutOrder, Parent = grid })
	local jointButtons = {}
	for i, j in JointLimits.Joints do
		jointButtons[j] = UI.button(JOINT_NAMES[j], { TextSize = 11, LayoutOrder = i, Parent = grid }, function()
			selJoint = j
			changed()
		end)
	end
	table.insert(refreshers, function()
		for j, b in jointButtons do
			b.BackgroundColor3 = if j == selJoint then T.Accent else T.Panel2
			b.TextColor3 = if j == selJoint then T.Bg else T.Text
		end
	end)
	local axisNames = { X = "Swing (X)", Y = "Twist (Y)", Z = "Raise (Z)" }
	for _, axis in { "X", "Y", "Z" } do
		stepper(list, axisNames[axis], nextOrder(), function()
			local v = kf().pose[selJoint] or Vector3.zero
			local n = if axis == "X" then v.X elseif axis == "Y" then v.Y else v.Z
			return string.format("%d°", math.floor(n + 0.5))
		end, function()
			nudge(axis, -5)
		end, function()
			nudge(axis, 5)
		end)
	end
	local tools = UI.new("Frame", { BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 28), LayoutOrder = nextOrder(), Parent = list }, {
		UI.list(Enum.FillDirection.Horizontal, 4),
	})
	UI.button("Mirror →", { Size = UDim2.new(0.33, -4, 1, 0), TextSize = 12, Parent = tools }, function()
		-- copy this side's limbs onto the other side, mirrored
		local k = kf()
		local side = if string.sub(selJoint, 1, 4) == "Left" then "Left" else "Right"
		for _, j in JointLimits.Joints do
			if string.sub(j, 1, #side) == side then
				k.pose[JointLimits.Mirror[j]] = JointLimits.Clamp(JointLimits.Mirror[j], JointLimits.MirrorAngles(k.pose[j]))
			end
		end
		changed()
	end)
	UI.button("Copy prev", { Size = UDim2.new(0.33, -4, 1, 0), TextSize = 12, Parent = tools }, function()
		local src = draft.keyframes[if selKf > 1 then selKf - 1 else 2]
		if src then
			kf().pose = table.clone(src.pose)
			changed()
		end
	end)
	UI.button("Reset joint", { Size = UDim2.new(0.33, -4, 1, 0), TextSize = 12, Parent = tools }, function()
		kf().pose[selJoint] = baseStance()[selJoint]
		changed()
	end)

	section("KEYFRAME")
	choice(list, "Strike live", nextOrder(), { "Off", "Active" }, function()
		return if kf().active then "Active" else "Off"
	end, function(v)
		kf().active = v == "Active"
	end)
	choice(list, "Ease", nextOrder(), MoveRunner.Eases, function()
		return kf().ease
	end, function(v)
		kf().ease = v
	end)
	stepper(list, "Stiffness", nextOrder(), function()
		return string.format("%d%%", math.floor(kf().strength * 100 + 0.5))
	end, function()
		kf().strength = math.max(0, kf().strength - 0.1)
	end, function()
		kf().strength = math.min(1, kf().strength + 0.1)
	end)

	-- status + actions pinned at the bottom
	statsLabel = UI.label("", {
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 0, 1, -72),
		Size = UDim2.new(1, 0, 0, 34),
		TextSize = 12,
		TextColor3 = T.Sub,
		TextWrapped = true,
		TextYAlignment = Enum.TextYAlignment.Top,
		Parent = parent,
	})
	statusLabel = UI.label("", {
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 0, 1, -40),
		Size = UDim2.new(1, 0, 0, 32),
		TextSize = 13,
		Font = T.Bold,
		TextWrapped = true,
		TextYAlignment = Enum.TextYAlignment.Top,
		Parent = parent,
	})
	local actions = UI.new("Frame", {
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 0, 1, 0),
		Size = UDim2.new(1, 0, 0, 34),
		Parent = parent,
	}, { UI.list(Enum.FillDirection.Horizontal, 6) })
	local save = UI.button("Save", { Size = UDim2.new(0.25, -5, 1, 0), Parent = actions }, function()
		Editor.Save()
	end)
	UI.accent(save)
	UI.button("Test in gym", { Size = UDim2.new(0.3, -5, 1, 0), TextSize = 13, Parent = actions }, function()
		Editor.Test()
	end)
	UI.button("New", { Size = UDim2.new(0.2, -5, 1, 0), Parent = actions }, function()
		draft = fromMove(nil)
		selKf = 1
		changed()
	end)
	UI.button("Close", { Size = UDim2.new(0.25, -5, 1, 0), Parent = actions }, function()
		Editor.Close()
	end)
	table.insert(refreshers, function()
		local move, reason, stats = MoveValidator.Validate(toMove())
		local s = stats or MoveMath.Analyze(toMove())
		statsLabel.Text = string.format(
			"%.2fs total · live %.2fs · windup %s · speed %d · reach %.1f · power %d/%d",
			s.duration,
			s.activeTime,
			if s.firstActive then string.format("%.2fs", s.firstActive) else "—",
			math.floor(s.peakSpeed),
			s.reach,
			math.floor(s.budget),
			V.PowerBudget
		)
		if move then
			statusLabel.Text = if draft.code then `✔ Valid · share code {draft.code}` else "✔ Valid move — ready to test or save"
			statusLabel.TextColor3 = T.Good
		else
			statusLabel.Text = `✖ {reason}`
			statusLabel.TextColor3 = T.Bad
		end
	end)
end

-- Timeline --------------------------------------------------------------------------------

local markerHolder: Frame
local playhead: Frame
local draggingKf: number? = nil

local function maxT(): number
	return math.max(V.MaxDuration, duration())
end

local function rebuildTimeline()
	UI.clear(markerHolder)
	local mt = maxT()
	-- active segments
	for i = 1, #draft.keyframes - 1 do
		local a, b = draft.keyframes[i], draft.keyframes[i + 1]
		if a.active then
			UI.new("Frame", {
				BackgroundColor3 = T.Accent,
				BackgroundTransparency = 0.45,
				BorderSizePixel = 0,
				Position = UDim2.new(a.t / mt, 0, 0.35, 0),
				Size = UDim2.new((b.t - a.t) / mt, 0, 0.3, 0),
				Parent = markerHolder,
			})
		end
	end
	for i, k in draft.keyframes do
		local m = UI.button(tostring(i), {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.new(k.t / mt, 0, 0.5, 0),
			Size = UDim2.fromOffset(26, 26),
			TextSize = 12,
			ZIndex = 3,
			Parent = markerHolder,
		})
		UI.corner(13).Parent = m
		if i == selKf then
			UI.accent(m)
		elseif k.active then
			m.BackgroundColor3 = Color3.fromRGB(150, 80, 40)
		end
		m.InputBegan:Connect(function(input)
			if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
				selKf = i
				playing = nil
				draggingKf = if i > 1 then i else nil
				changed()
			end
		end)
	end
	-- tick labels
	for s = 0, math.floor(mt * 4) do
		local t = s / 4
		UI.label(string.format("%.2g", t), {
			Position = UDim2.new(t / mt, -10, 1, -14),
			Size = UDim2.fromOffset(28, 14),
			TextSize = 10,
			TextColor3 = T.Sub,
			Parent = markerHolder,
		})
	end
end

local function buildTimeline(parent: Frame)
	local top = UI.new("Frame", { BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 32), Parent = parent }, {
		UI.list(Enum.FillDirection.Horizontal, 6),
	})
	local function tbtn(text: string, w: number, fn: () -> ())
		UI.button(text, { Size = UDim2.fromOffset(w, 30), TextSize = 13, Parent = top }, function()
			fn()
			changed()
		end)
	end
	tbtn("▶ Play", 70, function()
		playing = { start = os.clock(), speed = 1 }
	end)
	tbtn("Slow-mo", 76, function()
		playing = { start = os.clock(), speed = 0.25 }
	end)
	tbtn("Trail", 56, function()
		showTrail = not showTrail
	end)
	tbtn("+ Key", 64, function()
		if #draft.keyframes >= V.MaxKeyframes then
			Editor.Toast(`At most {V.MaxKeyframes} keyframes.`, T.Bad)
			return
		end
		local cur = kf()
		local nextK = draft.keyframes[selKf + 1]
		local t = if nextK then (cur.t + nextK.t) / 2 else math.min(cur.t + 0.15, V.MaxDuration)
		if nextK and nextK.t - cur.t < 0.04 then
			Editor.Toast("No room between these keyframes.", T.Bad)
			return
		end
		table.insert(draft.keyframes, selKf + 1, { t = t, pose = table.clone(cur.pose), active = false, strength = cur.strength, ease = cur.ease })
		selKf += 1
	end)
	tbtn("− Key", 64, function()
		if #draft.keyframes <= V.MinKeyframes or selKf == 1 then
			Editor.Toast("Keep the first keyframe and at least two in total.", T.Bad)
			return
		end
		table.remove(draft.keyframes, selKf)
		selKf -= 1
	end)
	local function shift(dt: number)
		if selKf == 1 then
			return
		end
		local prev = draft.keyframes[selKf - 1]
		local nextK = draft.keyframes[selKf + 1]
		local k = kf()
		k.t = math.clamp(math.floor((k.t + dt) * 100 + 0.5) / 100, prev.t + 0.02, if nextK then nextK.t - 0.02 else V.MaxDuration)
	end
	tbtn("◀ −0.02s", 80, function()
		shift(-0.02)
	end)
	tbtn("+0.02s ▶", 80, function()
		shift(0.02)
	end)
	local timeLabel = UI.label("", { Size = UDim2.fromOffset(150, 30), TextSize = 13, TextColor3 = T.Sub, Parent = top })
	table.insert(refreshers, function()
		timeLabel.Text = string.format("Key %d at %.2fs", selKf, kf().t)
	end)

	track = UI.new("Frame", {
		BackgroundColor3 = T.Bg,
		Position = UDim2.fromOffset(14, 44),
		Size = UDim2.new(1, -28, 1, -54),
		BorderSizePixel = 0,
		Parent = parent,
	})
	UI.corner(8).Parent = track
	markerHolder = UI.new("Frame", { BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1), Parent = track })
	playhead = UI.new("Frame", {
		BackgroundColor3 = T.Accent2,
		BorderSizePixel = 0,
		Size = UDim2.new(0, 2, 1, 0),
		Visible = false,
		ZIndex = 4,
		Parent = track,
	})
	table.insert(refreshers, rebuildTimeline)
end

-- Viewport input --------------------------------------------------------------------------

local function screenPos(input: InputObject): Vector2
	local inset = GuiService:GetGuiInset()
	return Vector2.new(input.Position.X, input.Position.Y) + inset
end

local function pick(pos: Vector2): string?
	local rel = (pos - vp.AbsolutePosition) / vp.AbsoluteSize
	local aspect = vp.AbsoluteSize.X / math.max(1, vp.AbsoluteSize.Y)
	local tanY = math.tan(math.rad(cam.FieldOfView / 2))
	local dir = Vector3.new((rel.X * 2 - 1) * tanY * aspect, (1 - rel.Y * 2) * tanY, -1).Unit
	local worldDir = cam.CFrame:VectorToWorldSpace(dir)
	local result = world:Raycast(cam.CFrame.Position, worldDir * 60)
	if result and result.Instance then
		local name = result.Instance.Name
		local parent = result.Instance.Parent
		if not JOINT_FOR_PART[name] and parent then
			name = parent.Name -- (a fist collider or wrap on a forearm)
		end
		if JOINT_FOR_PART[name] then
			return JOINT_FOR_PART[name]
		end
		local acc = result.Instance:FindFirstAncestorOfClass("Accessory")
		if acc then
			return nil
		end
	end
	return nil
end

local drag: { mode: string, last: Vector2, input: InputObject? }? = nil

local function setupViewportInput()
	vp.InputBegan:Connect(function(input)
		local t = input.UserInputType
		if t ~= Enum.UserInputType.MouseButton1 and t ~= Enum.UserInputType.Touch and t ~= Enum.UserInputType.MouseButton2 then
			return
		end
		local pos = screenPos(input)
		local joint = if t ~= Enum.UserInputType.MouseButton2 then pick(pos) else nil
		if joint then
			selJoint = joint
			playing = nil
			drag = { mode = "pose", last = pos, input = if t == Enum.UserInputType.Touch then input else nil }
			changed()
		else
			drag = { mode = "orbit", last = pos, input = if t == Enum.UserInputType.Touch then input else nil }
		end
	end)
	UserInputService.InputChanged:Connect(function(input)
		if not State.InEditor then
			return
		end
		if input.UserInputType == Enum.UserInputType.MouseWheel then
			viewDist = math.clamp(viewDist - input.Position.Z, 5, 18)
			return
		end
		local d = drag
		if d and (input.UserInputType == Enum.UserInputType.MouseMovement or (input.UserInputType == Enum.UserInputType.Touch and input == d.input)) then
			local pos = screenPos(input)
			local delta = pos - d.last
			d.last = pos
			if d.mode == "orbit" then
				viewYaw -= delta.X * 0.5
			else
				local k = kf()
				local v = k.pose[selJoint] or Vector3.zero
				local side = if string.sub(selJoint, 1, 4) == "Left" then -1 else 1
				local nv
				if UserInputService:IsKeyDown(Enum.KeyCode.LeftShift) then
					nv = v + Vector3.new(0, delta.X * 0.6, 0)
				else
					nv = v + Vector3.new(-delta.Y * 0.6, 0, delta.X * 0.6 * side)
				end
				k.pose[selJoint] = JointLimits.Clamp(selJoint, nv)
				changed()
			end
		end
	end)
	UserInputService.InputEnded:Connect(function(input)
		local d = drag
		if d and (input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.MouseButton2 or input == d.input) then
			drag = nil
		end
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			draggingKf = nil
		end
	end)
	-- timeline dragging
	UserInputService.InputChanged:Connect(function(input)
		local i = draggingKf
		if not State.InEditor or not i then
			return
		end
		if input.UserInputType ~= Enum.UserInputType.MouseMovement and input.UserInputType ~= Enum.UserInputType.Touch then
			return
		end
		local pos = screenPos(input)
		local rel = math.clamp((pos.X - track.AbsolutePosition.X) / track.AbsoluteSize.X, 0, 1)
		local t = math.floor(rel * maxT() * 100 + 0.5) / 100
		local prev = draft.keyframes[i - 1]
		local nextK = draft.keyframes[i + 1]
		local k = draft.keyframes[i]
		if prev then
			k.t = math.clamp(t, prev.t + 0.02, if nextK then nextK.t - 0.02 else V.MaxDuration)
			changed()
		end
	end)
end

-- Gamepad: bumpers cycle joints, sticks rotate them, d-pad picks keyframes.
local padStick1 = Vector2.zero
local padStick2 = Vector2.zero
local function setupGamepad()
	UserInputService.InputBegan:Connect(function(input)
		if not State.InEditor then
			return
		end
		local key = input.KeyCode
		local idx = table.find(JointLimits.Joints, selJoint) or 1
		if key == Enum.KeyCode.ButtonR1 then
			selJoint = JointLimits.Joints[idx % #JointLimits.Joints + 1]
			changed()
		elseif key == Enum.KeyCode.ButtonL1 then
			selJoint = JointLimits.Joints[(idx - 2) % #JointLimits.Joints + 1]
			changed()
		elseif key == Enum.KeyCode.DPadRight then
			selKf = math.min(#draft.keyframes, selKf + 1)
			changed()
		elseif key == Enum.KeyCode.DPadLeft then
			selKf = math.max(1, selKf - 1)
			changed()
		elseif key == Enum.KeyCode.ButtonY then
			playing = { start = os.clock(), speed = 1 }
		end
	end)
	UserInputService.InputChanged:Connect(function(input)
		if input.KeyCode == Enum.KeyCode.Thumbstick1 then
			padStick1 = Vector2.new(input.Position.X, input.Position.Y)
		elseif input.KeyCode == Enum.KeyCode.Thumbstick2 then
			padStick2 = Vector2.new(input.Position.X, input.Position.Y)
		end
	end)
end

-- Open / close ----------------------------------------------------------------------------

function Editor.Open(move: Move?)
	draft = fromMove(move)
	selKf = 1
	playing = nil
	State.InEditor = true
	State.SetUIOpen(true)
	UserInputService.MouseBehavior = Enum.MouseBehavior.Default
	UserInputService.MouseIconEnabled = true
	gui.Enabled = true
	buildDummy()
	changed()
end

function Editor.Close()
	if iconPicker then
		iconPicker:Destroy()
		iconPicker = nil
	end
	if presetPicker then
		presetPicker:Destroy()
		presetPicker = nil
	end
	gui.Enabled = false
	State.InEditor = false
	State.SetUIOpen(false)
	playing = nil
	if dummy then
		dummy:Destroy()
		dummy = nil
	end
	trailFolder:ClearAllChildren()
	Editor.OnClosed()
end

function Editor.IsOpen(): boolean
	return State.InEditor
end

function Editor.Save()
	local raw = toMove()
	local localMove, reason = MoveValidator.Validate(raw)
	if not localMove then
		Editor.Toast(reason or "Invalid move.", T.Bad)
		return
	end
	statusLabel.Text = "Saving..."
	local ok, r = pcall(function()
		return Remotes.Function("SaveMove"):InvokeServer(raw)
	end)
	if ok and type(r) == "table" and r.ok then
		draft.id = r.move.id
		draft.code = r.move.code
		draft.name = r.move.name
		Editor.Toast(if r.move.code then `Saved! Share code: {r.move.code}` else "Saved!", T.Good)
	else
		Editor.Toast(if ok and type(r) == "table" then r.reason else "Save failed; try again.", T.Bad)
	end
	changed()
end

function Editor.Test()
	local raw = toMove()
	local move, reason = MoveValidator.Validate(raw)
	if not move then
		Editor.Toast(reason or "Invalid move.", T.Bad)
		return
	end
	local ok, r = pcall(function()
		return Remotes.Function("TestMove"):InvokeServer(raw)
	end)
	if not ok or type(r) ~= "table" or not r.ok then
		Editor.Toast(if ok and type(r) == "table" then r.reason else "Test failed.", T.Bad)
		return
	end
	move.id = "test"
	FighterController.SetTestMove(move)
	Editor.Close()
	Remotes.Event("Training"):FireServer(true)
	Editor.Toast("Test move bound to key 5 (training only). Hit a dummy to see the damage readout.", T.Accent2)
end

function Editor.Start()
	gui = UI.new("ScreenGui", {
		Name = "KD_Editor",
		ResetOnSpawn = false,
		IgnoreGuiInset = true,
		DisplayOrder = 20,
		Enabled = false,
		Parent = player:WaitForChild("PlayerGui"),
	})
	local bg = UI.new("Frame", { BackgroundColor3 = T.Bg, Size = UDim2.fromScale(1, 1), BorderSizePixel = 0, Parent = gui })
	local left = UI.new("Frame", { BackgroundTransparency = 1, Size = UDim2.new(0.66, 0, 1, 0), Parent = bg })
	vp = UI.new("ViewportFrame", {
		BackgroundColor3 = Color3.fromRGB(34, 30, 34),
		Position = UDim2.fromOffset(14, 14),
		Size = UDim2.new(1, -20, 0.7, -14),
		Ambient = Color3.fromRGB(170, 160, 150),
		LightColor = Color3.fromRGB(255, 240, 220),
		LightDirection = Vector3.new(-1, -1.5, -0.6),
		Parent = left,
	})
	UI.corner(10).Parent = vp
	world = UI.new("WorldModel", { Parent = vp })
	cam = Instance.new("Camera")
	cam.FieldOfView = 50
	cam.Parent = vp
	vp.CurrentCamera = cam
	local pedestal = Instance.new("Part")
	pedestal.Shape = Enum.PartType.Cylinder
	pedestal.Anchored = true
	pedestal.Size = Vector3.new(0.6, 6, 6)
	pedestal.CFrame = CFrame.new(0, -0.3, 0) * CFrame.Angles(0, 0, math.rad(90))
	pedestal.Color = T.Accent
	pedestal.Material = Enum.Material.SmoothPlastic
	pedestal.Parent = world
	trailFolder = Instance.new("Folder")
	trailFolder.Name = "Trail"
	trailFolder.Parent = world
	jointLabel = UI.label("", {
		Position = UDim2.fromOffset(14, 10),
		Size = UDim2.new(1, -28, 0, 22),
		Font = T.Title,
		TextSize = 18,
		TextColor3 = T.Accent2,
		Parent = vp,
	})
	UI.label("Click a limb, then drag (Shift = twist). Drag empty space to orbit. Controller: LB/RB joint, sticks rotate, d-pad key.", {
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 14, 1, -8),
		Size = UDim2.new(1, -28, 0, 18),
		TextSize = 12,
		TextColor3 = T.Sub,
		Parent = vp,
	})
	timeline = UI.panel({ Position = UDim2.new(0, 14, 0.7, 10), Size = UDim2.new(1, -20, 0.3, -24), Parent = left })
	UI.pad(8).Parent = timeline
	propsPanel = UI.panel({ Position = UDim2.new(0.66, 4, 0, 14), Size = UDim2.new(0.34, -18, 1, -28), Parent = bg })
	UI.pad(10).Parent = propsPanel
	UI.label("MOVE EDITOR", { Font = T.Title, TextSize = 20, TextColor3 = T.Accent, Size = UDim2.new(1, 0, 0, 24), Parent = propsPanel })
	local inner = UI.new("Frame", { BackgroundTransparency = 1, Position = UDim2.fromOffset(0, 30), Size = UDim2.new(1, 0, 1, -30), Parent = propsPanel })
	buildProps(inner)
	buildTimeline(timeline)
	table.insert(refreshers, function()
		jointLabel.Text = `{JOINT_NAMES[selJoint]} · key {selKf}{if kf().active then " · LIVE" else ""}`
	end)
	setupViewportInput()
	setupGamepad()

	RunService.RenderStepped:Connect(function(dt)
		if not State.InEditor then
			return
		end
		-- gamepad pose editing
		if padStick1.Magnitude > 0.2 or math.abs(padStick2.X) > 0.2 then
			local k = kf()
			local v = k.pose[selJoint] or Vector3.zero
			local side = if string.sub(selJoint, 1, 4) == "Left" then -1 else 1
			local rate = 90 * dt
			k.pose[selJoint] = JointLimits.Clamp(selJoint, v + Vector3.new(padStick1.Y * rate, padStick2.X * rate, padStick1.X * rate * side))
			changed()
		end
		local focus = Vector3.new(0, Body.Height / 2, 0)
		cam.CFrame = CFrame.lookAt(focus + CFrame.Angles(0, math.rad(viewYaw), 0) * Vector3.new(0, 1.2, viewDist), focus)
		if refreshPending and os.clock() - lastRefresh > 0.1 then
			refreshNow()
		end
		if dirty then
			dirty = false
			rebuildTrail()
		end
		local p = playing
		if p then
			local t = (os.clock() - p.start) * p.speed
			if t > duration() + 0.3 then
				playing = nil
				playhead.Visible = false
			else
				local pose = MoveRunner.Sample(toMove(true), t)
				applyPose(pose)
				playhead.Visible = true
				playhead.Position = UDim2.new(math.min(t, duration()) / maxT(), 0, 0, 0)
				return
			end
		end
		playhead.Visible = false
		applyPose(kf().pose)
	end)
	player.CharacterAdded:Connect(function()
		if State.InEditor then
			task.wait(1)
			buildDummy()
			dirty = true
		end
	end)
end

return Editor

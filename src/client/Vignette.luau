--!strict
-- The screen closes in when your fighter is hurt: a dark vignette around the edges, faint while
-- dazed (low consciousness) or knocked down, and nearly to black, pulsing slowly like a
-- heartbeat, while knocked out (the server's KnockedOut attribute: a big hit put you on the
-- floor). It opens again slowly as you come to. Four edge gradients, so it needs no image.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config"))

local Vignette = {}

local player = Players.LocalPlayer

local RISE = 3 -- how fast it closes in (intensity per second)
local FALL = 0.6 -- how fast it opens again (coming to takes a moment)

type Edge = { rotation: number, anchor: Vector2, position: UDim2, size: UDim2 }

-- gradient rotation: 0 runs left -> right, 90 top -> bottom, 180 right -> left, 270 bottom -> top
local EDGES: { Edge } = {
	{ rotation = 0, anchor = Vector2.new(0, 0), position = UDim2.fromScale(0, 0), size = UDim2.fromScale(0.5, 1) },
	{ rotation = 180, anchor = Vector2.new(1, 0), position = UDim2.fromScale(1, 0), size = UDim2.fromScale(0.5, 1) },
	{ rotation = 90, anchor = Vector2.new(0, 0), position = UDim2.fromScale(0, 0), size = UDim2.fromScale(1, 0.5) },
	{ rotation = 270, anchor = Vector2.new(0, 1), position = UDim2.fromScale(0, 1), size = UDim2.fromScale(1, 0.5) },
}

local gui: ScreenGui
local gradients: { UIGradient } = {}
local fill: Frame
local intensity = 0

local function build()
	gui = Instance.new("ScreenGui")
	gui.Name = "KD_Vignette"
	gui.IgnoreGuiInset = true
	gui.ResetOnSpawn = false
	gui.DisplayOrder = -5 -- under the HUD
	gui.Enabled = false
	gui.Parent = player:WaitForChild("PlayerGui")
	fill = Instance.new("Frame")
	fill.Name = "Fill"
	fill.Size = UDim2.fromScale(1, 1)
	fill.BackgroundColor3 = Color3.new(0, 0, 0)
	fill.BackgroundTransparency = 1
	fill.BorderSizePixel = 0
	fill.Parent = gui
	for _, e in EDGES do
		local f = Instance.new("Frame")
		f.AnchorPoint = e.anchor
		f.Position = e.position
		f.Size = e.size
		f.BackgroundColor3 = Color3.new(0, 0, 0)
		f.BorderSizePixel = 0
		f.Parent = gui
		local g = Instance.new("UIGradient")
		g.Rotation = e.rotation
		g.Parent = f
		table.insert(gradients, g)
	end
end

-- 0 = clear .. 1 = knocked out (nearly black)
local function show(v: number)
	if v < 0.01 then
		gui.Enabled = false
		return
	end
	gui.Enabled = true
	local alpha = math.clamp(v * 1.1, 0, 0.97) -- darkness at the very edge
	local reach = math.clamp(0.3 + 0.65 * v, 0.05, 0.98) -- how far in it reaches (of half the screen)
	local seq = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1 - alpha),
		NumberSequenceKeypoint.new(reach * 0.45, 1 - alpha * 0.5),
		NumberSequenceKeypoint.new(reach, 1),
		NumberSequenceKeypoint.new(1, 1),
	})
	for _, g in gradients do
		g.Transparency = seq
	end
	-- out cold: the whole picture dims too, leaving a dark, narrow window
	fill.BackgroundTransparency = 1 - math.clamp((v - 0.6) / 0.4, 0, 1) * 0.7
end

local function target(): number
	local char = player.Character
	if not char then
		return 0
	end
	if char:GetAttribute("KnockedOut") == true then
		return 0.9 + 0.1 * math.sin(os.clock() * 5.5) -- heartbeat
	end
	local dazed = 0
	local c = char:GetAttribute("Consciousness")
	if type(c) == "number" and c < Config.DazedBelow then
		dazed = (Config.DazedBelow - c) / Config.DazedBelow * 0.55
	end
	if char:GetAttribute("Downed") == true then
		return math.max(0.35, dazed)
	end
	return dazed
end

function Vignette.Start()
	build()
	RunService.RenderStepped:Connect(function(dt: number)
		local want = target()
		local rate = if want > intensity then RISE else FALL
		intensity += math.clamp(want - intensity, -rate * dt, rate * dt)
		show(intensity)
	end)
end

return Vignette

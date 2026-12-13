--!strict
-- The screen closes in when your fighter is hurt: a dark vignette around the edges, faint while
-- dazed (low consciousness) or knocked down, and nearly to black, pulsing slowly like a
-- heartbeat, while knocked out or dead (the server's KnockedOut attribute). Respawning (G, or
-- after Config.RespawnTime) the screen goes fully black in a blink, stays black until the new
-- body is there, then opens again. Four edge gradients and a black fill, so it needs no image.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config"))

local Vignette = {}

local player = Players.LocalPlayer

local RISE = 3 -- how fast it closes in (intensity per second)
local FALL = 0.6 -- how fast it opens again (coming to takes a moment)
local OPEN = 2 -- how fast the black lifts on a fresh body (and the edges with it)
local HOLD = 0.15 -- seconds the new body stays behind black (it settles first)
local GIVE_UP = 10 -- seconds of black with no new body before it lifts anyway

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
local black: Frame
local intensity = 0
local blackness = 0 -- the respawn blackout, 0..1
local blackChar: Model? = nil -- the body the blackout started on (black until it's replaced)
local blackSince = 0
local newBodySince: number? = nil
local openUntil = 0 -- after a respawn the edges open fast too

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
	black = Instance.new("Frame")
	black.Name = "Black"
	black.Size = UDim2.fromScale(1, 1)
	black.BackgroundColor3 = Color3.new(0, 0, 0)
	black.BackgroundTransparency = 1
	black.BorderSizePixel = 0
	black.ZIndex = 5
	black.Parent = gui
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

-- 0 = clear .. 1 = knocked out (nearly black); `b`: the respawn blackout on top
local function show(v: number, b: number)
	black.BackgroundTransparency = 1 - b
	if v < 0.01 and b < 0.01 then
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
	if char:GetAttribute("Downed") == true and char:GetAttribute("Hanging") ~= true then
		return math.max(0.35, dazed)
	end
	return dazed
end

-- Black out now (the player pressed G to respawn): stays black until the new body arrives.
function Vignette.Blackout()
	local char = player.Character
	if char and not blackChar then
		blackChar = char
		blackSince = os.clock()
		newBodySince = nil
	end
end

-- How black the respawn blackout wants to be (0 or 1).
local function blackTarget(): number
	local char = player.Character
	-- an automatic respawn coming up (or the server already on it): black out in time
	if char and not blackChar and char:GetAttribute("Out") ~= nil then
		local at = char:GetAttribute("RespawnAt")
		local soon = type(at) == "number" and at - workspace:GetServerTimeNow() <= Config.RespawnFade
		if soon or char:GetAttribute("Respawning") == true then
			Vignette.Blackout()
		end
	end
	if not blackChar then
		return 0
	end
	if os.clock() - blackSince > GIVE_UP then
		blackChar = nil -- (the respawn never came: don't leave the screen black)
		return 0
	end
	if char == nil or char == blackChar or not char.Parent or char:GetAttribute("KD_Fighter") ~= true then
		newBodySince = nil
		return 1
	end
	-- a new body: let it settle a moment behind the black, then open up
	local since = newBodySince or os.clock()
	newBodySince = since
	if os.clock() - since < HOLD then
		return 1
	end
	blackChar = nil
	newBodySince = nil
	openUntil = os.clock() + 1.5
	return 0
end

function Vignette.Start()
	build()
	RunService.RenderStepped:Connect(function(dt: number)
		local wantBlack = blackTarget()
		local blackRate = if wantBlack > blackness then 1 / math.max(0.05, Config.RespawnFade) else OPEN
		blackness += math.clamp(wantBlack - blackness, -blackRate * dt, blackRate * dt)
		local want = target()
		local rate = if want > intensity then RISE elseif os.clock() < openUntil then OPEN else FALL
		intensity += math.clamp(want - intensity, -rate * dt, rate * dt)
		show(intensity, blackness)
	end)
end

return Vignette

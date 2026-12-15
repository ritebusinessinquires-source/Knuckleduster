--!strict
-- The tutorial's pointers (client/Tutorial): a spotlight on the thing to press next and an outline
-- on the thing to hit.
--   Spotlight.Set(find, dim)  each frame `find` names the button (any GuiObject on any screen);
--                             it gets a pulsing yellow ring, and with `dim` everything else on the
--                             screen goes dark round it (a cut-out: four dark panels round the
--                             button, so it stays bright and clickable). Nothing found, or the
--                             button hidden: no ring and no dimming. Set(nil) clears it.
--   Spotlight.World(find)     every quarter second `find` names a model in the world (the dummy
--                             to hit); it's outlined yellow through walls (a Highlight). nil clears.
-- The dark panels sink no clicks: the dimming points the way, it doesn't trap anyone.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local UI = require(script.Parent.UI)

local Spotlight = {}

local AMBER = Color3.fromRGB(255, 204, 51) -- (the menu's yellow accent)
local DIM = 0.42 -- the dark panels' transparency at full dim
local PAD = 6 -- px of room round the button inside the ring
local BIG = 4000 -- px: the dark panels reach well past every edge of the screen

local gui: ScreenGui? = nil
local panels: { Frame } = {}
local ring: Frame
local ringStroke: UIStroke
local glow: UIStroke
local finder: (() -> GuiObject?)? = nil
local dimming = false
local alpha = 0 -- 0 = no dim, 1 = full dim (eased toward what's wanted)
local conn: RBXScriptConnection? = nil

local highlight: Highlight? = nil
local worldFinder: (() -> Instance?)? = nil
local worldLoop = 0

-- Whether `g` is on screen: in the player's interface, every frame up the tree visible and its
-- screen switched on.
local function onScreen(g: GuiObject): boolean
	local playerGui = Players.LocalPlayer:FindFirstChildOfClass("PlayerGui")
	if not playerGui or not g:IsDescendantOf(playerGui) then
		return false
	end
	local node: Instance? = g
	while node and node ~= playerGui do
		if node:IsA("GuiObject") and not node.Visible then
			return false
		elseif node:IsA("LayerCollector") and not node.Enabled then
			return false
		end
		node = node.Parent
	end
	return g.AbsoluteSize.X > 1 and g.AbsoluteSize.Y > 1
end

local function build(): ScreenGui
	local existing = gui
	if existing then
		return existing
	end
	local g: ScreenGui = UI.new("ScreenGui", {
		Name = "KD_Spotlight",
		ResetOnSpawn = false,
		DisplayOrder = 14, -- over the menu (10) and the HUD, under the tutorial's card (15)
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		Enabled = false,
	})
	g.ClipToDeviceSafeArea = false -- (the dark reaches into notches too)
	for i = 1, 4 do
		panels[i] = UI.new("Frame", {
			Name = `Dim{i}`,
			BackgroundColor3 = Color3.new(0, 0, 0),
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
			Active = false,
			Parent = g,
		})
	end
	ring = UI.new("Frame", { Name = "Ring", BackgroundTransparency = 1, ZIndex = 2, Parent = g })
	UI.corner(10).Parent = ring
	ringStroke = UI.stroke(AMBER, 3)
	ringStroke.Parent = ring
	local halo = UI.new("Frame", { Name = "Halo", BackgroundTransparency = 1, Position = UDim2.fromOffset(-4, -4), Size = UDim2.new(1, 8, 1, 8), Parent = ring })
	UI.corner(14).Parent = halo
	glow = UI.stroke(AMBER, 6, 0.75)
	glow.Parent = halo
	g.Parent = Players.LocalPlayer:WaitForChild("PlayerGui")
	gui = g
	return g
end

local function place(target: GuiObject, g: ScreenGui)
	-- the same insets as the button's screen, so its AbsolutePosition means the same place here
	local sg = target:FindFirstAncestorWhichIsA("ScreenGui")
	if sg and g.ScreenInsets ~= sg.ScreenInsets then
		g.ScreenInsets = sg.ScreenInsets
	end
	local p, s = target.AbsolutePosition, target.AbsoluteSize
	local x0, y0 = math.floor(p.X - PAD), math.floor(p.Y - PAD)
	local x1, y1 = math.ceil(p.X + s.X + PAD), math.ceil(p.Y + s.Y + PAD)
	panels[1].Position, panels[1].Size = UDim2.fromOffset(-BIG, -BIG), UDim2.fromOffset(3 * BIG, BIG + y0)
	panels[2].Position, panels[2].Size = UDim2.fromOffset(-BIG, y1), UDim2.fromOffset(3 * BIG, 2 * BIG)
	panels[3].Position, panels[3].Size = UDim2.fromOffset(-BIG, y0), UDim2.fromOffset(BIG + x0, y1 - y0)
	panels[4].Position, panels[4].Size = UDim2.fromOffset(x1, y0), UDim2.fromOffset(2 * BIG, y1 - y0)
	ring.Position, ring.Size = UDim2.fromOffset(x0, y0), UDim2.fromOffset(x1 - x0, y1 - y0)
end

local function step(dt: number)
	local g = gui
	if not g then
		return
	end
	local find = finder
	local target: GuiObject? = nil
	if find then
		local ok, found = pcall(find)
		if ok and typeof(found) == "Instance" and found:IsA("GuiObject") and onScreen(found) then
			target = found
		end
	end
	if target then
		place(target, g)
	end
	local want = if target and dimming then 1 else 0
	alpha += (want - alpha) * math.min(1, dt * 10)
	for _, f in panels do
		f.BackgroundTransparency = 1 - (1 - DIM) * alpha
	end
	ring.Visible = target ~= nil
	local pulse = 0.5 + 0.5 * math.sin(os.clock() * 5)
	ringStroke.Transparency = 0.35 * pulse
	glow.Transparency = 0.55 + 0.35 * pulse
	g.Enabled = target ~= nil or alpha > 0.01
	if not find and alpha <= 0.01 then
		g.Enabled = false
		if conn then
			conn:Disconnect()
			conn = nil
		end
	end
end

function Spotlight.Set(find: (() -> GuiObject?)?, dim: boolean?)
	build()
	finder = find
	dimming = dim == true
	if find and not conn then
		conn = RunService.RenderStepped:Connect(step)
	end
end

local function worldStep(loop: number)
	while worldLoop == loop do
		local find = worldFinder
		local h = highlight
		if not find or not h then
			return
		end
		local ok, found = pcall(find)
		local adornee = if ok and typeof(found) == "Instance" then found else nil
		if h.Adornee ~= adornee then
			h.Adornee = adornee
		end
		h.Enabled = adornee ~= nil
		h.OutlineTransparency = 0.1 + 0.3 * (0.5 + 0.5 * math.sin(os.clock() * 5))
		task.wait(0.25)
	end
end

function Spotlight.World(find: (() -> Instance?)?)
	worldFinder = find
	worldLoop += 1
	if not find then
		if highlight then
			highlight.Enabled = false
			highlight.Adornee = nil
		end
		return
	end
	if not highlight or not highlight.Parent then
		highlight = UI.new("Highlight", {
			Name = "KD_TutorialTarget",
			FillColor = AMBER,
			FillTransparency = 0.82,
			OutlineColor = AMBER,
			DepthMode = Enum.HighlightDepthMode.AlwaysOnTop,
			Enabled = false,
			Parent = Workspace.CurrentCamera,
		})
	end
	task.spawn(worldStep, worldLoop)
end

function Spotlight.Clear()
	Spotlight.Set(nil)
	Spotlight.World(nil)
end

return Spotlight

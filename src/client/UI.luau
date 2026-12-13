--!strict
-- Tiny UI toolkit: one theme and a declarative constructor so every screen looks consistent.
-- Buttons click and tick on hover (Sfx) and swell a touch under the mouse.

local TweenService = game:GetService("TweenService")

local Sfx = require(script.Parent.Sfx)

local UI = {}

UI.Theme = {
	Bg = Color3.fromRGB(24, 17, 13),
	Panel = Color3.fromRGB(40, 29, 22),
	Panel2 = Color3.fromRGB(58, 42, 31),
	Accent = Color3.fromRGB(232, 184, 82), -- gold (buttons that matter, the chosen tab)
	Accent2 = Color3.fromRGB(255, 214, 120),
	Text = Color3.fromRGB(245, 236, 226),
	Sub = Color3.fromRGB(180, 165, 150),
	Good = Color3.fromRGB(110, 210, 120),
	Bad = Color3.fromRGB(235, 85, 70),
	Blue = Color3.fromRGB(100, 180, 255),
	Title = Enum.Font.GothamBlack,
	Body = Enum.Font.GothamMedium,
	Bold = Enum.Font.GothamBold,
	-- the gold-framed wood look of the HUD's corners and the menu
	Gold = Color3.fromRGB(226, 182, 88),
	GoldLight = Color3.fromRGB(255, 226, 140),
	GoldDark = Color3.fromRGB(150, 104, 36),
	Wood = Color3.fromRGB(46, 32, 24),
	WoodLight = Color3.fromRGB(70, 50, 37),
	Fancy = Enum.Font.Fantasy,
}

local T = UI.Theme

type Props = { [string]: any }

function UI.new(class: string, props: Props?, children: { Instance }?): any
	local inst = Instance.new(class)
	local parent = nil
	if props then
		for k, v in props do
			if k == "Parent" then
				parent = v
			elseif type(k) == "string" then
				(inst :: any)[k] = v
			end
		end
	end
	if children then
		for _, c in children do
			c.Parent = inst
		end
	end
	if parent then
		inst.Parent = parent
	end
	return inst
end

function UI.corner(r: number?): UICorner
	return UI.new("UICorner", { CornerRadius = UDim.new(0, r or 8) })
end

function UI.stroke(color: Color3?, thickness: number?, transparency: number?): UIStroke
	return UI.new("UIStroke", {
		Color = color or T.Panel2,
		Thickness = thickness or 1,
		Transparency = transparency or 0,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
	})
end

-- A dark wooden plank with a gold frame (shaded top to bottom).
function UI.goldFrame(g: GuiObject, thickness: number?, wood: Color3?)
	g.BackgroundColor3 = wood or T.Wood
	g.BackgroundTransparency = 0.05
	for _, c in g:GetChildren() do
		if c:IsA("UIStroke") then
			c:Destroy()
		end
	end
	local stroke = UI.stroke(T.Gold, thickness or 2)
	UI.new("UIGradient", {
		Color = ColorSequence.new({
			ColorSequenceKeypoint.new(0, T.GoldLight),
			ColorSequenceKeypoint.new(0.5, T.Gold),
			ColorSequenceKeypoint.new(1, T.GoldDark),
		}),
		Rotation = 90,
		Parent = stroke,
	})
	stroke.Parent = g
end

-- Gold lettering: a light-to-dark gradient down the text.
function UI.goldText(l: GuiObject)
	(l :: any).TextColor3 = Color3.new(1, 1, 1)
	UI.new("UIGradient", {
		Color = ColorSequence.new({
			ColorSequenceKeypoint.new(0, T.GoldLight),
			ColorSequenceKeypoint.new(0.55, T.Gold),
			ColorSequenceKeypoint.new(1, T.GoldDark),
		}),
		Rotation = 90,
		Parent = l,
	})
end

function UI.pad(px: number): UIPadding
	local u = UDim.new(0, px)
	return UI.new("UIPadding", { PaddingTop = u, PaddingBottom = u, PaddingLeft = u, PaddingRight = u })
end

function UI.list(dir: Enum.FillDirection?, gap: number?, align: Enum.HorizontalAlignment?): UIListLayout
	return UI.new("UIListLayout", {
		FillDirection = dir or Enum.FillDirection.Vertical,
		Padding = UDim.new(0, gap or 6),
		SortOrder = Enum.SortOrder.LayoutOrder,
		HorizontalAlignment = align or Enum.HorizontalAlignment.Left,
	})
end

function UI.panel(props: Props): Frame
	local f = UI.new("Frame", {
		BackgroundColor3 = T.Panel,
		BackgroundTransparency = 0.08,
		BorderSizePixel = 0,
	})
	for k, v in props do
		if k ~= "Parent" then
			(f :: any)[k] = v
		end
	end
	UI.corner(10).Parent = f
	UI.stroke(Color3.fromRGB(150, 104, 36), 1, 0.45).Parent = f
	if props.Parent then
		f.Parent = props.Parent
	end
	return f
end

function UI.label(text: string, props: Props?): TextLabel
	local l = UI.new("TextLabel", {
		BackgroundTransparency = 1,
		Text = text,
		TextColor3 = T.Text,
		Font = T.Body,
		TextSize = 16,
		TextXAlignment = Enum.TextXAlignment.Left,
		Size = UDim2.new(1, 0, 0, 20),
	})
	if props then
		for k, v in props do
			if k ~= "Parent" then
				(l :: any)[k] = v
			end
		end
		if props.Parent then
			l.Parent = props.Parent
		end
	end
	return l
end

-- Hover and press feedback for any button: it swells a little under the mouse, dips as it's
-- pressed, ticks on hover and plays `click` (default "Click"; false for silence) when used.
local QUICK = TweenInfo.new(0.09, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
function UI.feel(b: GuiButton, click: (string | false)?)
	if b:GetAttribute("KD_Feel") then
		return
	end
	b:SetAttribute("KD_Feel", true)
	local scale = b:FindFirstChildOfClass("UIScale") or UI.new("UIScale", { Parent = b })
	local over = false
	local function to(v: number)
		TweenService:Create(scale, QUICK, { Scale = v }):Play()
	end
	b.MouseEnter:Connect(function()
		over = true
		if b.Active then
			to(1.04)
			Sfx.Play("Hover", { volume = 0.35 })
		end
	end)
	b.MouseLeave:Connect(function()
		over = false
		to(1)
	end)
	b.MouseButton1Down:Connect(function()
		to(0.95)
	end)
	b.MouseButton1Up:Connect(function()
		to(if over then 1.04 else 1)
	end)
	if click ~= false then
		local name = click or "Click"
		b.Activated:Connect(function()
			Sfx.Play(name)
		end)
	end
end

function UI.button(text: string, props: Props?, onClick: (() -> ())?): TextButton
	local b = UI.new("TextButton", {
		AutoButtonColor = true,
		BackgroundColor3 = T.Panel2,
		Text = text,
		TextColor3 = T.Text,
		Font = T.Bold,
		TextSize = 15,
		Size = UDim2.new(0, 110, 0, 32),
		BorderSizePixel = 0,
	})
	UI.corner(8).Parent = b
	local click: (string | false)? = nil
	if props then
		for k, v in props do
			if k == "Sound" then
				click = v
			elseif k ~= "Parent" then
				(b :: any)[k] = v
			end
		end
		if props.Parent then
			b.Parent = props.Parent
		end
	end
	UI.feel(b, click)
	if onClick then
		b.Activated:Connect(onClick)
	end
	return b
end

function UI.accent(b: GuiObject)
	b.BackgroundColor3 = T.Accent
	if b:IsA("TextButton") then
		b.TextColor3 = T.Bg
	end
end

function UI.scroll(props: Props): ScrollingFrame
	local s = UI.new("ScrollingFrame", {
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 6,
		ScrollBarImageColor3 = T.Accent,
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		CanvasSize = UDim2.new(),
		ScrollingDirection = Enum.ScrollingDirection.Y,
	})
	for k, v in props do
		if k ~= "Parent" then
			(s :: any)[k] = v
		end
	end
	if props.Parent then
		s.Parent = props.Parent
	end
	return s
end

function UI.clear(parent: Instance, keepLayouts: boolean?)
	for _, c in parent:GetChildren() do
		if keepLayouts and (c:IsA("UIListLayout") or c:IsA("UIGridLayout") or c:IsA("UIPadding")) then
			continue
		end
		c:Destroy()
	end
end

function UI.fmtTime(sec: number): string
	sec = math.max(0, math.floor(sec))
	return string.format("%d:%02d", sec // 60, sec % 60)
end

return UI

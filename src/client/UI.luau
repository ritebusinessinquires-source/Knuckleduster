--!strict
-- Tiny UI toolkit: one bright cartoon theme and a declarative constructor so every screen looks
-- consistent. Windows, buttons, wells and title banners wear the chunky frames in UIAssets
-- (9-sliced slabs with thick navy outlines and cut corners; a navy stroke stands in for any that
-- never uploaded), and lettering is white with a navy outline. Buttons come in roles (slate
-- "Button", green "Go" for buying and confirming, red "Bad" for closing, purple "Tile" for the
-- HUD's rail); they light up under the mouse or a controller's selection, sink in while pressed,
-- tick on hover and click when used (Sfx), and swell a touch under the mouse; moving a
-- controller's selection from one button to another ticks too. Icons come off UIAssets' sheet,
-- and UI.autoScale shrinks a whole screen to fit a phone (and grows it on a console's TV).
--
-- How a frame goes on (UI.steelFrame): the frame image is a child of the element, drawn under
-- its other children and stretched out over its padding. A list or grid layout would take that
-- image for one of its items, so in an element with a layout it sits in a Folder instead (layouts
-- only arrange their direct siblings). Children always draw over their parent, so on a text label
-- or button the image would hide the element's own text: a caption child draws the text again,
-- copying every text property as it changes, and the element's own letters are hidden with
-- MaxVisibleGraphemes 0 (which keeps its text size and layout). Callers go on setting Text,
-- TextColor3 and the rest on the element itself. The caption wears the navy outline (a UIStroke,
-- as thick as its text size calls for).

local GuiService = game:GetService("GuiService")
local TextService = game:GetService("TextService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local Sfx = require(script.Parent.Sfx)
local UIAssets = require(script.Parent.UIAssets)

local UI = {}

UI.Theme = {
	Bg = Color3.fromRGB(16, 28, 50), -- deep navy: wells, slots and the darkest fills
	Panel = Color3.fromRGB(54, 162, 210), -- the teal of a window
	Panel2 = Color3.fromRGB(84, 104, 158), -- slate blue: plain buttons and cards
	Accent = Color3.fromRGB(255, 204, 51), -- sunny yellow: whatever is on, chosen or lit
	Accent2 = Color3.fromRGB(255, 226, 122),
	Text = Color3.fromRGB(255, 255, 255),
	Sub = Color3.fromRGB(184, 210, 236), -- pale blue: second lines and hints
	Good = Color3.fromRGB(124, 228, 92),
	Bad = Color3.fromRGB(255, 98, 82),
	Blue = Color3.fromRGB(104, 204, 255),
	Steel = Color3.fromRGB(196, 212, 236), -- pale slate: rules, stand-in glyphs, scroll bars
	Ink = Color3.fromRGB(16, 24, 46), -- navy: the outline round frames, icons and lettering
	-- small lettering straight on a teal window (white or pale blue would fade into it; words in a
	-- navy well or on a slate card stay Text and Sub)
	OnPanel = Color3.fromRGB(16, 44, 78),
	OnPanelSub = Color3.fromRGB(22, 64, 104),
	Title = Enum.Font.FredokaOne, -- chunky rounded lettering: headings, prompts, buttons, big numbers
	Body = Enum.Font.GothamMedium,
	Bold = Enum.Font.GothamBold,
	Button = Enum.Font.FredokaOne,
	-- (older keys from the earlier themes, mapped onto this one)
	Gold = Color3.fromRGB(255, 204, 51),
	GoldLight = Color3.fromRGB(255, 226, 122),
	GoldDark = Color3.fromRGB(196, 132, 20),
	Wood = Color3.fromRGB(54, 162, 210),
	WoodLight = Color3.fromRGB(86, 196, 232),
	Fancy = Enum.Font.FredokaOne, -- show titles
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

-- Set every prop but Parent (and the "Sound" and "Role" pseudo-props): callers parent last, once
-- the object is finished.
local function apply(inst: Instance, props: Props?)
	if props then
		for k, v in props do
			if k ~= "Parent" and k ~= "Sound" and k ~= "Role" then
				(inst :: any)[k] = v
			end
		end
	end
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

-- A navy outline: the edge of a plain plate, and the stand-in frame wherever the art is missing.
local function bevel(thickness: number): UIStroke
	local s = UI.stroke(T.Ink, thickness)
	s.Name = "KD_Bevel"
	return s
end

-- The last input was a finger: taps fire MouseEnter but often no MouseLeave, so hover looks are
-- skipped (they would stick on).
local function touching(): boolean
	return UserInputService:GetLastInputType() == Enum.UserInputType.Touch
end

-- Frame skins ------------------------------------------------------------------------------

type Skin = {
	g: GuiObject,
	kind: string, -- the UIAssets frame it wears (a button swaps to its Hot / Down art by itself)
	maxScale: number,
	img: ImageLabel?, -- nil: the art is missing (or it's a text box) and an outline stands in
	bevel: UIStroke?,
	home: Folder?, -- where the image and caption sit while the element lays out its children
	caption: TextLabel?,
	outline: UIStroke?, -- the caption's navy outline
	tint: Color3?, -- UI.tint: the colour a white frame (Rarity, Burst) is dyed
	scale: number, -- the SliceScale in use
	out: number, -- px the image reaches past the element on every side
	hover: boolean,
	down: boolean,
	selected: boolean,
}

local skins: { [GuiObject]: Skin } = {}

-- How far each frame's corners may reach, as a share of the element's width (x) and height (y),
-- and the biggest SliceScale it gets: past that, corners meet or look clumsy. Bar and Header are
-- drawn to fill their height exactly (y = corner / art height).
type Fit = { x: number, y: number, max: number }
local BUTTON_FIT: Fit = { x = 0.28, y = 0.28, max = 0.75 }
local FIT: { [string]: Fit } = {
	Panel = { x = 0.45, y = 0.45, max = 1 },
	PanelFrame = { x = 0.45, y = 0.45, max = 1 },
	Button = BUTTON_FIT,
	Go = BUTTON_FIT,
	Bad = BUTTON_FIT,
	Tile = BUTTON_FIT,
	Card = { x = 0.3, y = 0.3, max = 0.6 },
	Rarity = BUTTON_FIT,
	Burst = { x = 0.25, y = 0.25, max = 0.6 },
	Inset = { x = 0.25, y = 0.25, max = 1 },
	Bar = { x = 0.45, y = 48 / 128, max = 1 },
	Header = { x = 0.45, y = 40 / 96, max = 1 },
}

-- The button roles: each has a lit look (Hot) for hover, selection and UI.accent; only the plain
-- Button has its own pressed art, the others darken while pressed.
local ROLES: { [string]: boolean } = { Button = true, Go = true, Bad = true, Tile = true }
local HOT_TINT = Color3.fromRGB(226, 246, 255) -- frames with no lit image brighten instead
local DOWN_TINT = Color3.fromRGB(200, 204, 214)
local WHITE = Color3.new(1, 1, 1)

local function times(a: Color3, b: Color3): Color3
	return Color3.new(a.R * b.R, a.G * b.G, a.B * b.B)
end

local function sizeOf(g: GuiObject): Vector2
	local a = g.AbsoluteSize
	if a.X >= 1 and a.Y >= 1 then
		return a
	end
	-- (not on screen yet: its offset size is the best guess)
	return Vector2.new(g.Size.X.Offset, g.Size.Y.Offset)
end

-- Sibling ZIndexBehavior (the usual): children draw over their parent anyway, so the frame goes
-- under the element's other children. Global: one stack for the whole screen, so the frame goes
-- level with its element and, being its child, draws just after it.
local function stack(skin: Skin)
	local g = skin.g
	local layer = g:FindFirstAncestorWhichIsA("LayerCollector")
	local global = layer ~= nil and (layer :: any).ZIndexBehavior == Enum.ZIndexBehavior.Global
	local z = if global then g.ZIndex else 0
	local img = skin.img
	if img then
		img.ZIndex = z
	end
	local cap = skin.caption
	if cap then
		cap.ZIndex = if global then g.ZIndex else 1
	end
end

-- Stretch the image over the element's padding (plus the outset), and keep it, and the caption,
-- out of the way of a layout.
local function place(skin: Skin)
	local g = skin.g
	local l, t, r, b = 0, 0, 0, 0
	local pad = g:FindFirstChildOfClass("UIPadding")
	if pad then
		local size = g.AbsoluteSize
		l = pad.PaddingLeft.Offset + pad.PaddingLeft.Scale * size.X
		r = pad.PaddingRight.Offset + pad.PaddingRight.Scale * size.X
		t = pad.PaddingTop.Offset + pad.PaddingTop.Scale * size.Y
		b = pad.PaddingBottom.Offset + pad.PaddingBottom.Scale * size.Y
	end
	local o = skin.out
	local img = skin.img
	if img then
		img.Position = UDim2.fromOffset(-l - o, -t - o)
		img.Size = UDim2.new(1, l + r + 2 * o, 1, t + b + 2 * o)
	end
	local laidOut = g:FindFirstChildWhichIsA("UILayout") ~= nil
	local old = skin.home
	if laidOut and not old then
		local f = Instance.new("Folder")
		f.Name = "KD_Steel"
		f.Parent = g
		skin.home = f
	elseif not laidOut and old then
		skin.home = nil
	end
	local parent: Instance = skin.home or g
	if img and img.Parent ~= parent then
		img.Parent = parent
	end
	local cap = skin.caption
	if cap and cap.Parent ~= parent then
		cap.Parent = parent
	end
	if old and not skin.home then
		old:Destroy()
	end
end

-- Size the corners to the element: as big as the art allows, never so big they meet.
local function fit(skin: Skin)
	local img = skin.img
	local frame = UIAssets.Frames[skin.kind]
	if not img or not frame then
		return
	end
	local size = sizeOf(skin.g)
	if size.X < 1 or size.Y < 1 then
		return
	end
	local sl = frame.slice
	if sl.Width <= 0 then
		-- (Round: fitted whole, nothing to slice, and its rim is its edge)
		if skin.out ~= 0 then
			skin.out = 0
			place(skin)
		end
		return
	end
	local rule = FIT[skin.kind] or FIT.Panel
	local cx = math.max(sl.Min.X, frame.size.X - sl.Max.X)
	local cy = math.max(sl.Min.Y, frame.size.Y - sl.Max.Y)
	local s = math.clamp(math.min(skin.maxScale, rule.max, rule.x * size.X / cx, rule.y * size.Y / cy), 0.1, 1)
	-- (small changes are let go: hover swells and opening tweens resize things every frame)
	if math.abs(s - skin.scale) > 0.02 then
		skin.scale = s
		img.SliceScale = s
		skin.out = math.max(1, math.floor(2 * s + 0.5))
		place(skin)
	end
end

-- Dark lettering would sink into the navy outline (and UI.accent sets it on a lit button): it
-- turns white.
local function captionColor(skin: Skin): Color3
	local c: Color3 = (skin.g :: any).TextColor3
	if c.R * 0.3 + c.G * 0.59 + c.B * 0.11 < 0.35 then
		return T.Text
	end
	return c
end

-- Show the state: a button's image swaps (its Hot art for hover, selection or UI.accent; the
-- plain Button sinks in while pressed, the other roles darken); other frames brighten or dim
-- (a dyed one, UI.tint, pales towards white when lit); a stand-in outline turns yellow when lit.
local function render(skin: Skin)
	local g = skin.g
	local lit = skin.hover or skin.selected or g.BackgroundColor3 == T.Accent
	local img = skin.img
	if img then
		local name = skin.kind
		local dye = skin.tint
		local tint = WHITE
		if ROLES[name] then
			if skin.down and name == "Button" then
				name = "ButtonDown"
			elseif skin.down then
				tint = DOWN_TINT
			elseif lit then
				name ..= "Hot"
			end
		elseif skin.down then
			tint = times(dye or WHITE, DOWN_TINT)
		elseif lit then
			tint = if dye then dye:Lerp(WHITE, 0.35) else HOT_TINT
		elseif dye then
			tint = dye
		end
		local art = UIAssets.Frames[name]
		if art and art.image ~= "" then
			img.Image = art.image
		end
		img.ImageColor3 = tint
	end
	local edge = skin.bevel
	if edge then
		edge.Color = if lit then T.Accent else T.Ink
	end
	local cap = skin.caption
	if cap then
		cap.TextColor3 = captionColor(skin)
	end
end

-- Every property that changes how text looks (TextColor3 is copied through captionColor).
local MIRRORED = {
	"Text",
	"TextTransparency",
	"TextStrokeColor3",
	"TextStrokeTransparency",
	"TextSize",
	"FontFace",
	"TextWrapped",
	"TextScaled",
	"TextXAlignment",
	"TextYAlignment",
	"TextTruncate",
	"RichText",
	"LineHeight",
}

-- How thick the navy outline round lettering is: about a tenth of its size, 1.5 to 3 px.
function UI.outlineFor(textSize: number): number
	return math.clamp(math.floor(textSize / 8 + 0.5), 1.5, 3)
end

-- Draw a text element's text again above its frame, with a navy outline (see the top of the
-- file).
local function lift(skin: Skin)
	local g = skin.g
	if not (g:IsA("TextLabel") or g:IsA("TextButton")) then
		return
	end
	local cap = Instance.new("TextLabel")
	cap.Name = "KD_Caption"
	cap.BackgroundTransparency = 1
	cap.Size = UDim2.fromScale(1, 1)
	local src = g :: any
	local dst = cap :: any
	for _, prop in MIRRORED do
		dst[prop] = src[prop]
		g:GetPropertyChangedSignal(prop):Connect(function()
			dst[prop] = src[prop]
		end)
	end
	skin.caption = cap
	cap.TextColor3 = captionColor(skin)
	g:GetPropertyChangedSignal("TextColor3"):Connect(function()
		cap.TextColor3 = captionColor(skin)
	end)
	local outline = UI.new("UIStroke", {
		Name = "KD_Outline",
		Color = T.Ink,
		Thickness = UI.outlineFor(src.TextSize),
		LineJoinMode = Enum.LineJoinMode.Round,
		Parent = cap,
	})
	skin.outline = outline
	g:GetPropertyChangedSignal("TextSize"):Connect(function()
		outline.Thickness = UI.outlineFor(src.TextSize)
	end)
	-- (a gradient only colours its own parent: lettering gradients move to the caption)
	for _, c in g:GetChildren() do
		if c:IsA("UIGradient") then
			c.Parent = cap
		end
	end
	src.MaxVisibleGraphemes = 0
	cap.Parent = skin.home or g
end

-- The controller's selection: a lit yellow outline (the button itself shows its Hot art too).
local selectionLook: Frame? = nil
local function selection(): Frame
	local f = selectionLook
	if f then
		return f
	end
	local made: Frame = UI.new("Frame", {
		Name = "KD_Selection",
		BackgroundColor3 = T.Accent,
		BackgroundTransparency = 0.88,
		Position = UDim2.fromOffset(-4, -4),
		Size = UDim2.new(1, 8, 1, 8),
	}, { UI.corner(6) :: Instance, UI.stroke(T.Accent, 3) })
	selectionLook = made
	return made
end

-- Moving a controller's selection from one button to another ticks (once, for every screen).
-- The first pick comes as a menu opens, with the menu's own sound, so it stays quiet.
local watching = false
local function watchSelection()
	if watching then
		return
	end
	watching = true
	local last = GuiService.SelectedObject
	GuiService:GetPropertyChangedSignal("SelectedObject"):Connect(function()
		local now = GuiService.SelectedObject
		if now and last and now ~= last then
			Sfx.Play("Select")
		end
		last = now
	end)
end

local function isRound(g: GuiObject, c: UICorner): boolean
	local size = sizeOf(g)
	local side = math.min(size.X, size.Y)
	return c.CornerRadius.Scale >= 0.5 or (side > 0 and c.CornerRadius.Offset >= side / 2)
end

local function hookButton(skin: Skin, b: GuiButton)
	b.AutoButtonColor = false
	b.SelectionImageObject = selection()
	b.MouseEnter:Connect(function()
		if not touching() then
			skin.hover = true
			render(skin)
		end
	end)
	b.MouseLeave:Connect(function()
		skin.hover = false
		skin.down = false
		render(skin)
	end)
	b.MouseButton1Down:Connect(function()
		skin.down = true
		render(skin)
	end)
	b.MouseButton1Up:Connect(function()
		skin.down = false
		render(skin)
	end)
	b.Activated:Connect(function()
		skin.down = false
		if touching() then
			skin.hover = false
		end
		render(skin)
	end)
	b.SelectionGained:Connect(function()
		skin.selected = true
		render(skin)
	end)
	b.SelectionLost:Connect(function()
		skin.selected = false
		render(skin)
	end)
end

-- Dress a GuiObject in a frame from UIAssets.Frames: "Panel" (a teal window; the default for
-- anything but a button), "PanelFrame", "Card" (a raised slate card in a well), a button role
-- ("Button", the default for buttons; "Go", "Bad" or "Tile": each lights up and sinks in by
-- itself), "Inset" (a sunken well), "Bar", "Header" (a title banner), "Round", or a white one to
-- dye with UI.tint: "Rarity" (a card in a rarity's colour) or "Burst" (a sunburst). The frame is
-- sized to the element (SliceScale from its size, at most `maxScale`), a little outset, drawn
-- under the element's children, and never takes clicks. Calling it again changes the kind.
-- Returns the frame image (nil if a stroke stood in: the art is missing, or the element is a
-- TextBox, whose typing an image on top would hide). An ImageLabel's or ImageButton's own image
-- would be hidden too: put icons on a child (UI.icon) instead. A UICorner of half the button's
-- size or more added to a framed button turns it into the Round button.
function UI.steelFrame(g: GuiObject, kind: string?, maxScale: number?): ImageLabel?
	local want = kind or (if g:IsA("GuiButton") then "Button" else "Panel")
	if want == "ButtonDown" then
		want = "Button"
	elseif string.sub(want, -3) == "Hot" and ROLES[string.sub(want, 1, -4)] then
		want = string.sub(want, 1, -4)
	end
	local had = skins[g]
	if had then
		if maxScale then
			had.maxScale = maxScale
		end
		local img = had.img
		if had.kind ~= want then
			had.kind = want
			if img then
				UIAssets.SetFrame(img, want, 1)
			end
		end
		had.scale = -1
		fit(had)
		render(had)
		return img
	end
	watchSelection()
	local skin: Skin = {
		g = g,
		kind = want,
		maxScale = maxScale or 1,
		img = nil,
		bevel = nil,
		home = nil,
		caption = nil,
		outline = nil,
		tint = nil,
		scale = -1,
		out = 1,
		hover = false,
		down = false,
		selected = false,
	}
	skins[g] = skin
	-- (an older border stroke would draw round the outside of the frame)
	for _, c in g:GetChildren() do
		if c:IsA("UIStroke") and c.ApplyStrokeMode == Enum.ApplyStrokeMode.Border then
			c.Enabled = false
		end
	end
	local art = UIAssets.Frames[want]
	if art and art.image ~= "" and not g:IsA("TextBox") then
		local img = Instance.new("ImageLabel")
		img.Name = "KD_Steel"
		img.BackgroundTransparency = 1
		UIAssets.SetFrame(img, want, 1)
		img.Parent = g
		skin.img = img
		g.BackgroundTransparency = 1
		lift(skin)
	else
		local edge = bevel(2)
		edge.Parent = g
		skin.bevel = edge
	end
	place(skin)
	stack(skin)
	fit(skin)
	render(skin)

	local function watchPad(p: UIPadding)
		p.Changed:Connect(function()
			place(skin)
		end)
	end
	local pad = g:FindFirstChildOfClass("UIPadding")
	if pad then
		watchPad(pad)
	end
	g:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
		fit(skin)
	end)
	g:GetPropertyChangedSignal("ZIndex"):Connect(function()
		stack(skin)
	end)
	g.AncestryChanged:Connect(function()
		stack(skin)
	end)
	g:GetPropertyChangedSignal("BackgroundColor3"):Connect(function()
		render(skin)
	end)
	g.ChildAdded:Connect(function(c)
		if c:IsA("UIPadding") then
			watchPad(c)
			place(skin)
		elseif c:IsA("UILayout") then
			place(skin)
		elseif c:IsA("UICorner") and ROLES[skin.kind] and isRound(g, c) then
			UI.steelFrame(g, "Round")
		end
	end)
	g.ChildRemoved:Connect(function(c)
		if c:IsA("UIPadding") or c:IsA("UILayout") then
			place(skin)
		end
	end)
	g.Destroying:Connect(function()
		skins[g] = nil
	end)
	if g:IsA("GuiButton") then
		hookButton(skin, g)
	end
	return skin.img
end

-- Dye a framed element's art (white frames, Rarity and Burst, take the colour as it is); nil
-- takes the dye off. A stand-in outline (no art) is left as it is.
function UI.tint(g: GuiObject, color: Color3?)
	local skin = skins[g]
	if skin then
		skin.tint = color
		render(skin)
	end
end

-- The old gold frame is now the window frame. (`_thickness` isn't needed any more: the frame
-- sizes itself to the element; `wood` colours the plate only if the art is missing.)
function UI.goldFrame(g: GuiObject, _thickness: number?, wood: Color3?)
	g.BackgroundColor3 = wood or T.Wood
	g.BackgroundTransparency = 0.05
	UI.steelFrame(g, "Panel")
end

-- Title lettering: white with a touch of sky blue at the foot, in a thick navy outline.
local TITLE_SHADE = ColorSequence.new({
	ColorSequenceKeypoint.new(0, Color3.fromRGB(255, 255, 255)),
	ColorSequenceKeypoint.new(0.55, Color3.fromRGB(255, 255, 255)),
	ColorSequenceKeypoint.new(1, Color3.fromRGB(206, 236, 255)),
})
function UI.goldText(l: GuiObject)
	local t = l :: any
	t.TextColor3 = Color3.new(1, 1, 1)
	t.TextStrokeColor3 = T.Ink
	t.TextStrokeTransparency = math.min(t.TextStrokeTransparency, 0.35)
	local skin = skins[l]
	local target: Instance = (skin and skin.caption) or l
	for _, c in target:GetChildren() do
		if c:IsA("UIGradient") then
			c:Destroy()
		end
	end
	UI.new("UIGradient", { Color = TITLE_SHADE, Rotation = 90, Parent = target })
	UI.outline(target, math.max(2, UI.outlineFor(t.TextSize)))
end

-- A navy outline round some lettering (once; again changes its thickness).
function UI.outline(l: Instance, thickness: number?): UIStroke
	local had = l:FindFirstChild("KD_Outline")
	local s: UIStroke = if had and had:IsA("UIStroke")
		then had
		else UI.new("UIStroke", { Name = "KD_Outline", Color = T.Ink, LineJoinMode = Enum.LineJoinMode.Round, Parent = l })
	s.Thickness = thickness or UI.outlineFor((l :: any).TextSize)
	return s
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

-- A plain slate plate with a navy edge: cards and rows inside a window (UI.steelFrame gives one
-- the Card art).
function UI.panel(props: Props): Frame
	local f = UI.new("Frame", {
		BackgroundColor3 = T.Panel2,
		BackgroundTransparency = 0.04,
		BorderSizePixel = 0,
	})
	apply(f, props)
	UI.corner(4).Parent = f
	local edge = bevel(2)
	edge.Parent = f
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
-- (A finger gets no hover: a tap would leave it swollen.)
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
		if b.Active and not touching() then
			over = true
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

-- A cartoon button (see UI.steelFrame) with white outlined lettering. Props as for UI.new, plus
-- Sound: the sound it makes when used ("Click" by default, false for none), and Role: "Go" (green:
-- buy, play, confirm), "Bad" (red: close, give up) or "Tile" (purple), the slate Button if not
-- given.
function UI.button(text: string, props: Props?, onClick: (() -> ())?): TextButton
	local b = UI.new("TextButton", {
		AutoButtonColor = false,
		BackgroundColor3 = T.Panel2,
		Text = text,
		TextColor3 = T.Text,
		TextStrokeColor3 = T.Ink,
		TextStrokeTransparency = 0.35,
		Font = T.Button,
		TextSize = 16,
		Size = UDim2.new(0, 110, 0, 32),
		BorderSizePixel = 0,
	})
	UI.corner(4).Parent = b
	local click: (string | false)? = nil
	local role = "Button"
	if props then
		click = props.Sound
		role = props.Role or role
		apply(b, props)
	end
	UI.steelFrame(b, role)
	UI.feel(b, click)
	if onClick then
		b.Activated:Connect(onClick)
	end
	if props and props.Parent then
		b.Parent = props.Parent
	end
	return b
end

-- Light a button up as the chosen one (the tab that's open, the option picked): it shows its Hot
-- art; UI.setAccent(b, false) (or setting its BackgroundColor3 back to Panel2) puts it out again.
-- (For the button that matters, the one that buys or goes, give it the "Go" role instead.)
function UI.accent(b: GuiObject)
	b.BackgroundColor3 = T.Accent
	if b:IsA("TextButton") then
		b.TextColor3 = T.Bg
	end
end

function UI.setAccent(b: GuiObject, on: boolean)
	if on then
		UI.accent(b)
		return
	end
	b.BackgroundColor3 = T.Panel2
	if b:IsA("TextButton") then
		b.TextColor3 = T.Text
	end
end

function UI.scroll(props: Props): ScrollingFrame
	local s = UI.new("ScrollingFrame", {
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 6,
		ScrollBarImageColor3 = T.Steel,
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

-- Empty a container. A frame's own parts (named KD_...) stay: they're the container's,
-- not its contents.
function UI.clear(parent: Instance, keepLayouts: boolean?)
	for _, c in parent:GetChildren() do
		if keepLayouts and (c:IsA("UIListLayout") or c:IsA("UIGridLayout") or c:IsA("UIPadding")) then
			continue
		end
		if string.sub(c.Name, 1, 3) == "KD_" then
			continue
		end
		c:Destroy()
	end
end

function UI.fmtTime(sec: number): string
	sec = math.max(0, math.floor(sec))
	return string.format("%d:%02d", sec // 60, sec % 60)
end

-- Icons and plates ---------------------------------------------------------------------------

-- What stands in for an icon if the sheet isn't there.
local GLYPHS: { [string]: string } = {
	Menu = "≡",
	Moves = "✊",
	Close = "✕",
	Back = "◀",
	Next = "▶",
	Help = "?",
	Check = "✓",
	Plus = "+",
	Minus = "–",
	Play = "▶",
	Star = "★",
	Info = "i",
	Coin = "$",
}

-- Put a named icon from UIAssets.Icons on an image (or a short text glyph, if the sheet isn't
-- there).
function UI.setIcon(img: ImageLabel, name: string)
	local glyph = img:FindFirstChild("Glyph")
	if UIAssets.SetIcon(img, name) then
		if glyph then
			glyph:Destroy()
		end
		return
	end
	img.Image = ""
	local text = GLYPHS[name] or string.upper(string.sub(name, 1, 1))
	if glyph and glyph:IsA("TextLabel") then
		glyph.Text = text
		return
	end
	UI.new("TextLabel", {
		Name = "Glyph",
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		Text = text,
		TextScaled = true,
		Font = T.Title,
		TextColor3 = T.Steel,
		TextStrokeColor3 = T.Ink,
		TextStrokeTransparency = 0.3,
		Parent = img,
	})
end

-- A cartoon icon (32 px unless props say otherwise; they read best at 28-48).
function UI.icon(name: string, props: Props?): ImageLabel
	local img: ImageLabel = UI.new("ImageLabel", {
		Name = "Icon",
		BackgroundTransparency = 1,
		ScaleType = Enum.ScaleType.Fit,
		Size = UDim2.fromOffset(32, 32),
	})
	UI.setIcon(img, name)
	apply(img, props)
	if props and props.Parent then
		img.Parent = props.Parent
	end
	return img
end

-- The size `text` takes in a legacy font, wrapped at `width` (default: one line).
function UI.textSize(text: string, size: number, font: Enum.Font, width: number?): Vector2
	return TextService:GetTextSize(text, size, font, Vector2.new(width or 4000, 4000))
end

-- A key hint: yellow lettering in a small navy well ("M", "F2", "RB"), as wide as its text.
function UI.keycap(text: string, props: Props?): TextLabel
	local l: TextLabel = UI.new("TextLabel", {
		Name = "Key",
		BackgroundColor3 = T.Bg,
		Text = text,
		TextColor3 = T.Accent,
		TextStrokeColor3 = T.Ink,
		TextStrokeTransparency = 0.6,
		Font = T.Bold,
		TextSize = 11,
		Size = UDim2.fromOffset(18, 16),
	})
	apply(l, props)
	local function width()
		local h = l.Size.Y.Offset
		local w = math.ceil(UI.textSize(l.Text, l.TextSize, l.Font).X) + 8
		l.Size = UDim2.fromOffset(math.max(h, w), h)
	end
	width()
	l:GetPropertyChangedSignal("Text"):Connect(width)
	l:GetPropertyChangedSignal("TextSize"):Connect(width)
	UI.steelFrame(l, "Inset")
	if props and props.Parent then
		l.Parent = props.Parent
	end
	return l
end

-- A sunken navy track with a yellow-to-orange fill (XP, progress): returns the track and the
-- fill; set the fill's Size to UDim2.fromScale(share, 1).
function UI.track(props: Props?): (Frame, Frame)
	local track: Frame = UI.new("Frame", {
		Name = "Track",
		BackgroundColor3 = T.Bg,
		BorderSizePixel = 0,
		Size = UDim2.new(1, 0, 0, 12),
	})
	apply(track, props)
	UI.steelFrame(track, "Inset")
	local inner = UI.new("Frame", {
		Name = "Inner",
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(2, 2),
		Size = UDim2.new(1, -4, 1, -4),
		ClipsDescendants = true,
		Parent = track,
	})
	local fill: Frame = UI.new("Frame", {
		Name = "Fill",
		BackgroundColor3 = T.Accent,
		BorderSizePixel = 0,
		Size = UDim2.fromScale(0, 1),
		Parent = inner,
	}, {
		UI.corner(2) :: Instance,
		UI.new("UIGradient", { Color = ColorSequence.new(Color3.new(1, 1, 1), Color3.fromRGB(246, 168, 120)), Rotation = 90 }),
	})
	if props and props.Parent then
		track.Parent = props.Parent
	end
	return track, fill
end

-- How far in from each end a plate's text starts, at `height` px, clear of the cut ends (Header
-- and Bar; an Inset well has none).
function UI.plateEnds(height: number, kind: string?): number
	if kind == "Inset" then
		return 6
	end
	return math.floor(height * 0.5 + 0.5)
end

-- Text on a banner: a window's title, a toast, a feed line. Header (deep teal, cut ends) by
-- default; "Bar" is the long green bar, "Inset" a navy well. Give it a fixed Size (240 x 36 by
-- default): the padding that keeps the text off the ends is set from its height.
function UI.plate(text: string, props: Props?, kind: string?): TextLabel
	local k = kind or "Header"
	local l: TextLabel = UI.new("TextLabel", {
		Name = "Plate",
		BackgroundColor3 = T.Panel,
		Text = text,
		TextColor3 = T.Text,
		TextStrokeColor3 = T.Ink,
		TextStrokeTransparency = 0.3,
		Font = T.Title,
		TextSize = 18,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Size = UDim2.fromOffset(240, 36),
	})
	apply(l, props)
	local ends = UI.plateEnds(l.Size.Y.Offset, k)
	UI.new("UIPadding", { PaddingLeft = UDim.new(0, ends), PaddingRight = UDim.new(0, ends), Parent = l })
	UI.steelFrame(l, k)
	if props and props.Parent then
		l.Parent = props.Parent
	end
	return l
end

-- A button with an icon, and its text beside the icon (or the icon alone if `text` is "").
function UI.iconButton(icon: string, text: string, props: Props?, onClick: (() -> ())?): TextButton
	local b = UI.button(text, props, onClick)
	local h = b.Size.Y.Offset
	local size = if h > 0 then math.clamp(h - 12, 14, 40) else 24
	if text == "" then
		UI.icon(icon, { Size = UDim2.fromOffset(size, size), AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), Parent = b })
		return b
	end
	UI.new("UIPadding", { PaddingLeft = UDim.new(0, size + 14), PaddingRight = UDim.new(0, 8), Parent = b })
	b.TextXAlignment = Enum.TextXAlignment.Left
	UI.icon(icon, { Size = UDim2.fromOffset(size, size), AnchorPoint = Vector2.new(0, 0.5), Position = UDim2.new(0, -(size + 6), 0.5, 0), Parent = b })
	return b
end

-- Fade a piece of UI out over `time` seconds: its text, images, backgrounds and strokes.
function UI.fadeOut(root: GuiObject, time: number)
	local info = TweenInfo.new(time)
	local function go(o: Instance)
		if o:IsA("TextLabel") or o:IsA("TextButton") or o:IsA("TextBox") then
			TweenService:Create(o, info, { TextTransparency = 1, TextStrokeTransparency = 1 }):Play()
		end
		if o:IsA("ImageLabel") or o:IsA("ImageButton") then
			TweenService:Create(o, info, { ImageTransparency = 1 }):Play()
		end
		if o:IsA("GuiObject") and o.BackgroundTransparency < 1 then
			TweenService:Create(o, info, { BackgroundTransparency = 1 }):Play()
		end
		if o:IsA("UIStroke") then
			TweenService:Create(o, info, { Transparency = 1 }):Play()
		end
	end
	go(root)
	for _, d in root:GetDescendants() do
		go(d)
	end
end

-- Screen scale ------------------------------------------------------------------------------

-- Everything is laid out for a 1280 x 720 screen; smaller screens (phones) shrink it to fit, down
-- to 0.6, and bigger ones grow it a little, up to 1.25 (a 1080p monitor: more room, and buttons
-- and lettering that aren't tiny). A console's TV grows it all the way, up to 1.5: it's read from
-- across the room, so a 1080p TV shows it just as a 720p screen would.
local TEN_FOOT = GuiService:IsTenFootInterface()
local function screenFactor(): number
	local cam = Workspace.CurrentCamera
	local v = if cam then cam.ViewportSize else Vector2.new(1280, 720)
	if v.X < 2 or v.Y < 2 then
		return 1
	end
	return math.clamp(math.min(v.X / 1280, v.Y / 720), 0.6, if TEN_FOOT then 1.5 else 1.25)
end

local autoScales: { UIScale } = {}
local scaleWatchers: { (number) -> () } = {}
local followingCamera = false
local lastFactor = -1

local function rescale()
	local f = screenFactor()
	for i = #autoScales, 1, -1 do
		local s = autoScales[i]
		if s.Parent then
			s.Scale = f
		else
			table.remove(autoScales, i)
		end
	end
	if f ~= lastFactor then
		lastFactor = f
		for _, fn in scaleWatchers do
			fn(f)
		end
	end
end

local function followCamera()
	local conn: RBXScriptConnection? = nil
	local function follow()
		if conn then
			conn:Disconnect()
		end
		local cam = Workspace.CurrentCamera
		if cam then
			conn = cam:GetPropertyChangedSignal("ViewportSize"):Connect(rescale)
		end
		rescale()
	end
	Workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(follow)
	follow()
end

-- The scale UI.autoScale is using now (for laying things out by hand).
function UI.screenScale(): number
	return screenFactor()
end

-- Call `fn` with the screen scale now and whenever it changes. A UIScale on a ScreenGui shrinks
-- each of its frames about its anchor point but leaves its Position be: a frame placed some
-- design px from an edge or from another frame scales that offset itself, here.
function UI.onScale(fn: (number) -> ())
	table.insert(scaleWatchers, fn)
	fn(screenFactor())
	if not followingCamera then
		followingCamera = true
		followCamera()
	end
end

-- Scale a whole screen to the viewport (a UIScale on it, kept up to date). Keep full-screen
-- overlays in a ScreenGui of their own: a scaled one may not reach the edges; and size a frame
-- that should fill the screen in design px from the screen's size (as client/Menu does), not as
-- a share of it, which shrinks with the scale.
function UI.autoScale(gui: LayerCollector): UIScale
	local had = gui:FindFirstChild("KD_AutoScale")
	if had and had:IsA("UIScale") then
		return had
	end
	local s: UIScale = UI.new("UIScale", { Name = "KD_AutoScale", Scale = screenFactor(), Parent = gui })
	table.insert(autoScales, s)
	if not followingCamera then
		followingCamera = true
		followCamera()
	end
	return s
end

return UI

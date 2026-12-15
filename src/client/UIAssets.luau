--!strict
-- The cartoon interface's images: chunky outlined frames for windows, buttons and banners,
-- and one sheet of icons. Drawn and uploaded by tools/make_ui_art.py, which also
-- writes this file from its upload manifest (change the script, not this file). An image
-- that never finished uploading is "", and SetFrame/SetIcon return false so callers can
-- fall back to plain frames and text.
--
-- Frames are 9-sliced: ScaleType Slice, SliceCenter = slice, and SliceScale shrinks the
-- corners on small elements (keep each corner under half the element's size). Every frame
-- is lit from the top left and outlined in the same navy, so they all sit together.

export type Slice = { image: string, slice: Rect, size: Vector2 }
export type Icon = { image: string, offset: Vector2, size: Vector2 }

local UIAssets = {}

UIAssets.Frames = {
	-- Window body: bright teal with a 7 px navy outline and the top-left and bottom-right corners cut.
	-- Corners are 72 px: SliceScale 0.8-1 for windows, 0.4-0.6 for smaller panels.
	Panel = {
		image = "rbxassetid://124170186599731",
		slice = Rect.new(72, 72, 184, 184),
		size = Vector2.new(256, 256),
	},
	-- The Panel with a see-through middle, to lay over an existing frame.
	PanelFrame = {
		image = "rbxassetid://81682287196993",
		slice = Rect.new(72, 72, 184, 184),
		size = Vector2.new(256, 256),
	},
	-- Slate-blue slab with a dark side below: plain buttons and tabs. Corners are 32 px: SliceScale 0.5
	-- under ~72 px, 0.3 under ~40.
	Button = {
		image = "rbxassetid://86043657735812",
		slice = Rect.new(32, 32, 96, 96),
		size = Vector2.new(128, 128),
	},
	-- Button pressed in (same size and slice as Button: swap Image on press).
	ButtonDown = {
		image = "rbxassetid://112635264050960",
		slice = Rect.new(32, 32, 96, 96),
		size = Vector2.new(128, 128),
	},
	-- Light cyan Button: hover, gamepad selection and the chosen tab.
	ButtonHot = {
		image = "rbxassetid://80946270287658",
		slice = Rect.new(32, 32, 96, 96),
		size = Vector2.new(128, 128),
	},
	-- Green Button: buying, playing, confirming (GoHot under the mouse).
	Go = {
		image = "rbxassetid://74541230034991",
		slice = Rect.new(32, 32, 96, 96),
		size = Vector2.new(128, 128),
	},
	-- Go, lit.
	GoHot = {
		image = "rbxassetid://82744709627623",
		slice = Rect.new(32, 32, 96, 96),
		size = Vector2.new(128, 128),
	},
	-- Red Button: closing and giving up (BadHot under the mouse).
	Bad = {
		image = "rbxassetid://135213146700201",
		slice = Rect.new(32, 32, 96, 96),
		size = Vector2.new(128, 128),
	},
	-- Bad, lit.
	BadHot = {
		image = "rbxassetid://120797100724875",
		slice = Rect.new(32, 32, 96, 96),
		size = Vector2.new(128, 128),
	},
	-- Purple Button: the HUD's icon rail (TileHot under the mouse).
	Tile = {
		image = "rbxassetid://118868563240721",
		slice = Rect.new(32, 32, 96, 96),
		size = Vector2.new(128, 128),
	},
	-- Tile, lit.
	TileHot = {
		image = "rbxassetid://72542909602963",
		slice = Rect.new(32, 32, 96, 96),
		size = Vector2.new(128, 128),
	},
	-- Raised slate card for rows and tiles in a window's well. Corners are 32 px.
	Card = {
		image = "rbxassetid://84608737470260",
		slice = Rect.new(32, 32, 96, 96),
		size = Vector2.new(128, 128),
	},
	-- White Button to tint (ImageColor3) with a rarity's colour: move cards.
	Rarity = {
		image = "rbxassetid://107042173595626",
		slice = Rect.new(32, 32, 96, 96),
		size = Vector2.new(128, 128),
	},
	-- White sunburst picture well in a thin navy rim, tinted like its card. Corners are 16 px.
	Burst = {
		image = "rbxassetid://85972340452218",
		slice = Rect.new(16, 16, 112, 112),
		size = Vector2.new(128, 128),
	},
	-- Round slate button ringed in navy. Not sliced: ScaleType Fit.
	Round = {
		image = "rbxassetid://110897638583811",
		slice = Rect.new(0, 0, 0, 0),
		size = Vector2.new(256, 256),
	},
	-- Long green bar button; only the middle stretches. SliceScale 0.5 at 64 px tall.
	Bar = {
		image = "rbxassetid://128200516452498",
		slice = Rect.new(112, 48, 400, 80),
		size = Vector2.new(512, 128),
	},
	-- Dark navy well, shaded as if cut in: slots, text boxes, progress tracks, lists. SliceScale 0.5 under
	-- ~32 px.
	Inset = {
		image = "rbxassetid://119099080132626",
		slice = Rect.new(16, 16, 48, 48),
		size = Vector2.new(64, 64),
	},
	-- A small round white knob with a navy ring (slider handles). Not sliced.
	Rivet = {
		image = "rbxassetid://101813036600892",
		slice = Rect.new(0, 0, 0, 0),
		size = Vector2.new(32, 32),
	},
	-- Deep teal title banner with cut ends; only the middle stretches. SliceScale 0.5 at 48 px tall.
	Header = {
		image = "rbxassetid://136484534040740",
		slice = Rect.new(96, 40, 416, 56),
		size = Vector2.new(512, 96),
	},
} :: { [string]: Slice }

-- Icons share one sheet of 128 px cells: glossy coloured glyphs in a thick navy outline
-- with a shadow below, on a see-through background. Drawn to read at 28-48 px.
UIAssets.Icons = {
	Menu = { image = "rbxassetid://85264978338193", offset = Vector2.new(0, 0), size = Vector2.new(128, 128) },
	Moves = { image = "rbxassetid://85264978338193", offset = Vector2.new(128, 0), size = Vector2.new(128, 128) },
	Training = { image = "rbxassetid://85264978338193", offset = Vector2.new(256, 0), size = Vector2.new(128, 128) },
	Arena = { image = "rbxassetid://85264978338193", offset = Vector2.new(384, 0), size = Vector2.new(128, 128) },
	Controls = { image = "rbxassetid://85264978338193", offset = Vector2.new(512, 0), size = Vector2.new(128, 128) },
	Admin = { image = "rbxassetid://85264978338193", offset = Vector2.new(640, 0), size = Vector2.new(128, 128) },
	Build = { image = "rbxassetid://85264978338193", offset = Vector2.new(768, 0), size = Vector2.new(128, 128) },
	Shop = { image = "rbxassetid://85264978338193", offset = Vector2.new(896, 0), size = Vector2.new(128, 128) },
	Codes = { image = "rbxassetid://85264978338193", offset = Vector2.new(0, 128), size = Vector2.new(128, 128) },
	Close = { image = "rbxassetid://85264978338193", offset = Vector2.new(128, 128), size = Vector2.new(128, 128) },
	Back = { image = "rbxassetid://85264978338193", offset = Vector2.new(256, 128), size = Vector2.new(128, 128) },
	Next = { image = "rbxassetid://85264978338193", offset = Vector2.new(384, 128), size = Vector2.new(128, 128) },
	Punch = { image = "rbxassetid://85264978338193", offset = Vector2.new(512, 128), size = Vector2.new(128, 128) },
	Kick = { image = "rbxassetid://85264978338193", offset = Vector2.new(640, 128), size = Vector2.new(128, 128) },
	Grab = { image = "rbxassetid://85264978338193", offset = Vector2.new(768, 128), size = Vector2.new(128, 128) },
	Jump = { image = "rbxassetid://85264978338193", offset = Vector2.new(896, 128), size = Vector2.new(128, 128) },
	Lock = { image = "rbxassetid://85264978338193", offset = Vector2.new(0, 256), size = Vector2.new(128, 128) },
	Run = { image = "rbxassetid://85264978338193", offset = Vector2.new(128, 256), size = Vector2.new(128, 128) },
	Crouch = { image = "rbxassetid://85264978338193", offset = Vector2.new(256, 256), size = Vector2.new(128, 128) },
	Respawn = { image = "rbxassetid://85264978338193", offset = Vector2.new(384, 256), size = Vector2.new(128, 128) },
	GiveUp = { image = "rbxassetid://85264978338193", offset = Vector2.new(512, 256), size = Vector2.new(128, 128) },
	Taunt = { image = "rbxassetid://85264978338193", offset = Vector2.new(640, 256), size = Vector2.new(128, 128) },
	Spin = { image = "rbxassetid://85264978338193", offset = Vector2.new(768, 256), size = Vector2.new(128, 128) },
	Help = { image = "rbxassetid://85264978338193", offset = Vector2.new(896, 256), size = Vector2.new(128, 128) },
	Coin = { image = "rbxassetid://85264978338193", offset = Vector2.new(0, 384), size = Vector2.new(128, 128) },
	Star = { image = "rbxassetid://85264978338193", offset = Vector2.new(128, 384), size = Vector2.new(128, 128) },
	Daily = { image = "rbxassetid://85264978338193", offset = Vector2.new(256, 384), size = Vector2.new(128, 128) },
	Settings = { image = "rbxassetid://85264978338193", offset = Vector2.new(384, 384), size = Vector2.new(128, 128) },
	Sound = { image = "rbxassetid://85264978338193", offset = Vector2.new(512, 384), size = Vector2.new(128, 128) },
	Mute = { image = "rbxassetid://85264978338193", offset = Vector2.new(640, 384), size = Vector2.new(128, 128) },
	Check = { image = "rbxassetid://85264978338193", offset = Vector2.new(768, 384), size = Vector2.new(128, 128) },
	Plus = { image = "rbxassetid://85264978338193", offset = Vector2.new(896, 384), size = Vector2.new(128, 128) },
	Minus = { image = "rbxassetid://85264978338193", offset = Vector2.new(0, 512), size = Vector2.new(128, 128) },
	Padlock = { image = "rbxassetid://85264978338193", offset = Vector2.new(128, 512), size = Vector2.new(128, 128) },
	Trophy = { image = "rbxassetid://85264978338193", offset = Vector2.new(256, 512), size = Vector2.new(128, 128) },
	Play = { image = "rbxassetid://85264978338193", offset = Vector2.new(384, 512), size = Vector2.new(128, 128) },
	Info = { image = "rbxassetid://85264978338193", offset = Vector2.new(512, 512), size = Vector2.new(128, 128) },
	Shield = { image = "rbxassetid://85264978338193", offset = Vector2.new(640, 512), size = Vector2.new(128, 128) },
	Person = { image = "rbxassetid://85264978338193", offset = Vector2.new(768, 512), size = Vector2.new(128, 128) },
	Bolt = { image = "rbxassetid://85264978338193", offset = Vector2.new(896, 512), size = Vector2.new(128, 128) },
	Eye = { image = "rbxassetid://85264978338193", offset = Vector2.new(0, 640), size = Vector2.new(128, 128) },
} :: { [string]: Icon }

-- Every image above, for ContentProvider:PreloadAsync.
UIAssets.Preload = {
	"rbxassetid://124170186599731",
	"rbxassetid://81682287196993",
	"rbxassetid://86043657735812",
	"rbxassetid://112635264050960",
	"rbxassetid://80946270287658",
	"rbxassetid://74541230034991",
	"rbxassetid://82744709627623",
	"rbxassetid://135213146700201",
	"rbxassetid://120797100724875",
	"rbxassetid://118868563240721",
	"rbxassetid://72542909602963",
	"rbxassetid://84608737470260",
	"rbxassetid://107042173595626",
	"rbxassetid://85972340452218",
	"rbxassetid://110897638583811",
	"rbxassetid://128200516452498",
	"rbxassetid://119099080132626",
	"rbxassetid://101813036600892",
	"rbxassetid://136484534040740",
	"rbxassetid://85264978338193",
} :: { string }

-- Put a named icon on an image; false (and nothing changes) if there is no such icon or
-- its sheet isn't uploaded.
function UIAssets.SetIcon(target: ImageLabel | ImageButton, name: string): boolean
	local icon = UIAssets.Icons[name]
	if not icon or icon.image == "" then
		return false
	end
	local img = target :: any
	img.Image = icon.image
	img.ImageRectOffset = icon.offset
	img.ImageRectSize = icon.size
	return true
end

-- Dress an image in a named frame (9-sliced, or fitted for the unsliced Round and Rivet);
-- false (and nothing changes) if there is no such frame or it isn't uploaded.
function UIAssets.SetFrame(target: ImageLabel | ImageButton, name: string, sliceScale: number?): boolean
	local frame = UIAssets.Frames[name]
	if not frame or frame.image == "" then
		return false
	end
	local img = target :: any
	img.Image = frame.image
	img.ImageRectOffset = Vector2.zero
	img.ImageRectSize = Vector2.zero
	if frame.slice.Width > 0 then
		img.ScaleType = Enum.ScaleType.Slice
		img.SliceCenter = frame.slice
		img.SliceScale = sliceScale or 1
	else
		img.ScaleType = Enum.ScaleType.Fit
	end
	return true
end

return UIAssets

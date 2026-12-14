--!strict
-- The steel interface's images: riveted frames for windows, buttons and bars, and one
-- sheet of stamped-steel icons. Drawn and uploaded by tools/make_ui_art.py, which also
-- writes this file from its upload manifest (change the script, not this file). An image
-- that never finished uploading is "", and SetFrame/SetIcon return false so callers can
-- fall back to plain frames and text.
--
-- Frames are 9-sliced: ScaleType Slice, SliceCenter = slice, and SliceScale shrinks the
-- corners on small elements (keep each corner under half the element's size). Every frame
-- is lit from the top left, so they all sit together.

export type Slice = { image: string, slice: Rect, size: Vector2 }
export type Icon = { image: string, offset: Vector2, size: Vector2 }

local UIAssets = {}

UIAssets.Frames = {
	-- Window body: a 26 px riveted frame around a dark floor. Corners are 72 px: SliceScale 1 for windows
	-- over ~150 px each way, 0.5-0.75 for smaller ones.
	Panel = {
		image = "rbxassetid://78134848829210",
		slice = Rect.new(72, 72, 184, 184),
		size = Vector2.new(256, 256),
	},
	-- The Panel's frame with a see-through middle, to lay over an existing frame.
	PanelFrame = {
		image = "rbxassetid://83069768765990",
		slice = Rect.new(72, 72, 184, 184),
		size = Vector2.new(256, 256),
	},
	-- Raised steel button. Corners are 32 px: SliceScale 0.5 under ~72 px, 0.35 under ~48.
	Button = {
		image = "rbxassetid://82980558731806",
		slice = Rect.new(32, 32, 96, 96),
		size = Vector2.new(128, 128),
	},
	-- Button pressed in (same size and slice as Button: swap Image on press).
	ButtonDown = {
		image = "rbxassetid://109222828705333",
		slice = Rect.new(32, 32, 96, 96),
		size = Vector2.new(128, 128),
	},
	-- Button with an amber edge glow: hover and gamepad selection.
	ButtonHot = {
		image = "rbxassetid://73779525787856",
		slice = Rect.new(32, 32, 96, 96),
		size = Vector2.new(128, 128),
	},
	-- Round button with a riveted rim and dark face. Not sliced: ScaleType Fit.
	Round = {
		image = "rbxassetid://90133597993341",
		slice = Rect.new(0, 0, 0, 0),
		size = Vector2.new(256, 256),
	},
	-- Long bar button, bolted caps at both ends; only the middle stretches. SliceScale 0.5 at 64 px tall.
	Bar = {
		image = "rbxassetid://102416632873318",
		slice = Rect.new(112, 48, 400, 80),
		size = Vector2.new(512, 128),
	},
	-- Sunken dark well: slots, text boxes, progress tracks. SliceScale 0.5 under ~32 px.
	Inset = {
		image = "rbxassetid://132135881012770",
		slice = Rect.new(16, 16, 48, 48),
		size = Vector2.new(64, 64),
	},
	-- One rivet with its shadow (32 px, rivet centred 1 px up-left of the middle): dot along long edges.
	-- Not sliced.
	Rivet = {
		image = "rbxassetid://105623666800360",
		slice = Rect.new(0, 0, 0, 0),
		size = Vector2.new(32, 32),
	},
	-- Dark riveted title plate for window headers; only the middle stretches. SliceScale 0.5 at 48 px
	-- tall.
	Header = {
		image = "rbxassetid://80977777289066",
		slice = Rect.new(96, 40, 416, 56),
		size = Vector2.new(512, 96),
	},
} :: { [string]: Slice }

-- Icons share one sheet of 128 px cells: light steel glyphs with a dark outline and a
-- shadow down-right, on a see-through background. Drawn to read at 32-48 px.
UIAssets.Icons = {
	Menu = { image = "rbxassetid://132569073449062", offset = Vector2.new(0, 0), size = Vector2.new(128, 128) },
	Moves = { image = "rbxassetid://132569073449062", offset = Vector2.new(128, 0), size = Vector2.new(128, 128) },
	Training = { image = "rbxassetid://132569073449062", offset = Vector2.new(256, 0), size = Vector2.new(128, 128) },
	Arena = { image = "rbxassetid://132569073449062", offset = Vector2.new(384, 0), size = Vector2.new(128, 128) },
	Controls = { image = "rbxassetid://132569073449062", offset = Vector2.new(512, 0), size = Vector2.new(128, 128) },
	Admin = { image = "rbxassetid://132569073449062", offset = Vector2.new(640, 0), size = Vector2.new(128, 128) },
	Build = { image = "rbxassetid://132569073449062", offset = Vector2.new(768, 0), size = Vector2.new(128, 128) },
	Shop = { image = "rbxassetid://132569073449062", offset = Vector2.new(896, 0), size = Vector2.new(128, 128) },
	Codes = { image = "rbxassetid://132569073449062", offset = Vector2.new(0, 128), size = Vector2.new(128, 128) },
	Close = { image = "rbxassetid://132569073449062", offset = Vector2.new(128, 128), size = Vector2.new(128, 128) },
	Back = { image = "rbxassetid://132569073449062", offset = Vector2.new(256, 128), size = Vector2.new(128, 128) },
	Next = { image = "rbxassetid://132569073449062", offset = Vector2.new(384, 128), size = Vector2.new(128, 128) },
	Punch = { image = "rbxassetid://132569073449062", offset = Vector2.new(512, 128), size = Vector2.new(128, 128) },
	Kick = { image = "rbxassetid://132569073449062", offset = Vector2.new(640, 128), size = Vector2.new(128, 128) },
	Grab = { image = "rbxassetid://132569073449062", offset = Vector2.new(768, 128), size = Vector2.new(128, 128) },
	Jump = { image = "rbxassetid://132569073449062", offset = Vector2.new(896, 128), size = Vector2.new(128, 128) },
	Lock = { image = "rbxassetid://132569073449062", offset = Vector2.new(0, 256), size = Vector2.new(128, 128) },
	Run = { image = "rbxassetid://132569073449062", offset = Vector2.new(128, 256), size = Vector2.new(128, 128) },
	Crouch = { image = "rbxassetid://132569073449062", offset = Vector2.new(256, 256), size = Vector2.new(128, 128) },
	Respawn = { image = "rbxassetid://132569073449062", offset = Vector2.new(384, 256), size = Vector2.new(128, 128) },
	GiveUp = { image = "rbxassetid://132569073449062", offset = Vector2.new(512, 256), size = Vector2.new(128, 128) },
	Taunt = { image = "rbxassetid://132569073449062", offset = Vector2.new(640, 256), size = Vector2.new(128, 128) },
	Spin = { image = "rbxassetid://132569073449062", offset = Vector2.new(768, 256), size = Vector2.new(128, 128) },
	Help = { image = "rbxassetid://132569073449062", offset = Vector2.new(896, 256), size = Vector2.new(128, 128) },
	Coin = { image = "rbxassetid://132569073449062", offset = Vector2.new(0, 384), size = Vector2.new(128, 128) },
	Star = { image = "rbxassetid://132569073449062", offset = Vector2.new(128, 384), size = Vector2.new(128, 128) },
	Settings = { image = "rbxassetid://132569073449062", offset = Vector2.new(256, 384), size = Vector2.new(128, 128) },
	Sound = { image = "rbxassetid://132569073449062", offset = Vector2.new(384, 384), size = Vector2.new(128, 128) },
	Mute = { image = "rbxassetid://132569073449062", offset = Vector2.new(512, 384), size = Vector2.new(128, 128) },
	Check = { image = "rbxassetid://132569073449062", offset = Vector2.new(640, 384), size = Vector2.new(128, 128) },
	Plus = { image = "rbxassetid://132569073449062", offset = Vector2.new(768, 384), size = Vector2.new(128, 128) },
	Minus = { image = "rbxassetid://132569073449062", offset = Vector2.new(896, 384), size = Vector2.new(128, 128) },
	Padlock = { image = "rbxassetid://132569073449062", offset = Vector2.new(0, 512), size = Vector2.new(128, 128) },
	Trophy = { image = "rbxassetid://132569073449062", offset = Vector2.new(128, 512), size = Vector2.new(128, 128) },
	Play = { image = "rbxassetid://132569073449062", offset = Vector2.new(256, 512), size = Vector2.new(128, 128) },
	Info = { image = "rbxassetid://132569073449062", offset = Vector2.new(384, 512), size = Vector2.new(128, 128) },
	Shield = { image = "rbxassetid://132569073449062", offset = Vector2.new(512, 512), size = Vector2.new(128, 128) },
	Person = { image = "rbxassetid://132569073449062", offset = Vector2.new(640, 512), size = Vector2.new(128, 128) },
	Bolt = { image = "rbxassetid://132569073449062", offset = Vector2.new(768, 512), size = Vector2.new(128, 128) },
	Eye = { image = "rbxassetid://132569073449062", offset = Vector2.new(896, 512), size = Vector2.new(128, 128) },
} :: { [string]: Icon }

-- Every image above, for ContentProvider:PreloadAsync.
UIAssets.Preload = {
	"rbxassetid://78134848829210",
	"rbxassetid://83069768765990",
	"rbxassetid://82980558731806",
	"rbxassetid://109222828705333",
	"rbxassetid://73779525787856",
	"rbxassetid://90133597993341",
	"rbxassetid://102416632873318",
	"rbxassetid://132135881012770",
	"rbxassetid://105623666800360",
	"rbxassetid://80977777289066",
	"rbxassetid://132569073449062",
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

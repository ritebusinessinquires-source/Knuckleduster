--!strict
-- The steel interface's images (stub: tools/make_ui_art.py writes the real ids).

export type Slice = { image: string, slice: Rect, size: Vector2 }
export type Icon = { image: string, offset: Vector2, size: Vector2 }

local UIAssets = {}

UIAssets.Frames = {} :: { [string]: Slice }
UIAssets.Icons = {} :: { [string]: Icon }

-- Put a named icon on an image; false (and nothing changes) if there is no such icon.
function UIAssets.SetIcon(target: ImageLabel | ImageButton, name: string): boolean
	local icon = UIAssets.Icons[name]
	if not icon then
		return false
	end
	local img = target :: any
	img.Image = icon.image
	img.ImageRectOffset = icon.offset
	img.ImageRectSize = icon.size
	return true
end

return UIAssets

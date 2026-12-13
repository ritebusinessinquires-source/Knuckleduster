--!strict
-- First-join class picker. Shows each class with its basic strikes (pose icons) and asks the
-- server to grant the chosen one. Other classes stay unlockable in Menu > Classes. The R / T /
-- C / X moves don't come with a class: they are won from Move spins (Menu > Moves).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Icons = require(Shared.Icons)
local Remotes = require(Shared.Remotes)
local Styles = require(Shared.Styles)
local Types = require(Shared.Types)

local IconRenderer = require(script.Parent.IconRenderer)
local State = require(script.Parent.State)
local UI = require(script.Parent.UI)

local ClassPicker = {}

ClassPicker.Toast = function(_text: string, _color: Color3?) end

local player = Players.LocalPlayer
local T = UI.Theme

local gui: ScreenGui? = nil
local busy = false

local function close()
	if gui then
		gui:Destroy()
		gui = nil
		State.SetUIOpen(false)
	end
end

local BASICS = {
	{ binding = "Basic1", key = "LMB x2" },
	{ binding = "Basic2", key = "RMB x2" },
	{ binding = "Kick", key = "Z" },
	{ binding = "Stomp", key = "Z down" },
}

local function card(parent: Instance, style: Types.Style, order: number)
	local c = UI.panel({ Size = UDim2.new(0.25, -12, 1, 0), LayoutOrder = order, Parent = parent })
	UI.pad(10).Parent = c
	UI.list(Enum.FillDirection.Vertical, 6, Enum.HorizontalAlignment.Center).Parent = c
	UI.label(style.name, { Font = T.Bold, TextSize = 26, TextXAlignment = Enum.TextXAlignment.Center, Size = UDim2.new(1, 0, 0, 30), LayoutOrder = 1, Parent = c })
	UI.label(style.identity, { TextColor3 = T.Sub, TextSize = 14, TextWrapped = true, TextXAlignment = Enum.TextXAlignment.Center, Size = UDim2.new(1, 0, 0, 36), LayoutOrder = 2, Parent = c })
	local grid = UI.new("Frame", { BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 260), LayoutOrder = 3, Parent = c })
	UI.new("UIGridLayout", { CellSize = UDim2.new(0.5, -4, 0.5, -4), CellPadding = UDim2.fromOffset(8, 8), SortOrder = Enum.SortOrder.LayoutOrder, Parent = grid })
	for i, b in BASICS do
		local key = b.key
		local move = style.moves[style.bindings[b.binding]]
		local cell = UI.new("Frame", { BackgroundTransparency = 1, LayoutOrder = i, Parent = grid })
		local vp = IconRenderer.Create(Icons.For(move), { Size = UDim2.new(1, 0, 1, -18), Parent = cell })
		UI.corner(8).Parent = vp
		UI.label(key, {
			Font = T.Bold,
			TextSize = 18,
			TextColor3 = T.Bg,
			BackgroundColor3 = T.Accent2,
			BackgroundTransparency = 0,
			TextXAlignment = Enum.TextXAlignment.Center,
			Size = UDim2.fromOffset(52, 22),
			Position = UDim2.fromOffset(4, 4),
			ZIndex = 3,
			Parent = cell,
		})
		UI.label(move and move.name or "-", { TextSize = 13, TextXAlignment = Enum.TextXAlignment.Center, Size = UDim2.new(1, 0, 0, 16), Position = UDim2.new(0, 0, 1, -16), Parent = cell })
	end
	local s = style.stats
	UI.label(string.format("Walk %.1f · Get-up %.1fs · Kicks x%.2f · Grabs x%.2f", s.walkSpeed, s.getUpTime, s.kickDamage, s.grabStrength), { TextColor3 = T.Sub, TextSize = 13, TextWrapped = true, TextXAlignment = Enum.TextXAlignment.Center, Size = UDim2.new(1, 0, 0, 32), LayoutOrder = 4, Parent = c })
	local pick = UI.button(`Pick {style.name}`, { Size = UDim2.new(1, 0, 0, 40), TextSize = 18, LayoutOrder = 5, Parent = c })
	UI.accent(pick)
	pick.Activated:Connect(function()
		if busy then
			return
		end
		busy = true
		local ok, res = pcall(function()
			return Remotes.Function("ChooseClass"):InvokeServer(style.id)
		end)
		busy = false
		if ok and type(res) == "table" and res.ok then
			close()
			ClassPicker.Toast(`You are a {style.name}! Spin for R T C X moves in Menu > Moves (your first spins are free).`, T.Good)
		else
			ClassPicker.Toast(if ok and type(res) == "table" and res.reason then res.reason else "Couldn't pick that class, try again.", T.Bad)
		end
	end)
end

local function open()
	if gui then
		return
	end
	local g = UI.new("ScreenGui", { Name = "KD_ClassPicker", ResetOnSpawn = false, IgnoreGuiInset = true, DisplayOrder = 50, Parent = player:WaitForChild("PlayerGui") })
	gui = g
	State.SetUIOpen(true)
	local bg = UI.new("Frame", { BackgroundColor3 = T.Bg, BackgroundTransparency = 0.1, Size = UDim2.fromScale(1, 1), Parent = g })
	UI.label("CHOOSE YOUR CLASS", { Font = T.Bold, TextSize = 36, TextColor3 = T.Accent, TextXAlignment = Enum.TextXAlignment.Center, Size = UDim2.new(1, 0, 0, 44), Position = UDim2.fromOffset(0, 24), Parent = bg })
	UI.label("Your class sets your stance and fills your R T C X hotbar. You can unlock the others and swap in your own moves later.", {
		TextColor3 = T.Sub,
		TextSize = 16,
		TextXAlignment = Enum.TextXAlignment.Center,
		Size = UDim2.new(1, 0, 0, 22),
		Position = UDim2.fromOffset(0, 70),
		Parent = bg,
	})
	local row = UI.new("Frame", {
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 110),
		Size = UDim2.new(0.94, 0, 1, -130),
		Parent = bg,
	})
	UI.new("UISizeConstraint", { MaxSize = Vector2.new(1200, 520), Parent = row })
	UI.list(Enum.FillDirection.Horizontal, 12, Enum.HorizontalAlignment.Center).Parent = row
	for i, s in Styles.List do
		card(row, s, i)
	end
end

local function check()
	local p = State.Profile
	if p and p.classChosen == false then
		open()
	elseif p and p.classChosen then
		close()
	end
end

function ClassPicker.Start()
	State.ProfileChanged:Connect(check)
	check()
end

return ClassPicker

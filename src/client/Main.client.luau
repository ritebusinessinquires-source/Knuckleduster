--!strict
-- Client bootstrap: wires the controllers and screens together.

local ContentProvider = game:GetService("ContentProvider")
local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local StarterGui = game:GetService("StarterGui")
local TextChatService = game:GetService("TextChatService")

local AdminPanel = require(script.Parent.AdminPanel)
local CameraController = require(script.Parent.CameraController)
local DailyReward = require(script.Parent.DailyReward)
local Device = require(script.Parent.Device)
local Dust = require(script.Parent.Dust)
local FighterController = require(script.Parent.FighterController)
local FighterSounds = require(script.Parent.FighterSounds)
local HUD = require(script.Parent.HUD)
local InputController = require(script.Parent.InputController)
local Menu = require(script.Parent.Menu)
local Sfx = require(script.Parent.Sfx)
local State = require(script.Parent.State)
local Tutorial = require(script.Parent.Tutorial)
local UIAssets = require(script.Parent.UIAssets)
local Vignette = require(script.Parent.Vignette)

pcall(function()
	StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.Health, false)
	StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.Backpack, false)
	StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.PlayerList, true) -- (Level and Knockdowns: leaderstats)
end)

-- No chat window on a console (Roblox's console guidelines): the window and its input bar are
-- shut, and Roblox's chat button with them. Bubbles over heads still show.
if GuiService:IsTenFootInterface() then
	pcall(function()
		StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.Chat, false)
	end)
	task.spawn(function()
		for _, name in { "ChatWindowConfiguration", "ChatInputBarConfiguration" } do
			local config: any = TextChatService:WaitForChild(name, 10)
			if config then
				pcall(function()
					config.Enabled = false
				end)
			end
		end
	end)
end

require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Tuning")).Follow() -- live physics tuning (admins)
State.Start()
task.spawn(Sfx.Start) -- (preloads the sound sheet without holding anything up)
task.spawn(function()
	-- the frames and the icon sheet, so the first window doesn't open bare
	pcall(function()
		ContentProvider:PreloadAsync(UIAssets.Preload)
	end)
end)
task.spawn(AdminPanel.Start) -- (on its own: nothing else can hold up or break the tuning menu)
CameraController.Start()
FighterController.Start()
HUD.Start()
Menu.Start()
InputController.Start()
Vignette.Start()
FighterSounds.Start()
task.spawn(Dust.Start) -- (dust off punches)
Menu.OnTutorial = Tutorial.Start
Tutorial.Begin() -- (offers itself to a player who hasn't seen it)
-- the daily reward: its window opens by itself once a visit when one's waiting (not over the
-- tutorial), and shuts the menu when it opens; the rail's Daily button wears its "!"
DailyReward.Toast = HUD.Toast
DailyReward.OnBadge = function(on: boolean)
	HUD.SetDailyBadge(on)
end
DailyReward.Blocked = Tutorial.Running
DailyReward.OnOpen = function()
	if Menu.IsOpen() then
		Menu.Close()
	end
end
DailyReward.Start()
HUD.OnDaily = DailyReward.Toggle

local function toggleMenu()
	DailyReward.Close()
	Menu.Toggle()
end

local function toggleMoves()
	DailyReward.Close()
	if Menu.IsOpen() then
		Menu.Close()
	else
		Menu.Open("Moves")
	end
end

-- (a controller's Select while the map vote is up picks a map first; again: the menu)
InputController.OnMenu = function(pad: boolean?)
	if pad and not Menu.IsOpen() and HUD.FocusVote() then
		return
	end
	toggleMenu()
end
InputController.OnHelp = HUD.ToggleHelp
-- Back (controller B with a menu open or a button selected): close what's open, or let go of
-- the selection (the map vote, say) so the buttons are the fight's again.
InputController.OnBack = function()
	if DailyReward.IsOpen() then
		DailyReward.Close("Back")
	elseif Menu.IsOpen() then
		Menu.Close("Back")
	else
		GuiService.SelectedObject = nil
		AdminPanel.Toggle(false)
	end
end
HUD.OnMenu = toggleMenu
HUD.OnMoves = toggleMoves
HUD.OnAdmin = function()
	AdminPanel.Toggle()
end
Menu.Toast = HUD.Toast

-- VIP chat badge (purely cosmetic)
TextChatService.OnIncomingMessage = function(message: TextChatMessage)
	local props = Instance.new("TextChatMessageProperties")
	local source = message.TextSource
	if source then
		local p = Players:GetPlayerByUserId(source.UserId)
		local char = p and p.Character
		if char and char:GetAttribute("VIP") then
			props.PrefixText = `<font color="#FFC45C">[VIP]</font> {message.PrefixText}`
		end
	end
	return props
end

-- The first hint, in the buttons of the device in use.
local function hint(): string
	local kind = Device.Kind()
	local function key(action: string): string
		return Device.Label(action, kind)
	end
	if kind == "Touch" then
		return "Hold the L or R fist pad and drag your thumb to swing that fist · Menu and Controls are on the left"
	elseif kind == "Gamepad" then
		return `Hold {key("LeftFist")} / {key("RightFist")} and move the right stick to swing that fist · both = lock on · {key("Menu")} menu`
	end
	return `Hold {key("LeftFist")} / {key("RightFist")} and move the mouse to swing that fist · both = lock on · {key("Help")} controls · {key("Menu")} menu`
end

task.delay(3, function()
	if not Tutorial.Running() then
		HUD.Toast(hint(), Color3.fromRGB(255, 196, 92))
	end
end)

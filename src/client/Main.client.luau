--!strict
-- Client bootstrap: wires the controllers and screens together.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local StarterGui = game:GetService("StarterGui")
local TextChatService = game:GetService("TextChatService")

local AdminPanel = require(script.Parent.AdminPanel)
local CameraController = require(script.Parent.CameraController)
local Dust = require(script.Parent.Dust)
local FighterController = require(script.Parent.FighterController)
local FighterSounds = require(script.Parent.FighterSounds)
local HUD = require(script.Parent.HUD)
local InputController = require(script.Parent.InputController)
local Menu = require(script.Parent.Menu)
local Sfx = require(script.Parent.Sfx)
local State = require(script.Parent.State)
local Tutorial = require(script.Parent.Tutorial)
local Vignette = require(script.Parent.Vignette)

pcall(function()
	StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.Health, false)
	StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.Backpack, false)
	StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.PlayerList, true) -- (Level and Knockdowns: leaderstats)
end)

require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Tuning")).Follow() -- live physics tuning (admins)
State.Start()
task.spawn(Sfx.Start) -- (preloads the sound sheet without holding anything up)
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

local function toggleMenu()
	Menu.Toggle()
end

local function toggleMoves()
	if Menu.IsOpen() then
		Menu.Close()
	else
		Menu.Open("Moves")
	end
end

InputController.OnMenu = toggleMenu
InputController.OnHelp = HUD.ToggleHelp
-- Back (controller B with a menu open): close what's open.
InputController.OnBack = function()
	if Menu.IsOpen() then
		Menu.Close()
	else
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

task.delay(3, function()
	if not Tutorial.Running() then
		HUD.Toast("Hold LMB / RMB and move the mouse to swing that fist · both = lock on · H controls · M menu", Color3.fromRGB(255, 196, 92))
	end
end)

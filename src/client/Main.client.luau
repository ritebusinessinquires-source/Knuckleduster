--!strict
-- Client bootstrap: wires the controllers and screens together.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local StarterGui = game:GetService("StarterGui")
local TextChatService = game:GetService("TextChatService")

local AdminPanel = require(script.Parent.AdminPanel)
local CameraController = require(script.Parent.CameraController)
local ClassPicker = require(script.Parent.ClassPicker)
local FighterController = require(script.Parent.FighterController)
local HUD = require(script.Parent.HUD)
local InputController = require(script.Parent.InputController)
local Menu = require(script.Parent.Menu)
local State = require(script.Parent.State)
local Vignette = require(script.Parent.Vignette)

pcall(function()
	StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.Health, false)
	StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.Backpack, false)
	StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.PlayerList, false)
end)

require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Tuning")).Follow() -- live physics tuning (admins)
State.Start()
task.spawn(AdminPanel.Start) -- (on its own: nothing else can hold up or break the tuning menu)
CameraController.Start()
FighterController.Start()
HUD.Start()
Menu.Start()
InputController.Start()
ClassPicker.Start()
Vignette.Start()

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
HUD.OnMenu = toggleMenu
HUD.OnMoves = toggleMoves
HUD.OnAdmin = function()
	AdminPanel.Toggle()
end
Menu.Toast = HUD.Toast
ClassPicker.Toast = HUD.Toast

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
	HUD.Toast("Hold LMB / RMB and move the mouse to swing that fist · knocked down? hold a direction to get up · H controls", Color3.fromRGB(255, 196, 92))
end)

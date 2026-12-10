--!strict
-- Client bootstrap: wires the controllers and screens together.

local Players = game:GetService("Players")
local StarterGui = game:GetService("StarterGui")
local TextChatService = game:GetService("TextChatService")

local CameraController = require(script.Parent.CameraController)
local Editor = require(script.Parent.Editor)
local FighterController = require(script.Parent.FighterController)
local HUD = require(script.Parent.HUD)
local InputController = require(script.Parent.InputController)
local Menu = require(script.Parent.Menu)
local State = require(script.Parent.State)

pcall(function()
	StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.Health, false)
	StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.Backpack, false)
	StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.PlayerList, false)
end)

State.Start()
CameraController.Start()
FighterController.Start()
HUD.Start()
Menu.Start()
Editor.Start()
InputController.Start()

local function toggleMenu()
	if Editor.IsOpen() then
		return
	end
	Menu.Toggle()
end

local function openEditor(move: any)
	if Menu.IsOpen() then
		Menu.Close()
	end
	Editor.Open(move)
end

local function toggleEditor()
	if Editor.IsOpen() then
		Editor.Close()
	else
		openEditor(nil)
	end
end

InputController.OnMenu = toggleMenu
InputController.OnEditor = toggleEditor
HUD.OnMenu = toggleMenu
HUD.OnEditor = toggleEditor
Menu.OnEditMove = openEditor
Menu.Toast = HUD.Toast
Editor.Toast = HUD.Toast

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
	HUD.Toast("LMB / RMB punch · move the mouse while punching to hook (sideways) or uppercut (up) · F guard · G grab · Q kick · Space dodge", Color3.fromRGB(255, 196, 92))
end)

--!strict
-- Client-side cache of server state (profile view, round state) with change signals.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Remotes = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Remotes"))

local State = {}

State.Profile = nil :: { [string]: any }?
State.Round = nil :: { [string]: any }?
State.UIOpen = false -- a menu or the editor has the mouse
State.InEditor = false
State.MouseFree = false -- a side panel (admin tuning) has the mouse; the keys still play

local profileChanged = Instance.new("BindableEvent")
local roundChanged = Instance.new("BindableEvent")
State.ProfileChanged = profileChanged.Event
State.RoundChanged = roundChanged.Event

local uiChanged = Instance.new("BindableEvent")
State.UIChanged = uiChanged.Event

function State.SetUIOpen(open: boolean)
	if State.UIOpen ~= open then
		State.UIOpen = open
		uiChanged:Fire(open)
	end
end

function State.SetMouseFree(free: boolean)
	State.MouseFree = free
end

function State.Start()
	Remotes.Event("ProfileUpdated").OnClientEvent:Connect(function(view)
		State.Profile = view
		profileChanged:Fire(view)
	end)
	Remotes.Event("RoundState").OnClientEvent:Connect(function(s)
		State.Round = s
		roundChanged:Fire(s)
	end)
	task.spawn(function()
		local ok, view = pcall(function()
			return Remotes.Function("GetProfile"):InvokeServer()
		end)
		if ok and view and not State.Profile then
			State.Profile = view
			profileChanged:Fire(view)
		end
	end)
end

return State

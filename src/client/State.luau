--!strict
-- Client-side cache of server state (profile view, round state) with change signals.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Remotes = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Remotes"))

local State = {}

State.Profile = nil :: { [string]: any }?
State.Round = nil :: { [string]: any }?
State.UIOpen = false -- a menu has the mouse
State.MouseFree = false -- the cursor is free (a side panel has it, or middle mouse let it go); the keys still play
State.CursorFree = false -- middle mouse let the cursor go (press it again to take it back)
local panelFree = false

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
	panelFree = free
	State.MouseFree = panelFree or State.CursorFree
end

-- Middle mouse: free the cursor (to click things) or take it back for the fight camera.
function State.ToggleCursor(): boolean
	State.CursorFree = not State.CursorFree
	State.MouseFree = panelFree or State.CursorFree
	return State.CursorFree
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

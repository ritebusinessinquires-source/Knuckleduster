--!strict
-- Client-side cache of server state (profile view, round state) with change signals.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Remotes = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Remotes"))

local State = {}

State.Profile = nil :: { [string]: any }?
State.Round = nil :: { [string]: any }?
State.UIOpen = false -- a menu has the mouse
-- the cursor is free (a side panel has it, the map vote is up, or middle mouse let it go); the
-- keys still play
State.MouseFree = false
State.CursorFree = false -- middle mouse let the cursor go (press it again to take it back)
local panelFree = false
local voteFree = false -- the map vote is up and we haven't picked a map yet (HUD)
local voteWaived = false -- ...but middle mouse took the cursor back for this vote

local freeChanged = Instance.new("BindableEvent")
State.MouseFreeChanged = freeChanged.Event -- (free: boolean) the cursor was let go or taken back

local function refree()
	local free = panelFree or State.CursorFree or (voteFree and not voteWaived)
	if free ~= State.MouseFree then
		State.MouseFree = free
		freeChanged:Fire(free)
	end
end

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
	refree()
end

-- The map vote: the cursor is free while it's up until we pick a map (HUD calls this again with
-- false once we've voted or the vote is over).
function State.SetVoteFree(free: boolean)
	voteFree = free
	if not free then
		voteWaived = false
	end
	refree()
end

-- Middle mouse: free the cursor (to click things) or take it back for the fight camera; while the
-- map vote holds it free, taking it back holds for the rest of that vote. Returns true when it let
-- the cursor go.
function State.ToggleCursor(): boolean
	local free = State.CursorFree or (voteFree and not voteWaived)
	State.CursorFree = not free
	if free then
		voteWaived = voteFree
	end
	refree()
	return not free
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

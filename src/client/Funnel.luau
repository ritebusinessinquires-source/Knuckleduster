--!strict
-- Analytics funnel steps that only the client sees (a panel opening, a purchase prompt shown).
-- They go to server/Analytics, which logs only the steps on its list for each funnel, in order,
-- and at a capped rate; the steps the server sees itself (a spin, a purchase) it logs on its own.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Remotes = require(ReplicatedStorage:WaitForChild("Shared").Remotes)

local Funnel = {}

-- `step` is the step's name; for "Onboarding", the tutorial's step number.
function Funnel.Step(funnel: string, step: string | number)
	task.spawn(function()
		Remotes.Event("Funnel"):FireServer(funnel, step)
	end)
end

return Funnel

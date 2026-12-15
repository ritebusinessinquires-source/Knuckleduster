--!strict
-- Every remote in one list. The server creates them; clients wait for them.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Remotes = {}

local EVENTS = {
	"MoveStart", -- C->S binding key; S->C (rejected) binding key + reason
	"HitClaim", -- C->S claim
	"HitConfirm", -- S->C attacker: victim, damage, part, position, punch speed, knockback speed
	"Grab", -- C->S hand ("Left"/"Right"), target model (nil = let go with that hand)
	"GrabBreak", -- C->S mash press
	"Throw", -- C->S
	"Jump", -- C->S jump flip (the client simulates it; the server charges stamina and allows the fall)
	"Fell", -- C->S the client's own body just fell over (or landed badly): knock it down now
	"Knockdown", -- S->C victim: duration
	"GetUp", -- S->C victim
	"Knockback", -- S->C victim: velocity, loosen, struck part name
	"Effect", -- S->all: kind, position, extra
	"RoundState", -- S->all: map cycle state (current map; the vote while it's open)
	"KillFeed", -- S->all: entry
	"ProfileUpdated", -- S->C: profile view
	"VoteMap", -- C->S map name
	"Notify", -- S->C text
	"Hand", -- C->S hand ("Left"/"Right"), held boolean, fist target (root space), swing (mouse motion, turns the elbow)
	"Stand", -- C->S downed player holding a direction (true) or letting go (false): get up
	"Run", -- C->S boolean (Shift held)
	"GiveUp", -- C->S collapse on purpose (K): a knockdown, credited to whoever hit you last
	"Respawn", -- C->S knocked out or dead: respawn now (G)
	"Tune", -- C->S admins: tuning knob id, value (nil = back to default; id "*reset" = everything)
	"AdminRoom", -- C->S admins: boolean (go to / leave the admin test room)
	"AdminAction", -- C->S admins: "ResetDummies"
	"Points", -- S->C attacker: you downed someone (title, victim, point lines, killstreak, spins won)
	"LifeOver", -- S->C you went out: points, best killstreak and Move spins this life
	"LevelUp", -- S->C level reached, Move spins it gave
	"Funnel", -- C->S an analytics funnel step only the client sees (funnel, step): server/Analytics checks it
}

local FUNCTIONS = {
	"GetProfile",
	"EquipSlot",
	"BuyItem",
	"EquipCosmetic",
	"SpinMove",
	"RollBuild",
	"RedeemCode", -- C->S code text: { ok, reason?, spins?, cash? }
	"ClaimDaily", -- C->S today's daily reward: { ok, reason?, streak?, spins?, cash? }
	"Tutorial", -- C->S "Start" (tops up spins for the starter moves) / "Done" (the reward) / "Skip"
}

local folder: Folder

if RunService:IsServer() then
	local existing = ReplicatedStorage:FindFirstChild("Remotes")
	if existing then
		folder = existing :: Folder
	else
		folder = Instance.new("Folder")
		folder.Name = "Remotes"
		for _, name in EVENTS do
			local r = Instance.new("RemoteEvent")
			r.Name = name
			r.Parent = folder
		end
		for _, name in FUNCTIONS do
			local r = Instance.new("RemoteFunction")
			r.Name = name
			r.Parent = folder
		end
		folder.Parent = ReplicatedStorage
	end
else
	folder = ReplicatedStorage:WaitForChild("Remotes") :: Folder
end

function Remotes.Event(name: string): RemoteEvent
	return folder:WaitForChild(name) :: RemoteEvent
end

function Remotes.Function(name: string): RemoteFunction
	return folder:WaitForChild(name) :: RemoteFunction
end

return Remotes

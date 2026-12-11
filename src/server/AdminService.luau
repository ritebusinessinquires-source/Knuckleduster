--!strict
-- Admin physics tuning (the F2 menu, client/AdminPanel): decides who may tune (everyone while
-- Config.TuningForEveryone is on), and applies their changes for the whole server (shared/Tuning).
-- Admins get the player attribute KD_Admin.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Ragdoll = require(Shared.Ragdoll)
local Remotes = require(Shared.Remotes)
local Tuning = require(Shared.Tuning)

local RateLimiter = require(script.Parent.RateLimiter)

local AdminService = {}

local function isAdmin(player: Player): boolean
	if Config.TuningForEveryone or RunService:IsStudio() or table.find(Config.AdminUserIds, player.UserId) then
		return true
	end
	if game.CreatorType == Enum.CreatorType.User then
		return player.UserId == game.CreatorId
	end
	-- (the newer GroupService:GetRolesInGroupAsync isn't documented enough to rely on yet; these
	-- older calls still answer)
	local ok, rank = pcall(function()
		return player:GetRankInGroupAsync(game.CreatorId)
	end)
	if not ok then
		ok, rank = pcall(function()
			return (player :: any):GetRankInGroup(game.CreatorId)
		end)
	end
	return ok and type(rank) == "number" and rank >= Config.AdminGroupRank
end

-- Every set-up fighter body in the world (players and bots).
local function bodies(): { Model }
	local out = {}
	for _, d in Workspace:GetDescendants() do
		if d:IsA("Model") and d:GetAttribute("KD_RagReady") then
			table.insert(out, d)
		end
	end
	return out
end

function AdminService.Start()
	Tuning.Serve()
	local function check(player: Player)
		task.spawn(function()
			if isAdmin(player) then
				player:SetAttribute("KD_Admin", true)
			end
		end)
	end
	Players.PlayerAdded:Connect(check)
	for _, p in Players:GetPlayers() do
		check(p)
	end

	Remotes.Event("Tune").OnServerEvent:Connect(function(player: Player, id: unknown, value: unknown)
		if player:GetAttribute("KD_Admin") ~= true or not RateLimiter.Allow(player, "Tune", 30, 60) then
			return
		end
		if id == "*reset" then
			Tuning.ResetAll()
		elseif type(id) == "string" and Tuning.Knob(id) and (value == nil or type(value) == "number") then
			Tuning.Set(id, value :: number?)
		end
	end)

	-- friction lives on the parts: re-apply it to every body (new bodies pick it up from Config)
	Tuning.Changed:Connect(function(id: string)
		if id == "BodyFriction" or id == "FootFriction" then
			for _, model in bodies() do
				Ragdoll.ApplyFriction(model)
			end
		end
	end)
end

return AdminService

--!strict
-- The arena never stops: no rounds, scores or winners. Every Config.MapCycle seconds a map vote
-- opens for Config.VoteTime seconds while the fighting carries on; when it closes the arena moves
-- to the most-voted map (nobody moves if the current map wins). Downing someone pays Cash and XP
-- (not for bots) and points toward Move spins (shared/Points.luau). Training is a separate area
-- players can enter and leave whenever they like; new players start in the tutorial ring.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Funnels = require(Shared.Funnels)
local Points = require(Shared.Points)
local Remotes = require(Shared.Remotes)

local Analytics = require(script.Parent.Analytics)
local BotService = require(script.Parent.BotService)
local CharacterService = require(script.Parent.CharacterService)
local CombatService = require(script.Parent.CombatService)
local MapBuilder = require(script.Parent.MapBuilder)
local MoveService = require(script.Parent.MoveService)
local ProfileService = require(script.Parent.ProfileService)
local RateLimiter = require(script.Parent.RateLimiter)

local RoundService = {}

local state = {
	map = "Rooftop",
	cycleEnds = 0, -- os.clock() when the vote closes
	voting = false,
	votes = {} :: { [Player]: string },
	farm = {} :: { [string]: number },
}

local RoundStateRemote: RemoteEvent
local NotifyRemote: RemoteEvent
local PointsRemote: RemoteEvent

local function inArena(player: Player): boolean
	return player:GetAttribute("InTraining") ~= true
end

local function randomSpawn(list: { CFrame }): CFrame
	return list[math.random(1, #list)]
end

CharacterService.SpawnProvider = function(player: Player): CFrame
	local admin = MapBuilder.Admin
	if player:GetAttribute("InAdminRoom") == true and admin then
		return randomSpawn(admin.spawns)
	end
	local tutorial = MapBuilder.Tutorial
	if player:GetAttribute("InTutorial") == true and tutorial then
		return randomSpawn(tutorial.spawns)
	end
	if not inArena(player) and MapBuilder.Training then
		return randomSpawn((MapBuilder.Training :: MapBuilder.MapInfo).spawns)
	end
	return randomSpawn(MapBuilder.Get(state.map).spawns)
end

local function voteCounts(): { [string]: number }
	local counts = {}
	for _, name in MapBuilder.Order do
		counts[name] = 0
	end
	for player, map in state.votes do
		if player.Parent and counts[map] then
			counts[map] += 1
		end
	end
	return counts
end

local function snapshot(): { [string]: any }
	local displays = {}
	for _, name in MapBuilder.Order do
		displays[name] = MapBuilder.Get(name).display
	end
	return {
		map = state.map,
		mapDisplay = MapBuilder.Get(state.map).display,
		voting = state.voting,
		-- (server time, so every client counts down to the same moment)
		voteEndsAt = Workspace:GetServerTimeNow() + math.max(0, state.cycleEnds - os.clock()),
		votes = if state.voting then voteCounts() else nil,
		maps = MapBuilder.Order,
		displays = displays,
	}
end

local function broadcast()
	RoundStateRemote:FireAllClients(snapshot())
end

local function arenaPlayers(): { Player }
	local out = {}
	for _, p in Players:GetPlayers() do
		if inArena(p) and ProfileService.Get(p) then
			table.insert(out, p)
		end
	end
	return out
end

local function refreshBots()
	local humans = #arenaPlayers()
	local want = if humans > 0 and humans < Config.MinPlayersForBots then Config.ArenaBots else 0
	BotService.SetArenaBots(want, MapBuilder.Get(state.map).spawns)
end

-- Everyone in the arena goes to `map` (fresh, on its spawns).
local function moveArena(map: string)
	state.map = map
	MapBuilder.ResetProps(map)
	BotService.SetArenaBots(0, {})
	local spawns = MapBuilder.Get(map).spawns
	for i, player in arenaPlayers() do
		CharacterService.Place(player, spawns[((i - 1) % #spawns) + 1])
		local f = player.Character and CombatService.Get(player.Character)
		if f then
			CombatService.Reset(f)
		end
	end
	refreshBots()
end

local function openVote()
	state.voting = true
	state.votes = {}
	broadcast()
	for _, player in arenaPlayers() do
		Analytics.Step(player, "MapVote", "Shown")
	end
end

local function closeVote()
	local counts = voteCounts()
	local best, bestVotes = {}, -1
	for _, name in MapBuilder.Order do
		local n = counts[name]
		if n > bestVotes then
			best, bestVotes = { name }, n
		elseif n == bestVotes then
			table.insert(best, name)
		end
	end
	-- (no votes at all: stay put)
	local pick = if bestVotes <= 0 then state.map else best[math.random(1, #best)]
	state.voting = false
	state.votes = {}
	state.farm = {}
	state.cycleEnds = os.clock() + Config.MapCycle
	if pick ~= state.map then
		moveArena(pick)
		NotifyRemote:FireAllClients(`Next map: {MapBuilder.Get(pick).display}`)
	end
	broadcast()
end

-- Someone was downed (knocked down or out, or killed on the floor) and `attacker` gets the credit.
-- Cash and XP for players (not for downing bots), points for any fighter but training dummies;
-- the same fighter stops paying after Config.FarmLimit downs in one map cycle.
local function onDown(attacker: CombatService.Fighter?, victim: CombatService.Fighter, kind: string, partName: string?)
	if victim.player then
		ProfileService.Update(victim.player, function() end)
	end
	if not attacker or not attacker.player or attacker == victim or victim.isDummy then
		return
	end
	if attacker.inTraining or victim.inTraining then
		return
	end
	local player = attacker.player :: Player
	Analytics.Onboarding(player, Funnels.FirstKnockout) -- (new players only, once)
	Analytics.Step(player, "Fight", "Knocked someone down")
	if victim.out then
		Analytics.Step(player, "Fight", "Knocked someone out")
	end
	local key = `{player.UserId}:{victim.model.Name}`
	local n = (state.farm[key] or 0) + 1
	state.farm[key] = n
	if n > Config.FarmLimit then
		return
	end
	if not victim.isBot then
		ProfileService.AddRewards(player, Config.CashPerKnockdown, Config.XPPerKnockdown)
		ProfileService.Update(player, function(d)
			d.stats.knockdowns += 1
		end)
	end
	local award = Points.Award(kind, partName == "Head", attacker.lifePoints)
	attacker.lifePoints = award.life
	-- a kill (put out cold or dead) adds to the killstreak, once per victim's life; streaks
	-- of 3, 5, 7... win Move spins
	local spins = 0
	local streak = attacker.streak
	if victim.out and not victim.streakCounted then
		victim.streakCounted = true
		attacker.streak += 1
		streak = attacker.streak
		if streak >= 3 then
			Analytics.Step(player, "Fight", "Killstreak of 3")
		end
		spins = Points.StreakSpins(streak)
		if spins > 0 then
			attacker.lifeSpins += spins
			MoveService.GrantSpins(player, spins)
		end
	end
	PointsRemote:FireClient(player, {
		title = award.title,
		victim = if victim.player then victim.player.DisplayName else victim.model.Name,
		lines = award.lines,
		points = award.points,
		streak = streak,
		spins = spins,
	})
end

type Area = "Arena" | "Training" | "Admin" | "Tutorial"

local function areaOf(player: Player): Area
	if player:GetAttribute("InAdminRoom") == true then
		return "Admin"
	elseif player:GetAttribute("InTutorial") == true then
		return "Tutorial"
	end
	return if player:GetAttribute("InTraining") == true then "Training" else "Arena"
end

-- Moves a player between the arena, the training gym, the tutorial ring and the admin room
-- (admins only). All but the arena count as training: no rewards, no points, no arena bots.
-- `force`: even mid-fight (the tutorial moving you in and out).
local function setArea(player: Player, area: Area, force: boolean?)
	if areaOf(player) == area then
		return
	end
	if area == "Admin" and (player:GetAttribute("KD_Admin") ~= true or not MapBuilder.Admin) then
		return
	end
	local f = player.Character and CombatService.Get(player.Character)
	if not force and f and (f.downed or f.grabbedBy or f.grab or os.clock() - f.lastHit < 4) then
		NotifyRemote:FireClient(player, "You can't leave mid-fight. Wait a few seconds after being hit.")
		return
	end
	local on = area ~= "Arena"
	player:SetAttribute("InTraining", on)
	player:SetAttribute("InAdminRoom", area == "Admin")
	player:SetAttribute("InTutorial", area == "Tutorial")
	if f then
		f.inTraining = on
		CombatService.Reset(f)
	end
	if area == "Arena" then
		Analytics.Step(player, "Fight", "In the arena") -- (out of the tutorial or the gym: a fresh start)
	end
	local admin = MapBuilder.Admin
	local tutorial = MapBuilder.Tutorial
	if area == "Admin" and admin then
		CharacterService.Place(player, randomSpawn(admin.spawns))
	elseif area == "Tutorial" and tutorial then
		CharacterService.Place(player, randomSpawn(tutorial.spawns))
	elseif area == "Training" and MapBuilder.Training then
		CharacterService.Place(player, randomSpawn((MapBuilder.Training :: MapBuilder.MapInfo).spawns))
	else
		CharacterService.Place(player, randomSpawn(MapBuilder.Get(state.map).spawns))
	end
	refreshBots()
end
local function setTraining(player: Player, on: boolean)
	setArea(player, if on then "Training" else "Arena")
end
RoundService.SetTraining = setTraining
RoundService.SetArea = setArea

function RoundService.Start()
	RoundStateRemote = Remotes.Event("RoundState")
	NotifyRemote = Remotes.Event("Notify")
	PointsRemote = Remotes.Event("Points")
	CombatService.OnDown(onDown)

	Remotes.Event("VoteMap").OnServerEvent:Connect(function(player, map)
		if type(map) ~= "string" or not MapBuilder.Maps[map] or not state.voting then
			return
		end
		if RateLimiter.Allow(player, "Vote", 2, 3) then
			state.votes[player] = map
			broadcast()
			Analytics.Step(player, "MapVote", "Voted")
		end
	end)
	Remotes.Event("Training").OnServerEvent:Connect(function(player, on)
		if type(on) == "boolean" and RateLimiter.Allow(player, "Training", 0.5, 2) then
			setTraining(player, on)
		end
	end)
	-- the admin test room: admins only (KD_Admin is set by the server, AdminService)
	Remotes.Event("AdminRoom").OnServerEvent:Connect(function(player, on)
		if type(on) == "boolean" and player:GetAttribute("KD_Admin") == true and RateLimiter.Allow(player, "Training", 0.5, 2) then
			setArea(player, if on then "Admin" else "Arena")
		end
	end)
	Remotes.Event("AdminAction").OnServerEvent:Connect(function(player, action)
		if player:GetAttribute("KD_Admin") ~= true or not RateLimiter.Allow(player, "AdminAction", 1, 3) then
			return
		end
		if action == "ResetDummies" then
			BotService.ResetDummies(MapBuilder.AdminDummySpots)
		end
	end)
	Players.PlayerRemoving:Connect(function(player)
		if state.votes[player] then
			state.votes[player] = nil
			task.defer(broadcast)
		end
		task.defer(refreshBots)
	end)
	ProfileService.OnLoaded(function(player, data)
		-- a new player (or one who left halfway through) starts in the tutorial ring, where
		-- client/Tutorial plays it. (Set before the first spawn: this runs ahead of
		-- CharacterService's own OnLoaded, which Main starts after RoundService.)
		if data.tutorial == "" or data.tutorial == "started" then
			player:SetAttribute("InTraining", true)
			player:SetAttribute("InTutorial", true)
		end
		task.delay(1, function()
			refreshBots()
			if player.Parent then
				RoundStateRemote:FireClient(player, snapshot())
			end
		end)
	end)

	state.cycleEnds = os.clock() + Config.MapCycle
	task.spawn(function()
		local minuteTick = os.clock()
		while true do
			task.wait(1)
			local t = os.clock()
			if not state.voting and t >= state.cycleEnds - Config.VoteTime then
				openVote()
			elseif state.voting and t >= state.cycleEnds then
				closeVote()
			end
			if t - minuteTick >= 60 then
				minuteTick = t
				for _, p in arenaPlayers() do
					ProfileService.AddRewards(p, 0, Config.XPPerMinute)
				end
			end
		end
	end)
end

return RoundService

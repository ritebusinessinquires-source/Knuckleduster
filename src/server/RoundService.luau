--!strict
-- Arena FFA rounds: 5-minute rounds, most knockdowns wins, map vote between rounds, drop-in
-- at any time, rewards for knockdowns and placement. Training is a separate area players can
-- enter and leave whenever they like.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Remotes = require(Shared.Remotes)

local BotService = require(script.Parent.BotService)
local CharacterService = require(script.Parent.CharacterService)
local CombatService = require(script.Parent.CombatService)
local MapBuilder = require(script.Parent.MapBuilder)
local ProfileService = require(script.Parent.ProfileService)
local RateLimiter = require(script.Parent.RateLimiter)

local RoundService = {}

type Score = { name: string, userId: number, knockdowns: number, joined: number }

local state = {
	phase = "Intermission" :: "Intermission" | "Round",
	map = "Pit",
	endsAt = 0,
	scores = {} :: { [number]: Score },
	votes = {} :: { [Player]: string },
	results = nil :: { any }?,
	roundId = 0,
	farm = {} :: { [string]: number },
}

local RoundStateRemote: RemoteEvent
local NotifyRemote: RemoteEvent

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
	if not inArena(player) and MapBuilder.Training then
		return randomSpawn((MapBuilder.Training :: MapBuilder.MapInfo).spawns)
	end
	return randomSpawn(MapBuilder.Get(state.map).spawns)
end

local function scoreFor(player: Player): Score
	local s = state.scores[player.UserId]
	if not s then
		s = { name = player.DisplayName, userId = player.UserId, knockdowns = 0, joined = os.clock() }
		state.scores[player.UserId] = s
	end
	return s
end

local function standings(): { Score }
	local list = {}
	for _, s in state.scores do
		table.insert(list, s)
	end
	table.sort(list, function(a, b)
		if a.knockdowns == b.knockdowns then
			return a.joined < b.joined
		end
		return a.knockdowns > b.knockdowns
	end)
	return list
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

local function broadcast()
	local top = {}
	for i, s in standings() do
		if i > 8 then
			break
		end
		table.insert(top, { name = s.name, userId = s.userId, knockdowns = s.knockdowns })
	end
	RoundStateRemote:FireAllClients({
		phase = state.phase,
		map = state.map,
		mapDisplay = MapBuilder.Get(state.map).display,
		timeLeft = math.max(0, math.ceil(state.endsAt - os.clock())),
		scores = top,
		votes = if state.phase == "Intermission" then voteCounts() else nil,
		maps = MapBuilder.Order,
		results = state.results,
		roundId = state.roundId,
	})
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

local function startRound()
	-- pick the most voted map (ties broken randomly)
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
	state.map = best[math.random(1, #best)]
	state.votes = {}
	state.scores = {}
	state.results = nil
	state.farm = {}
	state.roundId += 1
	state.phase = "Round"
	state.endsAt = os.clock() + Config.RoundLength
	MapBuilder.ResetProps(state.map)
	BotService.SetArenaBots(0, {})
	local spawns = table.clone(MapBuilder.Get(state.map).spawns)
	for i, player in arenaPlayers() do
		scoreFor(player)
		local cf = spawns[((i - 1) % #spawns) + 1]
		CharacterService.Place(player, cf)
		local f = player.Character and CombatService.Get(player.Character)
		if f then
			CombatService.Reset(f)
		end
	end
	refreshBots()
	NotifyRemote:FireAllClients(`Round start: {MapBuilder.Get(state.map).display}! Most knockdowns in 5 minutes wins.`)
end

local function endRound()
	local list = standings()
	local results = {}
	for i, s in list do
		local player = Players:GetPlayerByUserId(s.userId)
		local cash = Config.PlacementCash[i] or Config.ParticipationCash
		local xp = Config.PlacementXP[i] or Config.ParticipationXP
		if s.knockdowns == 0 and i <= 3 then
			-- placing without a single knockdown only earns participation
			cash, xp = Config.ParticipationCash, Config.ParticipationXP
		end
		if player then
			ProfileService.AddRewards(player, cash, xp)
			ProfileService.Update(player, function(d)
				d.stats.rounds += 1
				if i == 1 and s.knockdowns > 0 then
					d.stats.wins += 1
				end
			end)
		end
		table.insert(results, { place = i, name = s.name, knockdowns = s.knockdowns, cash = cash, xp = xp })
	end
	state.results = results
	state.phase = "Intermission"
	state.endsAt = os.clock() + Config.IntermissionLength
	state.votes = {}
	local winner = list[1]
	if winner and winner.knockdowns > 0 then
		NotifyRemote:FireAllClients(`{winner.name} wins the round with {winner.knockdowns} knockdowns!`)
	else
		NotifyRemote:FireAllClients("Round over. Vote for the next map!")
	end
end

local function onKnockdown(attacker: CombatService.Fighter?, victim: CombatService.Fighter, _info)
	if victim.player then
		ProfileService.Update(victim.player, function() end)
	end
	if not attacker or not attacker.player or attacker == victim then
		return
	end
	local player = attacker.player :: Player
	-- no farming: bots and the gym pay nothing, and repeat knockdowns on one victim stop paying
	local rewarded = not victim.isBot and not attacker.inTraining and not victim.inTraining
	if rewarded then
		local key = `{player.UserId}:{victim.model.Name}`
		local n = (state.farm[key] or 0) + 1
		state.farm[key] = n
		rewarded = n <= 4
	end
	if rewarded then
		ProfileService.AddRewards(player, Config.CashPerKnockdown, Config.XPPerKnockdown)
		ProfileService.Update(player, function(d)
			d.stats.knockdowns += 1
		end)
	end
	if state.phase == "Round" and inArena(player) and not victim.inTraining then
		local s = scoreFor(player)
		s.knockdowns += 1
	end
end

type Area = "Arena" | "Training" | "Admin"

local function areaOf(player: Player): Area
	if player:GetAttribute("InAdminRoom") == true then
		return "Admin"
	end
	return if player:GetAttribute("InTraining") == true then "Training" else "Arena"
end

-- Moves a player between the arena, the training gym and the admin room (admins only). The gym
-- and the admin room both count as training: out of rounds, rewards and arena bots.
local function setArea(player: Player, area: Area)
	if areaOf(player) == area then
		return
	end
	if area == "Admin" and (player:GetAttribute("KD_Admin") ~= true or not MapBuilder.Admin) then
		return
	end
	local f = player.Character and CombatService.Get(player.Character)
	if f and (f.downed or f.grabbedBy or f.grab or os.clock() - f.lastHit < 4) then
		NotifyRemote:FireClient(player, "You can't leave mid-fight. Wait a few seconds after being hit.")
		return
	end
	local on = area ~= "Arena"
	player:SetAttribute("InTraining", on)
	player:SetAttribute("InAdminRoom", area == "Admin")
	if f then
		f.inTraining = on
		CombatService.Reset(f)
	end
	local admin = MapBuilder.Admin
	if area == "Admin" and admin then
		CharacterService.Place(player, randomSpawn(admin.spawns))
	elseif area == "Training" and MapBuilder.Training then
		CharacterService.Place(player, randomSpawn((MapBuilder.Training :: MapBuilder.MapInfo).spawns))
	else
		CharacterService.Place(player, randomSpawn(MapBuilder.Get(state.map).spawns))
		if state.phase == "Round" then
			scoreFor(player)
		end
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
	CombatService.OnKnockdown(onKnockdown)

	Remotes.Event("VoteMap").OnServerEvent:Connect(function(player, map)
		if type(map) ~= "string" or not MapBuilder.Maps[map] or state.phase ~= "Intermission" then
			return
		end
		if RateLimiter.Allow(player, "Vote", 2, 3) then
			state.votes[player] = map
			broadcast()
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
	Players.PlayerAdded:Connect(function(player)
		if state.phase == "Round" then
			scoreFor(player)
		end
	end)
	Players.PlayerRemoving:Connect(function(player)
		state.votes[player] = nil
		task.defer(refreshBots)
	end)
	ProfileService.OnLoaded(function()
		task.delay(1, refreshBots)
	end)

	state.phase = "Intermission"
	state.endsAt = os.clock() + Config.IntermissionLength
	task.spawn(function()
		local minuteTick = os.clock()
		while true do
			task.wait(1)
			local t = os.clock()
			if t >= state.endsAt then
				if state.phase == "Intermission" then
					startRound()
				else
					endRound()
				end
			end
			if state.phase == "Round" and t - minuteTick >= 60 then
				minuteTick = t
				for _, p in arenaPlayers() do
					ProfileService.AddRewards(p, 0, Config.XPPerMinute)
				end
			end
			broadcast()
		end
	end)
end

return RoundService

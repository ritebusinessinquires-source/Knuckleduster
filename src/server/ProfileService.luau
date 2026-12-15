--!strict
-- Player profiles: session locking, autosave, BindToClose and schema migration, so moves
-- and currency never get lost or duplicated across servers.

local DataStoreService = game:GetService("DataStoreService")
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Builds = require(Shared.Builds)
local Config = require(Shared.Config)
local MovePool = require(Shared.MovePool)
local Remotes = require(Shared.Remotes)

local ProfileService = {}

local STORE_NAME = "KD_Profiles_v1"
local LOCK_TIMEOUT = 180 -- seconds before a lock from a crashed server is considered stale
local AUTOSAVE = 60

export type Data = {
	version: number,
	cash: number,
	xp: number,
	level: number,
	slots: { string }, -- R T C X: equipped pool move ids, "" = empty
	ownedMoves: { [string]: boolean }, -- pool moves won from spins (shared/MovePool)
	spins: number, -- Move spins waiting to be used
	spinGift: boolean, -- the starting spins were given
	build: { [string]: any }, -- rolled stats (shared/Builds)
	buildRolls: number, -- rolls so far (the first is free)
	purchases: { string }, -- the latest developer-product receipts granted (no double grants)
	upgrades: { [string]: number },
	cosmetics: { owned: { [string]: boolean }, equipped: { [string]: string } },
	stats: { knockdowns: number, wins: number, rounds: number },
	codes: { [string]: boolean }, -- codes redeemed (Config.Codes)
	tutorial: string, -- "" not yet, "started" (its spins were given), "done" / "skipped"
	daily: { day: number, streak: number }, -- the daily reward: the day of the last claim (shared/Daily) and its streak
}

local function defaults(): Data
	return {
		version = Config.SchemaVersion,
		cash = 150,
		xp = 0,
		level = 1,
		slots = { "", "", "", "" },
		ownedMoves = {},
		spins = 0,
		spinGift = false,
		build = Builds.Plain(),
		buildRolls = 0,
		purchases = {},
		upgrades = { QuickUp = 0, IronGrip = 0 },
		cosmetics = { owned = { ["Taunt.Bow"] = true }, equipped = { Taunt = "Taunt.Bow" } },
		stats = { knockdowns = 0, wins = 0, rounds = 0 },
		codes = {},
		tutorial = "",
		daily = { day = 0, streak = 0 },
	}
end

-- Fill missing fields and upgrade old schema versions in place.
local function migrate(data: any): Data
	if type(data) ~= "table" then
		return defaults()
	end
	local d = defaults()
	for k, v in d :: any do
		if data[k] == nil or type(data[k]) ~= type(v) then
			data[k] = v
		end
	end
	-- the hotbar holds owned pool moves only (custom moves from the old editor drop off)
	for i = 1, Config.HotbarSlots do
		local id = data.slots[i]
		if type(id) ~= "string" or (id ~= "" and not (MovePool.ById[id] and data.ownedMoves[id] == true)) then
			data.slots[i] = ""
		end
	end
	for id in data.ownedMoves do
		if not MovePool.ById[id] then
			data.ownedMoves[id] = nil
		end
	end
	data.build = Builds.Sanitize(data.build)
	-- classes are gone (everyone fights with the same basics): their old fields drop off
	data.styles, data.style, data.classChosen = nil, nil, nil
	if not data.spinGift then
		data.spins += Config.StartingSpins
		data.spinGift = true
	end
	if type(data.cosmetics.owned) ~= "table" then
		data.cosmetics.owned = {}
	end
	if type(data.cosmetics.equipped) ~= "table" then
		data.cosmetics.equipped = {}
	end
	if type(data.daily.day) ~= "number" or type(data.daily.streak) ~= "number" then
		data.daily = { day = 0, streak = 0 }
	end
	-- version 1 is current; future migrations go here: if data.version < 2 then ... end
	data.version = Config.SchemaVersion
	return data :: Data
end

local store: DataStore? = nil
do
	local ok, result = pcall(function()
		return DataStoreService:GetDataStore(STORE_NAME)
	end)
	if ok then
		store = result
	else
		warn("[Knuckledust] DataStores unavailable; profiles will not persist:", result)
	end
end

type Session = { data: Data, dirty: boolean, persistent: boolean, released: boolean }
local sessions: { [Player]: Session } = {}
local loadedCallbacks: { (Player, Data) -> () } = {}
local changedCallbacks: { (Player, Data) -> () } = {}

local function key(player: Player): string
	return `u_{player.UserId}`
end

local function lockId(): string
	return if game.JobId ~= "" then game.JobId else "studio"
end

-- Studio with Game Settings > Security > "Enable Studio Access to API Services" off: every
-- DataStore call fails at once with a 403. Retrying can't help, so Studio plays on a fresh
-- profile that isn't saved.
local studioOffline = false
local function studioBlocked(err: any): boolean
	if not RunService:IsStudio() then
		return false
	end
	local text = tostring(err)
	return string.find(text, "StudioAccessToApisNotAllowed", 1, true) ~= nil
		or string.find(text, "API access is not enabled", 1, true) ~= nil
		or string.find(text, "403", 1, true) == 1
end

local function retry<T>(fn: () -> T, attempts: number): (boolean, T | string)
	local lastErr
	for i = 1, attempts do
		local ok, result = pcall(fn)
		if ok then
			return true, result
		end
		lastErr = result
		if studioBlocked(result) then
			break
		end
		task.wait(math.min(2 ^ i, 8))
	end
	return false, tostring(lastErr)
end

local releasing: { [number]: boolean } = {}

local function loadProfile(player: Player): Session?
	-- a quick rejoin on this same server must wait for the previous release save
	local waited = 0
	while releasing[player.UserId] and waited < 30 do
		waited += task.wait(0.2)
	end
	if not store or studioOffline then
		return { data = defaults(), dirty = false, persistent = false, released = false }
	end
	local ds = store :: DataStore
	for attempt = 1, 6 do
		local loaded: any = nil
		local ok, err = retry(function()
			return ds:UpdateAsync(key(player), function(old: any)
				old = if type(old) == "table" then old else {}
				local lock = old.lock
				if type(lock) == "table" and lock.job ~= lockId() and os.time() - (lock.time or 0) < LOCK_TIMEOUT then
					loaded = nil
					return nil -- locked by a live server; don't write
				end
				old.lock = { job = lockId(), time = os.time() }
				old.data = migrate(old.data)
				loaded = old.data
				return old
			end)
		end, 3)
		if not ok and studioBlocked(err) then
			studioOffline = true
			warn(
				"[Knuckledust] Studio can't reach DataStores, so you're playing on a fresh profile that won't be saved. "
					.. "To load and save real profiles here, turn on Game Settings > Security > Enable Studio Access to API Services."
			)
			return { data = defaults(), dirty = false, persistent = false, released = false }
		end
		if not ok then
			warn("[Knuckledust] profile load failed", player.UserId, err)
		end
		if loaded then
			return { data = loaded, dirty = false, persistent = true, released = false }
		end
		if not player.Parent then
			return nil
		end
		task.wait(attempt * 2) -- the other server should release the lock when the player leaves it
	end
	return nil
end

local function saveProfile(player: Player, session: Session, release: boolean)
	if not session.persistent or not store then
		return
	end
	local ds = store :: DataStore
	local data = session.data
	local ok, err = retry(function()
		return ds:UpdateAsync(key(player), function(old: any)
			old = if type(old) == "table" then old else {}
			local lock = old.lock
			if type(lock) == "table" and lock.job ~= lockId() and os.time() - (lock.time or 0) < LOCK_TIMEOUT then
				return nil -- another server owns this profile now; never overwrite it
			end
			old.data = data
			old.lock = if release then nil else { job = lockId(), time = os.time() }
			return old
		end)
	end, 4)
	if ok then
		session.dirty = false
	else
		warn("[Knuckledust] profile save failed", player.UserId, err)
	end
end

-- The player list's columns (top right): level and knockdowns ever.
local function leaderstats(player: Player, d: Data)
	local folder = player:FindFirstChild("leaderstats")
	if not folder then
		local made = Instance.new("Folder")
		made.Name = "leaderstats"
		for _, name in { "Level", "Knockdowns" } do
			local v = Instance.new("IntValue")
			v.Name = name
			v.Parent = made
		end
		made.Parent = player
		folder = made
	end
	local lv = (folder :: Instance):FindFirstChild("Level")
	local kd = (folder :: Instance):FindFirstChild("Knockdowns")
	if lv and lv:IsA("IntValue") then
		lv.Value = d.level
	end
	if kd and kd:IsA("IntValue") then
		kd.Value = d.stats.knockdowns
	end
end

function ProfileService.Get(player: Player): Data?
	local s = sessions[player]
	return s and s.data
end

function ProfileService.OnLoaded(fn: (Player, Data) -> ())
	table.insert(loadedCallbacks, fn)
	for player, s in sessions do
		task.spawn(fn, player, s.data)
	end
end

function ProfileService.OnChanged(fn: (Player, Data) -> ())
	table.insert(changedCallbacks, fn)
end

-- Mutate a profile; fires change callbacks (which push the new view to the client).
function ProfileService.Update(player: Player, fn: (Data) -> ())
	local s = sessions[player]
	if not s then
		return
	end
	fn(s.data)
	s.dirty = true
	leaderstats(player, s.data)
	for _, cb in changedCallbacks do
		task.spawn(cb, player, s.data)
	end
end

-- Saves a profile now (developer-product receipts are only granted once saved). True if it's
-- safely stored (or the profile isn't saved at all: Studio without DataStores).
function ProfileService.Save(player: Player): boolean
	local s = sessions[player]
	if not s or s.released then
		return false
	end
	if not s.persistent or not store then
		return true
	end
	saveProfile(player, s, false)
	return not s.dirty
end

-- Cash and XP. Every level up is Config.SpinsPerLevel Move spins (the player hears about it:
-- the LevelUp remote).
local levelUpRemote: RemoteEvent? = nil
function ProfileService.AddRewards(player: Player, cash: number, xp: number)
	local gained, level = 0, 0
	ProfileService.Update(player, function(d)
		d.cash += math.floor(cash)
		d.xp += math.floor(xp)
		while d.xp >= Config.XPForLevel(d.level) do
			d.xp -= Config.XPForLevel(d.level)
			d.level += 1
			d.spins += Config.SpinsPerLevel
			gained += 1
		end
		level = d.level
	end)
	if gained > 0 then
		if not levelUpRemote then
			levelUpRemote = Remotes.Event("LevelUp")
		end
		(levelUpRemote :: RemoteEvent):FireClient(player, { level = level, spins = gained * Config.SpinsPerLevel })
	end
end

local function onPlayerAdded(player: Player)
	local session = loadProfile(player)
	if not player.Parent then
		if session then
			saveProfile(player, session, true)
		end
		return
	end
	if not session then
		player:Kick("Couldn't load your Knuckledust profile (it may still be open in another server, or Roblox data is down). Please rejoin in a minute.")
		return
	end
	sessions[player] = session
	leaderstats(player, session.data)
	for _, cb in loadedCallbacks do
		task.spawn(cb, player, session.data)
	end
end

local function onPlayerRemoving(player: Player)
	local s = sessions[player]
	if not s or s.released then
		return
	end
	s.released = true
	releasing[player.UserId] = true
	sessions[player] = nil
	saveProfile(player, s, true)
	releasing[player.UserId] = nil
end

function ProfileService.Start()
	Players.PlayerAdded:Connect(onPlayerAdded)
	Players.PlayerRemoving:Connect(onPlayerRemoving)
	for _, p in Players:GetPlayers() do
		task.spawn(onPlayerAdded, p)
	end
	task.spawn(function()
		while true do
			task.wait(AUTOSAVE)
			for player, s in sessions do
				if not s.released then
					task.spawn(saveProfile, player, s, false) -- also refreshes the lock
				end
			end
		end
	end)
	game:BindToClose(function()
		if RunService:IsStudio() and not store then
			return
		end
		local pending = 0
		for player, s in sessions do
			if not s.released then
				s.released = true
				pending += 1
				task.spawn(function()
					saveProfile(player, s, true)
					pending -= 1
				end)
			end
		end
		local deadline = os.clock() + 25
		while pending > 0 and os.clock() < deadline do
			task.wait(0.1)
		end
	end)
end

return ProfileService

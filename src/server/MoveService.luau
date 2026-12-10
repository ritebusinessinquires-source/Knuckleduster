--!strict
-- Move library: save / delete / equip / share codes / community board. Every move that comes
-- from a client or a DataStore is sanitized and validated here before it is stored or used;
-- the server never trusts a move sent at fight time, only its own validated copy.

local DataStoreService = game:GetService("DataStoreService")
local HttpService = game:GetService("HttpService")
local MarketplaceService = game:GetService("MarketplaceService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TextService = game:GetService("TextService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local MoveCodec = require(Shared.MoveCodec)
local MoveValidator = require(Shared.MoveValidator)
local Remotes = require(Shared.Remotes)
local Styles = require(Shared.Styles)
local Types = require(Shared.Types)

local ProfileService = require(script.Parent.ProfileService)
local RateLimiter = require(script.Parent.RateLimiter)

type Move = Types.Move

local MoveService = {}

local codeStore: DataStore? = nil
local usesStore: OrderedDataStore? = nil
pcall(function()
	codeStore = DataStoreService:GetDataStore("KD_MoveCodes_v1")
	usesStore = DataStoreService:GetOrderedDataStore("KD_MoveUses_v1")
end)

-- userId -> move id -> validated Move (decoded once per session)
local cache: { [Player]: { [string]: Move } } = {}
local testMoves: { [Player]: Move } = {}
local passCache: { [Player]: { [string]: boolean } } = {}

local CODE_ALPHABET = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"

local function newCode(): string
	local out = table.create(6, "")
	for i = 1, 6 do
		local n = math.random(1, #CODE_ALPHABET)
		out[i] = string.sub(CODE_ALPHABET, n, n)
	end
	return table.concat(out)
end

local function newId(): string
	return string.sub(string.gsub(HttpService:GenerateGUID(false), "-", ""), 1, 12)
end

function MoveService.OwnsPass(player: Player, pass: string): boolean
	local id = (Config.GamePasses :: any)[pass]
	if not id or id == 0 then
		return false
	end
	local per = passCache[player]
	if not per then
		per = {}
		passCache[player] = per
	end
	if per[pass] == nil then
		local ok, owns = pcall(function()
			return MarketplaceService:UserOwnsGamePassAsync(player.UserId, id)
		end)
		per[pass] = ok and owns == true
	end
	return per[pass] == true
end

function MoveService.MarkPass(player: Player, pass: string)
	local per = passCache[player] or {}
	passCache[player] = per
	per[pass] = true
end

function MoveService.MaxMoves(player: Player): number
	local d = ProfileService.Get(player)
	local n = Config.FreeMoveSlots + (if d then d.cashSlots * 2 else 0)
	if MoveService.OwnsPass(player, "ExtraMoveSlots") then
		n += Config.PassMoveSlots - Config.FreeMoveSlots
	end
	return n
end

local function filterName(player: Player, name: string): (boolean, string)
	local ok, result = pcall(function()
		local filtered = TextService:FilterStringAsync(name, player.UserId, Enum.TextFilterContext.PublicChat)
		return filtered:GetNonChatStringForBroadcastAsync()
	end)
	if not ok then
		return false, "The name filter is unavailable right now; try again."
	end
	return true, result :: string
end

-- Decode + validate the stored library once when a profile loads; invalid moves are dropped.
local function buildCache(player: Player)
	local d = ProfileService.Get(player)
	local out: { [string]: Move } = {}
	if d then
		for id, encoded in d.moves do
			local move = MoveValidator.Validate(MoveCodec.Decode(encoded))
			if move then
				move.id = id
				out[id] = move
			end
		end
	end
	cache[player] = out
	if d then
		local stale = {}
		for id in d.moves do
			if not out[id] then
				table.insert(stale, id)
			end
		end
		if #stale > 0 then
			ProfileService.Update(player, function(data)
				for _, id in stale do
					data.moves[id] = nil
				end
			end)
		end
	end
end

function MoveService.GetMove(player: Player, id: string): Move?
	local c = cache[player]
	return c and c[id]
end

function MoveService.GetTestMove(player: Player): Move?
	return testMoves[player]
end

function MoveService.Library(player: Player): { [string]: Move }
	return cache[player] or {}
end

local function publishCode(player: Player, move: Move): string?
	if not codeStore then
		return move.code
	end
	local store = codeStore :: DataStore
	local encoded = MoveCodec.Encode(move)
	-- reuse the existing code if this player published it
	if move.code then
		local ok = pcall(function()
			store:UpdateAsync(move.code :: string, function(old: any)
				if type(old) == "table" and old.owner == player.UserId then
					old.move = encoded
					return old
				end
				return nil
			end)
		end)
		if ok then
			local check = nil
			pcall(function()
				check = store:GetAsync(move.code :: string)
			end)
			if type(check) == "table" and (check :: any).owner == player.UserId then
				return move.code
			end
		end
	end
	for _ = 1, 5 do
		local code = newCode()
		local claimed = false
		local ok = pcall(function()
			store:UpdateAsync(code, function(old: any)
				if old ~= nil then
					return nil
				end
				claimed = true
				return { owner = player.UserId, move = encoded }
			end)
		end)
		if ok and claimed then
			return code
		end
	end
	return nil
end

local function result(ok: boolean, reason: string?, extra: { [string]: any }?): { [string]: any }
	local r: { [string]: any } = { ok = ok, reason = reason }
	if extra then
		for k, v in extra do
			r[k] = v
		end
	end
	return r
end

local function addToLibrary(player: Player, move: Move): (boolean, string?)
	local d = ProfileService.Get(player)
	if not d then
		return false, "Profile not loaded."
	end
	local count = 0
	for _ in d.moves do
		count += 1
	end
	if not d.moves[move.id] and count >= MoveService.MaxMoves(player) then
		return false, `Your library is full ({count}/{MoveService.MaxMoves(player)}). Delete a move or get more slots in the Shop.`
	end
	ProfileService.Update(player, function(data)
		data.moves[move.id] = MoveCodec.Encode(move)
	end)
	cache[player] = cache[player] or {}
	cache[player][move.id] = move
	return true, nil
end

function MoveService.Save(player: Player, raw: any): { [string]: any }
	if not RateLimiter.Allow(player, "SaveMove", 0.5, 3) then
		return result(false, "Saving too fast; wait a moment.")
	end
	local move, reason, stats = MoveValidator.Validate(raw)
	if not move then
		return result(false, reason)
	end
	local okFilter, filtered = filterName(player, move.name)
	if not okFilter then
		return result(false, filtered)
	end
	move.name = filtered
	local existing = type(raw.id) == "string" and MoveService.GetMove(player, raw.id) or nil
	move.id = if existing then (existing :: Move).id else newId()
	move.code = if existing then (existing :: Move).code else nil
	move.author = player.UserId
	move.version = Config.SchemaVersion
	-- what we store must still be valid after angle rounding
	if not MoveValidator.Validate(MoveCodec.Decode(MoveCodec.Encode(move))) then
		return result(false, "This move sits exactly on a limit; ease it back slightly.")
	end
	local d = ProfileService.Get(player)
	local count = 0
	for _ in (d and d.moves or {}) do
		count += 1
	end
	if not existing and count >= MoveService.MaxMoves(player) then
		return result(false, `Your library is full ({count}/{MoveService.MaxMoves(player)}). Delete a move or get more slots in the Shop.`)
	end
	move.code = publishCode(player, move)
	local ok, why = addToLibrary(player, move)
	if not ok then
		return result(false, why)
	end
	return result(true, nil, { move = move, stats = stats })
end

function MoveService.Delete(player: Player, id: any): { [string]: any }
	if type(id) ~= "string" or not MoveService.GetMove(player, id) then
		return result(false, "No such move.")
	end
	ProfileService.Update(player, function(d)
		d.moves[id] = nil
		for i = 1, Config.CustomSlots do
			if d.slots[i] == id then
				d.slots[i] = ""
			end
		end
	end)
	cache[player][id] = nil
	return result(true)
end

function MoveService.EquipSlot(player: Player, slot: any, id: any): { [string]: any }
	if type(slot) ~= "number" or slot ~= math.floor(slot) or slot < 1 or slot > Config.CustomSlots then
		return result(false, "Bad slot.")
	end
	if type(id) ~= "string" or (id ~= "" and not MoveService.GetMove(player, id)) then
		return result(false, "No such move.")
	end
	ProfileService.Update(player, function(d)
		for i = 1, Config.CustomSlots do
			if id ~= "" and d.slots[i] == id then
				d.slots[i] = ""
			end
		end
		d.slots[slot] = id
	end)
	return result(true)
end

local function copyInto(player: Player, move: Move, keepAuthor: boolean): { [string]: any }
	local copy = MoveValidator.Validate(MoveCodec.Decode(MoveCodec.Encode(move)))
	if not copy then
		return result(false, "That move is no longer valid.")
	end
	copy.id = newId()
	if not keepAuthor then
		copy.author = player.UserId
		copy.code = nil
	end
	local ok, why = addToLibrary(player, copy)
	if not ok then
		return result(false, why)
	end
	return result(true, nil, { move = copy })
end

local codeCache: { [string]: { move: Move, owner: number, time: number } } = {}

local function fetchCode(code: string): (Move?, number?)
	local cached = codeCache[code]
	if cached and os.clock() - cached.time < 120 then
		return cached.move, cached.owner
	end
	if not codeStore then
		return nil
	end
	local ok, data = pcall(function()
		return (codeStore :: DataStore):GetAsync(code)
	end)
	if not ok or type(data) ~= "table" then
		return nil
	end
	local move = MoveValidator.Validate(MoveCodec.Decode((data :: any).move))
	if not move then
		return nil
	end
	move.code = code
	codeCache[code] = { move = move, owner = (data :: any).owner, time = os.clock() }
	return move, (data :: any).owner
end

function MoveService.Redeem(player: Player, code: any): { [string]: any }
	if not RateLimiter.Allow(player, "Redeem", 0.5, 3) then
		return result(false, "Slow down a little.")
	end
	if type(code) ~= "string" then
		return result(false, "Enter a code.")
	end
	code = string.upper((string.gsub(code, "[^%w]", "")))
	if #code ~= 6 then
		return result(false, "Codes are 6 letters and numbers.")
	end
	local move, owner = fetchCode(code)
	if not move then
		return result(false, "No move found for that code.")
	end
	for _, m in MoveService.Library(player) do
		if m.code == code then
			return result(false, "That move is already in your library.")
		end
	end
	local r = copyInto(player, move, true)
	if r.ok and owner ~= player.UserId and usesStore then
		task.spawn(function()
			pcall(function()
				(usesStore :: OrderedDataStore):IncrementAsync(code, 1)
			end)
		end)
	end
	return r
end

function MoveService.CopyPreset(player: Player, id: any): { [string]: any }
	if type(id) ~= "string" then
		return result(false, "Bad move.")
	end
	local move = Styles.FindMove(id)
	if not move then
		return result(false, "No such preset.")
	end
	return copyInto(player, move, false)
end

function MoveService.Test(player: Player, raw: any): { [string]: any }
	if not RateLimiter.Allow(player, "TestMove", 1, 4) then
		return result(false, "Slow down a little.")
	end
	local move, reason, stats = MoveValidator.Validate(raw)
	if not move then
		return result(false, reason)
	end
	move.id = "test"
	move.author = player.UserId
	testMoves[player] = move
	return result(true, nil, { stats = stats })
end

local topCache: { list: { any }, time: number } = { list = {}, time = -math.huge }

function MoveService.Top(): { any }
	if os.clock() - topCache.time < 60 or not usesStore then
		return topCache.list
	end
	topCache.time = os.clock()
	local list = {}
	local ok, pages = pcall(function()
		return (usesStore :: OrderedDataStore):GetSortedAsync(false, 10)
	end)
	if ok then
		for _, entry in (pages :: DataStorePages):GetCurrentPage() do
			local move = fetchCode(entry.key)
			if move then
				table.insert(list, { code = entry.key, uses = entry.value, name = move.name, hand = move.hand })
			end
		end
	end
	topCache.list = list
	return list
end

function MoveService.Start()
	ProfileService.OnLoaded(function(player)
		buildCache(player)
	end)
	Players.PlayerRemoving:Connect(function(player)
		cache[player] = nil
		testMoves[player] = nil
		passCache[player] = nil
	end)
	Remotes.Function("SaveMove").OnServerInvoke = function(player, raw)
		return MoveService.Save(player, raw)
	end
	local function limited(player: Player): { [string]: any }?
		if not RateLimiter.Allow(player, "Library", 4, 6) then
			return result(false, "Slow down a little.")
		end
		return nil
	end
	Remotes.Function("DeleteMove").OnServerInvoke = function(player, id)
		return limited(player) or MoveService.Delete(player, id)
	end
	Remotes.Function("EquipSlot").OnServerInvoke = function(player, slot, id)
		return limited(player) or MoveService.EquipSlot(player, slot, id)
	end
	Remotes.Function("RedeemCode").OnServerInvoke = function(player, code)
		return MoveService.Redeem(player, code)
	end
	Remotes.Function("CopyPreset").OnServerInvoke = function(player, id)
		return limited(player) or MoveService.CopyPreset(player, id)
	end
	Remotes.Function("TestMove").OnServerInvoke = function(player, raw)
		return MoveService.Test(player, raw)
	end
	Remotes.Function("TopMoves").OnServerInvoke = function(player)
		if not RateLimiter.Allow(player, "TopMoves", 0.2, 2) then
			return topCache.list
		end
		return MoveService.Top()
	end
	MarketplaceService.PromptGamePassPurchaseFinished:Connect(function(player, passId, purchased)
		if purchased then
			for name, id in Config.GamePasses :: any do
				if id == passId then
					MoveService.MarkPass(player, name)
				end
			end
			ProfileService.Update(player, function() end)
		end
	end)
end

return MoveService

--!strict
-- Moves: Move spins win preset moves from the pool (shared/MovePool), and up to four owned moves
-- go on the R / T / C / X hotbar. Spins come from killstreaks (RoundService), level-ups
-- (ProfileService), the starting gift, codes and the tutorial, and developer products
-- (ShopService). Also game-pass ownership (VIP, Skip Spin).

local MarketplaceService = game:GetService("MarketplaceService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local MovePool = require(Shared.MovePool)
local Remotes = require(Shared.Remotes)
local Types = require(Shared.Types)

local Analytics = require(script.Parent.Analytics)
local ProfileService = require(script.Parent.ProfileService)
local RateLimiter = require(script.Parent.RateLimiter)

type Move = Types.Move

local MoveService = {}

local passCache: { [Player]: { [string]: boolean } } = {}
local rng = Random.new()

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

local function result(ok: boolean, reason: string?, extra: { [string]: any }?): { [string]: any }
	local r: { [string]: any } = { ok = ok, reason = reason }
	if extra then
		for k, v in extra do
			r[k] = v
		end
	end
	return r
end

-- The move on a hotbar slot (1..4), if the player owns it.
function MoveService.Equipped(player: Player, slot: number): Move?
	local d = ProfileService.Get(player)
	local id = d and d.slots[slot]
	if not d or not id or id == "" or d.ownedMoves[id] ~= true then
		return nil
	end
	return MovePool.ById[id]
end

-- Adds Move spins (points, products). Returns the new total.
function MoveService.GrantSpins(player: Player, n: number): number
	local total = 0
	ProfileService.Update(player, function(d)
		d.spins += math.max(0, math.floor(n))
		total = d.spins
	end)
	return total
end

-- Uses a spin: a move the player doesn't own yet (rarity first, by Config.RarityWeights), which
-- goes straight onto the first empty hotbar slot. Owning everything already pays Cash instead.
function MoveService.Spin(player: Player): { [string]: any }
	if not RateLimiter.Allow(player, "Spin", 1, 2) then
		return result(false, "Slow down a little.")
	end
	local d = ProfileService.Get(player)
	if not d then
		return result(false, "Profile not loaded.")
	end
	if d.spins <= 0 then
		return result(false, "No Move spins left. Earn them in fights (three knockouts in one life) or get more in the Shop.")
	end
	local id = MovePool.Pick(d.ownedMoves, function()
		return rng:NextNumber()
	end, Config.RarityWeights)
	if not id then
		ProfileService.Update(player, function(data)
			data.spins -= 1
			data.cash += Config.SpinDupeCash
		end)
		return result(true, nil, { cash = Config.SpinDupeCash })
	end
	local slot: number? = nil
	ProfileService.Update(player, function(data)
		data.spins -= 1
		data.ownedMoves[id] = true
		for i = 1, Config.HotbarSlots do
			if data.slots[i] == nil or data.slots[i] == "" then
				data.slots[i] = id
				slot = i
				break
			end
		end
	end)
	Analytics.Step(player, "Moves", "Spun")
	if slot then
		Analytics.Step(player, "Moves", "Equipped") -- (the move went straight onto a free key)
	end
	return result(true, nil, { id = id, rarity = MovePool.Rarity[id], slot = slot })
end

-- Puts an owned move on a hotbar slot ("" clears the slot). A move sits on one slot at a time.
function MoveService.EquipSlot(player: Player, slot: any, id: any): { [string]: any }
	if type(slot) ~= "number" or slot ~= math.floor(slot) or slot < 1 or slot > Config.HotbarSlots then
		return result(false, "Bad slot.")
	end
	local d = ProfileService.Get(player)
	if not d then
		return result(false, "Profile not loaded.")
	end
	if type(id) ~= "string" or (id ~= "" and not (MovePool.ById[id] and d.ownedMoves[id] == true)) then
		return result(false, "You don't own that move. Spin for it!")
	end
	ProfileService.Update(player, function(data)
		for i = 1, Config.HotbarSlots do
			if id ~= "" and data.slots[i] == id then
				data.slots[i] = ""
			end
		end
		data.slots[slot] = id
	end)
	if id ~= "" then
		Analytics.Step(player, "Moves", "Equipped")
	end
	return result(true)
end

function MoveService.Start()
	Players.PlayerRemoving:Connect(function(player)
		passCache[player] = nil
	end)
	Remotes.Function("SpinMove").OnServerInvoke = function(player)
		return MoveService.Spin(player)
	end
	Remotes.Function("EquipSlot").OnServerInvoke = function(player, slot, id)
		if not RateLimiter.Allow(player, "Library", 4, 6) then
			return result(false, "Slow down a little.")
		end
		return MoveService.EquipSlot(player, slot, id)
	end
	MarketplaceService.PromptGamePassPurchaseFinished:Connect(function(player, passId, purchased)
		if purchased then
			for name, id in Config.GamePasses :: any do
				if id == passId then
					MoveService.MarkPass(player, name)
					Analytics.Step(player, "Shop", "Bought")
					if name == "SkipSpin" then
						Analytics.Step(player, "SkipSpin", "Bought")
					end
				end
			end
			ProfileService.Update(player, function() end)
		end
	end)
end

return MoveService

--!strict
-- Progression and shop: styles, cosmetics and side-grade upgrades bought with Cash, build rolls
-- (Cash), Move spins as developer products (Robux) and the VIP pass. Also pushes the
-- client-facing profile view.

local MarketplaceService = game:GetService("MarketplaceService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Builds = require(Shared.Builds)
local Config = require(Shared.Config)
local Cosmetics = require(Shared.Cosmetics)
local Remotes = require(Shared.Remotes)
local Styles = require(Shared.Styles)

local MoveService = require(script.Parent.MoveService)
local ProfileService = require(script.Parent.ProfileService)
local RateLimiter = require(script.Parent.RateLimiter)

local ShopService = {}

local function view(player: Player): { [string]: any }?
	local d = ProfileService.Get(player)
	if not d then
		return nil
	end
	return {
		cash = d.cash,
		xp = d.xp,
		level = d.level,
		xpNeeded = Config.XPForLevel(d.level),
		styles = d.styles,
		style = d.style,
		classChosen = d.classChosen,
		slots = d.slots,
		ownedMoves = d.ownedMoves,
		spins = d.spins,
		build = d.build,
		buildRolls = d.buildRolls,
		upgrades = d.upgrades,
		cosmetics = d.cosmetics,
		stats = d.stats,
		passes = {
			VIP = MoveService.OwnsPass(player, "VIP"),
		},
		passIds = Config.GamePasses,
	}
end
ShopService.View = view

local function result(ok: boolean, reason: string?): { [string]: any }
	return { ok = ok, reason = reason }
end

local function spend(player: Player, price: number, fn: (ProfileService.Data) -> ()): (boolean, string?)
	local d = ProfileService.Get(player)
	if not d then
		return false, "Profile not loaded."
	end
	if d.cash < price then
		return false, `You need {price - d.cash} more Cash.`
	end
	ProfileService.Update(player, function(data)
		data.cash -= price
		fn(data)
	end)
	return true, nil
end

function ShopService.Buy(player: Player, kind: any, id: any): { [string]: any }
	if not RateLimiter.Allow(player, "Buy", 2, 4) then
		return result(false, "Slow down a little.")
	end
	local d = ProfileService.Get(player)
	if not d or type(kind) ~= "string" then
		return result(false, "Bad request.")
	end
	if kind == "Style" then
		local style = type(id) == "string" and Styles.ById[id]
		if not style then
			return result(false, "No such style.")
		end
		if d.styles[style.id] then
			return result(false, "Already unlocked.")
		end
		if d.level < style.levelReq then
			return result(false, `Reach level {style.levelReq} to unlock {style.name}.`)
		end
		return result(spend(player, style.price, function(data)
			data.styles[style.id] = true
		end))
	elseif kind == "Upgrade" then
		if type(id) ~= "string" or not Cosmetics.Upgrades[id] then
			return result(false, "No such upgrade.")
		end
		local used = 0
		for _, n in d.upgrades do
			used += n
		end
		if used >= Cosmetics.MaxUpgradePoints then
			return result(false, `All {Cosmetics.MaxUpgradePoints} upgrade points are spent. Refund one first.`)
		end
		return result(spend(player, Cosmetics.UpgradePrice, function(data)
			data.upgrades[id] = (data.upgrades[id] or 0) + 1
		end))
	elseif kind == "Refund" then
		if type(id) ~= "string" or not Cosmetics.Upgrades[id] or (d.upgrades[id] or 0) <= 0 then
			return result(false, "Nothing to refund.")
		end
		ProfileService.Update(player, function(data)
			data.upgrades[id] -= 1
			data.cash += math.floor(Cosmetics.UpgradePrice / 2)
		end)
		return result(true)
	elseif kind == "Cosmetic" then
		local item = type(id) == "string" and Cosmetics.ById[id]
		if not item then
			return result(false, "No such item.")
		end
		if d.cosmetics.owned[item.id] then
			return result(false, "Already owned.")
		end
		local ok, why = spend(player, item.price, function(data)
			data.cosmetics.owned[item.id] = true
			data.cosmetics.equipped[item.kind] = item.id
		end)
		return result(ok, why)
	end
	return result(false, "Unknown item.")
end

function ShopService.EquipStyle(player: Player, id: any): { [string]: any }
	local d = ProfileService.Get(player)
	if not d or type(id) ~= "string" or not Styles.ById[id] then
		return result(false, "No such style.")
	end
	if not d.styles[id] then
		return result(false, "Unlock this style first.")
	end
	ProfileService.Update(player, function(data)
		data.style = id
	end)
	return result(true)
end

-- First join: the chosen class is unlocked for free and equipped. Its moves fill the hotbar.
function ShopService.ChooseClass(player: Player, id: any): { [string]: any }
	local d = ProfileService.Get(player)
	if not d or type(id) ~= "string" or not Styles.ById[id] then
		return result(false, "No such class.")
	end
	if d.classChosen then
		return result(false, "You already picked a starting class. Unlock more in Menu > Classes.")
	end
	ProfileService.Update(player, function(data)
		data.styles[id] = true
		data.style = id
		data.classChosen = true
	end)
	return result(true)
end

-- Rolls a new build (shared/Builds): the first roll is free, then Config.BuildRollPrice Cash.
local rng = Random.new()
function ShopService.RollBuild(player: Player): { [string]: any }
	if not RateLimiter.Allow(player, "RollBuild", 1, 2) then
		return result(false, "Slow down a little.")
	end
	local d = ProfileService.Get(player)
	if not d then
		return result(false, "Profile not loaded.")
	end
	local price = if d.buildRolls <= 0 then 0 else Config.BuildRollPrice
	local build = Builds.Roll(function()
		return rng:NextNumber()
	end)
	local ok, why = spend(player, price, function(data)
		data.build = build
		data.buildRolls += 1
	end)
	local r = result(ok, why)
	if ok then
		r.build = build
	end
	return r
end

-- Move spins sold as developer products (Config.SpinProducts). A receipt is granted once: its id
-- is remembered in the profile, and the profile is saved before Roblox is told it went through.
local function spinProduct(productId: number): { [string]: any }?
	for _, p in Config.SpinProducts do
		if p.id ~= 0 and p.id == productId then
			return p
		end
	end
	return nil
end

local function processReceipt(info: { [string]: any }): Enum.ProductPurchaseDecision
	local player = Players:GetPlayerByUserId(info.PlayerId)
	local product = spinProduct(info.ProductId)
	local d = player and ProfileService.Get(player)
	if not player or not product or not d then
		return Enum.ProductPurchaseDecision.NotProcessedYet -- (Roblox tries again later, e.g. next join)
	end
	local receipt = tostring(info.PurchaseId)
	if table.find(d.purchases, receipt) then
		return Enum.ProductPurchaseDecision.PurchaseGranted
	end
	ProfileService.Update(player, function(data)
		data.spins += product.spins
		table.insert(data.purchases, receipt)
		while #data.purchases > 50 do
			table.remove(data.purchases, 1)
		end
	end)
	if not ProfileService.Save(player) then
		-- not stored yet: take it back and let Roblox retry, so it's never granted twice or lost
		ProfileService.Update(player, function(data)
			data.spins = math.max(0, data.spins - product.spins)
			local i = table.find(data.purchases, receipt)
			if i then
				table.remove(data.purchases, i)
			end
		end)
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end
	return Enum.ProductPurchaseDecision.PurchaseGranted
end

function ShopService.EquipCosmetic(player: Player, kind: any, id: any): { [string]: any }
	local d = ProfileService.Get(player)
	if not d or type(kind) ~= "string" then
		return result(false, "Bad request.")
	end
	if id == "" then
		if kind == "Taunt" then
			return result(false, "Keep one taunt equipped.")
		end
		ProfileService.Update(player, function(data)
			data.cosmetics.equipped[kind] = nil
		end)
		return result(true)
	end
	local item = type(id) == "string" and Cosmetics.ById[id]
	if not item or item.kind ~= kind or not d.cosmetics.owned[item.id] then
		return result(false, "You don't own that.")
	end
	ProfileService.Update(player, function(data)
		data.cosmetics.equipped[kind] = item.id
	end)
	return result(true)
end

function ShopService.Start()
	local updated = Remotes.Event("ProfileUpdated")
	local pending: { [Player]: boolean } = {}
	ProfileService.OnChanged(function(player)
		-- coalesce bursts of changes into one push
		if pending[player] then
			return
		end
		pending[player] = true
		task.defer(function()
			pending[player] = nil
			local v = view(player)
			if v and player.Parent then
				updated:FireClient(player, v)
			end
		end)
	end)
	ProfileService.OnLoaded(function(player)
		task.wait(0.5)
		local v = view(player)
		if v and player.Parent then
			updated:FireClient(player, v)
		end
	end)
	Remotes.Function("GetProfile").OnServerInvoke = function(player)
		if not RateLimiter.Allow(player, "GetProfile", 1, 3) then
			return nil
		end
		return view(player)
	end
	Remotes.Function("BuyItem").OnServerInvoke = function(player, kind, id)
		return ShopService.Buy(player, kind, id)
	end
	Remotes.Function("EquipStyle").OnServerInvoke = function(player, id)
		if not RateLimiter.Allow(player, "Equip", 3, 5) then
			return result(false, "Slow down a little.")
		end
		return ShopService.EquipStyle(player, id)
	end
	Remotes.Function("ChooseClass").OnServerInvoke = function(player, id)
		if not RateLimiter.Allow(player, "Equip", 3, 5) then
			return result(false, "Slow down a little.")
		end
		return ShopService.ChooseClass(player, id)
	end
	Remotes.Function("RollBuild").OnServerInvoke = function(player)
		return ShopService.RollBuild(player)
	end
	MarketplaceService.ProcessReceipt = processReceipt
	Remotes.Function("EquipCosmetic").OnServerInvoke = function(player, kind, id)
		if not RateLimiter.Allow(player, "Equip", 3, 5) then
			return result(false, "Slow down a little.")
		end
		return ShopService.EquipCosmetic(player, kind, id)
	end
	Players.PlayerRemoving:Connect(function(player)
		pending[player] = nil
	end)
end

return ShopService

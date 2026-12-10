--!strict
-- Progression and shop: styles, cosmetics, extra move slots and side-grade upgrades bought
-- with Cash; Robux game passes for extra library slots and VIP. Nothing sold changes damage,
-- balance or stamina. Also pushes the client-facing profile view.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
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
	local moves = {}
	for id, m in MoveService.Library(player) do
		moves[id] = m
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
		cashSlots = d.cashSlots,
		maxMoves = MoveService.MaxMoves(player),
		upgrades = d.upgrades,
		cosmetics = d.cosmetics,
		stats = d.stats,
		moves = moves,
		passes = {
			VIP = MoveService.OwnsPass(player, "VIP"),
			ExtraMoveSlots = MoveService.OwnsPass(player, "ExtraMoveSlots"),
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
	elseif kind == "MoveSlots" then
		if d.cashSlots >= Config.MaxCashMoveSlots / 2 then
			return result(false, "You have bought every Cash slot pack.")
		end
		return result(spend(player, Config.CashMoveSlotPrice, function(data)
			data.cashSlots += 1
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
		data.slots = { "", "", "", "" }
	end)
	return result(true)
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

--!strict
-- Progression and shop: cosmetics and side-grade upgrades bought with Cash, build rolls (Cash),
-- Move spins as developer products (Robux) and the game passes, redeem codes and the tutorial's
-- one-time gifts. Also pushes the client-facing profile view.

local MarketplaceService = game:GetService("MarketplaceService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Builds = require(Shared.Builds)
local Config = require(Shared.Config)
local Cosmetics = require(Shared.Cosmetics)
local Daily = require(Shared.Daily)
local Funnels = require(Shared.Funnels)
local Remotes = require(Shared.Remotes)

local Analytics = require(script.Parent.Analytics)
local MoveService = require(script.Parent.MoveService)
local ProfileService = require(script.Parent.ProfileService)
local RateLimiter = require(script.Parent.RateLimiter)

local ShopService = {}

local offered: { [Player]: number } = {} -- the day a daily reward was last offered (analytics)

local function view(player: Player): { [string]: any }?
	local d = ProfileService.Get(player)
	if not d then
		return nil
	end
	local passes = {}
	for name in Config.GamePasses :: { [string]: number } do
		passes[name] = MoveService.OwnsPass(player, name)
	end
	local now = os.time()
	local today = Daily.Today(now)
	local streak, claimable = Daily.Status(d.daily.day, d.daily.streak, today)
	-- (analytics: the first view of a day with a reward waiting offers it: on joining, or when the
	-- day turns over while they play)
	if claimable and offered[player] ~= today then
		offered[player] = today
		Analytics.Step(player, "Daily", "Offered")
	end
	return {
		cash = d.cash,
		xp = d.xp,
		level = d.level,
		xpNeeded = Config.XPForLevel(d.level),
		slots = d.slots,
		ownedMoves = d.ownedMoves,
		spins = d.spins,
		build = d.build,
		buildRolls = d.buildRolls,
		upgrades = d.upgrades,
		cosmetics = d.cosmetics,
		stats = d.stats,
		codes = d.codes,
		tutorial = d.tutorial,
		passes = passes, -- name -> owned, for every pass in Config.GamePasses (VIP, SkipSpin)
		passIds = Config.GamePasses,
		-- the daily reward: the streak today's claim makes (or made), whether it's waiting, and
		-- the seconds until the next day starts (then the next one is)
		daily = { streak = streak, claimable = claimable, nextIn = Daily.SecondsLeft(now) },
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
	if kind == "Upgrade" then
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
	if ok and not Analytics.Step(player, "Build", "Rolled") then
		Analytics.Step(player, "Build", "Rolled again") -- (the second roll this session: it costs Cash)
	end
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
	Analytics.Step(player, "Shop", "Bought")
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
	ProfileService.OnLoaded(function(player, _d)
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
	Remotes.Function("RedeemCode").OnServerInvoke = function(player, code)
		return ShopService.Redeem(player, code)
	end
	Remotes.Function("ClaimDaily").OnServerInvoke = function(player)
		return ShopService.ClaimDaily(player)
	end
	Remotes.Function("Tutorial").OnServerInvoke = function(player, action)
		return ShopService.Tutorial(player, action)
	end
	Players.PlayerRemoving:Connect(function(player)
		pending[player] = nil
		offered[player] = nil
	end)
end

-- What a typed code means: trimmed, upper case, spaces dropped ("  knuckles " = "KNUCKLES").
function ShopService.NormalizeCode(code: any): string?
	if type(code) ~= "string" or #code > 40 then
		return nil
	end
	local c = string.upper((string.gsub(code, "%s+", "")))
	return if c ~= "" then c else nil
end

function ShopService.Redeem(player: Player, code: any): { [string]: any }
	if not RateLimiter.Allow(player, "Redeem", 0.5, 3) then
		return result(false, "Slow down a little.")
	end
	local c = ShopService.NormalizeCode(code)
	local reward = c and Config.Codes[c]
	if not c or not reward then
		return result(false, "That code doesn't exist.")
	end
	if reward.expires and os.time() > reward.expires then
		return result(false, "That code has expired.")
	end
	local d = ProfileService.Get(player)
	if not d then
		return result(false, "Profile not loaded.")
	end
	if d.codes[c] then
		return result(false, "You've already redeemed that code.")
	end
	local spins, cash = reward.spins or 0, reward.cash or 0
	ProfileService.Update(player, function(data)
		data.codes[c] = true
		data.spins += spins
		data.cash += cash
	end)
	Analytics.Step(player, "Codes", "Redeemed")
	return { ok = true, spins = spins, cash = cash }
end

-- Today's daily reward (Config.DailyRewards by the streak, shared/Daily): once a day.
function ShopService.ClaimDaily(player: Player): { [string]: any }
	if not RateLimiter.Allow(player, "ClaimDaily", 1, 2) then
		return result(false, "Slow down a little.")
	end
	local d = ProfileService.Get(player)
	if not d then
		return result(false, "Profile not loaded.")
	end
	local today = Daily.Today(os.time())
	local streak, claimable = Daily.Status(d.daily.day, d.daily.streak, today)
	if not claimable then
		return result(false, "You've had today's reward. Come back tomorrow!")
	end
	local reward = Daily.Reward(streak)
	local spins, cash = reward.spins or 0, reward.cash or 0
	ProfileService.Update(player, function(data)
		data.daily = { day = today, streak = streak }
		data.spins += spins
		data.cash += cash
	end)
	Analytics.Step(player, "Daily", "Claimed")
	return { ok = true, streak = streak, spins = spins, cash = cash }
end

-- Moves a player into the tutorial ring (true) or back to the arena (false). Main.server sets it
-- (RoundService does the moving).
ShopService.TutorialArea = function(_player: Player, _inside: boolean) end

-- The tutorial (client/Tutorial). "Start" puts the player in the tutorial ring and makes sure
-- there are Config.TutorialSpins spins to spin starter moves with (once); "Done" pays
-- Config.TutorialCash (once); "Leave" takes them back to the arena; "Skip" marks it seen and
-- takes them back.
function ShopService.Tutorial(player: Player, action: any): { [string]: any }
	if not RateLimiter.Allow(player, "Tutorial", 1, 3) then
		return result(false, "Slow down a little.")
	end
	local d = ProfileService.Get(player)
	if not d then
		return result(false, "Profile not loaded.")
	end
	if action == "Start" then
		if d.tutorial == "" then
			ProfileService.Update(player, function(data)
				data.tutorial = "started"
				data.spins = math.max(data.spins, Config.TutorialSpins)
			end)
		end
		Analytics.Onboarding(player, 2) -- "Tutorial started" (new players only)
		ShopService.TutorialArea(player, true)
		return result(true)
	elseif action == "Leave" then
		ShopService.TutorialArea(player, false)
		return result(true)
	elseif action == "Done" then
		if d.tutorial ~= "done" then -- (skipped it once and came back to finish: that still pays)
			ProfileService.Update(player, function(data)
				data.tutorial = "done"
				data.cash += Config.TutorialCash
			end)
			Analytics.Onboarding(player, Funnels.TutorialDone)
			return { ok = true, cash = Config.TutorialCash }
		end
		return result(true)
	elseif action == "Skip" then
		if d.tutorial ~= "done" then
			ProfileService.Update(player, function(data)
				data.tutorial = "skipped"
			end)
		end
		ShopService.TutorialArea(player, false)
		return result(true)
	end
	return result(false, "Unknown step.")
end

return ShopService

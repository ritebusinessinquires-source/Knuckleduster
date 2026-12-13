--!strict
-- Server-simulated fighters: training dummies (punching bags with a damage readout), a sparring
-- bot in the gym and arena bots that fill in when fewer than two people are fighting. Bots use
-- the same rig, styles, moves, balance and CombatService rules as players: the server simulates
-- their bodies, so it drives their muscles and their balance (Balance.luau) here.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Balance = require(Shared.Balance)
local Body = require(Shared.Body)
local Builds = require(Shared.Builds)
local Config = require(Shared.Config)
local FighterPoser = require(Shared.FighterPoser)
local Grip = require(Shared.Grip)
local Impact = require(Shared.Impact)
local Injury = require(Shared.Injury)
local MovePool = require(Shared.MovePool)
local MoveRunner = require(Shared.MoveRunner)
local Rig = require(Shared.Rig)
local Styles = require(Shared.Styles)
local Types = require(Shared.Types)

local CombatService = require(script.Parent.CombatService)

local BotService = {}

-- Every basic move except Stomp (only useful on a downed target).
local BOT_BINDINGS = { "Basic1", "Basic2", "Kick", "Slot1", "Slot2", "Slot3", "Slot4" }

type Bot = {
	model: Model,
	fighter: CombatService.Fighter,
	driver: Rig.Driver,
	poser: FighterPoser.State,
	bal: Balance.Controller?,
	moveDir: Vector3, -- where the bot wants to walk (flat, length 0..1)
	yaw: number, -- degrees: where it faces
	kind: "Dummy" | "Spar" | "Arena",
	home: CFrame,
	leash: number,
	lastDecision: number,
	lungedFor: any,
	thinkEvery: number,
	cover: boolean, -- fists up in front of the face (there's no guard: the arms block by being in the way)
}

local bots: { Bot } = {}
local folder: Folder

local NAMES = { "Rusty", "Knuckles", "Brick", "Mittens", "Gravel", "Dusty", "Pebble", "Bruno", "Moose", "Sandy" }
local PALETTES = {
	{ Color3.fromRGB(234, 184, 146), Color3.fromRGB(196, 40, 28), Color3.fromRGB(27, 42, 53) },
	{ Color3.fromRGB(124, 92, 70), Color3.fromRGB(13, 105, 172), Color3.fromRGB(40, 40, 40) },
	{ Color3.fromRGB(204, 142, 105), Color3.fromRGB(75, 151, 75), Color3.fromRGB(99, 95, 98) },
	{ Color3.fromRGB(86, 66, 54), Color3.fromRGB(245, 205, 48), Color3.fromRGB(27, 42, 53) },
}

local function makeModel(name: string, dummy: boolean, fx: Builds.Effects): Model
	local pal = PALETTES[math.random(1, #PALETTES)]
	-- training dummies look like Half Punch's sparring partners: tan skin, a maroon vest and
	-- dark trousers; sparring bots wear coloured shirts
	local tan = Color3.fromRGB(226, 196, 150)
	local skin = if dummy then tan else pal[1]
	local top = if dummy then Color3.fromRGB(128, 34, 40) else pal[2]
	local pants = if dummy then Color3.fromRGB(52, 42, 46) else pal[3]
	local colors = Body.Colors(skin, top, pants)
	return Body.FromDescription(Body.Plain(skin, top, pants), name, colors, fx.height, fx.width)
		or Body.Build({ name = name, colors = colors, height = fx.height, width = fx.width })
end

local function spawnBotInner(kind: "Dummy" | "Spar" | "Arena", at: CFrame, parent: Instance): Bot?
	local name = if kind == "Dummy" then "Training Dummy" else `Bot {NAMES[math.random(1, #NAMES)]}`
	-- sparring and arena bots roll a build like players do (sizes vary); dummies stay standard
	local build = if kind == "Dummy" then Builds.Plain() else Builds.Roll(function()
		return math.random()
	end)
	local model = makeModel(name, kind == "Dummy", Builds.Effects(build))
	local humanoid = model:FindFirstChildOfClass("Humanoid") :: Humanoid
	humanoid.UseJumpPower = true
	humanoid.JumpPower = 0
	humanoid.HealthDisplayType = Enum.HumanoidHealthDisplayType.AlwaysOff
	humanoid.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None
	Rig.Build(model)
	Rig.Unpower(humanoid) -- (the server owns bots' Humanoids: muscles and balance move them)
	model:PivotTo(at + Vector3.new(0, math.max(0, Body.RootHeightOf(model) - Body.RootHeight), 0))
	model.Parent = parent
	CombatService.SetOwner(model, nil)
	local style = Styles.Default -- (one style for everyone: no classes)
	local f = CombatService.Register(model, { bot = true, dummy = kind == "Dummy", styleId = style })
	if not f then
		model:Destroy()
		return nil
	end
	CombatService.SetStyle(f, style)
	CombatService.SetBuild(f, build)
	f.health = f.maxHealth
	if kind ~= "Dummy" then
		-- four random moves from the spin pool on the bot's hotbar
		local pool = table.clone(MovePool.List)
		local loadout = {}
		for _ = 1, 4 do
			local move = table.remove(pool, math.random(1, #pool)) :: Types.Move
			table.insert(loadout, move.id)
		end
		f.loadout = loadout
	end
	local driver = Rig.Driver(model, 2, true) -- the server simulates bots: it drives their muscles
	if not driver then
		model:Destroy()
		return nil
	end
	local bot: Bot = {
		model = model,
		fighter = f,
		driver = driver,
		poser = FighterPoser.NewState(Styles.ById[style], driver.info),
		bal = Balance.new(model, driver.info),
		moveDir = Vector3.zero,
		yaw = math.deg(math.atan2(-at.LookVector.X, -at.LookVector.Z)),
		kind = kind,
		home = at,
		leash = if kind == "Spar" then 18 else 200,
		lastDecision = 0,
		lungedFor = nil,
		cover = false,
		thinkEvery = if kind == "Spar" then 0.45 else 0.3,
	}
	table.insert(bots, bot)
	model.Destroying:Connect(function()
		local i = table.find(bots, bot)
		if i then
			table.remove(bots, i)
		end
	end)
	return bot
end

local function spawnBot(kind: "Dummy" | "Spar" | "Arena", at: CFrame, parent: Instance): Bot?
	local ok, result = pcall(spawnBotInner, kind, at, parent)
	if not ok then
		warn("[Knuckledust] bot spawn failed:", result)
		return nil
	end
	return result
end

local function overlapParams(exclude: Model): OverlapParams
	local p = OverlapParams.new()
	p.FilterType = Enum.RaycastFilterType.Exclude
	p.FilterDescendantsInstances = { exclude }
	p.CollisionGroup = Body.HitGroup
	return p
end

local function detectHits(bot: Bot, live: boolean)
	local f = bot.fighter
	local cur = f.current
	if not cur then
		return
	end
	local names = Body.Strikers[cur.move.striker or cur.move.hand] or Body.Strikers.Right
	local params = overlapParams(bot.model)
	for _, name in names do
		local striker = bot.model:FindFirstChild(name)
		if not striker or not striker:IsA("BasePart") then
			continue
		end
		-- track every frame of the move so the speed is known when it goes live
		local vel = bot.driver:PartVelocity(striker)
		if not live or vel.Magnitude < Config.MinContactSpeed then
			continue
		end
		local tip = (Body.Tip(striker)).Position
		-- the part it lands on is the one nearest the fist or foot (an arm in the way takes it)
		local touched: { [any]: BasePart } = {}
		local bestDist: { [any]: number } = {}
		for _, p in Workspace:GetPartBoundsInBox(striker.CFrame, striker.Size + Vector3.new(0.6, 0.6, 0.6), params) do
			local victimModel = p:FindFirstAncestorOfClass("Model")
			local victim = CombatService.Get(victimModel)
			if victim and victim ~= f and not cur.hits[victim.model] and os.clock() >= victim.invulnUntil and Config.HitParts[p.Name] then
				local dist = (p.Position - tip).Magnitude
				if not bestDist[victim] or dist < bestDist[victim] then
					touched[victim] = p
					bestDist[victim] = dist
				end
			end
		end
		for victim, p in touched do
			-- the punch's speed relative to the part it lands on (as players' hits measure it)
			local rel = vel - p:GetVelocityAtPosition(tip)
			local speed = rel.Magnitude
			if speed >= Config.MinContactSpeed and not cur.hits[victim.model] then
				CombatService.ApplyHit(f, victim, p, math.min(speed, cur.stats.peakSpeed * 1.3 + 10 + victim.root.AssemblyLinearVelocity.Magnitude), rel)
			end
		end
	end
end

-- Any other part of a bot's body that runs into someone fast enough hurts them too (shared/Impact;
-- CombatService.ApplyImpact keeps the cooldowns and checks).
local function detectImpacts(bot: Bot)
	local f = bot.fighter
	local cur = f.current
	local exclude: { [string]: boolean } = {}
	if cur then
		for _, name in Body.Strikers[cur.move.striker or cur.move.hand] or Body.Strikers.Right do
			exclude[name] = true
		end
	end
	local t = os.clock()
	local function skip(m: Model): boolean
		return t < (f.impactHits[m] or 0) or (cur ~= nil and cur.hits[m] == true)
	end
	for _, hit in Impact.Scan(bot.model, overlapParams(bot.model), exclude, skip) do
		local victim = CombatService.Get(hit.victim)
		if victim and victim ~= f then
			local speed = math.min(hit.speed, Config.ImpactSpeedCap + victim.root.AssemblyLinearVelocity.Magnitude)
			CombatService.ApplyImpact(f, victim, hit.part, hit.striker, speed, hit.rel)
		end
	end
end

local function pickTarget(bot: Bot): CombatService.Fighter?
	local best, bestDist = nil, math.huge
	local pos = bot.fighter.root.Position
	for _, other in CombatService.All() do
		if other == bot.fighter or other.isDummy or other.downed or not other.model.Parent then
			continue
		end
		if bot.kind == "Arena" and (other.inTraining or (other.isBot and other.model.Parent ~= folder)) then
			continue
		end
		local d = (other.root.Position - pos).Magnitude
		if bot.kind == "Spar" and (other.root.Position - bot.home.Position).Magnitude > bot.leash + 10 then
			continue
		end
		-- arena bots prefer people over other bots
		if other.isBot then
			d += 25
		end
		if d < bestDist then
			best, bestDist = other, d
		end
	end
	return best
end

local function yawToward(dir: Vector3): number
	return math.deg(math.atan2(-dir.X, -dir.Z))
end

local function think(bot: Bot, t: number)
	local f = bot.fighter
	if bot.kind == "Dummy" or f.downed then
		if bot.kind ~= "Dummy" then
			bot.moveDir = Vector3.zero
		end
		return
	end
	local target = pickTarget(bot)
	if not target then
		local home = bot.home.Position - f.root.Position
		home = Vector3.new(home.X, 0, home.Z)
		bot.moveDir = if home.Magnitude > 3 then home.Unit else Vector3.zero
		if home.Magnitude > 3 then
			bot.yaw = yawToward(home)
		end
		return
	end
	local offset = target.root.Position - f.root.Position
	local flat = Vector3.new(offset.X, 0, offset.Z)
	local dist = flat.Magnitude
	if dist > 0.1 then
		bot.yaw = yawToward(flat)
	end
	local busy = f.current ~= nil and t < f.current.start + f.current.stats.duration
	if dist > 4.2 then
		bot.moveDir = flat.Unit
	elseif dist < 2.6 then
		bot.moveDir = -flat.Unit * 0.6
	else
		-- circle a little
		bot.moveDir = flat.Unit:Cross(Vector3.yAxis) * (if math.sin(t * 0.7) > 0 then 0.5 else -0.5)
	end
	-- defend when the target is mid-swing: fists up in front of the face, where they're in the way
	local tc = target.current
	local wantCover = tc ~= nil and t < tc.start + tc.stats.duration and dist < 7 and math.random() < 0.35
	if wantCover ~= bot.cover and not busy then
		bot.cover = wantCover
	end
	if not busy and not bot.cover and dist < 5.5 then
		local aggression = if bot.kind == "Spar" then 0.35 else 0.55
		if math.random() < aggression then
			if math.random() < 0.06 then
				-- both hands, then a throw
				CombatService.TryGrab(f, target, "Right")
				CombatService.TryGrab(f, target, "Left")
				task.delay(0.8, function()
					if f.grab then
						CombatService.ReleaseGrab(f, true)
					end
				end)
			else
				local binding = BOT_BINDINGS[math.random(1, #BOT_BINDINGS)]
				CombatService.StartMove(f, binding, 0)
			end
		end
	end
end

local LIMP_INPUT: Balance.Input = { mode = "limp", move = Vector3.zero, yaw = 0, strength = 1 }

local function step(dt: number)
	local t = os.clock()
	for _, bot in bots do
		local f = bot.fighter
		if not bot.model.Parent or not f.model.Parent then
			continue
		end
		if not f.root.Parent or f.root.Position.Y < Config.VoidY then
			bot.model:Destroy()
			continue
		end
		-- held by a player, the bot's body is simulated by that player's machine (shared/Grip.luau),
		-- which drives it from what CombatService publishes (shared/Puppet.luau): the AI still
		-- thinks and fights, but nothing here touches the body (server writes would replicate over
		-- that machine's)
		local physical = CombatService.ServerSimulates(f)
		if physical and not bot.driver.simulate then
			bot.bal = Balance.new(bot.model, bot.driver.info) -- (back from someone's hands: fresh footing)
			bot.driver:Reset()
		end
		bot.driver.simulate = physical
		if physical then
			Rig.Unpower(f.humanoid) -- cheap after the first call; re-asserts the Physics state
		end
		if not bot.bal then
			bot.bal = Balance.new(bot.model, bot.driver.info)
		end
		local b = if physical then bot.bal else nil
		-- knockdowns: limp (CombatService slackens the muscles), then the poser's get-up lifted
		-- by the balance; bots stop acting
		local state = bot.poser
		local change = FighterPoser.SyncDown(state, f.model, Workspace:GetServerTimeNow())
		if change == "released" and physical then
			bot.driver:Reset()
		end
		if f.downed then
			if not physical then
				continue
			end
			if state.limp then
				if b then
					Balance.Step(b, dt, LIMP_INPUT, {})
				end
			else
				local pose = FighterPoser.Compute(state, dt)
				if b then
					Balance.Step(b, dt, {
						mode = "getup",
						move = Vector3.zero,
						yaw = bot.yaw,
						strength = 1,
						getUp = state.getUp,
						getUpFace = state.getUpFace,
						getUpDrop = state.getUpDrop,
						getUpPitch = state.getUpPitch,
					}, pose)
					bot.yaw = b.getUpYaw
				end
				bot.driver:SetStrength(FighterPoser.GetUpStrength(state.getUp))
				bot.driver:SetPose(pose)
			end
			continue
		end
		local style = Styles.ById[f.styleId] or Styles.ById[Styles.Default]
		local walkSpeed = style.stats.walkSpeed * Config.Balance.WalkScale
		if bot.kind == "Dummy" and physical then
			-- dummies shuffle back to their spot after a shove (and reappear if flung away)
			local off = bot.home.Position - f.root.Position
			off = Vector3.new(off.X, 0, off.Z)
			if off.Magnitude > 30 then
				bot.model:PivotTo(bot.home)
				CombatService.Teleported(f)
				bot.moveDir = Vector3.zero
			elseif off.Magnitude > 1.5 then
				bot.moveDir = off.Unit
				walkSpeed = 5
			else
				bot.moveDir = Vector3.zero
				bot.yaw = math.deg(math.atan2(-bot.home.LookVector.X, -bot.home.LookVector.Z))
			end
		end
		-- pose
		local cur = f.current
		state.style = style
		state.speed = Vector3.new(f.root.AssemblyLinearVelocity.X, 0, f.root.AssemblyLinearVelocity.Z).Magnitude
		if cur and t - cur.start <= cur.stats.duration then
			state.move = cur.move
			state.moveTime = t - cur.start
			local first = MoveRunner.FirstActive(cur.move) or 0
			-- moves with a lunge dash; other punches step in behind the fist
			local lunge = cur.move.lunge
			if (not lunge or lunge == 0) and FighterPoser.IsPunch(cur.move) then
				lunge = Config.PunchStep
			end
			if lunge and lunge ~= 0 and bot.lungedFor ~= cur and state.moveTime >= first then
				bot.lungedFor = cur
				if b then
					-- (bots stay on the floor: a leaping move's hop is left out)
					local look = CFrame.Angles(0, math.rad(bot.yaw), 0).LookVector
					Balance.Dash(b, look * lunge, cur.move.dashTime or 0.22)
				end
			end
		else
			state.move = nil
		end
		-- hands that grip reach for what they hold; covering, the others come up in front of the face
		local hands = Grip.HandTargets(f.model, f.root, bot.driver.info)
		if bot.cover and not state.move and not f.downed then
			local cover: { [string]: Vector3 } = hands or {}
			for _, hand in Grip.Hands do
				if not cover[hand] then
					cover[hand] = FighterPoser.CoverTarget(bot.driver.info, hand)
				end
			end
			hands = cover
		end
		state.hands = hands
		local pose, strength, live = FighterPoser.Compute(state, dt)
		local tired = if f.stamina < Config.LowStaminaThreshold then 0.65 else 1
		-- just hit: the muscles go soft for a moment, so the struck limb flops before it recovers
		local loose = 1
		local since = t - f.lastHit
		if since >= 0 and since < Config.HitLooseTime then
			loose = Config.HitLooseFactor + (1 - Config.HitLooseFactor) * (since / Config.HitLooseTime)
		end
		local awake = Balance.Strength(f.consciousness)
		local speed = walkSpeed * (0.6 + 0.4 * awake) * Injury.WalkScale(f.injury) -- (hurt legs walk slower)
		if bot.cover then
			speed *= 0.6
		elseif cur then
			speed *= 0.55
		end
		-- held by a grab: the legs drive weaker, and a held arm's muscles go weak
		local restrain, heldArms = Grip.Held(f.model)
		if physical then
			for _, side in Grip.Hands do
				bot.driver:SetArmTone(side, if heldArms[side] then Config.GripArmTone else 1)
			end
			-- hurt limbs: weaker muscles, and hurt legs push the body around less hard
			for _, limb in Injury.Limbs do
				bot.driver:SetLimbTone(limb, Injury.Tone(f.injury, limb))
			end
		end
		local balanced = 1
		if b then
			balanced = Balance.Step(b, dt, {
				mode = "stand",
				restrain = restrain * Injury.Drive(f.injury),
				move = bot.moveDir * speed,
				yaw = bot.yaw + state.hipYaw, -- (+ the hips turning into a punch, and a move's spin)
				strength = awake * (if tired < 1 then 0.85 else 1) * (0.6 + 0.4 * loose),
				freeLegs = state.moveLegs,
				crouch = if state.move then state.move.low else nil, -- (slides and sweeps go down low)
			}, pose)
		end
		if physical then
			bot.driver:SetStrength(math.max(0.05, strength * tired * loose * awake * balanced * style.stats.jointStrength))
			bot.driver:SetPose(pose)
		end
		if state.move then
			detectHits(bot, live)
		end
		if bot.kind ~= "Dummy" then
			detectImpacts(bot)
		end
		if t - bot.lastDecision > bot.thinkEvery then
			bot.lastDecision = t
			think(bot, t)
		end
	end
end

local arenaBots: { Bot } = {}

-- Called by RoundService: keep `count` arena bots alive on the given map spawns.
local adjusting = false
local pendingArena: { count: number, spawns: { CFrame } }? = nil

function BotService.SetArenaBots(count: number, spawns: { CFrame })
	if adjusting then
		pendingArena = { count = count, spawns = spawns }
		return
	end
	adjusting = true
	for i = #arenaBots, 1, -1 do
		local b = arenaBots[i]
		if not b.model.Parent or i > count then
			if b.model.Parent then
				b.model:Destroy()
			end
			table.remove(arenaBots, i)
		end
	end
	while #arenaBots < count do
		local b = spawnBot("Arena", spawns[math.random(1, #spawns)], folder)
		if not b then
			break
		end
		table.insert(arenaBots, b)
	end
	adjusting = false
	local p = pendingArena
	if p then
		pendingArena = nil
		BotService.SetArenaBots(p.count, p.spawns)
	end
end

function BotService.ArenaBots(): { Bot }
	return arenaBots
end

local keepTraining: () -> () = function() end

-- Puts fresh dummies on these spots (the admin room's "Reset dummies").
function BotService.ResetDummies(spots: { CFrame })
	for _, b in table.clone(bots) do
		if b.kind == "Dummy" and table.find(spots, b.home) then
			b.model:Destroy()
		end
	end
	keepTraining()
end

-- dummySpots: the gym's, the admin room's and the tutorial ring's dummies; sparSpot: the gym's
-- sparring bot
function BotService.Start(dummySpots: { CFrame }, sparSpot: CFrame)
	folder = Instance.new("Folder")
	folder.Name = "Bots"
	folder.Parent = Workspace
	local training = Instance.new("Folder")
	training.Name = "TrainingBots"
	training.Parent = Workspace
	local busy = false
	keepTraining = function()
		if busy then
			return
		end
		busy = true
		local alive = {}
		for _, b in bots do
			if b.kind ~= "Arena" and b.model.Parent then
				alive[b.home] = true
			end
		end
		for _, spot in dummySpots do
			if not alive[spot] then
				spawnBot("Dummy", spot, training)
			end
		end
		if not alive[sparSpot] then
			spawnBot("Spar", sparSpot, training)
		end
		busy = false
	end
	keepTraining()
	-- knocked out or killed: back on its spot (dummies, the sparring bot) or where it came in
	-- (arena bots), on its feet
	CombatService.RespawnBot = function(f: CombatService.Fighter)
		for _, b in bots do
			if b.fighter == f and b.model.Parent then
				b.model:PivotTo(b.home)
				for _, d in b.model:GetDescendants() do
					if d:IsA("BasePart") then
						d.AssemblyLinearVelocity = Vector3.zero
						d.AssemblyAngularVelocity = Vector3.zero
					end
				end
				CombatService.Reset(f)
				CombatService.Teleported(f)
				b.moveDir = Vector3.zero
				b.yaw = math.deg(math.atan2(-b.home.LookVector.X, -b.home.LookVector.Z))
				return
			end
		end
	end
	RunService.PreSimulation:Connect(step)
	task.spawn(function()
		while true do
			task.wait(5)
			keepTraining()
		end
	end)
end

return BotService

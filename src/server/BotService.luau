--!strict
-- Server-simulated fighters: training dummies (punching bags with a damage readout), a sparring
-- bot in the gym and arena bots that fill in when fewer than two people are fighting. Bots use
-- the same rig, styles, moves and CombatService rules as players.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Body = require(Shared.Body)
local Config = require(Shared.Config)
local FighterPoser = require(Shared.FighterPoser)
local MoveRunner = require(Shared.MoveRunner)
local Impulse = require(Shared.Impulse)
local Rig = require(Shared.Rig)
local Styles = require(Shared.Styles)

local CombatService = require(script.Parent.CombatService)

local BotService = {}

-- Everything a class can throw except Stomp (only useful on a downed target).
local BOT_BINDINGS = { "Basic1", "Basic2", "Kick", "Slot1", "Slot2", "Slot3", "Slot4" }

type Bot = {
	model: Model,
	fighter: CombatService.Fighter,
	driver: Rig.Driver,
	poser: FighterPoser.State,
	facing: AlignOrientation,
	kind: "Dummy" | "Spar" | "Arena",
	home: CFrame,
	leash: number,
	lastDecision: number,
	lungedFor: any,
	ragdolled: boolean,
	thinkEvery: number,
	poseAccum: number?,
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

local function makeModel(name: string, dummy: boolean): Model
	local pal = PALETTES[math.random(1, #PALETTES)]
	-- training dummies look like Half Punch's sparring partners: tan skin, a maroon vest and
	-- dark trousers; sparring bots wear coloured shirts
	local tan = Color3.fromRGB(226, 196, 150)
	local skin = if dummy then tan else pal[1]
	local top = if dummy then Color3.fromRGB(128, 34, 40) else pal[2]
	local pants = if dummy then Color3.fromRGB(52, 42, 46) else pal[3]
	return Body.FromDescription(Body.Plain(skin, top, pants), name)
		or Body.Build({ name = name, skin = skin, top = top, pants = pants, shoes = Color3.fromRGB(35, 35, 40) })
end

local function spawnBotInner(kind: "Dummy" | "Spar" | "Arena", at: CFrame, styleId: string?, parent: Instance): Bot?
	local name = if kind == "Dummy" then "Training Dummy" else `Bot {NAMES[math.random(1, #NAMES)]}`
	local model = makeModel(name, kind == "Dummy")
	local humanoid = model:FindFirstChildOfClass("Humanoid") :: Humanoid
	humanoid.UseJumpPower = true
	humanoid.JumpPower = 0
	humanoid.AutoRotate = false
	humanoid.HealthDisplayType = Enum.HumanoidHealthDisplayType.AlwaysOff
	humanoid.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None
	for _, s in { Enum.HumanoidStateType.FallingDown, Enum.HumanoidStateType.Ragdoll, Enum.HumanoidStateType.Climbing } do
		humanoid:SetStateEnabled(s, false)
	end
	Rig.Build(model)
	local root = model:FindFirstChild("HumanoidRootPart") :: BasePart
	local att = Instance.new("Attachment")
	att.Name = "KD_Facing"
	att.Parent = root
	local facing = Instance.new("AlignOrientation")
	facing.Name = "KD_Facing"
	facing.Mode = Enum.OrientationAlignmentMode.OneAttachment
	facing.Attachment0 = att
	facing.MaxTorque = 1e6
	facing.Responsiveness = if kind == "Dummy" then 10 else 25
	facing.CFrame = at.Rotation
	facing.Parent = root
	model:PivotTo(at)
	model.Parent = parent
	CombatService.SetOwner(model, nil)
	local style = styleId or Styles.List[math.random(1, 2)].id
	local f = CombatService.Register(model, { bot = true, dummy = kind == "Dummy", styleId = style })
	if not f then
		model:Destroy()
		return nil
	end
	CombatService.SetStyle(f, style)
	if kind == "Dummy" then
		humanoid.WalkSpeed = 0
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
		facing = facing,
		kind = kind,
		home = at,
		leash = if kind == "Spar" then 18 else 200,
		lastDecision = 0,
		lungedFor = nil,
		ragdolled = false,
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

local function spawnBot(kind: "Dummy" | "Spar" | "Arena", at: CFrame, styleId: string?, parent: Instance): Bot?
	local ok, result = pcall(spawnBotInner, kind, at, styleId, parent)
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

local STRIKERS = {
	Left = { "LeftHand", "LeftLowerArm" },
	Right = { "RightHand", "RightLowerArm" },
	Kick = { "RightFoot", "RightLowerLeg" },
	Head = { "Head" },
	Torso = { "UpperTorso" },
}

local function detectHits(bot: Bot, live: boolean)
	local f = bot.fighter
	local cur = f.current
	if not cur then
		return
	end
	local names = STRIKERS[cur.move.striker or cur.move.hand]
	local params = overlapParams(bot.model)
	for _, name in names do
		local striker = bot.model:FindFirstChild(name)
		if not striker or not striker:IsA("BasePart") then
			continue
		end
		-- track every frame of the move so the speed is known when it goes live
		local speed = bot.driver:PartSpeed(striker)
		if not live or speed < Config.MinContactSpeed then
			continue
		end
		for _, p in Workspace:GetPartBoundsInBox(striker.CFrame, striker.Size + Vector3.new(0.6, 0.6, 0.6), params) do
			local victimModel = p:FindFirstAncestorOfClass("Model")
			local victim = CombatService.Get(victimModel)
			if victim and victim ~= f and not cur.hits[victim.model] and os.clock() >= victim.invulnUntil and Config.PartMultipliers[p.Name] then
				CombatService.ApplyHit(f, victim, p, math.min(speed, cur.stats.peakSpeed * 1.3 + 10))
			end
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

local function think(bot: Bot, t: number)
	local f = bot.fighter
	local humanoid = f.humanoid
	if bot.kind == "Dummy" or f.downed or f.grabbedBy then
		humanoid:Move(Vector3.zero)
		return
	end
	local target = pickTarget(bot)
	if not target then
		local home = bot.home.Position - f.root.Position
		home = Vector3.new(home.X, 0, home.Z)
		humanoid:Move(if home.Magnitude > 3 then home.Unit else Vector3.zero)
		return
	end
	local offset = target.root.Position - f.root.Position
	local flat = Vector3.new(offset.X, 0, offset.Z)
	local dist = flat.Magnitude
	if dist > 0.1 then
		bot.facing.CFrame = CFrame.lookAt(Vector3.zero, flat.Unit)
	end
	local busy = f.current ~= nil and t < f.current.start + f.current.stats.duration
	if dist > 4.2 then
		humanoid:Move(flat.Unit)
	elseif dist < 2.6 then
		humanoid:Move(-flat.Unit * 0.6)
	else
		-- circle a little
		humanoid:Move(flat.Unit:Cross(Vector3.yAxis) * (if math.sin(t * 0.7) > 0 then 0.5 else -0.5))
	end
	-- defend when the target is mid-swing
	local tc = target.current
	local wantGuard = tc ~= nil and t < tc.start + tc.stats.duration and dist < 7 and math.random() < 0.35
	if wantGuard ~= f.guarding and not busy then
		f.guarding = wantGuard
		f.model:SetAttribute("Guarding", wantGuard)
	end
	if not busy and not f.guarding and dist < 5.5 then
		local aggression = if bot.kind == "Spar" then 0.35 else 0.55
		if math.random() < aggression then
			if f.styleId == "Grappler" and math.random() < 0.15 then
				CombatService.TryGrab(f, target)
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

local function step(dt: number)
	local t = os.clock()
	for _, bot in bots do
		local f = bot.fighter
		if not bot.model.Parent or not f.model.Parent then
			continue
		end
		if not f.root.Parent or f.root.Position.Y < -150 then
			bot.model:Destroy()
			continue
		end
		-- knockdowns: limp (CombatService slackens the muscles), then the poser's get-up; bots stop acting
		local state = bot.poser
		local change = FighterPoser.SyncDown(state, f.model, Workspace:GetServerTimeNow())
		if change == "limp" then
			bot.facing.Enabled = false
		elseif change == "released" then
			-- the server stood the root up over the pelvis (CombatService): hold that heading
			bot.driver:Seed(if state.getUp then FighterPoser.LyingRoot(state.body, state.getUpFace) else nil)
			local look = f.root.CFrame.LookVector
			bot.facing.CFrame = CFrame.lookAt(Vector3.zero, Vector3.new(look.X, 0, look.Z))
			bot.facing.Enabled = true
		end
		if f.downed ~= bot.ragdolled then
			bot.ragdolled = f.downed
			f.humanoid.WalkSpeed = if f.downed or bot.kind == "Dummy" then 0 else (Styles.ById[f.styleId] or Styles.ById[Styles.Default]).stats.walkSpeed
		end
		if f.downed then
			if not state.limp then
				local pose, _, _, body = FighterPoser.Compute(state, dt)
				bot.driver:SetStrength(2)
				bot.driver:SetPose(pose, body)
			end
			continue
		end
		if bot.kind == "Dummy" and (f.root.Position - bot.home.Position).Magnitude > 6 then
			bot.model:PivotTo(bot.home)
			CombatService.Teleported(f)
		end
		-- pose
		local cur = f.current
		state.style = Styles.ById[f.styleId] or state.style
		state.guarding = f.guarding
		state.speed = Vector3.new(f.root.AssemblyLinearVelocity.X, 0, f.root.AssemblyLinearVelocity.Z).Magnitude
		if cur and t - cur.start <= cur.stats.duration then
			state.move = cur.move
			state.moveTime = t - cur.start
			local first = MoveRunner.FirstActive(cur.move) or 0
			if cur.move.lunge and bot.lungedFor ~= cur and state.moveTime >= first then
				bot.lungedFor = cur
				local look = f.root.CFrame.LookVector
				Impulse.Apply(f.root, Vector3.new(look.X, 0, look.Z).Unit * cur.move.lunge, 0.22)
			end
		else
			state.move = nil
		end
		local pose, strength, live, body = FighterPoser.Compute(state, dt)
		local stamina = if f.stamina < Config.LowStaminaThreshold then 0.65 else 1
		-- just hit: the muscles go soft for a moment, so the struck limb flops before it recovers
		local since = t - f.lastHit
		if since >= 0 and since < Config.HitLooseTime then
			stamina *= Config.HitLooseFactor + (1 - Config.HitLooseFactor) * (since / Config.HitLooseTime)
		end
		bot.driver:SetStrength(strength * stamina * (Styles.ById[f.styleId].stats.jointStrength))
		bot.driver:SetPose(pose, body)
		if state.move then
			detectHits(bot, live)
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
		local b = spawnBot("Arena", spawns[math.random(1, #spawns)], Styles.List[math.random(1, #Styles.List)].id, folder)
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

function BotService.Start(dummySpots: { CFrame }, sparSpot: CFrame)
	folder = Instance.new("Folder")
	folder.Name = "Bots"
	folder.Parent = Workspace
	local training = Instance.new("Folder")
	training.Name = "TrainingBots"
	training.Parent = Workspace
	local busy = false
	local function keepTraining()
		if busy then
			return
		end
		busy = true
		local alive = {}
		for _, b in bots do
			if b.kind ~= "Arena" then
				alive[b.home] = true
			end
		end
		for _, spot in dummySpots do
			if not alive[spot] then
				spawnBot("Dummy", spot, "Brawler", training)
			end
		end
		if not alive[sparSpot] then
			spawnBot("Spar", sparSpot, "Boxer", training)
		end
		busy = false
	end
	keepTraining()
	RunService.PreSimulation:Connect(step)
	task.spawn(function()
		while true do
			task.wait(5)
			keepTraining()
		end
	end)
end

return BotService

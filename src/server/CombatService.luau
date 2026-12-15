--!strict
-- Server authority for fighting: move starts, hit claims, consciousness, stamina, grabs,
-- knockdowns (knockouts, and bodies that physically fall over) and get-ups, fall damage and the
-- physics sanity checks. Clients simulate their own fighters; nothing they send changes
-- consciousness or score without passing the checks in this file.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Balance = require(Shared.Balance)
local Body = require(Shared.Body)
local Builds = require(Shared.Builds)
local Config = require(Shared.Config)
local HitMath = require(Shared.HitMath)
local Impact = require(Shared.Impact)
local Injury = require(Shared.Injury)
local Cosmetics = require(Shared.Cosmetics)
local FighterPoser = require(Shared.FighterPoser)
local MoveMath = require(Shared.MoveMath)
local MovePool = require(Shared.MovePool)
local MoveRunner = require(Shared.MoveRunner)
local Grip = require(Shared.Grip)
local Ragdoll = require(Shared.Ragdoll)
local Remotes = require(Shared.Remotes)
local Rig = require(Shared.Rig)
local Styles = require(Shared.Styles)
local Tuning = require(Shared.Tuning)
local Types = require(Shared.Types)

local Analytics = require(script.Parent.Analytics)
local MoveService = require(script.Parent.MoveService)
local ProfileService = require(script.Parent.ProfileService)
local RateLimiter = require(script.Parent.RateLimiter)

type Move = Types.Move

local CombatService = {}

-- A mouse-held hand: where it aims (UpperTorso space) and per-victim hit cooldowns.
export type Hold = { aim: Vector3, swing: Vector2?, hits: { [Model]: number } } -- aim = fist target, root space; swing = mouse motion (-1..1)

export type MoveInfo = { name: string, code: string?, presetId: string?, author: number }

-- One hand's hold: which of the held body's parts, where on it (in its space), and where the
-- holder's fist stays (in the holder's root space).
-- (`apart`: a folder of NoCollisionConstraints: the holding arm and the held body don't collide)
type GripHand = { part: BasePart, point: Vector3, anchor: Vector3, slip: number, apart: Instance? }
type Grab = {
	target: any, -- Fighter
	hands: { [string]: GripHand },
	holding: ObjectValue, -- on our model (shared/Grip.luau reads these)
	heldBy: ObjectValue, -- on theirs
}

export type Fighter = {
	model: Model,
	humanoid: Humanoid,
	root: BasePart,
	player: Player?,
	isBot: boolean,
	isDummy: boolean,
	styleId: string,
	consciousness: number,
	health: number, -- only goes down until the fighter respawns
	maxHealth: number, -- Config.MaxHealth x the build's toughness
	fx: Builds.Effects, -- what the fighter's rolled build does (shared/Builds)
	loadout: { string }?, -- bots: the pool moves on their Slot1..4
	lifePoints: number, -- points this life (shared/Points; RoundService awards them)
	lifeSpins: number, -- Move spins its killstreak won this life
	streak: number, -- fighters it put out (out cold or dead) this life (shared/Points)
	streakCounted: boolean, -- this life's end already counted toward someone's streak
	lastHitPart: string?, -- the part the latest hit landed on (a headshot finishes on the head)
	out: string?, -- "KO" (knocked out) or "Dead": no getting up, a respawn instead
	outStart: number,
	respawnAt: number,
	respawning: boolean,
	stamina: number,
	lastHit: number,
	bigHitAt: number, -- when it last took a hit of Config.KnockoutHit or more (floored soon after = out cold)
	lastStaminaUse: number,
	downed: boolean,
	-- lifted off its feet in someone's hands: limp (downed, as far as the body goes) but not
	-- knocked down. Hits and slams land on it as on a standing fighter, so slamming it knocks it
	-- down for real (see hang)
	hanging: boolean,
	downStart: number,
	downUntil: number,
	canGetUp: boolean, -- the get-up time has passed (players then hold a direction to stand)
	wantsUp: boolean, -- the player is holding a direction
	gettingUp: boolean, -- the get-up animation is playing (no longer limp)
	getUpAuto: boolean, -- started by the server (idle too long): letting go doesn't drop you
	getUpStart: number,
	running: boolean,
	getUpPool: number,
	invulnUntil: number,
	cooldowns: { [string]: number },
	current: { binding: string, move: Move, stats: MoveMath.Stats, start: number, hits: { [Model]: boolean } }?,
	grab: Grab?, -- whom we hold, and with which hands
	grabHands: number, -- hands that hold (published as the GrabHands attribute)
	grabbedBy: any?,
	releasedAt: number, -- when it last let go of someone it held...
	releasedTarget: any?, -- ...and whom
	grabCooldownUntil: number,
	breakPresses: number,
	jumpCooldownUntil: number,
	jumpAirUntil: number, -- a jump's expected landing plus its grace (moves started before then are jump kicks)
	jumpAt: number, -- when it last left the floor of its own accord (a jump or a leaping move)
	jumpFromY: number, -- where its HumanoidRootPart was then: a fall from its own jump counts from there
	allowFastUntil: number,
	inTraining: boolean,
	peakY: number,
	fallHurtAt: number, -- when fall damage last landed (a floor slam the same moment doesn't count twice)
	lastPos: Vector3,
	lastPosTime: number,
	strikes: { number },
	ownershipRevokedUntil: number,
	holds: { [string]: Hold }, -- mouse-held hands
	impactHits: { [Model]: number }, -- body impacts (shared/Impact): no more on that fighter until then
	lastAttacker: { fighter: any, info: MoveInfo, time: number }?,
	sentConsciousness: number,
	sentStamina: number,
	injury: Injury.State, -- how hurt each part of the body is (shared/Injury.luau)
	sentInjury: { [string]: number },
	airTime: number?,
	standHeight: number, -- pelvis height standing straight (Rig.Measure)
	fallTime: number, -- how long the body has been tipped over / slumped
	liftTime: number, -- held: how long it has been lifted off its feet
	fallGrace: number, -- falls before this don't count (just spawned, just stood up)
}

local fighters: { [Model]: Fighter } = {}
local byPlayer: { [Player]: Fighter } = {}
local statsCache: { [Move]: MoveMath.Stats } = setmetatable({}, { __mode = "k" }) :: any
local knockdownCallbacks: { (Fighter?, Fighter, MoveInfo?) -> () } = {}
local downCallbacks: { (Fighter?, Fighter, string, string?) -> () } = {}

local EffectRemote: RemoteEvent
local KnockbackRemote: RemoteEvent
local MoveStartRemote: RemoteEvent
local HitConfirmRemote: RemoteEvent
local KillFeedRemote: RemoteEvent
local LifeOverRemote: RemoteEvent

local function now(): number
	return os.clock()
end

-- Tells every machine which move a fighter is doing (the simulating machine drives the muscles
-- with it; the others set the pelvis). Moves go by id: "p:" class and pool moves, "t:" taunts.
local function publishMove(f: Fighter, move: Move?, start: number?)
	if not move or not start then
		f.model:SetAttribute("KD_MoveT", 0)
		return
	end
	local key = if Cosmetics.Taunts[move.id] == move then "t:" .. move.id else "p:" .. move.id
	if f.model:GetAttribute("KD_Move") ~= key then
		f.model:SetAttribute("KD_Move", key)
	end
	f.model:SetAttribute("KD_MoveT", workspace:GetServerTimeNow() - (now() - start))
end

local posePlayers: (number) -> ()

local function statsFor(move: Move): MoveMath.Stats
	local s = statsCache[move]
	if not s then
		s = MoveMath.Analyze(move)
		statsCache[move] = s
	end
	return s
end

local function styleOf(f: Fighter): Types.Style
	return Styles.ById[f.styleId] or Styles.ById[Styles.Default]
end

local function upgrade(f: Fighter, name: string): number
	if not f.player then
		return 0
	end
	local d = ProfileService.Get(f.player)
	return d and d.upgrades[name] or 0
end

local function hitColor(f: Fighter): Color3
	if f.player then
		local d = ProfileService.Get(f.player)
		local id = d and d.cosmetics.equipped.HitFx
		local item = id and Cosmetics.ById[id]
		if item then
			return item.color
		end
	end
	return Cosmetics.ById["HitFx.Spark"].color
end

local function setAttr(f: Fighter, name: string, value: any)
	if f.model:GetAttribute(name) ~= value then
		f.model:SetAttribute(name, value)
	end
end

local function syncAttributes(f: Fighter, force: boolean?)
	if force or math.abs(f.consciousness - f.sentConsciousness) >= 0.5 then
		f.sentConsciousness = f.consciousness
		setAttr(f, "Consciousness", math.floor(f.consciousness * 10 + 0.5) / 10)
	end
	-- (health is never published: it stays in the background, here)
	for region, level in f.injury do
		if force or math.abs(level - (f.sentInjury[region] or -1)) >= 0.02 then
			f.sentInjury[region] = level
			setAttr(f, Injury.Attribute(region), math.floor(level * 100 + 0.5) / 100)
		end
	end
	if force or math.abs(f.stamina - f.sentStamina) >= 0.5 then
		f.sentStamina = f.stamina
		setAttr(f, "Stamina", math.floor(f.stamina * 10 + 0.5) / 10)
	end
end

local function moveInfo(move: Move): MoveInfo
	local preset = MovePool.Find(move.id)
	return {
		name = move.name,
		code = move.code,
		presetId = if preset == move then move.id else nil,
		author = move.author,
	}
end

-- Ownership helpers ---------------------------------------------------------------------

local function setOwner(model: Model, owner: Player?)
	for _, d in model:GetDescendants() do
		if d:IsA("BasePart") and not d.Anchored then
			pcall(function()
				d:SetNetworkOwner(owner)
			end)
		end
	end
end
CombatService.SetOwner = setOwner

local function homeOwner(f: Fighter): Player?
	if f.player and now() >= f.ownershipRevokedUntil then
		return f.player
	end
	return nil
end

-- Who simulates a body: its own player's client (homeOwner), or here. A body someone holds goes
-- to whoever simulates the holder for the whole grab: body and fist are simulated together, so
-- the hold is a joint on one machine with no network lag in it (shared/Grip.luau), and that
-- machine drives the held body from what the server publishes (shared/Puppet.luau).
local function simOwner(f: Fighter): Player?
	local by = f.grabbedBy
	if by and by.model.Parent then
		return homeOwner(by)
	end
	return homeOwner(f)
end

-- Hands a body to whoever should simulate it now, and tells the clients when that isn't its own
-- machine (HeldSim = the holder's UserId: its client drives the body and joins it to its fists;
-- 0 = the server has a player's body: held by a bot, or its ownership revoked).
local function placeBody(f: Fighter)
	local owner = simOwner(f)
	setOwner(f.model, owner)
	local away = owner ~= f.player
	setAttr(f, Grip.SimName, if away then (if owner then owner.UserId else 0) else nil)
end

-- Registry --------------------------------------------------------------------------------

function CombatService.Register(model: Model, opts: { player: Player?, styleId: string?, bot: boolean?, dummy: boolean? }): Fighter?
	local humanoid = model:FindFirstChildOfClass("Humanoid")
	local root = model:FindFirstChild("HumanoidRootPart")
	if not humanoid or not root or not root:IsA("BasePart") then
		return nil
	end
	local t = now()
	local f: Fighter = {
		model = model,
		humanoid = humanoid,
		root = root,
		player = opts.player,
		isBot = opts.bot == true,
		isDummy = opts.dummy == true,
		styleId = opts.styleId or Styles.Default,
		consciousness = Config.MaxConsciousness,
		health = Config.MaxHealth,
		maxHealth = Config.MaxHealth,
		fx = Builds.Effects(Builds.Plain()),
		loadout = nil,
		lifePoints = 0,
		lifeSpins = 0,
		streak = 0,
		streakCounted = false,
		lastHitPart = nil,
		out = nil,
		outStart = 0,
		respawnAt = 0,
		respawning = false,
		stamina = Config.MaxStamina,
		lastHit = -math.huge,
		bigHitAt = -math.huge,
		lastStaminaUse = -math.huge,
		downed = false,
		hanging = false,
		downStart = 0,
		downUntil = 0,
		canGetUp = false,
		wantsUp = false,
		gettingUp = false,
		getUpAuto = false,
		getUpStart = 0,
		running = false,
		getUpPool = Config.GetUpConsciousness,
		invulnUntil = t + 1.5,
		cooldowns = {},
		current = nil,
		grab = nil,
		grabHands = 0,
		grabbedBy = nil,
		grabCooldownUntil = 0,
		breakPresses = 0,
		jumpCooldownUntil = 0,
		jumpAirUntil = 0,
		releasedAt = -math.huge,
		releasedTarget = nil,
		jumpAt = -math.huge,
		jumpFromY = 0,
		allowFastUntil = t + 2,
		inTraining = false,
		peakY = root.Position.Y,
		fallHurtAt = -math.huge,
		lastPos = root.Position,
		lastPosTime = t,
		strikes = {},
		ownershipRevokedUntil = 0,
		holds = {},
		impactHits = {},
		lastAttacker = nil,
		sentConsciousness = -1,
		sentStamina = -1,
		injury = Injury.New(),
		sentInjury = {},
		standHeight = Rig.Measure(model).standHeight,
		fallTime = 0,
		liftTime = 0,
		fallGrace = t + 2,
	}
	fighters[model] = f
	if opts.player then
		byPlayer[opts.player] = f
	end
	model:SetAttribute("KD_Fighter", true)
	model:AddTag("KD_Fighter")
	model:SetAttribute("Style", f.styleId)
	model:SetAttribute("Downed", false)
	model:SetAttribute("Out", nil)
	model:SetAttribute("RespawnAt", nil)
	model:SetAttribute("GetUpT", 0)
	model:SetAttribute("Grabbed", false)
	model:SetAttribute("Bot", f.isBot)
	syncAttributes(f, true)
	model.Destroying:Connect(function()
		CombatService.Unregister(model)
	end)
	return f
end

function CombatService.Unregister(model: Model)
	local f = fighters[model]
	if not f then
		return
	end
	if f.grab then
		CombatService.ReleaseGrab(f, false)
	end
	if f.grabbedBy then
		CombatService.ReleaseGrab(f.grabbedBy, false)
	end
	fighters[model] = nil
	if f.player and byPlayer[f.player] == f then
		byPlayer[f.player] = nil
	end
end

function CombatService.Get(model: Model?): Fighter?
	return model and fighters[model] or nil
end

function CombatService.ForPlayer(player: Player): Fighter?
	return byPlayer[player]
end

function CombatService.All(): { [Model]: Fighter }
	return fighters
end

function CombatService.OnKnockdown(fn: (Fighter?, Fighter, MoveInfo?) -> ())
	table.insert(knockdownCallbacks, fn)
end

-- Someone was downed with the credit to `attacker` (nil: nobody): `kind` "KnockOut" (knocked
-- down or out cold) or "Kill" (dead, standing or on the floor); `part` the finishing hit's part.
function CombatService.OnDown(fn: (Fighter?, Fighter, string, string?) -> ())
	table.insert(downCallbacks, fn)
end

local function fireDown(attacker: Fighter?, victim: Fighter, kind: string)
	for _, cb in downCallbacks do
		task.spawn(cb, attacker, victim, kind, victim.lastHitPart)
	end
end

-- The fighter's rolled build (shared/Builds): damage, knockback and health here; walking speed,
-- muscle strength and the step behind strikes on the machine that simulates the body (from the
-- KD_Speed / KD_Muscle / KD_Step attributes).
function CombatService.SetBuild(f: Fighter, build: Builds.Build)
	local fx = Builds.Effects(build)
	f.fx = fx
	local max = Config.MaxHealth * fx.health
	if max > 0 and f.maxHealth > 0 and not f.out then
		f.health = math.clamp(f.health * max / f.maxHealth, 0, max) -- (the same share of it)
	end
	f.maxHealth = max
	setAttr(f, "KD_Speed", fx.speed)
	setAttr(f, "KD_Muscle", fx.muscle)
	setAttr(f, "KD_Step", fx.step)
end

function CombatService.SetStyle(f: Fighter, styleId: string)
	if Styles.ById[styleId] then
		f.styleId = styleId
		f.model:SetAttribute("Style", styleId)
		f.humanoid.WalkSpeed = Styles.ById[styleId].stats.walkSpeed
	end
end

-- Server moved the fighter (spawn, round start): don't flag it as a teleport exploit.
function CombatService.Teleported(f: Fighter)
	f.allowFastUntil = now() + 1.5
	f.fallGrace = math.max(f.fallGrace, now() + 1.5)
	f.lastPos = f.root.Position
	f.lastPosTime = now()
	f.peakY = f.root.Position.Y
end

function CombatService.Reset(f: Fighter)
	if f.grab then
		CombatService.ReleaseGrab(f, false)
	end
	if f.grabbedBy then
		CombatService.ReleaseGrab(f.grabbedBy, false)
	end
	f.consciousness = Config.MaxConsciousness
	f.health = f.maxHealth
	f.injury = Injury.New()
	f.impactHits = {}
	f.out = nil
	f.respawning = false
	setAttr(f, "Out", nil)
	setAttr(f, "RespawnAt", nil)
	setAttr(f, "Respawning", nil)
	f.stamina = Config.MaxStamina
	f.cooldowns = {}
	f.current = nil
	publishMove(f, nil)
	f.hanging = false
	setAttr(f, "Hanging", nil)
	if f.downed then
		f.downed = false
		f.gettingUp = false
		setAttr(f, "Downed", false)
		setAttr(f, "GetUpT", 0)
		setAttr(f, "CanGetUp", false)
	end
	f.bigHitAt = -math.huge
	setAttr(f, "KnockedOut", false)
	if Ragdoll.IsLimp(f.model) then
		Ragdoll.Release(f.model, true) -- (the balance lifts it from where it lies)
	end
	f.fallTime = 0
	f.fallGrace = now() + 2.5
	f.invulnUntil = now() + 1.5
	syncAttributes(f, true)
end

-- Moves -----------------------------------------------------------------------------------

function CombatService.ResolveMove(f: Fighter, binding: string): Move?
	local player = f.player
	if player then
		local d = ProfileService.Get(player)
		if not d then
			return nil
		end
		if binding == "Taunt" then
			local id = d.cosmetics.equipped.Taunt
			if id and d.cosmetics.owned[id] then
				return Cosmetics.Taunts[id]
			end
			return nil
		end
		local slot = string.match(binding, "^Slot(%d)$")
		if slot then
			-- the hotbar holds the moves the player won from spins (empty slot: nothing)
			return MoveService.Equipped(player, tonumber(slot) :: number)
		end
	else
		local slot = string.match(binding, "^Slot(%d)$")
		local loadout = f.loadout
		if slot and loadout then
			local id = loadout[tonumber(slot) :: number]
			return id and MovePool.ById[id] or nil
		end
	end
	local style = styleOf(f)
	local id = style.bindings[binding]
	return id and style.moves[id] or nil
end

-- Holding someone when you jump, they leave the floor with you: their fall counts from there too, so
-- a hop across flat ground with a body in your arms doesn't hurt it (jumping off a roof still does).
local function carryJump(f: Fighter, t: number)
	local held = f.grab and f.grab.target
	if held and held.root and held.root.Parent then
		held.jumpAt = t
		held.jumpFromY = held.root.Position.Y
	end
end

-- Returns ok, reason. Shared by player remotes and bots.
function CombatService.StartMove(f: Fighter, binding: string, latency: number?): (boolean, string?)
	local t = now()
	if f.downed then
		return false, "Down"
	end
	if f.grab then
		return false, "Grabbing" -- (attacking while you hold someone throws them instead)
	end
	local move = CombatService.ResolveMove(f, binding)
	if not move then
		return false, "No move in that slot"
	end
	local stats = statsFor(move)
	local cur = f.current
	if cur and t < cur.start + cur.stats.duration * 0.8 - 0.12 then
		return false, "Busy"
	end
	if t < (f.cooldowns[move.id] or 0) - 0.12 then
		return false, "Cooldown"
	end
	if f.stamina < stats.staminaCost * 0.5 then
		return false, "Out of stamina"
	end
	f.stamina = math.max(0, f.stamina - stats.staminaCost)
	f.lastStaminaUse = t
	local start = t - math.clamp(latency or 0, 0, 0.2)
	f.current = { binding = binding, move = move, stats = stats, start = start, hits = {} }
	f.cooldowns[move.id] = start + stats.duration + move.cooldown
	publishMove(f, move, start)
	if move.lunge and move.lunge ~= 0 then
		f.allowFastUntil = t + stats.duration + (move.dashTime or 0.22) + 0.5
	end
	if move.hop and move.hop > 0 then
		-- a leaping move: it leaves the floor (and may come down mid-move), so like a jump it gets
		-- time to land before a tipped body counts as fallen
		local air = 2 * move.hop / math.max(1, Workspace.Gravity)
		f.allowFastUntil = math.max(f.allowFastUntil, t + stats.duration + air + 0.5)
		f.jumpAirUntil = math.max(f.jumpAirUntil, t + stats.duration + air + Config.JumpLandGrace)
		if t >= f.jumpAirUntil - stats.duration - air - Config.JumpLandGrace - 0.05 then
			f.jumpAt = t
			f.jumpFromY = f.root.Position.Y
			carryJump(f, t)
		end
	end
	if t < f.jumpAirUntil then
		-- a jump kick (or punch): it throws the body forward and may come down mid-move, so it
		-- counts as coming down from the jump until the move is over
		f.allowFastUntil = math.max(f.allowFastUntil, t + stats.duration + 0.5)
		f.jumpAirUntil = math.max(f.jumpAirUntil, t + stats.duration + 0.3)
	end
	syncAttributes(f)
	return true, nil
end

-- Damage ----------------------------------------------------------------------------------


-- Knockback goes to whoever simulates the body: the player's client, or here for bots (and
-- players whose body the server holds). The whole body is shoved (it has to step or brake, or
-- it falls over), the struck part snaps away from the hit and the muscles pull it back; a
-- knockdown flings the whole limp body.
local knockbackCallbacks: { (Fighter, Vector3) -> () } = {}

-- Runs fn(fighter, velocity) whenever a body is about to be knocked back or flung (before it
-- moves: SlamService smashes a pane of glass it will go through).
function CombatService.OnKnockback(fn: (Fighter, Vector3) -> ())
	table.insert(knockbackCallbacks, fn)
end

local function knockback(f: Fighter, velocity: Vector3, loosen: number, partName: string?)
	for _, fn in knockbackCallbacks do
		local ok, err = pcall(fn :: any, f, velocity)
		if not ok then
			warn("knockback callback failed: " .. tostring(err))
		end
	end
	-- the speed check waits until the body could have slid to a stop (big hits throw you far)
	f.allowFastUntil = math.max(f.allowFastUntil, now() + 1 + velocity.Magnitude / 80)
	local owner = simOwner(f)
	if f.player and owner == f.player then
		KnockbackRemote:FireClient(f.player, velocity, loosen, partName)
	elseif owner then
		-- a body a player holds is simulated by that player's client
		KnockbackRemote:FireClient(owner, velocity, loosen, partName, f.model)
	elseif f.downed and not f.gettingUp then
		if loosen > 0 or not partName then
			Ragdoll.Fling(f.model, velocity)
		end
		if partName then
			Ragdoll.HitReact(f.model, partName, velocity * Config.HitReact)
		end
	else
		Balance.Push(f.model, velocity)
		if partName then
			Ragdoll.HitReact(f.model, partName, velocity * Config.HitReact)
		end
	end
end

-- Sends a body flying at `velocity` (on whichever machine simulates it): a limp body is flung
-- whole, one on its feet is shoved (it steps, or falls over).
function CombatService.Fling(f: Fighter, velocity: Vector3)
	knockback(f, velocity, 1, nil)
end

-- How much of a hit's damage comes off consciousness: head hits most, limbs least. Hits with no
-- part (throws, falls) count in full.
local function consciousnessHit(partName: string?): number
	if not partName then
		return 1
	elseif partName == "Head" then
		return Config.HeadConsciousness
	elseif partName == "UpperTorso" or partName == "LowerTorso" or partName == "HumanoidRootPart" then
		return Config.TorsoConsciousness
	end
	return Config.LimbConsciousness
end

-- Knockdowns and get-ups (Half Punch style) ----------------------------------------------
-- Knocked down (knocked out, or fallen over for real): the muscles go slack and the balance
-- lets go, so the body falls limp (it is a physics body all the time, Ragdoll.luau). Once the
-- style's down time has passed the player holds a direction: the muscles tighten and the balance
-- pushes the body up off the floor over Config.GetUpDuration. Let go, or get hit, and it drops
-- limp again. The server sets the muscle tone itself, so a body goes limp even if its client is
-- slow to notice.

local function serverSimulates(f: Fighter): boolean
	return simOwner(f) == nil
end
CombatService.ServerSimulates = serverSimulates

local function goLimp(f: Fighter)
	f.gettingUp = false
	Ragdoll.Engage(f.model, true)
	-- (each limb is its own assembly: keep them all with the fighter's simulator)
	task.delay(0.05, function()
		if f.model.Parent and f.downed then
			placeBody(f)
		end
	end)
end

local function startGetUp(f: Fighter, auto: boolean)
	local t = now()
	local face = Ragdoll.Face(f.model)
	f.gettingUp = true
	f.getUpAuto = auto
	f.getUpStart = t
	f.allowFastUntil = t + Config.GetUpDuration + 1
	-- the muscles tighten; whoever simulates the body lifts it (Balance, from GetUpT)
	Ragdoll.Release(f.model, true)
	setAttr(f, "GetUpFace", face)
	setAttr(f, "GetUpT", Workspace:GetServerTimeNow())
	task.delay(0.05, function()
		if f.model.Parent then
			placeBody(f)
		end
	end)
end

local function cancelGetUp(f: Fighter)
	-- back to "DOWN": limp for a moment before another try
	f.canGetUp = false
	f.downUntil = math.max(f.downUntil, now() + Config.GetUpRetryDelay)
	setAttr(f, "CanGetUp", false)
	setAttr(f, "GetUpT", 0)
	goLimp(f)
end

local function standUp(f: Fighter)
	local t = now()
	f.downed = false
	f.hanging = false
	setAttr(f, "Hanging", nil)
	f.canGetUp = false
	f.wantsUp = false
	f.gettingUp = false
	f.consciousness = math.max(f.consciousness, f.getUpPool)
	f.bigHitAt = -math.huge
	setAttr(f, "KnockedOut", false) -- (the client's vignette lifts: you've come to)
	f.invulnUntil = t + Config.GetUpInvulnerability
	f.allowFastUntil = t + 1
	f.fallTime = 0
	f.fallGrace = t + Config.Balance.Grace + 0.4
	-- (Downed first: a fighter that is Downed with no GetUpT reads as limp)
	setAttr(f, "Downed", false)
	setAttr(f, "GetUpT", 0)
	setAttr(f, "CanGetUp", false)
	syncAttributes(f, true)
end

-- Knocked out and dead ------------------------------------------------------------------
-- Out cold (consciousness gone, or a big hit that floored you) or dead (no health left), a
-- fighter doesn't get up: it lies limp until it respawns, Config.RespawnTime later or as soon as
-- its player presses G. "Dead" outranks "KO" (beat a knocked-out body and it dies), but the
-- respawn clock doesn't restart.

-- Who brings an out fighter back: CharacterService gives a player a fresh body at a spawn;
-- BotService puts a bot back where it belongs. Without one, the fighter comes to where it lies.
CombatService.RespawnPlayer = nil :: ((Player) -> ())?
CombatService.RespawnBot = nil :: ((Fighter) -> ())?

local function goOut(f: Fighter, kind: string)
	local t = now()
	if not f.out then
		f.outStart = t
		f.respawnAt = t + Config.RespawnTime
		setAttr(f, "RespawnAt", Workspace:GetServerTimeNow() + Config.RespawnTime)
		-- the life is over: tell the player what it earned (points start again at the respawn)
		if f.player and not f.inTraining then
			LifeOverRemote:FireClient(f.player, { points = f.lifePoints, spins = f.lifeSpins, streak = f.streak })
		end
	end
	if f.out ~= "Dead" then
		f.out = kind
	end
	if f.gettingUp then
		setAttr(f, "GetUpT", 0)
		goLimp(f) -- (out cold halfway up: drops limp where it is)
	end
	f.consciousness = 0
	f.canGetUp = false
	f.wantsUp = false
	setAttr(f, "CanGetUp", false)
	setAttr(f, "KnockedOut", true) -- (the client darkens the screen)
	setAttr(f, "Out", f.out)
	syncAttributes(f, true)
end

local function respawn(f: Fighter)
	if f.respawning or not f.model.Parent then
		return
	end
	f.respawning = true
	setAttr(f, "Respawning", true) -- (its player's screen goes black first)
	task.delay(Config.RespawnFade, function()
		if not f.model.Parent or fighters[f.model] ~= f then
			return
		end
		local player = f.player
		if player then
			if CombatService.RespawnPlayer then
				(CombatService.RespawnPlayer :: (Player) -> ())(player)
				if fighters[f.model] ~= f or not f.model.Parent then
					return -- a fresh body took over
				end
			end
		elseif CombatService.RespawnBot then
			(CombatService.RespawnBot :: (Fighter) -> ())(f)
		end
		if f.model.Parent and f.out then
			CombatService.Reset(f) -- (nothing else did it: come to where it lies)
			f.lifePoints = 0 -- (a new life all the same)
			f.lifeSpins = 0
			f.streak = 0
			f.streakCounted = false
		end
	end)
end

-- The body goes down limp (knocked down, or lifted off its feet: see hang).
local function slacken(victim: Fighter, t: number)
	victim.downed = true
	victim.downStart = t
	local getUp = styleOf(victim).stats.getUpTime - 0.15 * upgrade(victim, "QuickUp")
	victim.downUntil = t + math.max(0.8, getUp)
	victim.canGetUp = false
	victim.wantsUp = false
	victim.gettingUp = false
	victim.running = false
	setAttr(victim, "CanGetUp", false)
	setAttr(victim, "GetUpT", 0)
	victim.getUpPool = Config.GetUpConsciousness
	victim.fallTime = 0
	victim.current = nil
	victim.holds = {}
	victim.model:SetAttribute("KD_AimLeft", nil)
	victim.model:SetAttribute("KD_AimRight", nil)
	publishMove(victim, nil)
	setAttr(victim, "Downed", true)
	if victim.grab then
		CombatService.ReleaseGrab(victim, false) -- (a body that's down lets go; one that's held stays held)
	end
	goLimp(victim)
end

-- Held up off its feet (or pulled over), a body hangs limp in its holder's hands, but it hasn't
-- been knocked down: no knockdown in the kill feed, nobody scores, and whatever then hits it (a
-- slam into the floor or a wall, a throw, a punch) lands as on a standing fighter: it knocks it
-- down for real (out cold, if it's big enough), with the full fling. Let go of, it lies limp and
-- gets up as if it had been knocked down, still hanging (and as easy to hurt) until it's up.
-- (A slammer that topples onto the body it slammed goes down the same way: see fallOver.)
local function hang(f: Fighter, t: number)
	f.fallTime = 0
	f.hanging = true
	setAttr(f, "Hanging", true)
	slacken(f, t)
	syncAttributes(f, true)
end

-- `knockout`: out cold. Knocked out, the fighter doesn't get up again; it respawns.
function CombatService.Knockdown(victim: Fighter, attacker: Fighter?, info: MoveInfo?, knockout: boolean?)
	if victim.downed and not victim.hanging then
		if knockout and not victim.out then
			goOut(victim, "KO")
		end
		return
	end
	local t = now()
	-- (a body hanging in someone's hands is limp already: now it's knocked down for real)
	victim.hanging = false
	setAttr(victim, "Hanging", nil)
	setAttr(victim, "KnockedOut", knockout == true)
	slacken(victim, t)
	if knockout then
		goOut(victim, if victim.health <= 0 then "Dead" else "KO") -- (a killing blow: dead)
	end
	syncAttributes(victim, true)
	EffectRemote:FireAllClients("Knockdown", victim.root.Position, 0, nil)
	local entry = {
		attacker = if attacker then (if attacker.player then attacker.player.DisplayName else attacker.model.Name) else nil,
		victim = if victim.player then victim.player.DisplayName else victim.model.Name,
		move = info and info.name or (if attacker then "Hit" else "Fall"),
		code = info and info.code,
		presetId = info and info.presetId,
		attackerUserId = attacker and attacker.player and attacker.player.UserId,
		out = victim.out, -- "KO" / "Dead" / nil (just knocked down)
	}
	KillFeedRemote:FireAllClients(entry)
	for _, cb in knockdownCallbacks do
		task.spawn(cb, attacker, victim, info)
	end
	fireDown(attacker, victim, if victim.out == "Dead" then "Kill" else "KnockOut")
end

-- Kill feed line for a fighter going out on the floor ("KO" / "Dead").
local function feedOut(victim: Fighter, attacker: Fighter?, info: MoveInfo?, out: string)
	KillFeedRemote:FireAllClients({
		attacker = if attacker then (if attacker.player then attacker.player.DisplayName else attacker.model.Name) else nil,
		victim = if victim.player then victim.player.DisplayName else victim.model.Name,
		move = info and info.name or (if attacker then "Hit" else "Fall"),
		code = info and info.code,
		presetId = info and info.presetId,
		attackerUserId = attacker and attacker.player and attacker.player.UserId,
		out = out,
	})
end

-- Every hit comes off the fighter's health (never shown: its overall state in the background)
-- and hurts the part it lands on (shared/Injury.luau). A killing blow, one that takes the last
-- of the health, kills the fighter wherever it lands (an arm or a leg as much as the head) and
-- whatever the fighter is doing: standing, in the air, held, down, knocked out or getting up.
-- The body drops limp on the spot.
function CombatService.ApplyDamage(victim: Fighter, damage: number, attacker: Fighter?, info: MoveInfo?, push: Vector3?, partName: string?, daze: number?)
	local t = now()
	if victim.isDummy then
		victim.lastHit = t
	end
	Injury.Add(victim.injury, partName, damage)
	victim.health = math.max(0, victim.health - damage)
	victim.lastHitPart = partName
	if attacker and attacker.player and attacker ~= victim and not victim.isDummy and not attacker.inTraining then
		Analytics.Step(attacker.player, "Fight", "Landed a hit")
	end
	if push then
		push *= victim.fx.knockTaken -- (a heavy build is knocked back less)
	end
	if victim.downed and not victim.hanging then
		if victim.health <= 0 and victim.out ~= "Dead" then
			-- killed on the floor (down, knocked out or halfway up)
			goOut(victim, "Dead")
			feedOut(victim, attacker, info, "Dead")
			fireDown(attacker, victim, "Kill")
		end
		if victim.out then
			if push then
				knockback(victim, push * 0.4, 0, partName)
			end
			syncAttributes(victim)
			return
		end
		-- ground hits: drain the get-up pool and delay the get-up
		victim.getUpPool = math.max(20, victim.getUpPool - Config.GroundHitConsciousnessDrain)
		victim.downUntil = math.min(victim.downUntil + Config.GroundHitDelay, victim.downStart + Config.MaxDownTime)
		if victim.gettingUp then
			cancelGetUp(victim) -- knocked flat again mid-rise
		end
		if push then
			knockback(victim, push * 0.4, 0, partName)
		end
		syncAttributes(victim)
		return
	end
	-- (`daze` scales how much it knocks out of you: burning hurts without knocking you out)
	victim.consciousness = math.max(0, victim.consciousness - damage * consciousnessHit(partName) * victim.fx.daze * (daze or 1))
	victim.lastHit = t
	if damage >= Config.KnockoutHit then
		victim.bigHitAt = t -- if this puts the body on the floor, it's a knockout (see upkeep)
	end
	if attacker and info then
		victim.lastAttacker = { fighter = attacker, info = info, time = t }
	end
	syncAttributes(victim)
	if victim.consciousness <= 0 or victim.health <= 0 or damage >= Config.KnockdownHit then
		-- out of consciousness (knocked out), a killing blow wherever it landed (dead), or a big
		-- hit that takes the legs out from under you: down at once and flung limp, never left
		-- sliding on your feet (out cold past KnockoutHit)
		local out = victim.consciousness <= 0 or victim.health <= 0 or damage >= Config.KnockoutHit
		CombatService.Knockdown(victim, attacker, info, out)
		if push then
			-- (the pop up fades the more the hit drives down: a slam goes into the floor; the push
			-- across the ground is softened, a limp body slides far, but not the throw upward:
			-- an uppercut launches)
			local down = if push.Magnitude > 0.01 then math.max(0, -push.Unit.Y) else 0
			local fling = Vector3.new(push.X * Config.KnockdownFling, if push.Y > 0 then push.Y else push.Y * Config.KnockdownFling, push.Z * Config.KnockdownFling)
			knockback(victim, fling + Vector3.new(0, Config.KnockdownLift * (1 - down), 0), 1, partName)
		end
	elseif push then
		-- still awake: the shove itself may be enough to knock the body over (Balance.luau)
		knockback(victim, push, math.clamp(damage / math.max(1, Config.FullPowerDamage), 0.2, 1), partName)
	end
end

-- Damage from the world (a slam into a wall or a prop): credited to whoever is holding the
-- fighter (they swung them into it), else to whoever last hit them if that was within
-- Config.FallCredit seconds ("<their move> + <what>"). `effect`: the clients' effect at `pos`;
-- `push`: a shove that goes with it (a hazard throwing the body).
-- Whoever let go of `victim` within the last `within` seconds (it was in their hands), if anyone.
local function letGoBy(victim: Fighter, t: number, within: number): Fighter?
	for _, other in fighters do
		if other.releasedTarget == victim and t - other.releasedAt < within and other.model.Parent then
			return other
		end
	end
	return nil
end

-- The fighter whose body lies right under `f`'s torso (between it and the floor, within a few
-- studs), if any: what `f` is coming down on.
local underRay = RaycastParams.new()
underRay.FilterType = Enum.RaycastFilterType.Exclude
local UNDER_REACH = 5
function CombatService.BodyUnder(f: Fighter): Fighter?
	underRay.FilterDescendantsInstances = { f.model }
	for _, name in { "LowerTorso", "UpperTorso" } do
		local p = f.model:FindFirstChild(name)
		if p and p:IsA("BasePart") then
			local r = Workspace:Raycast(p.Position, Vector3.new(0, -UNDER_REACH, 0), underRay)
			local m = r and r.Instance:FindFirstAncestorOfClass("Model")
			local other = m and fighters[m]
			if other and other ~= f and not other.respawning then
				return other
			end
		end
	end
	return nil
end

-- Who `f` is in a slam with right now, if anyone: the body it holds or held a moment ago (still
-- right by it), or whoever holds it or let go of it a moment ago (Config.SlamCushionTime).
function CombatService.SlamPartner(f: Fighter, t: number): Fighter?
	local g = f.grab
	if g and g.target.model.Parent then
		return g.target
	end
	local by = f.grabbedBy
	if by and by.grab and by.grab.target == f then
		return by
	end
	local other = f.releasedTarget
	if other and t - f.releasedAt < Config.SlamCushionTime and other.model.Parent and (other.root.Position - f.root.Position).Magnitude < 7 then
		return other
	end
	return letGoBy(f, t, Config.SlamCushionTime)
end

-- Is `f`'s fall broken by the body it's in a slam with (Config.SlamCushionTime)? Whoever ends up
-- on top is: the body under it took the landing, whichever of the two did the slamming. Side by
-- side, the slammer is (build 51: it came down on the body it slammed); the body it slammed isn't.
-- Broken, it takes no fall damage and no floor slam, and toppling over isn't a knockdown (see
-- fallOver). The body underneath takes the floor slam with the weight on top of it
-- (server/SlamService).
function CombatService.Cushioned(f: Fighter, t: number): boolean
	local other = CombatService.SlamPartner(f, t)
	if not other then
		return false
	end
	if CombatService.BodyUnder(f) == other then
		return true -- (on top of it)
	end
	if CombatService.BodyUnder(other) == f and (other.downed or other.root.AssemblyLinearVelocity.Y < -Config.FloorSlamMinSpeed * 0.5) then
		return false -- (it came down on us: limp or falling, not just standing over us)
	end
	return (f.grab ~= nil and f.grab.target == other) or f.releasedTarget == other
end

-- Who gets the credit for the world hurting `victim` right now (see WorldDamage), and the kill
-- feed's name for it.
function CombatService.WorldCredit(victim: Fighter, what: string): (Fighter?, MoveInfo?)
	local holder = victim.grabbedBy
	if holder and holder.grab and holder.grab.target == victim then
		return holder, { name = what, author = 0 }
	end
	local last = victim.lastAttacker
	if last and now() - last.time < Config.FallCredit and last.fighter.model.Parent then
		local base = string.match(last.info.name, "^(.-) %+ ") or last.info.name -- (not "Hook + wall slam + wall slam")
		return last.fighter, { name = `{base} + {string.lower(what)}`, code = last.info.code, presetId = last.info.presetId, author = last.info.author }
	end
	-- (slammed down just as they let go of it: still theirs)
	local releaser = letGoBy(victim, now(), Config.SlamCushionTime)
	if releaser then
		return releaser, { name = what, author = 0 }
	end
	return nil, nil
end

function CombatService.WorldDamage(victim: Fighter, damage: number, what: string, pos: Vector3, partName: string?, effect: string?, push: Vector3?)
	if damage <= 0 or victim.respawning or not victim.model.Parent then
		return
	end
	local credit, info = CombatService.WorldCredit(victim, what)
	CombatService.ApplyDamage(victim, damage, credit, info, push, partName)
	EffectRemote:FireAllClients(effect or "Slam", pos, damage, nil)
end

-- What a hit sounds like on the clients (the Effect remote's 5th value): "Head", "Arm" (it
-- landed on a guard), "Kick", or nil for a body blow. The 6th is its power (HitMath.Power): the
-- clients pitch and loudness follow it.
local function hitSound(partName: string, kick: boolean?): string?
	if kick then
		return "Kick"
	elseif partName == "Head" then
		return "Head"
	elseif string.find(partName, "Arm", 1, true) then
		return "Arm"
	end
	return nil
end

-- Which way a hit knocks the victim: the way the fist (or foot) was travelling, uppercuts up and
-- overhands down included (shared/HitMath). `swing` is the striker's velocity against the part it hit.
local function hitDirection(attacker: Fighter, victim: Fighter, swing: Vector3?): Vector3
	local away = victim.root.Position - attacker.root.Position
	if Vector3.new(away.X, 0, away.Z).Magnitude < 0.01 then
		away = attacker.root.CFrame.LookVector
	end
	return HitMath.Direction(away, swing)
end

-- A claimed swing (the client's measure of its fist's velocity against what it hit): a finite
-- Vector3, or nil. It only steers the knockback; its size never matters.
local function readSwing(v: any): Vector3?
	if typeof(v) ~= "Vector3" or v ~= v or v.Magnitude > 2000 then
		return nil
	end
	return v
end

-- A move's hit (shared by validated player claims and trusted server bots). Damage is the
-- attacker's weight behind the fist or foot at its speed against the part it hit, nothing else
-- (shared/HitMath): a hurt or held arm hits softer only because it swings slower.
function CombatService.ApplyHit(attacker: Fighter, victim: Fighter, part: BasePart, speed: number, swing: Vector3?): number?
	local cur = attacker.current
	if not cur then
		return nil
	end
	cur.hits[victim.model] = true
	local move = cur.move
	local mass = HitMath.Mass(attacker.model)
	local damage = HitMath.Damage(mass, speed)
	-- hitting an arm that holds you hard enough knocks that hand off
	local grabber = victim.grab
	if attacker.grabbedBy == victim and grabber and string.find(part.Name, "Arm") and damage >= Config.GripKnockOff then
		local side = if string.sub(part.Name, 1, 4) == "Left" then "Left" else "Right"
		if grabber.hands[side] then
			CombatService.ReleaseGrab(victim, false, side)
		end
	end
	local knock = move.knock
	if typeof(knock) == "Vector3" and knock.Magnitude > 0.01 then
		-- a move that throws its own way (an uppercut launches, whatever the fist did on contact)
		local cf = attacker.root.CFrame
		swing = (cf.RightVector * knock.X + Vector3.yAxis * knock.Y + cf.LookVector * knock.Z).Unit * 50
	end
	local push = hitDirection(attacker, victim, swing) * HitMath.Knockback(damage) * (move.shove or 1) * attacker.fx.knockDealt
	local info = moveInfo(move)
	CombatService.ApplyDamage(victim, damage, attacker, info, push, part.Name)
	-- a trip: slides and sweeps take the legs out (a leg hit, or any hit for "Any")
	local trip = move.trip
	if trip and not victim.downed and not victim.out and (trip == "Any" or string.find(part.Name, "Leg") ~= nil) then
		CombatService.Knockdown(victim, attacker, info, false)
		local up = Vector3.new(0, Config.KnockdownLift, 0)
		knockback(victim, push * Config.KnockdownFling + up, 1, part.Name)
	end
	EffectRemote:FireAllClients("Hit", part.Position, damage, hitColor(attacker), hitSound(part.Name, move.hand == "Kick"), HitMath.Power(speed, mass))
	if attacker.player then
		HitConfirmRemote:FireClient(attacker.player, victim.model, damage, part.Name, part.Position, speed, push.Magnitude)
	end
	return damage
end

-- A hit from a mouse-held hand (no move running): mass and speed, as for moves.
function CombatService.ApplyHandHit(attacker: Fighter, victim: Fighter, part: BasePart, speed: number, hand: string, swing: Vector3?): number
	local mass = HitMath.Mass(attacker.model)
	local damage = HitMath.Damage(mass, speed)
	attacker.stamina = math.max(0, attacker.stamina - Config.HandStamina)
	attacker.lastStaminaUse = now()
	local info: MoveInfo = { name = `{hand} Hand`, author = 0 }
	local push = hitDirection(attacker, victim, swing) * HitMath.Knockback(damage) * attacker.fx.knockDealt
	CombatService.ApplyDamage(victim, damage, attacker, info, push, part.Name)
	EffectRemote:FireAllClients("Hit", part.Position, damage, hitColor(attacker), hitSound(part.Name), HitMath.Power(speed, mass))
	if attacker.player then
		HitConfirmRemote:FireClient(attacker.player, victim.model, damage, part.Name, part.Position, speed, push.Magnitude)
	end
	syncAttributes(attacker)
	return damage
end

-- How far behind the server sees two moving bodies (each one's replication lag x its speed): a
-- fighter flying through a flip or a lunge is studs back from where its own client hit with it.
local function lagSlack(attacker: Fighter, victim: Fighter, perSpeed: number): number
	return (attacker.root.AssemblyLinearVelocity.Magnitude + victim.root.AssemblyLinearVelocity.Magnitude) * perSpeed
end

-- A body impact (shared/Impact.luau): `striker`, any part of the attacker's body, ran into
-- `part` at `speed`. Shared by validated player claims and server bots. Returns the damage.
function CombatService.ApplyImpact(attacker: Fighter, victim: Fighter, part: BasePart, striker: BasePart, speed: number, swing: Vector3?): number?
	local t = now()
	if attacker.downed or attacker.out or victim == attacker or victim.respawning then
		return nil
	end
	if t < victim.invulnUntil or t < (attacker.impactHits[victim.model] or 0) then
		return nil
	end
	if speed < (if victim.downed and not victim.hanging then Config.ImpactDownedSpeed else Config.ImpactMinSpeed) then
		return nil
	end
	-- (bodies a grip ties together aren't hurt by being pulled into each other)
	if (attacker.grab and attacker.grab.target == victim) or (victim.grab and victim.grab.target == attacker) then
		return nil
	end
	if not Impact.Kind(striker.Name) then
		return nil -- (the root, or anything that isn't a body part)
	end
	attacker.impactHits[victim.model] = t + Config.ImpactCooldown - 0.05
	local mass = HitMath.Mass(attacker.model)
	local damage = HitMath.Damage(mass, speed) -- (the attacker's weight behind whatever part landed)
	if damage < 0.5 then
		return nil
	end
	local cur = attacker.current
	if cur then
		cur.hits[victim.model] = true -- (it was the move's hit on them, whatever part landed it)
	end
	local info: MoveInfo = { name = Impact.Name(striker.Name, t < attacker.jumpAirUntil), author = 0 }
	local push = hitDirection(attacker, victim, swing) * HitMath.Knockback(damage) * attacker.fx.knockDealt
	CombatService.ApplyDamage(victim, damage, attacker, info, push, part.Name)
	EffectRemote:FireAllClients("Hit", part.Position, damage, hitColor(attacker), hitSound(part.Name), HitMath.Power(speed, mass))
	if attacker.player then
		HitConfirmRemote:FireClient(attacker.player, victim.model, damage, part.Name, part.Position, speed, push.Magnitude)
	end
	return damage
end

-- A player's impact claim: the parts exist and the striker is near the struck part as the server
-- sees them (allowing for both bodies' lag).
local function validateImpact(attacker: Fighter, victimModel: any, partName: any, speed: any, strikerName: any): (Fighter?, BasePart?, BasePart?)
	if typeof(victimModel) ~= "Instance" or type(partName) ~= "string" or type(strikerName) ~= "string" then
		return nil, nil, nil
	end
	if type(speed) ~= "number" or speed ~= speed or speed <= 0 then
		return nil, nil, nil
	end
	local victim = fighters[victimModel]
	if not victim or victim == attacker then
		return nil, nil, nil
	end
	local part = victim.model:FindFirstChild(partName)
	local striker = attacker.model:FindFirstChild(strikerName)
	if not (part and part:IsA("BasePart") and Config.HitParts[partName]) or not (striker and striker:IsA("BasePart")) then
		return nil, nil, nil
	end
	local slack = (striker.Size.Magnitude + part.Size.Magnitude) / 2 + 2.5 + lagSlack(attacker, victim, 0.15) + speed * 0.03
	if (striker.Position - part.Position).Magnitude > slack then
		return nil, nil, nil
	end
	return victim, part, striker
end

local function validateHandClaim(attacker: Fighter, victimModel: any, partName: any, speed: any, hand: string): (Fighter?, BasePart?)
	local hold = attacker.holds[hand]
	if not hold or attacker.downed or (attacker.grab and attacker.grab.hands[hand]) then
		return nil, nil
	end
	if typeof(victimModel) ~= "Instance" or type(partName) ~= "string" or type(speed) ~= "number" or speed ~= speed then
		return nil, nil
	end
	local victim = fighters[victimModel]
	local t = now()
	local hits = hold.hits
	if not victim or victim == attacker or t < victim.invulnUntil or t < (hits[victim.model] or 0) then
		return nil, nil
	end
	if speed < Config.HandMinSpeed or attacker.stamina < Config.HandStamina then
		return nil, nil
	end
	local part = victim.model:FindFirstChild(partName)
	if not part or not part:IsA("BasePart") or not Config.HitParts[partName] then
		return nil, nil
	end
	local reach = Config.BaseReach + styleOf(attacker).stats.reach + attacker.fx.reach + lagSlack(attacker, victim, 0.15)
	if (part.Position - attacker.root.Position).Magnitude > reach then
		return nil, nil
	end
	-- the hand must be near the part as the server sees them (the server poses its own copy from the aim)
	local near = false
	for _, name in Body.Strikers[hand] do
		local s = attacker.model:FindFirstChild(name)
		if s and s:IsA("BasePart") then
			local slack = (s.Size.Magnitude + part.Size.Magnitude) / 2 + 2.5 + lagSlack(attacker, victim, 0.15)
			if (s.Position - part.Position).Magnitude <= slack then
				near = true
				break
			end
		end
	end
	if not near then
		return nil, nil
	end
	hits[victim.model] = t + Config.HandHitCooldown - 0.1
	return victim, part
end

local function speedCap(cur: any): number
	local lunge = math.abs(cur.move.lunge or 0)
	if lunge == 0 and FighterPoser.IsPunch(cur.move) then
		lunge = Config.PunchStep -- (punches step in behind the fist; the body's turn is in the 1.6x)
	end
	return math.min(Config.MaxContactSpeed, cur.stats.peakSpeed * 1.6 + Config.ContactSpeedSlack + lunge)
end

local function validateClaim(attacker: Fighter, victimModel: any, partName: any, speed: any, binding: any): (Fighter?, BasePart?, string?)
	if typeof(victimModel) ~= "Instance" or not victimModel:IsA("Model") then
		return nil, nil, "victim"
	end
	if type(partName) ~= "string" or type(speed) ~= "number" or speed ~= speed or type(binding) ~= "string" then
		return nil, nil, "shape"
	end
	local victim = fighters[victimModel]
	if not victim or victim == attacker then
		return nil, nil, "victim"
	end
	if attacker.downed or attacker.grab then
		return nil, nil, "state"
	end
	local cur = attacker.current
	if not cur or cur.binding ~= binding then
		return nil, nil, "no move"
	end
	if cur.hits[victim.model] then
		return nil, nil, "already hit"
	end
	local t = now()
	if t < victim.invulnUntil then
		return nil, nil, "invulnerable"
	end
	local first = MoveRunner.FirstActive(cur.move)
	local last = MoveRunner.LastActiveEnd(cur.move)
	if not first or not last then
		return nil, nil, "no active frames"
	end
	local elapsed = t - cur.start
	if elapsed < first - Config.HitWindowEarly or elapsed > last + Config.HitWindowLate then
		return nil, nil, "outside active window"
	end
	local part = victim.model:FindFirstChild(partName)
	if not part or not part:IsA("BasePart") or not Config.HitParts[partName] then
		return nil, nil, "part"
	end
	local stats = cur.stats
	local style = styleOf(attacker)
	local reach = Config.BaseReach + stats.reach + style.stats.reach + attacker.fx.reach + math.max(cur.move.lunge or 0, 0) * 0.5 * attacker.fx.step
	reach += lagSlack(attacker, victim, 0.15)
	if (part.Position - attacker.root.Position).Magnitude > reach then
		return nil, nil, "reach"
	end
	if speed < Config.MinContactSpeed then
		return nil, nil, "too slow"
	end
	-- the striking limb must actually be near the claimed part (as the server sees both)
	local near = false
	for _, name in Body.Strikers[cur.move.striker or cur.move.hand] or Body.Strikers.Right do
		local s = attacker.model:FindFirstChild(name)
		if s and s:IsA("BasePart") then
			-- (a flying, spinning striker is well off where the server last saw it)
			local slack = (s.Size.Magnitude + part.Size.Magnitude) / 2 + 2.5 + lagSlack(attacker, victim, 0.15) + speed * 0.03
			if (s.Position - part.Position).Magnitude <= slack then
				near = true
				break
			end
		end
	end
	if not near then
		return nil, nil, "no contact"
	end
	return victim, part, nil
end

-- Grabs -----------------------------------------------------------------------------------
-- Each hand grabs on its own (Q left, E right; gamepad R1 / the touch Grab button: both): a
-- press takes hold, the next lets go. The hold sticks to the fist (shared/Grip.luau): a held
-- fighter on its feet keeps balancing (and fighting) on its own machine; once it's down limp its
-- body goes to the holder's machine (simOwner), so it follows the hand with no lag. One hand can
-- drag you, and pull you off balance (then you fall like any fall, and stay held), but never
-- lift you on your feet; both hands can pick you up. A grip lasts until it's let go: holding
-- costs stamina (running out doesn't let go), a hit of GripKnockOff+ on a holding arm knocks
-- that hand off, mashing breaks the whole grip, attacking throws, and a hand only slips off if
-- it's torn far from its hold for a whole second (something went badly wrong).

-- the parts a hand can take hold of
local GRIP_PARTS = {
	"UpperTorso",
	"LowerTorso",
	"Head",
	"LeftUpperArm",
	"LeftLowerArm",
	"RightUpperArm",
	"RightLowerArm",
	"LeftUpperLeg",
	"LeftLowerLeg",
	"RightUpperLeg",
	"RightLowerLeg",
}

local function gripCount(g: Grab): number
	local n = 0
	for _ in g.hands do
		n += 1
	end
	return n
end

local function setGripHand(g: Grab, hand: string, h: GripHand?)
	local old = g.hands[hand]
	if old and old.apart then
		old.apart:Destroy()
	end
	if h then
		g.hands[hand] = h
	else
		g.hands[hand] = nil
	end
	for _, link in { g.holding, g.heldBy } do
		link:SetAttribute(hand .. "Part", if h then h.part.Name else nil)
		link:SetAttribute(hand .. "Point", if h then h.point else nil)
		link:SetAttribute(hand .. "Anchor", if h then h.anchor else nil)
	end
end

function CombatService.TryGrab(f: Fighter, target: Fighter, hand: string): (boolean, string?)
	local t = now()
	if hand ~= "Left" and hand ~= "Right" then
		return false, "hand"
	end
	if f.downed or f.out or f.current and t < f.current.start + f.current.stats.duration then
		return false, "busy"
	end
	local g = f.grab
	if g and (g.target ~= target or g.hands[hand]) then
		return false, "busy" -- (one body at a time: the other hand can join the first)
	end
	if not g then
		if t < f.grabCooldownUntil then
			return false, "cooldown"
		end
		if f.stamina < Config.GrabStamina then
			return false, "stamina"
		end
	end
	if target == f or target.respawning or not target.model.Parent or t < target.invulnUntil then
		return false, "target"
	end
	if target.grabbedBy and target.grabbedBy ~= f then
		return false, "taken" -- someone else holds them
	end
	if f.grabbedBy then
		return false, "held" -- (held, you can't take hold of anyone: no chains of holds)
	end
	if target.grab then
		return false, "busy" -- (nor of someone holding someone)
	end
	local arm = f.model:FindFirstChild(hand .. "LowerArm")
	local chest = f.model:FindFirstChild("UpperTorso")
	if not (arm and arm:IsA("BasePart") and chest and chest:IsA("BasePart")) then
		return false, "parts"
	end
	local offset = target.root.Position - f.root.Position
	local flat = Vector3.new(offset.X, 0, offset.Z)
	if flat.Magnitude > 0.5 and f.root.CFrame.LookVector:Dot(flat.Unit) < -0.1 then
		return false, "facing"
	end
	-- take hold of whichever body part is nearest the fist, where it's nearest
	local fist = (arm.CFrame * Body.FistOffset(arm)).Position
	local best: BasePart? = nil
	local bestPoint, bestDist = Vector3.zero, math.huge
	for _, name in GRIP_PARTS do
		local part = target.model:FindFirstChild(name)
		if part and part:IsA("BasePart") then
			local loc = part.CFrame:PointToObjectSpace(fist)
			local half = part.Size / 2
			local q = Vector3.new(math.clamp(loc.X, -half.X, half.X), math.clamp(loc.Y, -half.Y, half.Y), math.clamp(loc.Z, -half.Z, half.Z))
			local d = (part.CFrame * q - fist).Magnitude
			if d < bestDist then
				best, bestPoint, bestDist = part, q, d
			end
		end
	end
	if not best then
		return false, "parts"
	end
	-- a fist already inside the part (it sank in on the way) takes hold on the skin, on the side
	-- facing us: a hold inside a body keeps the arm buried in it, and the two bodies fight (the
	-- pair slides about or flies apart)
	do
		local bp = best :: BasePart
		local half = bp.Size / 2
		local q = bestPoint
		if math.abs(q.X) < half.X and math.abs(q.Y) < half.Y and math.abs(q.Z) < half.Z then
			local toward = bp.CFrame:VectorToObjectSpace(chest.Position - bp.Position)
			-- the face the line toward our chest leaves the box through
			local best_, axis = math.huge, "Z"
			for _, ax in { "X", "Y", "Z" } do
				local d = math.abs((toward :: any)[ax])
				if d > 1e-4 then
					local k = (half :: any)[ax] / d
					if k < best_ then
						best_, axis = k, ax
					end
				end
			end
			local sign = if (toward :: any)[axis] >= 0 then 1 else -1
			local skin = (half :: any)[axis] * sign
			bestPoint = Vector3.new(if axis == "X" then skin else q.X, if axis == "Y" then skin else q.Y, if axis == "Z" then skin else q.Z)
		end
	end
	-- within an arm's reach of the chest (with slack: this copy of the bodies is a moment behind)
	if ((best :: BasePart).CFrame * bestPoint - chest.Position).Magnitude > styleOf(f).stats.grabRange + Config.GripReach then
		return false, "range"
	end
	if not g then
		f.stamina -= Config.GrabStamina
		f.lastStaminaUse = t
		local holding = Instance.new("ObjectValue")
		holding.Name = Grip.HoldingName
		holding.Value = target.model
		holding.Parent = f.model
		local heldBy = Instance.new("ObjectValue")
		heldBy.Name = Grip.HeldByName
		heldBy.Value = f.model
		heldBy.Parent = target.model
		g = {
			target = target,
			hands = {},
			holding = holding,
			heldBy = heldBy,
		}
		f.grab = g
		target.grabbedBy = f
		target.breakPresses = 0
		setAttr(f, "Grabbing", true)
		setAttr(target, "Grabbed", true)
	end
	-- the fist holds firm where it caught (in our root's space), no further out than the arm
	-- reaches from the shoulder: the held body moving away stretches the grip, and it pulls
	local held = (best :: BasePart).CFrame * bestPoint
	local anchorWorld = held
	local upper = f.model:FindFirstChild(hand .. "UpperArm")
	local motor = upper and upper:FindFirstChild(hand .. "Shoulder")
	if upper and upper:IsA("BasePart") and motor and motor:IsA("Motor6D") then
		local shoulder = (chest.CFrame * motor.C0).Position
		local reach = (upper.Size.Y + arm.Size.Y) * 0.9
		local out = held - shoulder
		if out.Magnitude > reach then
			anchorWorld = shoulder + out.Unit * reach
		end
	end
	local grab = g :: Grab
	-- the hand closes round what it holds, and the holding arm doesn't collide with the held body
	-- at all: jammed against it, the joint would be fighting the collision (that throws bodies
	-- apart)
	local apart: Instance = Instance.new("Folder")
	apart.Name = "KD_GripApart"
	local armParts: { Instance? } = { arm, f.model:FindFirstChild(hand .. "UpperArm") }
	for _, armPart in armParts do
		if armPart and armPart:IsA("BasePart") then
			for _, part in target.model:GetChildren() do
				if part:IsA("BasePart") then
					local nc = Instance.new("NoCollisionConstraint")
					nc.Part0 = armPart
					nc.Part1 = part
					nc.Parent = apart
				end
			end
		end
	end
	apart.Parent = arm
	setGripHand(grab, hand, { part = best :: BasePart, point = bestPoint, anchor = f.root.CFrame:PointToObjectSpace(anchorWorld), slip = 0, apart = apart })
	f.grabHands = gripCount(grab)
	setAttr(f, "GrabHands", f.grabHands)
	setAttr(target, "GrabHands", f.grabHands)
	syncAttributes(f)
	placeBody(target) -- (the holder's machine simulates the held body from now on: shared/Grip.luau)
	return true, nil
end

-- Lets go with `hand`, or with everything (hand nil). `thrown`: let go by throwing.
function CombatService.ReleaseGrab(f: Fighter, thrown: boolean, hand: string?)
	local g = f.grab
	if not g then
		return
	end
	local target = g.target :: Fighter
	local hands = gripCount(g)
	if hand then
		if not g.hands[hand] then
			return
		end
		setGripHand(g, hand, nil)
		if next(g.hands) then
			f.grabHands = hands - 1
			setAttr(f, "GrabHands", f.grabHands)
			setAttr(target, "GrabHands", f.grabHands)
			return
		end
	end
	f.grab = nil
	f.grabHands = 0
	f.releasedAt = now()
	f.releasedTarget = target
	f.grabCooldownUntil = math.max(f.grabCooldownUntil, now() + Config.GrabRegrab)
	for _, h in g.hands do
		if h.apart then
			h.apart:Destroy()
		end
	end
	g.holding:Destroy()
	g.heldBy:Destroy()
	setAttr(f, "Grabbing", false)
	setAttr(f, "GrabHands", nil)
	if target.grabbedBy == f then
		target.grabbedBy = nil
		target.breakPresses = 0
		setAttr(target, "Grabbed", false)
		setAttr(target, "GrabHands", nil)
		if target.model.Parent then
			-- back to its own machine (a moment's slack: the handover lags)
			target.allowFastUntil = math.max(target.allowFastUntil, now() + 1.5)
			placeBody(target)
		end
	end
	if thrown and target.model.Parent then
		-- both hands throw; one hand only shoves
		local power = if hands >= 2 then 1 else Config.GrabShove
		f.grabCooldownUntil = now() + Config.GrabCooldown
		target.allowFastUntil = now() + 1.5
		local look = f.root.CFrame.LookVector
		local push = (Vector3.new(look.X, 0, look.Z).Unit * Config.ThrowSpeed + Vector3.new(0, 30, 0)) * power
		local info: MoveInfo = {
			name = if hands < 2 then "Shove" else "Throw",
			presetId = nil,
			code = nil,
			author = 0,
		}
		-- A throw does no damage of its own (damage is mass and speed: nothing has hit them yet):
		-- it launches them, and whatever they slam into hurts them, credited to the thrower
		-- ("Throw + wall slam"). Both hands throw them off their feet; one hand only shoves.
		task.delay(0.1, function()
			if not target.model.Parent or target.respawning then
				return
			end
			target.lastAttacker = { fighter = f, info = info, time = now() }
			if target.downed and not target.hanging then
				knockback(target, push * target.fx.knockTaken * 0.4, 0) -- (a body already down: as any hit on it)
			elseif hands >= 2 then
				CombatService.Knockdown(target, f, info, false)
				local fling = Vector3.new(push.X * Config.KnockdownFling, push.Y, push.Z * Config.KnockdownFling)
				knockback(target, fling * target.fx.knockTaken + Vector3.new(0, Config.KnockdownLift, 0), 1)
			else
				knockback(target, push * target.fx.knockTaken, 0.2)
			end
			EffectRemote:FireAllClients("Hit", target.root.Position, 0, hitColor(f), "Throw", math.clamp(power, 0.3, 1.5))
		end)
	end
end

-- Jump flip (Space): the client throws its own body up and spins it. The server only checks the
-- fighter stood on the floor and charges stamina. Until the jump has come down (jumpAirUntil) a
-- tipped-over body only counts as fallen once it's down by the floor, and then at once: land on
-- your back and you're down that moment.
local jumpRay = RaycastParams.new()
jumpRay.FilterType = Enum.RaycastFilterType.Exclude

function CombatService.Jump(f: Fighter): boolean
	local t = now()
	-- (holding someone you can jump: they come with you; held, you can't)
	if f.downed or f.grabbedBy or t < f.jumpCooldownUntil or f.stamina < Config.JumpStamina then
		return false
	end
	-- standing on something (not already up in the air) and upright (not mid-fall)
	local lower = f.model:FindFirstChild("LowerTorso")
	if not (lower and lower:IsA("BasePart")) or Ragdoll.Uprightness(f.model) < 0.7 then
		return false
	end
	jumpRay.FilterDescendantsInstances = { f.model }
	if not workspace:Raycast(lower.Position, Vector3.new(0, -f.standHeight * 2.5, 0), jumpRay) then
		return false
	end
	f.stamina -= Config.JumpStamina
	f.lastStaminaUse = t
	f.jumpCooldownUntil = t + Config.JumpCooldown * 0.8 -- (a little slack for network jitter)
	local air = 2 * math.max(0, Config.JumpVelocity) / math.max(1, workspace.Gravity)
	f.jumpAirUntil = t + air + Config.JumpLandGrace
	f.jumpAt = t
	f.jumpFromY = f.root.Position.Y
	carryJump(f, t)
	f.allowFastUntil = math.max(f.allowFastUntil, t + air + 0.5)
	syncAttributes(f)
	return true
end

-- Per-frame upkeep ------------------------------------------------------------------------

local revocations: { [Player]: number } = {}
local groundParams = RaycastParams.new()
groundParams.FilterType = Enum.RaycastFilterType.Exclude

local function strike(f: Fighter, why: string)
	if Tuning.Active() then
		return -- an admin is tuning the physics: speeds and gravity may legitimately be off
	end
	local t = now()
	table.insert(f.strikes, t)
	while f.strikes[1] and t - f.strikes[1] > 10 do
		table.remove(f.strikes, 1)
	end
	local player = f.player
	if #f.strikes >= Config.PhysicsStrikeLimit and player then
		f.strikes = {}
		local n = (revocations[player] or 0) + 1
		revocations[player] = n
		warn(`[Knuckledust] physics check: {player.Name} ({why}), offence {n}`)
		if n >= 4 then
			player:Kick("Movement check failed repeatedly.")
			return
		end
		local hold = 3 * n
		f.ownershipRevokedUntil = t + hold
		placeBody(f)
		local g = f.grab
		if g then
			placeBody(g.target) -- (the body it holds goes with it)
		end
		task.delay(hold + 0.1, function()
			if f.model.Parent then
				placeBody(f)
				local g2 = f.grab
				if g2 then
					placeBody(g2.target)
				end
			end
		end)
	end
end

local guardAccumulator = 0

local function physicsGuard(dt: number)
	guardAccumulator += dt
	if guardAccumulator < 0.2 then
		return
	end
	guardAccumulator = 0
	local t = now()
	for _, f in fighters do
		if not f.player then
			continue
		end
		local pos = f.root.Position
		local elapsed = t - f.lastPosTime
		local delta = (pos - f.lastPos).Magnitude
		local flatDelta = Vector3.new(pos.X - f.lastPos.X, 0, pos.Z - f.lastPos.Z).Magnitude
		if t > f.allowFastUntil and not f.grabbedBy and not f.downed then
			if delta > Config.TeleportDistance then
				strike(f, "teleport")
				f.root.CFrame = CFrame.new(f.lastPos) * f.root.CFrame.Rotation
				f.root.AssemblyLinearVelocity = Vector3.zero
				continue
			elseif elapsed > 0 and flatDelta / elapsed > Config.MaxCharacterSpeed then
				strike(f, "speed")
			end
			-- hovering: rising, or far above the ground with no reason to be
			groundParams.FilterDescendantsInstances = { f.model }
			local below = workspace:Raycast(pos, Vector3.new(0, -40, 0), groundParams)
			local airborne = below == nil or pos.Y - below.Position.Y > 12
			if airborne and f.root.AssemblyLinearVelocity.Y > -2 and pos.Y >= f.lastPos.Y then
				f.airTime = (f.airTime or 0) + elapsed
				if f.airTime > 1.5 then
					f.airTime = 0
					strike(f, "flying")
				end
			else
				f.airTime = 0
			end
		end
		f.lastPos = pos
		f.lastPosTime = t
	end
end

-- Fallen over (seen here or reported by the fighter's own client): a knockdown, credited to
-- whoever hit it last; a big hit that put it on the floor knocks it out.
-- Who gets the credit for a fall: the last fighter to hit it, lately - never one it is holding
-- (a body in your hands can't throw you: you jumped or tripped with it).
local function fallCredit(f: Fighter, t: number, window: number): { fighter: Fighter, info: MoveInfo, time: number }?
	local last = f.lastAttacker
	if not (last and t - last.time < window and last.fighter.model.Parent) then
		return nil
	end
	local held = f.grab and f.grab.target
	if last.fighter == held or (t - f.releasedAt < 2 and last.fighter == f.releasedTarget) then
		return nil
	end
	return last
end

local function fallOver(f: Fighter, t: number)
	f.fallTime = 0
	if f.grabbedBy and t - f.bigHitAt > Config.KnockoutFallWindow then
		-- lifted or pulled over in someone's hands: it hangs limp, not knocked down (see hang)
		hang(f, t)
		return
	end
	if t - f.lastHit > 1 and CombatService.Cushioned(f, t) then
		-- toppled coming down on the body it's slamming: that broke its fall. Down for a moment,
		-- not knocked down (no kill feed, nobody scores), and it can get up at once (it lets go)
		hang(f, t)
		f.downUntil = t
		return
	end
	local credit = fallCredit(f, t, Config.FallCredit)
	local info: MoveInfo = if credit
		then { name = credit.info.name, code = credit.info.code, presetId = credit.info.presetId, author = credit.info.author }
		else { name = "Fell over", author = 0 }
	local knockout = t - f.bigHitAt <= Config.KnockoutFallWindow
	CombatService.Knockdown(f, credit and credit.fighter, info, knockout)
end

local function upkeep(dt: number)
	local t = now()
	for model, f in fighters do
		if not model.Parent then
			continue
		end
		-- stamina and consciousness come back
		if t - f.lastStaminaUse > Config.StaminaRegenDelay and f.stamina < Config.MaxStamina then
			f.stamina = math.min(Config.MaxStamina, f.stamina + Config.StaminaRegen * Injury.StaminaRegen(f.injury) * dt)
		end
		if not f.downed and t - f.lastHit > (if f.isDummy then 1 else Config.ConsciousnessRegenDelay) and f.consciousness < Config.MaxConsciousness then
			f.consciousness = math.min(Config.MaxConsciousness, f.consciousness + Config.ConsciousnessRegen * (if f.isDummy then 3 else Injury.Recovery(f.injury)) * dt)
		end
		if f.isDummy and t - f.lastHit > 1 then
			-- (training dummies shake their injuries off too)
			for region, level in f.injury do
				f.injury[region] = math.max(0, level - 0.5 * dt)
			end
		end
		-- fallen over: the body tipped past the point of no return (or slumped to the floor).
		-- Coming down from a jump there's no waiting: tipped over with the hips down by the
		-- floor is a bad landing, a fall right away (mid-flip, up in the air, isn't). The
		-- player's own client usually reports it first (the "Fell" remote).
		if not f.downed and not f.out and t >= f.fallGrace then
			local tipped = Ragdoll.Uprightness(model) < Config.FallTiltUp
			local gap = math.huge
			local lower = model:FindFirstChild("LowerTorso")
			if lower and lower:IsA("BasePart") then
				groundParams.FilterDescendantsInstances = { model }
				local hit = workspace:Raycast(lower.Position, Vector3.new(0, -f.standHeight * 2, 0), groundParams)
				if hit then
					gap = lower.Position.Y - hit.Position.Y
				end
			end
			local onFloor = gap < f.standHeight * Config.FallFloorHeight
			-- held and lifted off its feet: it loses its footing (down limp in their hands)
			local lifted = false
			if f.grabbedBy and gap > f.standHeight + Config.GripLiftOff then
				f.liftTime += dt
				lifted = f.liftTime >= 0.15
			else
				f.liftTime = 0
			end
			if lifted then
				f.liftTime = 0
				fallOver(f, t)
			elseif t < f.jumpAirUntil then
				if tipped and onFloor then
					fallOver(f, t)
				end
				f.fallTime = 0
			else
				local fallen = tipped or gap < f.standHeight * 0.42
				f.fallTime = if fallen then f.fallTime + dt else 0
				if f.fallTime >= Config.FallTiltTime then
					fallOver(f, t)
				end
			end
		end
		-- running drains stamina while actually moving fast
		if f.running and not f.downed then
			local v = f.root.AssemblyLinearVelocity
			if Vector3.new(v.X, 0, v.Z).Magnitude > styleOf(f).stats.walkSpeed * 1.05 then
				f.stamina = math.max(0, f.stamina - Config.RunStamina * dt)
				f.lastStaminaUse = t
			end
		end
		-- get up: players hold a direction (or the rise starts on its own after a while); bots
		-- rise as soon as they can. Letting go mid-rise drops you again.
		if f.out then
			if t >= f.respawnAt then
				respawn(f)
			end
		elseif f.downed then
			if f.grabbedBy then
				-- down in someone's hands: limp and theirs to move about, no getting up until
				-- they let go (or you shake them off: Q / E)
				f.downUntil = math.max(f.downUntil, t + Config.GripLetGoDown)
				if f.gettingUp then
					cancelGetUp(f)
				end
				if f.canGetUp then
					f.canGetUp = false
					setAttr(f, "CanGetUp", false)
				end
			end
			if t >= f.downUntil and not f.canGetUp then
				f.canGetUp = true
				setAttr(f, "CanGetUp", true)
			end
			if f.gettingUp then
				if f.player and not f.wantsUp and not f.getUpAuto then
					cancelGetUp(f)
				elseif t - f.getUpStart >= Config.GetUpDuration then
					standUp(f)
				end
			elseif f.canGetUp and (not f.player or f.wantsUp or t >= f.downUntil + Config.AutoGetUp) then
				startGetUp(f, f.player ~= nil and not f.wantsUp)
			end
		end
		-- grips: they hold until let go and cost stamina while they do (running out doesn't let
		-- go); a hand torn far from its hold for a whole second slips off (something went badly
		-- wrong: it can't happen in a fight, where the hold sticks to the fist)
		local g = f.grab
		if g then
			local target = g.target :: Fighter
			if not target.model.Parent or target.respawning or f.downed or f.out then
				CombatService.ReleaseGrab(f, false)
			else
				f.stamina = math.max(0, f.stamina - Config.GripDrain * f.grabHands * dt)
				f.lastStaminaUse = t
				for hand, h in g.hands do
					local arm = model:FindFirstChild(hand .. "LowerArm")
					if not (arm and arm:IsA("BasePart") and h.part.Parent) then
						CombatService.ReleaseGrab(f, false, hand)
						continue
					end
					local fist = (arm.CFrame * Body.FistOffset(arm)).Position
					h.slip = if (h.part.CFrame * h.point - fist).Magnitude > Config.GripSlip then h.slip + dt else 0
					if h.slip > Config.GripSlipTime then
						CombatService.ReleaseGrab(f, false, hand)
					end
				end
			end
		end
		-- finished moves
		local cur = f.current
		if cur and t > cur.start + cur.stats.duration + Config.HitWindowLate then
			f.current = nil
		end
		-- fall damage (no ring-outs; falling only costs consciousness)
		local pos = f.root.Position
		local vy = f.root.AssemblyLinearVelocity.Y
		if vy > -6 then
			local drop = f.peakY - pos.Y
			-- coming down from its own jump (nobody hit it since): the fall counts from where it
			-- jumped, not from how high it went. A jump on flat ground never hurts, however a body
			-- in its hands tugged it about on the way up; jumping off a roof still does.
			if f.jumpAt > f.lastHit and t - f.jumpAt < 4 then
				drop = math.min(drop, f.jumpFromY - pos.Y)
			end
			-- (coming down on the body it's slamming: that took the fall)
			if drop > Config.FallSafeHeight and not CombatService.Cushioned(f, t) then
				local damage = math.min(Config.MaxFallDamage, (drop - Config.FallSafeHeight) * Config.FallDamagePerStud)
				if drop >= Config.LethalFall then
					damage = f.health + 100 -- (off a roof onto the street: nobody gets up from that)
				end
				local credit = fallCredit(f, t, 6)
				CombatService.ApplyDamage(
					f,
					damage,
					credit and credit.fighter,
					if credit then { name = `{credit.info.name} + fall`, code = credit.info.code, presetId = credit.info.presetId, author = credit.info.author } else nil,
					nil
				)
				EffectRemote:FireAllClients("Fall", pos, damage, nil)
				f.fallHurtAt = t
			end
			f.peakY = pos.Y
		elseif pos.Y > f.peakY then
			f.peakY = pos.Y
		end
		syncAttributes(f)
	end
	physicsGuard(dt)
end

-- Remotes ---------------------------------------------------------------------------------

-- Player bodies are simulated by their own clients, which drive the muscles and the balance.
-- While the server holds one (ownership revoked) it does that job here instead.
type ServerPose = { driver: Rig.Driver, state: FighterPoser.State, bal: Balance.Controller?, yaw: number }
local serverPoses: { [Model]: ServerPose } = {}
local LIMP_INPUT: Balance.Input = { mode = "limp", move = Vector3.zero, yaw = 0, strength = 1 }

posePlayers = function(dt: number)
	local t = now()
	for model in serverPoses do
		if not fighters[model] then
			serverPoses[model] = nil
		end
	end
	for model, f in fighters do
		if not f.player or not model.Parent then
			continue
		end
		local simulate = serverSimulates(f)
		local sp = serverPoses[model]
		if not simulate then
			if sp then
				sp.driver.simulate = false
			end
			continue
		end
		if not sp then
			local driver = Rig.TryDriver(model, true)
			if not driver then
				continue
			end
			local look = f.root.CFrame.LookVector
			sp = {
				driver = driver,
				state = FighterPoser.NewState(styleOf(f), driver.info),
				bal = Balance.new(model, driver.info),
				yaw = math.deg(math.atan2(-look.X, -look.Z)),
			}
			serverPoses[model] = sp
		end
		local s = sp :: ServerPose
		if not s.driver.simulate then
			-- (back from someone's hands: fresh footing, the muscles take the limbs from where they are)
			s.bal = Balance.new(model, s.driver.info)
			s.driver:Reset()
		end
		s.driver.simulate = true
		Rig.Unpower(f.humanoid)
		if not s.bal then
			s.bal = Balance.new(model, s.driver.info)
		end
		local b = s.bal
		local state = s.state
		local change = FighterPoser.SyncDown(state, model, Workspace:GetServerTimeNow())
		if change == "released" then
			s.driver:Reset()
		end
		if state.limp then
			if b then
				Balance.Step(b, dt, LIMP_INPUT, {})
			end
			continue -- a ragdoll: physics poses it
		end
		state.style = styleOf(f)
		local v = f.root.AssemblyLinearVelocity
		state.speed = Vector3.new(v.X, 0, v.Z).Magnitude
		local cur = f.current
		if cur and t - cur.start <= cur.stats.duration then
			state.move = cur.move
			state.moveTime = t - cur.start
		else
			state.move = nil
		end
		local hands: { [string]: Vector3 }? = nil
		local swings: { [string]: Vector2 }? = nil
		for hand, hold in f.holds do
			hands = hands or {}
			;(hands :: any)[hand] = hold.aim
			if hold.swing then
				swings = swings or {}
				;(swings :: any)[hand] = hold.swing
			end
		end
		-- hands that grip reach for what they hold
		local grips = Grip.HandTargets(model, f.root, s.driver.info)
		if grips then
			local merged: { [string]: Vector3 } = hands or {}
			for hand, point in grips do
				merged[hand] = point
			end
			hands = merged
		end
		state.hands = hands
		state.handSwing = swings
		local pose, strength = FighterPoser.Compute(state, dt)
		local awake = Balance.Strength(f.consciousness)
		local restrain, heldArms = Grip.Held(model)
		for _, side in Grip.Hands do
			s.driver:SetArmTone(side, if heldArms[side] then Config.GripArmTone else 1)
		end
		-- hurt limbs: weaker muscles, and hurt legs push the body around less hard
		for _, limb in Injury.Limbs do
			s.driver:SetLimbTone(limb, Injury.Tone(f.injury, limb))
		end
		local balanced = 1
		if b then
			balanced = Balance.Step(b, dt, {
				mode = if state.getUp then "getup" else "stand",
				restrain = restrain * Injury.Drive(f.injury),
				move = Vector3.zero,
				yaw = s.yaw + state.hipYaw,
				strength = if state.getUp then 1 else awake,
				getUp = state.getUp,
				getUpFace = state.getUpFace,
				getUpDrop = state.getUpDrop,
				getUpPitch = state.getUpPitch,
				freeLegs = state.moveLegs,
			}, pose)
			if state.getUp then
				s.yaw = b.getUpYaw
			end
		end
		s.driver:SetStrength(if state.getUp then FighterPoser.GetUpStrength(state.getUp) else strength * state.style.stats.jointStrength * awake * balanced)
		s.driver:SetPose(pose)
	end
end

-- Grip forces on the bodies the server simulates (bots, and players whose ownership it holds).
-- Bodies a client simulates get theirs from that client; anything the server put on one is
-- taken off the moment it stops simulating it.
local gripStates: { [Model]: Grip.State } = {}

local function serverSims(model: Model): boolean
	local f = fighters[model]
	return f ~= nil and serverSimulates(f)
end

local function gripStep(_dt: number)
	for model, state in gripStates do
		local f = fighters[model]
		if not f or not model.Parent or not serverSimulates(f) then
			Grip.Clear(state)
			gripStates[model] = nil
		end
	end
	for model, f in fighters do
		if not model.Parent or not serverSimulates(f) then
			continue
		end
		local state = gripStates[model]
		if not state then
			if not (f.grab or f.grabbedBy) then
				continue
			end
			state = Grip.NewState()
			gripStates[model] = state
		end
		Grip.Step(model, state :: Grip.State, serverSims)
	end
end

function CombatService.Start()
	EffectRemote = Remotes.Event("Effect")
	KnockbackRemote = Remotes.Event("Knockback")
	MoveStartRemote = Remotes.Event("MoveStart")
	HitConfirmRemote = Remotes.Event("HitConfirm")
	KillFeedRemote = Remotes.Event("KillFeed")
	LifeOverRemote = Remotes.Event("LifeOver")

	-- tuning the health (F2) applies at once, not only after a respawn: everyone keeps the same
	-- share of what they had (full stays full)
	local maxHealth = Config.MaxHealth
	Tuning.Changed:Connect(function(id: string)
		if id ~= "MaxHealth" then
			return
		end
		local new = Config.MaxHealth
		if new > 0 and maxHealth > 0 and new ~= maxHealth then
			for _, f in fighters do
				if not f.out then
					local max = new * f.fx.health
					f.health = math.clamp(f.health * max / math.max(1e-3, f.maxHealth), 0, max)
					f.maxHealth = max
				end
			end
		end
		maxHealth = new
	end)

	MoveStartRemote.OnServerEvent:Connect(function(player, binding)
		if type(binding) ~= "string" or #binding > 16 then
			return
		end
		if not RateLimiter.Allow(player, "MoveStart", 8, 10) then
			MoveStartRemote:FireClient(player, binding, "Too fast")
			return
		end
		local f = byPlayer[player]
		if not f then
			return
		end
		local ok, reason = CombatService.StartMove(f, binding, player:GetNetworkPing())
		if not ok then
			MoveStartRemote:FireClient(player, binding, reason)
		end
	end)

	-- victim, part, speed, binding, swing (the striker's velocity against the part: which way to
	-- knock), and for body impacts (binding "Impact") the name of the part that struck
	Remotes.Event("HitClaim").OnServerEvent:Connect(function(player, victimModel, partName, speed, binding, swing, strikerName)
		if not RateLimiter.Allow(player, "HitClaim", Config.MaxClaimsPerSecond, Config.MaxClaimsPerSecond) then
			return
		end
		local f = byPlayer[player]
		if not f then
			return
		end
		if binding == "Impact" then
			local iv, ip, is = validateImpact(f, victimModel, partName, speed, strikerName)
			if iv and ip and is then
				local cap = Config.ImpactSpeedCap + iv.root.AssemblyLinearVelocity.Magnitude
				CombatService.ApplyImpact(f, iv, ip, is, math.min(speed, cap), readSwing(swing))
			end
			return
		end
		local hand = if binding == "HoldLeft" then "Left" elseif binding == "HoldRight" then "Right" else nil
		if hand then
			local hv, hp = validateHandClaim(f, victimModel, partName, speed, hand)
			if hv and hp then
				-- (the speed is relative to the struck part: a victim moving into the fist adds to it)
				local cap = Config.HandSpeedCap + hv.root.AssemblyLinearVelocity.Magnitude
				CombatService.ApplyHandHit(f, hv, hp, math.min(speed, cap), hand, readSwing(swing))
			end
			return
		end
		local victim, part = validateClaim(f, victimModel, partName, speed, binding)
		if victim and part then
			local cap = speedCap(f.current) + victim.root.AssemblyLinearVelocity.Magnitude
			CombatService.ApplyHit(f, victim, part, math.min(speed, cap), readSwing(swing))
		end
	end)

	-- hand, held, aim (fist target in HumanoidRootPart space; sent ~12x a second while held),
	-- swing (how the mouse is moving the fist, -1..1 each way: turns the elbow)
	Remotes.Event("Hand").OnServerEvent:Connect(function(player, hand, on, aim, swing)
		if (hand ~= "Left" and hand ~= "Right") or type(on) ~= "boolean" or not RateLimiter.Allow(player, "Hand", 40, 40) then
			return
		end
		local f = byPlayer[player]
		if not f then
			return
		end
		local attrName = `KD_Aim{hand}`
		if on and not f.downed then
			-- fist target in root space; anything odd falls back to a raised fist
			local point = Vector3.new(if hand == "Left" then -0.5 else 0.5, 1.1, -0.9)
			if typeof(aim) == "Vector3" and aim.X == aim.X and aim.Y == aim.Y and aim.Z == aim.Z and aim.Magnitude < 5 then
				point = aim
			end
			local sw: Vector2? = nil
			if typeof(swing) == "Vector2" and swing.X == swing.X and swing.Y == swing.Y then
				sw = if swing.Magnitude > 1 then swing.Unit else swing
			end
			local hold = f.holds[hand]
			if hold then
				hold.aim = point
				hold.swing = sw
			else
				f.holds[hand] = { aim = point, swing = sw, hits = {} }
			end
			f.model:SetAttribute(attrName, point)
		else
			f.holds[hand] = nil
			f.model:SetAttribute(attrName, nil)
		end
	end)

	-- holding a direction while down (true on press, false on release)
	Remotes.Event("Stand").OnServerEvent:Connect(function(player, holding)
		if type(holding) ~= "boolean" or not RateLimiter.Allow(player, "Stand", 12, 12) then
			return
		end
		local f = byPlayer[player]
		if f and f.downed and not f.out then
			f.wantsUp = holding
		end
	end)

	-- knocked out or dead: respawn now (G)
	Remotes.Event("Respawn").OnServerEvent:Connect(function(player)
		if not RateLimiter.Allow(player, "Respawn", 2, 2) then
			return
		end
		local f = byPlayer[player]
		if f and f.out and now() - f.outStart >= Config.RespawnEarliest then
			respawn(f)
		end
	end)

	-- the player's client saw its own body fall over (a bad landing, a shove it couldn't catch):
	-- down right now rather than once this copy of the body (a little behind) has lain there a
	-- while. Falling only hurts the faller, but the body must look tipped here too, unless it's
	-- coming down from a jump (mid-flip this lagging copy can still look upright).
	Remotes.Event("Fell").OnServerEvent:Connect(function(player)
		if not RateLimiter.Allow(player, "Fell", 4, 4) then
			return
		end
		local f = byPlayer[player]
		local t = now()
		if not f or f.downed or f.out or not f.model.Parent or t < f.fallGrace then
			return
		end
		if t > f.jumpAirUntil + 0.5 and Ragdoll.Uprightness(f.model) > Config.FallTiltUp + 0.3 then
			return
		end
		fallOver(f, t)
	end)

	-- collapsing on purpose: a knockdown like any other (credited to a recent attacker, so it
	-- can't be used to dodge a loss)
	Remotes.Event("GiveUp").OnServerEvent:Connect(function(player)
		if not RateLimiter.Allow(player, "GiveUp", 1, 2) then
			return
		end
		local f = byPlayer[player]
		if not f or f.downed or not f.model.Parent then
			return
		end
		local t = now()
		local last = f.lastAttacker
		local credit = if last and t - last.time < 6 and last.fighter.model.Parent then last else nil
		local info: MoveInfo = if credit then credit.info else { name = "Gave up", author = 0 }
		CombatService.Knockdown(f, credit and credit.fighter, info)
		local look = f.root.CFrame.LookVector
		knockback(f, Vector3.new(-look.X, 0, -look.Z) * 5 + Vector3.new(0, 3, 0), 1, nil)
	end)

	Remotes.Event("Run").OnServerEvent:Connect(function(player, on)
		if type(on) ~= "boolean" or not RateLimiter.Allow(player, "Run", 10, 10) then
			return
		end
		local f = byPlayer[player]
		if f then
			f.running = on
		end
	end)

	-- hand, target model: take hold with that hand; no target: let go with it
	Remotes.Event("Grab").OnServerEvent:Connect(function(player, hand, targetModel)
		if hand ~= "Left" and hand ~= "Right" then
			return
		end
		local f = byPlayer[player]
		if not f then
			return
		end
		if targetModel == nil then
			CombatService.ReleaseGrab(f, false, hand) -- (letting go is never rate limited)
			return
		end
		if not RateLimiter.Allow(player, "Grab", 10, 10) then
			return
		end
		local target = typeof(targetModel) == "Instance" and fighters[targetModel :: any] or nil
		if target then
			CombatService.TryGrab(f, target, hand)
		end
	end)

	Remotes.Event("GrabBreak").OnServerEvent:Connect(function(player)
		if not RateLimiter.Allow(player, "GrabBreak", 12, 12) then
			return
		end
		local f = byPlayer[player]
		local by = f and f.grabbedBy
		if f and by then
			-- (both hands take longer to shake off, a strong grip and Iron Grip longer still)
			f.breakPresses += 1
			local need = Config.GrabBreakPresses * styleOf(by).stats.grabStrength * (if by.grabHands >= 2 then 1.5 else 1) + upgrade(by, "IronGrip")
			if f.breakPresses >= math.ceil(need) then
				CombatService.ReleaseGrab(by, false)
				by.grabCooldownUntil = now() + Config.GrabCooldown
			end
		end
	end)

	Remotes.Event("Throw").OnServerEvent:Connect(function(player)
		local f = byPlayer[player]
		if f and f.grab then
			CombatService.ReleaseGrab(f, true)
		end
	end)

	Remotes.Event("Jump").OnServerEvent:Connect(function(player)
		if not RateLimiter.Allow(player, "Jump", 3, 3) then
			return
		end
		local f = byPlayer[player]
		if f then
			CombatService.Jump(f)
		end
	end)

	Players.PlayerRemoving:Connect(function(player)
		revocations[player] = nil
		local f = byPlayer[player]
		if f then
			CombatService.Unregister(f.model)
		end
	end)

	RunService.Heartbeat:Connect(upkeep)
	RunService.PreSimulation:Connect(posePlayers)
	RunService.PreSimulation:Connect(gripStep)
end

return CombatService

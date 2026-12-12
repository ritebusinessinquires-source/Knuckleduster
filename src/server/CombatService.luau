--!strict
-- Server authority for fighting: move starts, hit claims, consciousness, stamina, guard, grabs,
-- knockdowns (knockouts, and bodies that physically fall over) and get-ups, fall damage and the
-- physics sanity checks. Clients simulate their own fighters; nothing they send changes
-- consciousness or score without passing the checks in this file.

local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Balance = require(Shared.Balance)
local Body = require(Shared.Body)
local Config = require(Shared.Config)
local HitMath = require(Shared.HitMath)
local Cosmetics = require(Shared.Cosmetics)
local FighterPoser = require(Shared.FighterPoser)
local MoveMath = require(Shared.MoveMath)
local MoveCodec = require(Shared.MoveCodec)
local MoveRunner = require(Shared.MoveRunner)
local Ragdoll = require(Shared.Ragdoll)
local Remotes = require(Shared.Remotes)
local Rig = require(Shared.Rig)
local Styles = require(Shared.Styles)
local Tuning = require(Shared.Tuning)
local Types = require(Shared.Types)

local MoveService = require(script.Parent.MoveService)
local ProfileService = require(script.Parent.ProfileService)
local RateLimiter = require(script.Parent.RateLimiter)

type Move = Types.Move

local CombatService = {}

-- A mouse-held hand: where it aims (UpperTorso space) and per-victim hit cooldowns.
export type Hold = { aim: Vector3, swing: Vector2?, hits: { [Model]: number } } -- aim = fist target, root space; swing = mouse motion (-1..1)

export type MoveInfo = { name: string, code: string?, presetId: string?, author: number }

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
	out: string?, -- "KO" (knocked out) or "Dead": no getting up, a respawn instead
	outStart: number,
	respawnAt: number,
	respawning: boolean,
	stamina: number,
	lastHit: number,
	bigHitAt: number, -- when it last took a hit of Config.KnockoutHit or more (floored soon after = out cold)
	lastStaminaUse: number,
	downed: boolean,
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
	guarding: boolean,
	cooldowns: { [string]: number },
	current: { binding: string, move: Move, stats: MoveMath.Stats, start: number, hits: { [Model]: boolean } }?,
	grab: { target: any, constraint: Instance, attachments: { Instance }, untilTime: number }?,
	grabbedBy: any?,
	grabCooldownUntil: number,
	breakPresses: number,
	dodgeCooldownUntil: number,
	jumpCooldownUntil: number,
	jumpAirUntil: number, -- a jump's expected landing plus its grace (moves started before then are jump kicks)
	allowFastUntil: number,
	inTraining: boolean,
	peakY: number,
	lastPos: Vector3,
	lastPosTime: number,
	strikes: { number },
	ownershipRevokedUntil: number,
	holds: { [string]: Hold }, -- mouse-held hands
	lastAttacker: { fighter: any, info: MoveInfo, time: number }?,
	sentConsciousness: number,
	sentHealth: number,
	sentStamina: number,
	airTime: number?,
	standHeight: number, -- pelvis height standing straight (Rig.Measure)
	fallTime: number, -- how long the body has been tipped over / slumped
	fallGrace: number, -- falls before this don't count (just spawned, just stood up)
}

local fighters: { [Model]: Fighter } = {}
local byPlayer: { [Player]: Fighter } = {}
local statsCache: { [Move]: MoveMath.Stats } = setmetatable({}, { __mode = "k" }) :: any
local knockdownCallbacks: { (Fighter?, Fighter, MoveInfo?) -> () } = {}

local EffectRemote: RemoteEvent
local KnockbackRemote: RemoteEvent
local MoveStartRemote: RemoteEvent
local HitConfirmRemote: RemoteEvent
local KillFeedRemote: RemoteEvent

local function now(): number
	return os.clock()
end

-- Tells every machine which move a fighter is doing (the simulating machine drives the muscles
-- with it; the others set the pelvis). Presets and taunts go by id; custom moves as JSON.
local function publishMove(f: Fighter, move: Move?, start: number?)
	if not move or not start then
		f.model:SetAttribute("KD_MoveT", 0)
		return
	end
	local key
	if Styles.FindMove(move.id) == move then
		key = "p:" .. move.id
	elseif Cosmetics.Taunts[move.id] == move then
		key = "t:" .. move.id
	else
		key = "j:" .. HttpService:JSONEncode(MoveCodec.Encode(move))
	end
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
	if force or math.abs(f.health - f.sentHealth) >= 0.5 then
		f.sentHealth = f.health
		setAttr(f, "Health", math.floor(f.health * 10 + 0.5) / 10)
	end
	if force or math.abs(f.stamina - f.sentStamina) >= 0.5 then
		f.sentStamina = f.stamina
		setAttr(f, "Stamina", math.floor(f.stamina * 10 + 0.5) / 10)
	end
end

local function moveInfo(move: Move): MoveInfo
	local preset = Styles.FindMove(move.id)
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
		out = nil,
		outStart = 0,
		respawnAt = 0,
		respawning = false,
		stamina = Config.MaxStamina,
		lastHit = -math.huge,
		bigHitAt = -math.huge,
		lastStaminaUse = -math.huge,
		downed = false,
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
		guarding = false,
		cooldowns = {},
		current = nil,
		grab = nil,
		grabbedBy = nil,
		grabCooldownUntil = 0,
		breakPresses = 0,
		dodgeCooldownUntil = 0,
		jumpCooldownUntil = 0,
		jumpAirUntil = 0,
		allowFastUntil = t + 2,
		inTraining = false,
		peakY = root.Position.Y,
		lastPos = root.Position,
		lastPosTime = t,
		strikes = {},
		ownershipRevokedUntil = 0,
		holds = {},
		lastAttacker = nil,
		sentConsciousness = -1,
		sentHealth = -1,
		sentStamina = -1,
		standHeight = Rig.Measure(model).standHeight,
		fallTime = 0,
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
	model:SetAttribute("Guarding", false)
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
	f.consciousness = Config.MaxConsciousness
	f.health = Config.MaxHealth
	f.out = nil
	f.respawning = false
	setAttr(f, "Out", nil)
	setAttr(f, "RespawnAt", nil)
	setAttr(f, "Respawning", nil)
	f.stamina = Config.MaxStamina
	f.cooldowns = {}
	f.current = nil
	publishMove(f, nil)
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
			-- a custom move equipped on this hotbar key overrides the class move
			local id = d.slots[tonumber(slot) :: number]
			local custom = if id and id ~= "" then MoveService.GetMove(player, id) else nil
			if custom then
				return custom
			end
		end
		if binding == "Test" then
			return if f.inTraining then MoveService.GetTestMove(player) else nil
		end
	end
	local style = styleOf(f)
	local id = style.bindings[binding]
	return id and style.moves[id] or nil
end

-- Returns ok, reason. Shared by player remotes and bots.
function CombatService.StartMove(f: Fighter, binding: string, latency: number?): (boolean, string?)
	local t = now()
	if f.downed then
		return false, "Down"
	end
	if f.grabbedBy then
		return false, "Grabbed"
	end
	if f.grab then
		return false, "Grabbing"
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
	if f.guarding then
		f.guarding = false
		setAttr(f, "Guarding", false)
	end
	f.stamina = math.max(0, f.stamina - stats.staminaCost)
	f.lastStaminaUse = t
	local start = t - math.clamp(latency or 0, 0, 0.2)
	f.current = { binding = binding, move = move, stats = stats, start = start, hits = {} }
	f.cooldowns[move.id] = start + stats.duration + move.cooldown
	publishMove(f, move, start)
	if move.lunge and move.lunge ~= 0 then
		f.allowFastUntil = t + stats.duration + 0.5
	end
	if t < f.jumpAirUntil then
		-- a jump kick (or punch): it throws the body forward and may come down mid-move, so it
		-- gets the move's time to land too
		f.allowFastUntil = math.max(f.allowFastUntil, t + stats.duration + 0.5)
		f.fallGrace = math.max(f.fallGrace, t + stats.duration + 0.3)
	end
	syncAttributes(f)
	return true, nil
end

-- Damage ----------------------------------------------------------------------------------


-- Knockback goes to whoever simulates the body: the player's client, or here for bots (and
-- players whose body the server holds). The whole body is shoved (it has to step or brake, or
-- it falls over), the struck part snaps away from the hit and the muscles pull it back; a
-- knockdown flings the whole limp body.
local function knockback(f: Fighter, velocity: Vector3, loosen: number, partName: string?)
	-- the speed check waits until the body could have slid to a stop (big hits throw you far)
	f.allowFastUntil = math.max(f.allowFastUntil, now() + 1 + velocity.Magnitude / 80)
	if f.player and homeOwner(f) == f.player and not f.grabbedBy then
		KnockbackRemote:FireClient(f.player, velocity, loosen, partName)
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
	return homeOwner(f) == nil
end

local function goLimp(f: Fighter)
	f.gettingUp = false
	Ragdoll.Engage(f.model, true)
	-- (each limb is its own assembly: keep them all with the fighter's simulator)
	task.delay(0.05, function()
		if f.model.Parent and f.downed then
			setOwner(f.model, homeOwner(f))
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
			setOwner(f.model, homeOwner(f))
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
	end
	if f.out ~= "Dead" then
		f.out = kind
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
		end
	end)
end

-- `knockout`: out cold. Knocked out, the fighter doesn't get up again; it respawns.
function CombatService.Knockdown(victim: Fighter, attacker: Fighter?, info: MoveInfo?, knockout: boolean?)
	if victim.downed then
		if knockout and not victim.out then
			goOut(victim, "KO")
		end
		return
	end
	local t = now()
	victim.downed = true
	victim.downStart = t
	setAttr(victim, "KnockedOut", knockout == true)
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
	victim.guarding = false
	victim.current = nil
	victim.holds = {}
	victim.model:SetAttribute("KD_AimLeft", nil)
	victim.model:SetAttribute("KD_AimRight", nil)
	publishMove(victim, nil)
	setAttr(victim, "Guarding", false)
	setAttr(victim, "Downed", true)
	if victim.grab then
		CombatService.ReleaseGrab(victim, false)
	end
	if victim.grabbedBy then
		CombatService.ReleaseGrab(victim.grabbedBy, false)
	end
	goLimp(victim)
	if knockout then
		goOut(victim, if victim.health <= 0 then "Dead" else "KO")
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
end

function CombatService.ApplyDamage(victim: Fighter, damage: number, attacker: Fighter?, info: MoveInfo?, push: Vector3?, partName: string?)
	local t = now()
	if victim.isDummy then
		victim.lastHit = t
	end
	victim.health = math.max(0, victim.health - damage)
	if victim.downed then
		if victim.health <= 0 and victim.out ~= "Dead" then
			-- beaten on the floor until there was nothing left
			local wasOut = victim.out
			goOut(victim, "Dead")
			if wasOut ~= "Dead" then
				KillFeedRemote:FireAllClients({
					attacker = if attacker then (if attacker.player then attacker.player.DisplayName else attacker.model.Name) else nil,
					victim = if victim.player then victim.player.DisplayName else victim.model.Name,
					move = info and info.name or (if attacker then "Hit" else "Fall"),
					code = info and info.code,
					presetId = info and info.presetId,
					attackerUserId = attacker and attacker.player and attacker.player.UserId,
					out = "Dead",
				})
			end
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
		return
	end
	victim.consciousness = math.max(0, victim.consciousness - damage * consciousnessHit(partName))
	victim.lastHit = t
	if damage >= Config.KnockoutHit then
		victim.bigHitAt = t -- if this puts the body on the floor, it's a knockout (see upkeep)
	end
	if attacker and info then
		victim.lastAttacker = { fighter = attacker, info = info, time = t }
	end
	syncAttributes(victim)
	if victim.consciousness <= 0 or victim.health <= 0 then
		-- knocked out cold (or dead)
		CombatService.Knockdown(victim, attacker, info, true)
		if push then
			knockback(victim, push * Config.KnockdownFling + Vector3.new(0, Config.KnockdownLift, 0), 1, partName)
		end
	elseif push then
		-- still awake: the shove itself may be enough to knock the body over (Balance.luau)
		knockback(victim, push, math.clamp(damage / Config.MaxHitDamage, 0.2, 1), partName)
	end
end

-- Shared by validated player claims and trusted server bots.
function CombatService.ApplyHit(attacker: Fighter, victim: Fighter, part: BasePart, speed: number): number?
	local cur = attacker.current
	if not cur then
		return nil
	end
	cur.hits[victim.model] = true
	local move = cur.move
	local mult = Config.PartMultipliers[part.Name] or 0.8
	if move.hand == "Kick" then
		mult *= styleOf(attacker).stats.kickDamage
	end
	local damage = HitMath.Damage(speed, mult) -- faster punches hurt more (shared/HitMath)
	if victim.guarding and Config.ArmParts[part.Name] then
		damage *= 1 - styleOf(victim).stats.guardReduction
	end
	-- hitting the arm that holds you breaks the grab
	local grabber = victim.grab
	if attacker.grabbedBy == victim and grabber and string.find(part.Name, "Right") and string.find(part.Name, "Arm") then
		CombatService.ReleaseGrab(victim, false)
	end
	local dir = victim.root.Position - attacker.root.Position
	dir = Vector3.new(dir.X, 0, dir.Z)
	dir = if dir.Magnitude > 0.01 then dir.Unit else attacker.root.CFrame.LookVector
	local push = dir * HitMath.Knockback(damage)
	CombatService.ApplyDamage(victim, damage, attacker, moveInfo(move), push, part.Name)
	EffectRemote:FireAllClients("Hit", part.Position, damage, hitColor(attacker))
	if attacker.player then
		HitConfirmRemote:FireClient(attacker.player, victim.model, damage, part.Name, part.Position, speed, push.Magnitude)
	end
	return damage
end

-- A hit from a mouse-held hand (no move running). Damage follows the swing speed, as for moves.
function CombatService.ApplyHandHit(attacker: Fighter, victim: Fighter, part: BasePart, speed: number, hand: string): number
	local mult = (Config.PartMultipliers[part.Name] or 0.8) * Config.HandDamageScale
	local damage = HitMath.Damage(speed, mult)
	if victim.guarding and Config.ArmParts[part.Name] then
		damage *= 1 - styleOf(victim).stats.guardReduction
	end
	attacker.stamina = math.max(0, attacker.stamina - Config.HandStamina)
	attacker.lastStaminaUse = now()
	local dir = victim.root.Position - attacker.root.Position
	dir = Vector3.new(dir.X, 0, dir.Z)
	dir = if dir.Magnitude > 0.01 then dir.Unit else attacker.root.CFrame.LookVector
	local info: MoveInfo = { name = `{hand} Hand`, author = 0 }
	local push = dir * HitMath.Knockback(damage)
	CombatService.ApplyDamage(victim, damage, attacker, info, push, part.Name)
	EffectRemote:FireAllClients("Hit", part.Position, damage, hitColor(attacker))
	if attacker.player then
		HitConfirmRemote:FireClient(attacker.player, victim.model, damage, part.Name, part.Position, speed, push.Magnitude)
	end
	syncAttributes(attacker)
	return damage
end

local function validateHandClaim(attacker: Fighter, victimModel: any, partName: any, speed: any, hand: string): (Fighter?, BasePart?)
	local hold = attacker.holds[hand]
	if not hold or attacker.downed or attacker.grab or attacker.grabbedBy then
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
	if not part or not part:IsA("BasePart") or Config.PartMultipliers[partName] == nil then
		return nil, nil
	end
	local reach = Config.BaseReach + styleOf(attacker).stats.reach + victim.root.AssemblyLinearVelocity.Magnitude * 0.15
	if (part.Position - attacker.root.Position).Magnitude > reach then
		return nil, nil
	end
	-- the hand must be near the part as the server sees them (the server poses its own copy from the aim)
	local near = false
	for _, name in Body.Strikers[hand] do
		local s = attacker.model:FindFirstChild(name)
		if s and s:IsA("BasePart") then
			local slack = (s.Size.Magnitude + part.Size.Magnitude) / 2 + 2.5 + victim.root.AssemblyLinearVelocity.Magnitude * 0.12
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
	if not part or not part:IsA("BasePart") or Config.PartMultipliers[partName] == nil then
		return nil, nil, "part"
	end
	local stats = cur.stats
	local style = styleOf(attacker)
	local reach = Config.BaseReach + stats.reach + style.stats.reach + math.max(cur.move.lunge or 0, 0) * 0.5
	reach += victim.root.AssemblyLinearVelocity.Magnitude * 0.15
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
			local slack = (s.Size.Magnitude + part.Size.Magnitude) / 2 + 2.5 + victim.root.AssemblyLinearVelocity.Magnitude * 0.12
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

function CombatService.TryGrab(f: Fighter, target: Fighter): (boolean, string?)
	local t = now()
	if f.downed or f.grab or f.grabbedBy or f.current and t < f.current.start + f.current.stats.duration then
		return false, "busy"
	end
	if t < f.grabCooldownUntil then
		return false, "cooldown"
	end
	if f.stamina < Config.GrabStamina then
		return false, "stamina"
	end
	if target == f or target.downed or target.grabbedBy or target.grab or t < target.invulnUntil then
		return false, "target"
	end
	local style = styleOf(f)
	local offset = target.root.Position - f.root.Position
	if offset.Magnitude > style.stats.grabRange + 1.5 then
		return false, "range"
	end
	local flat = Vector3.new(offset.X, 0, offset.Z)
	if flat.Magnitude > 0.5 and f.root.CFrame.LookVector:Dot(flat.Unit) < 0.1 then
		return false, "facing"
	end
	local hand = f.model:FindFirstChild("RightLowerArm") :: BasePart? -- (the fist is its end)
	local torso = target.model:FindFirstChild("UpperTorso") :: BasePart?
	if not hand or not torso then
		return false, "parts"
	end
	f.stamina -= Config.GrabStamina
	f.lastStaminaUse = t
	f.grabCooldownUntil = t + Config.GrabCooldown
	local fistCf = Body.FistOffset(hand)
	local local0 = torso.CFrame:PointToObjectSpace((hand.CFrame * fistCf).Position)
	local half = torso.Size / 2
	local a1 = Instance.new("Attachment")
	a1.Name = "KD_GrabPoint"
	a1.Position = Vector3.new(math.clamp(local0.X, -half.X, half.X), math.clamp(local0.Y, -half.Y, half.Y), -half.Z)
	a1.Parent = torso
	local a0 = Instance.new("Attachment")
	a0.Name = "KD_GrabHand"
	a0.CFrame = fistCf
	a0.Parent = hand
	local socket = Instance.new("BallSocketConstraint")
	socket.Name = "KD_Grab"
	socket.Attachment0 = a0
	socket.Attachment1 = a1
	socket.Parent = hand
	-- the server simulates the held body: a client never gets to move someone else
	setOwner(target.model, nil)
	target.grabbedBy = f
	target.breakPresses = 0
	target.guarding = false
	setAttr(target, "Guarding", false)
	setAttr(target, "Grabbed", true)
	setAttr(f, "Grabbing", true)
	f.grab = {
		target = target,
		constraint = socket,
		attachments = { a0, a1 },
		untilTime = t + (Config.GrabMaxTime + 0.2 * upgrade(f, "IronGrip")) * styleOf(f).stats.grabStrength,
	}
	syncAttributes(f)
	return true, nil
end

function CombatService.ReleaseGrab(f: Fighter, thrown: boolean)
	local g = f.grab
	if not g then
		return
	end
	f.grab = nil
	setAttr(f, "Grabbing", false)
	local target = g.target :: Fighter
	g.constraint:Destroy()
	for _, a in g.attachments do
		a:Destroy()
	end
	target.grabbedBy = nil
	if target.model.Parent then
		target.fallGrace = math.max(target.fallGrace, now() + 1)
		setAttr(target, "Grabbed", false)
		setOwner(target.model, homeOwner(target))
		target.allowFastUntil = now() + 1.5
		if thrown then
			local look = f.root.CFrame.LookVector
			local push = Vector3.new(look.X, 0, look.Z).Unit * Config.ThrowSpeed + Vector3.new(0, 30, 0)
			local damage = Config.ThrowDamage * styleOf(f).stats.grabStrength
			local info: MoveInfo = {
				name = if f.styleId == "Grappler" then "Hip Throw" else "Throw",
				presetId = nil,
				code = nil,
				author = 0,
			}
			task.delay(0.1, function()
				if target.model.Parent then
					CombatService.ApplyDamage(target, damage, f, info, push)
					EffectRemote:FireAllClients("Hit", target.root.Position, damage, hitColor(f))
				end
			end)
		end
	end
end

-- Dodge -----------------------------------------------------------------------------------

function CombatService.Dodge(f: Fighter): boolean
	local t = now()
	if f.downed or f.grabbedBy or f.grab or t < f.dodgeCooldownUntil or f.stamina < Config.DodgeStamina then
		return false
	end
	f.stamina -= Config.DodgeStamina
	f.lastStaminaUse = t
	f.dodgeCooldownUntil = t + Config.DodgeCooldown
	f.allowFastUntil = t + 0.8
	syncAttributes(f)
	return true
end

-- Jump flip (Space): the client throws its own body up and spins it. The server only checks the
-- fighter stood on the floor, charges stamina, and gives the jump time to come down before a
-- tipped-over body counts as a fall (a bad landing still does, once that's up).
local jumpRay = RaycastParams.new()
jumpRay.FilterType = Enum.RaycastFilterType.Exclude

function CombatService.Jump(f: Fighter): boolean
	local t = now()
	if f.downed or f.grabbedBy or f.grab or t < f.jumpCooldownUntil or f.stamina < Config.JumpStamina then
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
	f.fallGrace = math.max(f.fallGrace, t + air + Config.JumpLandGrace)
	f.jumpAirUntil = t + air + Config.JumpLandGrace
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
		setOwner(f.model, nil)
		task.delay(hold + 0.1, function()
			if f.model.Parent and not f.grabbedBy then
				setOwner(f.model, homeOwner(f))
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

local function upkeep(dt: number)
	local t = now()
	for model, f in fighters do
		if not model.Parent then
			continue
		end
		-- stamina and consciousness come back
		if t - f.lastStaminaUse > Config.StaminaRegenDelay and f.stamina < Config.MaxStamina then
			f.stamina = math.min(Config.MaxStamina, f.stamina + Config.StaminaRegen * dt)
		end
		if not f.downed and t - f.lastHit > (if f.isDummy then 1 else Config.ConsciousnessRegenDelay) and f.consciousness < Config.MaxConsciousness then
			f.consciousness = math.min(Config.MaxConsciousness, f.consciousness + Config.ConsciousnessRegen * (if f.isDummy then 3 else 1) * dt)
		end
		-- fallen over: the body tipped past the point of no return (or slumped to the floor)
		if not f.downed and not f.grabbedBy and t >= f.fallGrace then
			local fallen = Ragdoll.Uprightness(model) < Config.FallTiltUp
			if not fallen then
				local lower = model:FindFirstChild("LowerTorso")
				if lower and lower:IsA("BasePart") then
					groundParams.FilterDescendantsInstances = { model }
					local hit = workspace:Raycast(lower.Position, Vector3.new(0, -f.standHeight, 0), groundParams)
					fallen = hit ~= nil and lower.Position.Y - hit.Position.Y < f.standHeight * 0.42
				end
			end
			f.fallTime = if fallen then f.fallTime + dt else 0
			if f.fallTime >= Config.FallTiltTime then
				f.fallTime = 0
				local last = f.lastAttacker
				local credit = if last and t - last.time < Config.FallCredit and last.fighter.model.Parent then last else nil
				local info: MoveInfo = if credit
					then { name = credit.info.name, code = credit.info.code, presetId = credit.info.presetId, author = credit.info.author }
					else { name = "Fell over", author = 0 }
				-- a big hit that put you on the floor knocks you out
				local knockout = t - f.bigHitAt <= Config.KnockoutFallWindow
				CombatService.Knockdown(f, credit and credit.fighter, info, knockout)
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
		-- grab timeout / validity
		local g = f.grab
		if g then
			local target = g.target :: Fighter
			if t > g.untilTime or not target.model.Parent or f.downed then
				CombatService.ReleaseGrab(f, false)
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
			if drop > Config.FallSafeHeight then
				local damage = math.min(Config.MaxFallDamage, (drop - Config.FallSafeHeight) * Config.FallDamagePerStud)
				local last = f.lastAttacker
				local credit = if last and t - last.time < 6 then last else nil
				CombatService.ApplyDamage(
					f,
					damage,
					credit and credit.fighter,
					if credit then { name = `{credit.info.name} + fall`, code = credit.info.code, presetId = credit.info.presetId, author = credit.info.author } else nil,
					nil
				)
				EffectRemote:FireAllClients("Fall", pos, damage, nil)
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
-- While the server holds one (grabbed, or ownership revoked) it does that job here instead.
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
		state.guarding = f.guarding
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
		state.hands = hands
		state.handSwing = swings
		local pose, strength = FighterPoser.Compute(state, dt)
		local awake = Balance.Strength(f.consciousness)
		local balanced = 1
		if b then
			balanced = Balance.Step(b, dt, {
				mode = if state.getUp then "getup" elseif f.grabbedBy then "held" else "stand",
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
		s.driver:SetStrength(if state.getUp then 2 else strength * state.style.stats.jointStrength * awake * balanced)
		s.driver:SetPose(pose)
	end
end

function CombatService.Start()
	EffectRemote = Remotes.Event("Effect")
	KnockbackRemote = Remotes.Event("Knockback")
	MoveStartRemote = Remotes.Event("MoveStart")
	HitConfirmRemote = Remotes.Event("HitConfirm")
	KillFeedRemote = Remotes.Event("KillFeed")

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

	Remotes.Event("HitClaim").OnServerEvent:Connect(function(player, victimModel, partName, speed, binding)
		if not RateLimiter.Allow(player, "HitClaim", Config.MaxClaimsPerSecond, Config.MaxClaimsPerSecond) then
			return
		end
		local f = byPlayer[player]
		if not f then
			return
		end
		local hand = if binding == "HoldLeft" then "Left" elseif binding == "HoldRight" then "Right" else nil
		if hand then
			local hv, hp = validateHandClaim(f, victimModel, partName, speed, hand)
			if hv and hp then
				-- (the speed is relative to the struck part: a victim moving into the fist adds to it)
				local cap = Config.HandSpeedCap + hv.root.AssemblyLinearVelocity.Magnitude
				CombatService.ApplyHandHit(f, hv, hp, math.min(speed, cap), hand)
			end
			return
		end
		local victim, part = validateClaim(f, victimModel, partName, speed, binding)
		if victim and part then
			local cap = speedCap(f.current) + victim.root.AssemblyLinearVelocity.Magnitude
			CombatService.ApplyHit(f, victim, part, math.min(speed, cap))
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
		if on and not f.downed and not f.grabbedBy then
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

	-- collapsing on purpose: a knockdown like any other (credited to a recent attacker, so it
	-- can't be used to dodge a loss)
	Remotes.Event("GiveUp").OnServerEvent:Connect(function(player)
		if not RateLimiter.Allow(player, "GiveUp", 1, 2) then
			return
		end
		local f = byPlayer[player]
		if not f or f.downed or f.grabbedBy or not f.model.Parent then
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

	Remotes.Event("Guard").OnServerEvent:Connect(function(player, on)
		if type(on) ~= "boolean" or not RateLimiter.Allow(player, "Guard", 10, 10) then
			return
		end
		local f = byPlayer[player]
		if not f or f.downed or f.grabbedBy or f.grab then
			return
		end
		f.guarding = on
		setAttr(f, "Guarding", on)
	end)

	Remotes.Event("Grab").OnServerEvent:Connect(function(player, targetModel)
		if not RateLimiter.Allow(player, "Grab", 2, 2) then
			return
		end
		local f = byPlayer[player]
		local target = typeof(targetModel) == "Instance" and fighters[targetModel :: any] or nil
		if f and target then
			CombatService.TryGrab(f, target)
		end
	end)

	Remotes.Event("GrabBreak").OnServerEvent:Connect(function(player)
		if not RateLimiter.Allow(player, "GrabBreak", 12, 12) then
			return
		end
		local f = byPlayer[player]
		if f and f.grabbedBy then
			f.breakPresses += 1
			if f.breakPresses >= Config.GrabBreakPresses then
				CombatService.ReleaseGrab(f.grabbedBy, false)
			end
		end
	end)

	Remotes.Event("Throw").OnServerEvent:Connect(function(player)
		local f = byPlayer[player]
		if f and f.grab then
			CombatService.ReleaseGrab(f, true)
		end
	end)

	Remotes.Event("Dodge").OnServerEvent:Connect(function(player)
		if not RateLimiter.Allow(player, "Dodge", 3, 3) then
			return
		end
		local f = byPlayer[player]
		if f then
			CombatService.Dodge(f)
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
end

return CombatService

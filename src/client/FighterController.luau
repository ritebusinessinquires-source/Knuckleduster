--!strict
-- Drives the local player's procedurally animated fighter: style stance, walk cycle, predicted
-- moves, lunges, mouse-held hands, hit reporting (claims only; the server decides damage),
-- knockback, knockdowns and get-ups, guard, grabs and dodges.

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Cosmetics = require(Shared.Cosmetics)
local FighterPoser = require(Shared.FighterPoser)
local Impulse = require(Shared.Impulse)
local MoveMath = require(Shared.MoveMath)
local Remotes = require(Shared.Remotes)
local Rig = require(Shared.Rig)
local Styles = require(Shared.Styles)
local Types = require(Shared.Types)

local CameraController = require(script.Parent.CameraController)
local State = require(script.Parent.State)

type Move = Types.Move

local FighterController = {}

local player = Players.LocalPlayer

local MoveStartRemote = Remotes.Event("MoveStart")
local HitClaimRemote = Remotes.Event("HitClaim")
local GuardRemote = Remotes.Event("Guard")
local GrabRemote = Remotes.Event("Grab")
local GrabBreakRemote = Remotes.Event("GrabBreak")
local ThrowRemote = Remotes.Event("Throw")
local DodgeRemote = Remotes.Event("Dodge")
local HandRemote = Remotes.Event("Hand")

type Current = { binding: string, move: Move, stats: MoveMath.Stats, start: number, lunged: boolean, hits: { [Model]: boolean } }

local char: Model? = nil
local driver: Rig.Driver? = nil
local humanoid: Humanoid? = nil
local root: BasePart? = nil
local facing: AlignOrientation? = nil
local poser: FighterPoser.State = FighterPoser.NewState(Styles.ById[Styles.Default])
local current: Current? = nil
local queued: { binding: string, at: number }? = nil
local cooldowns: { [string]: number } = {}
local guardHeld = false
local looseUntil = 0
local downed = false
local lastDodge = 0
local testMove: Move? = nil
local nextMaintain = 0
-- mouse-held hands: hand -> press time
local handsHeld: { [string]: number } = {}
local handHits: { [string]: { [Model]: number } } = { Left = {}, Right = {} }
local TAP_TIME = 0.2
local nextHandSend = 0
local statsCache: { [Move]: MoveMath.Stats } = setmetatable({}, { __mode = "k" }) :: any

local messageEvent = Instance.new("BindableEvent")
FighterController.Message = messageEvent.Event -- short feedback text for the HUD

local function statsFor(move: Move): MoveMath.Stats
	local s = statsCache[move]
	if not s then
		s = MoveMath.Analyze(move)
		statsCache[move] = s
	end
	return s
end

local function attr(name: string): any
	return char and char:GetAttribute(name)
end

function FighterController.SetTestMove(move: Move?)
	testMove = move
end

-- Seconds left on a move's cooldown, and the full lockout it started with.
local cooldownTotal: { [string]: number } = {}
function FighterController.CooldownLeft(moveId: string?): (number, number)
	if not moveId then
		return 0, 0
	end
	local left = (cooldowns[moveId] or 0) - os.clock()
	return math.max(0, left), cooldownTotal[moveId] or 0
end

function FighterController.Character(): Model?
	return char
end

-- Same resolution rules as CombatService.ResolveMove, using the cached profile view.
function FighterController.Resolve(binding: string): Move?
	local profile = State.Profile
	if binding == "Taunt" then
		local id = profile and profile.cosmetics.equipped.Taunt
		return id and Cosmetics.Taunts[id] or nil
	end
	local slot = string.match(binding, "^Slot(%d)$")
	if slot then
		local id = profile and profile.slots[tonumber(slot) :: number]
		local custom = if id and id ~= "" then profile.moves[id] else nil
		if custom then
			return custom
		end
	end
	if binding == "Test" then
		return if player:GetAttribute("InTraining") then testMove else nil
	end
	local style = Styles.ById[(attr("Style") or Styles.Default) :: string]
	local id = style and style.bindings[binding]
	return id and style.moves[id] or nil
end

local function canAct(): boolean
	return char ~= nil and not downed and attr("Grabbed") ~= true and not State.InEditor
end

local function startNow(binding: string, move: Move): boolean
	local t = os.clock()
	local stats = statsFor(move)
	local stamina = (attr("Stamina") or 0) :: number
	if stamina < stats.staminaCost * 0.5 then
		messageEvent:Fire("Out of stamina!")
		return false
	end
	if t < (cooldowns[move.id] or 0) then
		return false
	end
	if guardHeld then
		guardHeld = false
		GuardRemote:FireServer(false)
	end
	current = { binding = binding, move = move, stats = stats, start = t, lunged = false, hits = {} }
	cooldowns[move.id] = t + stats.duration + move.cooldown
	cooldownTotal[move.id] = stats.duration + move.cooldown
	MoveStartRemote:FireServer(binding)
	return true
end

-- A downed fighter close in front turns Kick into the class Stomp.
local function downedNearby(): boolean
	local r = root
	if not r then
		return false
	end
	local look = r.CFrame.LookVector
	for _, m in CollectionService:GetTagged("KD_Fighter") do
		if m:IsA("Model") and m ~= char and m:GetAttribute("Downed") then
			local mr = m:FindFirstChild("HumanoidRootPart")
			if mr and mr:IsA("BasePart") then
				local off = mr.Position - r.Position
				if off.Magnitude < 6 and look:Dot(off.Unit) > 0 then
					return true
				end
			end
		end
	end
	return false
end

function FighterController.Use(binding: string)
	if not canAct() then
		return
	end
	if attr("Grabbing") == true and binding ~= "Taunt" then
		ThrowRemote:FireServer()
		return
	end
	if binding == "Kick" and downedNearby() then
		binding = "Stomp"
	end
	local move = FighterController.Resolve(binding)
	if not move then
		if string.match(binding, "^Slot") then
			messageEvent:Fire("Nothing on that key. Equip a move in Menu > Moves.")
		end
		return
	end
	local t = os.clock()
	local cur = current
	if cur and t < cur.start + cur.stats.duration * 0.8 then
		queued = { binding = binding, at = t } -- buffer one input
		return
	end
	startNow(binding, move)
end

-- Hold a mouse button to take direct control of that hand: it reaches where you aim and
-- follows the camera, so swinging the mouse swings the fist. A quick tap throws the class's
-- basic strike for that hand instead.
function FighterController.SetHand(hand: string, on: boolean)
	if on then
		if handsHeld[hand] or not canAct() then
			return
		end
		handsHeld[hand] = os.clock()
		table.clear(handHits[hand])
		HandRemote:FireServer(hand, true)
	else
		local pressed = handsHeld[hand]
		if not pressed then
			return
		end
		handsHeld[hand] = nil
		HandRemote:FireServer(hand, false)
		if os.clock() - pressed < TAP_TIME then
			FighterController.Use(if hand == "Left" then "Basic1" else "Basic2")
		end
	end
end

-- Posable joints found on your character (8 when the rig is healthy), nil before spawn.
function FighterController.RigJoints(): number?
	local d = driver
	return if d then d:JointCount() else nil
end

function FighterController.HandHeld(hand: string): boolean
	return handsHeld[hand] ~= nil
end

function FighterController.SetGuard(on: boolean)
	if on and not canAct() then
		return
	end
	if guardHeld ~= on then
		guardHeld = on
		GuardRemote:FireServer(on)
	end
end

function FighterController.Grab()
	if not canAct() or not char or not root then
		return
	end
	if attr("Grabbing") == true then
		ThrowRemote:FireServer()
		return
	end
	local best, bestDist = nil, 7
	local look = (root :: BasePart).CFrame.LookVector
	for _, m in CollectionService:GetTagged("KD_Fighter") do
		if m:IsA("Model") and m ~= char then
			local r = m:FindFirstChild("HumanoidRootPart")
			if r and r:IsA("BasePart") then
				local off = r.Position - (root :: BasePart).Position
				local d = off.Magnitude
				if d < bestDist and look:Dot(off.Unit) > 0.2 then
					best, bestDist = m, d
				end
			end
		end
	end
	if best then
		GrabRemote:FireServer(best)
	end
end

function FighterController.Mash()
	if attr("Grabbed") == true then
		GrabBreakRemote:FireServer()
	end
end

function FighterController.Dodge()
	if not canAct() or not humanoid or not root then
		return
	end
	local t = os.clock()
	if t - lastDodge < Config.DodgeCooldown or ((attr("Stamina") or 0) :: number) < Config.DodgeStamina then
		return
	end
	lastDodge = t
	local h = humanoid :: Humanoid
	local r = root :: BasePart
	local dir = h.MoveDirection
	if dir.Magnitude < 0.1 then
		dir = -r.CFrame.LookVector
	end
	dir = Vector3.new(dir.X, 0, dir.Z).Unit
	Impulse.Apply(r, Vector3.new(dir.X * Config.DodgeSpeed, 4, dir.Z * Config.DodgeSpeed), 0.18)
	DodgeRemote:FireServer()
end

-- Hit detection ---------------------------------------------------------------------------

local STRIKERS = {
	Left = { "LeftHand", "LeftLowerArm" },
	Right = { "RightHand", "RightLowerArm" },
	Kick = { "RightFoot", "RightLowerLeg" },
	Head = { "Head" },
	Torso = { "UpperTorso" },
}

local overlap = OverlapParams.new()
overlap.FilterType = Enum.RaycastFilterType.Exclude
overlap.CollisionGroup = "KD_Hit" -- body parts sit in KD_Body, which only KD_Hit queries see

local function detectHits(cur: Current, live: boolean)
	local d = driver
	if not char or not d then
		return
	end
	overlap.FilterDescendantsInstances = { char }
	local names = STRIKERS[cur.move.striker or cur.move.hand]
	for _, name in names do
		local striker = char:FindFirstChild(name)
		if not striker or not striker:IsA("BasePart") then
			continue
		end
		-- tracked every frame of the move so the speed is known when it goes live
		local speed = d:PartSpeed(striker)
		if not live or speed < Config.MinContactSpeed then
			continue
		end
		local touched: { [Model]: BasePart } = {}
		local bestDist: { [Model]: number } = {}
		for _, p in Workspace:GetPartBoundsInBox(striker.CFrame, striker.Size + Vector3.new(0.6, 0.6, 0.6), overlap) do
			local m = p:FindFirstAncestorOfClass("Model")
			if m and m:GetAttribute("KD_Fighter") and not cur.hits[m] and Config.PartMultipliers[p.Name] then
				local d = (p.Position - striker.Position).Magnitude
				if not bestDist[m] or d < bestDist[m] then
					touched[m] = p
					bestDist[m] = d
				end
			end
		end
		for m, p in touched do
			cur.hits[m] = true
			HitClaimRemote:FireServer(m, p.Name, speed, cur.binding)
		end
	end
end

local HAND_PARTS = { Left = { "LeftHand", "LeftLowerArm" }, Right = { "RightHand", "RightLowerArm" } }

local function detectHandHits(hand: string)
	local d = driver
	if not char or not d then
		return
	end
	overlap.FilterDescendantsInstances = { char }
	local t = os.clock()
	local hits = handHits[hand]
	for _, name in HAND_PARTS[hand] do
		local striker = char:FindFirstChild(name)
		if not striker or not striker:IsA("BasePart") then
			continue
		end
		local speed = d:PartSpeed(striker)
		if speed < Config.HandMinSpeed then
			continue
		end
		for _, p in Workspace:GetPartBoundsInBox(striker.CFrame, striker.Size + Vector3.new(0.5, 0.5, 0.5), overlap) do
			local m = p:FindFirstAncestorOfClass("Model")
			if m and m:GetAttribute("KD_Fighter") and Config.PartMultipliers[p.Name] and t >= (hits[m] or 0) then
				hits[m] = t + Config.HandHitCooldown
				HitClaimRemote:FireServer(m, p.Name, speed, `Hold{hand}`)
			end
		end
	end
end

-- Knockdown ------------------------------------------------------------------------------

-- The fall, lying and get-up are animated by FighterPoser; here we just stop acting.
local function setDowned(on: boolean)
	if downed == on then
		return
	end
	downed = on
	poser.downed = on
	if facing then
		facing.Enabled = not on
	end
	current = nil
	queued = nil
	for hand in handsHeld do
		HandRemote:FireServer(hand, false)
	end
	table.clear(handsHeld)
	if guardHeld then
		guardHeld = false
		GuardRemote:FireServer(false)
	end
end

-- Character lifecycle ---------------------------------------------------------------------

local function onCharacter(model: Model)
	char = nil
	driver = nil
	current = nil
	queued = nil
	downed = false
	guardHeld = false
	local d = Rig.Driver(model, 15)
	if not d or player.Character ~= model then
		return
	end
	local h = model:WaitForChild("Humanoid") :: Humanoid
	local r = model:WaitForChild("HumanoidRootPart") :: BasePart
	for _, s in { Enum.HumanoidStateType.FallingDown, Enum.HumanoidStateType.Ragdoll, Enum.HumanoidStateType.Climbing, Enum.HumanoidStateType.Jumping } do
		h:SetStateEnabled(s, false)
	end
	h.AutoRotate = false
	local att = r:FindFirstChild("KD_FacingAtt") or Instance.new("Attachment")
	att.Name = "KD_FacingAtt"
	att.Parent = r
	local align = Instance.new("AlignOrientation")
	align.Name = "KD_ClientFacing"
	align.Mode = Enum.OrientationAlignmentMode.OneAttachment
	align.Attachment0 = att :: Attachment
	align.MaxTorque = 1e6
	align.Responsiveness = 40
	align.Parent = r
	char, driver, humanoid, root, facing = model, d, h, r, align
	poser = FighterPoser.NewState(Styles.ById[(model:GetAttribute("Style") or Styles.Default) :: string] or Styles.ById[Styles.Default], d.lieDrop)
	model:GetAttributeChangedSignal("Downed"):Connect(function()
		setDowned(model:GetAttribute("Downed") == true)
	end)
	if model:GetAttribute("Downed") then
		setDowned(true)
	end
end

local function step(dt: number)
	local d = driver
	local c = char
	local h = humanoid
	local r = root
	if not d or not c or not h or not r or not c.Parent then
		return
	end
	local t = os.clock()
	if t >= nextMaintain then
		nextMaintain = t + 0.5
		d:Maintain()
	end
	if downed then
		poser.move = nil
		poser.hands = nil
		local pose, _, _, body = FighterPoser.Compute(poser, dt)
		d:SetStrength(1)
		d:SetPose(pose, body)
		h.WalkSpeed = 0
		return
	end
	local styleId = (c:GetAttribute("Style") or Styles.Default) :: string
	local style = Styles.ById[styleId] or Styles.ById[Styles.Default]
	poser.style = style
	poser.guarding = guardHeld or c:GetAttribute("Guarding") == true
	local vel = r.AssemblyLinearVelocity
	poser.speed = Vector3.new(vel.X, 0, vel.Z).Magnitude

	-- buffered input
	local q = queued
	if q and (not current or t >= current.start + current.stats.duration * 0.8) then
		queued = nil
		if t - q.at < 0.35 then
			local move = FighterController.Resolve(q.binding)
			if move then
				startNow(q.binding, move)
			end
		end
	end

	local cur = current
	local live = false
	if cur then
		local mt = t - cur.start
		if mt > cur.stats.duration then
			current = nil
			poser.move = nil
		else
			poser.move = cur.move
			poser.moveTime = mt
			local first = cur.stats.firstActive or 0
			if not cur.lunged and mt >= first then
				cur.lunged = true
				local lunge = cur.move.lunge
				if lunge and lunge ~= 0 then
					local look = r.CFrame.LookVector
					Impulse.Apply(r, Vector3.new(look.X, 0, look.Z).Unit * lunge, 0.22)
				end
			end
		end
	else
		poser.move = nil
	end
	if next(handsHeld) and attr("Grabbed") ~= true then
		-- aim in the body's upright frame (the torso doesn't twist while hands are held)
		local aim = Workspace.CurrentCamera.CFrame.LookVector
		local localAim = r.CFrame:VectorToObjectSpace(aim)
		local hands = {}
		local send = t >= nextHandSend
		if send then
			nextHandSend = t + 1 / 12
		end
		for hand in handsHeld do
			-- angle each hand slightly toward the centre line so both fists meet in front
			local inward = if hand == "Left" then 0.18 else -0.18
			local dir = (localAim + Vector3.new(inward, 0, 0)).Unit
			hands[hand] = dir
			if send then
				HandRemote:FireServer(hand, true, dir) -- so the server and other players see the arm
			end
		end
		poser.hands = hands
	else
		poser.hands = nil
	end
	local pose, strength, isLive, body = FighterPoser.Compute(poser, dt)
	live = isLive
	d:SetPose(pose, body)
	local stamina = (c:GetAttribute("Stamina") or Config.MaxStamina) :: number
	local mult = strength * style.stats.jointStrength
	if stamina < Config.LowStaminaThreshold then
		mult *= 0.65
	end
	if t < looseUntil then
		mult *= Config.HitLooseFactor + (1 - Config.HitLooseFactor) * (1 - (looseUntil - t) / Config.HitLooseTime)
	end
	d:SetStrength(math.max(0.05, mult))
	if cur and current == cur then
		detectHits(cur, live)
	end
	for hand in handsHeld do
		if not (cur and cur.move.hand == hand) then
			detectHandHits(hand)
		end
	end
	-- movement speed: slower while guarding or swinging
	local speed = style.stats.walkSpeed
	if poser.guarding then
		speed *= 0.6
	elseif cur then
		speed *= 0.55
	end
	if c:GetAttribute("Grabbing") == true then
		speed *= 0.5
	end
	h.WalkSpeed = speed
	-- face the camera direction
	if facing and not State.InEditor then
		facing.CFrame = CameraController.Facing()
	end
end

function FighterController.Start()
	player.CharacterAdded:Connect(function(m)
		task.spawn(onCharacter, m)
	end)
	if player.Character then
		task.spawn(onCharacter, player.Character)
	end
	RunService.PreSimulation:Connect(step)

	MoveStartRemote.OnClientEvent:Connect(function(binding, reason)
		local cur = current
		if cur and cur.binding == binding and os.clock() - cur.start < 1 then
			current = nil
			cooldowns[cur.move.id] = 0
		end
		if type(reason) == "string" and reason ~= "Busy" and reason ~= "Cooldown" then
			messageEvent:Fire(reason)
		end
	end)
	Remotes.Event("Knockback").OnClientEvent:Connect(function(velocity, loosen)
		local r = root
		if typeof(velocity) ~= "Vector3" or not r then
			return
		end
		Impulse.Apply(r, velocity, 0.2)
		if type(loosen) == "number" and loosen > 0 then
			looseUntil = os.clock() + Config.HitLooseTime * math.clamp(loosen * 1.5, 0.3, 1.5)
		end
		CameraController.Shake = math.max(CameraController.Shake, 0.35)
	end)
	Remotes.Event("HitConfirm").OnClientEvent:Connect(function(_, damage)
		if type(damage) == "number" then
			CameraController.Shake = math.max(CameraController.Shake, math.clamp(damage / 60, 0.08, 0.4))
		end
	end)
end

return FighterController

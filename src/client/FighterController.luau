--!strict
-- Drives the local player's fighter, an active ragdoll we simulate ourselves: style stance,
-- predicted moves, lunges, Half Sword-style held hands (the mouse, a trigger and the right stick,
-- or a touch fist pad: InputController), weighted turning, walking and running (Balance.luau
-- steps the legs and keeps the body up; nothing else does), hit reporting (claims only; the
-- server decides damage), knockback, consciousness (dazed = weak and wobbly),
-- Half Punch-style knockdowns (the body goes limp; hold a direction to push up and rise),
-- grabs and jump flips (Space: straight up in the default pose, WASD spins the body). Pool
-- moves can charge (a long dash), hop into the air, drop low (slides and sweeps) or spin; the
-- build's stats (shared/Builds, attributes from the server) scale walking, muscle and lunges.

local CollectionService = game:GetService("CollectionService")
local Lighting = game:GetService("Lighting")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Balance = require(Shared.Balance)
local Body = require(Shared.Body)
local Config = require(Shared.Config)
local Cosmetics = require(Shared.Cosmetics)
local FighterPoser = require(Shared.FighterPoser)
local Grip = require(Shared.Grip)
local Impact = require(Shared.Impact)
local Injury = require(Shared.Injury)
local MoveMath = require(Shared.MoveMath)
local MovePool = require(Shared.MovePool)
local Puppet = require(Shared.Puppet)
local Ragdoll = require(Shared.Ragdoll)
local Remotes = require(Shared.Remotes)
local Rig = require(Shared.Rig)
local Styles = require(Shared.Styles)
local Types = require(Shared.Types)

local CameraController = require(script.Parent.CameraController)
local Device = require(script.Parent.Device)
local Sfx = require(script.Parent.Sfx)
local State = require(script.Parent.State)
local Vignette = require(script.Parent.Vignette)

type Move = Types.Move

local FighterController = {}

local player = Players.LocalPlayer

local MoveStartRemote = Remotes.Event("MoveStart")
local HitClaimRemote = Remotes.Event("HitClaim")
local GrabRemote = Remotes.Event("Grab")
local GrabBreakRemote = Remotes.Event("GrabBreak")
local ThrowRemote = Remotes.Event("Throw")
local JumpRemote = Remotes.Event("Jump")
local HandRemote = Remotes.Event("Hand")
local StandRemote = Remotes.Event("Stand")
local RunRemote = Remotes.Event("Run")
local GiveUpRemote = Remotes.Event("GiveUp")
local RespawnRemote = Remotes.Event("Respawn")
local FellRemote = Remotes.Event("Fell")

type Current = { binding: string, move: Move, stats: MoveMath.Stats, start: number, lunged: boolean, hits: { [Model]: boolean } }

local char: Model? = nil
local driver: Rig.Driver? = nil
local humanoid: Humanoid? = nil
local root: BasePart? = nil
local bal: Balance.Controller? = nil
local poser: FighterPoser.State = FighterPoser.NewState(Styles.ById[Styles.Default])
local current: Current? = nil
local queued: { binding: string, at: number }? = nil
local cooldowns: { [string]: number } = {}
local looseUntil = 0
local downed = false
local lastJump = 0
local airborne = false -- jumped and not yet landed (Balance "air" mode)
local fellAt = -math.huge -- when we last told the server our body fell over (it knocks us down)
-- Grabs (Q / LB left hand, E / RB right; touch Grab: both) are toggles. A press sends that
-- hand reaching out in front for Config.GripReachTime; the first body it touches in that time it
-- takes hold of, and keeps holding until the key is pressed again. What we hold is attached to
-- our fists (shared/Grip.luau).
local reaching: { [string]: number } = {} -- hand -> when the reach gives up
local wantUntil: { [string]: number } = {} -- hand -> a grip the server reports is ours to keep until then (math.huge once caught)
local gripState: Grip.State = Grip.NewState()
-- the body we hold: the server hands it to us for the whole grab (its HeldSim is our UserId), so
-- the hold is a joint on our machine, and we drive that body for its player from what the server
-- publishes (shared/Puppet.luau)
local puppet: Model? = nil
local puppetBody: Puppet.Puppet? = nil
local puppetState: Grip.State = Grip.NewState()
local puppetJoinAt = 0 -- (the joint to our fists waits until the body has had time to become ours)
local simmedSelf = true -- (we simulated our own body last frame: held, a holder's machine does)
local nextCatch: { [string]: number } = {} -- (a reaching hand asks the server at most every 0.25 s)
local hadGrip: { [string]: boolean } = {} -- the hand held last frame (lost it: the grab is over)
local nextLetGo: { [string]: number } = {}
local nextMaintain = 0
-- Mouse-held hands (Half Sword-style position control): hold a button and the mouse moves that
-- fist (a held trigger and the right stick, or a thumb on a touch fist pad, feed the same path:
-- SwingDelta). `offset` is the mouse travel since the press (Vector2, about -1.3..1.3); `swing`
-- is how fast it is moving (offsets/s, smoothed), which turns the elbow. The fist starts where it is
-- (by your side, say): `anchor` is how far that is from where the offset alone puts it (root
-- space), and it fades out over the first Config.HandAnchorTravel of mouse travel (`travel`).
-- `grip`: the hand holds someone; the mouse moves the hand (and the hold with it), and it never
-- hits.
type HeldHand = { pressed: number, offset: Vector2, last: Vector2, swing: Vector2, anchor: Vector3, travel: number, grip: boolean }
local handsHeld: { [string]: HeldHand } = {}
local gripAim: { [string]: Vector3 } = {} -- a holding hand the mouse moved stays there (root space)
local handHits: { [string]: { [Model]: number } } = { Left = {}, Right = {} }
local impactHits: { [Model]: number } = {} -- body impacts: no more on that fighter until then
local lastClick: { [string]: number } = {} -- release time of a quick click (double-click = jab)
local thrustHeld = false -- Alt: the mouse drives the fist straight out and back
local TAP_TIME = 0.22
local TAP_TRAVEL = 0.12 -- (a trigger or pad tap that moved the fist further than this was a swing, not a jab)
local nextHandSend = 0
local running = false
local crouchHeld = false -- Ctrl held: crouch
local crouchAmt = 0 -- 0..1: how far down we are (eases in and out over Config.CrouchTime)
local bodyYaw: number? = nil -- where the body faces (degrees); follows the camera at a turn rate
local standSent = false -- what the server was last told about holding a direction while down
local nextStandResend = 0
local statsCache: { [Move]: MoveMath.Stats } = setmetatable({}, { __mode = "k" }) :: any
local controls: any = nil -- the PlayerModule's ControlModule (keyboard, gamepad and touch movement)
local dazeBlur: BlurEffect? = nil
local B = Config.Balance

local messageEvent = Instance.new("BindableEvent")
FighterController.Message = messageEvent.Event -- short feedback text for the HUD
local startedEvent = Instance.new("BindableEvent")
FighterController.MoveStarted = startedEvent.Event -- (binding, move) as each of our moves starts
local hitEvent = Instance.new("BindableEvent")
FighterController.HitSent = hitEvent.Event -- (victim, binding) as we claim a hit on someone

-- The whoosh of a move leaving: kicks, heavy and lunging moves swing harder, slides and
-- low dashes scrape along the floor.
local function swingSound(move: Move)
	local r = root
	if not r then
		return
	end
	if (move.low or 0) > 0.5 and (move.lunge or 0) > 0 then
		Sfx.On("Slide", r, { volume = 0.8 })
		return
	end
	local heavy = move.hand == "Kick" or (move.power or 1) > 1.1 or (move.lunge or 0) > 10 or (move.hop or 0) > 0
	Sfx.On(if heavy then "SwingHeavy" else "SwingLight", r, { volume = 0.9 })
end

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

-- Where the player is asking to go: a flat world-space vector, length 0..1 (camera-relative
-- keyboard, gamepad stick or touch thumbstick).
local MOVE_KEYS: { { key: Enum.KeyCode, x: number, z: number } } = {
	{ key = Enum.KeyCode.W, x = 0, z = -1 },
	{ key = Enum.KeyCode.S, x = 0, z = 1 },
	{ key = Enum.KeyCode.A, x = -1, z = 0 },
	{ key = Enum.KeyCode.D, x = 1, z = 0 },
}
-- The raw direction input before the camera turns it: X right, Z back (W = -Z), length 0..1.
local function rawMoveInput(): Vector3
	if State.UIOpen and Device.Kind() == "Gamepad" then
		return Vector3.zero -- (a menu open on the controller: the left stick moves through the menu)
	end
	local v = Vector3.zero
	if controls then
		local ok, mv = pcall(function()
			return controls:GetMoveVector()
		end)
		if ok and typeof(mv) == "Vector3" and mv == mv then
			v = Vector3.new(mv.X, 0, mv.Z)
		end
	end
	if v.Magnitude < 0.05 and not UserInputService:GetFocusedTextBox() then
		local x, z = 0, 0
		for _, k in MOVE_KEYS do
			if UserInputService:IsKeyDown(k.key) then
				x += k.x
				z += k.z
			end
		end
		v = Vector3.new(x, 0, z)
		if v.Magnitude < 0.05 and UserInputService.GamepadEnabled then
			for _, input in UserInputService:GetGamepadState(Enum.UserInputType.Gamepad1) do
				if input.KeyCode == Enum.KeyCode.Thumbstick1 and input.Position.Magnitude > 0.2 then
					v = Vector3.new(input.Position.X, 0, -input.Position.Y)
				end
			end
		end
	end
	if v.Magnitude > 1 then
		v = v.Unit
	end
	if v.Magnitude < 0.05 then
		return Vector3.zero
	end
	return v
end

local function moveInput(): Vector3
	local v = rawMoveInput()
	if v == Vector3.zero then
		return v
	end
	return CFrame.Angles(0, math.rad(CameraController.Yaw()), 0):VectorToWorldSpace(v)
end

-- In the air: W/S flip forward / back, A/D cartwheel left / right (Balance's flip input).
local function flipInput(): Vector2
	if State.UIOpen then
		return Vector2.zero
	end
	local v = rawMoveInput()
	return Vector2.new(-v.Z, v.X)
end

local function facingLook(): Vector3
	local yaw = bodyYaw or 0
	return CFrame.Angles(0, math.rad(yaw), 0).LookVector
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
		-- the hotbar holds the moves won from spins (an empty key does nothing)
		local id = profile and profile.slots[tonumber(slot) :: number]
		if type(id) == "string" and profile.ownedMoves and profile.ownedMoves[id] then
			return MovePool.ById[id]
		end
		return nil
	end
	local style = Styles.ById[(attr("Style") or Styles.Default) :: string]
	local id = style and style.bindings[binding]
	return id and style.moves[id] or nil
end

local function canAct(): boolean
	return char ~= nil and not downed and not airborne
end

-- Moves also work in the air (jump kicks); grabbing and held fists don't (a hand that
-- holds someone does: you can jump and spin with someone in your hands).
-- Someone holding you doesn't stop you fighting back (it only pulls on you).
local function canAttack(): boolean
	return char ~= nil and not downed
end

-- Which of our hands hold someone (the server's word: our KD_Holding link).
local function gripping(hand: string): boolean
	local c = char
	local link = c and c:FindFirstChild(Grip.HoldingName)
	return link ~= nil and type(link:GetAttribute(hand .. "Part")) == "string"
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
	current = { binding = binding, move = move, stats = stats, start = t, lunged = false, hits = {} }
	cooldowns[move.id] = t + stats.duration + move.cooldown
	cooldownTotal[move.id] = stats.duration + move.cooldown
	MoveStartRemote:FireServer(binding)
	swingSound(move)
	startedEvent:Fire(binding, move)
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
		if m:IsA("Model") and m ~= char and m:GetAttribute("Downed") and not m:GetAttribute("Hanging") then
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
	if not canAttack() then
		return
	end
	if attr("Grabbing") == true and binding ~= "Taunt" then
		ThrowRemote:FireServer() -- (attacking while you hold someone throws them: both hands throw, one shoves)
		return
	end
	if binding == "Kick" and downedNearby() then
		binding = "Stomp"
	end
	local move = FighterController.Resolve(binding)
	if not move then
		if string.match(binding, "^Slot") then
			messageEvent:Fire("Nothing on that key. Spin for moves in Menu > Moves.")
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

local function otherHand(hand: string): string
	return if hand == "Left" then "Right" else "Left"
end

-- Hold a mouse button to raise that fist; while held, the mouse moves it (and the camera stays
-- put). Sweep the mouse to swing: across for a hook, up for an uppercut, a big arc for a
-- haymaker. Both buttons: both fists move together (put them in front of your face to block:
-- there's no guard button, an arm in the way takes the hit). Double-click = the class's basic
-- strike for that hand (a jab). Alt + mouse up = a controlled straight punch.
-- `tapJab` (triggers and touch pads): a quick press and release that barely moved the fist jabs
-- at once, instead of waiting for a second press as the mouse's double-click does.
function FighterController.SetHand(hand: string, on: boolean, tapJab: boolean?)
	local t = os.clock()
	if on then
		-- a hand that holds someone: the mouse moves it, and the hold with it (in the air too)
		local grip = gripping(hand)
		if airborne and not handsHeld[hand] and not grip then
			-- no holding fists out mid-jump: a click throws that hand's punch instead
			FighterController.Use(if hand == "Left" then "Basic1" else "Basic2")
			return
		end
		if handsHeld[hand] or reaching[hand] or not (canAct() or (airborne and grip and canAttack())) then
			return
		end
		local other = handsHeld[otherHand(hand)]
		local together = other ~= nil and other.grip == grip
		local start = if together and other then other.offset else Vector2.zero
		-- the fist starts where it is, not snapped up in front of the shoulder (both held: they
		-- move together, each from where it is)
		local anchor = Vector3.zero
		local c, r = char, root
		local forearm = c and c:FindFirstChild(hand .. "LowerArm")
		if r and forearm and forearm:IsA("BasePart") then
			local at = r.CFrame:PointToObjectSpace((forearm.CFrame * Body.FistOffset(forearm)).Position)
			anchor = at - FighterPoser.HandTarget(poser.body, hand, start, thrustHeld)
			if anchor.Magnitude > 4 then
				anchor = Vector3.zero -- (the arm is somewhere odd: start in front of the shoulder)
			end
		end
		handsHeld[hand] = { pressed = t, offset = start, last = start, swing = Vector2.zero, anchor = anchor, travel = 0, grip = grip }
		table.clear(handHits[hand])
		if not grip then
			HandRemote:FireServer(hand, true, FighterPoser.HandTarget(poser.body, hand, handsHeld[hand].offset, thrustHeld) + anchor)
		end
		if t - (lastClick[hand] or -1) < Config.DoubleClickTime then
			lastClick[hand] = nil
			FighterController.Use(if hand == "Left" then "Basic1" else "Basic2")
		end
	else
		local held = handsHeld[hand]
		if not held then
			return
		end
		handsHeld[hand] = nil
		if not held.grip then
			HandRemote:FireServer(hand, false)
		end
		local quick = t - held.pressed < TAP_TIME
		if tapJab then
			lastClick[hand] = nil
			if quick and held.travel < TAP_TRAVEL then
				FighterController.Use(if hand == "Left" then "Basic1" else "Basic2")
			end
		else
			lastClick[hand] = if quick then t else nil
		end
	end
end

-- Moves held fists by `delta` mouse pixels (screen axes: +Y is down). `hand` moves only that
-- fist (a thumb on its touch pad); nil moves every held fist together, as the mouse does. Returns
-- true when a fist took the movement.
function FighterController.SwingDelta(delta: Vector2, hand: string?): boolean
	if not next(handsHeld) or not (canAct() or (airborne and canAttack())) then
		return false
	end
	local range = Config.HandRange
	local step = Vector2.new(delta.X, -delta.Y) * Config.HandSensitivity
	local used = false
	for h, held in handsHeld do
		if hand == nil or h == hand then
			local o = held.offset + step
			held.offset = Vector2.new(math.clamp(o.X, -range, range), math.clamp(o.Y, -range, range))
			held.travel += step.Magnitude
			used = true
		end
	end
	return used
end

-- Mouse movement while a hand is held moves the fist(s) instead of the camera. Returns true when
-- it used the movement (CameraController.MouseSink).
function FighterController.MouseDelta(delta: Vector2): boolean
	return FighterController.SwingDelta(delta)
end

function FighterController.SetThrust(on: boolean)
	if thrustHeld == on then
		return
	end
	thrustHeld = on
	-- switching what up/down means: start the new axis from the middle so the fist doesn't jump
	for _, held in handsHeld do
		held.offset = Vector2.new(held.offset.X, 0)
	end
end

-- Hold Ctrl (or D-pad down; the touch Crouch button toggles it) to crouch: down low on bent
-- knees, leaning in, walking slowly (Balance.luau sinks the hips; the legs bend to reach the
-- floor by themselves).
function FighterController.SetCrouch(on: boolean)
	crouchHeld = on
end

function FighterController.Crouching(): boolean
	return crouchHeld
end

function FighterController.SetRun(on: boolean)
	if running ~= on then
		running = on
		RunRemote:FireServer(on)
	end
end

-- (L3 and the touch Run button toggle it, and show whether it's on)
function FighterController.Running(): boolean
	return running
end

function FighterController.Notify(text: string)
	messageEvent:Fire(text)
end

-- Posable joints found on your character (8 when the rig is healthy), nil before spawn.
function FighterController.RigJoints(): number?
	local d = driver
	return if d then d:JointCount() else nil
end

function FighterController.HandHeld(hand: string): boolean
	return handsHeld[hand] ~= nil
end

-- Knocked out or dead: G (gamepad LB / RB, touch Grab) respawns you now. The screen goes black at
-- once (Vignette) and opens again on the new body.
function FighterController.Respawn(): boolean
	local at = attr("RespawnAt")
	if attr("Out") == nil or type(at) ~= "number" then
		return false
	end
	local outFor = Workspace:GetServerTimeNow() - (at - Config.RespawnTime)
	if outFor < Config.RespawnEarliest or attr("Respawning") == true then
		return true -- (too soon, or already on its way: the key does nothing else while out)
	end
	RespawnRemote:FireServer()
	Vignette.Blackout()
	return true
end

-- Just told the server we fell (its knockdown is on the way): the HUD shows it straight away.
-- In the air from a jump (or a leaping move) and not yet landed.
function FighterController.Airborne(): boolean
	return airborne
end

function FighterController.Falling(): boolean
	return not downed and os.clock() - fellAt < 0.5
end

-- The first fighter whose body is within touching distance of `hand`'s fist (or the one we
-- already hold with the other hand, only).
local function catchTarget(hand: string): Model?
	local c = char
	local arm = c and c:FindFirstChild(hand .. "LowerArm")
	if not c or not (arm and arm:IsA("BasePart")) then
		return nil
	end
	local fist = (arm.CFrame * Body.FistOffset(arm)).Position
	local link = c:FindFirstChild(Grip.HoldingName)
	local only = if link and link:IsA("ObjectValue") then link.Value else nil
	local best, bestDist = nil, Config.GripCatch
	for _, m in CollectionService:GetTagged("KD_Fighter") do
		if not m:IsA("Model") or m == c or (only and m ~= only) then
			continue
		end
		for _, part in m:GetChildren() do
			if part:IsA("BasePart") and part.Name ~= "HumanoidRootPart" then
				local loc = part.CFrame:PointToObjectSpace(fist)
				local half = part.Size / 2
				local q = Vector3.new(math.clamp(loc.X, -half.X, half.X), math.clamp(loc.Y, -half.Y, half.Y), math.clamp(loc.Z, -half.Z, half.Z))
				local d = (loc - q).Magnitude
				if d < bestDist then
					best, bestDist = m, d
				end
			end
		end
	end
	return best
end

local function tryCatch(hand: string)
	local t = os.clock()
	if gripping(hand) or not canAct() or t < (nextCatch[hand] or 0) then
		return
	end
	local target = catchTarget(hand)
	if target then
		nextCatch[hand] = t + 0.25
		GrabRemote:FireServer(hand, target)
		if root then
			Sfx.On("Grab", root, { volume = 0.8 })
		end
	end
end

local function stopGrab(hand: string)
	reaching[hand] = nil
	wantUntil[hand] = 0
	if gripping(hand) then
		nextLetGo[hand] = os.clock() + 0.3
		GrabRemote:FireServer(hand, nil)
	end
end

local function startReach(hand: string)
	local t = os.clock()
	reaching[hand] = t + Config.GripReachTime
	wantUntil[hand] = t + Config.GripReachTime + 0.5 -- (a catch still on its way when the reach ends counts)
	if handsHeld[hand] then
		-- (the mouse fist on that side drops: this hand is grabbing now)
		handsHeld[hand] = nil
		HandRemote:FireServer(hand, false)
	end
	tryCatch(hand)
end

-- Q / E: a toggle. Press: that hand reaches out in front for a moment and takes hold of the first
-- body it touches. Press again: let go (or stop reaching). Held yourself, a press shakes you free.
function FighterController.GrabHand(hand: string)
	if gripping(hand) or reaching[hand] then
		stopGrab(hand)
	elseif attr("Grabbed") == true then
		GrabBreakRemote:FireServer()
	elseif canAct() then
		startReach(hand)
	end
end

-- The touch Grab button: both hands at once, the same toggle. Knocked out it respawns you; held,
-- it shakes you free.
function FighterController.GrabBoth()
	if FighterController.Respawn() then
		return
	end
	local busy = false
	for _, hand in Grip.Hands do
		busy = busy or gripping(hand) or reaching[hand] ~= nil
	end
	if busy then
		for _, hand in Grip.Hands do
			stopGrab(hand)
		end
	elseif attr("Grabbed") == true then
		GrabBreakRemote:FireServer()
	elseif canAct() then
		for _, hand in Grip.Hands do
			startReach(hand)
		end
	end
end

function FighterController.Gripping(hand: string): boolean
	return gripping(hand)
end

-- K: collapse on purpose (Half Punch's "give up"): go limp right now. The server makes it a
-- real knockdown; we go limp at once so it feels instant.
local lastGiveUp = 0
function FighterController.GiveUp()
	local t = os.clock()
	if downed or not char or t - lastGiveUp < 1 then
		return
	end
	lastGiveUp = t
	GiveUpRemote:FireServer()
end

function FighterController.Mash()
	if attr("Grabbed") == true then
		GrabBreakRemote:FireServer()
	end
end

-- A jump (or a leap) carrying someone: the body we hold leaves the floor with us, at the same
-- upward speed, and in the air nothing holds it up but us (Grip.Step's `holderInAir`), so the two
-- fly the same arc and go as high as we would alone. (Only once it's ours to simulate.)
local function liftHeld()
	local held = puppet
	local r = root
	if not held or not held.Parent or not r or held:GetAttribute(Grip.SimName) ~= player.UserId then
		return
	end
	local up = r.AssemblyLinearVelocity.Y
	for _, p in held:GetChildren() do
		if p:IsA("BasePart") and not p.Anchored then
			local v = p.AssemblyLinearVelocity
			p.AssemblyLinearVelocity = Vector3.new(v.X, up, v.Z)
		end
	end
end

-- Space: jump straight up. In the air the fighter holds the default pose with the legs a little
-- bent and WASD spins the body (Balance "air" mode) until it comes down: land on your feet, or
-- over you go (the server gives the jump time to land before it counts a fall).
function FighterController.Jump()
	local b = bal
	-- (holding someone you can jump and spin with them; held, you can't)
	if not canAct() or not b or current or attr("Grabbed") == true then
		return
	end
	if b.mode ~= "stand" or not b.grounded then
		return
	end
	local t = os.clock()
	if t - lastJump < Config.JumpCooldown or ((attr("Stamina") or 0) :: number) < Config.JumpStamina then
		return
	end
	lastJump = t
	airborne = true
	queued = nil
	-- held fists drop to the sides for the jump (a hand that holds someone keeps its hold)
	for hand, held in handsHeld do
		if not held.grip then
			HandRemote:FireServer(hand, false)
			handsHeld[hand] = nil
		end
	end
	Balance.Jump(b, Config.JumpVelocity, bodyYaw or 0)
	liftHeld()
	JumpRemote:FireServer()
	if root then
		Sfx.On("Jump", root, { volume = 0.7 })
	end
end

-- Hit detection ---------------------------------------------------------------------------

local overlap = OverlapParams.new()
overlap.FilterType = Enum.RaycastFilterType.Exclude
overlap.CollisionGroup = "KD_Hit" -- body parts sit in KD_Body, which only KD_Hit queries see

local function detectHits(cur: Current, live: boolean)
	local d = driver
	if not char or not d then
		return
	end
	overlap.FilterDescendantsInstances = { char }
	local names = Body.Strikers[cur.move.striker or cur.move.hand] or Body.Strikers.Right
	for _, name in names do
		local striker = char:FindFirstChild(name)
		if not striker or not striker:IsA("BasePart") then
			continue
		end
		-- tracked every frame of the move so the speed is known when it goes live
		local vel = d:PartVelocity(striker)
		if not live or vel.Magnitude < Config.MinContactSpeed then
			continue
		end
		local touched: { [Model]: BasePart } = {}
		local bestDist: { [Model]: number } = {}
		local tip = (Body.Tip(striker)).Position -- (the fist or foot: the part it lands on is the one nearest it)
		for _, p in Workspace:GetPartBoundsInBox(striker.CFrame, striker.Size + Vector3.new(0.6, 0.6, 0.6), overlap) do
			local m = p:FindFirstAncestorOfClass("Model")
			if m and m:GetAttribute("KD_Fighter") and not cur.hits[m] and Config.HitParts[p.Name] then
				local dist = (p.Position - tip).Magnitude
				if not bestDist[m] or dist < bestDist[m] then
					touched[m] = p
					bestDist[m] = dist
				end
			end
		end
		for m, p in touched do
			-- the punch's speed: the fist's, relative to the part it lands on (and which way it
			-- was going: the hit knocks them that way)
			local rel = vel - p:GetVelocityAtPosition(tip)
			local speed = rel.Magnitude
			if speed >= Config.MinContactSpeed then
				cur.hits[m] = true
				HitClaimRemote:FireServer(m, p.Name, speed, cur.binding, rel)
				hitEvent:Fire(m, cur.binding)
			end
		end
	end
end

local HAND_PARTS = { Left = Body.Strikers.Left, Right = Body.Strikers.Right }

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
		local vel = d:PartVelocity(striker)
		if vel.Magnitude < Config.HandMinSpeed then
			continue
		end
		local tip = (Body.Tip(striker)).Position
		-- the part it lands on is the one nearest the fist: an arm held up in front of a face
		-- takes the punch, not the face behind it (blocking is just being in the way)
		local touched: { [Model]: BasePart } = {}
		local bestDist: { [Model]: number } = {}
		for _, p in Workspace:GetPartBoundsInBox(striker.CFrame, striker.Size + Vector3.new(0.5, 0.5, 0.5), overlap) do
			local m = p:FindFirstAncestorOfClass("Model")
			if m and m:GetAttribute("KD_Fighter") and Config.HitParts[p.Name] and t >= (hits[m] or 0) then
				local dist = (p.Position - tip).Magnitude
				if not bestDist[m] or dist < bestDist[m] then
					touched[m] = p
					bestDist[m] = dist
				end
			end
		end
		for m, p in touched do
			local rel = vel - p:GetVelocityAtPosition(tip) -- relative to what it hits
			local speed = rel.Magnitude
			if speed >= Config.HandMinSpeed then
				hits[m] = t + Config.HandHitCooldown
				HitClaimRemote:FireServer(m, p.Name, speed, `Hold{hand}`, rel)
				hitEvent:Fire(m, `Hold{hand}`)
			end
		end
	end
end

-- Any other part of our body that runs into someone fast enough hurts them too: a knee or a shin
-- in a flip, a headbutt, a shoulder, coming down on them (shared/Impact.luau; the server checks it).
local function detectImpacts(cur: Current?)
	local c = char
	if not c then
		return
	end
	overlap.FilterDescendantsInstances = { c }
	local t = os.clock()
	-- (a move's striking limb and held fists have hit checks of their own)
	local exclude: { [string]: boolean } = {}
	if cur then
		for _, name in Body.Strikers[cur.move.striker or cur.move.hand] or Body.Strikers.Right do
			exclude[name] = true
		end
	end
	for hand in handsHeld do
		for _, name in HAND_PARTS[hand] do
			exclude[name] = true
		end
	end
	local _, holding = Grip.Link(c, "KD_Holding")
	local _, heldBy = Grip.Link(c, "KD_HeldBy")
	local function skip(m: Model): boolean
		return t < (impactHits[m] or 0) or m == holding or m == heldBy or (cur ~= nil and cur.hits[m] == true)
	end
	for _, hit in Impact.Scan(c, overlap, exclude, skip) do
		-- (a body hanging limp in someone's hands isn't down: it's hit as if it were standing)
		local downed = hit.victim:GetAttribute("Downed") == true and hit.victim:GetAttribute("Hanging") ~= true
		if hit.speed < (if downed then Config.ImpactDownedSpeed else Config.ImpactMinSpeed) then
			continue
		end
		impactHits[hit.victim] = t + Config.ImpactCooldown
		if cur then
			cur.hits[hit.victim] = true -- (it was the move's hit on them, whatever part landed it)
		end
		HitClaimRemote:FireServer(hit.victim, hit.part.Name, hit.speed, "Impact", hit.rel, hit.striker.Name)
	end
end

-- Knockdown ------------------------------------------------------------------------------

-- Knocked down: the muscles go slack, the balance lets go and the body falls (we simulate it, so
-- we slacken them here too, without waiting for the server's switch to arrive). The get-up is
-- animated by FighterPoser and lifted by Balance once the server starts it (GetUpT).
local function goLimp()
	local c = char
	if not c then
		return
	end
	Ragdoll.Engage(c, true)
end

-- The rise has started (or we were stood up): the muscles take the limbs back from where they
-- lie, and Balance lifts the body.
local function releaseBody()
	local c, d = char, driver
	if not c or not d then
		return
	end
	Ragdoll.Release(c, true)
	d:Reset()
end

-- Dazed: the picture blurs (and the body sways, Balance.luau) while consciousness is low.
local function showDaze(consciousness: number)
	local amount = math.clamp((Config.DazedBelow - consciousness) / Config.DazedBelow, 0, 1)
	if amount <= 0.01 then
		if dazeBlur then
			dazeBlur.Enabled = false
		end
		return
	end
	local blur = dazeBlur
	if not blur or not blur.Parent then
		local b = Instance.new("BlurEffect")
		b.Name = "KD_Daze"
		b.Parent = Lighting
		blur = b
		dazeBlur = b
	end
	local fx = blur :: BlurEffect
	fx.Enabled = true
	fx.Size = amount * (8 + 3 * math.sin(os.clock() * 2.3))
end

local function setDowned(on: boolean)
	if downed == on then
		return
	end
	downed = on
	airborne = false
	standSent = false
	table.clear(reaching) -- (a body that's down lets go; the server drops its grips)
	table.clear(wantUntil)
	current = nil
	queued = nil
	for hand in handsHeld do
		HandRemote:FireServer(hand, false)
	end
	table.clear(handsHeld)
end

-- Character lifecycle ---------------------------------------------------------------------

local function onCharacter(model: Model)
	char = nil
	driver = nil
	bal = nil
	Grip.Clear(gripState)
	gripState = Grip.NewState()
	Grip.Clear(puppetState)
	puppetState = Grip.NewState()
	puppet = nil
	puppetBody = nil
	simmedSelf = true
	table.clear(reaching)
	table.clear(wantUntil)
	table.clear(hadGrip)
	table.clear(nextCatch)
	current = nil
	queued = nil
	downed = false
	airborne = false
	crouchAmt = 0
	local d = Rig.Driver(model, 15, true) -- we simulate our own body: we drive its muscles
	if not d or player.Character ~= model then
		return
	end
	local h = model:WaitForChild("Humanoid") :: Humanoid
	local r = model:WaitForChild("HumanoidRootPart") :: BasePart
	Rig.Unpower(h) -- the Humanoid stays out of it: muscles and balance move the body
	char, driver, humanoid, root = model, d, h, r
	bal = Balance.new(model, d.info)
	local look = r.CFrame.LookVector
	bodyYaw = math.deg(math.atan2(-look.X, -look.Z))
	CameraController.SetYaw(bodyYaw :: number)
	if running then
		RunRemote:FireServer(true) -- the new fighter starts with running off on the server
	end
	poser = FighterPoser.NewState(Styles.ById[(model:GetAttribute("Style") or Styles.Default) :: string] or Styles.ById[Styles.Default], d.info)
	model:GetAttributeChangedSignal("Downed"):Connect(function()
		setDowned(model:GetAttribute("Downed") == true)
	end)
	if model:GetAttribute("Downed") then
		setDowned(true)
	end
end

local LIMP_INPUT: Balance.Input = { mode = "limp", move = Vector3.zero, yaw = 0, strength = 1 }

-- Which bodies this client simulates: our own (unless someone holds it: the holder's machine has
-- it), and the body we hold, which the server hands us.
local function sims(m: Model): boolean
	local by = m:GetAttribute(Grip.SimName)
	if m == char then
		return by == nil
	end
	return by == player.UserId
end

-- For the body we hold: both bodies are ours, so they can be joined (not until the handed-over
-- body has had time to arrive: a joint to a body another machine still simulates yanks us).
local function puppetSims(m: Model): boolean
	if m == char then
		return os.clock() >= puppetJoinAt and sims(m)
	end
	return sims(m)
end

-- The body we hold, once the server has handed it to us: drive it for its player (standing and
-- fighting, or a ragdoll in our hands), and join it to our fists, with the assist aimed where
-- our holding hands are going (last frame's targets, the mouse's included).
local function stepPuppet(c: Model, r: BasePart, dt: number)
	local _, held = Grip.Link(c, Grip.HoldingName)
	local mine = if held and held:GetAttribute(Grip.SimName) == player.UserId then held else nil
	if mine ~= puppet then
		Grip.Clear(puppetState)
		puppetState = Grip.NewState()
		puppet = mine
		puppetBody = nil
		puppetJoinAt = os.clock() + math.max(0, Config.GripJoinDelay)
	end
	if not mine then
		return
	end
	if not puppetBody then
		puppetBody = Puppet.new(mine)
	end
	local pb = puppetBody
	if pb then
		Puppet.Step(pb, dt)
	end
	local aims: { [string]: Vector3 }? = nil
	local hands = poser.hands
	local grips = Grip.HandTargets(c, r, poser.body)
	if hands and grips then
		for hand in grips do
			local point = hands[hand]
			if point then
				aims = aims or {}
				;(aims :: any)[hand] = r.CFrame * point
			end
		end
	end
	Grip.Step(mine, puppetState, puppetSims, aims, airborne)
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
	-- grips: what we hold is joined to our fists, and we drive it (stepPuppet). Held, our body
	-- is the holder's machine's to simulate (it drives it from what the server publishes: our
	-- moves and held fists still show, a moment late; we can't walk off). Held by a bot the server
	-- simulates us; the legs drive weaker (the grip wins a tug of war) and a held arm's muscles
	-- go weak, so it can't swing freely.
	local simmed = sims(c)
	if simmed then
		Grip.Step(c, gripState, sims)
	else
		Grip.Clear(gripState)
	end
	if simmed and not simmedSelf then
		-- back from someone's hands: fresh footing, and the muscles take the limbs from where they are
		bal = Balance.new(c, d.info)
		d:Reset()
	end
	simmedSelf = simmed
	d.simulate = simmed
	stepPuppet(c, r, dt)
	local restrain, heldArms = Grip.Held(c)
	for _, side in Grip.Hands do
		d:SetArmTone(side, if heldArms[side] then Config.GripArmTone else 1)
	end
	-- injuries (the server publishes them): a hurt limb's muscles are weaker, hurt legs walk
	-- slower and push the body around less hard
	local injury = Injury.Read(c)
	for _, limb in Injury.Limbs do
		d:SetLimbTone(limb, Injury.Tone(injury, limb))
	end
	restrain *= Injury.Drive(injury)
	if t >= nextMaintain then
		nextMaintain = t + 0.5
		d:Maintain()
		Rig.Unpower(h)
		local b = bal
		if not b or not b.lower.Parent then
			bal = Balance.new(c, d.info)
		end
	end
	local b = bal
	local change = FighterPoser.SyncDown(poser, c, Workspace:GetServerTimeNow())
	if change == "limp" then
		goLimp()
	elseif change == "released" then
		releaseBody()
	end
	local consciousness = (c:GetAttribute("Consciousness") or Config.MaxConsciousness) :: number
	showDaze(if poser.limp then Config.MaxConsciousness else consciousness)
	local wish = moveInput()
	if poser.downed then
		airborne = false
		poser.air = false
		poser.move = nil
		poser.hands = nil
		if poser.limp then
			if b then
				Balance.Step(b, dt, LIMP_INPUT, {})
			end
		else
			-- pushing up off the floor and rising: FighterPoser's get-up keys, lifted by the balance
			local pose = FighterPoser.Compute(poser, dt)
			if b then
				Balance.Step(b, dt, {
					mode = "getup",
					move = Vector3.zero,
					yaw = bodyYaw or 0,
					strength = 1,
					getUp = poser.getUp,
					getUpFace = poser.getUpFace,
					getUpDrop = poser.getUpDrop,
					getUpPitch = poser.getUpPitch,
				}, pose)
				bodyYaw = b.getUpYaw -- stand up facing the way we rose
			end
			d:SetStrength(FighterPoser.GetUpStrength(poser.getUp))
			d:SetLegTone(1)
			d:SetPose(pose)
		end
		-- Half Punch-style: hold any direction to get up; let go and you drop again
		local pushing = wish.Magnitude > 0.1 and not State.UIOpen
		if pushing ~= standSent or (pushing and t >= nextStandResend) then
			standSent = pushing
			nextStandResend = t + 0.5 -- (re-sent while held, in case one was dropped)
			StandRemote:FireServer(pushing)
		end
		return
	end
	local styleId = (c:GetAttribute("Style") or Styles.Default) :: string
	local style = Styles.ById[styleId] or Styles.ById[Styles.Default]
	poser.style = style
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
				if (not lunge or lunge == 0) and FighterPoser.IsPunch(cur.move) then
					lunge = Config.PunchStep -- step in behind the punch
				end
				if lunge then
					lunge *= (attr("KD_Step") or 1) :: number -- (the build's reach)
				end
				local hop = cur.move.hop
				if hop and hop > 0 and not airborne and b and b.mode == "stand" and b.grounded then
					-- leaping moves leave the floor here: up, then thrown forward (air mode
					-- until it lands, like a jump)
					airborne = true
					Balance.Jump(b, hop, bodyYaw or 0)
					liftHeld()
					JumpRemote:FireServer()
					if lunge and lunge ~= 0 then
						Balance.AirPush(b, facingLook() * lunge, Config.AirMaxSpeed)
					end
				elseif airborne and b then
					-- in the air nothing pushes off the floor: the move throws the whole body
					-- forward instead (a kick always does: jump kicks fly)
					local push = lunge or 0
					if cur.move.hand == "Kick" then
						push = math.max(push, Config.AirKickPush)
					end
					if push ~= 0 then
						Balance.AirPush(b, facingLook() * push, Config.AirMaxSpeed)
					end
				elseif lunge and lunge ~= 0 and b then
					-- (charges, slides and tackles drive on for their dashTime)
					Balance.Dash(b, facingLook() * lunge, cur.move.dashTime or 0.22)
				end
			end
		end
	else
		poser.move = nil
	end
	local hands: { [string]: Vector3 } = {}
	local swings: { [string]: Vector2 } = {}
	if next(handsHeld) then
		-- each held fist goes where the mouse put it (root space; the torso stays square), and
		-- the elbow turns with the way the mouse is moving it
		local send = t >= nextHandSend
		if send then
			nextHandSend = t + 1 / 12
		end
		for hand, held in handsHeld do
			if held.grip and not gripping(hand) then
				handsHeld[hand] = nil -- (the hold is gone: so is the steering)
				continue
			end
			local point = FighterPoser.HandTarget(poser.body, hand, held.offset, thrustHeld)
			if held.anchor.Magnitude > 1e-3 then
				-- (from where the fist was when the button went down, over to the mouse's own
				-- path as the mouse moves: holding still keeps the fist still)
				local k = math.clamp(held.travel / math.max(0.05, Config.HandAnchorTravel), 0, 1)
				point += held.anchor * (1 - k * k * (3 - 2 * k))
			end
			hands[hand] = point
			-- the mouse's motion, smoothed: quick to pick up a swing, slower to let it go
			local v = (held.offset - held.last) / math.max(dt, 1 / 240)
			held.last = held.offset
			local tau = if v.Magnitude > held.swing.Magnitude then 0.05 else 0.25
			held.swing = held.swing:Lerp(v, 1 - math.exp(-dt / tau))
			local sw = held.swing / math.max(0.1, Config.ElbowSwingSpeed)
			if sw.Magnitude > 1 then
				sw = sw.Unit
			end
			if thrustHeld then
				sw = Vector2.new(sw.X, 0) -- (Alt: up/down drives the fist out, not up)
			end
			swings[hand] = sw
			if held.grip then
				gripAim[hand] = point -- (let go of the button and the hand stays where you put it)
			elseif send then
				HandRemote:FireServer(hand, true, point, sw) -- so the server and other players see the arm
			end
		end
	end
	-- grab keys: a reaching hand goes out in front until it catches something; a hand that holds
	-- reaches for its hold (both hands draw it in to the chest)
	for _, hand in Grip.Hands do
		-- a grip that broke (shaken off, slipped, out of stamina) ends the reach: press again
		local holds = gripping(hand)
		if hadGrip[hand] and not holds then
			stopGrab(hand) -- the grip broke (shaken off, slipped, out of stamina): the grab is over
		end
		hadGrip[hand] = holds
		if holds then
			if t <= (wantUntil[hand] or 0) then
				-- caught: it's held now until the key is pressed again
				reaching[hand] = nil
				wantUntil[hand] = math.huge
			elseif t >= (nextLetGo[hand] or 0) then
				-- (a catch that landed after we let go or gave up reaching)
				nextLetGo[hand] = t + 0.3
				GrabRemote:FireServer(hand, nil)
			end
		end
		local untilT = reaching[hand]
		if untilT and t > untilT then
			reaching[hand] = nil -- nothing within reach in time
		end
	end
	for hand in reaching do
		tryCatch(hand)
		hands[hand] = Grip.ReachTarget(poser.body, hand)
	end
	-- holding hands reach for their hold: where the mouse put them (button held, or last time it
	-- was), otherwise where they caught (both hands: drawn in to the chest)
	local grips = Grip.HandTargets(c, r, poser.body)
	for _, hand in Grip.Hands do
		if not (grips and grips[hand]) then
			gripAim[hand] = nil
		end
	end
	if grips then
		for hand, point in grips do
			local steered = handsHeld[hand]
			if not (steered and steered.grip) then
				hands[hand] = gripAim[hand] or point
				swings[hand] = nil
			end
		end
	end
	poser.hands = if next(hands) then hands else nil
	poser.handSwing = if next(swings) then swings else nil
	-- turning is weighted: the body follows the camera at a limited rate (slower while swinging) and the head and chest lead the hips. While a fist is held the swing must come
	-- out the same wherever the camera points: the body keeps the facing it had when the button
	-- went down and the chest stays square to it (no lead toward the camera), so the fist lands
	-- where the mouse put it relative to the body.
	if airborne then
		-- in the air the facing stays where the jump left it (the spin is the player's)
		poser.turnLead = 0
		poser.turnSpeed = 0
	elseif next(handsHeld) then
		bodyYaw = bodyYaw or CameraController.Yaw()
		poser.turnLead = 0
		poser.turnSpeed = 0
	else
		local camYaw = CameraController.Yaw()
		local yaw = bodyYaw or camYaw
		local diff = ((camYaw - yaw + 180) % 360) - 180
		local maxRate = if cur then Config.TurnRateAttack else Config.TurnRate
		local rate = math.clamp(diff * Config.TurnEase, -maxRate, maxRate)
		yaw += rate * dt
		bodyYaw = yaw
		poser.turnLead = math.clamp(((camYaw - yaw + 180) % 360) - 180, -40, 40) * 0.8
		poser.turnSpeed = math.abs(rate)
	end
	poser.air = airborne
	poser.airSpin = if poser.air then flipInput() else Vector2.zero
	local pose, strength, isLive = FighterPoser.Compute(poser, dt)
	live = isLive
	-- strength: the move's keyframe stiffness, the style, stamina, a moment of looseness after a
	-- hit, and above all consciousness (a dazed fighter's muscles and balance are weak)
	local stamina = (c:GetAttribute("Stamina") or Config.MaxStamina) :: number
	local tired = if stamina < Config.LowStaminaThreshold then 0.65 else 1
	local loose = 1
	if t < looseUntil then
		loose = Config.HitLooseFactor + (1 - Config.HitLooseFactor) * (1 - (looseUntil - t) / Config.HitLooseTime)
	end
	local awake = Balance.Strength(consciousness)
	-- crouching (Ctrl, on the ground): eases down and back up; slides and sweeps drop low
	-- for as long as they play, faster
	local moveLow = if cur and cur.move.low and not airborne then cur.move.low else 0
	local wantCrouch = math.max(if crouchHeld and not airborne and not State.UIOpen then 1 else 0, moveLow)
	local crouchRate = dt / math.max(0.02, Config.CrouchTime) * (if moveLow > 0 then 3 else 1)
	crouchAmt += math.clamp(wantCrouch - crouchAmt, -crouchRate, crouchRate)
	-- walking speed: slower while swinging or crouched, faster while running (Shift)
	local speed = style.stats.walkSpeed * B.WalkScale
	if cur then
		speed *= 0.55
	elseif running and stamina > 1 and not crouchHeld then
		speed *= Config.RunSpeedMult
	end
	speed *= 1 + (Config.CrouchSpeed - 1) * crouchAmt
	if c:GetAttribute("Grabbing") == true then
		speed *= 0.5
	end
	speed *= (0.6 + 0.4 * awake) * Injury.WalkScale(injury)
	speed *= (attr("KD_Speed") or 1) :: number -- (the build)
	local balanced = 1
	if b then
		local inAir = airborne
		balanced = Balance.Step(b, dt, {
			mode = if inAir then "air" else "stand",
			restrain = restrain,
			move = wish * speed,
			yaw = (bodyYaw or 0) + poser.hipYaw, -- (+ the hips turning into a punch)
			strength = awake * (if tired < 1 then 0.85 else 1) * (0.6 + 0.4 * loose),
			freeLegs = poser.moveLegs,
			flip = if inAir then flipInput() else nil,
			crouch = crouchAmt,
		}, pose)
		if airborne and b.touchdown then
			-- down again: face the way the body came down (if it's upright enough to stand on)
			airborne = false
			local look = b.lower.CFrame.LookVector
			if b.upper.CFrame.UpVector.Y > 0.6 and Vector3.new(look.X, 0, look.Z).Magnitude > 0.3 then
				bodyYaw = math.deg(math.atan2(-look.X, -look.Z))
			end
		end
		-- fallen over (landed on your back, or shoved past catching): we simulate our own body,
		-- so we see it first. Tell the server now: it knocks us down without waiting to see the
		-- body lie there itself.
		if not airborne and t >= b.grace and t - fellAt > 0.3 then
			local gap = b.lower.Position.Y - b.ground
			if Ragdoll.Uprightness(c) < Config.FallTiltUp and gap < b.info.standHeight * Config.FallFloorHeight then
				fellAt = t
				FellRemote:FireServer()
			end
		end
	end
	local muscle = (attr("KD_Muscle") or 1) :: number -- (the build)
	d:SetStrength(math.max(0.05, strength * style.stats.jointStrength * muscle * tired * loose * awake * balanced))
	-- in the air the legs hang loose on their hinges and swing with the spin (a kick tenses them)
	d:SetLegTone(if airborne and not (cur and cur.move.hand == "Kick") then Config.AirLegTone else 1)
	d:SetPose(pose)
	if cur and current == cur then
		detectHits(cur, live)
	end
	for hand, held in handsHeld do
		if not held.grip and not (cur and cur.move.hand == hand) then
			detectHandHits(hand)
		end
	end
	detectImpacts(if cur and current == cur then cur else nil)
end

function FighterController.Start()
	CameraController.MouseSink = FighterController.MouseDelta
	task.spawn(function()
		-- the default PlayerModule reads keyboard, gamepad and touch movement for us
		local scripts = player:WaitForChild("PlayerScripts", 30)
		local module = scripts and scripts:WaitForChild("PlayerModule", 30)
		if module and module:IsA("ModuleScript") then
			local ok, pm = pcall(require, module)
			if ok and type(pm) == "table" and pm.GetControls then
				local got, c = pcall(function()
					return (pm :: any):GetControls()
				end)
				if got then
					controls = c
				end
			end
		end
	end)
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
		if type(reason) == "string" and reason ~= "Busy" and reason ~= "Cooldown" and reason ~= "Grabbing" then
			messageEvent:Fire(reason)
		end
	end)
	Remotes.Event("Knockback").OnClientEvent:Connect(function(velocity, loosen, partName, model)
		local r = root
		if typeof(velocity) ~= "Vector3" or velocity ~= velocity or velocity.Magnitude > 400 or not r then
			return
		end
		if typeof(model) == "Instance" and model:IsA("Model") and model ~= char then
			-- the body we hold (we simulate it): it takes the hit
			if model == puppet then
				local part = if type(partName) == "string" and #partName < 40 then partName else nil
				if Grip.Limp(model) then
					if (type(loosen) == "number" and loosen > 0) or not part then
						Ragdoll.Fling(model, velocity)
					end
				else
					Balance.Push(model, velocity) -- on its feet: it steps, braces or falls over
				end
				if part then
					Ragdoll.HitReact(model, part, velocity * Config.HitReact)
				end
			end
			return
		end
		local c = char
		local struck = if type(partName) == "string" and #partName < 40 then partName else nil
		local t0 = c and c:GetAttribute("GetUpT")
		if c and c:GetAttribute("Downed") == true and not (type(t0) == "number" and t0 > 0) then
			-- knocked down: send the limp body flying; hit on the ground: the struck limb flops
			if not Ragdoll.IsLimp(c) then
				goLimp()
			end
			if (type(loosen) == "number" and loosen > 0) or not struck then
				Ragdoll.Fling(c, velocity)
			end
			if struck then
				Ragdoll.HitReact(c, struck, velocity * Config.HitReact)
			end
			CameraController.Shake = math.max(CameraController.Shake, 0.5)
			return
		end
		if c then
			Balance.Push(c, velocity) -- the whole body is knocked: step, brake, or fall over
			if struck then
				Ragdoll.HitReact(c, struck, velocity * Config.HitReact) -- the struck limb / head snaps back
			end
		end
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

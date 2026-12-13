--!strict
-- Physical balance for an active ragdoll (Half Punch style). Nothing holds a fighter up but
-- forces on its own body parts:
--
--  * a lift force under the middle of the body (pelvis and chest, split by weight) carries the
--    body's weight and holds the pelvis at standing height;
--  * an upright torque on the hips and the chest keeps them level, turned toward where the
--    fighter faces (leaning into speed, swaying when dazed);
--  * a drive force on the pelvis chases the walking speed and brakes after a push;
--  * the legs step: each foot stays planted on the floor until the body's capture point (where
--    the centre of mass is heading) leaves the feet, or the body walks off it, and then it
--    swings to where it is needed. Two-bone IK (LegIK.luau) turns the foot targets into hip and
--    knee muscle targets, so the legs really reach the floor. (There are no ankles: the foot is
--    the end of the shin, and the sole is its bottom face.)
--
-- If the capture point gets too far outside the feet, or the chest tips too far, the lift and
-- the torques fade out (faster for a dazed fighter: low strength shrinks the margin) and the body
-- falls over under its own weight; the server sees the fall and calls it a knockdown.
--
-- A jump (Balance.Jump, Space) throws the body straight up and switches to "air": no lift, no
-- drive and no stepping; the hips and chest turn wherever the player spins them (W/S flip forward
-- and back, A/D cartwheel left and right) and the pose holds the limbs. Coming down near the
-- floor it reports a touchdown, and standing takes over: land on your feet or fall over.
--
-- Runs on the machine that simulates the fighter (its player's client, or the server for bots
-- and for bodies it holds). The forces live on the body (Ragdoll.Setup makes them on the server);
-- this only sets their values.

local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Body = require(script.Parent.Body)
local Config = require(script.Parent.Config)
local LegIK = require(script.Parent.LegIK)
local Types = require(script.Parent.Types)

type Pose = Types.Pose
type BodyInfo = Types.BodyInfo

local Balance = {}

local IS_SERVER = RunService:IsServer()
local B = Config.Balance

Balance.AttName = "KD_BalanceAtt"
Balance.LiftName = "KD_Lift"
Balance.UprightName = "KD_Upright"

export type Mode = "stand" | "limp" | "getup" | "air"

export type Input = {
	mode: Mode,
	move: Vector3, -- desired walking velocity (studs/s, world; Y ignored)
	yaw: number, -- degrees: where the body faces (0 = -Z)
	strength: number, -- 1 = fresh; lower when dazed, tired or just hit
	getUp: number?, -- 0..1 through the get-up
	getUpFace: number?, -- -1 rising from face down, 1 from face up
	getUpDrop: number?, -- the get-up's pelvis drop (fraction of BodyInfo.lieDrop)
	getUpPitch: number?, -- the get-up's body pitch (degrees)
	freeLegs: { [string]: boolean }?, -- "Left"/"Right" legs the current move animates
	flip: Vector2?, -- in the air: spin input, X forward (+1 = W, a front flip), Y right (+1 = D)
	restrain: number?, -- 0..1: share of the drive left to the body (someone holds it: Grip.Restrain); 1 when free
	crouch: number?, -- 0..1: how far down the body sits (Ctrl: the hips drop, the knees bend, the chest leans in)
}

type Swing = { from: Vector3, t0: number, dur: number, land: Vector3 }

type Foot = {
	side: string,
	sign: number, -- 1 right, -1 left
	stagger: number, -- studs forward of the hips when standing (fighting stance)
	part: BasePart, -- the shin (its bottom is the sole)
	hip: Motor6D,
	knee: Motor6D,
	pos: Vector3, -- planted sole position (world, its centre)
	planted: boolean,
	swing: Swing?,
}

export type Controller = {
	model: Model,
	info: BodyInfo,
	lower: BasePart,
	upper: BasePart,
	parts: { BasePart },
	masses: { number },
	mass: number,
	massUp: number,
	liftLo: VectorForce,
	liftUp: VectorForce,
	alignLo: AlignOrientation,
	alignUp: AlignOrientation,
	waist: Motor6D?,
	feet: { [string]: Foot },
	lastSide: string,
	nextStep: number,
	sf: number, -- support: 1 standing firm .. 0 falling
	integ: number,
	dash: { v: Vector3, untilT: number }?,
	grace: number,
	mode: Mode,
	anchor: Vector3?,
	getUpYaw: number, -- degrees
	wobble: number,
	ground: number,
	grounded: boolean,
	airCf: CFrame, -- in the air: the orientation the hips spin to
	flipHeld: number, -- in the air: seconds a spin direction has been held (the spin speeds up)
	airT0: number, -- when the jump left the floor
	touchdown: boolean, -- in the air: coming down onto the floor (time to stand)
	landUntil: number, -- a clean landing: the legs may push harder than usual until then
	riseUntil: number, -- just stood up: the body can't rise faster than B.GetUpRise until then
	ray: RaycastParams,
	sent: { [Instance]: any },
}

local UPPER_BODY = {
	UpperTorso = true,
	Head = true,
	LeftUpperArm = true,
	LeftLowerArm = true,
	RightUpperArm = true,
	RightLowerArm = true,
}

local function flat(v: Vector3): Vector3
	return Vector3.new(v.X, 0, v.Z)
end

local function smooth(x: number): number
	x = math.clamp(x, 0, 1)
	return x * x * (3 - 2 * x)
end

local function childMotor(model: Model, part: string, joint: string): Motor6D?
	local p = model:FindFirstChild(part)
	local m = p and p:FindFirstChild(joint)
	return if m and m:IsA("Motor6D") then m else nil
end

local function actuators(part: BasePart): (VectorForce?, AlignOrientation?)
	local f = part:FindFirstChild(Balance.LiftName)
	local a = part:FindFirstChild(Balance.UprightName)
	return if f and f:IsA("VectorForce") then f else nil, if a and a:IsA("AlignOrientation") then a else nil
end

-- A controller for a body that Ragdoll.Setup has prepared, else nil (try again later).
function Balance.new(model: Model, info: BodyInfo): Controller?
	local lower = model:FindFirstChild("LowerTorso")
	local upper = model:FindFirstChild("UpperTorso")
	if not (lower and lower:IsA("BasePart") and upper and upper:IsA("BasePart")) then
		return nil
	end
	local liftLo, alignLo = actuators(lower)
	local liftUp, alignUp = actuators(upper)
	if not (liftLo and alignLo and liftUp and alignUp) then
		return nil
	end
	local parts, masses = {}, {}
	local mass, massUp = 0, 0
	for _, c in model:GetChildren() do
		if c:IsA("BasePart") and c.Name ~= "HumanoidRootPart" and not c.Massless then
			local m = c:GetMass()
			table.insert(parts, c)
			table.insert(masses, m)
			mass += m
			if UPPER_BODY[c.Name] then
				massUp += m
			end
		end
	end
	if mass <= 0 then
		return nil
	end
	local feet: { [string]: Foot } = {}
	for _, side in { "Right", "Left" } do
		local part = model:FindFirstChild(`{side}LowerLeg`)
		local hip = childMotor(model, `{side}UpperLeg`, `{side}Hip`)
		local knee = childMotor(model, `{side}LowerLeg`, `{side}Knee`)
		if not (part and part:IsA("BasePart") and hip and knee) then
			return nil
		end
		feet[side] = {
			side = side,
			sign = if side == "Right" then 1 else -1,
			stagger = if side == "Left" then B.Stagger else -B.Stagger,
			part = part,
			hip = hip,
			knee = knee,
			pos = Vector3.zero,
			planted = false,
			swing = nil,
		}
	end
	local ray = RaycastParams.new()
	ray.FilterType = Enum.RaycastFilterType.Exclude
	ray.FilterDescendantsInstances = { model }
	ray.CollisionGroup = Body.ProbeGroup -- the world only: not fighters' bodies
	ray.IgnoreWater = true
	return {
		model = model,
		info = info,
		lower = lower,
		upper = upper,
		parts = parts,
		masses = masses,
		mass = mass,
		massUp = massUp,
		liftLo = liftLo,
		liftUp = liftUp,
		alignLo = alignLo,
		alignUp = alignUp,
		waist = childMotor(model, "UpperTorso", "Waist"),
		feet = feet,
		lastSide = "Left",
		nextStep = 0,
		sf = 1,
		integ = 0,
		dash = nil,
		grace = 0,
		mode = "limp",
		anchor = nil,
		getUpYaw = 0,
		wobble = math.random() * 10,
		ground = lower.Position.Y - info.standHeight,
		grounded = false,
		airCf = CFrame.identity,
		flipHeld = 0,
		airT0 = 0,
		touchdown = false,
		landUntil = 0,
		riseUntil = 0,
		ray = ray,
		sent = {},
	}
end

-- Actuator writes. The server's writes replicate to every client, so it only sends real changes;
-- a client's stay local and are cheap, so it writes every frame (and that way a value the server
-- set while it held the body never lingers).
local function setForce(c: Controller, vf: VectorForce, f: Vector3)
	if IS_SERVER then
		local last = c.sent[vf]
		if last and (last - f).Magnitude < c.mass * 3 then
			return
		end
		c.sent[vf] = f
	end
	vf.Force = f
end

local function setAlign(c: Controller, a: AlignOrientation, target: CFrame, torque: number, speed: number)
	if IS_SERVER then
		local last = c.sent[a]
		if last then
			local turned = (last.cf.LookVector - target.LookVector).Magnitude + (last.cf.UpVector - target.UpVector).Magnitude
			local dt = math.abs(last.torque - torque)
			if turned < 0.01 and dt <= math.max(1, torque * 0.04) and last.speed == speed then
				return
			end
		end
		c.sent[a] = { cf = target, torque = torque, speed = speed }
	end
	a.CFrame = target
	a.MaxTorque = torque
	a.Responsiveness = speed
end

local function relax(c: Controller)
	setForce(c, c.liftLo, Vector3.zero)
	setForce(c, c.liftUp, Vector3.zero)
	setAlign(c, c.alignLo, c.alignLo.CFrame, 0, B.UprightSpeed)
	setAlign(c, c.alignUp, c.alignUp.CFrame, 0, B.UprightSpeed)
end

local function centre(c: Controller): (Vector3, Vector3)
	local sum, vsum = Vector3.zero, Vector3.zero
	for i, p in c.parts do
		local m = c.masses[i]
		sum += p.Position * m
		vsum += p.AssemblyLinearVelocity * m
	end
	return sum / c.mass, vsum / c.mass
end

local function groundAt(c: Controller, x: number, z: number, fromY: number, depth: number): number?
	local hit = Workspace:Raycast(Vector3.new(x, fromY, z), Vector3.new(0, -depth, 0), c.ray)
	return if hit then hit.Position.Y else nil
end

local function soleWorld(f: Foot): Vector3
	return (f.part.CFrame * CFrame.new(0, -f.part.Size.Y / 2, 0)).Position
end

local function hipWorld(c: Controller, f: Foot): CFrame
	return c.lower.CFrame * f.hip.C0
end

-- plants a foot where it is now (on the floor below it)
local function plant(c: Controller, f: Foot)
	local p = soleWorld(f)
	local gy = groundAt(c, p.X, p.Z, p.Y + 1.5, 4)
	f.pos = Vector3.new(p.X, (gy or c.ground) + c.info.ankleDrop, p.Z)
	f.planted = true
	f.swing = nil
end

-- most a foot can be from its hip sideways with the leg nearly straight
local function reachAt(c: Controller, f: Foot, soleY: number): (Vector3, number)
	local hip = hipWorld(c, f).Position
	local r = LegIK.HipHeight(0, c.info.thigh, c.info.shin, 0.97)
	local v = hip.Y - soleY
	return hip, math.sqrt(math.max(0, r * r - v * v))
end

-- keeps a target within the leg's reach (the foot slides along when the body runs away from it)
local function withinReach(c: Controller, f: Foot, p: Vector3): Vector3
	local hip, reach = reachAt(c, f, p.Y)
	local off = flat(p - hip)
	if off.Magnitude > reach then
		local h = flat(hip) + off.Unit * reach
		return Vector3.new(h.X, p.Y, h.Z)
	end
	return p
end

-- Hip and knee muscle targets (degrees) that put the sole's centre at `target`.
local function solveLeg(c: Controller, f: Foot, target: Vector3, pose: Pose)
	local hip = hipWorld(c, f)
	local d = hip:PointToObjectSpace(target)
	local rx, rz, flex = LegIK.Solve(d, c.info.thigh, c.info.shin)
	pose[`{f.side}Hip`] = Vector3.new(math.deg(rx), 0, math.deg(rz))
	pose[`{f.side}Knee`] = Vector3.new(-math.deg(flex), 0, 0)
end

local function segmentDistance(p: Vector3, a: Vector3, b: Vector3): number
	local ab = flat(b - a)
	local ap = flat(p - a)
	local l2 = ab:Dot(ab)
	local t = if l2 > 1e-6 then math.clamp(ap:Dot(ab) / l2, 0, 1) else 0
	return (ap - ab * t).Magnitude
end

-- 1 while the chest is upright enough to stand, fading to 0 as it tips past the fall tilt.
local function tiltSupport(c: Controller): number
	local tilt = math.deg(math.acos(math.clamp(c.upper.CFrame.UpVector.Y, -1, 1)))
	return math.clamp(1 - (tilt - B.FallTilt) / math.max(1, B.FallTiltLimit - B.FallTilt), 0, 1)
end

-- Getting up (and just after): the body never rises faster than B.GetUpRise. The lift and the
-- legs straightening against the floor together could otherwise throw it into the air.
local function capRise(c: Controller)
	local cap = B.GetUpRise
	for _, p in c.parts do
		local v = p.AssemblyLinearVelocity
		if v.Y > cap then
			p.AssemblyLinearVelocity = Vector3.new(v.X, cap, v.Z)
		end
	end
end

local function enter(c: Controller, mode: Mode, input: Input, now: number)
	local was = c.mode
	c.mode = mode
	c.integ = 0
	c.dash = nil
	c.touchdown = false
	-- (Ragdoll.DropBalance may have zeroed the actuators behind our back: write everything anew)
	table.clear(c.sent)
	for _, f in c.feet do
		f.planted = false
		f.swing = nil
	end
	if mode == "limp" then
		c.anchor = nil
		relax(c)
	elseif mode == "getup" then
		c.anchor = flat(c.lower.Position)
		c.getUpYaw = Balance.GetUpYaw(c.model, input.getUpFace or 1)
	elseif mode == "air" then
		c.anchor = nil
		c.sf = 1
	elseif was == "air" then
		-- landing: support only as far as the body came down upright (no help righting a body
		-- that lands on its head); a clean landing gets a moment to soak up the drop
		local up = tiltSupport(c)
		c.sf = up
		if up >= 1 then
			c.grace = math.max(c.grace, now + B.LandGrace)
			c.landUntil = now + B.LandGrace
		end
	else
		if was == "getup" or was == "limp" then
			c.grace = now + B.Grace
			c.riseUntil = now + B.RiseHold
		end
		c.sf = math.max(c.sf, 0.9)
	end
end

-- Which way to face rising from the floor: face down, toward where the head points; face up,
-- toward the feet (so the get-up keys' pitch lines up with how the body lies).
function Balance.GetUpYaw(model: Model, face: number): number
	local upper = model:FindFirstChild("UpperTorso")
	if not (upper and upper:IsA("BasePart")) then
		return 0
	end
	local h = flat(upper.CFrame.UpVector)
	if h.Magnitude < 0.25 then
		-- (sitting up or on its head: go by which way the chest faces instead)
		h = flat(upper.CFrame.LookVector) * -face
	end
	h = if h.Magnitude > 1e-3 then h.Unit else Vector3.new(0, 0, -1)
	local look = if face < 0 then h else -h
	return math.deg(math.atan2(-look.X, -look.Z))
end

-- A burst of speed the body drives itself at for a moment (lunges, charges, slides): it can't stumble
-- out of it.
function Balance.Dash(c: Controller, velocity: Vector3, duration: number)
	c.dash = { v = flat(velocity), untilT = os.clock() + duration }
	local up = velocity.Y
	if up ~= 0 then
		c.riseUntil = 0
		for _, p in c.parts do
			p.AssemblyLinearVelocity += Vector3.new(0, up, 0)
		end
	end
end

-- Jumps: throws the whole body straight up at `up` studs/s, facing `yaw` degrees. Step it in
-- "air" mode from now until it reports a touchdown.
function Balance.Jump(c: Controller, up: number, yaw: number)
	for _, p in c.parts do
		local v = p.AssemblyLinearVelocity
		p.AssemblyLinearVelocity = Vector3.new(v.X, math.max(v.Y, 0) + up, v.Z)
	end
	c.airCf = CFrame.Angles(0, math.rad(yaw), 0)
	c.riseUntil = 0
	c.flipHeld = 0
	c.airT0 = os.clock()
	c.touchdown = false
end

-- In the air (a move's lunge, a jump kick): throws the whole body along `velocity` (horizontal),
-- never past `maxSpeed` studs/s across the ground.
function Balance.AirPush(c: Controller, velocity: Vector3, maxSpeed: number)
	local add = flat(velocity)
	for _, p in c.parts do
		local v = p.AssemblyLinearVelocity
		local h = flat(v) + add
		if h.Magnitude > maxSpeed then
			h = h.Unit * maxSpeed
		end
		p.AssemblyLinearVelocity = Vector3.new(h.X, v.Y, h.Z)
	end
end

-- Knocks the whole body by `velocity` (knockback): it has to step or brake to stay up. Call on
-- the machine that simulates the body.
function Balance.Push(model: Model, velocity: Vector3)
	if velocity.Magnitude ~= velocity.Magnitude then
		return
	end
	for _, p in model:GetChildren() do
		-- (the HumanoidRootPart rides the pelvis: pushing both would push the pelvis twice)
		if p:IsA("BasePart") and p.Name ~= "HumanoidRootPart" then
			p.AssemblyLinearVelocity += velocity
		end
	end
end

-- Strength from consciousness: Config.DazedStrength with almost none left, 1 fully awake.
function Balance.Strength(consciousness: number): number
	local c = math.clamp(consciousness / Config.MaxConsciousness, 0, 1)
	return Config.DazedStrength + (1 - Config.DazedStrength) * c ^ 0.7
end

-- 1 standing firm .. 0 falling.
function Balance.Support(c: Controller): number
	return c.sf
end

-- One frame. Sets the forces and writes the leg joints into `pose` (unless the legs are free:
-- in the air, or animated by a move). Returns the muscle multiplier for the rest of the body
-- (losing balance goes floppy).
function Balance.Step(c: Controller, dt: number, input: Input, pose: Pose): number
	local now = os.clock()
	local mode: Mode = input.mode
	if mode ~= c.mode then
		enter(c, mode, input, now)
	end
	if mode == "limp" then
		return 1
	end
	dt = math.clamp(dt, 1 / 240, 0.1)
	local g = Workspace.Gravity
	local info = c.info
	local lower = c.lower
	local pelvis = lower.CFrame
	local pelvisPos = pelvis.Position
	local vPel = lower.AssemblyLinearVelocity
	local com, comV = centre(c)
	local comH, vH = flat(com), flat(comV)

	-- the floor under the body
	local gy = groundAt(c, com.X, com.Z, pelvisPos.Y + 1, info.standHeight * 2 + 3)
	local grounded = gy ~= nil and pelvisPos.Y - (gy :: number) < info.standHeight * 1.8
	if gy then
		c.ground = gy
	end
	c.grounded = grounded

	local strength = math.clamp(input.strength, 0.05, 1.5)
	local firm = math.clamp(strength, 0.2, 1)
	local massLo = c.mass - c.massUp
	local waistRot = CFrame.identity
	local waist = c.waist
	if waist then
		local w = pose.Waist or Vector3.zero
		waistRot = waist.C0.Rotation * CFrame.fromEulerAnglesXYZ(math.rad(w.X), math.rad(w.Y), math.rad(w.Z)) * waist.C1.Rotation:Inverse()
	end
	local chestHeight = c.upper.Size.Y

	if mode == "air" then
		-- in the air after a jump: nothing holds the body up or moves it along. The hips and
		-- chest turn to where the player spins them; letting go stops the spin where it is.
		setForce(c, c.liftLo, Vector3.zero)
		setForce(c, c.liftUp, Vector3.zero)
		local rot = lower.CFrame.Rotation
		local flip = input.flip or Vector2.zero
		if flip.Magnitude > 0.05 then
			if flip.Magnitude > 1 then
				flip = flip.Unit
			end
			-- slow at first, then faster and faster: the speed doubles every FlipDoubleTime
			c.flipHeld += dt
			local speed = Config.FlipSpeed * 2 ^ (c.flipHeld / math.max(0.01, Config.FlipDoubleTime))
			local turn = math.rad(math.min(speed, math.max(Config.FlipSpeed, Config.FlipMaxSpeed))) * dt
			-- (about the body's own axes: -X tips the head forward, -Z tips it to the right)
			c.airCf = c.airCf * CFrame.Angles(-flip.X * turn, 0, -flip.Y * turn)
			-- the target never runs far ahead of the body (the torque would take the short way
			-- back round)
			local axis, angle = (rot:Inverse() * c.airCf):ToAxisAngle()
			local lead = math.rad(B.AirLead)
			if math.abs(angle) > lead and axis.Magnitude > 0.5 then
				c.airCf = rot * CFrame.fromAxisAngle(axis.Unit, lead * math.sign(angle))
			end
		else
			c.flipHeld = 0 -- let go: the next spin starts slow again
		end
		-- (sized at standard gravity, like the muscles: spinning has nothing to do with weight)
		local spin = 196.2 * info.standHeight * B.AirTorque
		setAlign(c, c.alignLo, c.airCf, c.mass * spin, B.AirSpeed)
		setAlign(c, c.alignUp, c.airCf * waistRot, c.massUp * spin * 0.5, B.AirSpeed)
		-- touchdown: coming down with the floor close under the body (or stuck up there)
		local since = now - c.airT0
		local gap = if gy then com.Y - (gy :: number) else math.huge
		c.touchdown = since > 3 or (since > 0.15 and comV.Y <= 0 and gap < info.standHeight * B.LandHeight)
		c.sf = 1
		return 1
	end

	if mode == "getup" then
		-- rising: follow FighterPoser's get-up keys (pelvis drop and body pitch), on the spot
		local p = input.getUp or 0
		local e = smooth(p)
		local yawCf = CFrame.Angles(0, math.rad(c.getUpYaw), 0)
		local hT = c.ground + info.standHeight * (1 + (B.StandHeight - 1) * e) - info.lieDrop * (input.getUpDrop or 0)
		local ay = g * (0.25 + 0.75 * e) + 110 * (hT - pelvisPos.Y) - 19 * vPel.Y
		-- (it may pull down as well: above the keys' height the body is held there, not left to
		-- fly on whatever the legs pushed into it)
		ay = math.clamp(ay, -0.6 * g, 2.2 * g)
		capRise(c)
		local anchor = c.anchor or flat(pelvisPos)
		local aH = flat(anchor - pelvisPos) * 25 - flat(vPel) * 9
		if aH.Magnitude > 60 then
			aH = aH.Unit * 60
		end
		setForce(c, c.liftLo, Vector3.new(c.mass * aH.X, massLo * ay, c.mass * aH.Z))
		setForce(c, c.liftUp, Vector3.new(0, c.massUp * ay, 0))
		local target = yawCf * CFrame.Angles(math.rad(input.getUpPitch or 0), 0, 0)
		local push = 0.4 + 0.6 * e
		setAlign(c, c.alignLo, target, c.mass * g * info.standHeight * 1.3 * push, 12)
		setAlign(c, c.alignUp, target * waistRot, c.massUp * g * chestHeight * 1.2 * push, 12)
		-- legs: the key poses until the feet are under the body, then planted and straightening
		if p >= 0.8 then
			for _, f in c.feet do
				if not f.planted then
					plant(c, f)
				end
				solveLeg(c, f, withinReach(c, f, f.pos), pose)
			end
		end
		c.sf = 1
		return 1
	end

	-- standing (a grab only pulls on the body: shared/Grip.luau; the balance fights it like any push)
	if now < c.riseUntil then
		capRise(c) -- (just stood up)
	end
	local yawCf = CFrame.Angles(0, math.rad(input.yaw), 0)
	local fwd, right = yawCf.LookVector, yawCf.RightVector
	local dash = c.dash
	if dash and now >= dash.untilT then
		c.dash = nil
		dash = nil
	end
	local vDes = if dash then dash.v else flat(input.move)
	local speed = vDes.Magnitude
	local moving = speed > 1.5 or vH.Magnitude > 5
	local free = input.freeLegs
	local feet = c.feet
	local crouch = math.clamp(input.crouch or 0, 0, 1)

	-- feet ---------------------------------------------------------------------------------
	local walk = math.clamp(speed / 12, 0, 1)
	local pace = math.max(speed, vH.Magnitude)
	local dur = if moving then math.max(B.MinStepTime, B.StepTime - 0.006 * pace) else B.StepTime
	dur *= 1 + 0.5 * (1 - firm)
	local function spot(f: Foot, remain: number): Vector3
		-- where this foot belongs when it lands `remain` seconds from now: beside the body (a
		-- staggered fighting stance when still), ahead of it when walking, at the capture point
		-- when knocked about
		local hw = math.abs((info.hips[f.side] or Vector3.new(0.5 * f.sign, 0, 0)).X) + B.StanceWidth + B.CrouchWiden * crouch
		local ahead = vH * remain + vDes * (dur * 0.5) + (vH - vDes) * B.CaptureTime
		return comH + ahead + right * (hw * f.sign) + fwd * (f.stagger * (1 - walk))
	end
	if grounded then
		for side, f in feet do
			if free and free[side] then
				f.planted = false
				f.swing = nil
			elseif not f.planted and not f.swing then
				plant(c, f)
			end
		end
		-- swings in progress: re-aim at where the foot is wanted now, land when the time is up
		for side, f in feet do
			local sw = f.swing
			if not sw then
				continue
			end
			local other = feet[if side == "Right" then "Left" else "Right"]
			local remain = math.max(0, sw.dur - (now - sw.t0))
			local land = spot(f, remain)
			if other.planted then
				local off = flat(land - other.pos)
				if off.Magnitude > B.MaxStep then
					land = flat(other.pos) + off.Unit * B.MaxStep
				end
			end
			local ly = groundAt(c, land.X, land.Z, pelvisPos.Y + 1, info.standHeight * 2 + 3) or c.ground
			sw.land = Vector3.new(land.X, ly + info.ankleDrop, land.Z)
			if now - sw.t0 >= sw.dur then
				f.pos = withinReach(c, f, sw.land)
				f.planted = true
				f.swing = nil
				c.lastSide = side
				c.nextStep = now + (if moving then 0.02 else 0.08)
			end
		end
		-- a new step?
		local swinging = feet.Right.swing ~= nil or feet.Left.swing ~= nil
		if grounded and not swinging and now >= c.nextStep and feet.Right.planted and feet.Left.planted then
			local cp = comH + vH * B.CaptureTime
			local out = math.max(0, segmentDistance(cp, feet.Right.pos, feet.Left.pos) - 0.35)
			local driftR = (flat(feet.Right.pos) - spot(feet.Right, 0)).Magnitude
			local driftL = (flat(feet.Left.pos) - spot(feet.Left, 0)).Magnitude
			local pick: string? = nil
			if moving then
				pick = if c.lastSide == "Right" then "Left" else "Right"
			elseif out > B.StepError or math.max(driftR, driftL) > B.FootDrift then
				pick = if driftR >= driftL then "Right" else "Left"
			end
			if pick and not (free and free[pick]) then
				local f = feet[pick]
				f.planted = false
				f.swing = { from = f.pos, t0 = now, dur = dur, land = f.pos }
			end
		end
		-- planted feet stay put (sliding only once the body gets out of their reach)
		for _, f in feet do
			if f.planted then
				f.pos = withinReach(c, f, f.pos)
			end
		end
	end

	-- support: the line between the feet (or the planted foot and where the other one lands)
	local a, b = feet.Right.pos, feet.Left.pos
	local rs, ls = feet.Right.swing, feet.Left.swing
	if rs then
		a = rs.land
	elseif not feet.Right.planted then
		a = b
	end
	if ls then
		b = ls.land
	elseif not feet.Left.planted then
		b = a
	end
	local cp = comH + vH * B.CaptureTime
	local out = math.max(0, segmentDistance(cp, a, b) - 0.35)
	local tilt = math.deg(math.acos(math.clamp(c.upper.CFrame.UpVector.Y, -1, 1)))
	local margin = B.FallRadius + 0.6 * firm
	local raw = math.clamp(1 - (out - margin) / B.FallFade, 0, 1)
		* math.clamp(1 - (tilt - B.FallTilt) / (B.FallTiltLimit - B.FallTilt), 0, 1)
	if not grounded then
		raw = 0
	end
	if dash or now < c.grace then
		raw = math.max(raw, 0.9)
	end
	local rate = if raw < c.sf then 10 else 3
	c.sf += math.clamp(raw - c.sf, -rate * dt, rate * dt)
	local sf = c.sf

	-- lift ---------------------------------------------------------------------------------
	local frac = B.StandHeight - 0.05 * walk - 0.08 * (1 - firm)
	frac += (B.CrouchHeight - frac) * crouch -- (crouched: down low on bent knees)
	local hT = c.ground + info.standHeight * frac
	-- a wide stance lowers the hips so both feet still reach the floor
	for _, f in feet do
		if f.planted then
			local hip = hipWorld(c, f).Position
			local r = flat(f.pos - hip).Magnitude
			local maxHip = f.pos.Y + LegIK.HipHeight(r, info.thigh, info.shin, 0.96)
			hT = math.min(hT, maxHip + (pelvisPos.Y - hip.Y))
		end
	end
	hT = math.max(hT, c.ground + info.standHeight * 0.55)
	local kp = B.LiftGain * (0.4 + 0.6 * firm)
	local kd = 2 * math.sqrt(kp) * 0.85
	local errH = hT - pelvisPos.Y
	if grounded and sf > 0.5 then
		c.integ = math.clamp(c.integ + errH * 4 * dt, -0.35 * g, 0.35 * g)
	end
	local ay = g + kp * errH - kd * vPel.Y + c.integ
	-- (landing a jump the legs soak up the drop: they may push much harder for a moment)
	ay = math.clamp(ay, 0, (if now < c.landUntil then B.LandLift else 2.2) * g) * sf
	if not grounded then
		ay = 0
	end

	-- drive --------------------------------------------------------------------------------
	local kv = if dash then 30 else B.DriveGain
	-- (held by a grab the legs can't drive the body as hard: the grip's pull wins, and drags it)
	local amax = if dash then 600 else B.DriveAccel * (0.5 + 0.5 * firm) * (input.restrain or 1)
	local aH = (vDes - flat(vPel)) * kv
	if not moving and grounded then
		-- standing still: settle the hips back over the feet
		aH += (flat((a + b) / 2) - comH) * B.CentreGain
	end
	if aH.Magnitude > amax then
		aH = aH.Unit * amax
	end
	if not dash then
		aH *= sf
	end
	setForce(c, c.liftLo, Vector3.new(c.mass * aH.X, massLo * ay, c.mass * aH.Z))
	setForce(c, c.liftUp, Vector3.new(0, c.massUp * ay, 0))

	-- upright ------------------------------------------------------------------------------
	c.wobble += dt
	local daze = math.clamp(1 - strength, 0, 1)
	local leanF = math.clamp(aH:Dot(fwd) * 0.1, -9, 9) + math.clamp(vDes:Dot(fwd) * 0.3, -5, 6) + B.CrouchLean * crouch
	local leanR = math.clamp(aH:Dot(right) * 0.08, -7, 7)
	local swayF = daze * 9 * math.sin(c.wobble * 1.7)
	local swayR = daze * 7 * math.sin(c.wobble * 1.13 + 1)
	local target = yawCf * CFrame.Angles(math.rad(-leanF + swayF), 0, math.rad(-leanR + swayR))
	local hold = firm * sf
	setAlign(c, c.alignLo, target, c.mass * g * info.standHeight * B.UprightTorque * hold, B.UprightSpeed)
	setAlign(c, c.alignUp, target * waistRot, c.massUp * g * chestHeight * B.ChestTorque * hold, B.UprightSpeed * 0.8)

	-- legs ---------------------------------------------------------------------------------
	if grounded then
		for side, f in feet do
			if free and free[side] then
				continue
			end
			local p = f.pos
			local sw = f.swing
			if sw then
				local s = math.clamp((now - sw.t0) / sw.dur, 0, 1)
				local e = smooth(s)
				local h = flat(sw.from):Lerp(flat(sw.land), e)
				local y = sw.from.Y + (sw.land.Y - sw.from.Y) * e + math.sin(math.pi * s) * (B.StepLift + 0.012 * speed)
				p = Vector3.new(h.X, y, h.Z)
			elseif not f.planted then
				continue
			end
			solveLeg(c, f, withinReach(c, f, p), pose)
		end
	end
	return 0.35 + 0.65 * sf
end

return Balance

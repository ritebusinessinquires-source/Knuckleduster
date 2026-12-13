--!strict
-- Grabs. The server decides who holds what and publishes it as two ObjectValues:
--   on the grabber:  KD_Holding = the held model
--   on the held one: KD_HeldBy  = the grabber's model
-- each carrying, for every hand that holds, <Hand>Part (the held part's name), <Hand>Point
-- (where on that part, in its own space) and <Hand>Anchor (where the holder's fist stays, in its
-- HumanoidRootPart's space: the hand holds firm where it caught, it doesn't follow you around).
--
-- The held part is attached to the hand. A joint only holds steady when both bodies are
-- simulated on the same machine (two machines each see the other a moment late, and it tears),
-- so for the whole grab the held body is simulated where the holder is: the server hands its
-- network ownership to the holder's client (HeldSim = that player's UserId) or keeps it here when
-- a bot holds. That machine drives the held body for its player from what the server publishes
-- (shared/Puppet.luau: its moves, its held fists, knocked down or not), and joins the held point
-- to the fist: a two-attachment AlignPosition (KD_GripJoint) that pulls the hold into the fist and
-- the fist back onto the hold, hard (Config.GripHoldForce) but never without limit, and closing a
-- gap no faster than Config.GripHoldSpeed. It moves with the hand, no gap, no lag; and when the
-- two bodies are jammed into each other it gives a little instead of throwing them apart (a rigid
-- joint does). The holding arm doesn't collide with the held body at all (the server's
-- KD_GripApart), and the joint only forms once the held body has had time to arrive on this
-- machine (Config.GripJoinDelay: a joint to a body another machine still simulates yanks).
--
-- The joint carries only what the held body won't do by itself. An assist at the hold moves the
-- held body toward where the holder's hand is going, capped: one hand drags you across the floor
-- and can pull you off balance but never lifts a body on its feet (limp, it raises a share of the
-- weight, Config.GripLimpLift); both hands lift it all. Sideways the assist pushes back on the
-- holder's chest as hard as it pulls (KD_GripCarry: with the joint tying the bodies together, a
-- one-sided pull would shove the pair along and the holder would slide off with it); up, it only
-- lifts, capped below what the two bodies weigh together, so they can't float off. A held body
-- that's down limp weighs little (Config.GripHeldWeight: KD_GripFloat forces hold up the rest), so
-- it's easy to lift and swing about. What's left over goes through the joint into the holder's
-- arm, which sags under a weight it can't hold. Lifted off
-- your feet or pulled over you lose your footing: down limp in their hands, and you can't get up
-- until they let go (the server sees to it). While you're held your legs can't drive you as hard
-- (Grip.Held: the grip wins a tug of war), and an arm someone holds has weak muscles (and the
-- server makes its hits weak). The holder moves a holding hand with the mouse (its button held).

local Workspace = game:GetService("Workspace")

local Body = require(script.Parent.Body)
local Config = require(script.Parent.Config)
local Types = require(script.Parent.Types)

type BodyInfo = Types.BodyInfo

local Grip = {}

Grip.Hands = { "Left", "Right" }
Grip.HoldingName = "KD_Holding"
Grip.HeldByName = "KD_HeldBy"

Grip.HoldName = "KD_GripHold"
Grip.SimName = "HeldSim" -- on a body simulated away from its own machine: the holder's UserId (0: the server has a player's body)

-- one holding hand, on the held body's simulator: the hold's attachment (with the assist under
-- it), and once the fist is simulated here too: the joint to the fist, the assist's other end on
-- the holder's chest (`carry`) and its separate lift
type Hold = {
	att: Attachment,
	align: AlignPosition,
	fist: Attachment?,
	joint: AlignPosition?,
	carry: Attachment?,
	lift: AlignPosition?,
}

export type State = {
	holds: { [string]: Hold }, -- held: one per holding hand, at the held point
	scanAt: number, -- next look for holds this machine didn't make (left from a previous simulator)
	float: { [BasePart]: VectorForce }, -- the held body made light (down limp in the holder's hands)
}

-- Does this machine simulate a body? (the client: its own, and limp bodies it holds that the
-- server handed it; the server: bots, and players' bodies it holds)
export type Sims = (Model) -> boolean

-- Caps every part's speed and spin (Config.GripMaxSpeed, Config.GripMaxSpin).
function Grip.Calm(model: Model)
	local cap, spin = Config.GripMaxSpeed, Config.GripMaxSpin
	for _, p in model:GetChildren() do
		if p:IsA("BasePart") and not p.Anchored then
			local v = p.AssemblyLinearVelocity
			if v.Magnitude > cap then
				p.AssemblyLinearVelocity = v.Unit * cap
			end
			local w = p.AssemblyAngularVelocity
			if w.Magnitude > spin then
				p.AssemblyAngularVelocity = w.Unit * spin
			end
		end
	end
end

function Grip.NewState(): State
	return { holds = {}, scanAt = 0, float = {} }
end

-- The whole body's mass (cached for a moment; accessories are massless).
local massCache: { [Model]: { mass: number, at: number } } = setmetatable({}, { __mode = "k" }) :: any

function Grip.Mass(model: Model): number
	local t = os.clock()
	local c = massCache[model]
	if c and t - c.at < 2 then
		return c.mass
	end
	local m = 0
	for _, d in model:GetDescendants() do
		if d:IsA("BasePart") and not d.Massless then
			m += d:GetMass()
		end
	end
	m = math.max(m, 1)
	massCache[model] = { mass = m, at = t }
	return m
end

-- A part's velocity at a point. Parts this machine simulates report it; a part whose position
-- arrives over the network is timed from frame to frame instead (smoothed a little).
local tracked: { [BasePart]: { pos: Vector3, t: number, v: Vector3 } } = setmetatable({}, { __mode = "k" }) :: any

local function velocityAt(part: BasePart, pos: Vector3, local_: boolean): Vector3
	if local_ then
		return part:GetVelocityAtPosition(pos)
	end
	local t = os.clock()
	local prev = tracked[part]
	if not prev or t - prev.t > 0.25 then
		tracked[part] = { pos = pos, t = t, v = part:GetVelocityAtPosition(pos) }
		return tracked[part].v
	end
	local dt = t - prev.t
	if dt > 1e-4 then
		local raw = (pos - prev.pos) / dt
		prev.v = prev.v:Lerp(raw, math.clamp(dt / 0.08, 0, 1))
		prev.pos = pos
		prev.t = t
	end
	return prev.v
end

-- How many hands a link says hold.
function Grip.Count(link: Instance?): number
	if not link then
		return 0
	end
	local n = 0
	for _, hand in Grip.Hands do
		if type(link:GetAttribute(hand .. "Part")) == "string" then
			n += 1
		end
	end
	return n
end

-- The model a link (KD_Holding / KD_HeldBy) points at, and how many hands hold.
function Grip.Link(model: Model, name: string): (Instance?, Model?, number)
	local link = model:FindFirstChild(name)
	if not (link and link:IsA("ObjectValue")) then
		return nil, nil, 0
	end
	local other = link.Value
	if not (other and other:IsA("Model") and other.Parent) then
		return link, nil, 0
	end
	return link, other, Grip.Count(link)
end

-- Held: how much of its drive the body keeps (Balance's `restrain`; 1 when nobody holds it),
-- and which of its arms ("Left"/"Right") a hand holds.
function Grip.Held(model: Model): (number, { [string]: boolean })
	local link, grabber, hands = Grip.Link(model, Grip.HeldByName)
	local arms: { [string]: boolean } = {}
	if not link or not grabber or hands == 0 then
		return 1, arms
	end
	for _, hand in Grip.Hands do
		local partName = link:GetAttribute(hand .. "Part")
		if type(partName) == "string" and string.find(partName, "Arm", 1, true) then
			arms[if string.sub(partName, 1, 4) == "Left" then "Left" else "Right"] = true
		end
	end
	return if hands >= 2 then Config.GripHeldDrive2 else Config.GripHeldDrive, arms
end

-- One hand's grip: the held part, the held point (world), the fist (the forearm) and the fist
-- point (world).
function Grip.HandPoints(link: Instance, held: Model, grabber: Model, hand: string): (BasePart?, Vector3, BasePart?, Vector3)
	local partName = link:GetAttribute(hand .. "Part")
	local point = link:GetAttribute(hand .. "Point")
	if type(partName) ~= "string" or typeof(point) ~= "Vector3" then
		return nil, Vector3.zero, nil, Vector3.zero
	end
	local part = held:FindFirstChild(partName)
	local fist = grabber:FindFirstChild(hand .. "LowerArm")
	if not (part and part:IsA("BasePart") and fist and fist:IsA("BasePart")) then
		return nil, Vector3.zero, nil, Vector3.zero
	end
	return part, part.CFrame * point, fist, (fist.CFrame * Body.FistOffset(fist)).Position
end

-- Limp: down and not getting up (a ragdoll, free to be moved about).
function Grip.Limp(model: Model): boolean
	local getUpT = model:GetAttribute("GetUpT")
	return model:GetAttribute("Downed") == true and not (type(getUpT) == "number" and getUpT > 0)
end

-- One hand's cap on the held body, per world axis (newtons in Roblox units): sideways a share of
-- GripPull (more with both hands); up nothing for one hand on a body on its feet (it can't pick
-- you up), a share of the weight for one hand on a limp body, GripLift x the weight for two.
-- `weight`: the share of its weight the body has (a light, floating held body: GripHeldWeight);
-- the lift never passes GripLift x what it weighs, so the bodies can't take off together.
function Grip.Limits(mass: number, hands: number, limp: boolean?, weight: number?): Vector3
	local share = 1 / math.max(1, hands)
	local g = Workspace.Gravity
	local flat = Config.GripPull * (if hands >= 2 then Config.GripTwoHands else 1) * share
	local up = if hands >= 2 then Config.GripLift * g * share elseif limp then Config.GripLimpLift * g else 0
	local w = weight or 1
	if w < 1 then
		up = math.min(up, Config.GripLift * math.max(0, w) * g * share)
	end
	return Vector3.new(flat, up, flat) * mass
end

-- Where a hold aims: the fist, or for a fist that arrives over the network (`remote`) the fist
-- a little ahead along its travel, where it will most likely be by now (Config.GripLead).
function Grip.Aim(a: Vector3, vA: Vector3, remote: boolean): Vector3
	if not remote then
		return a
	end
	local lead = vA * Config.GripLead
	if lead.Magnitude > 3 then
		lead = lead.Unit * 3 -- (a glitch in the network copy mustn't fling anyone)
	end
	return a + lead
end

local function dropHold(state: State, hand: string)
	local hold = state.holds[hand]
	if hold then
		hold.att:Destroy() -- (the assist, its lift and the joint are under it)
		if hold.fist then
			hold.fist:Destroy()
		end
		if hold.carry then
			hold.carry:Destroy()
		end
		state.holds[hand] = nil
	end
end

local function clearFloat(state: State)
	if next(state.float) then
		for _, vf in state.float do
			local att = vf.Parent
			if att then
				att:Destroy()
			end
		end
		table.clear(state.float)
	end
end

-- Makes the held body weigh Config.GripHeldWeight of what it does: an upward force on every part
-- (each limb is its own assembly) holding up the rest of its weight.
local function setFloat(model: Model, state: State)
	if not next(state.float) then
		for _, part in model:GetChildren() do
			if part:IsA("BasePart") and not part.Massless then
				local att = Instance.new("Attachment")
				att.Name = "KD_GripFloat"
				att.Parent = part
				local vf = Instance.new("VectorForce")
				vf.Name = "KD_GripFloat"
				vf.Attachment0 = att
				vf.ApplyAtCenterOfMass = true
				vf.RelativeTo = Enum.ActuatorRelativeTo.World
				vf.Force = Vector3.zero
				vf.Parent = att
				state.float[part] = vf
			end
		end
	end
	local lighten = math.clamp(1 - Config.GripHeldWeight, 0, 1) * Workspace.Gravity
	for part, vf in state.float do
		local f = Vector3.new(0, lighten * part:GetMass(), 0)
		if (vf.Force - f).Magnitude > 0.01 * f.Magnitude + 1e-3 then
			vf.Force = f
		end
	end
end

-- Removes every hold this state put on a body.
function Grip.Clear(state: State)
	for _, hand in Grip.Hands do
		dropHold(state, hand)
	end
	clearFloat(state)
end

local function newHold(part: BasePart): Hold
	local att = Instance.new("Attachment")
	att.Name = "KD_GripPoint"
	att.Parent = part
	local align = Instance.new("AlignPosition")
	align.Name = Grip.HoldName
	align.Mode = Enum.PositionAlignmentMode.OneAttachment
	align.Attachment0 = att
	align.ApplyAtCenterOfMass = false -- (at the hold: a grip on an arm tips the body by that arm)
	align.RigidityEnabled = false
	align.ForceLimitMode = Enum.ForceLimitMode.PerAxis
	align.ForceRelativeTo = Enum.ActuatorRelativeTo.World
	align.MaxAxesForce = Vector3.zero
	align.MaxVelocity = 30 -- (it carries; it never yanks)
	align.Responsiveness = math.clamp(Config.GripResponsiveness, 5, 200)
	align.Position = att.WorldPosition
	align.Parent = att
	return { att = att, align = align }
end

-- Holds on this body that this machine didn't make (another machine simulated it a moment ago,
-- and the copy it left behind hasn't been taken off yet) mustn't pull (or hold it up) too.
local function quietForeign(model: Model, state: State)
	local mine: { [Instance]: boolean } = {}
	for _, hold in state.holds do
		mine[hold.att] = true
	end
	for _, vf in state.float do
		local att = vf.Parent
		if att then
			mine[att] = true
		end
	end
	for _, part in model:GetChildren() do
		if part:IsA("BasePart") then
			for _, att in part:GetChildren() do
				if (att.Name == "KD_GripPoint" or att.Name == "KD_GripFloat") and not mine[att] then
					for _, c in att:GetChildren() do
						-- (its assist, lift and joint; or its float)
						if c:IsA("Constraint") and c.Enabled then
							c.Enabled = false
						end
					end
				end
			end
		end
	end
end

-- Joins the hold to the fist: an attachment at the fist's centre, and the joint between the two.
-- It closes whatever gap there is at Config.GripHoldSpeed at most (no snap), then holds them
-- together.
local function attach(hold: Hold, fist: BasePart, mass: number)
	local fa = Instance.new("Attachment")
	fa.Name = "KD_GripFist"
	fa.CFrame = Body.FistOffset(fist)
	fa.Parent = fist
	local joint = Instance.new("AlignPosition")
	joint.Name = "KD_GripJoint"
	joint.Mode = Enum.PositionAlignmentMode.TwoAttachment
	joint.Attachment0 = hold.att
	joint.Attachment1 = fa
	joint.ReactionForceEnabled = true -- (the fist feels what it holds: equal and opposite)
	joint.ApplyAtCenterOfMass = false
	joint.RigidityEnabled = false
	joint.ForceLimitMode = Enum.ForceLimitMode.Magnitude
	joint.MaxForce = math.max(0, Config.GripHoldForce) * mass
	joint.MaxVelocity = math.max(1, Config.GripHoldSpeed)
	joint.Responsiveness = 200
	joint.Parent = hold.att
	hold.fist = fa
	hold.joint = joint
end

local CARRY_BODY = { l1 = 1.1, l2 = 1.1 } :: any -- (only the arm's reach matters to HandTargets)

-- Every frame, on whichever machine simulates `model`: attach it to the fists that hold it.
-- `aims` (world, per hand): where the holder's hands are going (its machine knows, the mouse
-- included); without them, where Grip.HandTargets puts them.
-- `holderInAir`: the holder jumped (or leapt) and hasn't landed. Nothing holds the body up then
-- but the holder (no float, no lift): the two fly together under the same gravity, so a jump
-- carrying someone goes as high as one without (the jump gives the held body the holder's
-- upward speed: client/FighterController).
function Grip.Step(model: Model, state: State, sims: Sims, aims: { [string]: Vector3 }?, holderInAir: boolean?)
	local t = os.clock()
	local link, grabber, hands = Grip.Link(model, Grip.HeldByName)
	local mass = Grip.Mass(model)
	local limp = Grip.Limp(model)
	local together = grabber ~= nil and sims(grabber) -- (both bodies simulated here: they can be joined)
	local floating = together and limp and hands > 0 and not holderInAir -- (down limp in the holder's hands: light)
	local targets = aims
	if grabber and together and not targets then
		local root = grabber:FindFirstChild("HumanoidRootPart")
		local local_ = if root and root:IsA("BasePart") then Grip.HandTargets(grabber, root, CARRY_BODY) else nil
		if local_ and root and root:IsA("BasePart") then
			local world: { [string]: Vector3 } = {}
			for hand, point in local_ do
				world[hand] = root.CFrame * point
			end
			targets = world
		end
	end
	for _, hand in Grip.Hands do
		local part, p, fist, a
		if link and grabber and hands > 0 then
			part, p, fist, a = Grip.HandPoints(link, model, grabber, hand)
		end
		if not part or not fist then
			dropHold(state, hand)
			continue
		end
		local hold = state.holds[hand]
		if not hold or hold.att.Parent ~= part or (hold.fist and hold.fist.Parent ~= fist) then
			dropHold(state, hand)
			local fresh = newHold(part)
			fresh.att.WorldPosition = p
			state.holds[hand] = fresh
			hold = fresh
		end
		local h = hold :: Hold
		if together and not h.joint then
			attach(h, fist, mass)
		elseif not together and h.joint then
			-- (the fist went back to another machine: a joint across machines tears)
			h.joint:Destroy()
			h.joint = nil
			if h.fist then
				h.fist:Destroy()
				h.fist = nil
			end
		end
		local align = h.align
		align.Responsiveness = math.clamp(Config.GripResponsiveness, 5, 200)
		local caps = Grip.Limits(mass, hands, limp, if floating then Config.GripHeldWeight else 1)
		local goal = targets and targets[hand]
		local chest = if together and grabber then grabber:FindFirstChild("UpperTorso") else nil
		if together and chest and chest:IsA("BasePart") then
			-- sideways: from the hold to a point on the holder's chest where the hand is going, and
			-- back on the chest as hard (no one-sided push to shove the pair along)
			local carry = h.carry
			if not carry or carry.Parent ~= chest then
				if carry then
					carry:Destroy()
				end
				local fresh = Instance.new("Attachment")
				fresh.Name = "KD_GripCarry"
				fresh.Parent = chest
				h.carry = fresh
				carry = fresh
			end
			local at = goal or a
			;(carry :: Attachment).WorldPosition = at
			align.Mode = Enum.PositionAlignmentMode.TwoAttachment
			align.Attachment1 = carry
			align.ReactionForceEnabled = true
			align.MaxAxesForce = Vector3.new(caps.X, 0, caps.Z)
			-- up: a lift on its own (the holder's legs needn't carry what the arms raise)
			local lift = h.lift
			if not lift then
				local fresh = Instance.new("AlignPosition")
				fresh.Name = "KD_GripLift"
				fresh.Mode = Enum.PositionAlignmentMode.OneAttachment
				fresh.Attachment0 = h.att
				fresh.ApplyAtCenterOfMass = false
				fresh.RigidityEnabled = false
				fresh.ForceLimitMode = Enum.ForceLimitMode.PerAxis
				fresh.ForceRelativeTo = Enum.ActuatorRelativeTo.World
				fresh.MaxVelocity = 30
				fresh.Parent = h.att
				h.lift = fresh
				lift = fresh
			end
			local l = lift :: AlignPosition
			l.Responsiveness = align.Responsiveness
			l.MaxAxesForce = Vector3.new(0, if holderInAir then 0 else caps.Y, 0)
			l.Position = at
		else
			if h.carry then
				h.carry:Destroy()
				h.carry = nil
			end
			if h.lift then
				h.lift:Destroy()
				h.lift = nil
			end
			align.Mode = Enum.PositionAlignmentMode.OneAttachment
			align.Attachment1 = nil
			align.ReactionForceEnabled = false
			align.MaxAxesForce = caps
			align.Position = Grip.Aim(a, velocityAt(fist, a, together), not together)
		end
		local joint = h.joint
		if joint then
			joint.MaxForce = math.max(0, Config.GripHoldForce) * mass
			joint.MaxVelocity = math.max(1, Config.GripHoldSpeed)
		end
	end
	if floating then
		setFloat(model, state)
	else
		clearFloat(state)
	end
	-- two bodies joined by a grip and jammed into each other can wind up the solver and fling
	-- both: no part of either may go faster than a body ever does on its own
	if together and grabber and hands > 0 then
		Grip.Calm(model)
		Grip.Calm(grabber)
	end
	if t >= state.scanAt then
		state.scanAt = t + 0.2
		quietForeign(model, state)
	end
end

-- Where the holding hands reach (root space, for FighterPoser's hand targets): one hand stays
-- where it caught (its anchor: the arm holds firm, so moving away stretches the grip and it
-- pulls); with both, the arms draw what they hold in to the chest (that's how a body gets picked
-- up).
function Grip.HandTargets(model: Model, root: BasePart, body: BodyInfo): { [string]: Vector3 }?
	local hold, held, n = Grip.Link(model, Grip.HoldingName)
	if not hold or not held or n == 0 then
		return nil
	end
	local out: { [string]: Vector3 } = {}
	local reach = body.l1 + body.l2
	for _, hand in Grip.Hands do
		local part, p = Grip.HandPoints(hold, held, model, hand)
		if part then
			local anchor = hold:GetAttribute(hand .. "Anchor")
			if n >= 2 then
				local side = if hand == "Left" then -1 else 1
				out[hand] = Vector3.new(side * 0.35, 1.0, -reach * Config.GripCarryReach)
			elseif typeof(anchor) == "Vector3" then
				out[hand] = anchor
			else
				out[hand] = root.CFrame:PointToObjectSpace(p)
			end
		end
	end
	return out
end

-- The hand reaching out to grab (key held, nothing caught yet): straight ahead, a little low.
function Grip.ReachTarget(body: BodyInfo, hand: string): Vector3
	local side = if hand == "Left" then -1 else 1
	local s = body.shoulders[hand] or Vector3.new(side * 1.5, 1.7, 0)
	local reach = body.l1 + body.l2
	return s + Vector3.new(-side * 0.25, -reach * 0.2, -reach * 0.95)
end

return Grip

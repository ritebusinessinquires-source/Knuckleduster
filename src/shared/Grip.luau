--!strict
-- Grabs. The server decides who holds what and publishes it as two ObjectValues:
--   on the grabber:  KD_Holding = the held model
--   on the held one: KD_HeldBy  = the grabber's model
-- each carrying, for every hand that holds, <Hand>Part (the held part's name), <Hand>Point
-- (where on that part, in its own space) and <Hand>Anchor (where the holder's fist stays, in its
-- HumanoidRootPart's space: the hand holds firm where it caught, it doesn't follow you around).
--
-- The hold sticks to the fist. Whichever machine simulates the held body pins the held point to
-- the holding fist with an AlignPosition (solved inside the physics step: stiff and steady),
-- capped: one hand drags you across the floor and can pull you off balance but never lifts a
-- body on its feet (limp, it can raise the part it holds, Config.GripLimpLift); both hands lift.
-- Lifted off your feet or pulled over you lose your footing: down limp in their hands, yours to
-- move about, and you can't get up until they let go (the server sees to it).
--
-- Lag. Each body is simulated by one machine (its player's client, or the server for bots), so
-- the other side of a grip arrives over the network a moment late:
--   * a held body still on its feet stays its own player's (it keeps balancing and fighting
--     back), and its hold aims ahead of the holder's fist along the way the fist is travelling
--     (Config.GripLead), which covers most of the lag;
--   * a held body that's down and limp goes to the holder's machine (the server hands over its
--     network ownership and marks it HeldSim = the holder's UserId; 0 for the server): body and
--     fist are simulated together there and the hold stays on the hand with no lag at all.
-- The holder feels a share of the pull back on its chest (Config.GripReaction). While you're
-- held your legs can't drive you as hard (Grip.Held: the grip wins a tug of war), and an arm
-- someone holds has weak muscles (and the server makes its hits weak): it can't swing freely.
-- The holder moves a holding hand with the mouse (its button held), and the hold follows it.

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
Grip.SimName = "HeldSim" -- attribute on a held body a holder's client simulates: that player's UserId

type Hold = { att: Attachment, align: AlignPosition }

export type State = {
	holds: { [string]: Hold }, -- held: one per holding hand, at the held point
	back: VectorForce?, -- holding: on our chest
	scanAt: number, -- next look for holds this machine didn't make (left from a previous simulator)
}

-- Does this machine simulate a body? (the client: its own, and limp bodies it holds that the
-- server handed it; the server: bots, and players' bodies it holds)
export type Sims = (Model) -> boolean

function Grip.NewState(): State
	return { holds = {}, scanAt = 0 }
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
function Grip.Limits(mass: number, hands: number, limp: boolean?): Vector3
	local share = 1 / math.max(1, hands)
	local flat = Config.GripPull * (if hands >= 2 then Config.GripTwoHands else 1) * share
	local up = if hands >= 2 then Config.GripLift * Workspace.Gravity * share elseif limp then Config.GripLimpLift * Workspace.Gravity else 0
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

-- How hard the grip pulls (a world force, newtons in Roblox units): a spring from the held point
-- `p` to the fist `a` with some slack, damped on how they move apart, capped as Grip.Limits (one
-- hand can pull down, never up on a body on its feet). The hold itself is an AlignPosition; this
-- is what the holder feels back (x Config.GripReaction).
function Grip.Pull(p: Vector3, vP: Vector3, a: Vector3, vA: Vector3, mass: number, hands: number, limp: boolean?): Vector3
	local d = a - p
	local dist = d.Magnitude
	local acc = (vA - vP) * Config.GripDamping
	if dist > 1e-3 then
		acc += d.Unit * math.max(0, dist - Config.GripSlack) * Config.GripStiffness
	end
	local lim = Grip.Limits(1, hands, limp)
	local cap = lim.X
	local flat = Vector3.new(acc.X, 0, acc.Z)
	if flat.Magnitude > cap then
		flat = flat.Unit * cap
	end
	return Vector3.new(flat.X, math.clamp(acc.Y, -cap, lim.Y), flat.Z) * mass
end

local function dropHold(state: State, hand: string)
	local hold = state.holds[hand]
	if hold then
		hold.att:Destroy() -- (the AlignPosition is under it)
		state.holds[hand] = nil
	end
end

-- Removes every force this state put on a body.
function Grip.Clear(state: State)
	for _, hand in Grip.Hands do
		dropHold(state, hand)
	end
	local back = state.back
	if back then
		local att = back.Attachment0
		back:Destroy()
		if att then
			att:Destroy()
		end
		state.back = nil
	end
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
	align.MaxVelocity = 400
	align.Responsiveness = math.clamp(Config.GripResponsiveness, 5, 200)
	align.Position = att.WorldPosition
	align.Parent = att
	return { att = att, align = align }
end

-- Holds on this body that this machine didn't make (another machine simulated it a moment ago,
-- and the copy it left behind hasn't been taken off yet) mustn't pull too.
local function quietForeign(model: Model, state: State)
	local mine: { [Instance]: boolean } = {}
	for _, hold in state.holds do
		mine[hold.att] = true
	end
	for _, part in model:GetChildren() do
		if part:IsA("BasePart") then
			for _, att in part:GetChildren() do
				if att.Name == "KD_GripPoint" and not mine[att] then
					local align = att:FindFirstChild(Grip.HoldName)
					if align and align:IsA("AlignPosition") and align.Enabled then
						align.Enabled = false
					end
				end
			end
		end
	end
end

-- Every frame, on whichever machine simulates `model`: hold it to the fists that hold it, and
-- give it the pull back from what it holds.
function Grip.Step(model: Model, state: State, sims: Sims)
	local t = os.clock()
	-- held: the hold sticks to each fist that holds us
	local link, grabber, hands = Grip.Link(model, Grip.HeldByName)
	local mass = Grip.Mass(model)
	local limp = Grip.Limp(model)
	local remote = grabber ~= nil and not sims(grabber)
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
		if not hold or hold.att.Parent ~= part then
			dropHold(state, hand)
			local fresh = newHold(part)
			state.holds[hand] = fresh
			hold = fresh
		end
		local h = hold :: Hold
		h.att.WorldPosition = p
		h.align.Responsiveness = math.clamp(Config.GripResponsiveness, 5, 200)
		h.align.MaxAxesForce = Grip.Limits(mass, hands, limp)
		h.align.Position = Grip.Aim(a, velocityAt(fist, a, not remote), remote)
	end
	if t >= state.scanAt then
		state.scanAt = t + 0.2
		quietForeign(model, state)
	end

	-- holding: what we hold pulls back on our chest (a share of the pull, from our side)
	local hold, held, n = Grip.Link(model, Grip.HoldingName)
	local back = Vector3.zero
	if hold and held and n > 0 then
		local heldMass = Grip.Mass(held)
		local heldLimp = Grip.Limp(held)
		local heldLocal = sims(held)
		for _, hand in Grip.Hands do
			local part, p, fist, a = Grip.HandPoints(hold, held, model, hand)
			if part and fist then
				back -= Grip.Pull(p, velocityAt(part, p, heldLocal), a, velocityAt(fist, a, true), heldMass, n, heldLimp)
			end
		end
		back *= Config.GripReaction
	end
	local vf = state.back
	if back.Magnitude < 1e-3 then
		if vf then
			vf.Force = Vector3.zero
		end
		return
	end
	if not vf or not vf.Parent then
		local chest = model:FindFirstChild("UpperTorso")
		if not (chest and chest:IsA("BasePart")) then
			return
		end
		local att = Instance.new("Attachment")
		att.Name = "KD_GripBack"
		att.Parent = chest
		local force = Instance.new("VectorForce")
		force.Name = "KD_GripBack"
		force.RelativeTo = Enum.ActuatorRelativeTo.World
		force.ApplyAtCenterOfMass = true
		force.Attachment0 = att
		force.Parent = att
		state.back = force
		vf = force
	end
	(vf :: VectorForce).Force = back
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

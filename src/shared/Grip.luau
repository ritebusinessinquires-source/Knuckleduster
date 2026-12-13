--!strict
-- Grabs are springs, not joints. Each fighter's body is simulated by its own player's client (or
-- by the server, for bots), and a joint between two bodies simulated on two machines tears:
-- each side sees the other a moment late. So nobody takes the held body over. Each simulator
-- pulls only its own body: the held fighter's toward the fists that hold it, and the grabber's
-- (a little) back toward what it holds.
--
-- The server decides who holds what and publishes it as two ObjectValues:
--   on the grabber:  KD_Holding = the held model
--   on the held one: KD_HeldBy  = the grabber's model
-- each carrying, for every hand that holds, <Hand>Part (the held part's name), <Hand>Point
-- (where on that part, in its own space) and <Hand>Anchor (where the holder's fist stays, in its
-- HumanoidRootPart's space: the hand holds firm where it caught, it doesn't follow you around).
--
-- The pull is capped. A one-handed grip drags you across the floor (or down), never up: it
-- can't pick you up standing (limp, it can raise the part it holds, Config.GripLimpLift). Drag
-- hard enough and you're pulled off balance, and fall over like any other fall. Only a grip with
-- both hands lifts, and lifted off your feet you lose your footing: down limp in their hands,
-- yours to move about, and you can't get up until they let go (the server sees to it). The
-- holder moves a holding hand with the mouse (its button held), and the hold follows it. While you're held your legs
-- can't drive you as hard (Grip.Held: the grip wins a tug of war), and an arm someone holds has
-- weak muscles (and the server makes its hits weak): it can't swing freely.

local Workspace = game:GetService("Workspace")

local Body = require(script.Parent.Body)
local Config = require(script.Parent.Config)
local Types = require(script.Parent.Types)

type BodyInfo = Types.BodyInfo

local Grip = {}

Grip.Hands = { "Left", "Right" }
Grip.HoldingName = "KD_Holding"
Grip.HeldByName = "KD_HeldBy"

type Pull = { att: Attachment, force: VectorForce }

export type State = {
	pulls: { [string]: Pull }, -- held: one per holding hand, at the held point
	back: VectorForce?, -- holding: on our chest
}

function Grip.NewState(): State
	return { pulls = {} }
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

-- The pull on the held body from one of `hands` holding hands (a world force, newtons in
-- Roblox units): a spring from the held point `p` to the fist `a` with some slack, damped on
-- how they move apart, capped. One hand never lifts a body on its feet (`limp`: it can raise
-- the part it holds, a share of the weight); two share a bigger cap and can.
function Grip.Pull(p: Vector3, vP: Vector3, a: Vector3, vA: Vector3, mass: number, hands: number, limp: boolean?): Vector3
	local d = a - p
	local dist = d.Magnitude
	local acc = (vA - vP) * Config.GripDamping
	if dist > 1e-3 then
		acc += d.Unit * math.max(0, dist - Config.GripSlack) * Config.GripStiffness
	end
	local share = 1 / math.max(1, hands)
	local cap = Config.GripPull * (if hands >= 2 then Config.GripTwoHands else 1) * share
	local flat = Vector3.new(acc.X, 0, acc.Z)
	if flat.Magnitude > cap then
		flat = flat.Unit * cap
	end
	local up = if hands >= 2 then Config.GripLift * Workspace.Gravity * share elseif limp then Config.GripLimpLift * Workspace.Gravity else 0
	return Vector3.new(flat.X, math.clamp(acc.Y, -cap, up), flat.Z) * mass
end

local function dropPull(state: State, hand: string)
	local pull = state.pulls[hand]
	if pull then
		pull.att:Destroy() -- (the force is under it)
		state.pulls[hand] = nil
	end
end

-- Removes every force this state put on a body.
function Grip.Clear(state: State)
	for _, hand in Grip.Hands do
		dropPull(state, hand)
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

-- Every frame, on whichever machine simulates `model`: set the grip forces on it.
function Grip.Step(model: Model, state: State)
	-- held: pulled toward the fists that hold us
	local link, grabber, hands = Grip.Link(model, Grip.HeldByName)
	local mass = Grip.Mass(model)
	-- (down: limp, unless it is getting up)
	local getUpT = model:GetAttribute("GetUpT")
	local limp = model:GetAttribute("Downed") == true and not (type(getUpT) == "number" and getUpT > 0)
	for _, hand in Grip.Hands do
		local part, p, fist, a
		if link and grabber and hands > 0 then
			part, p, fist, a = Grip.HandPoints(link, model, grabber, hand)
		end
		if not part or not fist then
			dropPull(state, hand)
			continue
		end
		local pull = state.pulls[hand]
		if not pull or pull.att.Parent ~= part then
			dropPull(state, hand)
			local att = Instance.new("Attachment")
			att.Name = "KD_GripPoint"
			att.Parent = part
			local force = Instance.new("VectorForce")
			force.Name = "KD_GripPull"
			force.RelativeTo = Enum.ActuatorRelativeTo.World
			force.ApplyAtCenterOfMass = false
			force.Attachment0 = att
			force.Force = Vector3.zero
			force.Parent = att
			local fresh: Pull = { att = att, force = force }
			state.pulls[hand] = fresh
			pull = fresh
		end
		local pl = pull :: Pull
		pl.att.WorldPosition = p
		pl.force.Force = Grip.Pull(p, velocityAt(part, p, true), a, velocityAt(fist, a, false), mass, hands, limp)
	end

	-- holding: what we hold pulls back on our chest (a share of the same pull, from our side)
	local hold, held, n = Grip.Link(model, Grip.HoldingName)
	local back = Vector3.zero
	if hold and held and n > 0 then
		local heldMass = Grip.Mass(held)
		local heldUpT = held:GetAttribute("GetUpT")
		local heldLimp = held:GetAttribute("Downed") == true and not (type(heldUpT) == "number" and heldUpT > 0)
		for _, hand in Grip.Hands do
			local part, p, fist, a = Grip.HandPoints(hold, held, model, hand)
			if part and fist then
				back -= Grip.Pull(p, velocityAt(part, p, false), a, velocityAt(fist, a, true), heldMass, n, heldLimp)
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

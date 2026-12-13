--!strict
-- Drives a fighter's body on a machine that isn't its own: the holder's client simulating the
-- body it holds (the hold is a joint, and a joint only holds steady when both bodies are
-- simulated on one machine: shared/Grip.luau). Everything comes from what the server publishes
-- on the model: the style, the move it's playing (KD_Move / KD_MoveT), its held fists
-- (KD_AimLeft / KD_AimRight), knocked down or getting up (Downed / GetUpT), consciousness and
-- injuries. Its walking input never arrives here: held, it stands its ground, balancing (with
-- the weaker drive a held body has, Grip.Held), punching and kicking as its player does, a moment
-- late. Limp, it's a ragdoll in the holder's hands.

local HttpService = game:GetService("HttpService")
local Workspace = game:GetService("Workspace")

local Balance = require(script.Parent.Balance)
local Config = require(script.Parent.Config)
local Cosmetics = require(script.Parent.Cosmetics)
local FighterPoser = require(script.Parent.FighterPoser)
local Grip = require(script.Parent.Grip)
local Injury = require(script.Parent.Injury)
local MoveCodec = require(script.Parent.MoveCodec)
local MoveRunner = require(script.Parent.MoveRunner)
local Ragdoll = require(script.Parent.Ragdoll)
local Rig = require(script.Parent.Rig)
local Styles = require(script.Parent.Styles)
local Types = require(script.Parent.Types)

type Move = Types.Move

export type Puppet = {
	model: Model,
	root: BasePart,
	driver: Rig.Driver,
	state: FighterPoser.State,
	bal: Balance.Controller?,
	yaw: number,
	moveKey: string?,
	move: Move?,
}

local Puppet = {}

local LIMP_INPUT: Balance.Input = { mode = "limp", move = Vector3.zero, yaw = 0, strength = 1 }

local function styleOf(model: Model): Types.Style
	local id = model:GetAttribute("Style")
	return (type(id) == "string" and Styles.ById[id]) or Styles.ById[Styles.Default]
end

-- The move a KD_Move key names: "p:<preset id>", "t:<taunt id>" or "j:<encoded move>".
function Puppet.DecodeMove(key: string): Move?
	local kind, rest = string.sub(key, 1, 2), string.sub(key, 3)
	if kind == "p:" then
		return Styles.FindMove(rest)
	elseif kind == "t:" then
		return Cosmetics.Taunts[rest]
	elseif kind == "j:" then
		local ok, move = pcall(function()
			return MoveCodec.Decode(HttpService:JSONDecode(rest))
		end)
		if ok and type(move) == "table" then
			return move :: Move
		end
	end
	return nil
end

-- A puppet for a fighter whose rig is here, else nil (try again next frame).
function Puppet.new(model: Model): Puppet?
	local root = model:FindFirstChild("HumanoidRootPart")
	if not (root and root:IsA("BasePart")) then
		return nil
	end
	local driver = Rig.TryDriver(model, true)
	if not driver then
		return nil
	end
	local look = root.CFrame.LookVector
	return {
		model = model,
		root = root,
		driver = driver,
		state = FighterPoser.NewState(styleOf(model), driver.info),
		bal = Balance.new(model, driver.info),
		yaw = math.deg(math.atan2(-look.X, -look.Z)),
		moveKey = nil,
		move = nil,
	}
end

function Puppet.Step(p: Puppet, dt: number)
	local model = p.model
	local d = p.driver
	local state = p.state
	Rig.Unpower(d.humanoid)
	if not p.bal then
		p.bal = Balance.new(model, d.info)
	end
	local b = p.bal
	local serverNow = Workspace:GetServerTimeNow()
	local change = FighterPoser.SyncDown(state, model, serverNow)
	if change == "limp" then
		Ragdoll.Engage(model, true) -- (slack muscles, no balance forces: a ragdoll in our hands)
	elseif change == "released" then
		Ragdoll.Release(model, true)
		d:Reset()
	end
	if state.limp then
		if b then
			Balance.Step(b, dt, LIMP_INPUT, {})
		end
		return
	end
	state.style = styleOf(model)
	local v = p.root.AssemblyLinearVelocity
	state.speed = Vector3.new(v.X, 0, v.Z).Magnitude
	-- the move it's playing (the server's word, a moment late)
	local key = model:GetAttribute("KD_Move")
	local t0 = model:GetAttribute("KD_MoveT")
	state.move = nil
	if type(key) == "string" and type(t0) == "number" and t0 > 0 then
		if key ~= p.moveKey then
			p.moveKey = key
			p.move = Puppet.DecodeMove(key)
		end
		local move = p.move
		local at = serverNow - t0
		if move and at >= 0 and at <= MoveRunner.Duration(move) then
			state.move = move
			state.moveTime = at
		end
	end
	-- its held fists
	local hands: { [string]: Vector3 }? = nil
	for _, hand in Grip.Hands do
		local aim = model:GetAttribute(`KD_Aim{hand}`)
		if typeof(aim) == "Vector3" then
			hands = hands or {}
			;(hands :: any)[hand] = aim
		end
	end
	state.hands = hands
	state.handSwing = nil
	local pose, strength = FighterPoser.Compute(state, dt)
	local consciousness = model:GetAttribute("Consciousness")
	local awake = Balance.Strength(if type(consciousness) == "number" then consciousness else Config.MaxConsciousness)
	local restrain, heldArms = Grip.Held(model)
	for _, side in Grip.Hands do
		d:SetArmTone(side, if heldArms[side] then Config.GripArmTone else 1)
	end
	local injury = Injury.Read(model)
	for _, limb in Injury.Limbs do
		d:SetLimbTone(limb, Injury.Tone(injury, limb))
	end
	local balanced = 1
	if b and not state.getUp then
		-- it faces wherever it's turned (its player's turning never reaches us): the balance keeps
		-- it upright without fighting the holder over which way it faces
		local look = b.lower.CFrame.LookVector
		if Vector3.new(look.X, 0, look.Z).Magnitude > 0.3 then
			p.yaw = math.deg(math.atan2(-look.X, -look.Z)) - state.hipYaw
		end
	end
	if b then
		balanced = Balance.Step(b, dt, {
			mode = if state.getUp then "getup" else "stand",
			restrain = restrain * Injury.Drive(injury),
			move = Vector3.zero,
			yaw = p.yaw + state.hipYaw,
			strength = if state.getUp then 1 else awake,
			getUp = state.getUp,
			getUpFace = state.getUpFace,
			getUpDrop = state.getUpDrop,
			getUpPitch = state.getUpPitch,
			freeLegs = state.moveLegs,
		}, pose)
		if state.getUp then
			p.yaw = b.getUpYaw
		end
	end
	d:SetStrength(if state.getUp then FighterPoser.GetUpStrength(state.getUp) else strength * state.style.stats.jointStrength * awake * balanced)
	d:SetPose(pose)
end

return Puppet

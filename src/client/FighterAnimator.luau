--!strict
-- Every other fighter (other players, bots, dummies) is an active ragdoll simulated elsewhere:
-- its limbs' positions arrive over the network from whoever drives its muscles. The one piece
-- that doesn't replicate is the pelvis (welded to the HumanoidRootPart through the Root joint,
-- whose Transform is the walk bob and the get-up), so this sets it from replicated state:
-- Style, Guarding, Downed / GetUpT, root velocity, held-hand aims and the current move.

local CollectionService = game:GetService("CollectionService")
local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Cosmetics = require(Shared.Cosmetics)
local FighterPoser = require(Shared.FighterPoser)
local MoveCodec = require(Shared.MoveCodec)
local MoveRunner = require(Shared.MoveRunner)
local Ragdoll = require(Shared.Ragdoll)
local Rig = require(Shared.Rig)
local Styles = require(Shared.Styles)
local Types = require(Shared.Types)

type Move = Types.Move

local FighterAnimator = {}

local player = Players.LocalPlayer

type Entry = { driver: Rig.Driver, state: FighterPoser.State, nextMaintain: number }
local entries: { [Model]: Entry } = {}
local moveCache: { [string]: Move | false } = {}

local function decodeMove(key: string): Move?
	local cached = moveCache[key]
	if cached ~= nil then
		return cached or nil
	end
	local move: Move? = nil
	local kind, rest = string.match(key, "^(%a):(.*)$")
	if kind == "p" and rest then
		move = Styles.FindMove(rest)
	elseif kind == "t" and rest then
		move = Cosmetics.Taunts[rest]
	elseif kind == "j" and rest then
		local ok, data = pcall(HttpService.JSONDecode, HttpService, rest)
		if ok then
			move = MoveCodec.Decode(data)
		end
	end
	moveCache[key] = move or false
	return move
end

local function styleFor(model: Model): Types.Style
	return Styles.ById[(model:GetAttribute("Style") or Styles.Default) :: string] or Styles.ById[Styles.Default]
end

local function step(dt: number)
	local mine = player.Character
	local serverNow = Workspace:GetServerTimeNow()
	local t = os.clock()
	for model in entries do
		if not model.Parent then
			entries[model] = nil
		end
	end
	for _, inst in CollectionService:GetTagged("KD_Fighter") do
		if inst == mine or not inst:IsA("Model") or not inst.Parent then
			continue
		end
		local model = inst :: Model
		local e = entries[model]
		if not e then
			local driver = Rig.TryDriver(model)
			if not driver then
				continue
			end
			e = { driver = driver, state = FighterPoser.NewState(styleFor(model), driver.info), nextMaintain = 0 }
			entries[model] = e
		end
		local entry = e :: Entry
		if t >= entry.nextMaintain then
			entry.nextMaintain = t + 1
			entry.driver:Maintain()
		end
		local root = model:FindFirstChild("HumanoidRootPart")
		if not root or not root:IsA("BasePart") then
			continue
		end
		local state = entry.state
		local change = FighterPoser.SyncDown(state, model, serverNow)
		if change == "limp" then
			Ragdoll.Engage(model, false) -- (the server's switch replicates too; this is just sooner)
		elseif change == "released" then
			Ragdoll.Release(model, nil, false)
			entry.driver:Seed(if state.getUp then FighterPoser.LyingRoot(state.body, state.getUpFace) else nil)
		end
		if state.limp then
			continue -- limp: the whole body comes from the physics owner
		end
		state.style = styleFor(model)
		state.guarding = model:GetAttribute("Guarding") == true
		local v = root.AssemblyLinearVelocity
		state.speed = Vector3.new(v.X, 0, v.Z).Magnitude
		state.move = nil
		local key = model:GetAttribute("KD_Move")
		local startedAt = model:GetAttribute("KD_MoveT")
		if type(key) == "string" and type(startedAt) == "number" and startedAt > 0 then
			local move = decodeMove(key)
			local mt = serverNow - startedAt
			if move and mt >= 0 and mt <= MoveRunner.Duration(move) then
				state.move = move
				state.moveTime = mt
			end
		end
		local aimL = model:GetAttribute("KD_AimLeft")
		local aimR = model:GetAttribute("KD_AimRight")
		if typeof(aimL) == "Vector3" or typeof(aimR) == "Vector3" then
			local hands = {}
			if typeof(aimL) == "Vector3" then
				hands.Left = aimL
			end
			if typeof(aimR) == "Vector3" then
				hands.Right = aimR
			end
			state.hands = hands
		else
			state.hands = nil
		end
		local pose, strength, _, body = FighterPoser.Compute(state, dt)
		entry.driver:SetStrength(if state.getUp then 2 else math.max(0.5, strength * state.style.stats.jointStrength))
		entry.driver:SetPose(pose, body)
	end
	-- keep the decode cache small
	local n = 0
	for _ in moveCache do
		n += 1
	end
	if n > 200 then
		table.clear(moveCache)
	end
end

function FighterAnimator.Start()
	RunService.PreSimulation:Connect(step)
end

return FighterAnimator

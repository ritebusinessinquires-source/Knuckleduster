--!strict
-- The sounds a fighter's body makes, read off the fighters themselves.
--
-- Every machine watches the KD_Fighter models around it and plays their footsteps (by stride,
-- while they move on the ground), their landings, their jumps and moves (another fighter's:
-- this machine's own fighter plays those as its keys are pressed, in FighterController), a
-- hand catching hold, getting up, being knocked out or killed and respawning. Hits, slams and
-- breaks are told by the server (the Effect remote, in the HUD).

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Body = require(Shared.Body)
local Puppet = require(Shared.Puppet)

local Sfx = require(script.Parent.Sfx)

local FighterSounds = {}

local player = Players.LocalPlayer

local HEAR = 90 -- studs: footsteps and swings further away than this aren't worth a voice
local STRIDE = 3.4 -- studs between footsteps for a fighter of normal height
local LAND_SPEED = 22 -- studs/s falling at touchdown for a thud
local JUMP_SPEED = 18 -- studs/s upward from the ground counts as a jump

type Watch = {
	model: Model,
	root: BasePart?,
	grounded: boolean,
	fallSpeed: number, -- the fastest it was falling since it left the ground
	walked: number, -- studs since the last footstep
	foot: number, -- 1 or 2, which footstep sound plays next
	lastPos: Vector3?,
	conns: { RBXScriptConnection },
}

local watches: { [Model]: Watch } = {}
local ray = RaycastParams.new()
ray.FilterType = Enum.RaycastFilterType.Exclude

local function mine(m: Model): boolean
	return m == player.Character
end

local function rootOf(w: Watch): BasePart?
	local r = w.root
	if r and r.Parent then
		return r
	end
	local found = w.model:FindFirstChild("HumanoidRootPart")
	if found and found:IsA("BasePart") then
		w.root = found
		return found
	end
	return nil
end

local function near(pos: Vector3): boolean
	local cam = Workspace.CurrentCamera
	return cam ~= nil and (cam.CFrame.Position - pos).Magnitude < HEAR
end

local function watch(m: Model)
	if watches[m] or not m:IsA("Model") then
		return
	end
	local w: Watch = {
		model = m,
		root = nil,
		grounded = true,
		fallSpeed = 0,
		walked = 0,
		foot = 1,
		lastPos = nil,
		conns = {},
	}
	watches[m] = w
	local function at(): Vector3?
		local r = rootOf(w)
		return r and r.Position
	end
	-- a fighter appearing on the map (a fresh spawn, not one already standing when we joined)
	if Workspace.DistributedGameTime > 5 then
		task.defer(function()
			local p = at()
			if p and near(p) then
				Sfx.At("Respawn", p, { volume = 0.7 })
			end
		end)
	end
	table.insert(
		w.conns,
		m:GetAttributeChangedSignal("KD_MoveT"):Connect(function()
			if mine(m) then
				return -- (our own swings play as the keys are pressed)
			end
			local t0 = m:GetAttribute("KD_MoveT")
			local key = m:GetAttribute("KD_Move")
			local p = at()
			if type(t0) ~= "number" or t0 == 0 or type(key) ~= "string" or not p or not near(p) then
				return
			end
			local move = Puppet.DecodeMove(key)
			if not move then
				return
			end
			local name = "SwingLight"
			if (move.low or 0) > 0.5 and (move.lunge or 0) > 0 then
				name = "Slide"
			elseif move.hand == "Kick" or (move.power or 1) > 1.1 or (move.lunge or 0) > 10 or (move.hop or 0) > 0 then
				name = "SwingHeavy"
			end
			Sfx.At(name, p, { volume = 0.8, vary = 0.06 })
		end)
	)
	table.insert(
		w.conns,
		m:GetAttributeChangedSignal("Grabbed"):Connect(function()
			local p = at()
			if m:GetAttribute("Grabbed") and p and near(p) and not mine(m) then
				Sfx.At("Grab", p, { volume = 0.6, vary = 0.05 })
			end
		end)
	)
	table.insert(
		w.conns,
		m:GetAttributeChangedSignal("GetUpT"):Connect(function()
			local t = m:GetAttribute("GetUpT")
			local p = at()
			if type(t) == "number" and t > 0 and p and near(p) then
				Sfx.At("GetUp", p, { volume = 0.7, vary = 0.05 })
			end
		end)
	)
	table.insert(
		w.conns,
		m:GetAttributeChangedSignal("Out"):Connect(function()
			-- out cold ("KO") or dead ("Dead": also when a knocked-out body is beaten to death)
			local out = m:GetAttribute("Out")
			local p = at()
			if out and p and near(p) then
				local name = if out == "Dead" then "Kill" else "KnockOut"
				if mine(m) then
					Sfx.Play(name) -- (ours, heard flat over the out screen)
				else
					Sfx.At(name, p, { volume = 0.9 })
				end
			end
		end)
	)
end

local function unwatch(m: Model)
	local w = watches[m]
	if not w then
		return
	end
	watches[m] = nil
	for _, c in w.conns do
		c:Disconnect()
	end
end

local function step(dt: number)
	for m, w in watches do
		if not m.Parent then
			unwatch(m)
			continue
		end
		local r = rootOf(w)
		if not r then
			continue
		end
		local pos = r.Position
		if not near(pos) then
			w.lastPos = pos
			w.grounded = true
			w.fallSpeed = 0
			continue
		end
		local down = m:GetAttribute("Downed") == true or m:GetAttribute("Out") ~= nil
		ray.FilterDescendantsInstances = { m }
		local reach = Body.RootHeightOf(m) + 0.8
		local hit = Workspace:Raycast(pos, Vector3.new(0, -reach, 0), ray)
		local grounded = hit ~= nil
		local vel = r.AssemblyLinearVelocity
		if not grounded then
			w.fallSpeed = math.max(w.fallSpeed, -vel.Y)
			if w.grounded and vel.Y > JUMP_SPEED and not down and not mine(m) then
				Sfx.At("Jump", pos, { volume = 0.6, vary = 0.05 })
			end
		elseif not w.grounded then
			-- touching down: a thud for a hard landing on the feet (a body falling over is the
			-- server's Fall effect)
			if w.fallSpeed > LAND_SPEED and not down then
				local loud = math.clamp(0.5 + (w.fallSpeed - LAND_SPEED) / 40, 0.5, 1.3)
				Sfx.At("Land", hit.Position, { volume = loud, vary = 0.06 })
			end
			w.fallSpeed = 0
			w.walked = 0
		end
		w.grounded = grounded
		-- footsteps by distance walked on the ground
		local last = w.lastPos
		w.lastPos = pos
		if grounded and not down and last then
			local flat = Vector3.new(pos.X - last.X, 0, pos.Z - last.Z).Magnitude
			if flat < 4 then -- (not a teleport or a respawn)
				w.walked += flat
			end
			local stride = STRIDE * Body.ScaleOf(m)
			local speed = flat / math.max(dt, 1 / 240)
			if w.walked >= stride and speed > 3 then
				w.walked = 0
				w.foot = 3 - w.foot
				local loud = math.clamp(0.25 + speed / 40, 0.3, 0.75)
				if mine(m) then
					loud *= 0.8
				end
				Sfx.At(if w.foot == 1 then "Step1" else "Step2", hit.Position, { volume = loud, vary = 0.1 })
			end
		else
			w.walked = math.min(w.walked, STRIDE * 0.5)
		end
	end
end

function FighterSounds.Start()
	ray.IgnoreWater = true
	for _, m in CollectionService:GetTagged("KD_Fighter") do
		if m:IsA("Model") then
			watch(m)
		end
	end
	CollectionService:GetInstanceAddedSignal("KD_Fighter"):Connect(function(m)
		if m:IsA("Model") then
			watch(m)
		end
	end)
	CollectionService:GetInstanceRemovedSignal("KD_Fighter"):Connect(function(m)
		if m:IsA("Model") then
			unwatch(m)
		end
	end)
	RunService.Heartbeat:Connect(step)
end

return FighterSounds

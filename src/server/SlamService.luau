--!strict
-- Slams: a body flung into a wall or a solid item gets hurt, and props get broken.
--
-- Walls (anything solid in the world that isn't a fighter or a prop: walls, railings, the bar
-- counter, a water tank): the server watches every fighter's body. When it was flying at
-- Config.SlamMinSpeed or more and, within a quarter of a second, lost most of that speed against
-- a surface that faces sideways or down, it takes damage for how fast it went into that surface
-- (shared/Impact.SlamDamage). A launched body slammed down onto the floor (held through a jump
-- and dropped, a ragdoll coming down from a throw or a launch) is hurt by how fast it came down
-- (shared/Impact.FloorSlamDamage), with the same dust and debris (a body its holder jumped with and
-- still holds lands with them: only speed beyond theirs counts). Only a body that was launched
-- counts (down, held, or hit in the last second), so walking or running into a wall never hurts
-- (only something going Config.SlamAnySpeed does). The damage is credited to whoever holds the
-- body (they swung it into the wall) or whoever last hit it.
--
-- Props (server/PropService): any part of a fighter's body running into a prop fast enough
-- (fists, feet, a body thrown into it) takes off the prop's health, a whole body harder than a
-- fist (shared/Impact.PropDamage). A launched body running into a prop takes a share of a wall
-- slam (Config.PropSlamScale): the prop gives way.
--
-- Everything is measured on the server from the bodies' replicated motion, so nobody can avoid
-- a slam by not reporting it.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Body = require(Shared.Body)
local Config = require(Shared.Config)
local Impact = require(Shared.Impact)
local Remotes = require(Shared.Remotes)

local CombatService = require(script.Parent.CombatService)
local PropService = require(script.Parent.PropService)

local SlamService = {}

local WINDOW = 0.25 -- s of motion looked back over for the speed a body hit with
local REACH = 3.5 -- studs from the body's middle to the surface it stopped against
local LAUNCHED = 1 -- s after a hit a body still counts as launched
local PROP_COOLDOWN = 0.35 -- s between one fighter's hits on the same prop
local RAY_PARTS = { "UpperTorso", "Head", "LowerTorso" }
local BODY_KINDS = { Head = true, Torso = true }

type Track = { v: { Vector3 }, t: { number }, cool: number, floorCool: number, props: { [Model]: number } }
local tracks: { [Model]: Track } = {}

-- the world only (no bodies), and not the props (they have their own check)
local rayParams = RaycastParams.new()
rayParams.CollisionGroup = Body.ProbeGroup
rayParams.FilterType = Enum.RaycastFilterType.Exclude
rayParams.FilterDescendantsInstances = { PropService.Folder }
rayParams.IgnoreWater = true

-- (something solid you can see, next to an invisible wall: the railing in front of one)
local nearParams = OverlapParams.new()
nearParams.CollisionGroup = Body.ProbeGroup
nearParams.FilterType = Enum.RaycastFilterType.Exclude
nearParams.FilterDescendantsInstances = { PropService.Folder }

-- Is this a surface a body visibly slams into? Invisible walls only count right behind
-- something you can see (the courtyard's railing, the top of the bar's walls).
local function visibleWall(r: RaycastResult): boolean
	if r.Instance.Transparency < 1 then
		return true
	end
	for _, p in Workspace:GetPartBoundsInRadius(r.Position, 1.5, nearParams) do
		if p.Transparency < 1 and p.CanCollide then
			return true
		end
	end
	return false
end

local propParams = OverlapParams.new()
propParams.FilterType = Enum.RaycastFilterType.Include
propParams.FilterDescendantsInstances = { PropService.Folder }

-- (t: os.clock(), CombatService's clock)
local function launched(f: CombatService.Fighter, t: number): boolean
	return f.downed or f.grabbedBy ~= nil or t - f.lastHit < LAUNCHED
end

-- The fastest moment in the window (a body flying for at least two samples), or nil.
local function peak(tr: Track): Vector3?
	local best, at = 0, 0
	for i, v in tr.v do
		local s = v.Magnitude
		if s > best then
			best, at = s, i
		end
	end
	if best < Config.SlamMinSpeed or at < 2 or tr.v[at - 1].Magnitude < Config.SlamMinSpeed * 0.7 then
		return nil
	end
	return tr.v[at]
end

local EffectRemote: RemoteEvent

-- The fastest the body came down in the window (studs/s, downward), or 0.
local function fastestDown(tr: Track): number
	local best = 0
	for _, v in tr.v do
		best = math.max(best, -v.Y)
	end
	return best
end

-- A launched body slammed down onto the floor: hurt by how fast it came down, dust and debris.
local function floorSlam(f: CombatService.Fighter, tr: Track, t: number, v: Vector3)
	local down = fastestDown(tr)
	-- carried up by its holder's own jump and still held, it comes down with them: only how much
	-- faster than its holder it was driven into the floor counts
	local by = f.grabbedBy
	if by and f.jumpAt > f.lastHit and t - f.jumpAt < 4 then
		local theirs = tracks[by.model]
		down -= if theirs then fastestDown(theirs) else 0
	end
	if down < Config.FloorSlamMinSpeed * 0.8 or t < tr.floorCool or v.Y + down < down * 0.6 then
		return
	end
	for _, name in RAY_PARTS do
		local p = f.model:FindFirstChild(name)
		if p and p:IsA("BasePart") then
			local r = Workspace:Raycast(p.Position, Vector3.new(0, -REACH, 0), rayParams)
			if r and r.Normal.Y >= 0.6 then
				tr.floorCool = t + 0.6
				local damage = Impact.FloorSlamDamage(down)
				if damage > 0 and t - f.fallHurtAt > 0.5 then
					-- (the fall it was is paid for here: its height won't count again)
					f.peakY = f.root.Position.Y
					CombatService.WorldDamage(f, damage, "Floor Slam", r.Position, name, "Slam")
				else
					EffectRemote:FireAllClients("Slam", r.Position, down * 0.5, nil)
				end
				return
			end
		end
	end
end

local function wallSlam(f: CombatService.Fighter, tr: Track, t: number)
	local v = f.root.AssemblyLinearVelocity
	table.insert(tr.v, v)
	table.insert(tr.t, t)
	while #tr.t > 0 and t - tr.t[1] > WINDOW do
		table.remove(tr.t, 1)
		table.remove(tr.v, 1)
	end
	if t < tr.cool then
		return
	end
	local flung = launched(f, t)
	if flung and t >= tr.floorCool then
		floorSlam(f, tr, t, v)
	end
	local fast = peak(tr)
	if not fast or not (flung or fast.Magnitude >= Config.SlamAnySpeed) then
		return
	end
	local dir = fast.Unit
	-- what it ran into: the nearest wall ahead of its chest, head or hips
	local hit: RaycastResult? = nil
	local from: string? = nil
	for _, name in RAY_PARTS do
		local p = f.model:FindFirstChild(name)
		if p and p:IsA("BasePart") then
			local r = Workspace:Raycast(p.Position, dir * REACH, rayParams)
			if r and r.Normal.Y < 0.6 and (not hit or r.Distance < hit.Distance) and visibleWall(r) then
				hit, from = r, name
			end
		end
	end
	if not hit then
		return
	end
	local into = -hit.Normal
	local speed = fast:Dot(into) -- how fast it went into the surface...
	local lost = (fast - v):Dot(into) -- ...and how much of that it lost there (stopped, or bounced)
	if speed < Config.SlamMinSpeed or lost < speed * 0.6 then
		return
	end
	tr.cool = t + Config.SlamCooldown
	table.clear(tr.v)
	table.clear(tr.t)
	CombatService.WorldDamage(f, Impact.SlamDamage(speed), "Wall Slam", hit.Position, from, "Slam")
end

-- The point of `s` nearest `p`'s centre (where the two meet, near enough).
local function nearestPoint(s: BasePart, p: BasePart): Vector3
	local lp = s.CFrame:PointToObjectSpace(p.Position)
	local h = s.Size / 2
	return s.CFrame:PointToWorldSpace(Vector3.new(math.clamp(lp.X, -h.X, h.X), math.clamp(lp.Y, -h.Y, h.Y), math.clamp(lp.Z, -h.Z, h.Z)))
end

local function propHits(f: CombatService.Fighter, tr: Track, t: number)
	local min = Config.PropMinSpeed
	local hitThisFrame: { [Model]: boolean } = {}
	for _, name in Impact.Parts do
		local s = f.model:FindFirstChild(name)
		if not (s and s:IsA("BasePart")) then
			continue
		end
		if s.AssemblyLinearVelocity.Magnitude + s.AssemblyAngularVelocity.Magnitude * s.Size.Magnitude * 0.5 < min then
			continue
		end
		for _, p in Workspace:GetPartBoundsInBox(s.CFrame, s.Size + Vector3.new(0.5, 0.5, 0.5), propParams) do
			local prop = PropService.Of(p)
			if not prop or hitThisFrame[prop] or t < (tr.props[prop] or 0) then
				continue
			end
			local point = nearestPoint(s, p)
			local rel = s:GetVelocityAtPosition(point) - p:GetVelocityAtPosition(point)
			local speed = rel.Magnitude
			local toward = p.Position - point
			if speed < min or (toward.Magnitude > 0.05 and rel:Dot(toward) <= 0) then
				continue
			end
			hitThisFrame[prop] = true
			tr.props[prop] = t + PROP_COOLDOWN
			local kind = Impact.Kind(name)
			local body = kind ~= nil and BODY_KINDS[kind] == true
			local flung = launched(f, t)
			PropService.Damage(prop, Impact.PropDamage(speed, body or flung), point)
			if flung and t >= tr.cool then
				local damage = Impact.SlamDamage(speed) * Config.PropSlamScale
				if damage > 0 then
					tr.cool = t + Config.SlamCooldown
					CombatService.WorldDamage(f, damage, `{prop.Name} Slam`, point, name, "Slam")
				end
			end
		end
	end
	for prop, expiry in tr.props do
		if t >= expiry or not prop.Parent then
			tr.props[prop] = nil
		end
	end
end

local function step()
	local t = os.clock()
	for model in tracks do
		if not CombatService.Get(model) then
			tracks[model] = nil
		end
	end
	for model, f in CombatService.All() do
		if not model.Parent or f.respawning then
			continue
		end
		local tr = tracks[model]
		if not tr then
			tr = { v = {}, t = {}, cool = 0, floorCool = 0, props = {} }
			tracks[model] = tr
		end
		propHits(f, tr, t)
		wallSlam(f, tr, t)
	end
end

function SlamService.Start()
	EffectRemote = Remotes.Event("Effect")
	RunService.Heartbeat:Connect(step)
end

return SlamService

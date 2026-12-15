--!strict
-- Slams: a body flung into a wall or a solid item gets hurt, and props get broken.
--
-- Walls (anything solid in the world that isn't a fighter or a prop: walls, railings, a desk,
-- the furnace, a water tank's legs): the server watches every fighter's body. When it was flying at
-- Config.SlamMinSpeed or more and, within a quarter of a second, lost most of that speed against
-- a surface that faces sideways or down, it takes damage for its mass and how fast it went into
-- that surface (shared/Impact.SlamDamage: mass and speed, like any hit). A launched body slammed
-- down onto the floor (held through a jump and dropped, swung down by the arms, a ragdoll coming
-- down from a throw or a launch) is hurt the same way by how fast it came down
-- (shared/Impact.FloorSlamDamage), with the same dust and debris: the fastest its torso came down
-- (whichever part of it). In a slam, whichever of the two bodies ends up on top is cushioned by
-- the other (CombatService.Cushioned), and the one underneath is slammed with the weight of both:
-- the floor stops the body on top through it. That holds whoever did the slamming: a slammer who
-- flips and lands under the body they carried takes the slam. Only a body that was launched counts (down, held, or hit in the last
-- second), so walking or running into a wall never hurts (only something going
-- Config.SlamAnySpeed does). The damage is credited to whoever holds the body (they swung it into
-- the wall) or whoever last hit it.
--
-- Props (server/PropService): any part of a fighter's body running into a prop fast enough
-- (fists, feet, a body thrown into it) takes off the prop's health: the fighter's mass at that
-- speed (shared/Impact.PropDamage). A launched body running into a prop is hurt by the two masses
-- together (shared/HitMath.Together): the prop gives way, the lighter it is the more.
--
-- Glass (server/WindowService): whatever goes into a pane takes a hit's damage off it
-- (shared/HitMath.Damage: the weight behind it at its speed into the glass). A launched body
-- (flying, held or down) counts from Config.WindowMinSpeed, with its holder's weight behind it
-- too (SlamService.Behind: run someone into the glass and it smashes); a fighter's fists and feet
-- count when they're swung (an attack, or a mouse-held fist) at Config.WindowStrikeSpeed, unless
-- another body is in the way (a punch on someone standing at the window hits them; their
-- knockback may take them through). Walking or running into it yourself never breaks it. Enough
-- damage and the pane smashes ahead of whatever hit it, which goes on through (into the Office's
-- long drop), else it cracks and a body slams into it like a wall. Every hit's knockback is looked
-- along the moment it is dealt (CombatService.OnKnockback), so a body knocked into a pane goes
-- through even if it was standing right against it.
--
-- Everything is measured on the server from the bodies' replicated motion, so nobody can avoid
-- a slam by not reporting it.

local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Body = require(Shared.Body)
local Config = require(Shared.Config)
local HitMath = require(Shared.HitMath)
local Impact = require(Shared.Impact)
local Remotes = require(Shared.Remotes)

local CombatService = require(script.Parent.CombatService)
local PropService = require(script.Parent.PropService)
local WindowService = require(script.Parent.WindowService)

local SlamService = {}

local WINDOW = 0.25 -- s of motion looked back over for the speed a body hit with
local REACH = 3.5 -- studs from the body's middle to the surface it stopped against
local LAUNCHED = 1 -- s after a hit a body still counts as launched
local PROP_COOLDOWN = 0.35 -- s between one fighter's hits on the same prop
local GLASS_LEAD = 0.08 -- s: a part this close to a pane at its speed is hitting it (the server sees bodies a moment late)
local GLASS_COOLDOWN = 0.35 -- s between one body's hits on the same pane
local ARM_SIDE = { LeftUpperArm = "Left", LeftLowerArm = "Left", RightUpperArm = "Right", RightLowerArm = "Right" }
local RAY_PARTS = { "UpperTorso", "Head", "LowerTorso" }
-- (the torso, not the head: a head whips down fast when a body merely tips over)
local DOWN_PARTS = { "HumanoidRootPart", "LowerTorso", "UpperTorso" }

type Track = {
	v: { Vector3 }, -- the root's velocity, each frame of the window
	down: { number }, -- how fast the torso came down (its fastest part), each frame
	t: { number },
	cool: number,
	floorCool: number,
	props: { [Model]: number },
	panes: { [BasePart]: number }, -- no more hits on that pane from this body until then
}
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
-- something you can see (the gym's walls, the tutorial ring's ropes).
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

-- The weight behind a body going into the glass: its own, and its holder's (they drive it).
function SlamService.Behind(f: any): number
	local m = HitMath.Mass(f.model)
	local by = f.grabbedBy
	if by and typeof(by.model) == "Instance" then
		m += HitMath.Mass(by.model)
	end
	return m
end

-- The damage a pane takes from `f`'s body (or what it swings) going into it at `speed`.
local function glassDamage(f: CombatService.Fighter, speed: number): number
	return HitMath.Damage(SlamService.Behind(f), speed)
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

-- How fast the body's torso is coming down right now (its fastest part; studs/s, downward).
local function downNow(f: CombatService.Fighter): number
	local best = 0
	for _, name in DOWN_PARTS do
		local p = f.model:FindFirstChild(name)
		if p and p:IsA("BasePart") then
			best = math.max(best, -p.AssemblyLinearVelocity.Y)
		end
	end
	return best
end

-- The fastest the body came down in the window (studs/s, downward), or 0.
local function fastestDown(tr: Track): number
	local best = 0
	for _, d in tr.down do
		best = math.max(best, d)
	end
	return best
end

-- The body in a slam with `f` coming down on top of it (it was coming down fast too), if any.
local function comingDownOn(f: CombatService.Fighter, t: number): CombatService.Fighter?
	local other = CombatService.SlamPartner(f, t)
	local otr = other and tracks[other.model]
	if other and otr and fastestDown(otr) >= Config.FloorSlamMinSpeed * 0.8 and CombatService.BodyUnder(other) == f then
		return other
	end
	return nil
end

-- A body slammed down onto the floor (launched, or landed on by the body it was in a slam with):
-- hurt by its mass, and the mass of whoever came down on top of it, and how fast it came down;
-- dust and debris.
local function floorSlam(f: CombatService.Fighter, tr: Track, t: number, now: number, flung: boolean)
	local down = fastestDown(tr)
	-- (stopped: it lost most of that speed against the floor)
	if down < Config.FloorSlamMinSpeed * 0.8 or t < tr.floorCool or now > down * 0.4 then
		return
	end
	local onTop = comingDownOn(f, t)
	if not (flung or onTop) then
		return
	end
	if CombatService.Cushioned(f, t) then
		return -- (it came down on the body it was in a slam with: that took the blow)
	end
	for _, name in RAY_PARTS do
		local p = f.model:FindFirstChild(name)
		if p and p:IsA("BasePart") then
			local r = Workspace:Raycast(p.Position, Vector3.new(0, -REACH, 0), rayParams)
			if r and r.Normal.Y >= 0.6 then
				tr.floorCool = t + 0.6
				local mass = HitMath.Mass(f.model) + (if onTop then HitMath.Mass(onTop.model) else 0)
				local damage = Impact.FloorSlamDamage(mass, down)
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
	local now = downNow(f)
	table.insert(tr.v, v)
	table.insert(tr.down, now)
	table.insert(tr.t, t)
	while #tr.t > 0 and t - tr.t[1] > WINDOW do
		table.remove(tr.t, 1)
		table.remove(tr.v, 1)
		table.remove(tr.down, 1)
	end
	if t < tr.cool then
		return
	end
	local flung = launched(f, t)
	if t >= tr.floorCool then
		floorSlam(f, tr, t, now, flung)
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
	table.clear(tr.down)
	table.clear(tr.t)
	local damage = Impact.SlamDamage(HitMath.Mass(f.model), speed)
	local glass = WindowService.Is(hit.Instance)
	if glass and WindowService.Hit(hit.Instance :: BasePart, glassDamage(f, speed), hit.Position, fast) then
		-- it smashed the pane but bounced off it first on its own machine (lag): on it goes
		CombatService.Fling(f, fast * 0.8)
		return
	end
	CombatService.WorldDamage(f, damage, if glass then "Window Slam" else "Wall Slam", hit.Position, from, "Slam")
end

-- A pane of glass in the way of a body going `v`, a moment ahead (WindowService.Ahead): smashed
-- now if the body would smash it, so it never bounces off on its own machine.
local function smashAhead(f: CombatService.Fighter, v: Vector3)
	if v.Magnitude < Config.WindowMinSpeed then
		return
	end
	local chest = f.model:FindFirstChild("UpperTorso")
	local from = if chest and chest:IsA("BasePart") then chest.Position else f.root.Position
	local pane, into, at = WindowService.Ahead(from, v, rayParams)
	if pane and into >= Config.WindowMinSpeed then
		local damage = glassDamage(f, into)
		if damage >= WindowService.Left(pane) then
			WindowService.Hit(pane, damage, at, v)
		end
	end
end

-- Flying bodies (a held one is carried, not falling: glassHits sees it at the glass).
local function windowsAhead(f: CombatService.Fighter, t: number)
	if f.grabbedBy then
		return
	end
	local v = f.root.AssemblyLinearVelocity
	-- (or flung by anything, faster than anyone runs: running at the glass never breaks it)
	if launched(f, t) or v.Magnitude >= Config.SlamMinSpeed then
		smashAhead(f, v)
	end
end

-- Is this part being swung at something (an attack playing, or the mouse-held fist on its arm)?
local function swung(f: CombatService.Fighter, name: string): boolean
	if f.current then
		return true
	end
	local side = ARM_SIDE[name]
	return side ~= nil and f.holds[side] ~= nil and not (f.grab and f.grab.hands[side])
end

-- (another fighter's body in the way of a fist: it lands on them, not the glass)
local bodyRay = RaycastParams.new()
bodyRay.FilterType = Enum.RaycastFilterType.Include
local function bodyBetween(f: CombatService.Fighter, from: Vector3, toward: Vector3): boolean
	local others: { Instance } = {}
	for _, m in CollectionService:GetTagged("KD_Fighter") do
		if m ~= f.model then
			table.insert(others, m)
		end
	end
	if #others == 0 or toward.Magnitude < 0.05 then
		return false
	end
	bodyRay.FilterDescendantsInstances = others
	return Workspace:Raycast(from, toward, bodyRay) ~= nil
end

-- The corner of `s` furthest into the glass (`n`: the pane's face, toward the part).
local function leadingCorner(s: BasePart, n: Vector3): Vector3
	local cf, h = s.CFrame, s.Size / 2
	local x = if cf.RightVector:Dot(n) > 0 then -h.X else h.X
	local y = if cf.UpVector:Dot(n) > 0 then -h.Y else h.Y
	local z = if cf.LookVector:Dot(n) < 0 then -h.Z else h.Z -- (LookVector is -Z)
	return cf:PointToWorldSpace(Vector3.new(x, y, z))
end

-- Body parts going into a pane: a launched body's (any part, held ones pushed by their holder)
-- and the fists and feet a fighter swings. Caught a moment before they touch it (they're
-- simulated on a player's machine, where they'd stop against the glass first).
local function glassHits(f: CombatService.Fighter, tr: Track, t: number)
	local flung = launched(f, t)
	local min = if flung then Config.WindowMinSpeed else Config.WindowStrikeSpeed
	local best: { [BasePart]: { into: number, at: Vector3, v: Vector3 } } = {}
	for _, name in Impact.Parts do
		local strike = not flung and swung(f, name)
		if not (flung or strike) then
			continue
		end
		local s = f.model:FindFirstChild(name)
		if not (s and s:IsA("BasePart")) then
			continue
		end
		local fastest = s.AssemblyLinearVelocity.Magnitude + s.AssemblyAngularVelocity.Magnitude * s.Size.Magnitude * 0.5
		if fastest < min then
			continue
		end
		local pad = math.min(3, 0.3 + fastest * GLASS_LEAD)
		for _, pane in WindowService.Near(s.CFrame, s.Size + Vector3.new(pad, pad, pad) * 2) do
			if t < (tr.panes[pane] or 0) then
				continue
			end
			local n = pane.CFrame.LookVector
			if (s.Position - pane.Position):Dot(n) < 0 then
				n = -n
			end
			local corner = leadingCorner(s, n)
			local v = s:GetVelocityAtPosition(corner)
			local into = -v:Dot(n)
			local b = best[pane]
			if into < min or (b and into <= b.into) then
				continue
			end
			local gap = (corner - pane.Position):Dot(n) - pane.Size.Z / 2
			if strike and gap > 0.2 and bodyBetween(f, corner, -n * gap) then
				continue
			end
			best[pane] = { into = into, at = corner - n * math.max(0, gap), v = v }
		end
	end
	for pane, b in best do
		tr.panes[pane] = t + GLASS_COOLDOWN
		WindowService.Hit(pane, glassDamage(f, b.into), b.at, b.v)
	end
	for pane, expiry in tr.panes do
		if t >= expiry or not pane.Parent then
			tr.panes[pane] = nil
		end
	end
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
	local mass: number? = nil -- (the fighter's, worked out at its first prop hit)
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
			local m = mass or HitMath.Mass(f.model)
			mass = m
			local flung = launched(f, t)
			-- (the fighter's weight behind the part that hit it, as against another fighter)
			PropService.Damage(prop, Impact.PropDamage(m, speed), point)
			if flung and t >= tr.cool then
				-- the body takes the two masses together: a light prop gives, a heavy one barely does
				local damage = Impact.SlamDamage(HitMath.Together(m, HitMath.Mass(prop)), speed)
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
			tr = { v = {}, down = {}, t = {}, cool = 0, floorCool = 0, props = {}, panes = {} }
			tracks[model] = tr
		end
		propHits(f, tr, t)
		glassHits(f, tr, t)
		windowsAhead(f, t)
		wallSlam(f, tr, t)
	end
end

function SlamService.Start()
	EffectRemote = Remotes.Event("Effect")
	RunService.Heartbeat:Connect(step)
	-- a hit's knockback, looked along before the body is shoved: a body standing against a pane
	-- and knocked into it goes through
	CombatService.OnKnockback(function(f, velocity)
		smashAhead(f, velocity)
	end)
end

return SlamService

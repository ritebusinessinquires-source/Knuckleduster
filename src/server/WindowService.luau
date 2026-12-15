--!strict
-- Windows: panes of glass a body can be thrown through (the Office's outer wall, with the long
-- drop behind it, and its meeting room). MapBuilder builds each pane as one anchored part tagged
-- KD_Window (attribute KD_Map: its map).
--
-- Whatever goes into a pane takes a hit's damage off it (server/SlamService works it out: the
-- weight behind it and its speed into the glass, shared/HitMath.Damage): a flying, held or downed
-- body, or a fist or a foot swung into it. Once a pane has taken Config.WindowHealth it smashes
-- and whatever hit it goes on through; until then it cracks where it was hit, and a body slams into
-- it as into a wall.
--
-- The server looks ahead of every flying body (Config.WindowLookahead seconds along the curve it
-- is falling on, WindowService.Ahead), and of every hit's knockback the moment it is dealt, and
-- smashes a pane the body is about to go through before it gets there: the body is simulated on
-- a player's machine, and if the pane were still there when it arrived it would bounce off before
-- the server heard of it. Fists, feet and held bodies are caught a moment before they touch the
-- glass (WindowService.Near). If a body bounced anyway (lag), SlamService smashes the pane from
-- the slam and sends the body on through (WindowService.Hit, then CombatService.Fling).
--
-- A smashed pane comes back after Config.WindowRespawn seconds, once nobody is in the gap, and
-- every pane on a map is mended at the start of a round (WindowService.Reset).

local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Body = require(Shared.Body)
local Config = require(Shared.Config)
local Remotes = require(Shared.Remotes)

local WindowService = {}

WindowService.Tag = "KD_Window"

type Pane = {
	part: BasePart,
	map: string,
	transparency: number,
	taken: number, -- damage taken (it smashes at Config.WindowHealth)
	brokenAt: number?,
	cracks: { BasePart },
}
local panes: { [BasePart]: Pane } = {}

-- (the panes still standing: what the look-ahead ray can hit)
local ahead = RaycastParams.new()
ahead.CollisionGroup = Body.ProbeGroup
ahead.FilterType = Enum.RaycastFilterType.Include
ahead.FilterDescendantsInstances = {}
-- (the same panes, for a box round a moving part)
local near = OverlapParams.new()
near.CollisionGroup = Body.ProbeGroup
near.FilterType = Enum.RaycastFilterType.Include
near.FilterDescendantsInstances = {}
local liveDirty = true

local function refreshLive()
	if not liveDirty then
		return
	end
	liveDirty = false
	local live: { Instance } = {}
	for part, pane in panes do
		if not pane.brokenAt then
			table.insert(live, part)
		end
	end
	ahead.FilterDescendantsInstances = live
	near.FilterDescendantsInstances = live
end

local EffectRemote: RemoteEvent? = nil
local function effect(...: any)
	if not EffectRemote then
		EffectRemote = Remotes.Event("Effect")
	end
	(EffectRemote :: RemoteEvent):FireAllClients(...)
end

local function register(part: Instance)
	if not part:IsA("BasePart") or panes[part] then
		return
	end
	local map = part:GetAttribute("KD_Map")
	panes[part] = { part = part, map = if type(map) == "string" then map else "", transparency = part.Transparency, taken = 0, cracks = {} }
	liveDirty = true
end

-- Is this part a pane that's still standing?
function WindowService.Is(inst: Instance): boolean
	local pane = panes[inst :: any]
	return pane ~= nil and pane.brokenAt == nil
end

local function clearCracks(pane: Pane)
	for _, c in pane.cracks do
		c:Destroy()
	end
	table.clear(pane.cracks)
end

-- Cracks running out from where it was hit: a few jagged white lines through the glass.
local crackRng = Random.new()
local function crack(pane: Pane, at: Vector3)
	if #pane.cracks > 40 then
		return
	end
	local p = pane.part
	local h = p.Size / 2
	local lp = p.CFrame:PointToObjectSpace(at)
	-- (the pane's thin side is Z: the lines lie in its X-Y face, through the glass)
	local origin = Vector3.new(math.clamp(lp.X, -h.X + 0.3, h.X - 0.3), math.clamp(lp.Y, -h.Y + 0.3, h.Y - 0.3), 0)
	for _ = 1, 7 do
		local a = crackRng:NextNumber(0, math.pi * 2)
		local pos = origin
		for _ = 1, 3 do
			a += crackRng:NextNumber(-0.5, 0.5)
			local len = crackRng:NextNumber(0.8, 2.2)
			local dir = Vector3.new(math.cos(a), math.sin(a), 0)
			local finish = pos + dir * len
			if math.abs(finish.X) > h.X or math.abs(finish.Y) > h.Y then
				break
			end
			local line = Instance.new("Part")
			line.Name = "Crack"
			line.Anchored = true
			line.CanCollide = false
			line.CanQuery = false
			line.CanTouch = false
			line.CastShadow = false
			line.Material = Enum.Material.SmoothPlastic
			line.Color = Color3.fromRGB(235, 245, 250)
			line.Transparency = 0.15
			line.Size = Vector3.new(0.07, len, p.Size.Z + 0.04)
			line.CFrame = p.CFrame * CFrame.new((pos + finish) / 2) * CFrame.Angles(0, 0, a - math.pi / 2)
			line.Parent = p
			table.insert(pane.cracks, line)
			pos = finish
		end
	end
end

local function smash(pane: Pane, at: Vector3, velocity: Vector3)
	local p = pane.part
	pane.brokenAt = os.clock()
	clearCracks(pane)
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.Transparency = 1
	liveDirty = true
	-- (the clients throw the shards: HUD's "Shatter" effect)
	effect("Shatter", at, velocity, p.Color, p.CFrame, p.Size)
end

local function mend(pane: Pane)
	local p = pane.part
	pane.brokenAt = nil
	pane.taken = 0
	clearCracks(pane)
	p.CanCollide = true
	p.CanQuery = true
	p.Transparency = pane.transparency
	liveDirty = true
end

-- `damage` (a body's slam into the pane, shared/Impact.SlamDamage) off the pane at `at`, the body
-- going `velocity`. Returns whether it smashed (the body goes through).
function WindowService.Hit(part: BasePart, damage: number, at: Vector3, velocity: Vector3): boolean
	local pane = panes[part]
	if not pane or pane.brokenAt or damage <= 0 then
		return false
	end
	pane.taken += damage
	if pane.taken >= Config.WindowHealth then
		smash(pane, at, velocity)
		return true
	end
	crack(pane, at)
	effect("Crack", at, damage, nil)
	return false
end

-- How much a pane can still take before it smashes.
function WindowService.Left(part: BasePart): number
	local pane = panes[part]
	return if pane and not pane.brokenAt then math.max(0, Config.WindowHealth - pane.taken) else 0
end

local STEPS = 3

-- The pane standing in the way of a body at `from` flying at `velocity`, within the look-ahead
-- (along the curve it falls on), with the speed the body will go into it and where. `blocker`:
-- what else it could hit first (the floor, a wall: then it never gets to the pane).
function WindowService.Ahead(from: Vector3, velocity: Vector3, blocker: RaycastParams): (BasePart?, number, Vector3)
	if next(panes) == nil then
		return nil, 0, from
	end
	refreshLive()
	local g = Vector3.new(0, -Workspace.Gravity, 0)
	local dt = Config.WindowLookahead / STEPS
	local pos = from
	for i = 1, STEPS do
		local t = i * dt
		local nextPos = from + velocity * t + g * (0.5 * t * t)
		-- (a little further on the last step: the body's own size)
		local seg = nextPos - pos
		if i == STEPS and seg.Magnitude > 0.01 then
			seg += seg.Unit * 1.5
		end
		local r = Workspace:Raycast(pos, seg, ahead)
		if r then
			-- something else in the way first (the floor, a wall)?
			local other = Workspace:Raycast(pos, r.Position - pos, blocker)
			if other and other.Instance ~= r.Instance and other.Distance < r.Distance - 0.2 then
				return nil, 0, from
			end
			local v = velocity + g * t
			return r.Instance :: BasePart, v:Dot(-r.Normal), r.Position
		end
		local blocked = Workspace:Raycast(pos, seg, blocker)
		if blocked then
			return nil, 0, from
		end
		pos = nextPos
	end
	return nil, 0, from
end

-- The panes still standing that reach into a box (a moving part's, padded by how far it goes
-- in a moment): what it may be about to hit.
function WindowService.Near(cf: CFrame, size: Vector3): { BasePart }
	local out: { BasePart } = {}
	if next(panes) == nil then
		return out
	end
	refreshLive()
	for _, p in Workspace:GetPartBoundsInBox(cf, size, near) do
		local pane = panes[p]
		if pane and not pane.brokenAt then
			table.insert(out, p)
		end
	end
	return out
end

-- Every pane on a map whole again (the start of a round).
function WindowService.Reset(map: string)
	for _, pane in panes do
		if pane.map == map and (pane.brokenAt or pane.taken > 0) then
			mend(pane)
		end
	end
end

-- Is anybody in the gap where a pane would come back? (It waits for them to move.)
local gapParams = OverlapParams.new()
gapParams.FilterType = Enum.RaycastFilterType.Include

local function inGap(pane: Pane): boolean
	gapParams.FilterDescendantsInstances = CollectionService:GetTagged("KD_Fighter")
	local p = pane.part
	return #Workspace:GetPartBoundsInBox(p.CFrame, p.Size + Vector3.new(0.5, 0.5, 2), gapParams) > 0
end

function WindowService.Start()
	for _, part in CollectionService:GetTagged(WindowService.Tag) do
		register(part)
	end
	CollectionService:GetInstanceAddedSignal(WindowService.Tag):Connect(register)
	task.spawn(function()
		while true do
			task.wait(1)
			local t = os.clock()
			for part, pane in panes do
				if not part.Parent then
					panes[part] = nil
					liveDirty = true
				elseif pane.brokenAt and t - pane.brokenAt >= Config.WindowRespawn and not inGap(pane) then
					mend(pane)
				end
			end
		end
	end)
end

return WindowService

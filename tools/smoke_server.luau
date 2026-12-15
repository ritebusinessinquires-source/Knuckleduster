-- Headless server smoke test (run by tools/smoke_test.py through Open Cloud Luau execution).
-- A place's own scripts don't run in a Luau execution session, so this repeats
-- server/Main.server.luau's boot step by step and prints OK / FAIL with a traceback for each:
-- a server that can't start (no one can spawn) shows up here before it is published.
local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local Server = ServerScriptService:WaitForChild("Server")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local failures = 0

local function step(name: string, fn: () -> ())
	local ok, err = xpcall(fn, function(e)
		return tostring(e) .. "\n" .. debug.traceback()
	end)
	if not ok then
		failures += 1
	end
	print(if ok then `OK   {name}` else `FAIL {name}: {err}`)
end

local M: { [string]: any } = {}
local Body, Config
step("Remotes", function()
	require(Shared.Remotes)
end)
step("Body and Config", function()
	Body = require(Shared.Body)
	Config = require(Shared.Config)
end)
for _, n in { "MapBuilder", "ProfileService", "MoveService", "CombatService", "CharacterService", "ShopService", "BotService", "RoundService", "AdminService", "PropService", "WindowService", "SlamService", "HazardService" } do
	step(`require {n}`, function()
		M[n] = require(Server[n])
	end)
end
step("ProfileService API", function()
	for _, k in { "Get", "OnLoaded", "OnChanged", "Update", "Save", "AddRewards", "Start" } do
		assert(type(M.ProfileService[k]) == "function", `ProfileService.{k} is missing`)
	end
end)
step("MapBuilder.Build", function()
	M.MapBuilder.Build()
end)
step("Body.LoadSkins", function()
	if Config.SkinnedBodies then
		Body.LoadSkins()
	end
end)
for _, n in { "AdminService", "MoveService", "CombatService", "PropService", "WindowService", "SlamService", "HazardService", "ShopService", "RoundService", "CharacterService" } do
	step(`{n}.Start`, function()
		M[n].Start()
	end)
end
step("BotService.Start", function()
	local spots = table.clone(M.MapBuilder.DummySpots)
	for _, s in M.MapBuilder.AdminDummySpots do
		table.insert(spots, s)
	end
	for _, s in M.MapBuilder.TutorialDummySpots do
		table.insert(spots, s)
	end
	M.BotService.Start(spots, M.MapBuilder.BotSpot)
end)
step("ProfileService.Start", function()
	M.ProfileService.Start()
end)
task.wait(3)
step("fighters spawned", function()
	local n = #CollectionService:GetTagged("KD_Fighter")
	print(`  {n} fighters (bots and dummies)`)
	assert(n > 0, "no bot or dummy spawned")
end)
step("every map: spawns on the floor and in the clear, props not stuck in anything", function()
	local fighters = CollectionService:GetTagged("KD_Fighter")
	local down = RaycastParams.new()
	down.FilterType = Enum.RaycastFilterType.Exclude
	down.FilterDescendantsInstances = fighters
	local box = OverlapParams.new()
	box.FilterType = Enum.RaycastFilterType.Exclude
	box.FilterDescendantsInstances = fighters
	local problems = {}
	local names = {}
	for _, name in M.MapBuilder.Order do
		local map = M.MapBuilder.Maps[name]
		assert(map and map.name == name, `map {name} wasn't built`)
		table.insert(names, `{name} ({map.display})`)
		assert(#map.spawns >= 8, `{name} has only {#map.spawns} spawns`)
		for i, sp in map.spawns do
			local r = workspace:Raycast(sp.Position, Vector3.new(0, -8, 0), down)
			if not r or r.Distance < 2.5 or r.Distance > 4.5 then
				table.insert(problems, `{name} spawn {i}: no floor 3.5 studs under it ({r and r.Instance.Name or "nothing"})`)
			end
			for _, p in workspace:GetPartBoundsInBox(CFrame.new(sp.Position), Vector3.new(2, 5, 2), box) do
				if p.CanCollide then
					table.insert(problems, `{name} spawn {i} is inside {p:GetFullName()}`)
				end
			end
		end
	end
	print(`  maps: {table.concat(names, ", ")}`)
	local props = M.PropService.Folder
	box.FilterDescendantsInstances = { props, table.unpack(fighters) }
	local count = 0
	for _, m in props:GetChildren() do
		if m:IsA("Model") then
			count += 1
			local cf, size = m:GetBoundingBox()
			for _, p in workspace:GetPartBoundsInBox(cf, size - Vector3.new(0.3, 0.3, 0.3), box) do
				if p.CanCollide then
					table.insert(problems, `{m:GetAttribute("KD_Map")} {m.Name} at {math.floor(cf.Position.X)},{math.floor(cf.Position.Z)} is stuck in {p.Name}`)
				end
			end
		end
	end
	print(`  {count} props checked`)
	assert(#problems == 0, table.concat(problems, "\n"))
end)
step("the Foundry's belts run toward the furnace", function()
	local belts = 0
	for _, p in M.MapBuilder.Get("Foundry").model:GetDescendants() do
		if p:IsA("BasePart") and p.Name == "Belt" then
			belts += 1
			assert(p.AssemblyLinearVelocity.Z < -5, "a belt isn't moving")
		end
	end
	assert(belts == 2, `{belts} belts`)
end)
step("a resized body", function()
	local m = Body.Build({ name = "SmokeTest", colors = Body.Colors(Color3.new(1, 1, 1), Color3.new(1, 0, 0), Color3.new(0, 0, 1)), height = 1.12, width = 1.1 })
	require(Shared.Rig).Build(m)
	require(Shared.Aura).Apply(m, "Ember", Color3.new(1, 0.5, 0))
	assert(Body.RootHeightOf(m) > Body.RootHeight, "a taller body stands higher")
	m:Destroy()
end)
step("tutorial ring and areas", function()
	local tutorial = M.MapBuilder.Tutorial
	assert(tutorial and #tutorial.spawns > 0, "no tutorial ring")
	local inRing = 0
	for model, f in M.CombatService.All() do
		if f.isDummy and (model:GetPivot().Position - tutorial.center).Magnitude < 25 then
			inRing += 1
		end
	end
	print(`  {inRing} dummies in the tutorial ring`)
	assert(inRing > 0, "no dummies in the tutorial ring")
	-- a stand-in player (attributes only: no body to move) through the area switch
	local attrs: { [string]: any } = {}
	local fake: any = {
		Name = "SmokePlayer",
		UserId = -1,
		Parent = nil,
		Character = nil,
		GetAttribute = function(_, k)
			return attrs[k]
		end,
		SetAttribute = function(_, k, v)
			attrs[k] = v
		end,
	}
	M.RoundService.SetArea(fake, "Tutorial", true)
	assert(attrs.InTutorial == true and attrs.InTraining == true, "not in the tutorial")
	local at = M.CharacterService.SpawnProvider(fake)
	assert((at.Position - tutorial.center).Magnitude < 40, "spawns outside the tutorial ring")
	M.RoundService.SetArea(fake, "Arena", true)
	assert(attrs.InTutorial == false and attrs.InTraining == false, "still in the tutorial")
end)
step("fire sets you alight", function()
	local zone
	for _, z in CollectionService:GetTagged("KD_Hazard") do
		if z:GetAttribute("KD_HazardKind") == "Fire" and z:IsDescendantOf(M.MapBuilder.Get("Foundry").model) then
			zone = z
		end
	end
	assert(zone, "no fire in the Foundry")
	local victim
	for model, f in M.CombatService.All() do
		if f.isDummy and model.Parent then
			victim = f
			break
		end
	end
	assert(victim, "no dummy to burn")
	local home = victim.model:GetPivot()
	for _, d in victim.model:GetDescendants() do
		if d:IsA("BasePart") then
			d.Anchored = true -- (no physics here: hold it where it's put)
		end
	end
	local before = victim.health
	victim.model:PivotTo(CFrame.new(zone.Position))
	task.wait(1.2)
	assert(victim.model:GetAttribute("KD_Burning") == true, "didn't catch fire")
	victim.model:PivotTo(home + Vector3.new(0, 0, 30)) -- (out of the fire: it burns on)
	local mid = victim.health
	task.wait(2)
	assert(victim.model:GetAttribute("KD_Burning") == true, "went out when it left the fire")
	print(`  health {math.floor(before)} -> {math.floor(mid)} (in the fire) -> {math.floor(victim.health)} (2 s later, burning)`)
	assert(victim.health < mid and mid < before, "burning didn't hurt")
	local flames = 0
	for _, d in victim.model:GetDescendants() do
		if d.Name == "KD_Burning" then
			flames += 1
		end
	end
	assert(flames >= 10, "no flames on the body")
end)
step("jumping carries the held body's fall with it", function()
	local pair = {}
	for model, f in M.CombatService.All() do
		if f.isDummy and model.Parent and not model:GetAttribute("KD_Burning") and not f.downed then
			table.insert(pair, f)
			if #pair == 2 then
				break
			end
		end
	end
	assert(#pair == 2, "not two dummies to try it on")
	local holder, held = pair[1], pair[2]
	for _, f in pair do
		for _, d in f.model:GetDescendants() do
			if d:IsA("BasePart") then
				d.Anchored = true
			end
		end
	end
	local at = holder.root.CFrame
	held.model:PivotTo(held.model:GetPivot() + (at.Position + at.LookVector * 2.2 - held.root.Position))
	local ok, why = M.CombatService.TryGrab(holder, held, "Right")
	assert(ok, `couldn't take hold: {why}`)
	holder.stamina = math.max(holder.stamina, Config.JumpStamina + 1)
	holder.jumpCooldownUntil = 0
	assert(M.CombatService.Jump(holder), "the holder couldn't jump")
	assert(held.jumpAt == holder.jumpAt, "the held body's fall doesn't count from the jump")
	assert(math.abs(held.jumpFromY - held.root.Position.Y) < 0.01, "the held body's jump height is wrong")
	M.CombatService.ReleaseGrab(holder, false)
	assert(held.grabbedBy == nil, "didn't let go")
end)
step("a lifted body hangs, and a slam knocks it down for real", function()
	local pair = {}
	for model, f in M.CombatService.All() do
		if f.isDummy and model.Parent and not model:GetAttribute("KD_Burning") and not f.downed and not f.grab then
			table.insert(pair, f)
			if #pair == 2 then
				break
			end
		end
	end
	assert(#pair == 2, "not two dummies to try it on")
	local holder, held = pair[1], pair[2]
	for _, f in pair do
		for _, d in f.model:GetDescendants() do
			if d:IsA("BasePart") then
				d.Anchored = true
			end
		end
	end
	local at = holder.root.CFrame
	held.model:PivotTo(held.model:GetPivot() + (at.Position + at.LookVector * 2.2 - held.root.Position))
	holder.grabCooldownUntil = 0
	holder.stamina = Config.MaxStamina
	local ok, why = M.CombatService.TryGrab(holder, held, "Right")
	assert(ok, `couldn't take hold: {why}`)
	local downs = 0
	M.CombatService.OnKnockdown(function(_, victim)
		if victim == held then
			downs += 1
		end
	end)
	held.model:PivotTo(held.model:GetPivot() + Vector3.new(0, held.standHeight + Config.GripLiftOff + 2, 0))
	task.wait(0.5)
	assert(held.downed and held.hanging, "lifting it didn't leave it hanging limp")
	assert(held.model:GetAttribute("Hanging") == true, "no Hanging attribute")
	assert(downs == 0, "lifting it counted as a knockdown")
	local before = held.consciousness
	M.CombatService.WorldDamage(held, Config.KnockdownHit + 4, "Floor Slam", held.root.Position, "UpperTorso", "Slam")
	print(`  consciousness {math.floor(before)} -> {math.floor(held.consciousness)}, knockdowns {downs}`)
	assert(held.consciousness < before, "the slam didn't daze it (it was treated as down already)")
	assert(downs == 1 and held.downed and not held.hanging, "the slam didn't knock it down")
	M.CombatService.ReleaseGrab(holder, false)
end)
step("toppling onto the body you're slamming isn't a knockdown", function()
	local pair = {}
	for model, f in M.CombatService.All() do
		if f.isDummy and model.Parent and not model:GetAttribute("KD_Burning") and not f.downed and not f.grab and not f.grabbedBy then
			table.insert(pair, f)
			if #pair == 2 then
				break
			end
		end
	end
	assert(#pair == 2, "not two dummies to try it on")
	local holder, held = pair[1], pair[2]
	for _, f in pair do
		for _, d in f.model:GetDescendants() do
			if d:IsA("BasePart") then
				d.Anchored = true
			end
		end
	end
	local at = holder.root.CFrame
	held.model:PivotTo(held.model:GetPivot() + (at.Position + at.LookVector * 2.2 - held.root.Position))
	holder.grabCooldownUntil = 0
	holder.stamina = Config.MaxStamina
	local ok, why = M.CombatService.TryGrab(holder, held, "Right")
	assert(ok, `couldn't take hold: {why}`)
	local downs = 0
	M.CombatService.OnKnockdown(function(_, victim)
		if victim == holder then
			downs += 1
		end
	end)
	-- the holder comes down from a jump and topples over onto its back by the floor
	holder.jumpAirUntil = os.clock() + 2
	holder.fallGrace = 0
	holder.lastHit = -math.huge
	holder.model:PivotTo(holder.model:GetPivot() * CFrame.Angles(math.rad(-90), 0, 0))
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { holder.model, held.model }
	local lower = holder.model:FindFirstChild("LowerTorso") :: BasePart
	local r = workspace:Raycast(lower.Position, Vector3.new(0, -20, 0), params)
	assert(r, "no floor under the holder")
	holder.model:PivotTo(holder.model:GetPivot() - Vector3.new(0, lower.Position.Y - r.Position.Y - 0.8, 0))
	task.wait(0.5)
	print(`  holder downed {holder.downed}, hanging {holder.hanging}, can get up {holder.canGetUp}, knockdowns {downs}`)
	assert(holder.downed, "it didn't topple")
	assert(downs == 0, "toppling onto the body counted as a knockdown")
	assert(holder.hanging and holder.canGetUp, "it can't get up at once")
	assert(holder.grab == nil, "it kept hold")
	local credit = M.CombatService.WorldCredit(held, "Floor Slam")
	assert(credit == holder, "a slam just after letting go isn't credited to the slammer")
end)
step("whoever ends up underneath takes the slam, whoever is on top is cushioned", function()
	local pair = {}
	for model, f in M.CombatService.All() do
		if f.isDummy and model.Parent and not model:GetAttribute("KD_Burning") and not f.downed and not f.grab and not f.grabbedBy then
			table.insert(pair, f)
			if #pair == 2 then
				break
			end
		end
	end
	assert(#pair == 2, "not two dummies to try it on")
	local a, b = pair[1], pair[2]
	for _, f in pair do
		for _, d in f.model:GetDescendants() do
			if d:IsA("BasePart") then
				d.Anchored = true
			end
		end
	end
	local at = a.root.CFrame
	b.model:PivotTo(b.model:GetPivot() + (at.Position + at.LookVector * 2.2 - b.root.Position))
	a.grabCooldownUntil = 0
	a.stamina = Config.MaxStamina
	local ok, why = M.CombatService.TryGrab(a, b, "Right")
	assert(ok, `couldn't take hold: {why}`)
	-- lift it: it hangs limp in a's hands (as up in a jump)
	b.model:PivotTo(b.model:GetPivot() + Vector3.new(0, b.standHeight + Config.GripLiftOff + 2, 0))
	task.wait(0.5)
	assert(b.downed and b.hanging and a.grab and a.grab.target == b, "it isn't hanging in a's hands")
	-- a clear patch of floor near them (no other bodies lying there: earlier steps leave some)
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = CollectionService:GetTagged("KD_Fighter")
	local spot: Vector3? = nil
	for _, o in { Vector3.zero, Vector3.new(9, 0, 0), Vector3.new(-9, 0, 0), Vector3.new(0, 0, 9), Vector3.new(0, 0, -9), Vector3.new(14, 0, 14), Vector3.new(-14, 0, -14) } do
		local r = workspace:Raycast(a.root.Position + o + Vector3.new(0, 4, 0), Vector3.new(0, -20, 0), params)
		if r then
			local crowded = false
			for _, p in workspace:GetPartBoundsInBox(CFrame.new(r.Position + Vector3.new(0, 3, 0)), Vector3.new(9, 6, 9)) do
				local m = p:FindFirstAncestorOfClass("Model")
				if m and m:HasTag("KD_Fighter") and m ~= a.model and m ~= b.model then
					crowded = true
					break
				end
			end
			if not crowded then
				spot = r.Position
				break
			end
		end
	end
	assert(spot, "no clear floor to try it on")
	local floorSpot = spot :: Vector3
	local floor = floorSpot.Y
	-- lying flat on its back, its root `y` above the floor
	local function lie(f: any, y: number)
		local flat = CFrame.new(floorSpot.X, floor + y, floorSpot.Z) * CFrame.Angles(math.rad(90), 0, 0)
		f.model:PivotTo(flat * f.root.CFrame:ToObjectSpace(f.model:GetPivot()))
	end
	local t = os.clock()
	-- the slammer flipped and came down under the body it carried
	lie(a, 0.6)
	lie(b, 2.0)
	local under = M.CombatService.BodyUnder(b)
	print(`  slammer underneath: under the body is {under and under.model.Name}, slammer cushioned {M.CombatService.Cushioned(a, t)}, body cushioned {M.CombatService.Cushioned(b, t)}`)
	local underA = M.CombatService.BodyUnder(a)
	if not (under == a and underA == nil) then
		local rp = RaycastParams.new()
		rp.FilterType = Enum.RaycastFilterType.Exclude
		rp.FilterDescendantsInstances = { a.model }
		local lt = a.model:FindFirstChild("LowerTorso") :: BasePart
		local hit = workspace:Raycast(lt.Position, Vector3.new(0, -5, 0), rp)
		print(`  under b is a: {under == a}, is b: {under == b}; under a: {underA and underA.model:GetFullName()}; a's ray hits {hit and hit.Instance:GetFullName()} at {hit and hit.Position}; floor {floor}, a lower torso {lt.Position}`)
	end
	assert(under == a and underA == nil, "BodyUnder doesn't see the stack")
	assert(not M.CombatService.Cushioned(a, t), "the slammer underneath is cushioned")
	assert(M.CombatService.Cushioned(b, t), "the body on top isn't cushioned")
	-- the slam as meant: the body underneath, the slammer on top
	lie(b, 0.6)
	lie(a, 2.0)
	print(`  slammer on top: slammer cushioned {M.CombatService.Cushioned(a, t)}, body cushioned {M.CombatService.Cushioned(b, t)}`)
	assert(M.CombatService.Cushioned(a, t), "the slammer on top isn't cushioned")
	assert(not M.CombatService.Cushioned(b, t), "the body underneath is cushioned")
	M.CombatService.ReleaseGrab(a, false)
end)
step("damage is mass and speed (and a throw does none of its own)", function()
	local HitMath = require(Shared.HitMath)
	local pair = {}
	for model, f in M.CombatService.All() do
		if f.isDummy and model.Parent and not model:GetAttribute("KD_Burning") and not f.downed and not f.grab and not f.grabbedBy then
			table.insert(pair, f)
			if #pair == 2 then
				break
			end
		end
	end
	assert(#pair == 2, "not two dummies to try it on")
	local a, v = pair[1], pair[2]
	for _, f in pair do
		for _, d in f.model:GetDescendants() do
			if d:IsA("BasePart") then
				d.Anchored = true
			end
		end
	end
	-- a standard body (height and width 1) with a plain block head, rigged as a fighter's (a
	-- fighter's own avatar head is a mesh: a little lighter, depending on its shape)
	local standard = Body.Build({ name = "SmokeMass", colors = Body.Colors(Color3.new(1, 1, 1), Color3.new(1, 0, 0), Color3.new(0, 0, 1)) })
	require(Shared.Rig).Build(standard)
	local std = HitMath.Mass(standard)
	standard:Destroy()
	print(`  a standard body's mass with a block head {string.format("%.3f", std)} (Config.FullPowerMass {Config.FullPowerMass})`)
	local mass = HitMath.Mass(a.model)
	local h, w = Body.ScaleOf(a.model)
	print(`  this dummy's mass {string.format("%.3f", mass)} (height x{string.format("%.2f", h)}, width x{string.format("%.2f", w)}: x{string.format("%.2f", h * w * w)} of standard)`)
	assert(math.abs(mass / (Config.FullPowerMass * h * w * w) - 1) < 0.05, "a fighter's mass isn't FullPowerMass x height x width x depth")
	local kinds = {}
	for _, m in workspace:GetDescendants() do
		local kind = m:IsA("Model") and m:GetAttribute("KD_Prop")
		if type(kind) == "string" and not kinds[kind] then
			kinds[kind] = HitMath.Mass(m)
			print(`  a {kind}'s mass {string.format("%.2f", kinds[kind])}`)
		end
	end
	-- a held-hand hit at jab speed: the attacker's mass and the speed, nothing else
	local health = v.health
	a.stamina = Config.MaxStamina
	local dealt = M.CombatService.ApplyHandHit(a, v, v.model:FindFirstChild("Head") :: BasePart, 35, "Right")
	local want = HitMath.Damage(mass, 35)
	print(`  a 35 studs/s hand to the head: {string.format("%.1f", dealt)} (health {math.floor(health)} -> {math.floor(v.health)})`)
	assert(math.abs(dealt - want) < 1e-6 and math.abs((health - v.health) - want) < 1e-6, "the head took more (or less) than mass and speed")
	-- one hand shoves: no damage, but whatever it slams into is credited to the shover
	a.grabCooldownUntil = 0
	v.model:PivotTo(v.model:GetPivot() + (a.root.Position + a.root.CFrame.LookVector * 2.2 - v.root.Position))
	local ok, why = M.CombatService.TryGrab(a, v, "Right")
	assert(ok, `couldn't take hold: {why}`)
	health = v.health
	M.CombatService.ReleaseGrab(a, true)
	task.wait(0.3)
	assert(v.health == health, "the shove itself did damage")
	local credit, info = M.CombatService.WorldCredit(v, "Wall Slam")
	assert(credit == a and info and info.name == "Shove + wall slam", `a slam after the shove isn't the shover's ({info and info.name})`)
end)
step("a body thrown into the Office's glass smashes it and goes through", function()
	local WS = M.WindowService
	local office = M.MapBuilder.Get("Office")
	assert(office.name == "Office", "no Office")
	local panes = {}
	for _, p in CollectionService:GetTagged(WS.Tag) do
		if p:IsDescendantOf(office.model) then
			table.insert(panes, p)
		end
	end
	print(`  {#panes} panes of glass`)
	assert(#panes >= 60, "too few panes")
	local c = office.center
	local function paneAt(x: number, z: number): BasePart
		for _, p in panes do
			if math.abs(p.Position.X - x) < 1 and math.abs(p.Position.Z - z) < 1 then
				return p
			end
		end
		error(`no pane at {x}, {z}`)
	end
	local north = paneAt(c.X + 4, c.Z - 48)
	local other = paneAt(c.X - 4, c.Z - 48)
	assert(WS.Is(north) and WS.Is(other), "the panes start broken")
	-- a slow hit cracks a pane, it doesn't break it
	assert(not WS.Hit(other, 10, other.Position, Vector3.new(0, 0, -20)), "10 damage smashed a pane")
	local cracks = 0
	for _, d in other:GetChildren() do
		if d.Name == "Crack" then
			cracks += 1
		end
	end
	assert(cracks > 0 and WS.Left(other) == Config.WindowHealth - 10, "no cracks, or the damage didn't stick")
	-- a launched dummy flying at the north glass: the pane goes before it gets there
	local f
	for model, g in M.CombatService.All() do
		if g.isDummy and model.Parent and not model:GetAttribute("KD_Burning") and not g.downed and not g.grab and not g.grabbedBy then
			f = g
			break
		end
	end
	assert(f, "no dummy to throw")
	for _, d in f.model:GetDescendants() do
		if d:IsA("BasePart") then
			d.Anchored = true
		end
	end
	local home = f.model:GetPivot()
	local health = f.health
	local at = CFrame.lookAt(Vector3.new(c.X + 4, 3.3, c.Z - 41), Vector3.new(c.X + 4, 3.3, c.Z - 60))
	f.model:PivotTo(at * f.root.CFrame:ToObjectSpace(f.model:GetPivot()))
	local world = RaycastParams.new() -- (as SlamService looks: the world, no bodies, no props)
	world.CollisionGroup = Body.ProbeGroup
	world.FilterType = Enum.RaycastFilterType.Exclude
	world.FilterDescendantsInstances = { M.PropService.Folder }
	local pane, into = WS.Ahead(f.root.Position, Vector3.new(0, 0, -50), world)
	print(`  looking ahead: {pane and pane.Name or "nothing"} at {string.format("%.0f", into)} studs/s`)
	assert(pane == north, "the look-ahead doesn't see the pane")
	assert(WS.Ahead(f.root.Position, Vector3.new(0, 0, 50), world) == nil, "it sees glass behind it")
	f.lastHit = os.clock()
	f.root.AssemblyLinearVelocity = Vector3.new(0, 0, -50)
	task.wait(0.3)
	f.root.AssemblyLinearVelocity = Vector3.zero
	f.lastHit = -math.huge
	f.model:PivotTo(home)
	assert(not WS.Is(north) and not north.CanCollide and north.Transparency == 1, "the pane is still there")
	assert(f.health == health, "the glass hurt the body that went through it")
	M.MapBuilder.ResetProps("Office")
	assert(WS.Is(north) and north.CanCollide and WS.Left(other) == Config.WindowHealth and #other:GetChildren() == 0, "the round's reset didn't mend the glass")
end)
step("punches, a body run into it and a hit's knockback break the Office's glass", function()
	local WS, SS, CS = M.WindowService, M.SlamService, M.CombatService
	local HitMath = require(Shared.HitMath)
	local office = M.MapBuilder.Get("Office")
	local c = office.center
	local row = {}
	for _, p in CollectionService:GetTagged(WS.Tag) do
		if p:IsDescendantOf(office.model) and math.abs(p.Position.Z - (c.Z - 48)) < 1 then
			table.insert(row, p)
		end
	end
	table.sort(row, function(a, b)
		return a.Position.X < b.Position.X
	end)
	assert(#row >= 5, `only {#row} panes on the north wall`)
	for _, p in row do
		assert(WS.Is(p) and WS.Left(p) == Config.WindowHealth, "the north wall doesn't start whole")
	end
	local ds = {}
	for model, g in CS.All() do
		if g.isDummy and model.Parent and not model:GetAttribute("KD_Burning") and not g.downed and not g.grab and not g.grabbedBy then
			table.insert(ds, g)
		end
	end
	assert(#ds >= 2, "need two dummies")
	local f, g = ds[1], ds[2]
	local saved = {}
	for _, d in { f, g } do
		saved[d] = { pivot = d.model:GetPivot(), anchored = {} }
		for _, p in d.model:GetDescendants() do
			if p:IsA("BasePart") then
				saved[d].anchored[p] = p.Anchored
				p.Anchored = true
			end
		end
		d.lastHit = -math.huge
	end
	local function still(d)
		for _, p in d.model:GetDescendants() do
			if p:IsA("BasePart") then
				p.AssemblyLinearVelocity = Vector3.zero
				p.AssemblyAngularVelocity = Vector3.zero
			end
		end
	end
	-- (stands `back` studs inside the glass, facing it)
	local function stand(d, pane: BasePart, back: number)
		still(d)
		local at = CFrame.lookAt(Vector3.new(pane.Position.X, 3.3, pane.Position.Z + back), Vector3.new(pane.Position.X, 3.3, pane.Position.Z - 20))
		d.model:PivotTo(at * d.root.CFrame:ToObjectSpace(d.model:GetPivot()))
	end
	local function part(d, name: string): BasePart
		local p = d.model:FindFirstChild(name)
		assert(p and p:IsA("BasePart"), `no {name}`)
		return p
	end
	local into = Vector3.new(0, 0, -1)
	local ok, err = pcall(function()
		-- running into the glass yourself doesn't break it
		stand(f, row[2], 2.2)
		for _, p in f.model:GetChildren() do
			if p:IsA("BasePart") then
				p.AssemblyLinearVelocity = into * 23
			end
		end
		task.wait(0.25)
		still(f)
		assert(WS.Left(row[2]) == Config.WindowHealth, `running into the glass hurt it ({WS.Left(row[2])} left)`)
		-- a mouse-held fist swung into it smashes it
		stand(f, row[3], 2.6)
		f.holds.Right = { aim = Vector3.new(0.5, 1.1, -0.9), swing = nil, hits = {} } :: any
		part(f, "RightLowerArm").AssemblyLinearVelocity = into * 40
		assert(f.root.AssemblyLinearVelocity.Magnitude < 1, "the forearm moves the whole body (one assembly): the punch check proves nothing")
		task.wait(0.25)
		f.holds.Right = nil
		still(f)
		assert(not WS.Is(row[3]) and not row[3].CanCollide, `a 40 studs/s punch didn't smash the glass ({WS.Left(row[3])} left)`)
		-- a launched body pushed into it at a run takes something off it...
		stand(f, row[4], 2)
		f.lastHit = os.clock()
		for _, name in { "UpperTorso", "LowerTorso", "Head" } do
			part(f, name).AssemblyLinearVelocity = into * 23
		end
		task.wait(0.25)
		still(f)
		f.lastHit = -math.huge
		assert(WS.Left(row[4]) < Config.WindowHealth, "a body pushed into the glass at a run did nothing to it")
		-- ...and held, its holder's weight is behind it: that smashes it at once
		local held = SS.Behind({ model = f.model, grabbedBy = { model = g.model } })
		local alone = SS.Behind({ model = f.model })
		assert(held > alone * 1.5, "a holder's weight isn't behind a held body")
		local dmg = HitMath.Damage(held, 23)
		print(`  a body run into the glass: {string.format("%.1f", HitMath.Damage(alone, 23))} damage alone, {string.format("%.1f", dmg)} held (pane {Config.WindowHealth})`)
		assert(dmg >= Config.WindowHealth, "running someone into the glass doesn't smash it")
		-- a hit's knockback on a body standing against the glass smashes it before it moves
		stand(g, row[5], 1.6)
		CS.Fling(g, into * 45)
		assert(not WS.Is(row[5]), "a body knocked into the glass didn't smash it")
	end)
	for _, d in { f, g } do
		still(d)
		d.holds.Right = nil
		d.lastHit = -math.huge
		d.model:PivotTo(saved[d].pivot)
		for p, was in saved[d].anchored do
			p.Anchored = was
		end
	end
	M.MapBuilder.ResetProps("Office")
	assert(ok, err)
	for _, p in row do
		assert(WS.Is(p), "the reset didn't mend the north wall")
	end
end)
step("analytics funnels: order, sessions, playtime and what a client may report", function()
	local A = require(Server.Analytics)
	local F = require(Shared.Funnels)
	A.Record = true
	table.clear(A.Log)
	-- (stand-in players: logging to Roblox fails for them, and is caught)
	local p, q = {} :: any, {} :: any
	local function names(who: any, funnel: string): { string }
		local out = {}
		for _, e in A.Log do
			if e.player == who and e.funnel == funnel then
				table.insert(out, e.name)
			end
		end
		return out
	end
	local function same(a: { string }, b: { string }, what: string)
		assert(table.concat(a, "|") == table.concat(b, "|"), `{what}: {table.concat(a, ", ")}`)
	end
	-- a later step without its session's first counts for nothing
	assert(not A.Step(p, "Fight", "Landed a hit"), "a hit counted before the fighter was in the arena")
	assert(A.Step(p, "Fight", "In the arena"), "the arena didn't open a Fight session")
	A.Step(p, "Fight", "Landed a hit")
	A.Step(p, "Fight", "Landed a hit")
	A.Step(p, "Fight", "Knocked someone down")
	A.Step(p, "Fight", "Knocked someone out")
	A.Step(p, "Fight", "Knocked someone down") -- (a second knockdown: already counted)
	same(names(p, "Fight"), { "In the arena", "Landed a hit", "Knocked someone down", "Knocked someone out" }, "fight")
	-- a new life is a new session
	A.Step(p, "Fight", "In the arena")
	local ids = {}
	for _, e in A.Log do
		if e.player == p and e.funnel == "Fight" and e.step == 1 then
			table.insert(ids, e.session)
		end
	end
	assert(#ids == 2 and ids[1] ~= ids[2], "a new life didn't start a new Fight session")
	-- build: the first roll of a session is Rolled, the second Rolled again, then nothing
	A.Step(q, "Build", "Opened")
	for _ = 1, 3 do
		if not A.Step(q, "Build", "Rolled") then
			A.Step(q, "Build", "Rolled again")
		end
	end
	same(names(q, "Build"), { "Opened", "Rolled", "Rolled again" }, "build")
	-- playtime: each minute mark once, in order, up to the time given
	A.Step(q, "Playtime", "Joined")
	A.Playtime(q, 4 * 60)
	A.Playtime(q, 4 * 60)
	same(names(q, "Playtime"), { "Joined", "1 min", "3 min" }, "playtime at 4 min")
	A.Playtime(q, 61 * 60)
	assert(#names(q, "Playtime") == #F.Recurring.Playtime, "playtime past the last mark")
	-- a client may open Build and Codes, but not report a roll, a code, a fight or playtime
	A.FromClient(p, "Codes", "Opened")
	A.FromClient(p, "Codes", "Redeemed")
	A.FromClient(p, "Fight", "In the arena")
	A.FromClient(p, "Playtime", "Joined")
	same(names(p, "Codes"), { "Opened" }, "codes from a client")
	assert(#names(p, "Playtime") == 0, "a client reported playtime")
	A.Record = false
	table.clear(A.Log)
	print(`  {#F.Recurring.Playtime} playtime steps, funnels: {(function()
		local n = {}
		for k in F.Recurring do
			table.insert(n, k)
		end
		table.sort(n)
		return table.concat(n, ", ")
	end)()}`)
end)
step("daily reward: once a day, the streak carries on, a missed day starts over", function()
	local A = require(Server.Analytics)
	local Daily = require(Shared.Daily)
	local R = require(Shared.Config).DailyRewards
	local S, P = M.ShopService, M.ProfileService
	-- (a stand-in player with a profile in hand: ClaimDaily goes through ProfileService as ever)
	local p = {} :: any
	local data: any = { daily = { day = 0, streak = 0 }, spins = 0, cash = 0 }
	local get, update = P.Get, P.Update
	P.Get = function(who)
		return if who == p then data else get(who)
	end
	P.Update = function(who, fn)
		if who == p then
			fn(data)
		else
			update(who, fn)
		end
	end
	A.Record = true
	table.clear(A.Log)
	local ok, err = pcall(function()
		local today = Daily.Today(os.time())
		A.Step(p, "Daily", "Offered")
		A.FromClient(p, "Daily", "Shown")
		A.FromClient(p, "Daily", "Claimed") -- (a client can't say it claimed)
		local r = S.ClaimDaily(p)
		assert(r.ok and r.streak == 1, `first claim: {r.reason}`)
		assert(data.cash == (R[1].cash or 0) and data.spins == (R[1].spins or 0), "Day 1 paid wrong")
		assert(data.daily.day == today and data.daily.streak == 1, "the claim wasn't saved")
		local again = S.ClaimDaily(p)
		assert(not again.ok and data.cash == (R[1].cash or 0), "claimed twice in a day")
		-- claimed yesterday on Day 6: today is Day 7
		task.wait(1.2) -- (the rate limit)
		data.daily = { day = today - 1, streak = 6 }
		local spins0, cash0 = data.spins, data.cash
		local r7 = S.ClaimDaily(p)
		assert(r7.ok and r7.streak == 7, "the streak didn't carry on")
		assert(data.spins - spins0 == (R[7].spins or 0) and data.cash - cash0 == (R[7].cash or 0), "Day 7 paid wrong")
		-- missed two days: back to Day 1
		task.wait(1.2)
		data.daily = { day = today - 3, streak = 5 }
		local r1 = S.ClaimDaily(p)
		assert(r1.ok and r1.streak == 1 and data.daily.streak == 1, "a missed day didn't start the streak over")
		local log = {}
		for _, e in A.Log do
			if e.player == p and e.funnel == "Daily" then
				table.insert(log, e.name)
			end
		end
		assert(table.concat(log, "|") == "Offered|Shown|Claimed", `daily funnel: {table.concat(log, ", ")}`)
		print(`  Day 1 {R[1].cash or 0} Cash, Day 7 {R[7].spins or 0} spins + {R[7].cash or 0} Cash; next day in {Daily.SecondsLeft(os.time())} s`)
	end)
	P.Get, P.Update = get, update
	A.Record = false
	table.clear(A.Log)
	if not ok then
		error(err, 0)
	end
end)
print(if failures == 0 then "SMOKE OK" else `SMOKE FAILED: {failures}`)
return failures

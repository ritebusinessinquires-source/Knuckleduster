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
for _, n in { "MapBuilder", "ProfileService", "MoveService", "CombatService", "CharacterService", "ShopService", "BotService", "RoundService", "AdminService", "PropService", "SlamService", "HazardService" } do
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
for _, n in { "AdminService", "MoveService", "CombatService", "PropService", "SlamService", "HazardService", "ShopService", "RoundService", "CharacterService" } do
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
		if z:GetAttribute("KD_HazardKind") == "Fire" and z:IsDescendantOf(M.MapBuilder.Get("Pit").model) then
			zone = z
		end
	end
	assert(zone, "no fire in the Courtyard")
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
print(if failures == 0 then "SMOKE OK" else `SMOKE FAILED: {failures}`)
return failures

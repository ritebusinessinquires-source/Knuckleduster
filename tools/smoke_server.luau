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
print(if failures == 0 then "SMOKE OK" else `SMOKE FAILED: {failures}`)
return failures

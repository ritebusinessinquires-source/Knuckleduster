--!strict
-- Server bootstrap. Order matters: remotes and maps first, then services that depend on them.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
require(Shared.Remotes) -- creates the Remotes folder
local Body = require(Shared.Body)
local Config = require(Shared.Config)

Players.CharacterAutoLoads = false

local MapBuilder = require(script.Parent.MapBuilder)
local ProfileService = require(script.Parent.ProfileService)
local MoveService = require(script.Parent.MoveService)
local CombatService = require(script.Parent.CombatService)
local CharacterService = require(script.Parent.CharacterService)
local ShopService = require(script.Parent.ShopService)
local BotService = require(script.Parent.BotService)
local RoundService = require(script.Parent.RoundService)
local AdminService = require(script.Parent.AdminService)
local PropService = require(script.Parent.PropService)
local SlamService = require(script.Parent.SlamService)
local HazardService = require(script.Parent.HazardService)

MapBuilder.Build()
if Config.SkinnedBodies then
	Body.LoadSkins() -- (yields a moment) before anyone's body is built
end
AdminService.Start() -- live physics tuning (before anyone spawns)
MoveService.Start()
CombatService.Start()
PropService.Start() -- broken props come back
SlamService.Start() -- bodies slammed into walls and props
HazardService.Start() -- fire, shocks, spike traps and the steam vent (MapBuilder tagged them)
ShopService.Start()
RoundService.Start() -- sets the spawn provider before anyone spawns
CharacterService.Start()
local dummySpots = table.clone(MapBuilder.DummySpots)
for _, spot in MapBuilder.AdminDummySpots do
	table.insert(dummySpots, spot)
end
BotService.Start(dummySpots, MapBuilder.BotSpot)
ProfileService.Start() -- last: loading profiles triggers spawning

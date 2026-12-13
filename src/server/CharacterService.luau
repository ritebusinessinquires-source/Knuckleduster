--!strict
-- Spawns every player on the stretched R6 block body (Body.luau) with their own avatar's head,
-- face, hats, hair, colours and classic clothes. The body is an active ragdoll (Ragdoll.luau): the
-- player's client simulates it and drives its muscles.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Body = require(Shared.Body)
local Builds = require(Shared.Builds)
local Cosmetics = require(Shared.Cosmetics)
local Rig = require(Shared.Rig)
local Styles = require(Shared.Styles)
local Tuning = require(Shared.Tuning)

local CombatService = require(script.Parent.CombatService)
local MoveService = require(script.Parent.MoveService)
local ProfileService = require(script.Parent.ProfileService)

local CharacterService = {}

local buildPlayerModel: (Player) -> Model

-- Set by RoundService: where should this player appear right now?
CharacterService.SpawnProvider = function(_player: Player): CFrame
	return CFrame.new(0, 5, 0)
end

local descriptions: { [number]: HumanoidDescription } = {}

local function getDescription(userId: number): HumanoidDescription
	local cached = descriptions[userId]
	if cached then
		return cached:Clone()
	end
	local ok, desc = pcall(function()
		return Players:GetHumanoidDescriptionFromUserId(userId)
	end)
	local d = if ok and desc then desc else Instance.new("HumanoidDescription")
	descriptions[userId] = d
	return d:Clone()
end

function CharacterService.ApplyCosmetics(model: Model, player: Player)
	local d = ProfileService.Get(player)
	if not d then
		return
	end
	local eq = d.cosmetics.equipped
	-- wraps: a band of cloth around each fist
	if model:GetAttribute("WrapsId") ~= (eq.Wraps or "") then
		model:SetAttribute("WrapsId", eq.Wraps or "")
		local wraps = eq.Wraps and Cosmetics.ById[eq.Wraps]
		Body.SetWraps(model, if wraps then wraps.color else nil)
	end
	-- aura
	local torso = model:FindFirstChild("UpperTorso")
	if torso and model:GetAttribute("AuraId") ~= (eq.Aura or "") then
		model:SetAttribute("AuraId", eq.Aura or "")
		local old = torso:FindFirstChild("KD_Aura")
		if old then
			old:Destroy()
		end
		local aura = eq.Aura and Cosmetics.ById[eq.Aura]
		if aura then
			local e = Instance.new("ParticleEmitter")
			e.Name = "KD_Aura"
			e.Color = ColorSequence.new(aura.color)
			e.LightEmission = 0.8
			e.Rate = 18
			e.Lifetime = NumberRange.new(0.6, 1.1)
			e.Speed = NumberRange.new(1, 3)
			e.SpreadAngle = Vector2.new(180, 180)
			e.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.5), NumberSequenceKeypoint.new(1, 0) })
			e.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.3), NumberSequenceKeypoint.new(1, 1) })
			e.Parent = torso
		end
	end
	model:SetAttribute("VIP", MoveService.OwnsPass(player, "VIP"))
end

-- Outfit colours for the plain fallback body (it can't show clothing textures); picked per user
-- so it stays the same between spawns.
local OUTFITS = {
	{ top = Color3.fromRGB(196, 40, 28), pants = Color3.fromRGB(27, 42, 53) },
	{ top = Color3.fromRGB(13, 105, 172), pants = Color3.fromRGB(40, 40, 40) },
	{ top = Color3.fromRGB(245, 245, 245), pants = Color3.fromRGB(13, 60, 120) },
	{ top = Color3.fromRGB(75, 151, 75), pants = Color3.fromRGB(99, 95, 98) },
	{ top = Color3.fromRGB(245, 205, 48), pants = Color3.fromRGB(27, 42, 53) },
	{ top = Color3.fromRGB(30, 30, 30), pants = Color3.fromRGB(110, 70, 40) },
	{ top = Color3.fromRGB(170, 85, 200), pants = Color3.fromRGB(40, 40, 60) },
	{ top = Color3.fromRGB(255, 140, 50), pants = Color3.fromRGB(50, 50, 50) },
}

buildPlayerModel = function(player: Player): Model
	local desc = getDescription(player.UserId)
	local model = Body.FromDescription(desc, player.Name)
	if model then
		return model
	end
	local outfit = OUTFITS[(player.UserId % #OUTFITS) + 1]
	local colors = Body.Colors(
		desc.LeftArmColor,
		if desc.Shirt == 0 and desc.GraphicTShirt == 0 then desc.TorsoColor else outfit.top,
		if desc.Pants == 0 then desc.LeftLegColor else outfit.pants
	)
	colors.head = desc.HeadColor
	return Body.Build({ name = player.Name, colors = colors })
end

local spawning: { [Player]: boolean } = {}

local spawnInner: (Player) -> ()

function CharacterService.Spawn(player: Player)
	if not player.Parent or spawning[player] or not ProfileService.Get(player) then
		return
	end
	spawning[player] = true
	local ok, err = pcall(spawnInner, player)
	spawning[player] = nil
	if not ok then
		warn("[Knuckledust] spawn failed", player.Name, err)
	end
end

spawnInner = function(player: Player)
	local data = ProfileService.Get(player) :: ProfileService.Data
	local old = player.Character
	if old then
		CombatService.Unregister(old)
		old:Destroy()
	end
	local model = buildPlayerModel(player)
	local humanoid = model:FindFirstChildOfClass("Humanoid") :: Humanoid
	humanoid.DisplayName = player.DisplayName
	humanoid.UseJumpPower = true
	humanoid.JumpPower = 0
	humanoid.HealthDisplayType = Enum.HumanoidHealthDisplayType.AlwaysOff
	humanoid.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None
	humanoid.AutoRotate = false
	local style = Styles.ById[data.style] or Styles.ById[Styles.Default]
	humanoid.WalkSpeed = style.stats.walkSpeed
	Rig.Build(model)
	local spawnCf = CharacterService.SpawnProvider(player)
	pcall(function()
		player:RequestStreamAroundAsync(spawnCf.Position, 5)
	end)
	model:PivotTo(spawnCf)
	model.Parent = Workspace
	player.Character = model
	CombatService.SetOwner(model, player)
	local f = CombatService.Register(model, { player = player, styleId = style.id })
	if f then
		f.inTraining = player:GetAttribute("InTraining") == true
		CombatService.SetBuild(f, Builds.Sanitize(data.build))
		f.health = f.maxHealth
		CombatService.Teleported(f)
	end
	CharacterService.ApplyCosmetics(model, player)
	humanoid.Died:Connect(function()
		task.wait(3)
		if player.Parent and player.Character == model then
			CharacterService.Spawn(player)
		end
	end)
end

-- Move a live fighter somewhere (round start, training) without respawning.
function CharacterService.Place(player: Player, cf: CFrame)
	local model = player.Character
	if not model or not model.Parent then
		CharacterService.Spawn(player)
		return
	end
	local f = CombatService.Get(model)
	if f and f.grabbedBy then
		CombatService.ReleaseGrab(f.grabbedBy, false)
	end
	if f and f.grab then
		CombatService.ReleaseGrab(f, false)
	end
	pcall(function()
		player:RequestStreamAroundAsync(cf.Position, 5)
	end)
	model:PivotTo(cf)
	for _, p in model:GetDescendants() do
		if p:IsA("BasePart") then
			p.AssemblyLinearVelocity = Vector3.zero
		end
	end
	if f then
		CombatService.Teleported(f)
	end
end

-- Cartoony training dummy the clients pose for move icons (see client/IconRenderer).
local function buildIconDummy()
	if ReplicatedStorage:FindFirstChild("KD_IconDummy") then
		return
	end
	local skin, top, pants = Color3.fromRGB(255, 214, 120), Color3.fromRGB(232, 72, 60), Color3.fromRGB(60, 96, 200)
	local gloves = Color3.fromRGB(220, 40, 40)
	local colors = Body.Colors(skin, top, pants)
	local dummy = Body.FromDescription(Body.Plain(skin, top, pants), "KD_IconDummy", colors)
		or Body.Build({ name = "KD_IconDummy", colors = colors })
	Body.SetWraps(dummy, gloves, 1.5) -- big red boxing gloves
	dummy:PivotTo(CFrame.new(0, Body.RootHeight, 0))
	for _, d in dummy:GetDescendants() do
		if d:IsA("BasePart") then
			d.Anchored = true
			d.CanCollide = false
		end
	end
	local humanoid = dummy:FindFirstChildOfClass("Humanoid")
	if humanoid then
		humanoid.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None
	end
	dummy.Parent = ReplicatedStorage
end

function CharacterService.Start()
	Body.SetupCollisionGroups()
	-- knocked out or dead: a fresh body at a spawn (after RespawnTime, or G)
	CombatService.RespawnPlayer = CharacterService.Spawn
	task.spawn(buildIconDummy)
	ProfileService.OnLoaded(function(player)
		CharacterService.Spawn(player)
	end)
	ProfileService.OnChanged(function(player, data)
		local model = player.Character
		local f = model and CombatService.Get(model)
		if f and f.styleId ~= data.style then
			CombatService.SetStyle(f, data.style)
		end
		if f then
			CombatService.SetBuild(f, Builds.Sanitize(data.build)) -- (a new roll applies at once)
		end
		if model then
			CharacterService.ApplyCosmetics(model, player)
		end
	end)
	-- the clothing settings (F2) apply at once: every dressed body is painted again
	Tuning.Changed:Connect(function(id: string)
		if id ~= "ClothWrap" and id ~= "ClothFlip" then
			return
		end
		for _, root in { Workspace, ReplicatedStorage } do
			for _, d in root:GetDescendants() do
				if d:IsA("Model") and d:GetAttribute("KD_Shirt") ~= nil then
					Body.Redress(d)
				end
			end
		end
	end)
	Players.PlayerRemoving:Connect(function(player)
		descriptions[player.UserId] = nil
		local model = player.Character
		if model then
			CombatService.Unregister(model)
		end
	end)
	-- safety net: anyone who falls out of the world respawns
	task.spawn(function()
		while true do
			task.wait(1)
			for _, player in Players:GetPlayers() do
				local model = player.Character
				local root = model and model:FindFirstChild("HumanoidRootPart") :: BasePart?
				if ProfileService.Get(player) and (not model or not model.Parent or not root or root.Position.Y < -150) then
					CharacterService.Spawn(player)
				end
			end
		end
	end)
end

return CharacterService

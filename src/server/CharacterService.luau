--!strict
-- Spawns every player as an R15 active-ragdoll fighter built from their own avatar, so avatars
-- and clothing carry over and the joints map one-to-one to the move editor.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Cosmetics = require(Shared.Cosmetics)
local Rig = require(Shared.Rig)
local Styles = require(Shared.Styles)

local CombatService = require(script.Parent.CombatService)
local MoveService = require(script.Parent.MoveService)
local ProfileService = require(script.Parent.ProfileService)

local CharacterService = {}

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
	-- wraps tint the hands
	local wraps = eq.Wraps and Cosmetics.ById[eq.Wraps]
	for _, name in { "LeftHand", "RightHand" } do
		local hand = model:FindFirstChild(name)
		if hand and hand:IsA("BasePart") then
			if hand:GetAttribute("OriginalColor") == nil then
				hand:SetAttribute("OriginalColor", hand.Color)
			end
			hand.Color = if wraps then wraps.color else hand:GetAttribute("OriginalColor") :: Color3
			hand.Material = if wraps then Enum.Material.Fabric else Enum.Material.Plastic
		end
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
	local model = Players:CreateHumanoidModelFromDescription(getDescription(player.UserId), Enum.HumanoidRigType.R15)
	model.Name = player.Name
	local animate = model:FindFirstChild("Animate")
	if animate then
		animate:Destroy()
	end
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
	local desc = Instance.new("HumanoidDescription")
	desc.HeadColor = Color3.fromRGB(255, 214, 120)
	desc.TorsoColor = Color3.fromRGB(232, 72, 60)
	desc.LeftArmColor = Color3.fromRGB(255, 214, 120)
	desc.RightArmColor = Color3.fromRGB(255, 214, 120)
	desc.LeftLegColor = Color3.fromRGB(60, 96, 200)
	desc.RightLegColor = Color3.fromRGB(60, 96, 200)
	local ok, model = pcall(function()
		return Players:CreateHumanoidModelFromDescription(desc, Enum.HumanoidRigType.R15)
	end)
	if not ok or not model then
		warn("[Knuckledust] icon dummy failed", model)
		return
	end
	for _, d in model:GetDescendants() do
		if d:IsA("BaseScript") then
			d:Destroy()
		elseif d:IsA("BasePart") then
			d.Anchored = true
			d.CanCollide = false
			if d.Name == "HumanoidRootPart" then
				d.Transparency = 1
			elseif d.Name == "LeftHand" or d.Name == "RightHand" then
				-- big red boxing gloves
				d.Color = Color3.fromRGB(220, 40, 40)
				d.Size *= 1.6
			end
		end
	end
	local humanoid = model:FindFirstChildOfClass("Humanoid")
	if humanoid then
		humanoid.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None
		humanoid.AutomaticScalingEnabled = false
	end
	model.Name = "KD_IconDummy"
	model:PivotTo(CFrame.new(0, 3, 0))
	model.Parent = ReplicatedStorage
end

function CharacterService.Start()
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
		if model then
			CharacterService.ApplyCosmetics(model, player)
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

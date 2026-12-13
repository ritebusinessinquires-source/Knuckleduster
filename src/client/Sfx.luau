--!strict
-- Sound effects. Every effect is a slice of one uploaded "sound sprite" (tools/make_sfx.py made
-- it from scratch): a Sound plays its slice through Sound.PlaybackRegion, so forty-odd effects
-- cost one audio asset. Sfx.Play is heard flat (the interface), Sfx.At from a spot in the world
-- and Sfx.On from a part (it moves with it).

local ContentProvider = game:GetService("ContentProvider")
local Debris = game:GetService("Debris")
local SoundService = game:GetService("SoundService")
local Workspace = game:GetService("Workspace")

local Sfx = {}

Sfx.Asset = "rbxassetid://98166790582221"

-- name -> { start (s), length (s), volume }. Starts and lengths are tools/make_sfx.py's manifest.
local LIST: { [string]: { number } } = {
	SwingLight = { 0.3, 0.1727, 0.35 },
	SwingHeavy = { 0.8227, 0.2933, 0.45 },
	HitLight = { 1.466, 0.39, 0.7 },
	HitHeavy = { 2.2059, 0.55, 0.85 },
	HitHead = { 3.1059, 0.3089, 0.75 },
	HitKick = { 3.7648, 0.61, 0.85 },
	Block = { 4.7247, 0.32, 0.7 },
	Knockdown = { 5.3947, 0.87, 0.8 },
	KO = { 6.6146, 1.4486, 0.8 },
	Slam = { 8.4132, 1.26, 0.9 },
	Break = { 10.0232, 0.5822, 0.8 },
	PropHit = { 10.9554, 0.3419, 0.6 },
	Grab = { 11.6472, 0.22, 0.6 },
	GrabBreak = { 12.2172, 0.1647, 0.55 },
	Throw = { 12.7319, 0.4199, 0.55 },
	Jump = { 13.5018, 0.2, 0.35 },
	Land = { 14.0518, 0.42, 0.5 },
	Step1 = { 14.8217, 0.09, 0.22 },
	Step2 = { 15.2617, 0.09, 0.22 },
	Slide = { 15.7017, 0.598, 0.5 },
	Trip = { 16.6496, 0.38, 0.6 },
	GetUp = { 17.3796, 0.3999, 0.4 },
	Respawn = { 18.1295, 0.7991, 0.45 },
	Click = { 19.2786, 0.0402, 0.35 },
	Hover = { 19.6688, 0.0265, 0.12 },
	Tab = { 20.0452, 0.062, 0.35 },
	Open = { 20.4572, 0.3471, 0.35 },
	Close = { 21.1543, 0.2674, 0.3 },
	Tick = { 21.7717, 0.0395, 0.3 },
	RewardCommon = { 22.1613, 0.9875, 0.5 },
	RewardRare = { 23.4988, 1.1172, 0.55 },
	RewardEpic = { 24.9659, 1.272, 0.6 },
	RewardLegendary = { 26.5879, 1.8184, 0.7 },
	Points = { 28.7563, 0.3476, 0.35 },
	SpinEarned = { 29.4539, 0.9669, 0.55 },
	Error = { 30.7708, 0.2599, 0.3 },
	Purchase = { 31.3807, 0.9979, 0.55 },
	Toast = { 32.7286, 0.2575, 0.25 },
	Vote = { 33.3361, 0.3371, 0.4 },
	Bell = { 34.0231, 1.6472, 0.5 },
	Equip = { 36.0203, 0.11, 0.45 },
	Roll = { 36.4803, 0.6415, 0.45 },
	LockOn = { 37.4718, 0.1173, 0.3 },
	LockOff = { 37.9391, 0.0971, 0.25 },
}
Sfx.List = LIST

export type Options = {
	volume: number?, -- x the effect's own volume
	pitch: number?, -- playback speed (1 = as made)
	vary: number?, -- random pitch spread (0.06 = +-6%)
}

local MAX_PLAYING = 28 -- (a brawl can't drown everything in a wall of sound)
local playing = 0
local template: Sound
local group: SoundGroup
local uiGroup: SoundGroup
local holder: Folder
local lastPlayed: { [string]: number } = {}
local rng = Random.new()
local ready = false

local function ensure()
	if ready then
		return
	end
	ready = true
	group = Instance.new("SoundGroup")
	group.Name = "KD_Sfx"
	group.Volume = 1
	group.Parent = SoundService
	uiGroup = Instance.new("SoundGroup")
	uiGroup.Name = "KD_UiSfx"
	uiGroup.Volume = 1
	uiGroup.Parent = SoundService
	holder = Instance.new("Folder")
	holder.Name = "KD_Sfx"
	holder.Parent = SoundService
	template = Instance.new("Sound")
	template.Name = "KD_SfxTemplate"
	template.SoundId = Sfx.Asset
	template.PlaybackRegionsEnabled = true
	template.Parent = holder
end

-- Client, once: makes the sound template and starts loading the sprite.
function Sfx.Start()
	ensure()
	task.spawn(function()
		pcall(function()
			ContentProvider:PreloadAsync({ template })
		end)
	end)
end

local function make(name: string, opts: Options?, ui: boolean): (Sound?, number)
	ensure()
	local e = LIST[name]
	if not e or playing >= MAX_PLAYING then
		return nil, 0
	end
	-- the same effect twice within 30 ms is one sound (a burst of hits in one frame)
	local t = os.clock()
	if t - (lastPlayed[name] or -1) < 0.03 then
		return nil, 0
	end
	lastPlayed[name] = t
	local o: Options = opts or {}
	local s = template:Clone()
	s.Name = name
	s.PlaybackRegion = NumberRange.new(e[1], e[1] + e[2])
	s.Volume = e[3] * (o.volume or 1)
	local vary = o.vary or 0
	s.PlaybackSpeed = (o.pitch or 1) * (1 + (if vary > 0 then rng:NextNumber(-vary, vary) else 0))
	s.SoundGroup = if ui then uiGroup else group
	return s, e[2] / s.PlaybackSpeed
end

local function go(s: Sound, length: number, parent: Instance, extra: Instance?)
	s.Parent = parent
	s:Play()
	playing += 1
	task.delay(length + 0.05, function()
		playing -= 1
	end)
	Debris:AddItem(extra or s, length + 0.3)
end

-- An interface sound (heard flat, wherever the camera is).
function Sfx.Play(name: string, opts: Options?)
	local s, length = make(name, opts, true)
	if s then
		go(s, length, holder)
	end
end

local function spatial(s: Sound)
	s.RollOffMode = Enum.RollOffMode.InverseTapered
	s.RollOffMinDistance = 10
	s.RollOffMaxDistance = 160
end

-- A sound from a spot in the world.
function Sfx.At(name: string, pos: Vector3, opts: Options?)
	local cam = Workspace.CurrentCamera
	if cam and (cam.CFrame.Position - pos).Magnitude > 200 then
		return -- (too far away to hear anyway)
	end
	local s, length = make(name, opts, false)
	if not s then
		return
	end
	spatial(s)
	local a = Instance.new("Attachment")
	a.Name = "KD_SfxAt"
	a.WorldPosition = pos
	a.Parent = Workspace.Terrain
	s.Parent = a
	go(s, length, a, a)
end

-- A sound from a part (it travels with it).
function Sfx.On(name: string, part: BasePart, opts: Options?)
	local cam = Workspace.CurrentCamera
	if cam and (cam.CFrame.Position - part.Position).Magnitude > 200 then
		return
	end
	local s, length = make(name, opts, false)
	if not s then
		return
	end
	spatial(s)
	go(s, length, part)
end

-- The reward sound for a rarity ("Common", "Rare", "Epic", "Legendary").
function Sfx.Reward(rarity: string?)
	local name = `Reward{rarity or "Common"}`
	Sfx.Play(if LIST[name] then name else "RewardCommon")
end

return Sfx

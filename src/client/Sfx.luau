--!strict
-- Sound effects. Many are a slice of one uploaded "sound sprite" (tools/make_sfx.py made it from
-- scratch): a Sound plays its slice through Sound.PlaybackRegion, so forty-odd effects cost one
-- audio asset. The rest are recordings from Roblox's sound library (CLIPS): the hits, the steel
-- menu sounds, the dust off punches and the knockouts and kills, a few variants each where
-- repeats would show. An effect with recordings plays them, and its sprite slice (if it has one)
-- only when they won't load. A few are layers of others (LAYERS: the knockout and the kill).
-- Sfx.Play is heard flat (the interface), Sfx.At from a spot in the world and Sfx.On from a part
-- (it moves with it). An unknown name plays nothing.

local ContentProvider = game:GetService("ContentProvider")
local Debris = game:GetService("Debris")
local SoundService = game:GetService("SoundService")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

local Sfx = {}

Sfx.Asset = "rbxassetid://98166790582221"

-- name -> { start (s), length (s), volume }. Starts and lengths are tools/make_sfx.py's manifest
-- (the whole sprite, so it stays one list; names that also have CLIPS play those instead).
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

-- Recordings from Roblox's own licensed sound library (the ProSoundEffects uploads, free to use in
-- any experience): name -> variants { asset id, start (s), length (s), volume }. Each play picks
-- one at random; starts sit just before the attack, lengths cut the tail once it has died away
-- (the last moment fades: go), and volumes even them out: the menu sounds sit about as loud as the
-- sprite slices they replace, the dust about 9 dB under a punch.
local CLIPS: { [string]: { { number } } } = {
	-- The interface, in steel: switches, latches, lockers and an anvil.
	Hover = { -- one tooth of a small ratchet (every mouse-over, so barely there)
		{ 9116785547, 0.193, 0.03, 0.67 },
	},
	Select = { -- the tap of a small metal lid (a controller moving between buttons)
		{ 9116741873, 0.001, 0.08, 0.41 },
	},
	Click = { -- a big metal switch flipped
		{ 9119727134, 0.033, 0.13, 0.25 },
	},
	Tab = { -- a lighter industrial toggle
		{ 9120104199, 0.008, 0.12, 0.51 },
	},
	Open = { -- a door latch lifting, then catching
		{ 9116728376, 0.001, 0.36, 0.67 },
	},
	Close = { -- a steel locker door shutting
		{ 9116742347, 0.03, 0.3, 0.29 },
	},
	Back = { -- a mailbox's metal flap snapping shut (backing out with a controller)
		{ 9116436656, 0.641, 0.19, 0.37 },
	},
	Error = { -- a dull knock on a steel panel
		{ 9116703981, 0.175, 0.24, 0.86 },
	},
	Toast = { -- a small muted clink on an anvil
		{ 9125361862, 0, 0.23, 0.37 },
	},
	Equip = { -- a door latch dropping into place
		{ 9116605231, 0.576, 0.18, 0.55 },
	},
	Tick = { -- crank clicks (the spin reel passing a card; three so a fast run doesn't buzz)
		{ 9125626281, 0.262, 0.03, 1.14 },
		{ 9125626281, 0.689, 0.03, 0.92 },
		{ 9125626211, 0.757, 0.03, 0.86 },
	},
	Roll = { -- a lever cranked over until it clunks home (the spin starting)
		{ 9125626211, 0.227, 1.05, 0.75 },
	},
	-- Dry dirt and grit bursting and pattering down: laid over a punch that lands, so it is all
	-- hiss (nearly everything above 2 kHz, nothing ringing) and leaves the thump to the hit itself.
	Dust = {
		{ 9118675035, 0.128, 0.32, 0.88 },
		{ 9118675148, 0.526, 0.29, 1.26 },
		{ 9118675276, 0.63, 0.29, 0.95 },
		{ 9118675813, 0.352, 0.3, 1.66 },
	},
	-- Hits.
	PunchLight = { -- bare fist slaps
		{ 9113512867, 0, 0.6, 2.8 },
		{ 9113485307, 0.011, 0.5, 2.3 },
		{ 9113512874, 0.395, 0.396, 2.3 },
		{ 9113512738, 0.263, 0.336, 2.7 },
	},
	PunchHeavy = { -- "Punch Kit Beefy Hit"
		{ 9117969584, 0.013, 0.458, 0.85 },
		{ 9117969687, 0.006, 0.538, 0.88 },
		{ 9117969892, 0.021, 0.508, 0.7 },
		{ 9117970227, 0.005, 0.483, 0.72 },
	},
	PunchHead = { -- jaw and cheek hits
		{ 9113494499, 0, 0.39, 3.4 },
		{ 9113494383, 0, 0.408, 2.6 },
		{ 9113522919, 0, 0.428, 2.9 },
	},
	PunchKick = { -- leather boots into a stomach
		{ 9113530387, 0.152, 0.491, 4.2 },
		{ 9113531059, 0.585, 0.369, 3.0 },
		{ 9113531442, 0.621, 0.378, 3.7 },
	},
	PunchBlock = { -- a meaty thud on an arm
		{ 9116490173, 0.224, 0.533, 2.9 },
		{ 9116258806, 0, 0.589, 4.2 },
	},
	BodyThud = { -- a body hitting the floor hard
		{ 9113524242, 0.252, 1.0, 0.7 },
	},
	Shatter = { -- a window smashed: a crash and the glass raining down
		{ 9114590265, 0, 1.6, 2.6 },
		{ 9114590269, 0.22, 1.6, 2.3 },
		{ 9114590476, 0.33, 1.1, 0.8 },
	},
	GlassCrack = { -- a pane cracking (the first crack of a plate going)
		{ 9114590476, 0.33, 0.28, 0.6 },
	},
	-- Knockouts and kills: weight and no ring (they used to end on a bell). KnockOut and Kill
	-- lay these over each other (LAYERS).
	KOImpact = { -- a deep, dead thump: a big body blow
		{ 9114036511, 0.145, 0.5, 1.16 },
		{ 9113525391, 0.052, 0.3, 1.95 },
	},
	BodyDrop = { -- a body slammed flat on a wrestling mat
		{ 9113482032, 1.215, 0.5, 0.53 },
		{ 9113482129, 1.055, 0.45, 0.54 },
		{ 9113482136, 1.275, 0.32, 0.56 },
		{ 9113482136, 1.995, 0.45, 0.57 },
	},
	BoneCrack = { -- a crunch of bone
		{ 9113542363, 0.097, 0.15, 1.58 },
		{ 9113544221, 0.044, 0.155, 2.15 },
		{ 9113540587, 0.041, 0.127, 2.7 },
		{ 9113540757, 0.072, 0.16, 2.61 },
	},
}
Sfx.Clips = CLIPS

-- Sounds made of others laid over each other: { effect, delay (s), x volume, x pitch } each.
type Layer = { name: string, delay: number, volume: number, pitch: number }
local LAYERS: { [string]: { Layer } } = {
	-- out cold: the blow, then the body hitting the floor
	KnockOut = {
		{ name = "KOImpact", delay = 0, volume = 1, pitch = 1 },
		{ name = "BodyDrop", delay = 0.14, volume = 0.85, pitch = 1 },
	},
	-- dead: bone giving way under a deeper blow, then the body
	Kill = {
		{ name = "BoneCrack", delay = 0, volume = 1, pitch = 1 },
		{ name = "KOImpact", delay = 0, volume = 1, pitch = 0.82 },
		{ name = "BodyDrop", delay = 0.18, volume = 0.9, pitch = 0.94 },
	},
}
Sfx.Layers = LAYERS
local LAYER_GAP = 0.3 -- (s) a layered sound again this soon is the same event heard twice: once

-- An effect with recordings but no slice of its own uses this one's slice if they won't load.
local STANDIN: { [string]: string } = {
	KOImpact = "HitHeavy",
	BodyDrop = "Knockdown",
}

export type Options = {
	volume: number?, -- x the effect's own volume
	pitch: number?, -- playback speed (1 = as made)
	vary: number?, -- random pitch spread (0.06 = +-6%)
}

local MAX_PLAYING = 28 -- (a brawl can't drown everything in a wall of sound)
local FADE = 0.06 -- (s) a recording cut off mid-ring fades over its last moment instead of clicking
local playing = 0
local template: Sound
local group: SoundGroup
local uiGroup: SoundGroup
local holder: Folder
local lastPlayed: { [string]: number } = {}
local failed: { [number]: boolean } = {} -- recordings Roblox wouldn't give us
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

-- Client, once: makes the sound template and starts loading the sprite and every recording (once
-- each, however many variants share it). One that fails for good is noted, so its effect falls
-- back to the sprite instead of playing silence.
function Sfx.Start()
	ensure()
	local load: { Instance } = { template }
	local seen: { [number]: boolean } = {}
	for _, set in CLIPS do
		for _, clip in set do
			local id = clip[1]
			if not seen[id] then
				seen[id] = true
				local s = Instance.new("Sound")
				s.Name = `KD_Clip{id}`
				s.SoundId = `rbxassetid://{id}`
				s.Parent = holder
				table.insert(load, s)
			end
		end
	end
	task.spawn(function()
		pcall(function()
			ContentProvider:PreloadAsync(load, function(contentId: string, status: Enum.AssetFetchStatus)
				-- (only an outright failure: a slow load may still arrive)
				if status == Enum.AssetFetchStatus.Failure then
					local id = tonumber(string.match(contentId, "%d+$"))
					if id then
						failed[id] = true
					end
				end
			end)
		end)
	end)
end

-- One of an effect's recordings at random, skipping any that failed to load.
local function pick(set: { { number } }): { number }?
	local n = #set
	local first = rng:NextInteger(1, n)
	for k = 0, n - 1 do
		local clip = set[(first + k - 1) % n + 1]
		if not failed[clip[1]] then
			return clip
		end
	end
	return nil
end

-- The Sound for an effect, how long it plays (s) and whether it is a recording (cut off mid-sound).
local function make(name: string, opts: Options?, ui: boolean): (Sound?, number, boolean)
	ensure()
	-- one of its recordings, else its slice of the sprite
	local set = CLIPS[name]
	local clip = if set then pick(set) else nil
	local e = if clip then nil else LIST[name] or LIST[STANDIN[name] or ""]
	if not (e or clip) or playing >= MAX_PLAYING then
		return nil, 0, false
	end
	-- the same effect twice within 30 ms is one sound (a burst of hits in one frame)
	local t = os.clock()
	if t - (lastPlayed[name] or -1) < 0.03 then
		return nil, 0, false
	end
	lastPlayed[name] = t
	local o: Options = opts or {}
	local start, length, volume
	if clip then
		start, length, volume = clip[2], clip[3], clip[4]
	elseif e then
		start, length, volume = e[1], e[2], e[3]
	else
		return nil, 0, false
	end
	local s = template:Clone()
	s.Name = name
	if clip then
		s.SoundId = `rbxassetid://{clip[1]}`
	end
	s.PlaybackRegion = NumberRange.new(start, start + length)
	s.Volume = math.min(10, volume * (o.volume or 1))
	local vary = o.vary or 0
	s.PlaybackSpeed = math.clamp((o.pitch or 1) * (1 + (if vary > 0 then rng:NextNumber(-vary, vary) else 0)), 0.3, 3)
	s.SoundGroup = if ui then uiGroup else group
	return s, length / s.PlaybackSpeed, clip ~= nil
end

local function go(s: Sound, length: number, cut: boolean, parent: Instance, extra: Instance?)
	s.Parent = parent
	s:Play()
	if cut and length >= 0.1 then
		-- (the sprite's slices end in silence; a recording's tail is still ringing where it stops)
		local fade = math.min(FADE, length * 0.3)
		local info = TweenInfo.new(fade, Enum.EasingStyle.Linear, Enum.EasingDirection.Out, 0, false, length - fade)
		TweenService:Create(s, info, { Volume = 0 }):Play()
	end
	playing += 1
	task.delay(length + 0.05, function()
		playing -= 1
	end)
	Debris:AddItem(extra or s, length + 0.3)
end

-- A layered sound (LAYERS): each layer through `play` after its delay, options multiplied in.
-- False if `name` isn't one.
local layeredAt: { [string]: number } = {}
local function layered(name: string, opts: Options?, play: (string, Options) -> ()): boolean
	local layers = LAYERS[name]
	if not layers then
		return false
	end
	local t = os.clock()
	if t - (layeredAt[name] or -math.huge) < LAYER_GAP then
		return true
	end
	layeredAt[name] = t
	local o: Options = opts or {}
	for _, layer in layers do
		local lo: Options = {
			volume = (o.volume or 1) * layer.volume,
			pitch = (o.pitch or 1) * layer.pitch,
			vary = o.vary,
		}
		if layer.delay > 0 then
			task.delay(layer.delay, play, layer.name, lo)
		else
			play(layer.name, lo)
		end
	end
	return true
end

-- An interface sound (heard flat, wherever the camera is).
function Sfx.Play(name: string, opts: Options?)
	if layered(name, opts, Sfx.Play) then
		return
	end
	local s, length, cut = make(name, opts, true)
	if s then
		go(s, length, cut, holder)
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
	if layered(name, opts, function(n: string, o: Options)
		Sfx.At(n, pos, o)
	end) then
		return
	end
	local s, length, cut = make(name, opts, false)
	if not s then
		return
	end
	spatial(s)
	local a = Instance.new("Attachment")
	a.Name = "KD_SfxAt"
	a.WorldPosition = pos
	a.Parent = Workspace.Terrain
	s.Parent = a
	go(s, length, cut, a, a)
end

-- A sound from a part (it travels with it).
function Sfx.On(name: string, part: BasePart, opts: Options?)
	local cam = Workspace.CurrentCamera
	if cam and (cam.CFrame.Position - part.Position).Magnitude > 200 then
		return
	end
	if layered(name, opts, function(n: string, o: Options)
		Sfx.On(n, part, o)
	end) then
		return
	end
	local s, length, cut = make(name, opts, false)
	if not s then
		return
	end
	spatial(s)
	go(s, length, cut, part)
end

-- The reward sound for a rarity ("Common", "Rare", "Epic", "Legendary").
function Sfx.Reward(rarity: string?)
	local name = `Reward{rarity or "Common"}`
	Sfx.Play(if LIST[name] then name else "RewardCommon")
end

return Sfx

--!strict
-- Analytics funnels (shared/Funnels): logs them to Roblox's AnalyticsService, for the Creator
-- Dashboard's Funnels page. The onboarding funnel follows new players only (a profile with no
-- tutorial record), once per visit and always forwards; each recurring funnel runs one session at
-- a time per player, opened by its first step. Playtime is logged here, by the clock: a session
-- per visit, a step at each of Funnels.PlaytimeMinutes. The client reports what only it sees through the
-- Funnel remote: checked against Funnels.FromClient (or a tutorial step number), rate-limited, and
-- never able to go backwards or skip a session's first step. Logging never errors out of here.

local AnalyticsService = game:GetService("AnalyticsService")
local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Funnels = require(Shared.Funnels)
local Remotes = require(Shared.Remotes)

local ProfileService = require(script.Parent.ProfileService)
local RateLimiter = require(script.Parent.RateLimiter)

local Analytics = {}

type Session = { id: string, step: number, at: number }

local onboarding: { [Player]: number } = {} -- new players: the last onboarding step logged
local sessions: { [Player]: { [string]: Session } } = {}
local joinedAt: { [Player]: number } = {} -- (os.clock() when they joined: Playtime)
local warned = false

-- (for tests: what was logged, in order)
Analytics.Log = {} :: { { [string]: any } }
Analytics.Record = false

local function send(fn: () -> ())
	local ok, err = pcall(fn :: any)
	if not ok and not warned then
		warned = true
		warn(`[Analytics] logging failed: {err}`)
	end
end

-- The onboarding funnel's step `step` (1..#Funnels.Onboarding), if this player is a new one and
-- hasn't got that far yet.
function Analytics.Onboarding(player: Player, step: number)
	local last = onboarding[player]
	if last == nil or step <= last or step > #Funnels.Onboarding then
		return
	end
	onboarding[player] = step
	local name = Funnels.Onboarding[step]
	if Analytics.Record then
		table.insert(Analytics.Log, { player = player, funnel = "Onboarding", step = step, name = name })
	end
	send(function()
		AnalyticsService:LogOnboardingFunnelStepEvent(player, step, name)
	end)
end

-- A recurring funnel's step by name. The first step opens a new session; a later one counts only
-- inside an open session, once, after the steps before it. True if it was logged.
function Analytics.Step(player: Player, funnel: string, stepName: string): boolean
	local steps = Funnels.Recurring[funnel]
	local step = if steps then table.find(steps, stepName) else nil
	if not step then
		return false
	end
	local per = sessions[player]
	if not per then
		per = {}
		sessions[player] = per
	end
	local now = os.clock()
	local s = per[funnel]
	if step == 1 then
		s = { id = HttpService:GenerateGUID(false), step = 0, at = now }
		per[funnel] = s
	elseif not s or step <= s.step or now - s.at > Funnels.SessionTime then
		return false
	end
	local open = s :: Session
	open.step = step
	open.at = now
	if Analytics.Record then
		table.insert(Analytics.Log, { player = player, funnel = funnel, step = step, name = stepName, session = open.id })
	end
	send(function()
		AnalyticsService:LogFunnelStepEvent(player, funnel, open.id, step, stepName)
	end)
	return true
end

-- Playtime: `seconds` in the server so far. Each minute mark passed is logged once, in order.
function Analytics.Playtime(player: Player, seconds: number)
	local steps = Funnels.Recurring.Playtime
	for i, m in Funnels.PlaytimeMinutes do
		if seconds < m * 60 then
			break
		end
		Analytics.Step(player, "Playtime", steps[i + 1])
	end
end

local function joined(player: Player)
	if joinedAt[player] == nil then
		joinedAt[player] = os.clock()
		Analytics.Step(player, "Playtime", "Joined")
	end
end

-- What a client reported (the Funnel remote), if it's a step a client may report.
function Analytics.FromClient(player: Player, funnel: any, step: any)
	if not RateLimiter.Allow(player, "Funnel", 2, 8) or type(funnel) ~= "string" then
		return
	end
	if funnel == "Onboarding" then
		if type(step) == "number" and step == math.floor(step) and step >= 1 and step <= Funnels.TutorialSteps then
			Analytics.Onboarding(player, Funnels.TutorialFirst + step - 1)
		end
		return
	end
	local allowed = Funnels.FromClient[funnel]
	if type(step) == "string" and allowed and allowed[step] then
		Analytics.Step(player, funnel, step)
	end
end

-- A new player: follow their onboarding from step 1.
function Analytics.NewPlayer(player: Player)
	if onboarding[player] == nil then
		onboarding[player] = 0
		Analytics.Onboarding(player, 1)
	end
end

function Analytics.Start()
	ProfileService.OnLoaded(function(player, data)
		if data.tutorial == "" then
			Analytics.NewPlayer(player)
		end
	end)
	Remotes.Event("Funnel").OnServerEvent:Connect(Analytics.FromClient)
	Players.PlayerAdded:Connect(joined)
	for _, player in Players:GetPlayers() do
		joined(player)
	end
	Players.PlayerRemoving:Connect(function(player)
		onboarding[player] = nil
		sessions[player] = nil
		joinedAt[player] = nil
	end)
	task.spawn(function()
		while true do
			task.wait(10)
			local now = os.clock()
			for player, at in joinedAt do
				Analytics.Playtime(player, now - at)
			end
		end
	end)
end

return Analytics

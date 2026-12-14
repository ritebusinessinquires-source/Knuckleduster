--!strict
-- The analytics funnels (server/Analytics logs them; Creator Dashboard > Analytics > Funnels).
--   Onboarding  a new player's first visit, once: joining, the tutorial step by step, finishing it
--               and the first knockout in the arena. The tutorial's steps (client/Tutorial's STEPS,
--               in the same order) are reported by the client, by number; the rest the server sees.
--   Recurring   one session from each first step to its last: the Shop (opened, a purchase prompt,
--               bought), Moves (opened, spun, equipped) and the Skip Spin pass (offered on the spin
--               reel, prompted, bought).
-- A step is logged once per session and only after the ones before it. FromClient lists the
-- steps a client may report; the server logs the others itself.

local Funnels = {}

Funnels.Onboarding = {
	"Joined", -- 1 (a profile with no tutorial record: a new player)
	"Tutorial started", -- 2
	-- 3..12: the tutorial's steps, as client/Tutorial numbers them
	"Opened Moves",
	"Spun starter moves",
	"Equipped a move",
	"Swung a fist",
	"Locked on",
	"Jabbed",
	"Kicked",
	"Used their move",
	"Grabbed",
	"Flying kick",
	"Tutorial finished", -- 13
	"First knockout", -- 14 (in the arena: a player or a bot, not a dummy)
}
Funnels.TutorialFirst = 3 -- the Onboarding step of the tutorial's step 1
Funnels.TutorialSteps = 10
Funnels.TutorialDone = 13
Funnels.FirstKnockout = 14

Funnels.Recurring = {
	Shop = { "Opened", "Prompted", "Bought" },
	Moves = { "Opened", "Spun", "Equipped" },
	SkipSpin = { "Offered", "Prompted", "Bought" },
}

Funnels.FromClient = {
	Shop = { Opened = true, Prompted = true },
	Moves = { Opened = true },
	SkipSpin = { Offered = true, Prompted = true },
}

-- A session left this long (s) without a step is over: a later step starts nothing.
Funnels.SessionTime = 15 * 60

return Funnels

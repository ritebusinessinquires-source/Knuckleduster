--!strict
-- The analytics funnels (server/Analytics logs them; Creator Dashboard > Analytics > Funnels).
--   Onboarding  a new player's first visit, once: joining, the tutorial step by step, finishing it
--               and the first knockout in the arena. The tutorial's steps (client/Tutorial's STEPS,
--               in the same order) are reported by the client, by number; the rest the server sees.
--   Recurring   one session from each first step to its last: the Shop (opened, a purchase prompt,
--               bought), Moves (opened, spun, equipped) and the Skip Spin pass (offered on the spin
--               reel, prompted, bought); since build 61 also Playtime (one visit: how long players
--               stay, which is what makes a "highly engaged" player for Roblox's Kids and Select
--               evaluation), Fight (one life in the arena: in it, a hit landed, a knockdown, a
--               knockout, a killstreak of 3), MapVote (shown, voted), Build (opened, rolled, rolled
--               again) and Codes (opened, redeemed); since build 62 Daily (a reward waiting, on
--               joining or as the day turns over; the window shown; claimed).
-- A step is logged once per session and only after the ones before it (it may skip some: a
-- Cash purchase has no prompt). FromClient lists the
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
	Playtime = {}, -- (filled in below from PlaytimeMinutes)
	Fight = { "In the arena", "Landed a hit", "Knocked someone down", "Knocked someone out", "Killstreak of 3" },
	MapVote = { "Shown", "Voted" },
	Build = { "Opened", "Rolled", "Rolled again" },
	Codes = { "Opened", "Redeemed" },
	Daily = { "Offered", "Shown", "Claimed" },
}

Funnels.FromClient = {
	Shop = { Opened = true, Prompted = true },
	Moves = { Opened = true },
	SkipSpin = { Offered = true, Prompted = true },
	Build = { Opened = true },
	Codes = { Opened = true },
	Daily = { Shown = true },
}

-- A session left this long (s) without a step is over: a later step starts nothing.
Funnels.SessionTime = 15 * 60

-- Playtime's steps: "Joined", then each of these many minutes in the server (no two further apart
-- than SessionTime, or the visit's session would close between them).
Funnels.PlaytimeMinutes = { 1, 3, 5, 10, 15, 20, 30, 40, 50, 60 }
Funnels.Recurring.Playtime = { "Joined" }
for _, m in Funnels.PlaytimeMinutes do
	table.insert(Funnels.Recurring.Playtime, `{m} min`)
end

return Funnels

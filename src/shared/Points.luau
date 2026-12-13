--!strict
-- Points and killstreaks for downing someone, kept per life (they start again at 0 every time you
-- respawn). Knocking someone out is worth Config.Points.KnockOut, killing them Config.Points.Kill,
-- and a finishing hit to the head adds Config.Points.Headshot. Points are only a score: Move spins
-- come from killstreaks (putting fighters out - knocked out cold or killed - without going out
-- yourself): the Config.StreakFirst-th kill of a life is a Move spin, and every Config.StreakEvery
-- kills after it another (3, 5, 7...). (Levelling up is a Move spin too: ProfileService.)

local Config = require(script.Parent.Config)

local Points = {}

export type Line = { text: string, points: number }
export type Award = { title: string, lines: { Line }, points: number, life: number }

-- `kind`: "Kill" (they died) or "KnockOut" (knocked down or out cold). `life`: points this life
-- before this award.
function Points.Award(kind: string, headshot: boolean, life: number): Award
	local p = Config.Points
	local lines: { Line } = {}
	local total = 0
	if kind == "Kill" then
		table.insert(lines, { text = "Kill", points = p.Kill })
		total += p.Kill
	else
		table.insert(lines, { text = "Knock out", points = p.KnockOut })
		total += p.KnockOut
	end
	if headshot then
		table.insert(lines, { text = "Headshot", points = p.Headshot })
		total += p.Headshot
	end
	return {
		title = if kind == "Kill" then "KILLED" else "KNOCKED OUT",
		lines = lines,
		points = total,
		life = life + total,
	}
end

-- Move spins for reaching a streak of `kills` (the kill that made it): 1 at StreakFirst and at
-- every StreakEvery kills after, otherwise 0.
function Points.StreakSpins(kills: number): number
	local first, every = math.max(1, Config.StreakFirst), math.max(1, Config.StreakEvery)
	if kills < first then
		return 0
	end
	return if (kills - first) % every == 0 then 1 else 0
end

-- "3x KILLSTREAK" and friends, for the popups.
function Points.StreakName(kills: number): string
	return `{kills}x KILLSTREAK`
end

return Points

--!strict
-- Points for downing someone, kept per life (they start again at 0 every time you respawn).
-- Knocking someone out is worth Config.Points.KnockOut, killing them Config.Points.Kill, and a
-- finishing hit to the head adds Config.Points.Headshot. Every Config.PointsPerSpin points in a
-- life is a Move spin, given the moment the line is crossed.

local Config = require(script.Parent.Config)

local Points = {}

export type Line = { text: string, points: number }
export type Award = { title: string, lines: { Line }, points: number, spins: number, life: number }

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
	local per = math.max(1, Config.PointsPerSpin)
	local before = math.floor(life / per)
	local after = math.floor((life + total) / per)
	return {
		title = if kind == "Kill" then "KILLED" else "KNOCKED OUT",
		lines = lines,
		points = total,
		spins = after - before,
		life = life + total,
	}
end

return Points

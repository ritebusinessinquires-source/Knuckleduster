--!strict
-- The daily reward's streak, worked out from the day of the last claim (shared by the server,
-- which decides, and the client, which shows it). Days are whole UTC days since 1970.

local Config = require(script.Parent.Config)

local Daily = {}

Daily.DAY = 86400

-- The day number of the time `t` (os.time()).
function Daily.Today(t: number): number
	return t // Daily.DAY
end

-- Seconds from `t` until the next day starts.
function Daily.SecondsLeft(t: number): number
	return Daily.DAY - t % Daily.DAY
end

-- `last` the day of the last claim, `streak` the streak it made, `today` today's day number:
-- the streak today's claim makes (or made, if it's been claimed), and whether it can be claimed.
-- The day after a claim carries the streak on; any later day starts it again at 1.
function Daily.Status(last: number, streak: number, today: number): (number, boolean)
	-- (a claim on a later day than today: another server's clock ran a little ahead at midnight;
	-- it counts as had, so nothing is paid twice)
	if last >= today then
		return math.max(streak, 1), false
	elseif last == today - 1 and streak >= 1 then
		return streak + 1, true
	end
	return 1, true
end

-- Which of Config.DailyRewards a streak's day gets (1..7, then round again).
function Daily.Index(streak: number): number
	return (math.max(streak, 1) - 1) % #Config.DailyRewards + 1
end

function Daily.Reward(streak: number): { spins: number?, cash: number? }
	return Config.DailyRewards[Daily.Index(streak)]
end

return Daily

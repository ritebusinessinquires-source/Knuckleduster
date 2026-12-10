--!strict
-- Token-bucket rate limiter keyed by player and action.

local Players = game:GetService("Players")

local RateLimiter = {}

type Bucket = { tokens: number, last: number }
local buckets: { [Player]: { [string]: Bucket } } = {}

-- Returns true if the action is allowed. `rate` tokens refill per second up to `burst`.
function RateLimiter.Allow(player: Player, action: string, rate: number, burst: number): boolean
	local per = buckets[player]
	if not per then
		per = {}
		buckets[player] = per
	end
	local now = os.clock()
	local b = per[action]
	if not b then
		b = { tokens = burst, last = now }
		per[action] = b
	end
	b.tokens = math.min(burst, b.tokens + (now - b.last) * rate)
	b.last = now
	if b.tokens < 1 then
		return false
	end
	b.tokens -= 1
	return true
end

Players.PlayerRemoving:Connect(function(p)
	buckets[p] = nil
end)

return RateLimiter

-- Minimal Roblox shim so the pure shared modules can run under plain Luau (tests only).
local Vector3 = {}
Vector3.__index = function(v, k)
	if k == "Magnitude" then
		return math.sqrt(v.X * v.X + v.Y * v.Y + v.Z * v.Z)
	elseif k == "Unit" then
		local m = math.sqrt(v.X * v.X + v.Y * v.Y + v.Z * v.Z)
		return Vector3.new(v.X / m, v.Y / m, v.Z / m)
	end
	return rawget(Vector3, k)
end
function Vector3.new(x, y, z)
	return setmetatable({ X = x or 0, Y = y or 0, Z = z or 0 }, Vector3)
end
function Vector3.__add(a, b) return Vector3.new(a.X + b.X, a.Y + b.Y, a.Z + b.Z) end
function Vector3.__sub(a, b) return Vector3.new(a.X - b.X, a.Y - b.Y, a.Z - b.Z) end
function Vector3.__mul(a, b)
	if type(b) == "number" then return Vector3.new(a.X * b, a.Y * b, a.Z * b) end
	return Vector3.new(a.X * b.X, a.Y * b.Y, a.Z * b.Z)
end
function Vector3.__div(a, b) return Vector3.new(a.X / b, a.Y / b, a.Z / b) end
function Vector3.__unm(a) return Vector3.new(-a.X, -a.Y, -a.Z) end
function Vector3:Dot(b) return self.X * b.X + self.Y * b.Y + self.Z * b.Z end
function Vector3:Cross(b)
	return Vector3.new(self.Y * b.Z - self.Z * b.Y, self.Z * b.X - self.X * b.Z, self.X * b.Y - self.Y * b.X)
end
function Vector3.__eq(a, b) return a.X == b.X and a.Y == b.Y and a.Z == b.Z end
function Vector3.__tostring(a) return string.format("(%g, %g, %g)", a.X, a.Y, a.Z) end
function Vector3:Lerp(b, t) return Vector3.new(self.X + (b.X - self.X) * t, self.Y + (b.Y - self.Y) * t, self.Z + (b.Z - self.Z) * t) end

Vector3.zero = Vector3.new(0, 0, 0)

local Vector2 = {}
Vector2.__index = function(v, k)
	if k == "Magnitude" then
		return math.sqrt(v.X * v.X + v.Y * v.Y)
	elseif k == "Unit" then
		local m = math.sqrt(v.X * v.X + v.Y * v.Y)
		return Vector2.new(v.X / m, v.Y / m)
	end
	return rawget(Vector2, k)
end
function Vector2.new(x, y)
	return setmetatable({ X = x or 0, Y = y or 0 }, Vector2)
end
function Vector2.__add(a, b) return Vector2.new(a.X + b.X, a.Y + b.Y) end
function Vector2.__sub(a, b) return Vector2.new(a.X - b.X, a.Y - b.Y) end
function Vector2.__mul(a, b)
	if type(b) == "number" then return Vector2.new(a.X * b, a.Y * b) end
	return Vector2.new(a.X * b.X, a.Y * b.Y)
end
function Vector2.__div(a, b) return Vector2.new(a.X / b, a.Y / b) end
function Vector2.__unm(a) return Vector2.new(-a.X, -a.Y) end
function Vector2.__eq(a, b) return a.X == b.X and a.Y == b.Y end
function Vector2.__tostring(a) return string.format("(%g, %g)", a.X, a.Y) end
function Vector2:Dot(b) return self.X * b.X + self.Y * b.Y end
function Vector2:Lerp(b, t) return Vector2.new(self.X + (b.X - self.X) * t, self.Y + (b.Y - self.Y) * t) end
Vector2.zero = Vector2.new(0, 0)

local function typeof_(v)
	if type(v) == "table" and getmetatable(v) == Vector3 then return "Vector3" end
	if type(v) == "table" and getmetatable(v) == Vector2 then return "Vector2" end
	return type(v)
end

-- just enough CFrame for modules that build constants at load time and compose body
-- transforms (values aren't tracked: pose tests only look at joint angles)
local CF = {}
CF.__index = CF
CF.__mul = function() return setmetatable({}, CF) end
function CF.Lerp() return setmetatable({}, CF) end
local CFrame = { identity = setmetatable({}, CF) }
function CFrame.new() return setmetatable({}, CF) end
function CFrame.Angles() return setmetatable({}, CF) end

-- just enough Color3 for modules that keep colour constants
local Color3 = {}
function Color3.new(r, g, b) return { R = r or 0, G = g or 0, B = b or 0 } end
function Color3.fromRGB(r, g, b) return Color3.new((r or 0) / 255, (g or 0) / 255, (b or 0) / 255) end

local root = ...
local cache = {}
local function makeScript(dir, name)
	local node = { __dir = dir, __name = name or nil }
	return setmetatable(node, {
		__index = function(t, k)
			if k == "Parent" then
				return makeScript(dir:match("^(.*)/[^/]+$") or dir, nil)
			end
			if rawget(t, "__name") == nil then
				return makeScript(dir .. "/" .. k, k)
			end
			return nil
		end,
	})
end
local function req(s)
	local path = s.__dir .. ".luau"
	if cache[path] ~= nil then return cache[path] end
	local env = setmetatable({ script = makeScript(s.__dir, s.__name), require = req, Vector3 = Vector3, Vector2 = Vector2, CFrame = CFrame, Color3 = Color3, typeof = typeof_ }, { __index = _G })
	local f = loadmodule(path, env)
	local r = f()
	cache[path] = r
	return r
end
return { require = function(name) return req(makeScript(root .. "/" .. name, name)) end, Vector3 = Vector3, Vector2 = Vector2 }

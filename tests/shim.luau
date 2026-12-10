-- Minimal Roblox shim so the pure shared modules can run under plain Luau (tests only).
local Vector3 = {}
Vector3.__index = Vector3
function Vector3.new(x, y, z)
	return setmetatable({ X = x or 0, Y = y or 0, Z = z or 0 }, Vector3)
end
function Vector3.__add(a, b) return Vector3.new(a.X + b.X, a.Y + b.Y, a.Z + b.Z) end
function Vector3.__sub(a, b) return Vector3.new(a.X - b.X, a.Y - b.Y, a.Z - b.Z) end
function Vector3.__mul(a, b)
	if type(b) == "number" then return Vector3.new(a.X * b, a.Y * b, a.Z * b) end
	return Vector3.new(a.X * b.X, a.Y * b.Y, a.Z * b.Z)
end
function Vector3.__eq(a, b) return a.X == b.X and a.Y == b.Y and a.Z == b.Z end
function Vector3.__tostring(a) return string.format("(%g, %g, %g)", a.X, a.Y, a.Z) end
function Vector3:Lerp(b, t) return Vector3.new(self.X + (b.X - self.X) * t, self.Y + (b.Y - self.Y) * t, self.Z + (b.Z - self.Z) * t) end

local function typeof_(v)
	if type(v) == "table" and getmetatable(v) == Vector3 then return "Vector3" end
	return type(v)
end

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
	local env = setmetatable({ script = makeScript(s.__dir, s.__name), require = req, Vector3 = Vector3, typeof = typeof_ }, { __index = _G })
	local f = loadmodule(path, env)
	local r = f()
	cache[path] = r
	return r
end
return { require = function(name) return req(makeScript(root .. "/" .. name, name)) end, Vector3 = Vector3 }

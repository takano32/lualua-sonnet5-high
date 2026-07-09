-- metamethods: __index, __newindex, __call, __tostring, arithmetic, __eq, __lt, __concat, __len
local Vector = {}
Vector.__index = Vector
Vector.__add = function(a, b) return setmetatable({x=a.x+b.x, y=a.y+b.y}, Vector) end
Vector.__eq = function(a, b) return a.x == b.x and a.y == b.y end
Vector.__tostring = function(v) return "(" .. v.x .. ", " .. v.y .. ")" end
Vector.__lt = function(a, b) return (a.x^2+a.y^2) < (b.x^2+b.y^2) end
Vector.__len = function(v) return 2 end
Vector.__concat = function(a, b) return tostring(a) .. tostring(b) end

local v1 = setmetatable({x=1, y=2}, Vector)
local v2 = setmetatable({x=3, y=4}, Vector)
print(tostring(v1 + v2))
print(v1 == setmetatable({x=1,y=2}, Vector))
print(v1 < v2)
print(#v1)
print(v1 .. v2)

local logged = {}
local proxy = setmetatable({}, {
  __index = function(t, k) return "default:" .. k end,
  __newindex = function(t, k, v) logged[#logged+1] = k .. "=" .. tostring(v); rawset(t, k, v) end,
})
print(proxy.missing)
proxy.foo = 42
print(rawget(proxy, "foo"), logged[1])

local callable = setmetatable({}, { __call = function(self, x) return x * 2 end })
print(callable(21))

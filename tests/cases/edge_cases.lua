-- goto out of nested blocks, varargs edge cases, string edge cases
do
  local i = 1
  ::top::
  if i <= 3 then
    do
      io.write(i, " ")
    end
    i = i + 1
    goto top
  end
end
print()

local function f(...)
  return select("#", ...), ...
end
print(f())
print(f(1, nil, 3))

local function g(a, ...)
  local t = {...}
  return a, #t
end
print(g(1,2,3,4))

print(string.rep("ab", 3, "-"))
print(("%q"):format('he said "hi"\n'))
print([[
multi
line]])
print([==[ has ]] inside ]==])

local mt = { __tostring = function() return "CUSTOM" end }
local obj = setmetatable({}, mt)
print(obj)
print(tostring(obj))
print("val: " .. tostring(obj))

local n1, n2 = 10, 3
print(n1 // n2, n1 % n2, -n1 // n2, -n1 % n2)
print(1 & 3, 1 | 4, 5 ~ 1, 1 << 4, 256 >> 4, ~0)

-- each loop iteration gets a fresh local (Lua 5.4+ semantics)
local fns = {}
for i = 1, 3 do
  fns[i] = function() return i end
end
print(fns[1](), fns[2](), fns[3]())

local fns2 = {}
local i = 1
while i <= 3 do
  local captured = i
  fns2[i] = function() return captured end
  i = i + 1
end
print(fns2[1](), fns2[2](), fns2[3]())

-- shadowing
local x = 1
do
  local x = 2
  do
    local x = 3
    print(x)
  end
  print(x)
end
print(x)

-- recursion depth sanity (tree-walking interpreters trade call depth for
-- simplicity; a few thousand levels should still work fine)
local function count(n)
  if n <= 0 then return 0 end
  return 1 + count(n - 1)
end
print(count(3000))

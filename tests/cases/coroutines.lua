local function gen(n)
  return coroutine.wrap(function()
    for i = 1, n do
      coroutine.yield(i * i)
    end
  end)
end

for v in gen(5) do io.write(v, " ") end
print()

local co = coroutine.create(function(a, b)
  print("start", a, b)
  local x = coroutine.yield(a + b)
  print("resumed with", x)
  return "done"
end)
print(coroutine.resume(co, 1, 2))
print(coroutine.resume(co, 100))
print(coroutine.status(co))

local co2 = coroutine.create(function() error("boom in coroutine") end)
print(coroutine.resume(co2))
print(coroutine.resume(co2))

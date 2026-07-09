-- if/while/repeat/for/break/goto
local function classify(n)
  if n < 0 then return "neg"
  elseif n == 0 then return "zero"
  else return "pos"
  end
end
print(classify(-1), classify(0), classify(5))

local i = 0
while i < 5 do
  i = i + 1
  if i == 3 then goto continue end
  io.write(i, " ")
  ::continue::
end
print()

local j = 0
repeat
  j = j + 1
until j >= 3
print("j", j)

for k = 1, 10, 2 do io.write(k, " ") end
print()

for k = 10, 1, -3 do io.write(k, " ") end
print()

local sum = 0
for k = 1, 100 do
  if k > 10 then break end
  sum = sum + k
end
print("sum", sum)

local t = {10,20,30,40}
local total = 0
for i, v in ipairs(t) do total = total + v end
print("total", total)

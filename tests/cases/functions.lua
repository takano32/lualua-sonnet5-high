-- closures, varargs, multiple returns, methods
local function multi() return 1, 2, 3 end
print(multi())
local a, b, c, d = multi()
print(a, b, c, d)
print((multi()))
local t = { multi(), multi() }
print(#t)

local function sum(...)
  local s = 0
  for _, v in ipairs({...}) do s = s + v end
  return s, select("#", ...)
end
print(sum(1,2,3,4))

local function makeAccount(balance)
  local self = {}
  function self.deposit(amount) balance = balance + amount end
  function self.balance() return balance end
  return self
end
local acc = makeAccount(100)
acc.deposit(50)
print(acc.balance())

-- OOP-style method dispatch via metatables
local Animal = {}
Animal.__index = Animal
function Animal.new(name) return setmetatable({name=name}, Animal) end
function Animal:speak() return self.name .. " makes a sound" end

local Dog = setmetatable({}, {__index = Animal})
Dog.__index = Dog
function Dog.new(name) return setmetatable({name=name}, Dog) end
function Dog:speak() return self.name .. " barks" end

local a1 = Animal.new("Cat")
local d1 = Dog.new("Rex")
print(a1:speak())
print(d1:speak())

-- recursive local function
local function fib(n)
  if n < 2 then return n end
  return fib(n-1) + fib(n-2)
end
print(fib(10))

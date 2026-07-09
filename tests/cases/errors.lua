-- error handling: pcall, xpcall, error with non-string values, nested pcall
local ok, err = pcall(function() error("simple message") end)
print(ok, err)

local ok2, err2 = pcall(function() error({code=42}) end)
print(ok2, type(err2), err2.code)

local ok3, err3 = pcall(function() return (nil)() end)
print(ok3, err3)

local ok4, err4 = pcall(function() return (nil).x end)
print(ok4, err4)

local ok5, a, b = pcall(function() return 1, 2 end)
print(ok5, a, b)

local function handler(e) return "handled: " .. tostring(e) end
local ok6, res6 = xpcall(function() error("oops") end, handler)
print(ok6, res6)

local ok7 = pcall(function()
  local ok_inner, err_inner = pcall(function() error("inner") end)
  print("inner", ok_inner, err_inner)
  error("outer")
end)
print("outer", ok7)

print(pcall(assert, false, "custom assert message"))
print(pcall(assert, nil))

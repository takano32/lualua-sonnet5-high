-- literals, arithmetic, strings
print(1, 1.5, -3, 2^10, 7 % 3, 7 // 2, 7.0 // 2)
print("a" .. "b" .. 1 .. 2.5)
print(1 == 1.0, "1" == 1, 1 < 2, 2 <= 2, "a" < "b")
print(not nil, not false, not 0, not "")
print(nil and 1, false and 1, 1 and 2, nil or 1, 1 or 2)
print(#"hello", #({1,2,3}))
print(0x1F, 1e3, .5)
local a, b, c = 1, 2
print(a, b, c)
a, b = b, a
print(a, b)

-- string/table/math library
print(string.format("%d-%s-%5.2f", 3, "x", 1.5))
print(("Hello"):upper(), ("Hello"):lower(), #"Hello")
print(string.sub("hello world", 1, 5))
print(string.find("hello world", "wor"))
print(string.match("key=value", "(%w+)=(%w+)"))
print(string.gsub("hello world", "o", "0"))
for w in string.gmatch("one two three", "%a+") do io.write(w, "|") end
print()

local t = {5, 3, 1, 4, 2}
table.sort(t)
print(table.concat(t, ","))
table.sort(t, function(a,b) return a > b end)
print(table.concat(t, ","))
table.insert(t, 99)
table.insert(t, 1, -1)
print(table.concat(t, ","))
print(table.remove(t))
print(table.remove(t, 1))
print(table.concat(t, ","))

print(math.floor(3.7), math.ceil(3.2), math.abs(-5), math.max(1,5,3), math.min(1,5,3))
print(math.type(1), math.type(1.0), math.type("1"))
print(math.huge > 1e300)

local packed = table.pack(1,2,3)
print(packed.n, packed[1], packed[2], packed[3])
print(table.unpack({10,20,30}))

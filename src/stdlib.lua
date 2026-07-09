-- lualua: the Lua standard library, written in Lua on top of interpreter.lua.
--
-- Where a library function is purely a primitive data operation (string
-- byte-slicing, pattern matching, math, raw table storage, OS/IO access),
-- it is implemented by delegating to the host Lua library -- the host *is*
-- a real Lua runtime, so its `string`, `math` and `os` libraries already
-- implement exactly the semantics the Lua manual specifies. Where a
-- function is part of the *language* (equality/ordering, metatable
-- protocol, error propagation, iteration protocol), it goes through the
-- interpreter so user-level metamethods and lualua's own semantics apply.

local M = {}

function M.install(interp)
  local G = interp.G
  local truthy = interp.truthy

  local function argerror(n, fname, msg)
    interp.raise(interp:where(1) .. "bad argument #" .. n .. " to '" .. fname .. "' (" .. msg .. ")")
  end

  local function checkType(v, expected, n, fname)
    if type(v) ~= expected then
      argerror(n, fname, expected .. " expected, got " .. (v == nil and "no value" or type(v)))
    end
  end

  --------------------------------------------------------------------
  -- Base library
  --------------------------------------------------------------------

  G._G = G
  G._VERSION = "Lua 5.4"

  G.print = function(...)
    local n = select("#", ...)
    local out = {}
    for i = 1, n do
      out[i] = interp:tostring((select(i, ...)))
    end
    io.write(table.concat(out, "\t"), "\n")
  end

  G.type = function(...)
    if select("#", ...) < 1 then argerror(1, "type", "value expected") end
    local v = ...
    return type(v)
  end

  G.tostring = function(...)
    local v = ...
    return interp:tostring(v)
  end

  G.tonumber = function(v, base)
    if base ~= nil then
      checkType(v, "string", 1, "tonumber")
      checkType(base, "number", 2, "tonumber")
      return tonumber(v, math.tointeger(base) or base)
    end
    return interp.tonum(v)
  end

  G.ipairs = function(t)
    if t == nil then argerror(1, "ipairs", "table expected, got no value") end
    local function iter(tbl, i)
      i = i + 1
      local v = interp:index(tbl, i, 0)
      if v == nil then return nil end
      return i, v
    end
    return iter, t, 0
  end

  local function rawnext(t, k)
    checkType(t, "table", 1, "next")
    return next(t, k)
  end
  G.next = rawnext

  G.pairs = function(t)
    local h = interp:getMetamethod(t, "__pairs")
    if h then
      local r = interp:callValue(h, { t, n = 1 }, 0)
      return table.unpack(r, 1, r.n)
    end
    checkType(t, "table", 1, "pairs")
    return rawnext, t, nil
  end

  G.rawget = function(t, k)
    checkType(t, "table", 1, "rawget")
    return rawget(t, k)
  end
  G.rawset = function(t, k, v)
    checkType(t, "table", 1, "rawset")
    rawset(t, k, v)
    return t
  end
  G.rawequal = function(a, b) return rawequal(a, b) end
  G.rawlen = function(v)
    if type(v) == "table" then return rawlen(v) end
    if type(v) == "string" then return #v end
    argerror(1, "rawlen", "table or string expected")
  end

  G.setmetatable = function(t, mt)
    checkType(t, "table", 1, "setmetatable")
    if mt ~= nil and type(mt) ~= "table" then
      argerror(2, "setmetatable", "nil or table expected")
    end
    local old = getmetatable(t)
    if old and rawget(old, "__metatable") ~= nil then
      interp.raise(interp:where(1) .. "cannot change a protected metatable")
    end
    setmetatable(t, mt)
    return t
  end

  G.getmetatable = function(t)
    local mt = interp:getMetatable(t)
    if not mt then return nil end
    local protect = rawget(mt, "__metatable")
    if protect ~= nil then return protect end
    return mt
  end

  G.assert = function(...)
    local n = select("#", ...)
    if n == 0 then argerror(1, "assert", "value expected") end
    local v = ...
    if v == nil or v == false then
      local msg
      if n >= 2 then
        msg = (select(2, ...))
      else
        msg = "assertion failed!"
      end
      interp.raise(msg)
    end
    return ...
  end

  G.error = function(msg, level)
    level = level == nil and 1 or level
    if type(msg) == "string" and level > 0 then
      msg = interp:where(level) .. msg
    end
    interp.raise(msg)
  end

  -- Frames left dangling by callees that errored out (see the comment in
  -- makeClosure in interpreter.lua) must be trimmed back to where they
  -- stood before the call, since this is where the Lua-level error is
  -- actually caught.
  local function truncateFrames(savedDepth)
    local frames = interp:currentFrames()
    for i = #frames, savedDepth + 1, -1 do frames[i] = nil end
  end

  G.pcall = function(f, ...)
    if f == nil then argerror(1, "pcall", "value expected") end
    local savedDepth = #interp:currentFrames()
    local packed = table.pack(pcall(f, ...))
    if packed[1] then
      return table.unpack(packed, 1, packed.n)
    end
    truncateFrames(savedDepth)
    local err = packed[2]
    if interp.isLuaError(err) then return false, err.value end
    return false, tostring(err)
  end

  G.xpcall = function(f, handler, ...)
    local savedDepth = #interp:currentFrames()
    local packed = table.pack(pcall(f, ...))
    if packed[1] then
      return table.unpack(packed, 1, packed.n)
    end
    local err = packed[2]
    local rawErr = interp.isLuaError(err) and err.value or tostring(err)
    local hres = interp:callValue(handler, { rawErr, n = 1 }, 0)
    truncateFrames(savedDepth)
    return false, table.unpack(hres, 1, hres.n)
  end

  G.select = function(n, ...)
    if n == "#" then return select("#", ...) end
    checkType(n, "number", 1, "select")
    return select(n, ...)
  end

  G.unpack = function(t, i, j)
    checkType(t, "table", 1, "unpack")
    return table.unpack(t, i or 1, j or #t)
  end

  --------------------------------------------------------------------
  -- module loading (minimal `require`)
  --------------------------------------------------------------------

  local loaded = {}
  G.package = { loaded = loaded, path = "./?.lua" }
  G.require = function(name)
    checkType(name, "string", 1, "require")
    if loaded[name] ~= nil then return loaded[name] end
    local path = name:gsub("%.", "/") .. ".lua"
    local f = io.open(path, "r")
    if not f then
      interp.raise("module '" .. name .. "' not found:\n\tno file '" .. path .. "'")
    end
    local src = f:read("a")
    f:close()
    local chunk = interp:load(src, path)
    local result = chunk(name)
    if result == nil then result = true end
    loaded[name] = result
    return result
  end

  --------------------------------------------------------------------
  -- string library (also serves as the metatable __index for strings)
  --------------------------------------------------------------------

  local strlib = interp.stringLib
  for _, k in ipairs({ "len", "sub", "upper", "lower", "rep", "reverse",
                        "byte", "char", "format", "find", "match", "gmatch", "gsub" }) do
    strlib[k] = string[k]
  end
  G.string = strlib

  --------------------------------------------------------------------
  -- table library
  --------------------------------------------------------------------

  local tbl = {}
  G.table = tbl

  tbl.insert = function(t, a, b)
    checkType(t, "table", 1, "insert")
    local n = #t
    if b == nil then
      t[n + 1] = a
    else
      local pos, val = a, b
      if pos < 1 or pos > n + 1 then argerror(2, "insert", "position out of bounds") end
      for i = n + 1, pos + 1, -1 do t[i] = t[i - 1] end
      t[pos] = val
    end
  end

  tbl.remove = function(t, pos)
    checkType(t, "table", 1, "remove")
    local n = #t
    if pos == nil then pos = n end
    if n == 0 then return nil end
    if pos < 1 or pos > n + 1 then argerror(2, "remove", "position out of bounds") end
    local val = t[pos]
    for i = pos, n - 1 do t[i] = t[i + 1] end
    t[n] = nil
    return val
  end

  tbl.concat = function(t, sep, i, j)
    checkType(t, "table", 1, "concat")
    sep = sep or ""
    i = i or 1
    j = j or #t
    local parts = {}
    for k = i, j do
      local v = t[k]
      if type(v) == "number" then
        parts[#parts + 1] = interp.numToString(v)
      elseif type(v) == "string" then
        parts[#parts + 1] = v
      else
        interp.raise(interp:where(1) .. "invalid value (" .. type(v) .. ") at index " .. k .. " in table for 'concat'")
      end
    end
    return table.concat(parts, sep)
  end

  tbl.sort = function(t, comp)
    checkType(t, "table", 1, "sort")
    if comp then
      table.sort(t, function(a, b) return truthy(interp:call1(comp, a, b)) end)
    else
      table.sort(t, function(a, b) return interp:lt(a, b, 0) end)
    end
  end

  tbl.pack = function(...)
    return table.pack(...)
  end

  tbl.unpack = G.unpack

  --------------------------------------------------------------------
  -- math library
  --------------------------------------------------------------------

  local m = {}
  G.math = m
  for _, k in ipairs({ "pi", "huge", "maxinteger", "mininteger" }) do m[k] = math[k] end
  for _, k in ipairs({ "abs", "ceil", "floor", "sqrt", "sin", "cos", "tan",
                        "asin", "acos", "atan", "exp", "log", "fmod", "modf",
                        "max", "min", "random", "randomseed", "ult" }) do
    m[k] = math[k]
  end
  m.tointeger = function(v)
    if type(v) ~= "number" then return nil end
    return math.tointeger(v)
  end
  m.type = function(v)
    if type(v) ~= "number" then return nil end
    return math.type(v)
  end

  --------------------------------------------------------------------
  -- coroutine library
  --
  -- Our closures are plain host functions, so the host's real (stackful)
  -- coroutines work transparently: coroutine.create(f) just spins up a
  -- host thread running our closure, and coroutine.yield inside Lua code
  -- is an ordinary call to a host function that performs a genuine yield.
  --------------------------------------------------------------------

  local co = {}
  G.coroutine = co
  co.create = coroutine.create
  co.status = coroutine.status
  co.isyieldable = coroutine.isyieldable
  co.running = coroutine.running
  co.yield = coroutine.yield
  co.close = coroutine.close

  local function unwrapCoError(err)
    if interp.isLuaError(err) then return err.value end
    return err
  end

  co.resume = function(c, ...)
    local packed = table.pack(coroutine.resume(c, ...))
    if packed[1] then return table.unpack(packed, 1, packed.n) end
    return false, unwrapCoError(packed[2])
  end

  co.wrap = function(f)
    local c = coroutine.create(f)
    return function(...)
      local packed = table.pack(coroutine.resume(c, ...))
      if packed[1] then return table.unpack(packed, 2, packed.n) end
      interp.raise(unwrapCoError(packed[2]))
    end
  end

  --------------------------------------------------------------------
  -- os / io (minimal)
  --------------------------------------------------------------------

  G.os = {
    time = os.time, clock = os.clock, date = os.date,
    difftime = os.difftime, getenv = os.getenv,
  }

  G.io = {
    write = function(...)
      local n = select("#", ...)
      for i = 1, n do
        local v = (select(i, ...))
        io.write(type(v) == "number" and interp.numToString(v) or v)
      end
    end,
    read = io.read,
  }
end

return M

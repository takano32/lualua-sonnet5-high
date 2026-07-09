-- lualua: a tree-walking Lua interpreter, written in Lua.
--
-- Design: Lua values are represented directly as host Lua values (nil,
-- boolean, number and string map 1:1; a Lua table is a host table; a Lua
-- function/closure is a host function). This lets the interpreter reuse the
-- host runtime for primitive data operations (arithmetic on numbers, raw
-- table storage, string bytes) while *this* module implements the actual
-- language semantics: lexical scoping and closures, control flow (including
-- goto/label), metatables, coercion rules, multiple return values/varargs,
-- and error propagation.

local Parser = require("src.parser")

local Interp = {}
Interp.__index = Interp

local unpack = table.unpack

--------------------------------------------------------------------------
-- Value helpers
--------------------------------------------------------------------------

local function luatype(v)
  return type(v)
end

local function truthy(v)
  return v ~= nil and v ~= false
end

local function tonum(v)
  local t = type(v)
  if t == "number" then return v end
  if t == "string" then return tonumber(v) end
  return nil
end

-- Lua's tostring() formatting for numbers (matches host, since host is Lua).
local function numToString(n)
  if math.type and math.type(n) == "integer" then
    return tostring(n)
  end
  if n ~= n then return "nan" end
  if n == math.huge then return "inf" end
  if n == -math.huge then return "-inf" end
  local s = string.format("%.14g", n)
  if not s:find("[%.eEnN]") then s = s .. ".0" end
  return s
end
Interp.numToString = numToString

--------------------------------------------------------------------------
-- Errors
--------------------------------------------------------------------------

local LuaError = {}
LuaError.__index = LuaError
Interp.LuaError = LuaError

local function luaError(value, traceback)
  error(setmetatable({ value = value, traceback = traceback }, LuaError), 0)
end
Interp.raise = luaError

local function isLuaError(e)
  return type(e) == "table" and getmetatable(e) == LuaError
end
Interp.isLuaError = isLuaError

function Interp:runtimeError(line, msg)
  local where = self.chunkname .. ":" .. tostring(line) .. ": "
  luaError(where .. msg)
end

-- Mirrors Lua's luaL_where: the source position `level` call frames up from
-- the currently executing statement ("" if unavailable). Frame stacks are
-- kept per-coroutine so yielding/resuming across threads (see the
-- `coroutine` library, which delegates to the host's real coroutines)
-- doesn't corrupt position tracking.
function Interp:currentFrames()
  local co = coroutine.running()
  local frames = self.framesByThread[co]
  if not frames then
    frames = {}
    self.framesByThread[co] = frames
  end
  return frames
end

function Interp:where(level)
  level = level or 1
  local frames = self:currentFrames()
  local frame = frames[#frames - (level - 1)]
  if frame then return self.chunkname .. ":" .. frame.line .. ": " end
  return ""
end

--------------------------------------------------------------------------
-- Metatables
--------------------------------------------------------------------------

function Interp:getMetatable(v)
  if type(v) == "table" then
    return getmetatable(v)
  elseif type(v) == "string" then
    return self.stringMeta
  end
  return nil
end

function Interp:getMetamethod(v, name)
  local mt = self:getMetatable(v)
  if mt then return rawget(mt, name) end
  return nil
end

--------------------------------------------------------------------------
-- Calling values
--------------------------------------------------------------------------

-- args: array-like table with .n field (table.pack style). Returns a
-- table.pack-style result.
function Interp:callValue(fn, args, line)
  if type(fn) == "function" then
    return table.pack(fn(unpack(args, 1, args.n or #args)))
  elseif type(fn) == "table" then
    local h = self:getMetamethod(fn, "__call")
    if h then
      local newArgs = { fn }
      local n = args.n or #args
      for i = 1, n do newArgs[i + 1] = args[i] end
      newArgs.n = n + 1
      return self:callValue(h, newArgs, line)
    end
  end
  self:runtimeError(line or 0, "attempt to call a " .. luatype(fn) .. " value")
end

function Interp:call1(fn, ...)
  local r = self:callValue(fn, table.pack(...), 0)
  return r[1]
end

--------------------------------------------------------------------------
-- Indexing
--------------------------------------------------------------------------

function Interp:index(obj, key, line)
  if type(obj) == "table" then
    local raw = rawget(obj, key)
    if raw ~= nil then return raw end
    local mt = getmetatable(obj)
    if not mt then return nil end
    local h = rawget(mt, "__index")
    if h == nil then return nil end
    if type(h) == "function" then
      return self:call1(h, obj, key)
    else
      return self:index(h, key, line)
    end
  elseif type(obj) == "string" then
    return self.stringLib[key]
  else
    local mt = self:getMetatable(obj)
    local h = mt and rawget(mt, "__index")
    if h then
      if type(h) == "function" then return self:call1(h, obj, key) end
      return self:index(h, key, line)
    end
    local desc = self:describeExprForError(obj)
    self:runtimeError(line or 0, "attempt to index a " .. luatype(obj) .. " value" .. desc)
  end
end

function Interp:describeExprForError()
  return ""
end

function Interp:newindex(obj, key, value, line)
  if type(obj) ~= "table" then
    self:runtimeError(line or 0, "attempt to index a " .. luatype(obj) .. " value")
  end
  if key == nil then
    self:runtimeError(line or 0, "table index is nil")
  end
  if key ~= key then
    self:runtimeError(line or 0, "table index is NaN")
  end
  if rawget(obj, key) ~= nil then
    rawset(obj, key, value)
    return
  end
  local mt = getmetatable(obj)
  local h = mt and rawget(mt, "__newindex")
  if h == nil then
    rawset(obj, key, value)
  elseif type(h) == "function" then
    h(obj, key, value)
  else
    self:newindex(h, key, value, line)
  end
end

--------------------------------------------------------------------------
-- Operators
--------------------------------------------------------------------------

local ARITH_MM = {
  ["+"] = "__add", ["-"] = "__sub", ["*"] = "__mul", ["/"] = "__div",
  ["%"] = "__mod", ["^"] = "__pow", ["//"] = "__idiv",
  ["&"] = "__band", ["|"] = "__bor", ["~"] = "__bxor",
  ["<<"] = "__shl", [">>"] = "__shr",
}
local BITOPS = { ["&"] = true, ["|"] = true, ["~"] = true, ["<<"] = true, [">>"] = true }
local ARITH_VERB = {
  ["+"] = "add", ["-"] = "sub", ["*"] = "mul", ["/"] = "div",
  ["%"] = "mod", ["^"] = "pow", ["//"] = "idiv",
}

local function toInt(n)
  if math.type(n) == "integer" then return n end
  local i = math.tointeger(n)
  return i
end

function Interp:arith(op, a, b, line)
  local na, nb = tonum(a), tonum(b)
  if na ~= nil and nb ~= nil then
    if BITOPS[op] then
      local ia, ib = toInt(na), toInt(nb)
      if ia == nil or ib == nil then
        self:runtimeError(line, "number has no integer representation")
      end
      if op == "&" then return ia & ib
      elseif op == "|" then return ia | ib
      elseif op == "~" then return ia ~ ib
      elseif op == "<<" then return ia << ib
      else return ia >> ib end
    end
    if op == "+" then return na + nb
    elseif op == "-" then return na - nb
    elseif op == "*" then return na * nb
    elseif op == "/" then return na / nb
    elseif op == "%" then
      if nb == 0 and math.type(na) == "integer" and math.type(nb) == "integer" then
        self:runtimeError(line, "attempt to perform 'n%%0'")
      end
      return na % nb
    elseif op == "^" then return na ^ nb
    elseif op == "//" then
      if nb == 0 and math.type(na) == "integer" and math.type(nb) == "integer" then
        self:runtimeError(line, "attempt to perform 'n//0'")
      end
      return na // nb
    end
  end
  local mmName = ARITH_MM[op]
  local h = self:getMetamethod(a, mmName) or self:getMetamethod(b, mmName)
  if h then return self:call1(h, a, b) end
  local bad = na == nil and a or b
  -- Lua names both operand types (e.g. "attempt to add a 'number' with a
  -- 'string'") when the culprit is a string that just doesn't parse as a
  -- number; other non-coercible types (table, nil, boolean...) get the
  -- older, simpler "attempt to perform arithmetic on a T value" message.
  local verb = ARITH_VERB[op]
  if verb and type(bad) == "string" then
    local ta = na ~= nil and "number" or luatype(a)
    local tb = nb ~= nil and "number" or luatype(b)
    self:runtimeError(line, "attempt to " .. verb .. " a '" .. ta .. "' with a '" .. tb .. "'")
  end
  self:runtimeError(line, "attempt to perform arithmetic on a " .. luatype(bad) .. " value")
end

function Interp:unm(v, line)
  local n = tonum(v)
  if n ~= nil then return -n end
  local h = self:getMetamethod(v, "__unm")
  if h then return self:call1(h, v, v) end
  self:runtimeError(line, "attempt to perform arithmetic on a " .. luatype(v) .. " value")
end

function Interp:bnot(v, line)
  local n = tonum(v)
  if n ~= nil then
    local i = toInt(n)
    if not i then self:runtimeError(line, "number has no integer representation") end
    return ~i
  end
  local h = self:getMetamethod(v, "__bnot")
  if h then return self:call1(h, v, v) end
  self:runtimeError(line, "attempt to perform bitwise operation on a " .. luatype(v) .. " value")
end

local function concatCoerce(v)
  if type(v) == "string" then return v end
  if type(v) == "number" then return numToString(v) end
  return nil
end

function Interp:concat(a, b, line)
  local sa, sb = concatCoerce(a), concatCoerce(b)
  if sa and sb then return sa .. sb end
  local h = self:getMetamethod(a, "__concat") or self:getMetamethod(b, "__concat")
  if h then return self:call1(h, a, b) end
  local bad = sa == nil and a or b
  self:runtimeError(line, "attempt to concatenate a " .. luatype(bad) .. " value")
end

function Interp:len(v, line)
  if type(v) == "string" then return #v end
  if type(v) == "table" then
    local h = self:getMetamethod(v, "__len")
    if h then return self:call1(h, v) end
    return #v
  end
  self:runtimeError(line, "attempt to get length of a " .. luatype(v) .. " value")
end

function Interp:eq(a, b)
  if a == b then return true end
  local ta, tb = type(a), type(b)
  if ta ~= tb then return false end
  if ta == "table" then
    local h = self:getMetamethod(a, "__eq") or self:getMetamethod(b, "__eq")
    if h then return truthy(self:call1(h, a, b)) end
  end
  return false
end

function Interp:lt(a, b, line)
  if type(a) == "number" and type(b) == "number" then return a < b end
  if type(a) == "string" and type(b) == "string" then return a < b end
  local h = self:getMetamethod(a, "__lt") or self:getMetamethod(b, "__lt")
  if h then return truthy(self:call1(h, a, b)) end
  self:runtimeError(line, "attempt to compare " .. self:cmpTypes(a, b))
end

function Interp:le(a, b, line)
  if type(a) == "number" and type(b) == "number" then return a <= b end
  if type(a) == "string" and type(b) == "string" then return a <= b end
  local h = self:getMetamethod(a, "__le") or self:getMetamethod(b, "__le")
  if h then return truthy(self:call1(h, a, b)) end
  self:runtimeError(line, "attempt to compare " .. self:cmpTypes(a, b))
end

function Interp:cmpTypes(a, b)
  local ta, tb = luatype(a), luatype(b)
  if ta == tb then return "two " .. ta .. " values" end
  return ta .. " with " .. tb
end

--------------------------------------------------------------------------
-- Tostring / tonumber (Lua-level, metatable aware)
--------------------------------------------------------------------------

function Interp:tostring(v)
  -- Host tostring() already understands __tostring/__name on metatables we
  -- set via host setmetatable(), and already formats table/function
  -- addresses the Lua way, so we only need to special-case numbers (host
  -- tostring's float formatting isn't guaranteed to match Lua's %.14g rule
  -- in every edge case).
  if type(v) == "number" then return numToString(v) end
  return tostring(v)
end

--------------------------------------------------------------------------
-- Environments
--------------------------------------------------------------------------

local function newChildEnv(parent)
  return { vars = {}, parent = parent }
end

function Interp:findCell(env, name)
  local e = env
  while e do
    local cell = e.vars[name]
    if cell then return cell end
    e = e.parent
  end
  return nil
end

function Interp:getVar(env, name)
  local cell = self:findCell(env, name)
  if cell then return cell.v end
  return self:index(self.G, name, 0)
end

function Interp:setVar(env, name, value)
  local cell = self:findCell(env, name)
  if cell then
    cell.v = value
  else
    self:newindex(self.G, name, value, 0)
  end
end

function Interp:declareLocal(env, name, value)
  env.vars[name] = { v = value }
end

--------------------------------------------------------------------------
-- Expression evaluation
--------------------------------------------------------------------------

local evalDispatch, evalMultiDispatch

function Interp:evalExpr(env, e)
  return evalDispatch[e.type](self, env, e)
end

local function isMultiExpr(e)
  local t = e.type
  return t == "Call" or t == "MethodCall" or t == "Vararg"
end

-- Evaluate a list of expressions in argument/return-list position.
-- Returns a table.pack-style array (has .n).
function Interp:evalExprList(env, exprs)
  local result = { n = 0 }
  local count = #exprs
  for i = 1, count do
    local e = exprs[i]
    if i == count and isMultiExpr(e) then
      local vals = self:evalMulti(env, e)
      for j = 1, vals.n do
        result[result.n + j] = vals[j]
      end
      result.n = result.n + vals.n
    else
      result.n = result.n + 1
      result[result.n] = self:evalExpr(env, e)
    end
  end
  return result
end

function Interp:evalMulti(env, e)
  return evalMultiDispatch[e.type](self, env, e)
end

function Interp:evalArgs(env, exprs)
  return self:evalExprList(env, exprs)
end

evalDispatch = {
  Nil = function() return nil end,
  True = function() return true end,
  False = function() return false end,
  Number = function(_, _, e) return e.value end,
  String = function(_, _, e) return e.value end,
  Vararg = function(self, env, e) return self:evalMulti(env, e)[1] end,
  Name = function(self, env, e) return self:getVar(env, e.name) end,
  Paren = function(self, env, e) return self:evalExpr(env, e.expr) end,

  Index = function(self, env, e)
    local obj = self:evalExpr(env, e.obj)
    local key = self:evalExpr(env, e.key)
    if obj == nil then
      self:runtimeError(e.line, "attempt to index a nil value" .. self:nameHint(e.obj))
    end
    return self:index(obj, key, e.line)
  end,

  Call = function(self, env, e) return self:evalMulti(env, e)[1] end,
  MethodCall = function(self, env, e) return self:evalMulti(env, e)[1] end,

  Function = function(self, env, e)
    return self:makeClosure(e, env)
  end,

  Table = function(self, env, e)
    local t = {}
    local arrayIndex = 0
    local fields = e.fields
    local n = #fields
    for i, field in ipairs(fields) do
      if field.kind == "named" then
        t[field.key] = self:evalExpr(env, field.value)
      elseif field.kind == "indexed" then
        local k = self:evalExpr(env, field.key)
        if k == nil then self:runtimeError(e.line, "table index is nil") end
        t[k] = self:evalExpr(env, field.value)
      else -- positional
        if i == n and isMultiExpr(field.value) then
          local vals = self:evalMulti(env, field.value)
          for j = 1, vals.n do
            arrayIndex = arrayIndex + 1
            t[arrayIndex] = vals[j]
          end
        else
          arrayIndex = arrayIndex + 1
          t[arrayIndex] = self:evalExpr(env, field.value)
        end
      end
    end
    return t
  end,

  Unop = function(self, env, e)
    if e.op == "not" then
      return not truthy(self:evalExpr(env, e.expr))
    end
    local v = self:evalExpr(env, e.expr)
    if e.op == "-" then return self:unm(v, e.line) end
    if e.op == "#" then return self:len(v, e.line) end
    if e.op == "~" then return self:bnot(v, e.line) end
    error("unknown unop " .. e.op)
  end,

  Binop = function(self, env, e)
    local op = e.op
    if op == "and" then
      local l = self:evalExpr(env, e.lhs)
      if not truthy(l) then return l end
      return self:evalExpr(env, e.rhs)
    elseif op == "or" then
      local l = self:evalExpr(env, e.lhs)
      if truthy(l) then return l end
      return self:evalExpr(env, e.rhs)
    end
    local l = self:evalExpr(env, e.lhs)
    local r = self:evalExpr(env, e.rhs)
    if op == "==" then return self:eq(l, r)
    elseif op == "~=" then return not self:eq(l, r)
    elseif op == "<" then return self:lt(l, r, e.line)
    elseif op == ">" then return self:lt(r, l, e.line)
    elseif op == "<=" then return self:le(l, r, e.line)
    elseif op == ">=" then return self:le(r, l, e.line)
    elseif op == ".." then return self:concat(l, r, e.line)
    else return self:arith(op, l, r, e.line)
    end
  end,
}

-- Best-effort human hint for error messages, e.g. "attempt to index a nil
-- value (global 'foo')" the way reference Lua does.
function Interp:nameHint(e)
  if e.type == "Name" then return " (global '" .. e.name .. "')" end
  if e.type == "Index" and e.key.type == "String" then
    return " (field '" .. e.key.value .. "')"
  end
  return ""
end

evalMultiDispatch = {
  Vararg = function(self, env, e)
    local b = env
    while b and not b.varargsBoundary do b = b.parent end
    if not b or not b.varargs then
      self:runtimeError(e.line, "cannot use '...' outside a vararg function")
    end
    return b.varargs
  end,

  Call = function(self, env, e)
    local fn = self:evalExpr(env, e.func)
    local args = self:evalArgs(env, e.args)
    if fn == nil or (type(fn) ~= "function" and self:getMetamethod(fn, "__call") == nil) then
      self:runtimeError(e.line, "attempt to call a " .. luatype(fn) .. " value" .. self:nameHint(e.func))
    end
    return self:callValue(fn, args, e.line)
  end,

  MethodCall = function(self, env, e)
    local obj = self:evalExpr(env, e.obj)
    if obj == nil then
      self:runtimeError(e.line, "attempt to index a nil value" .. self:nameHint(e.obj))
    end
    local fn = self:index(obj, e.method, e.line)
    local args = self:evalArgs(env, e.args)
    local n = args.n
    for i = n, 1, -1 do args[i + 1] = args[i] end
    args[1] = obj
    args.n = n + 1
    if fn == nil or (type(fn) ~= "function" and self:getMetamethod(fn, "__call") == nil) then
      self:runtimeError(e.line, "attempt to call a " .. luatype(fn) .. " value (method '" .. e.method .. "')")
    end
    return self:callValue(fn, args, e.line)
  end,
}

for _, name in ipairs({ "Nil", "True", "False", "Number", "String", "Name", "Index", "Paren", "Function", "Table", "Unop", "Binop" }) do
  evalMultiDispatch[name] = function(self, env, e)
    return table.pack(self:evalExpr(env, e))
  end
end

--------------------------------------------------------------------------
-- Closures
--------------------------------------------------------------------------

function Interp:makeClosure(funcNode, defEnv)
  local self_ = self
  local params = funcNode.params
  local nparams = #params
  local isVararg = funcNode.isVararg
  local body = funcNode.body
  local closure
  closure = function(...)
    local n = select("#", ...)
    local callEnv = { vars = {}, parent = defEnv, varargsBoundary = true }
    for i = 1, nparams do
      callEnv.vars[params[i]] = { v = (select(i, ...)) }
    end
    if isVararg then
      if n > nparams then
        callEnv.varargs = table.pack(select(nparams + 1, ...))
      else
        callEnv.varargs = { n = 0 }
      end
    end
    -- Deliberately no pcall here: a plain Lua-to-Lua call (which is what
    -- this is, from the host's point of view) doesn't consume host C-stack
    -- depth, but pcall does (it's a C function), so wrapping every call in
    -- one would cap recursion at a few hundred levels instead of the
    -- hundreds of thousands real Lua allows. Frames are popped on the
    -- normal-return path; if an error unwinds past this call instead, the
    -- frame is left on the stack and it's up to whatever catches the error
    -- (pcall/xpcall/Interp:run) to truncate currentFrames() back down.
    local frames = self_:currentFrames()
    frames[#frames + 1] = { line = funcNode.line or 0, name = funcNode.name }
    local ctrl = self_:execBlock(body, callEnv)
    frames[#frames] = nil
    if ctrl and ctrl.kind == "return" then
      return unpack(ctrl.values, 1, ctrl.values.n)
    end
    return nil
  end
  return closure
end

--------------------------------------------------------------------------
-- Statement execution
--------------------------------------------------------------------------

local execDispatch

local function findLabel(stats, name)
  for idx, s in ipairs(stats) do
    if s.type == "Label" and s.name == name then return idx end
  end
  return nil
end

function Interp:execBlock(block, env)
  local stats = block.stats
  local i = 1
  local n = #stats
  while i <= n do
    local stat = stats[i]
    if stat.type ~= "Label" then
      local ctrl = self:execStat(stat, env)
      if ctrl then
        if ctrl.kind == "goto" then
          local idx = findLabel(stats, ctrl.label)
          if idx then
            i = idx
          else
            return ctrl
          end
        else
          return ctrl
        end
      end
    end
    i = i + 1
  end
  return nil
end

function Interp:execStat(stat, env)
  local frames = self:currentFrames()
  local top = frames[#frames]
  if top and stat.line then top.line = stat.line end
  return execDispatch[stat.type](self, env, stat)
end

execDispatch = {
  Local = function(self, env, stat)
    local vals = self:evalExprList(env, stat.exprs)
    for i, name in ipairs(stat.names) do
      self:declareLocal(env, name, vals[i])
    end
    return nil
  end,

  LocalFunction = function(self, env, stat)
    self:declareLocal(env, stat.name, nil)
    local fn = self:evalExpr(env, stat.func)
    env.vars[stat.name].v = fn
    return nil
  end,

  Assign = function(self, env, stat)
    local pending = {}
    for i, tgt in ipairs(stat.targets) do
      if tgt.type == "Index" then
        local obj = self:evalExpr(env, tgt.obj)
        local key = self:evalExpr(env, tgt.key)
        pending[i] = { kind = "index", obj = obj, key = key, line = tgt.line, hint = self:nameHint(tgt.obj) }
      else
        pending[i] = { kind = "name", name = tgt.name }
      end
    end
    local vals = self:evalExprList(env, stat.exprs)
    for i, p in ipairs(pending) do
      if p.kind == "name" then
        self:setVar(env, p.name, vals[i])
      else
        if p.obj == nil then
          self:runtimeError(p.line, "attempt to index a nil value" .. p.hint)
        end
        self:newindex(p.obj, p.key, vals[i], p.line)
      end
    end
    return nil
  end,

  CallStat = function(self, env, stat)
    self:evalMulti(env, stat.expr)
    return nil
  end,

  Do = function(self, env, stat)
    return self:execBlock(stat.body, newChildEnv(env))
  end,

  While = function(self, env, stat)
    while truthy(self:evalExpr(env, stat.cond)) do
      local ctrl = self:execBlock(stat.body, newChildEnv(env))
      if ctrl then
        if ctrl.kind == "break" then break end
        return ctrl
      end
    end
    return nil
  end,

  Repeat = function(self, env, stat)
    while true do
      local childEnv = newChildEnv(env)
      local ctrl = self:execBlock(stat.body, childEnv)
      if ctrl then
        if ctrl.kind == "break" then break end
        return ctrl
      end
      if truthy(self:evalExpr(childEnv, stat.cond)) then break end
    end
    return nil
  end,

  If = function(self, env, stat)
    for _, clause in ipairs(stat.clauses) do
      if truthy(self:evalExpr(env, clause.cond)) then
        return self:execBlock(clause.body, newChildEnv(env))
      end
    end
    if stat.elseBody then
      return self:execBlock(stat.elseBody, newChildEnv(env))
    end
    return nil
  end,

  NumericFor = function(self, env, stat)
    local startV = tonum(self:evalExpr(env, stat.start))
    local stopV = tonum(self:evalExpr(env, stat.stop))
    local stepV = stat.step and tonum(self:evalExpr(env, stat.step)) or 1
    if startV == nil or stopV == nil or stepV == nil then
      self:runtimeError(stat.line, "'for' initial value must be a number")
    end
    if stepV == 0 then
      self:runtimeError(stat.line, "'for' step is zero")
    end
    for v = startV, stopV, stepV do
      local childEnv = newChildEnv(env)
      childEnv.vars[stat.var] = { v = v }
      local ctrl = self:execBlock(stat.body, childEnv)
      if ctrl then
        if ctrl.kind == "break" then return nil end
        return ctrl
      end
    end
    return nil
  end,

  GenericFor = function(self, env, stat)
    local init = self:evalExprList(env, stat.exprs)
    local f, s, ctrlVar = init[1], init[2], init[3]
    while true do
      local results = self:callValue(f, { s, ctrlVar, n = 2 }, stat.line)
      if results[1] == nil then break end
      ctrlVar = results[1]
      local childEnv = newChildEnv(env)
      for i, name in ipairs(stat.names) do
        childEnv.vars[name] = { v = results[i] }
      end
      local ctrl = self:execBlock(stat.body, childEnv)
      if ctrl then
        if ctrl.kind == "break" then return nil end
        return ctrl
      end
    end
    return nil
  end,

  Return = function(self, env, stat)
    return { kind = "return", values = self:evalExprList(env, stat.exprs) }
  end,

  Break = function() return { kind = "break" } end,

  Goto = function(self, env, stat) return { kind = "goto", label = stat.label } end,

  Label = function() return nil end,
}

--------------------------------------------------------------------------
-- Top-level chunk execution
--------------------------------------------------------------------------

function Interp.new()
  local self = setmetatable({}, Interp)
  self.G = {}
  self.chunkname = "?"
  self.framesByThread = setmetatable({}, { __mode = "k" })
  self.stringLib = {}
  self.stringMeta = { __index = self.stringLib }
  return self
end

-- Loads source into a callable chunk function (a vararg host function),
-- similar to Lua's load().
function Interp:load(source, chunkname)
  chunkname = chunkname or "chunk"
  local ast = Parser.parse(source, chunkname)
  local funcNode = { type = "Function", params = {}, isVararg = true, body = ast, name = "main chunk" }
  local rootEnv = { vars = {}, parent = nil }
  local savedChunkname = self.chunkname
  self.chunkname = chunkname
  local closure = self:makeClosure(funcNode, rootEnv)
  self.chunkname = savedChunkname
  return closure, chunkname
end

-- Runs source as the main chunk. Returns true, results... or false, err.
function Interp:run(source, chunkname, ...)
  local prevChunkname = self.chunkname
  self.chunkname = chunkname or "chunk"
  local ok, closureOrErr = pcall(self.load, self, source, self.chunkname)
  if not ok then
    self.chunkname = prevChunkname
    return false, closureOrErr
  end
  local frames = self:currentFrames()
  local savedDepth = #frames
  local results = table.pack(pcall(closureOrErr, ...))
  for i = #frames, savedDepth + 1, -1 do frames[i] = nil end
  self.chunkname = prevChunkname
  local ok2 = results[1]
  if ok2 then
    return true, unpack(results, 2, results.n)
  else
    local err = results[2]
    if isLuaError(err) then return false, err.value end
    return false, err
  end
end

Interp.truthy = truthy
Interp.tonum = tonum
Interp.luatype = luatype

return Interp

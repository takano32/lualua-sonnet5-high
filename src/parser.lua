-- lualua: a recursive-descent Lua parser, written in Lua.
-- Converts a token stream (from lexer.lua) into an AST.

local Lexer = require("src.lexer")

local Parser = {}
Parser.__index = Parser

-- binary operator precedence: {left, right}
local BINOP_PRI = {
  ["or"] = { 1, 1 },
  ["and"] = { 2, 2 },
  ["<"] = { 3, 3 }, [">"] = { 3, 3 }, ["<="] = { 3, 3 },
  [">="] = { 3, 3 }, ["~="] = { 3, 3 }, ["=="] = { 3, 3 },
  ["|"] = { 4, 4 },
  ["~"] = { 5, 5 },
  ["&"] = { 6, 6 },
  ["<<"] = { 7, 7 }, [">>"] = { 7, 7 },
  [".."] = { 9, 8 }, -- right associative
  ["+"] = { 10, 10 }, ["-"] = { 10, 10 },
  ["*"] = { 11, 11 }, ["/"] = { 11, 11 }, ["//"] = { 11, 11 }, ["%"] = { 11, 11 },
  ["^"] = { 14, 13 }, -- right associative
}
local UNARY_PRI = 12

local BLOCK_END = {
  ["eof"] = true, ["end"] = true, ["else"] = true,
  ["elseif"] = true, ["until"] = true,
}

function Parser.new(tokens, chunkname)
  local self = setmetatable({}, Parser)
  self.tokens = tokens
  self.pos = 1
  self.chunkname = chunkname or "?"
  return self
end

function Parser:cur()
  return self.tokens[self.pos]
end

function Parser:lookahead()
  return self.tokens[self.pos + 1]
end

function Parser:error(msg, line)
  error(string.format("%s:%d: %s", self.chunkname, line or self:cur().line, msg), 0)
end

function Parser:advance()
  local t = self.tokens[self.pos]
  if t.type ~= "eof" then self.pos = self.pos + 1 end
  return t
end

function Parser:check(ttype)
  return self:cur().type == ttype
end

function Parser:accept(ttype)
  if self:check(ttype) then return self:advance() end
  return nil
end

function Parser:expect(ttype, what)
  if self:check(ttype) then return self:advance() end
  self:error(string.format("'%s' expected near '%s'", what or ttype, tostring(self:cur().value or self:cur().type)))
end

-- ===== Blocks and statements =====

function Parser:parseChunk()
  local block = self:parseBlock()
  self:expect("eof", "<eof>")
  return block
end

function Parser:parseBlock()
  local stats = {}
  while not BLOCK_END[self:cur().type] do
    if self:check("return") then
      stats[#stats + 1] = self:parseReturn()
      break
    end
    local stat = self:parseStatement()
    if stat then stats[#stats + 1] = stat end
  end
  return { type = "Block", stats = stats }
end

function Parser:parseReturn()
  local line = self:cur().line
  self:advance() -- 'return'
  local exprs = {}
  if not BLOCK_END[self:cur().type] and not self:check(";") then
    exprs = self:parseExprList()
  end
  self:accept(";")
  return { type = "Return", exprs = exprs, line = line }
end

function Parser:parseStatement()
  local t = self:cur()
  if t.type == ";" then
    self:advance()
    return nil
  elseif t.type == "if" then
    return self:parseIf()
  elseif t.type == "while" then
    return self:parseWhile()
  elseif t.type == "do" then
    self:advance()
    local body = self:parseBlock()
    self:expect("end", "end")
    return { type = "Do", body = body, line = t.line }
  elseif t.type == "for" then
    return self:parseFor()
  elseif t.type == "repeat" then
    return self:parseRepeat()
  elseif t.type == "function" then
    return self:parseFunctionStat()
  elseif t.type == "local" then
    return self:parseLocal()
  elseif t.type == "return" then
    return self:parseReturn()
  elseif t.type == "break" then
    self:advance()
    return { type = "Break", line = t.line }
  elseif t.type == "goto" then
    self:advance()
    local name = self:expect("name", "<name>")
    return { type = "Goto", label = name.value, line = t.line }
  elseif t.type == "::" then
    self:advance()
    local name = self:expect("name", "<name>")
    self:expect("::", "::")
    return { type = "Label", name = name.value, line = t.line }
  else
    return self:parseExprStat()
  end
end

function Parser:parseIf()
  local line = self:cur().line
  self:advance() -- 'if'
  local clauses = {}
  local cond = self:parseExpr()
  self:expect("then", "then")
  local body = self:parseBlock()
  clauses[#clauses + 1] = { cond = cond, body = body }
  while self:check("elseif") do
    self:advance()
    local c = self:parseExpr()
    self:expect("then", "then")
    local b = self:parseBlock()
    clauses[#clauses + 1] = { cond = c, body = b }
  end
  local elseBody = nil
  if self:accept("else") then
    elseBody = self:parseBlock()
  end
  self:expect("end", "end")
  return { type = "If", clauses = clauses, elseBody = elseBody, line = line }
end

function Parser:parseWhile()
  local line = self:cur().line
  self:advance() -- 'while'
  local cond = self:parseExpr()
  self:expect("do", "do")
  local body = self:parseBlock()
  self:expect("end", "end")
  return { type = "While", cond = cond, body = body, line = line }
end

function Parser:parseRepeat()
  local line = self:cur().line
  self:advance() -- 'repeat'
  local body = self:parseBlock()
  self:expect("until", "until")
  local cond = self:parseExpr()
  return { type = "Repeat", body = body, cond = cond, line = line }
end

function Parser:parseFor()
  local line = self:cur().line
  self:advance() -- 'for'
  local firstName = self:expect("name", "<name>")
  if self:check("=") then
    self:advance()
    local start = self:parseExpr()
    self:expect(",", ",")
    local stop = self:parseExpr()
    local step = nil
    if self:accept(",") then
      step = self:parseExpr()
    end
    self:expect("do", "do")
    local body = self:parseBlock()
    self:expect("end", "end")
    return { type = "NumericFor", var = firstName.value, start = start, stop = stop, step = step, body = body, line = line }
  else
    local names = { firstName.value }
    while self:accept(",") do
      names[#names + 1] = self:expect("name", "<name>").value
    end
    self:expect("in", "in")
    local exprs = self:parseExprList()
    self:expect("do", "do")
    local body = self:parseBlock()
    self:expect("end", "end")
    return { type = "GenericFor", names = names, exprs = exprs, body = body, line = line }
  end
end

function Parser:parseFunctionStat()
  local line = self:cur().line
  self:advance() -- 'function'
  local nameTok = self:expect("name", "<name>")
  local target = { type = "Name", name = nameTok.value, line = nameTok.line }
  local fullName = nameTok.value
  local isMethod = false
  while self:check(".") or self:check(":") do
    local sep = self:advance()
    local key = self:expect("name", "<name>")
    fullName = fullName .. sep.type .. key.value
    target = { type = "Index", obj = target, key = { type = "String", value = key.value }, line = key.line }
    if sep.type == ":" then
      isMethod = true
      break
    end
  end
  local funcBody = self:parseFunctionBody(isMethod, fullName, line)
  return { type = "Assign", targets = { target }, exprs = { funcBody }, line = line }
end

function Parser:parseLocal()
  local line = self:cur().line
  self:advance() -- 'local'
  if self:accept("function") then
    local name = self:expect("name", "<name>")
    local funcBody = self:parseFunctionBody(false, name.value, line)
    return { type = "LocalFunction", name = name.value, func = funcBody, line = line }
  end
  local names = {}
  local attribs = {}
  local function readOne()
    names[#names + 1] = self:expect("name", "<name>").value
    if self:accept("<") then
      attribs[#names] = self:expect("name", "<name>").value
      self:expect(">", ">")
    end
  end
  readOne()
  while self:accept(",") do readOne() end
  local exprs = {}
  if self:accept("=") then
    exprs = self:parseExprList()
  end
  return { type = "Local", names = names, attribs = attribs, exprs = exprs, line = line }
end

function Parser:parseExprStat()
  local line = self:cur().line
  local expr = self:parseSuffixedExpr()
  if self:check("=") or self:check(",") then
    local targets = { expr }
    while self:accept(",") do
      targets[#targets + 1] = self:parseSuffixedExpr()
    end
    self:expect("=", "=")
    local exprs = self:parseExprList()
    for _, tgt in ipairs(targets) do
      if tgt.type ~= "Name" and tgt.type ~= "Index" then
        self:error("syntax error: cannot assign to this expression", line)
      end
    end
    return { type = "Assign", targets = targets, exprs = exprs, line = line }
  end
  if expr.type ~= "Call" and expr.type ~= "MethodCall" then
    self:error("syntax error near '" .. tostring(self:cur().value or self:cur().type) .. "'")
  end
  return { type = "CallStat", expr = expr, line = line }
end

-- ===== Expressions =====

function Parser:parseExprList()
  local exprs = { self:parseExpr() }
  while self:accept(",") do
    exprs[#exprs + 1] = self:parseExpr()
  end
  return exprs
end

local UNOPS = { ["not"] = true, ["-"] = true, ["#"] = true, ["~"] = true }

function Parser:parseExpr(limit)
  limit = limit or 0
  local left
  local line = self:cur().line
  if UNOPS[self:cur().type] then
    local op = self:advance().type
    local operand = self:parseExpr(UNARY_PRI)
    left = { type = "Unop", op = op, expr = operand, line = line }
  else
    left = self:parseSimpleExpr()
  end
  while true do
    local opTok = self:cur()
    local pri = BINOP_PRI[opTok.type]
    if not pri or pri[1] <= limit then break end
    self:advance()
    local right = self:parseExpr(pri[2])
    left = { type = "Binop", op = opTok.type, lhs = left, rhs = right, line = opTok.line }
  end
  return left
end

function Parser:parseSimpleExpr()
  local t = self:cur()
  if t.type == "number" then
    self:advance(); return { type = "Number", value = t.value, line = t.line }
  elseif t.type == "string" then
    self:advance(); return { type = "String", value = t.value, line = t.line }
  elseif t.type == "nil" then
    self:advance(); return { type = "Nil", line = t.line }
  elseif t.type == "true" then
    self:advance(); return { type = "True", line = t.line }
  elseif t.type == "false" then
    self:advance(); return { type = "False", line = t.line }
  elseif t.type == "..." then
    self:advance(); return { type = "Vararg", line = t.line }
  elseif t.type == "function" then
    self:advance()
    return self:parseFunctionBody(false, nil, t.line)
  elseif t.type == "{" then
    return self:parseTable()
  else
    return self:parseSuffixedExpr()
  end
end

function Parser:parsePrimaryExpr()
  local t = self:cur()
  if t.type == "(" then
    self:advance()
    local e = self:parseExpr()
    self:expect(")", ")")
    return { type = "Paren", expr = e, line = t.line }
  elseif t.type == "name" then
    self:advance()
    return { type = "Name", name = t.value, line = t.line }
  end
  self:error("unexpected symbol near '" .. tostring(t.value or t.type) .. "'")
end

function Parser:parseArgs()
  local t = self:cur()
  if t.type == "(" then
    self:advance()
    local args = {}
    if not self:check(")") then
      args = self:parseExprList()
    end
    self:expect(")", ")")
    return args
  elseif t.type == "string" then
    self:advance()
    return { { type = "String", value = t.value, line = t.line } }
  elseif t.type == "{" then
    return { self:parseTable() }
  end
  self:error("function arguments expected")
end

function Parser:parseSuffixedExpr()
  local expr = self:parsePrimaryExpr()
  while true do
    local t = self:cur()
    if t.type == "." then
      self:advance()
      local key = self:expect("name", "<name>")
      expr = { type = "Index", obj = expr, key = { type = "String", value = key.value }, line = t.line }
    elseif t.type == "[" then
      self:advance()
      local key = self:parseExpr()
      self:expect("]", "]")
      expr = { type = "Index", obj = expr, key = key, line = t.line }
    elseif t.type == ":" then
      self:advance()
      local method = self:expect("name", "<name>")
      local args = self:parseArgs()
      expr = { type = "MethodCall", obj = expr, method = method.value, args = args, line = t.line }
    elseif t.type == "(" or t.type == "string" or t.type == "{" then
      local args = self:parseArgs()
      expr = { type = "Call", func = expr, args = args, line = t.line }
    else
      break
    end
  end
  return expr
end

function Parser:parseFunctionBody(isMethod, name, line)
  self:expect("(", "(")
  local params = {}
  local isVararg = false
  if isMethod then params[#params + 1] = "self" end
  if not self:check(")") then
    repeat
      if self:check("...") then
        self:advance()
        isVararg = true
        break
      else
        params[#params + 1] = self:expect("name", "<name>").value
      end
    until not self:accept(",")
  end
  self:expect(")", ")")
  local body = self:parseBlock()
  self:expect("end", "end")
  return { type = "Function", params = params, isVararg = isVararg, body = body, name = name, line = line }
end

function Parser:parseTable()
  local line = self:cur().line
  self:expect("{", "{")
  local fields = {}
  while not self:check("}") do
    if self:check("[") then
      self:advance()
      local key = self:parseExpr()
      self:expect("]", "]")
      self:expect("=", "=")
      local value = self:parseExpr()
      fields[#fields + 1] = { kind = "indexed", key = key, value = value }
    elseif self:check("name") and self:lookahead().type == "=" then
      local key = self:advance().value
      self:advance() -- '='
      local value = self:parseExpr()
      fields[#fields + 1] = { kind = "named", key = key, value = value }
    else
      local value = self:parseExpr()
      fields[#fields + 1] = { kind = "pos", value = value }
    end
    if not (self:accept(",") or self:accept(";")) then break end
  end
  self:expect("}", "}")
  return { type = "Table", fields = fields, line = line }
end

function Parser.parse(source, chunkname)
  local tokens = Lexer.tokenize(source, chunkname)
  local parser = Parser.new(tokens, chunkname)
  return parser:parseChunk()
end

return Parser

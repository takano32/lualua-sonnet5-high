-- lualua: a Lua lexer, written in Lua.
-- Converts source text into a stream of tokens for the parser.

local Lexer = {}
Lexer.__index = Lexer

local KEYWORDS = {}
for _, kw in ipairs({
  "and", "break", "do", "else", "elseif", "end", "false", "for",
  "function", "goto", "if", "in", "local", "nil", "not", "or",
  "repeat", "return", "then", "true", "until", "while",
}) do
  KEYWORDS[kw] = true
end

local ESCAPES = {
  a = "\a", b = "\b", f = "\f", n = "\n", r = "\r",
  t = "\t", v = "\v", ["\\"] = "\\", ["\""] = "\"",
  ["'"] = "'", ["\n"] = "\n",
}

local function isDigit(c) return c ~= nil and c >= "0" and c <= "9" end
local function isHexDigit(c)
  return c ~= nil and (isDigit(c) or (c >= "a" and c <= "f") or (c >= "A" and c <= "F"))
end
local function isAlpha(c)
  return c ~= nil and ((c >= "a" and c <= "z") or (c >= "A" and c <= "Z") or c == "_")
end
local function isAlnum(c) return c ~= nil and (isAlpha(c) or isDigit(c)) end

function Lexer.new(source, chunkname)
  local self = setmetatable({}, Lexer)
  self.src = source
  self.chunkname = chunkname or "?"
  self.pos = 1
  self.len = #source
  self.line = 1
  return self
end

function Lexer:error(msg)
  error(string.format("%s:%d: %s", self.chunkname, self.line, msg), 0)
end

function Lexer:peekChar(offset)
  local p = self.pos + (offset or 0)
  if p > self.len then return nil end
  return self.src:sub(p, p)
end

function Lexer:advance()
  local c = self:peekChar()
  self.pos = self.pos + 1
  if c == "\n" then self.line = self.line + 1 end
  return c
end

function Lexer:match(c)
  if self:peekChar() == c then
    self:advance()
    return true
  end
  return false
end

-- Tries to read a long-bracket opener [=*[ at the current position.
-- Returns the level (number of '=') if successful, else nil (position unchanged).
function Lexer:tryLongBracketOpen()
  local save = self.pos
  if self:peekChar() ~= "[" then return nil end
  local p = self.pos + 1
  local level = 0
  while self.src:sub(p, p) == "=" do
    level = level + 1
    p = p + 1
  end
  if self.src:sub(p, p) == "[" then
    self.pos = p + 1
    return level
  end
  self.pos = save
  return nil
end

function Lexer:readLongString(level, isComment)
  -- skip first newline immediately after opening bracket
  if self:peekChar() == "\r" then
    self:advance()
    if self:peekChar() == "\n" then self:advance() end
  elseif self:peekChar() == "\n" then
    self:advance()
    if self:peekChar() == "\r" then self:advance() end
  end
  local startPos = self.pos
  while true do
    local c = self:peekChar()
    if c == nil then
      self:error((isComment and "unfinished long comment" or "unfinished long string"))
    elseif c == "]" then
      local p = self.pos + 1
      local lvl = 0
      while self.src:sub(p, p) == "=" do
        lvl = lvl + 1
        p = p + 1
      end
      if lvl == level and self.src:sub(p, p) == "]" then
        local content = self.src:sub(startPos, self.pos - 1)
        self.pos = p + 1
        return content
      end
      self:advance()
    else
      self:advance()
    end
  end
end

function Lexer:skipWhitespaceAndComments()
  while true do
    local c = self:peekChar()
    if c == " " or c == "\t" or c == "\r" or c == "\n" then
      self:advance()
    elseif c == "-" and self:peekChar(1) == "-" then
      self:advance(); self:advance()
      local level = self:tryLongBracketOpen()
      if level then
        self:readLongString(level, true)
      else
        while self:peekChar() ~= nil and self:peekChar() ~= "\n" do
          self:advance()
        end
      end
    else
      break
    end
  end
end

function Lexer:readNumber()
  local startPos = self.pos
  local isHex = false
  if self:peekChar() == "0" and (self:peekChar(1) == "x" or self:peekChar(1) == "X") then
    isHex = true
    self:advance(); self:advance()
    local hasDigits = false
    while isHexDigit(self:peekChar()) do self:advance(); hasDigits = true end
    if self:peekChar() == "." then
      self:advance()
      while isHexDigit(self:peekChar()) do self:advance(); hasDigits = true end
    end
    if self:peekChar() == "p" or self:peekChar() == "P" then
      self:advance()
      if self:peekChar() == "+" or self:peekChar() == "-" then self:advance() end
      while isDigit(self:peekChar()) do self:advance() end
    end
    if not hasDigits then self:error("malformed number") end
  else
    while isDigit(self:peekChar()) do self:advance() end
    if self:peekChar() == "." then
      self:advance()
      while isDigit(self:peekChar()) do self:advance() end
    end
    if self:peekChar() == "e" or self:peekChar() == "E" then
      self:advance()
      if self:peekChar() == "+" or self:peekChar() == "-" then self:advance() end
      while isDigit(self:peekChar()) do self:advance() end
    end
  end
  local text = self.src:sub(startPos, self.pos - 1)
  local value = tonumber(text)
  if value == nil then self:error("malformed number near '" .. text .. "'") end
  return value
end

function Lexer:readShortString(quote)
  local parts = {}
  while true do
    local c = self:peekChar()
    if c == nil or c == "\n" then
      self:error("unfinished string")
    elseif c == quote then
      self:advance()
      break
    elseif c == "\\" then
      self:advance()
      local e = self:peekChar()
      if e == "x" then
        self:advance()
        local h = ""
        for _ = 1, 2 do
          if isHexDigit(self:peekChar()) then h = h .. self:advance() else self:error("hexadecimal digit expected") end
        end
        parts[#parts + 1] = string.char(tonumber(h, 16))
      elseif e == "z" then
        self:advance()
        while self:peekChar() == " " or self:peekChar() == "\t" or self:peekChar() == "\n" or self:peekChar() == "\r" do
          self:advance()
        end
      elseif isDigit(e) then
        local d = ""
        for _ = 1, 3 do
          if isDigit(self:peekChar()) then d = d .. self:advance() else break end
        end
        local n = tonumber(d)
        if n > 255 then self:error("decimal escape too large") end
        parts[#parts + 1] = string.char(n)
      elseif ESCAPES[e] ~= nil then
        self:advance()
        parts[#parts + 1] = ESCAPES[e]
      else
        self:error("invalid escape sequence '\\" .. tostring(e) .. "'")
      end
    else
      parts[#parts + 1] = self:advance()
    end
  end
  return table.concat(parts)
end

local SYMBOLS_3 = { ["..."] = true }
local SYMBOLS_2 = {
  ["=="] = true, ["~="] = true, ["<="] = true, [">="] = true,
  [".."] = true, ["::"] = true, ["//"] = true, ["<<"] = true, [">>"] = true,
}
local SYMBOLS_1 = {
  ["+"] = true, ["-"] = true, ["*"] = true, ["/"] = true, ["%"] = true,
  ["^"] = true, ["#"] = true, ["&"] = true, ["~"] = true, ["|"] = true,
  ["<"] = true, [">"] = true, ["="] = true, ["("] = true, [")"] = true,
  ["{"] = true, ["}"] = true, ["["] = true, ["]"] = true, [";"] = true,
  [":"] = true, [","] = true, ["."] = true,
}

function Lexer:next()
  self:skipWhitespaceAndComments()
  local line = self.line
  local c = self:peekChar()
  if c == nil then
    return { type = "eof", value = nil, line = line }
  end
  if isDigit(c) or (c == "." and isDigit(self:peekChar(1))) then
    local n = self:readNumber()
    return { type = "number", value = n, line = line }
  end
  if isAlpha(c) then
    local startPos = self.pos
    while isAlnum(self:peekChar()) do self:advance() end
    local text = self.src:sub(startPos, self.pos - 1)
    if KEYWORDS[text] then
      return { type = text, value = text, line = line }
    end
    return { type = "name", value = text, line = line }
  end
  if c == "\"" or c == "'" then
    self:advance()
    local s = self:readShortString(c)
    return { type = "string", value = s, line = line }
  end
  if c == "[" and (self:peekChar(1) == "[" or self:peekChar(1) == "=") then
    local level = self:tryLongBracketOpen()
    if level then
      local s = self:readLongString(level, false)
      return { type = "string", value = s, line = line }
    end
  end
  local three = self.src:sub(self.pos, self.pos + 2)
  if SYMBOLS_3[three] then
    self.pos = self.pos + 3
    return { type = three, value = three, line = line }
  end
  local two = self.src:sub(self.pos, self.pos + 1)
  if SYMBOLS_2[two] then
    self.pos = self.pos + 2
    return { type = two, value = two, line = line }
  end
  if SYMBOLS_1[c] then
    self:advance()
    return { type = c, value = c, line = line }
  end
  self:error("unexpected symbol near '" .. c .. "'")
end

-- Tokenizes the whole source, returning an array of tokens ending in eof.
function Lexer.tokenize(source, chunkname)
  -- skip shebang line
  if source:sub(1, 1) == "#" then
    local nl = source:find("\n", 1, true)
    source = nl and source:sub(nl) or ""
  end
  local lexer = Lexer.new(source, chunkname)
  local tokens = {}
  while true do
    local tok = lexer:next()
    tokens[#tokens + 1] = tok
    if tok.type == "eof" then break end
  end
  return tokens
end

return Lexer

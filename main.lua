#!/usr/bin/env lua
-- lualua: entry point. Usage: lua main.lua script.lua [args...]

local scriptDir = (arg and arg[0] or "main.lua"):match("^(.*)main%.lua$") or "./"
package.path = scriptDir .. "?.lua;" .. package.path

local Interp = require("src.interpreter")
local stdlib = require("src.stdlib")

local function usage()
  io.stderr:write("usage: lualua script.lua [args...]\n")
  os.exit(1)
end

local scriptPath = arg and arg[1]
if not scriptPath then usage() end

local f, openErr = io.open(scriptPath, "r")
if not f then
  io.stderr:write("lualua: cannot open " .. scriptPath .. ": " .. tostring(openErr) .. "\n")
  os.exit(1)
end
local source = f:read("a")
f:close()

local interp = Interp.new()
stdlib.install(interp)

local scriptArgs = {}
for i = 2, #arg do scriptArgs[i - 1] = arg[i] end
scriptArgs[0] = scriptPath
interp.G.arg = scriptArgs

local ok, err = interp:run(source, scriptPath, table.unpack(scriptArgs))
if not ok then
  io.stderr:write("lualua: " .. interp:tostring(err) .. "\n")
  os.exit(1)
end

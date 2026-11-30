-- env_stubs.lua
--
-- Minimal stand-ins for the proprietary runtime globals testsuite.lua (and
-- therefore chai_testsuite.lua) assumes exist already: log/syslog (a custom
-- logging framework with colored output and a line-buffer), checkArg,
-- debuglog, and utils.string.split. These are NOT part of the deliverable
-- -- they only exist so I can smoke-test chai_testsuite.lua's *logic*
-- (describe/it/test/group, the results tree, pass/fail counting) in this
-- sandbox, since the real runtime isn't available here. They deliberately
-- don't reproduce real ANSI-wrapping/positioning behavior faithfully --
-- just enough to not crash and to show readable output.

_G.__LOG__MAXLINELEN = 80

local function identity(s) return s end

local bufferLine = ""

local buffer = {}
function buffer:write(s) bufferLine = bufferLine .. tostring(s) end
function buffer:flush()
  print(bufferLine)
  bufferLine = ""
end
function buffer:writeAt(s, offset, _ignoreColor)
  -- Simplified: just right-pad then append, no real column math.
  local pad = math.max(1, 40 - #bufferLine)
  bufferLine = bufferLine .. string.rep(" ", pad) .. tostring(s)
end
function buffer.getRawLine(s) return s end
function buffer.getRawPos(_line, pos) return pos end

_G.log = setmetatable({
  GRAY = identity,
  PURPLE = identity,
  RED = identity,
  GREEN = identity,
  YELLOW = identity,
  BOLD = identity,
  buffer = buffer,
}, {
  __call = function(_, ...)
    local parts = {}
    for i = 1, select("#", ...) do
      parts[i] = tostring((select(i, ...)))
    end
    print(table.concat(parts, " "))
  end,
})

_G.syslog = setmetatable({}, { __call = function(_, ...) end })

_G.checkArg = function() end
_G.debuglog = function() end

_G.split = function(str, sep)
  local parts = {}
  sep = sep or "%s"
  for part in tostring(str):gmatch("([^" .. sep .. "]*)") do
    if part ~= "" or #parts == 0 then
      table.insert(parts, part)
    end
  end
  if #parts == 0 then parts = { str } end
  return parts
end

_G.spairs = function(t)
  local keys = {}
  for k in pairs(t) do table.insert(keys, k) end
  table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
  local i = 0
  return function()
    i = i + 1
    if keys[i] ~= nil then
      return keys[i], t[keys[i]]
    end
  end
end

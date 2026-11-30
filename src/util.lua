--[[
  chai/util.lua

  Pure helper functions shared by the rest of chai.lua: no knowledge of
  Assertion, Spy, or Suite. Deliberately kept dependency-free so it can be
  required first by everything else without any risk of circular requires.

  The one place this *could* have needed to know about another module is
  inspect() special-casing spies for a readable "spy(N calls)" summary
  instead of a raw table dump. Rather than requiring chai.spy here (which
  would create a cycle, since spy.lua's error messages use typeName()),
  inspect() instead looks for a generic `__chaiInspect` field on the
  value's metatable -- any module can opt a type into custom inspect()
  output this way, not just spies.
]]

local M = {}

-- Lua 5.1 exposes global `unpack`, 5.2+ moved it to `table.unpack`.
M.unpack = table.unpack or unpack

-- Generic hook so a proxy-like value (currently: chai.watch()'s
-- TableWatch) can present its "real" underlying table for structural
-- operations (deepEqual, isArray) without util.lua needing to require
-- chai.spy (which would create the very cycle the module header warns
-- about). Any module can opt a type into this the same way __chaiInspect
-- works. No-op (returns v unchanged) for everything without the hook.
function M.unwrap(v)
  if type(v) == "table" then
    local mt = getmetatable(v)
    if mt and mt.__chaiUnwrap then
      return mt.__chaiUnwrap(v)
    end
  end
  return v
end

function M.isArray(t)
  t = M.unwrap(t)
  if type(t) ~= "table" then return false end
  local count = 0
  for k in pairs(t) do
    if type(k) ~= "number" then return false end
    count = count + 1
  end
  return count == #t
end

function M.deepEqual(a, b)
  a = M.unwrap(a)
  b = M.unwrap(b)
  if a == b then return true end
  if type(a) ~= type(b) then return false end
  if type(a) ~= "table" then return false end

  local checked = {}
  for k, v in pairs(a) do
    if not M.deepEqual(v, b[k]) then return false end
    checked[k] = true
  end
  for k, v in pairs(b) do
    if not checked[k] then
      if not M.deepEqual(a[k], v) then return false end
    end
  end
  return true
end

function M.typeName(v)
  local t = type(v)
  if t == "table" then
    local mt = getmetatable(v)
    if mt and mt.__name then return mt.__name end
    return "table"
  end
  return t
end

function M.inspect(v)
  if type(v) == "string" then
    return string.format("%q", v)
  elseif type(v) == "table" then
    local mt = getmetatable(v)
    if mt and mt.__chaiInspect then
      return mt.__chaiInspect(v)
    elseif M.isArray(v) then
      local parts = {}
      for _, item in ipairs(v) do
        table.insert(parts, M.inspect(item))
      end
      return "[ " .. table.concat(parts, ", ") .. " ]"
    else
      local parts = {}
      for k, val in pairs(v) do
        table.insert(parts, tostring(k) .. ": " .. M.inspect(val))
      end
      return "{ " .. table.concat(parts, ", ") .. " }"
    end
  end
  return tostring(v)
end

-- Fills `@{tokenName}` placeholders in `template` from the `tokens` table.
-- Unknown tokens are left untouched (rather than replaced with "" or
-- erroring), so a typo'd token name is easy to spot in the output instead
-- of silently vanishing.
function M.fillTokens(template, tokens)
  return (template:gsub("@{(%a[%w_]*)}", function(key)
    local value = tokens[key]
    if value == nil then
      return "@{" .. key .. "}"
    end
    return tostring(value)
  end))
end

return M

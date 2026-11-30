-- chai_misc_spec.lua
-- Run with: lua chai_misc_spec.lua
--
-- Covers: .satisfy(predicate) and .oneOf(list)/.deep.oneOf(list).

local expect = require("chai").expect

local passed, failed = 0, 0

local function test(name, fn)
  local ok, err = pcall(fn)
  if ok then
    passed = passed + 1
    print(string.format("  PASS  %s", name))
  else
    failed = failed + 1
    print(string.format("  FAIL  %s\n        %s", name, tostring(err)))
  end
end

local function expectAssertionFails(fn)
  local ok, err = pcall(fn)
  if ok then
    error("expected the assertion to fail, but it passed", 2)
  end
  return err
end

print("== .satisfy(predicate) ==")
test("passes when the predicate returns truthy", function()
  expect(4).to.satisfy(function(n) return n % 2 == 0 end)
end)
test("fails when the predicate returns falsy", function()
  expectAssertionFails(function()
    expect(3).to.satisfy(function(n) return n % 2 == 0 end)
  end)
end)
test("truthy doesn't have to mean literally `true` -- any non-nil/non-false value counts", function()
  expect("anything").to.satisfy(function(v) return "some truthy string" end)
end)
test("negation works as usual", function()
  expect(3).to["not"].satisfy(function(n) return n % 2 == 0 end)
end)
test("rejects a non-function predicate with a clear error", function()
  local ok, err = pcall(function() expect(4).to.satisfy("not a function") end)
  if ok then error("expected a hard error for a non-function predicate") end
  if not tostring(err):find("function", 1, true) then
    error("expected a clear type error, got: " .. tostring(err))
  end
end)
test("a bug inside the predicate itself propagates, rather than being swallowed as 'not satisfied'", function()
  local ok, err = pcall(function()
    expect(4).to.satisfy(function(n) return n.oops.nested end) -- indexing nil -> real Lua error
  end)
  if ok then error("expected the predicate's own bug to propagate") end
end)

print("\n== .oneOf(list) / .deep.oneOf(list) ==")
test("passes when the value matches an element of the list", function()
  expect("b").to.be.oneOf({ "a", "b", "c" })
end)
test("fails when it matches none of them", function()
  expectAssertionFails(function()
    expect("z").to.be.oneOf({ "a", "b", "c" })
  end)
end)
test("without .deep, table elements never match via == (different identity)", function()
  expectAssertionFails(function()
    expect({ 1, 2 }).to.be.oneOf({ { 1, 2 }, { 3, 4 } })
  end)
end)
test("with .deep, table elements are compared structurally", function()
  expect({ 1, 2 }).to.be.deep.oneOf({ { 1, 2 }, { 3, 4 } })
end)
test("negation works as usual", function()
  expect("z").to["not"].be.oneOf({ "a", "b", "c" })
end)
test("rejects a non-table list argument with a clear error", function()
  local ok, err = pcall(function() expect("a").to.be.oneOf("not a list") end)
  if ok then error("expected a hard error for a non-table list argument") end
  if not tostring(err):find("table", 1, true) then
    error("expected a clear type error, got: " .. tostring(err))
  end
end)

print(string.format("\n%d passed, %d failed", passed, failed))
if failed > 0 then os.exit(1) end

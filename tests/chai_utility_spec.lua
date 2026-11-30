-- chai_utility_spec.lua
-- Run with: lua chai_utility_spec.lua
--
-- Covers: .length()/.lengthOf(n), .keys(...) (with .strict), and .empty().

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

print("== .length(n) / .lengthOf(n) ==")
test("checks an array's length", function()
  expect({ 1, 2, 3 }).to.have.length(3)
end)
test("checks a string's length", function()
  expect("hello").to.have.lengthOf(5)
end)
test("fails on a mismatched length", function()
  expectAssertionFails(function()
    expect({ 1, 2, 3 }).to.have.length(2)
  end)
end)
test("chains onto the length, like .property() chains onto its value", function()
  expect({ 1, 2, 3 }).to.have.length().above(2)
end)
test("without an argument, always passes (just re-targets self.value)", function()
  expect({ 1, 2, 3 }).to.have.length().equal(3)
end)
test("error mentions the original value, not the length, when unnamed", function()
  local err = expectAssertionFails(function()
    expect({ 1, 2, 3 }).to.have.length(5)
  end)
  if not tostring(err):find("[ 1, 2, 3 ]", 1, true) then
    error("expected the original array in the message, got: " .. tostring(err))
  end
end)
test("rejects non-string/table values with a clear error", function()
  local ok, err = pcall(function() expect(5).to.have.length(1) end)
  if ok then
    error("expected a hard error for a number, not a normal assertion failure")
  end
  if not tostring(err):find("string or table", 1, true) then
    error("expected a clear type error, got: " .. tostring(err))
  end
end)

print("\n== .keys(...) ==")
test("passes when all given keys are present (subset by default)", function()
  expect({ a = 1, b = 2, c = 3 }).to.have.keys("a", "b")
end)
test("fails when a given key is missing", function()
  expectAssertionFails(function()
    expect({ a = 1 }).to.have.keys("a", "b")
  end)
end)
test("with .strict, extra keys in the target make it fail (exact key set)", function()
  expectAssertionFails(function()
    expect({ a = 1, b = 2, c = 3 }).to.strict.have.keys("a", "b")
  end)
end)
test("with .strict, an exact key match passes", function()
  expect({ a = 1, b = 2 }).to.strict.have.keys("a", "b")
end)
test("negation works as usual", function()
  expect({ a = 1 }).to["not"].have.keys("x", "y")
end)

print("\n== .empty() ==")
test("empty table passes", function()
  expect({}).to.be.empty()
end)
test("empty string passes", function()
  expect("").to.be.empty()
end)
test("non-empty table fails", function()
  expectAssertionFails(function()
    expect({ 1 }).to.be.empty()
  end)
end)
test("a table with only non-array keys (# == 0) still correctly counts as non-empty", function()
  expectAssertionFails(function()
    expect({ a = 1 }).to.be.empty()
  end)
end)
test("non-empty string fails", function()
  expectAssertionFails(function()
    expect("x").to.be.empty()
  end)
end)
test("negation works as usual", function()
  expect({ 1, 2 }).to["not"].be.empty()
end)

print(string.format("\n%d passed, %d failed", passed, failed))
if failed > 0 then os.exit(1) end

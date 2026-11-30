-- chai_each_spec.lua
-- Run with: lua chai_each_spec.lua
--
-- Covers: .each()/.every()/.any() (running the rest of the chain against
-- every table element), and the auto-naming that makes .property()/.length()
-- extend a named value's label (Element -> Element.name / Element.length).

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

print("== .each()/.every(): every element must pass ==")
test("passes when every element satisfies the check", function()
  expect({ 2, 4, 6 }).to.each.be.above(0)
end)
test(".every is an alias for .each", function()
  expect({ 2, 4, 6 }).to.every.be.above(0)
end)
test("fails (single failure, surfaced directly) when exactly one element doesn't", function()
  local err = expectAssertionFails(function()
    expect({ 2, 4, 6 }, "Numbers").to.each.be.above(3)
  end)
  if not tostring(err):find("Numbers[1]", 1, true) then
    error("expected the failing element's name in the message, got: " .. tostring(err))
  end
end)
test("fails (combined) when multiple elements don't, listing every failing index", function()
  local err = expectAssertionFails(function()
    expect({ 2, 4, 6 }, "Numbers").to.each.be.above(5)
  end)
  if not tostring(err):find("2 of 3 elements failed", 1, true) then
    error("expected a '2 of 3 elements failed' summary, got: " .. tostring(err))
  end
  if not (tostring(err):find("Numbers[1]", 1, true) and tostring(err):find("Numbers[2]", 1, true)) then
    error("expected both failing indices mentioned, got: " .. tostring(err))
  end
end)
test("rejects a non-table value with a clear error", function()
  local ok, err = pcall(function() expect(5).to.each.be.above(0) end)
  if ok then error("expected a hard error for a non-table value") end
  if not tostring(err):find("table", 1, true) then
    error("expected a clear type error, got: " .. tostring(err))
  end
end)

print("\n== .any(): at least one element must pass ==")
test("passes when at least one element satisfies the check", function()
  expect({ 1, 2, 99 }).to.any.equal(99)
end)
test("fails, listing every alternative, when none do", function()
  local err = expectAssertionFails(function()
    expect({ 1, 2, 3 }, "Numbers").to.any.equal(99)
  end)
  if not tostring(err):find("at least one element to pass", 1, true) then
    error("expected the 'any' wording, got: " .. tostring(err))
  end
  if not tostring(err):find("Numbers[3]", 1, true) then
    error("expected every alternative listed, got: " .. tostring(err))
  end
end)

print("\n== .each/.any apply the *entire rest* of the chain per element ==")
test("multiple chained assertions after .each all apply per element", function()
  expect({ 4, 6, 8 }).to.each.be.above(0)["and"].be.below(10)
end)
test("a failing step means later steps are skipped for that element only (short-circuit per element)", function()
  -- element 2 ("b", a string) fails .above(0) (not a number) -- that
  -- failure should be what's reported, not a confusing second failure
  -- from .below(10) trying to run on a string afterwards.
  local err = expectAssertionFails(function()
    expect({ 4, "b", 8 }).to.each.be.above(0)["and"].be.below(10)
  end)
  if not tostring(err):find("number", 1, true) then
    error("expected the .above() type-check failure (the first one), got: " .. tostring(err))
  end
end)
test("not/deep/strict set after .each apply per element, not to the aggregate", function()
  expect({ 1, 2, 3 }).to.each["not"].equal(99)
end)
test("not/deep/strict set before .each also apply per element (order doesn't matter)", function()
  expect({ 1, 2, 3 }).to["not"].each.equal(99)
end)

print("\n== auto-naming: .property()/.length() extend a named value's label ==")
test("a named object's property gets a derived name (Parent.key)", function()
  local err = expectAssertionFails(function()
    expect({ user = { age = 30 } }, "Response").to.have.property("user")
      .that.has.property("age").that.equals(99)
  end)
  if not tostring(err):find("Response.user.age", 1, true) then
    error("expected the derived dotted name, got: " .. tostring(err))
  end
end)
test("without a name, .property() still just falls back to inspecting the value (unchanged behavior)", function()
  local err = expectAssertionFails(function()
    expect({ age = 30 }).to.have.property("age").that.equals(99)
  end)
  if not tostring(err):find("expected 30 to equal 99", 1, true) then
    error("expected the plain inspected-value message, got: " .. tostring(err))
  end
end)
test("a named value's .length() gets a derived name (Parent.length)", function()
  local err = expectAssertionFails(function()
    expect({ 1, 2, 3 }, "Numbers").to.have.length(5)
  end)
  if not tostring(err):find("Numbers.length", 1, true) then
    error("expected the derived '.length' name, got: " .. tostring(err))
  end
end)
test("chaining after .length() keeps using the derived name too", function()
  local err = expectAssertionFails(function()
    expect({ 1, 2, 3 }, "Numbers").to.have.length().above(5)
  end)
  if not tostring(err):find("Numbers.length", 1, true) then
    error("expected the derived name to persist through further chaining, got: " .. tostring(err))
  end
end)
test("auto-naming composes with .each: Parent[i].property", function()
  local err = expectAssertionFails(function()
    expect({ { id = 1 }, { id = 2 } }, "Items").to.each.have.property("id").that.equals(1)
  end)
  if not tostring(err):find("Items[2].id", 1, true) then
    error("expected the composed each+property name, got: " .. tostring(err))
  end
end)

print("\n== .each/.any inside a chai.suite(...) (deferred mode) ==")
test(".each defers correctly and reports through the suite like any other chain", function()
  local chai = require("chai")
  local err = expectAssertionFails(function()
    chai.suite(function()
      expect(5).to.equal(5)                          -- passes
      expect({ 1, 2, 3 }, "Numbers").to.each.above(5) -- fails, all 3
      expect(10).to.equal(10)                         -- independent, still passes
    end)
  end)
  if not tostring(err):find("elements failed", 1, true) then
    error("expected the each-failure to surface through the suite, got: " .. tostring(err))
  end
end)
test(".each still short-circuits per-element inside a suite, and .fail() isn't fanned out", function()
  local chai = require("chai")
  chai.suite(function()
    expect({ 1, 2, 3 }).to.each.equal(99).fail() -- the .each step fails -> .fail() catches it
  end)
end)

print(string.format("\n%d passed, %d failed", passed, failed))
if failed > 0 then os.exit(1) end

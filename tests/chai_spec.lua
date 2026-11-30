-- chai_spec.lua
-- Run with: lua chai_spec.lua
--
-- This is a tiny hand-rolled test runner (not a chai feature) just to prove
-- out chai.lua's behavior. Each `test(name, fn)` runs `fn` in a pcall; if
-- `fn` throws, the test fails and the error message is printed.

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

-- Helper to assert that a chai call itself throws (i.e. a *broken* assertion
-- correctly raises). Used to test the negative paths.
local function expectAssertionFails(fn)
  local ok = pcall(fn)
  if ok then
    error("expected the assertion to fail, but it passed", 2)
  end
end

print("== equal / equals ==")
test("equal: strict equality passes", function()
  expect(5).to.equal(5)
end)
test("equal: mismatch fails", function()
  expectAssertionFails(function() expect(5).to.equal(6) end)
end)
-- `not` is a reserved word in Lua, so dot syntax like `expect(5).to.not.equal(6)`
-- cannot be parsed. Use bracket syntax or the `.Not` alias instead:
test("equal: .not inverts correctly (bracket syntax)", function()
  expect(5).to["not"].equal(6)
end)
test("equal: .Not inverts correctly (alias)", function()
  expect(5).to.Not.equal(6)
end)
test("equal: .not on a true equality correctly fails", function()
  expectAssertionFails(function()
    expect(5).to["not"].equal(5)
  end)
end)

print("\n== deep equal (.eql and .deep.equal) ==")
test("eql: deep tables match", function()
  expect({1, {2, 3}}).to.eql({1, {2, 3}})
end)
test("eql: deep tables mismatch fails", function()
  expectAssertionFails(function() expect({1, {2, 3}}).to.eql({1, {2, 4}}) end)
end)
test("deep.equal: same as eql when chained", function()
  expect({a = 1, b = {c = 2}}).to.deep.equal({a = 1, b = {c = 2}})
end)
test("equal (non-deep): same-shape tables are NOT equal (different refs)", function()
  expectAssertionFails(function()
    expect({1, 2}).to.equal({1, 2})
  end)
end)

print("\n== type checks (.a / .an) ==")
test("a: string type", function()
  expect("hello").to.be.a("string")
end)
test("a: number type", function()
  expect(42).to.be.a("number")
end)
test("an: table type", function()
  expect({}).to.be.an("table")
end)
test("a: wrong type fails", function()
  expectAssertionFails(function() expect(5).to.be.a("string") end)
end)

print("\n== property ==")
test("property: exists", function()
  expect({ name = "Ada" }).to.have.property("name")
end)
test("property: exists with value", function()
  expect({ name = "Ada" }).to.have.property("name", "Ada")
end)
test("property: chains onto the value", function()
  expect({ name = "Ada" }).to.have.property("name").that.equals("Ada")
end)
test("property: missing fails", function()
  expectAssertionFails(function() expect({}).to.have.property("missing") end)
end)

print("\n== include / contain ==")
test("include: array contains element", function()
  expect({ 1, 2, 3 }).to.include(2)
end)
test("include: string contains substring", function()
  expect("hello world").to.include("world")
end)
test("include: object subset", function()
  expect({ a = 1, b = 2, c = 3 }).to.include({ a = 1, c = 3 })
end)
test("include: missing element fails", function()
  expectAssertionFails(function() expect({ 1, 2, 3 }).to.include(9) end)
end)
test("include: .not.include passes when absent", function()
  expect({ 1, 2, 3 }).to["not"].include(9)
end)

print("\n== throw ==")
test("throw: function that errors", function()
  expect(function() error("boom") end).to.throw()
end)
test("throw: matches substring", function()
  expect(function() error("something went boom here") end).to.throw("boom")
end)
test("throw: function that does not error fails", function()
  expectAssertionFails(function()
    expect(function() return 1 end).to.throw()
  end)
end)
test("throw: wrong message fails", function()
  expectAssertionFails(function()
    expect(function() error("boom") end).to.throw("kaboom")
  end)
end)

print("\n== numeric comparisons ==")
test("above/gt: passes when greater", function()
  expect(10).to.be.above(5)
  expect(10).to.be.gt(5)
  expect(10).to.be.greaterThan(5)
end)
test("above: fails when not greater", function()
  expectAssertionFails(function() expect(5).to.be.above(5) end)
end)
test("least/gte: passes when equal or greater", function()
  expect(5).to.be.at.least(5)
  expect(6).to.be.gte(5)
end)
test("below/lt: passes when smaller", function()
  expect(3).to.be.below(5)
  expect(3).to.be.lt(5)
end)
test("most/lte: passes when equal or smaller", function()
  expect(5).to.be.at.most(5)
  expect(4).to.be.lte(5)
end)
test("within: passes inside range", function()
  expect(7).to.be.within(5, 10)
end)
test("within: fails outside range", function()
  expectAssertionFails(function() expect(11).to.be.within(5, 10) end)
end)
test("closeTo/approximately: matches to the given number of decimal places", function()
  expect(3.14159).to.be.closeTo(3.14, 2)
  expect(3.14159).to.be.approximately(3.14, 2)
end)
test("closeTo: fails when the difference exceeds the given precision", function()
  expectAssertionFails(function() expect(3.15).to.be.closeTo(3.14, 2) end)
end)
test("closeTo: defaults to 2 decimal places when precision is omitted", function()
  expect(3.14159).to.be.closeTo(3.14)
  expectAssertionFails(function() expect(3.16).to.be.closeTo(3.14) end)
end)
test("above: non-number raises a clear error", function()
  local ok, err = pcall(function() expect("nope").to.be.above(5) end)
  if ok then error("expected an error for non-numeric .above() target") end
  if not tostring(err):find("number") then
    error("expected error message to mention 'number', got: " .. tostring(err))
  end
end)

print("\n== or combinator (requires an active chai.suite(...)) ==")
local chai = require("chai")
test("or: passes if the first alternative passes", function()
  chai.suite(function()
    chai.Or(
      expect(5).to.equal(5),
      expect(5).to.equal(999)
    )
  end)
end)
test("or: passes if only the second alternative passes", function()
  chai.suite(function()
    chai.Or(
      expect(5).to.equal(1),
      expect(5).to.equal(5)
    )
  end)
end)
test("or: fails if all alternatives fail", function()
  expectAssertionFails(function()
    chai.suite(function()
      chai["or"](
        expect(5).to.equal(1),
        expect(5).to.equal(2)
      )
    end)
  end)
end)
test("or: outside any suite, errors clearly instead of silently misbehaving", function()
  local ok, err = pcall(function()
    -- Both alternatives must pass immediately (no active suite means no
    -- deferral), otherwise the first one throws during argument evaluation
    -- itself, before chai.Or(...) is even called -- that's a different
    -- (and separately-tested) failure mode, not the one this test targets.
    chai.Or(
      expect(5).to.equal(5),
      expect(5).to.equal(5)
    )
  end)
  if ok then
    error("expected chai.Or(...) to require an active suite")
  end
  if not tostring(err):find("chai.suite", 1, true) then
    error("expected a hint about needing chai.suite(...), got: " .. tostring(err))
  end
end)

print(string.format("\n%d passed, %d failed", passed, failed))
if failed > 0 then os.exit(1) end

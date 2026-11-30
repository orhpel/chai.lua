-- chai_extras_spec.lua
-- Run with: lua chai_extras_spec.lua
--
-- Covers: .instanceOf/.instanceof, spy .threw()/.calledBefore()/.calledAfter(),
-- spy:reset(), and .a("spy") via the Spy metatable's __name.

local chai = require("chai")
local expect = chai.expect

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

print("== .instanceOf / .instanceof ==")
local Animal = {}
Animal.__index = Animal
function Animal.new(name) return setmetatable({ name = name }, Animal) end

local Dog = setmetatable({}, Animal) -- Dog inherits from Animal
Dog.__index = Dog
function Dog.new(name) return setmetatable({ name = name }, Dog) end

test("matches the exact metatable", function()
  expect(Animal.new("Rex")).to.be.instanceOf(Animal)
end)
test("matches a superclass via the metatable chain (single inheritance)", function()
  expect(Dog.new("Rex")).to.be.instanceOf(Animal)
end)
test("an Animal is NOT an instance of Dog (not a subclass relationship)", function()
  expectAssertionFails(function()
    expect(Animal.new("Rex")).to.be.instanceOf(Dog)
  end)
end)
test("a plain table with no matching metatable fails", function()
  expectAssertionFails(function()
    expect({ name = "Rex" }).to.be.instanceOf(Animal)
  end)
end)
test(".instanceof (lowercase) is an alias", function()
  expect(Dog.new("Rex")).to.be.instanceof(Dog)
end)
test("rejects a non-table class argument with a clear error", function()
  local ok, err = pcall(function() expect(Dog.new("Rex")).to.be.instanceOf("not a class") end)
  if ok then error("expected a hard error for a non-table class argument") end
  if not tostring(err):find("table", 1, true) then
    error("expected a clear type error, got: " .. tostring(err))
  end
end)

print("\n== .a(\"spy\"): spies are typed via the Spy metatable's __name ==")
test("a spy identifies itself as a 'spy' via .a()", function()
  expect(chai.spy()).to.be.a("spy")
end)

print("\n== spy .threw([matcher]) ==")
test("passes when the wrapped function raised on some call", function()
  local spy = chai.spyOn({ risky = function() error("boom") end }, "risky")
  pcall(spy) -- the spy re-raises, so we need to swallow it here ourselves
  expect(spy).to.have.threw()
end)
test("fails when the wrapped function never raised", function()
  local spy = chai.spy(function() return 42 end)
  spy()
  expectAssertionFails(function()
    expect(spy).to.have.threw()
  end)
end)
test("a spy still transparently re-raises the original error to its caller", function()
  local spy = chai.spy(function() error("original boom") end)
  local ok, err = pcall(spy)
  if ok then error("expected the spy to re-raise") end
  if not tostring(err):find("original boom", 1, true) then
    error("expected the original error message to pass through unchanged, got: " .. tostring(err))
  end
end)
test("with a matcher, also checks the caught error message", function()
  local spy = chai.spy(function() error("boom") end)
  pcall(spy)
  expect(spy).to.have.threw("boom")
  expectAssertionFails(function()
    expect(spy).to.have.threw("something else")
  end)
end)
test("a wrapped function's normal return value still passes through untouched", function()
  local spy = chai.spy(function(a, b) return a + b, a - b end)
  local sum, diff = spy(5, 2)
  if sum ~= 7 or diff ~= 3 then
    error(string.format("expected 7, 3 to pass through, got %s, %s", tostring(sum), tostring(diff)))
  end
end)

print("\n== spy .calledBefore(other) / .calledAfter(other) ==")
test("orders calls across two different spies correctly", function()
  local setup = chai.spy()
  local teardown = chai.spy()
  setup()
  teardown()
  expect(setup).to.have.been.calledBefore(teardown)
  expect(teardown).to.have.been.calledAfter(setup)
end)
test("fails when the order is actually reversed", function()
  local first = chai.spy()
  local second = chai.spy()
  second()
  first()
  expectAssertionFails(function()
    expect(first).to.have.been.calledBefore(second)
  end)
end)
test("fails when either spy was never called", function()
  local a = chai.spy()
  local b = chai.spy()
  b()
  expectAssertionFails(function()
    expect(a).to.have.been.calledBefore(b) -- a was never called
  end)
end)

print("\n== spy:reset() ==")
test("clears recorded calls without restoring a spyOn'd function", function()
  local mymodule = { greet = function() return "hi" end }
  local spy = chai.spyOn(mymodule, "greet")
  mymodule.greet()
  expect(spy).to.have.been.calledOnce()
  spy:reset()
  expect(spy).to["not"].have.been.called()
  -- still patched in (not restored) -- calling it again gets recorded again
  mymodule.greet()
  expect(spy).to.have.been.calledOnce()
  spy:restore()
end)

print(string.format("\n%d passed, %d failed", passed, failed))
if failed > 0 then os.exit(1) end

-- chai_spy_spec.lua
-- Run with: lua chai_spy_spec.lua
--
-- Covers: chai.spy(fn), chai.spyOn(target, key) + :restore(), and the
-- .called()/.calledOnce()/.calledTimes(n)/.calledWith(...) assertions.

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

print("== chai.spy(fn): standalone call-tracking wrapper ==")
test("records that it was called", function()
  local onDone = chai.spy()
  onDone()
  expect(onDone).to.have.been.called()
end)
test(".called fails when never invoked", function()
  local onDone = chai.spy()
  expectAssertionFails(function()
    expect(onDone).to.have.been.called()
  end)
end)
test("still forwards to the wrapped function and returns its result", function()
  local double = chai.spy(function(x) return x * 2 end)
  local result = double(21)
  if result ~= 42 then
    error("expected the wrapped function's return value to pass through, got " .. tostring(result))
  end
  expect(double).to.have.been.calledOnce()
end)
test(".calledOnce fails on zero or multiple calls", function()
  local spy = chai.spy()
  expectAssertionFails(function() expect(spy).to.have.been.calledOnce() end)
  spy()
  spy()
  expectAssertionFails(function() expect(spy).to.have.been.calledOnce() end)
end)
test(".calledTimes(n) checks an exact count", function()
  local spy = chai.spy()
  spy(); spy(); spy()
  expect(spy).to.have.been.calledTimes(3)
  expectAssertionFails(function()
    expect(spy).to.have.been.calledTimes(2)
  end)
end)
test(".calledWith(...) matches positional args on any recorded call", function()
  local spy = chai.spy()
  spy(1, "a")
  spy(2, "b")
  expect(spy).to.have.been.calledWith(2, "b")
  expectAssertionFails(function()
    expect(spy).to.have.been.calledWith(3, "c")
  end)
end)
test(".deep.calledWith(...) deep-compares table arguments", function()
  local spy = chai.spy()
  spy({ a = 1, b = { 2, 3 } })
  expect(spy).to.have.been.deep.calledWith({ a = 1, b = { 2, 3 } })
  expectAssertionFails(function()
    -- without .deep, table args never match via == (different table identity)
    expect(spy).to.have.been.calledWith({ a = 1, b = { 2, 3 } })
  end)
end)

print("\n== chai.spyOn(target, key): monkey-patch an existing function ==")
test("records calls made through the original call site, unchanged", function()
  local mymodule = {
    doSomething = function(x) return x + 1 end,
  }
  local spy = chai.spyOn(mymodule, "doSomething")

  local function runCodeUnderTest()
    return mymodule.doSomething(41)
  end

  local result = runCodeUnderTest()
  if result ~= 42 then
    error("expected the original function's behavior to be preserved, got " .. tostring(result))
  end
  expect(spy).to.have.been.calledOnce()
  expect(spy).to.have.been.calledWith(41)
  spy:restore()
  if mymodule.doSomething ~= spy.fn then
    error("expected :restore() to put the original function back")
  end
end)
test(":restore() puts the exact original function reference back", function()
  local original = function() return "original" end
  local mymodule = { doSomething = original }
  local spy = chai.spyOn(mymodule, "doSomething")
  spy:restore()
  if mymodule.doSomething() ~= "original" then
    error("expected the restored function to behave like the original")
  end
end)
test("spyOn errors clearly when the target key isn't a function", function()
  local mymodule = { notAFunction = 42 }
  local ok, err = pcall(function() chai.spyOn(mymodule, "notAFunction") end)
  if ok then
    error("expected chai.spyOn to reject a non-function target")
  end
  if not tostring(err):find("not a function", 1, true) then
    error("expected a clear error message, got: " .. tostring(err))
  end
end)

print("\n== spies work the same inside a chai.suite(...), no special integration needed ==")
test("spy assertions collect and report like any other assertion in a suite", function()
  local err = expectAssertionFails(function()
    chai.suite(function()
      local spy = chai.spy()
      expect(spy).to.have.been.called() -- fails: never called
      expect(5).to.equal(5)             -- independent, still passes
    end)
  end)
  if not tostring(err):find("have been called", 1, true) then
    error("expected the spy assertion failure to be reported, got: " .. tostring(err))
  end
end)
test("spyOn + restore works fine as plain code inside a suite callback", function()
  chai.suite(function()
    local mymodule = { greet = function(name) return "hi " .. name end }
    local spy = chai.spyOn(mymodule, "greet")
    mymodule.greet("Ada")
    expect(spy).to.have.been.calledWith("Ada")
    spy:restore()
  end)
end)

print("\n== inspect(): spies render readably instead of a raw table dump ==")
test("a spy's failure message mentions 'spy(N calls)' rather than a table address", function()
  local spy = chai.spy()
  spy()
  spy()
  local err = expectAssertionFails(function()
    expect(spy).to.have.been.calledTimes(5)
  end)
  if not tostring(err):find("spy(2 calls)", 1, true) then
    error("expected a readable spy summary in the message, got: " .. tostring(err))
  end
end)

print(string.format("\n%d passed, %d failed", passed, failed))
if failed > 0 then os.exit(1) end

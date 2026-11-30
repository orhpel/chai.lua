-- chai_suite_spec.lua
-- Run with: lua chai_suite_spec.lua
--
-- Demonstrates chai.suite(), the new chai.Or(...) style, and @{token}
-- based error messages. Same tiny hand-rolled test runner as chai_spec.lua.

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

print("== suite: happy path ==")
test("suite: all passing assertions just pass, in order", function()
  chai.suite(function()
    expect(1).to.equal(1)
    expect("a").to.equal("a")
    expect({1, 2}).to.include(2)
  end)
end)

print("\n== suite: independent chains still run after one fails ==")
test("suite: reports every failing chain, not just the first", function()
  local err = expectAssertionFails(function()
    chai.suite(function()
      expect(1).to.equal(1) -- passes
      expect(2).to.equal(3) -- fails
      expect(4).to.equal(5) -- also fails, must still be reported
    end)
  end)
  if not tostring(err):find("2 of 3") then
    error("expected combined error to mention '2 of 3', got: " .. tostring(err))
  end
end)

print("\n== suite: a failing step skips the rest of *its own* chain ==")
test("suite: .property failing means .equals never even runs", function()
  local err = expectAssertionFails(function()
    chai.suite(function()
      expect({}).to.have.property("missing").that.equals(1)
    end)
  end)
  -- Should mention the missing property, not a bogus "equals" failure
  -- (there's nothing to compare .equals(1) against, since property never matched).
  if not tostring(err):find("missing") then
    error("expected the property failure message, got: " .. tostring(err))
  end
end)

print("\n== suite: a later .Not on the same chain doesn't retroactively flip an earlier queued check ==")
test("suite: .Not.equal(6).and.Not.equal(5) -- first check passes, second legitimately fails", function()
  local err = expectAssertionFails(function()
    chai.suite(function()
      expect(5).to.Not.equal(6).And.Not.equal(5)
    end)
  end)
  -- Without snapshotting flags at collection time, the second .Not would
  -- retroactively flip the *first* check too (since both live on the same
  -- self.flags table and neither had run yet when the second .Not fired).
  -- Correct behavior: check 1 (not equal 6) passes; check 2 (not equal 5)
  -- legitimately fails, since 5 does equal 5.
  if not tostring(err):find("not equal 5", 1, true) then
    error("expected the failure to be the second (Not.equal(5)) check, got: " .. tostring(err))
  end
  if tostring(err):find("to equal 6", 1, true) then
    error("the first (Not.equal(6)) check should have passed silently, but its failure leaked through: " .. tostring(err))
  end
end)

print("\n== suite: Or without the pcall-wrapper workaround ==")
test("or: passes when the first alternative matches", function()
  chai.suite(function()
    chai.Or(
      expect(5).to.equal(5),
      expect(5).to.equal(999)
    )
  end)
end)
test("or: passes when only the second alternative matches", function()
  chai.suite(function()
    chai.Or(
      expect(5).to.equal(1),
      expect(5).to.equal(5)
    )
  end)
end)
test("or: fails (and is reported) when no alternative matches", function()
  expectAssertionFails(function()
    chai.suite(function()
      chai.Or(
        expect(5).to.equal(1),
        expect(5).to.equal(2)
      )
    end)
  end)
end)
test("or: sits alongside other independent assertions in the same suite", function()
  local err = expectAssertionFails(function()
    chai.suite(function()
      expect(5).to.equal(5) -- passes
      chai.Or(
        expect(5).to.equal(1),
        expect(5).to.equal(2)
      ) -- fails (both alternatives do)
      expect(10).to.equal(10) -- still runs, still passes
    end)
  end)
  -- Only one of the three suite entries failed (the Or group), so M.suite
  -- surfaces that single failure directly instead of wrapping it in
  -- "1 of 3 assertions failed" boilerplate. Both alternatives should show up.
  if not (tostring(err):find("equal 1", 1, true) and tostring(err):find("equal 2", 1, true)) then
    error("expected both Or alternatives mentioned in the failure, got: " .. tostring(err))
  end
end)

print("\n== chai.Or requires an active chai.suite(...) ==")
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

print("\n== @{token} messages ==")
test("equal: default message uses the inspected value when no name given", function()
  local err = expectAssertionFails(function() expect(5).to.equal(6) end)
  if not tostring(err):find("expected 5 to equal 6", 1, true) then
    error("expected token-filled message, got: " .. tostring(err))
  end
end)
test("equal: expect(value, name) makes @{self} show the given name", function()
  local err = expectAssertionFails(function() expect(5, "retries").to.equal(6) end)
  if not tostring(err):find("expected retries to equal 6", 1, true) then
    error("expected name-aware message, got: " .. tostring(err))
  end
end)
test("within: @{min}/@{max} tokens both show up", function()
  local err = expectAssertionFails(function() expect(11).to.be.within(5, 10) end)
  if not tostring(err):find("5..10", 1, true) then
    error("expected @{min}..@{max} to render as 5..10, got: " .. tostring(err))
  end
end)
test("@{not}: empty when no .not modifier was used", function()
  local err = expectAssertionFails(function() expect(5).to.equal(6) end)
  if not tostring(err):find("to equal 6", 1, true) then
    error("expected @{not} to render as '', got: " .. tostring(err))
  end
  if tostring(err):find("to not equal", 1, true) then
    error("did not expect a 'not' in a non-negated failure, got: " .. tostring(err))
  end
end)
test("@{not}: renders as 'not ' when .not was used, via the shared posTemplate", function()
  local err = expectAssertionFails(function() expect(5).to["not"].equal(5) end)
  if not tostring(err):find("to not equal 5", 1, true) then
    error("expected @{not} to render as 'not ', got: " .. tostring(err))
  end
end)

print(string.format("\n%d passed, %d failed", passed, failed))
if failed > 0 then os.exit(1) end

--[[
  spec/watch_assertions_spec.lua

  Tests for the assertion.lua methods built on top of chai.watch()'s
  .mutations/.reads lists: .mutated(), .mutatedTimes(), .mutatedFrom(),
  .mutatedTo(), .read(), .readTimes() -- plus requireWatch()'s type
  guard. The .calls-based assertions (.called()/.calledWith()/etc.)
  already had coverage via isSpy() accepting TableWatch; not re-tested
  here except where a watch()-specific quirk is worth pinning down.

  Uses the project's testsuite.lua -- see watch_spec.lua's header for the
  same notes on describe/it/expect being installed as globals and no
  reporter being wired up here.

  Note on asserting a NEGATIVE case (a chain that should fail): a plain
  pcall() around an expect(...) chain does NOT work for this inside an
  it() block. it() runs its body inside chai.suite(...) (see
  testsuite.lua), and once a suite is active, every expect(...) method
  call is deferred (queued, not evaluated) -- see chai/suite.lua's
  registerChain(). Nothing throws synchronously, so pcall() around a
  single chain always reports "ok" regardless of whether that assertion
  would eventually fail; the real check only happens once the suite runs
  its collected chains at the very end of it(). Use chai's own .fail()
  instead (see init.lua's ".fail([matcher])" docs) -- it's built for
  exactly this: "succeeds when the *previous step in the same chain*
  failed", and works correctly inside an active suite since it's just
  another queued step in the same chain, e.g.:
    expect(w).to.have.been.mutated("y").fail()
  instead of the (here, non-functional) pattern:
    pcall(function() expect(w).to.have.been.mutated("y") end)
]]

package.path = "./?.lua;" .. package.path
local TestSuite = require("testsuite").TestSuite
local chai = require("chai")

local root = TestSuite("chai.watch() assertions", function()

  describe(".mutated([key])", function()
    it("passes when ANY property was written", function()
      local w = chai.watch({ x = 1 })
      w.x = 2
      expect(w).to.have.been.mutated()
    end)

    it("fails when nothing was ever written", function()
      local w = chai.watch({ x = 1 })
      local _ = w.x -- a read, not a write
      expect(w).to.have.been.mutated().fail()
    end)

    it("passes when that specific key was written", function()
      local w = chai.watch({ x = 1, y = 1 })
      w.x = 2
      expect(w).to.have.been.mutated("x")
    end)

    it("fails when a DIFFERENT key was written", function()
      local w = chai.watch({ x = 1, y = 1 })
      w.x = 2
      expect(w).to.have.been.mutated("y").fail()
    end)
  end)

  describe(".mutatedTimes(n [, key])", function()
    it("counts all mutations regardless of key", function()
      local w = chai.watch({ x = 1, y = 1 })
      w.x = 2
      w.y = 2
      expect(w).to.have.been.mutatedTimes(2)
    end)

    it("counts only mutations to the given key", function()
      local w = chai.watch({ x = 1, y = 1 })
      w.x = 2
      w.x = 3
      w.y = 2
      expect(w).to.have.been.mutatedTimes(2, "x")
      expect(w).to.have.been.mutatedTimes(1, "y")
    end)

    it("fails on a count mismatch", function()
      local w = chai.watch({ x = 1 })
      w.x = 2
      expect(w).to.have.been.mutatedTimes(2).fail()
    end)

    it("passes with 0 when nothing was written", function()
      local w = chai.watch({ x = 1 })
      expect(w).to.have.been.mutatedTimes(0)
    end)
  end)

  describe(".mutatedFrom(old [, key])", function()
    it("passes when some mutation's oldValue matches", function()
      local w = chai.watch({ x = 1 })
      w.x = 2
      expect(w).to.have.been.mutatedFrom(1)
    end)

    it("fails when no mutation had that oldValue", function()
      local w = chai.watch({ x = 1 })
      w.x = 2
      expect(w).to.have.been.mutatedFrom(99).fail()
    end)

    it("restricts the match to a specific key", function()
      local w = chai.watch({ x = 1, y = 10 })
      w.x = 2
      w.y = 20
      expect(w).to.have.been.mutatedFrom(1, "x")
      -- y's oldValue was 10, not 1 -- .mutatedFrom(1, "y") must fail
      expect(w).to.have.been.mutatedFrom(1, "y").fail()
    end)

    it("uses == by default, not deepEqual", function()
      local w = chai.watch({ x = { 1, 2 } })
      w.x = { 3, 4 }
      -- oldValue is the SAME table reference as the literal below only
      -- if compared by identity -- a fresh equal-looking table is a
      -- different reference, so plain == must fail here without .deep.
      expect(w).to.have.been.mutatedFrom({ 1, 2 }).fail()
    end)

    it("uses deepEqual for structural matches with .deep", function()
      local w = chai.watch({ x = { 1, 2 } })
      w.x = { 3, 4 }
      expect(w).to.deep.have.been.mutatedFrom({ 1, 2 })
    end)
  end)

  describe(".mutatedTo(new [, key])", function()
    it("passes when some mutation's newValue matches", function()
      local w = chai.watch({ x = 1 })
      w.x = 2
      expect(w).to.have.been.mutatedTo(2)
    end)

    it("fails when no mutation had that newValue", function()
      local w = chai.watch({ x = 1 })
      w.x = 2
      expect(w).to.have.been.mutatedTo(99).fail()
    end)

    it("restricts the match to a specific key", function()
      local w = chai.watch({ x = 1, y = 1 })
      w.x = 2
      w.y = 5
      expect(w).to.have.been.mutatedTo(2, "x")
      expect(w).to.have.been.mutatedTo(2, "y").fail()
    end)

    it("uses deepEqual for structural matches with .deep", function()
      local w = chai.watch({ x = { 1, 2 } })
      w.x = { 3, 4 }
      expect(w).to.deep.have.been.mutatedTo({ 3, 4 })
    end)
  end)

  describe(".read([key])", function()
    it("passes when ANY property was read", function()
      local w = chai.watch({ x = 1 })
      local _ = w.x
      expect(w).to.have.been.read()
    end)

    it("fails when nothing was ever read", function()
      local w = chai.watch({ x = 1 })
      w.x = 2 -- a write, not a read
      expect(w).to.have.been.read().fail()
    end)

    it("passes when that specific key was read", function()
      local w = chai.watch({ x = 1, y = 1 })
      local _ = w.x
      expect(w).to.have.been.read("x")
    end)

    it("fails when a DIFFERENT key was read", function()
      local w = chai.watch({ x = 1, y = 1 })
      local _ = w.x
      expect(w).to.have.been.read("y").fail()
    end)
  end)

  describe(".readTimes(n [, key])", function()
    it("counts all reads regardless of key", function()
      local w = chai.watch({ x = 1, y = 1 })
      local _a = w.x
      local _b = w.y
      expect(w).to.have.been.readTimes(2)
    end)

    it("counts only reads of the given key", function()
      local w = chai.watch({ x = 1, y = 1 })
      local _a = w.x
      local _b = w.x
      local _c = w.y
      expect(w).to.have.been.readTimes(2, "x")
      expect(w).to.have.been.readTimes(1, "y")
    end)

    it("fails on a count mismatch", function()
      local w = chai.watch({ x = 1 })
      local _ = w.x
      expect(w).to.have.been.readTimes(5).fail()
    end)
  end)

  describe("requireWatch() type guard", function()
    it("rejects .mutated() against a plain chai.spy() (not a TableWatch)", function()
      local s = chai.spy()
      s()
      expect(s).to.have.been.mutated().fail()
    end)

    it("rejects .read() against a plain chai.spy() (not a TableWatch)", function()
      local s = chai.spy()
      s()
      expect(s).to.have.been.read().fail()
    end)

    it("rejects .mutated() against a plain table (not a watch proxy)", function()
      expect({ x = 1 }).to.have.been.mutated().fail()
    end)

    it("raises a clear guard error (not a Lua crash) for nil", function()
      -- requireWatch()'s error is a genuine Lua error() (a programmer-
      -- error guard, not a normal assertion mismatch) raised the moment
      -- .mutated() runs -- but "the moment .mutated() runs" is itself
      -- deferred while a suite is active (see the file header note), so
      -- even this guard-error case needs .fail() here, same as the
      -- ordinary mismatch cases above -- .fail()'s own docs say it
      -- catches "any Lua error, not just a normal assertion mismatch",
      -- which covers exactly this.
      expect(nil).to.have.been.mutated().fail().that.match("chai%.watch")
    end)
  end)

  describe(".calls-based assertions still work against TableWatch", function()
    -- full coverage lives implicitly via isSpy(), exercised in Session 2 --
    -- this is just a spot check that .called() etc. aren't broken by the
    -- watch()-specific machinery.
    it(".called() works against chai.watch()", function()
      local w = chai.watch({ greet = function() end })
      w:greet()
      expect(w).to.have.been.called()
    end)

    it("a single proxy independently tracks calls, mutations, and reads", function()
      local w = chai.watch({ x = 1, greet = function() end })
      local _ = w.x
      w.x = 2
      w:greet()
      expect(w).to.have.been.called()
      expect(w).to.have.been.mutated()
      expect(w).to.have.been.read()
    end)
  end)

end)

-- ============================================================
-- Report (no reporter.lua wired up here -- see file header)
-- ============================================================

print(string.format(
  "watch_assertions_spec (\"%s\"): %d passed, %d failed (of %d total)",
  root.name, root.passCount, root.failCount, root.testCount
))

local function printFailures(node, prefix)
  for _, key in ipairs(node.order) do
    local result = node.results[key]
    if node.childNodes[key] then
      printFailures(node.childNodes[key], prefix .. key .. " > ")
    elseif result ~= true then
      print(string.format("  FAIL: %s%s\n    %s", prefix, key, tostring(result[1])))
    end
  end
end
printFailures(root, "")

if root.failCount > 0 then
  os.exit(1)
end

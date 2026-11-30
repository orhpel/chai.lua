--[[
  spec/watch_spec.lua

  Tests for chai.watch() / TableWatch itself (chai/spy.lua): the proxy
  mechanics -- shallow/deep tracking, cycles, reserved keys, __eq/__len/
  __chaiUnwrap, and the call-wrapper's pcall/threw behavior. Assertions
  built *on top of* TableWatch (.mutated()/.read()/etc., in
  chai/assertion.lua) are covered separately in watch_assertions_spec.lua
  -- this file only checks that the proxy itself records the right data
  and behaves correctly as a Lua value (identity, length, structural
  comparison passthrough).

  Uses the project's testsuite.lua (TestSuite/describe/it/expect --
  installed as globals for the duration of the TestSuite(...) callback,
  see testsuite.lua's header). No reporter is wired up here -- this file
  reads the returned SuiteNode directly for a plain pass/fail summary;
  hand `root` to reporter.lua instead if/when that's wanted.
]]

package.path = "./?.lua;" .. package.path
local TestSuite = require("testsuite").TestSuite
local chai = require("chai")

local root = TestSuite("chai.watch()", function()

  describe("shallow: calls / mutations / reads", function()
    it("records a read when a non-function field is accessed", function()
      local real = { x = 1 }
      local w = chai.watch(real)
      local v = w.x
      expect(v).to.equal(1)
      expect(#w.reads).to.equal(1)
      expect(w.reads[1].key).to.equal("x")
      expect(w.reads[1].value).to.equal(1)
    end)

    it("records a mutation with old/new values when a field is written", function()
      local real = { x = 1 }
      local w = chai.watch(real)
      w.x = 2
      expect(#w.mutations).to.equal(1)
      expect(w.mutations[1].key).to.equal("x")
      expect(w.mutations[1].oldValue).to.equal(1)
      expect(w.mutations[1].newValue).to.equal(2)
    end)

    it("actually mutates the underlying real table", function()
      local real = { x = 1 }
      local w = chai.watch(real)
      w.x = 2
      expect(real.x).to.equal(2)
    end)

    it("records a call and forwards the result when a method is called", function()
      local real = { greet = function(self, n) return "hi " .. n end }
      local w = chai.watch(real)
      local result = w:greet("bob")
      expect(result).to.equal("hi bob")
      expect(#w.calls).to.equal(1)
      expect(w.calls[1].key).to.equal("greet")
      expect(w.calls[1][1]).to.equal("bob")
    end)

    it("does NOT also record a method call as a read of that key", function()
      -- accessing w.greet to obtain the callable must not itself count
      -- as a tracked "read" the way a plain data field access does --
      -- functions are wrapped and dispatched to .calls instead.
      local real = { greet = function() end }
      local w = chai.watch(real)
      w:greet()
      expect(#w.reads).to.equal(0)
    end)

    it("does NOT track field access that happens inside a called method", function()
      -- self must be substituted back to `real` inside the wrapped call,
      -- or internal field access would recurse through the proxy and
      -- pollute .reads/.mutations with implementation-internal accesses.
      local real = {
        x = 1,
        bump = function(self)
          self.x = self.x + 1
        end,
      }
      local w = chai.watch(real)
      w:bump()
      expect(#w.calls).to.equal(1)
      expect(#w.reads).to.equal(0)
      expect(#w.mutations).to.equal(0)
      expect(real.x).to.equal(2)
    end)

    it("passes a nested table field through unwrapped by default (shallow)", function()
      local real = { inner = { y = 1 } }
      local w = chai.watch(real)
      local inner = w.inner
      expect(inner).to.equal(real.inner)
      expect(getmetatable(inner)).to["not"].equal(chai.TableWatch)
    end)
  end)

  describe("rawget/rawset bypass real's own metatable", function()
    it("ignores real's own __index metamethod (treats real as if it had none)", function()
      local base = { fromBase = 42 }
      local real = setmetatable({}, { __index = base })
      local w = chai.watch(real)
      local v = w.fromBase
      expect(v).to.equal(nil)
      -- still recorded as a read attempt of a (nil) value
      expect(#w.reads).to.equal(1)
    end)

    it("ignores real's own __newindex metamethod", function()
      local sink = {}
      local real = setmetatable({}, {
        __newindex = function(t, k, v) sink[k] = v end,
      })
      local w = chai.watch(real)
      w.x = 5
      expect(sink.x).to.equal(nil)
      expect(rawget(real, "x")).to.equal(5)
    end)
  end)

  describe("reserved keys", function()
    it("'calls'/'mutations'/'reads' return tracking lists, not real's own fields", function()
      local real = { calls = "not the tracking list" }
      local w = chai.watch(real)
      expect(type(w.calls)).to.equal("table")
      expect(#w.calls).to.equal(0)
    end)

    it("raises an error when writing to a reserved key", function()
      local real = {}
      local w = chai.watch(real)
      local ok = pcall(function() w.calls = {} end)
      expect(ok).to.equal(false)
    end)
  end)

  describe("deep mode", function()
    it("wraps a nested table field as a TableWatch proxy", function()
      local real = { inner = { y = 1 } }
      local w = chai.watch(real, { deep = true })
      local inner = w.inner
      expect(getmetatable(inner)).to.equal(chai.TableWatch)
    end)

    it("reads/writes on a nested proxy affect the real nested table", function()
      local real = { inner = { y = 1 } }
      local w = chai.watch(real, { deep = true, depth = 2 })
      local y = w.inner.y
      expect(y).to.equal(1)
      w.inner.y = 2
      expect(real.inner.y).to.equal(2)
    end)

    it("tracks a nested proxy's own calls/mutations/reads independently", function()
      local real = { inner = { y = 1 } }
      local w = chai.watch(real, { deep = true, depth = 2 })
      local innerProxy = w.inner
      local _ = innerProxy.y
      innerProxy.y = 2
      expect(#innerProxy.reads).to.equal(1)
      expect(#innerProxy.mutations).to.equal(1)
      -- the outer proxy's own lists are unaffected by the inner proxy's activity
      expect(#w.mutations).to.equal(0)
    end)

    it("yields the identical proxy for repeated access to the same nested table", function()
      local real = { inner = { y = 1 } }
      local w = chai.watch(real, { deep = true, depth = 2 })
      local a = w.inner
      local b = w.inner
      expect(a == b).to.equal(true)
    end)

    it("respects depth: beyond the configured depth, values pass through raw", function()
      local real = { a = { b = { c = 1 } } }
      local w = chai.watch(real, { deep = true, depth = 1 })
      -- w.a should be wrapped (depth 1 covers this level)...
      expect(getmetatable(w.a)).to.equal(chai.TableWatch)
      -- ...but w.a.b should NOT be wrapped, since that's beyond depth 1.
      expect(getmetatable(w.a.b)).to["not"].equal(chai.TableWatch)
    end)

    it("defaults depth to 1 when deep=true is given without an explicit depth", function()
      local real = { a = { b = { c = 1 } } }
      local w = chai.watch(real, { deep = true })
      expect(getmetatable(w.a)).to.equal(chai.TableWatch)
      expect(getmetatable(w.a.b)).to["not"].equal(chai.TableWatch)
    end)

    it("terminates on a cyclic reference instead of recursing forever", function()
      local real = {}
      real.self = real
      local w = chai.watch(real, { deep = true, depth = 10 })
      local a = w.self
      local b = w.self.self
      expect(a == b).to.equal(true)
    end)

    it("terminates on a mutual cycle (a.other = b, b.other = a)", function()
      local a = {}
      local b = {}
      a.other = b
      b.other = a
      local w = chai.watch(a, { deep = true, depth = 20 })
      local wa = w.other.other -- w -> b -> a (proxy)
      expect(getmetatable(wa)).to.equal(chai.TableWatch)
      -- should be stable/terminate, not blow the stack
      local wb = w.other.other.other -- w -> b -> a -> b (proxy)
      expect(getmetatable(wb)).to.equal(chai.TableWatch)
    end)
  end)

  describe("__eq / __len / __chaiUnwrap", function()
    it("treats two independent watch() proxies over the same real table as equal", function()
      local real = { x = 1 }
      local w1 = chai.watch(real)
      local w2 = chai.watch(real)
      expect(w1 == w2).to.equal(true)
    end)

    it("treats watch() proxies over different real tables as not equal", function()
      local w1 = chai.watch({ x = 1 })
      local w2 = chai.watch({ x = 1 })
      expect(w1 == w2).to.equal(false)
    end)

    it("returns the length of the real table (rawlen), not the empty proxy shell", function()
      local real = { 1, 2, 3 }
      local w = chai.watch(real)
      expect(#w).to.equal(3)
    end)

    it("reflects mutations made through the proxy in its length", function()
      local real = { 1, 2, 3 }
      local w = chai.watch(real)
      w[4] = 4
      expect(#w).to.equal(4)
    end)

    it("lets pairs(watched) iterate real's fields via __pairs", function()
      -- CORRECTED in Session 6 -- this used to assert the opposite
      -- ("does NOT let pairs iterate", count == 0) based on a wrong
      -- claim that __pairs doesn't exist in Lua 5.3+. It does (confirmed
      -- against the 5.3/5.4 reference manuals and tested directly); see
      -- PROGRESS.md. TableWatch now implements __pairs.
      local real = { a = 1, b = 2, c = 3 }
      local w = chai.watch(real)
      local seen = {}
      local count = 0
      for k, v in pairs(w) do
        seen[k] = v
        count = count + 1
      end
      expect(count).to.equal(3)
      expect(seen.a).to.equal(1)
      expect(seen.b).to.equal(2)
      expect(seen.c).to.equal(3)
    end)

    it("does not record pairs() iteration as reads (bulk/structural access, like __chaiUnwrap)", function()
      local real = { a = 1, b = 2 }
      local w = chai.watch(real)
      for _ in pairs(w) do end
      expect(#w.reads).to.equal(0)
    end)

    it("returns raw (non-proxy) values from pairs() even in deep mode", function()
      local real = { inner = { a = 1 } }
      local w = chai.watch(real, { deep = true })
      for _, v in pairs(w) do
        expect(getmetatable(v)).to["not"].equal(chai.TableWatch)
      end
    end)

    it("lets util.deepEqual see through the proxy to real's structure", function()
      local chaiUtil = require("chai.util")
      local real = { 1, 2, 3 }
      local w = chai.watch(real)
      expect(chaiUtil.deepEqual(w, { 1, 2, 3 })).to.equal(true)
    end)

    it("lets util.isArray see through the proxy", function()
      local chaiUtil = require("chai.util")
      local real = { 1, 2, 3 }
      local w = chai.watch(real)
      expect(chaiUtil.isArray(w)).to.equal(true)
    end)

    it("does not record unwrapping itself as a read/mutation", function()
      local chaiUtil = require("chai.util")
      local real = { 1, 2, 3 }
      local w = chai.watch(real)
      chaiUtil.deepEqual(w, { 1, 2, 3 })
      expect(#w.reads).to.equal(0)
    end)
  end)

  describe("call wrapper: pcall + threw/error bookkeeping (mirrors Spy.__call)", function()
    it("propagates the exact same error to the caller when a watched method raises", function()
      local real = { boom = function() error("kaboom") end }
      local w = chai.watch(real)
      local ok, err = pcall(function() w:boom() end)
      expect(ok).to.equal(false)
      expect(err).to.include("kaboom")
    end)

    it("records call.threw = true and call.error when a watched method raises", function()
      local real = { boom = function() error("kaboom") end }
      local w = chai.watch(real)
      pcall(function() w:boom() end)
      expect(#w.calls).to.equal(1)
      expect(w.calls[1].threw).to.equal(true)
      expect(w.calls[1].error).to.include("kaboom")
    end)

    it("records call.threw = false when a watched method succeeds", function()
      local real = { ok = function() return 1 end }
      local w = chai.watch(real)
      w:ok()
      expect(w.calls[1].threw).to.equal(false)
    end)
  end)

  describe("error handling / argument validation", function()
    it("raises when chai.watch() is called on a non-table", function()
      local ok = pcall(function() chai.watch(5) end)
      expect(ok).to.equal(false)
    end)
  end)

end)

-- ============================================================
-- Report (no reporter.lua wired up here -- see file header)
-- ============================================================

print(string.format(
  "watch_spec (\"%s\"): %d passed, %d failed (of %d total)",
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

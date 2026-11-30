-- chai_testsuite_smoke.lua
-- Run with: lua chai_testsuite_smoke.lua
--
-- Loads the env stubs, then runs a TestSuite with nested describe/group/it,
-- a mix of passing and failing tests, to verify:
--   - no crashes (in particular, the GRAY(...) bugfix in writeSuiteTitle)
--   - correct pass/fail/test counts, including through nested describe/group
--   - failing tests carry a real, readable chai error message
--   - group() flattens into the parent while describe() nests under a title

require("env_stubs")
local ts = require("chai_testsuite")
local expect, it = ts.expect, ts.it

local root = ts.TestSuite("Color-like smoke test", function()
  it("a passing top-level test", function()
    expect(1 + 1).to.equal(2)
  end)

  it("a failing top-level test", function()
    expect(1 + 1).to.equal(3)
  end)

  it("collects multiple independent assertions and reports all failures", function()
    expect(1).to.equal(1)      -- passes
    expect(2).to.equal(99)     -- fails
    expect(3).to.equal(100)    -- fails
  end)

  describe("a nested suite", function()
    it("passes", function()
      expect("a").to.equal("a")
    end)
    it("fails", function()
      expect("a").to.equal("b")
    end)

    describe("doubly nested", function()
      it("also passes", function()
        expect(true).to.equal(true)
      end)
    end)
  end)

  group("a flattened group", function()
    it("shows up directly in the parent, not under its own title", function()
      expect(10).to.be.above(5)
    end)
  end)
end)

-- Basic sanity assertions on the resulting tree (using chai itself!)
expect(root.testCount).to.equal(7)
expect(root.passCount).to.equal(4)
expect(root.failCount).to.equal(3)

-- top-level pass/fail
expect(root.results["a passing top-level test"]).to.equal(true)
expect(root.results["a failing top-level test"]).to.be.a("table")

-- the multi-assertion test's combined failure message mentions both failures
local combined = root.results["collects multiple independent assertions and reports all failures"][1]
expect(combined).to.include("2 of 3")
expect(combined).to.match("equal 99")
expect(combined).to.match("equal 100")

-- nested describe() creates a titled subtree
expect(root.results["a nested suite"]).to.be.a("table")
expect(root.results["a nested suite"]["passes"]).to.equal(true)
expect(root.results["a nested suite"]["fails"]).to.be.a("table")
expect(root.results["a nested suite"]["doubly nested"]["also passes"]).to.equal(true)

-- group() flattens directly into the parent (no "a flattened group" key)
expect(root.results["a flattened group"]).to.equal(nil)
expect(root.results["shows up directly in the parent, not under its own title"]).to.equal(true)

print("\nAll smoke-test assertions passed. testCount=" .. root.testCount ..
  " passCount=" .. root.passCount .. " failCount=" .. root.failCount)

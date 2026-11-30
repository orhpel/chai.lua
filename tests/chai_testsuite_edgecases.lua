require("env_stubs")
local ts = require("chai_testsuite")

local passed, failed = 0, 0
local function check(name, ok, detail)
  if ok then
    passed = passed + 1
    print("  PASS  " .. name)
  else
    failed = failed + 1
    print("  FAIL  " .. name .. (detail and ("\n        " .. tostring(detail)) or ""))
  end
end

-- Globals must not leak before a TestSuite runs
check("`it` is not a global before any TestSuite runs", _G.ts.it == nil)
check("`describe` is not a global before any TestSuite runs", _G.ts.describe == nil)

local sawItInsideRun = false
ts.TestSuite("edge cases", function()
  sawItInsideRun = (_G.ts.it ~= nil)
  it("a bare global it() works during the run", function()
    ts.expect(1).to.equal(1)
  end)
end)
check("`it`/`expect` were installed as globals during the run", sawItInsideRun)
check("`it` is restored to nil after TestSuite returns", _G.it == nil)
check("`describe` is restored to nil after TestSuite returns", _G.describe == nil)
check("`expect` is restored to nil after TestSuite returns", _G.expect == nil)

-- Calling it()/describe() outside any TestSuite/describe nesting errors clearly
local ok1, err1 = pcall(ts.it, "orphan test", function() end)
check("ts.it() outside any suite errors with a clear message", not ok1 and tostring(err1):find("describe", 1, true) ~= nil, err1)

local ok2, err2 = pcall(ts.describe, "orphan describe", function() end)
check("ts.describe() outside any suite errors with a clear message", not ok2, err2)

-- A bug while *defining* tests (not a failing test) inside describe() is
-- surfaced as a visible entry rather than silently lost or crashing the run
local root = ts.TestSuite("bug during definition", function()
  ts.describe("broken describe body", function()
    error("boom, a real bug, not a failed assertion")
  end)
  ts.it("sibling test still runs afterwards", function()
    ts.expect(1).to.equal(1)
  end)
end)
check("a bug while defining tests is captured as a visible entry", root.results["broken describe body"] ~= nil)
check("sibling tests after a broken describe() still run", root.results["sibling test still runs afterwards"] == true)
check("failCount accounts for the definition-time bug", root.failCount == 1)

print(string.format("\n%d passed, %d failed", passed, failed))
if failed > 0 then os.exit(1) end

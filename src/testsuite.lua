--[[
  testsuite.lua

  Data-collection layer for chai.lua-based tests: describe/it/test/group/
  TestSuite build a results tree (SuiteNode), and separately track timing
  and (on failure) stack-trace data alongside it. Presentation lives
  entirely in reporter/reporter.lua now -- this file no longer prints
  anything or depends on any reporting concern.

  DELIBERATE DECOUPLING (vs. an earlier version of this file): TestSuite()
  used to call an inline Reporter.report(root) automatically at the end.
  That's been removed -- TestSuite() now only returns `root`, and it's the
  CALLER's job to pass that to a reporter:
    local root = TestSuite("my tests", function() ... end)
    Reporter.report(root)
  Reasons this split is worth doing now, while rebuilding the reporter
  anyway: (a) it mirrors the "Reporter only does presentation" framing
  from reporter-spec.md, (b) it avoids a require() cycle that would
  otherwise exist (this file would need reporter.lua for the auto-report
  call, and reporter.lua doesn't need anything from this file, so there's
  no cycle risk this way), and (c) it lets a test file swap in a different
  reporter (or none, e.g. for CI log-only runs) without touching this file.

  Data shape (`SuiteNode`), still the same core tree `results` had before,
  now with two SIBLING trees mirroring its structure (added for the new
  reporter's `verbose` mode -- see reporter-spec.md section 3/6):
    results[testName]   = true                    -- passed
    results[testName]   = { "msg1", ... }          -- failed (message(s))
    results[groupName]  = { ...nested results... } -- a describe()/group()
    durations[testName] = <number, seconds, from the configurable clock>
    traces[testName]    = <a log.lua trace segment, see log.trace()>
                           -- only present for FAILED tests; captured via
                           -- xpcall (not plain pcall!) so the stack is
                           -- still intact when log.trace() runs -- see
                           -- it()/runNested() below. Capture is ALWAYS
                           -- attempted on failure (cheap: just a
                           -- debug.getinfo walk, no formatting/color/IO
                           -- happens until something actually renders
                           -- it) -- whether it's ever DISPLAYED is purely
                           -- a reporter/verbosity decision, not something
                           -- this file needs to know about. This
                           -- deliberately deviates from reporter-spec.md's
                           -- wording ("nur bei verbose gezogen") to avoid
                           -- a circular dependency: gating capture on the
                           -- reporter's verbosity would mean this file
                           -- needs to read the reporter's config, while
                           -- the reporter needs nothing from this file at
                           -- all otherwise -- capturing unconditionally
                           -- on failure keeps the dependency one-way.
  `durations`/`traces` nest/flatten exactly like `results` does (describe
  nests a subtree, group flattens into the parent) -- see recordChild().

  BUG FIX (unrelated to the reporter rebuild, found while touching this
  code): TestSuite()'s top-level failure handler used to do
  `table.insert(root.results, tostring(err))` -- root.results is otherwise
  keyed by STRING test/group names; inserting at integer key 1 could
  collide with the "is this a failed-leaf array" heuristic elsewhere
  (`value[1]` checks). Changed to `root:recordTest("(error while defining
  tests)", false, tostring(err))`, consistent with how runNested() already
  handled the analogous case for nested describe()/group() blocks.
]]

local chai = require("chai")
local expect = chai.expect
local log = require("log")

local M = {}

-- Clock used to time each test (see reporter-spec.md's timing decision):
-- deliberately NOT hardcoded to any particular resolution. Default is
-- `os.clock()` (always present in standard Lua). Override via
-- `M.setClock(fn)` if a higher-resolution clock is available in the
-- actual runtime (e.g. a FIN-specific timer) -- this file never assumes
-- which one it's getting.
local clockFn = os.clock

function M.setClock(fn)
  assert(type(fn) == "function", "setClock(fn): fn must be a function")
  clockFn = fn
end

-- ============================================================
-- describe/it/test/group -- a thin results-tree layer over chai.lua
-- ============================================================
--
-- Test bodies just write ordinary chai expect(...) calls. it()/test() runs
-- its body inside a chai.suite(...), so multiple independent expect()
-- calls in one test are all evaluated and, if some fail, reported
-- together as chai.suite's combined "N of M assertions failed" message --
-- one entry in the results tree.
--
-- describe(name, fn) nests its children's results under a named subtree
-- (its own title line in the report). group(name, fn) is the same but
-- flattens its children's results directly into the parent instead of
-- nesting a title -- same distinction as before.

local SuiteNode = {}
SuiteNode.__index = SuiteNode

local function newSuiteNode(name)
  return setmetatable({
    name = name,
    results = {},
    durations = {},
    traces = {},
    childNodes = {}, -- name -> full child SuiteNode (nested/describe() only, see recordChild)
    order = {},      -- insertion order of direct keys (test AND child-suite names)
    testCount = 0,
    passCount = 0,
    failCount = 0,
  }, SuiteNode)
end

function SuiteNode:recordTest(name, ok, message, duration, trace)
  self.order[#self.order + 1] = name
  if ok then
    self.results[name] = true
    self.passCount = self.passCount + 1
  else
    self.results[name] = { message }
    self.failCount = self.failCount + 1
    if trace then
      self.traces[name] = trace
    end
  end
  self.testCount = self.testCount + 1
  if duration then
    self.durations[name] = duration
  end
end

-- Merges a nested describe()/group() child's totals into this node.
-- `nested` controls whether the child gets its own titled subtree
-- (describe) or is flattened directly into ours (group). For the nested
-- case, the FULL child SuiteNode is kept (`childNodes[name]`) rather than
-- juggling several separate parallel trees (results/durations/traces/
-- order all mirrored) -- the reporter just recurses into the child node
-- directly, reading whatever it needs off of it.
function SuiteNode:recordChild(name, child, nested)
  if nested then
    self.order[#self.order + 1] = name
    self.results[name] = child.results -- kept for the old "is this a subtree" shape check
    self.childNodes[name] = child
    self.stats = self.stats or {}
    self.stats[name] = { total = child.testCount, passed = child.passCount, failed = child.failCount }
  else
    for _, key in ipairs(child.order) do
      self.order[#self.order + 1] = key
    end
    for key, result in pairs(child.results) do
      self.results[key] = result
    end
    for key, duration in pairs(child.durations) do
      self.durations[key] = duration
    end
    for key, trace in pairs(child.traces) do
      self.traces[key] = trace
    end
    for key, node in pairs(child.childNodes) do
      self.childNodes[key] = node
    end
  end
  self.testCount = self.testCount + child.testCount
  self.passCount = self.passCount + child.passCount
  self.failCount = self.failCount + child.failCount
end

local currentSuite = nil -- top of the describe()/group() nesting stack

local function requireCurrentSuite(fnName)
  if not currentSuite then
    error(fnName .. "() must be called inside describe()/group(), or directly "
      .. "inside the function passed to TestSuite(...)", 3)
  end
  return currentSuite
end

-- Runs `fn` via xpcall (not pcall!) so that, on an unhandled Lua error
-- (as opposed to a normal chai assertion mismatch, which chai.suite
-- already turns into a plain return value), the stack is still intact
-- when we capture a trace -- by the time a plain pcall returns, the stack
-- has already unwound and there'd be nothing meaningful left to capture.
-- `log.trace(1)` skips this handler's own frame, so the trace starts at
-- the actual point of failure.
local function runProtected(fn)
  local capturedTrace = nil
  local ok, err = xpcall(fn, function(e)
    capturedTrace = log.trace(1)
    return e
  end)
  return ok, err, capturedTrace
end

local function runNested(name, fn, nested)
  local parent = requireCurrentSuite(nested and "describe" or "group")
  local node = newSuiteNode(name)
  currentSuite = node
  local ok, err, trace = runProtected(fn)
  currentSuite = parent
  if not ok then
    -- A bug while *defining* the tests (not a failed test itself) -- surface
    -- it as a visible entry rather than losing it or aborting the whole run.
    node:recordTest("(error while defining tests)", false, tostring(err), nil, trace)
  end
  parent:recordChild(name, node, nested)
  return node
end

local function describe(name, fn)
  return runNested(name, fn, true)
end

local function group(name, fn)
  return runNested(name, fn, false)
end

-- Runs `fn` inside a chai.suite(...): every expect(...) call in it is
-- collected and evaluated, so several independent assertions in one test
-- are all checked even if an earlier one fails, and every failure is
-- reported together instead of only the first.
local function it(name, fn)
  local suite = requireCurrentSuite("it")
  local startTime = clockFn()
  local ok, err, trace = runProtected(function() return chai.suite(fn) end)
  local duration = clockFn() - startTime
  suite:recordTest(name, ok, ok and nil or tostring(err), duration, trace)
end

local test = it

-- TestSuite(name, fn) -- the entry point: creates the root results node,
-- temporarily installs describe/it/test/group/expect as globals (same
-- pattern the original file used) so test files can call them bare, runs
-- fn(), restores the previous globals, then returns the collected root
-- node. Presentation (printing a report from it) is the CALLER's job now
-- -- see the header comment above for why.
local __globals = {
  describe = describe,
  group = group,
  it = it,
  test = test,
  expect = expect,
}

local function TestSuite(name, fn)
  if currentSuite then
    error("You cannot start a new TestSuite while one is already running: " .. currentSuite.name, 2)
  end

  local root = newSuiteNode(name)
  currentSuite = root

  local restore = {}
  for key, value in pairs(__globals) do
    restore[key] = _G[key]
    _G[key] = value
  end

  local ok, err, trace = runProtected(fn)

  for key in pairs(__globals) do
    _G[key] = restore[key]
  end
  currentSuite = nil

  if not ok then
    -- The whole test file itself blew up (not a single failing test) --
    -- recorded the same way runNested() handles an analogous definition-
    -- time error, so the reporter needs no special case for it.
    root:recordTest("(error while defining tests)", false, tostring(err), nil, trace)
  end

  return root
end

M.TestSuite = TestSuite
M.describe = describe
M.group = group
M.it = it
M.test = test
M.expect = expect
M.chai = chai

return M

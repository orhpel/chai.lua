--[[
  chai_testsuite.lua

  Adapts testsuite.lua's Reporter to run on top of chai.lua instead of that
  file's own hand-rolled Expect/Suite/assert machinery.

  KEY INSIGHT: Reporter never actually touches Expect/Suite internals. It
  only reads a plain data shape:
    suite.name        -- string
    suite.testCount / suite.passCount / suite.failCount  -- numbers
    suite.results      -- a tree:
      results[testName] = true                    -- passed
      results[testName] = { "msg1", "msg2", ... }  -- failed (message(s))
      results[groupName] = { ...nested results...} -- a describe()/group()
  So Reporter itself needed almost no changes -- just a data source that
  produces this shape using chai.lua as the assertion engine. That's what
  the describe/it/test/group/TestSuite functions below do.

  BUG FIXED vs. the original testsuite.lua: Reporter.writeSuiteTitle did
  `GRAY .. Reporter.indent(depth) .. PURPLE(title)` -- GRAY is a function
  (log.GRAY), so `..` on it raises "attempt to concatenate a function
  value". This fired for every non-empty suite/group title, i.e. any
  describe()/group() with a name -- nested suites were broken. Fixed by
  actually calling GRAY(...) below.

  Also dropped: the `log(suite)` debug leftover in Reporter.report, which
  just dumped the raw suite table (no __tostring on it) -- harmless but
  useless noise.

  NOT ported (per instructions): Suite/Expect/assertMeta/defineAssert and
  all the default assertion definitions -- chai.lua's `expect` replaces all
  of that. `describe`/`it`/`test`/`group` are new, minimal, and only
  concerned with building the results tree above; the actual checks are
  whatever chai assertions you write inside them.

  ASSUMPTION: like the original file, this assumes `log`, `syslog`,
  `checkArg`, `debuglog`, and `_G.__LOG__MAXLINELEN` already exist as
  globals in the runtime (they're never required/imported here, same as
  the original -- this file only *uses* them, it doesn't provide them).
  I don't have that runtime available to actually execute Reporter's
  terminal-rendering code (wrapText/writeText/the ANSI color scanning) --
  I've ported it unchanged apart from the one bugfix above, and verified
  the *data layer* (describe/it/test/group/TestSuite, the results tree
  shape, pass/fail/error capture) end-to-end against stand-ins for those
  globals. Worth a smoke test in the real environment before relying on it.
]]

local chai = require("chai")
local expect = chai.expect

-- ============================================================
-- Reporter (ported from testsuite.lua, one bugfix, one debug-leftover removed)
-- ============================================================

local GRAY, PURPLE, RED = log.GRAY, log.PURPLE, log.RED

local getLine = log.buffer.getRawLine
local getPos = log.buffer.getRawPos

local Reporter = {
  indentstr = ". ",
  fail = log.RED(log.BOLD("[FAIL]")),
  maxStrLen = _G.__LOG__MAXLINELEN - ("[TEST] [PASS]"):len(),
  pass = log.GREEN(log.BOLD("[PASS]")),
  todo = log.YELLOW(log.BOLD("[TODO]")),
}

function Reporter.indent(i, colored)
  return (not i or i < 1) and "" or (colored and GRAY or tostring)(string.rep(Reporter.indentstr, i))
end

function Reporter.findLast(where, what, stop, plain)
  local idx, idxEnd, last, lastEnd = 0, 0, nil, nil
  stop = stop or where:len()
  repeat
    idx, idxEnd = where:find(what, idxEnd + 1, plain)
    if idx and idxEnd < stop then
      last, lastEnd = idx, idxEnd
    end
  until not idx or idx > stop
  return last, lastEnd
end

function Reporter.findLastColor(text, stop)
  local codes, colors = {}, {}

  for color, pos, code in text:gmatch("(()\27%[([0-9%;]-)m)") do
    if stop and pos > stop then break end

    if code:sub(1, 2) == "0;" then
      code = code:sub(3)
      while #codes > 0 do
        table.remove(colors)
        if table.remove(codes) == code then
          return colors[#colors], codes[#codes]
        end
      end
    elseif code == "0" then
      codes, colors = {}, {}
    else
      codes[#codes + 1] = code
      colors[#colors + 1] = color
    end
  end

  return colors[#colors], codes[#codes]
end

function Reporter.report(suite)
  log(" ")
  log(" ")
  log(GRAY("================================"))
  log(PURPLE("  Test " .. suite.name))
  log(GRAY("================================"))
  log("  Tests:", suite.testCount, "Passed:", log.GREEN(suite.passCount), "Failed:", log.RED(suite.failCount))
  log(" ")
  return Reporter.writeTestResult("", suite.results)
end

function Reporter.wrapText(text, maxLen)
  local i, idx, idxEnd, str = 0, nil, nil, nil
  local findLast = Reporter.findLast
  local findLastColor = Reporter.findLastColor
  local lines = split(text, "\n")
  local lastColor

  while i < #lines do
    i = i + 1
    str = getLine(lines[i])
    if str:len() > maxLen then
      idx, idxEnd = findLast(str, "[%s%p%-%(%)%:]", maxLen)
      idx = getPos(lines[i], idxEnd or maxLen)
      str = lines[i]:sub(1, idx)
      lastColor = lastColor or findLastColor(str)
      table.insert(
        lines, i + 1,
        GRAY(".") .. (lastColor or "") .. lines[i]:sub(idx + 1)
      )
      lines[i] = str
    end
  end

  return lines
end

function Reporter.writeResult(text, result, depth)
  local buffer = log.buffer

  Reporter.writeText(
    text,
    Reporter.maxStrLen - ((depth or 0) * Reporter.indentstr:len()),
    depth,
    buffer
  )

  buffer:writeAt(result, -6, true) -- 6 is the length of "[PASS]"
  buffer:flush()
end

function Reporter.writeTestResult(key, value, depth)
  if type(value) == "string" then
    -- FIX: was `RED .. value` -- RED is a function (log.RED), same bug
    -- class as writeSuiteTitle's GRAY issue above.
    Reporter.writeText(RED(value), Reporter.maxStrLen - 6, depth)

  elseif value == true then
    Reporter.writeResult(key, Reporter.pass, depth)

  elseif type(value) == "table" then
    ---@type function?
    local iter = spairs
    if value[1] == "todo" then
      Reporter.writeResult(key, Reporter.todo, depth)
      ---@cast iter +nil
      iter = nil
    elseif type(value[1]) == "string" then
      Reporter.writeResult(key, Reporter.fail, depth)
      iter = ipairs
    else
      Reporter.writeSuiteTitle(key, depth)
    end
    if iter then
      local writeTestResult = Reporter.writeTestResult
      for k, v in iter(value) do
        writeTestResult(k, v, (depth or -1) + 1)
      end
    end
  end
end

function Reporter.writeSuiteTitle(title, depth)
  if not title or title == "" then return end
  log(" ")
  -- FIX: was `GRAY .. Reporter.indent(depth) .. PURPLE(title)` -- GRAY is a
  -- function (log.GRAY), concatenating it raised "attempt to concatenate a
  -- function value" for every non-empty title. Call it on the indent instead.
  log(GRAY(Reporter.indent(depth)) .. PURPLE(title))
end

function Reporter.writeText(text, maxLen, ind, buffer)
  ind = type(ind) == "number" and Reporter.indent(ind, true) or ind
  -- get a log buffer, if none was passed
  local buff = buffer or log.buffer

  local lines = Reporter.wrapText(text, maxLen)
  for i = 1, #lines do
    buff:write(lines[i]:find("%S") and
      (ind .. lines[i]) or " ")
    -- If a buffer was passed then the last written line should not be
    -- flushed, in order to allow further writes. Otherwise flush each line.
    if not buffer or i < #lines then
      buff:flush()
    end
  end

  return buffer
end

-- ============================================================
-- describe/it/test/group -- a thin results-tree layer over chai.lua
-- ============================================================
--
-- This replaces testsuite.lua's Suite/Expect/assertMeta entirely: instead
-- of a custom assertion DSL, test bodies just write ordinary chai
-- expect(...) calls. it()/test() runs its body inside a chai.suite(...),
-- so multiple independent expect() calls in one test are all evaluated
-- and, if some fail, reported together as chai.suite's combined "N of M
-- assertions failed" message -- one entry in the results array, which
-- Reporter already displays fine (it splits on "\n" when wrapping text).
--
-- describe(name, fn) nests its children's results under a named subtree
-- (its own title line in the report). group(name, fn) is the same but
-- flattens its children's results directly into the parent instead of
-- nesting a title -- same distinction testsuite.lua's Suite made.

local SuiteNode = {}
SuiteNode.__index = SuiteNode

local function newSuiteNode(name)
  return setmetatable({
    name = name,
    results = {},
    testCount = 0,
    passCount = 0,
    failCount = 0,
  }, SuiteNode)
end

function SuiteNode:recordTest(name, ok, message)
  if ok then
    self.results[name] = true
    self.passCount = self.passCount + 1
  else
    self.results[name] = { message }
    self.failCount = self.failCount + 1
  end
  self.testCount = self.testCount + 1
end

-- Merges a nested describe()/group() child's totals into this node.
-- `nested` controls whether the child's results get their own titled
-- subtree (describe) or are flattened directly into ours (group).
function SuiteNode:recordChild(name, child, nested)
  if nested then
    self.results[name] = child.results
  else
    for key, result in pairs(child.results) do
      self.results[key] = result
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

local function runNested(name, fn, nested)
  local parent = requireCurrentSuite(nested and "describe" or "group")
  local node = newSuiteNode(name)
  currentSuite = node
  local ok, err = pcall(fn)
  currentSuite = parent
  if not ok then
    -- A bug while *defining* the tests (not a failed test itself) -- surface
    -- it as a visible entry rather than losing it or aborting the whole run.
    node:recordTest("(error while defining tests)", false, tostring(err))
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
  local ok, err = pcall(chai.suite, fn)
  suite:recordTest(name, ok, ok and nil or tostring(err))
end

local test = it

-- TestSuite(name, fn) -- the entry point: creates the root results node,
-- temporarily installs describe/it/test/group/expect as globals (same
-- pattern the original file used) so test files can call them bare, runs
-- fn(), restores the previous globals, then prints the report.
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

  local ok, err = pcall(fn)

  for key in pairs(__globals) do
    _G[key] = restore[key]
  end
  currentSuite = nil

  if not ok then
    -- The whole test file itself blew up (not a single failing test) --
    -- same convention testsuite.lua used: a bare string entry in results.
    table.insert(root.results, tostring(err))
  end

  Reporter.report(root)
  return root
end

return {
  TestSuite = TestSuite,
  describe = describe,
  group = group,
  it = it,
  test = test,
  expect = expect,
  Reporter = Reporter,
  chai = chai,
}

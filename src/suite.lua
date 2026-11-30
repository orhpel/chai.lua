--[[
  chai/suite.lua

  Normally every assertion method raises a Lua error the instant it fails,
  unwinding whatever calling code created it. That's fine for a single
  expect(...) chain, but it means:
    (a) one failing assertion hides every assertion after it, even ones
        that have nothing to do with it, and
    (b) there's no way to combine two assertions with "or" logic, because
        `expect(x).to.equal(1)` would already have thrown before a
        hypothetical `.or.equal(2)` is ever reached.

  chai.suite(fn) changes the evaluation model for everything created
  inside fn: every expect(...) call opens a new "chain" that is *collected*
  instead of run (see registerChain() below, called from chai.expect() in
  init.lua). Calling an assertion method on it (e.g. .equal(1)) does not
  check anything yet -- it just appends a thunk to that chain's step list
  and returns self, so the rest of the fluent chain keeps working exactly
  as before (see chai/assertion.lua's __index dispatcher). Once fn() has
  returned (having only *built* chains, never having thrown), the suite
  runs every chain's thunks in order:
    - within one chain, if a step fails, the remaining steps of that same
      chain are skipped (its later assertions depended on it anyway, e.g.
      .property("a").that.equals(1) -- no point checking .equals if the
      property didn't exist),
    - but *other* chains still run regardless, so the suite can report
      every independent failure at once instead of stopping at the first.

  Because assertion calls no longer throw immediately while being built,
  an "or" between alternatives becomes possible: chai.Or(...) just takes
  the already-built chains directly:
    chai.suite(function()
      chai.Or(
        expect(x).to.equal(1),
        expect(x).to.equal(2)
      )
    end)
  This is also why chai.Or(...) requires an active suite -- outside of
  one, the first failing alternative would already have thrown before
  chai.Or ever got to see it.

  This module deliberately has NO dependency on chai/assertion.lua: it only
  ever deals with plain chain/entry tables and pcalls whatever `run`
  closures assertion.lua's dispatcher already built (see runChain below) --
  it doesn't need to know what an Assertion even is.
]]

local M = {}

-- Stack of active Suite collectors (a stack rather than a single slot so
-- that a Suite callback could itself contain a nested Suite).
local activeSuiteStack = {}

local function currentSuite()
  return activeSuiteStack[#activeSuiteStack]
end
M.currentSuite = currentSuite

-- Called from chai.expect(value, name) for every new assertion chain: if a
-- suite is currently active, registers a new chain entry for it and
-- attaches `self.__chain` so chai/assertion.lua's dispatcher knows to
-- defer instead of running immediately. A no-op outside of any suite.
function M.registerChain(self)
  local suite = currentSuite()
  if suite then
    local chain = { steps = {}, __suite = suite, self = self }
    self.__chain = chain
    table.insert(suite.entries, { kind = "chain", chain = chain })
    chain.__entryIndex = #suite.entries
  end
end

-- Runs one chain's collected steps in order. Each step is
-- { isFail, run } (see chai/assertion.lua's __index dispatcher); run() is
-- the deferred body of an assertion method, which raises a normal Lua
-- error on failure -- pcall is what turns "the next assertion method
-- would have thrown" back into "did this step pass or fail" without
-- needing to duplicate any assertion logic.
--
-- Normally one failing step aborts the rest of the chain (its own
-- subsequent steps depended on it anyway). The one exception is .fail():
-- if a step fails and the very next one is .fail(), that failure isn't
-- the end of the chain -- it's exactly what .fail() is there to catch.
-- Whichever step ran last (successfully or not) leaves its error (or nil)
-- in chain.self.__pendingFailure for exactly the one following step to see;
-- Assertion.fail() reads it from there rather than being handed it
-- directly, so its own call signature stays just `.fail([matcher])`.
local function runChain(chain)
  local pendingError = nil
  local subject = chain.self
  for _, step in ipairs(chain.steps) do
    if pendingError ~= nil and not step.isFail then
      chain.errorMessage = pendingError
      return false
    end
    subject.__pendingFailure = pendingError
    local ok, err = pcall(step.run)
    subject.__pendingFailure = nil
    pendingError = (not ok) and err or nil
  end
  if pendingError ~= nil then
    chain.errorMessage = pendingError
    return false
  end
  return true
end

-- Runs one suite entry (either a plain chain, or an "or" group of chains
-- built by chai.Or). Returns ok, and on failure also an error message.
local function runEntry(entry)
  if entry.skip then
    return true
  end
  if entry.kind == "chain" then
    if runChain(entry.chain) then
      return true
    end
    return false, entry.chain.errorMessage
  end
  if entry.kind == "or" then
    local failures = {}
    for i, chain in ipairs(entry.chains) do
      if runChain(chain) then
        return true -- at least one alternative passed
      end
      table.insert(failures, string.format("  [%d] %s", i, tostring(chain.errorMessage)))
    end
    return false, "expected at least one of these assertions to pass, but all failed:\n"
      .. table.concat(failures, "\n")
  end
  return true
end

-- chai.suite([name, ]fn): runs fn() with assertion collection enabled (see
-- above), then executes every collected chain/or-group and raises a single
-- combined error listing every failure, if there were any. `name` is
-- optional and only used to label that combined error.
function M.suite(nameOrFn, maybeFn)
  local name, fn
  if type(nameOrFn) == "function" then
    fn = nameOrFn
  else
    name, fn = nameOrFn, maybeFn
  end

  local suiteObj = { entries = {} }
  table.insert(activeSuiteStack, suiteObj)
  local ok, err = pcall(fn)
  table.remove(activeSuiteStack)
  if not ok then
    -- A real bug while *building* the suite (e.g. a typo'd chain word
    -- returning nil and then being called) -- not an assertion failure,
    -- so let it propagate as-is rather than folding it into the report.
    error(err, 2)
  end

  local failures = {}
  local total = 0
  for _, entry in ipairs(suiteObj.entries) do
    if not entry.skip then
      total = total + 1
      local passed, msg = runEntry(entry)
      if not passed then
        table.insert(failures, msg)
      end
    end
  end

  if #failures == 0 then
    return
  end

  local prefix = name and string.format("suite %q: ", name) or ""
  if #failures == 1 then
    error(prefix .. failures[1], 2)
  end

  local lines = {}
  for i, msg in ipairs(failures) do
    table.insert(lines, string.format("  [%d] %s", i, tostring(msg)))
  end
  error(
    string.format(
      "%s%d of %d assertions failed:\n%s",
      prefix, #failures, total, table.concat(lines, "\n")
    ),
    2
  )
end

-- ============================================================
-- OR combinator
-- ============================================================
--
-- Only works inside a chai.suite(...) callback -- pass already-built
-- assertion chains directly (see the suite section above for why this
-- works: they haven't actually run yet, so there's something for chai.Or
-- to group together):
--   chai.suite(function()
--     chai.Or(
--       expect(x).to.equal(1),
--       expect(x).to.equal(2)
--     )
--   end)
--
-- ("or" is a reserved word in Lua just like "not", so dot syntax doesn't
-- parse for it either -- use bracket syntax chai["or"](...) or the .Or alias.)
function M.Or(...)
  local args = { ... }
  if #args < 2 then
    error("chai.or(...) needs at least two alternatives to choose between", 2)
  end

  local suite = currentSuite()
  if not suite then
    error("chai.or(...) must be called inside a chai.suite(...) block", 2)
  end

  -- Group already-collected chains into a single "or" entry, at the
  -- position of the first chain. The other chains keep their slot in
  -- suite.entries (so ordering relative to sibling assertions is
  -- preserved) but are marked to be skipped during the individual run,
  -- since they're now run as part of the group instead.
  local chains = {}
  for i, handle in ipairs(args) do
    if type(handle) ~= "table" or not handle.__chain or not handle.__chain.__entryIndex then
      error("chai.or(...): all arguments must be assertion chains built in the current suite (e.g. expect(x).to.equal(1)), not plain values or functions", 2)
    end
    if handle.__chain.__suite ~= suite then
      error("chai.or(...): all arguments must belong to the currently active suite (not an outer/nested one)", 2)
    end
    table.insert(chains, handle.__chain)
    if i > 1 then
      suite.entries[handle.__chain.__entryIndex] = { skip = true }
    end
  end
  suite.entries[args[1].__chain.__entryIndex] = { kind = "or", chains = chains }
  return args[1]
end

return M

--[[
  chai/spy.lua

  A spy is just a callable table that records every call's arguments (as
  { n = <count>, ... }, since Lua tables can't otherwise distinguish a
  trailing nil argument from "no argument was passed there") before
  forwarding to the wrapped function, if any.

  Two ways to get one:
    chai.spy([fn])
      Wraps `fn` (or a no-op, if omitted) in a spy. Use this wherever the
      code under test *takes the function as a parameter/callback* -- just
      pass the spy in its place, no monkey-patching needed:
        local onDone = chai.spy()
        runSomethingAsync(onDone)
        expect(onDone).to.have.been.called()

    chai.spyOn(target, key)
      For the "I need to know if an *existing* function got called, but
      can't change the call site to inject a spy" case: temporarily
      replaces target[key] with a spy wrapping the original, so every
      existing caller of target.key(...) is transparently recorded. Call
      spy:restore() afterwards to put the original back:
        local spy = chai.spyOn(mymodule, "doSomething")
        runCodeUnderTest()
        expect(spy).to.have.been.called()
        spy:restore()
      This needs no special Suite integration either -- create it, run
      the code (inside or outside a suite, doesn't matter), assert on it
      like any other value, restore it. It's an ordinary self.value.

  spy:reset() clears recorded calls without restoring/un-patching anything
  -- handy when reusing the same spyOn'd module across several suites in
  one file. If the wrapped function raises, the spy still re-raises the
  exact same error to its caller (so wrapping stays transparent) -- it
  just also remembers that call threw, for .threw() (chai/assertion.lua)
  to check afterwards.

  This module only knows about itself -- chai/assertion.lua depends on
  this (for the isSpy/.called/.calledWith/etc. assertions), not the other
  way around, so there's no cycle.
]]

local util = require("chai.util")
local unpack = util.unpack

local M = {}

local Spy = {}
Spy.__index = Spy
Spy.__name = "spy" -- so .a("spy")/.an("spy") work via typeName()

-- Custom inspect() rendering (see chai/util.lua) -- "spy(2 calls)" instead
-- of a raw table dump.
Spy.__chaiInspect = function(v)
  return string.format("spy(%d call%s)", #v.calls, #v.calls == 1 and "" or "s")
end

-- Global, ever-increasing call counter, shared across all spies -- gives
-- every recorded call a total order, which is what .calledBefore()/
-- .calledAfter() (in chai/assertion.lua) compare.
local spyCallSequence = 0

function Spy.__call(self, ...)
  spyCallSequence = spyCallSequence + 1
  -- NOTE: `...` must be the last field in this constructor to expand to
  -- all arguments (Lua truncates it to one value otherwise) -- so seq is
  -- set as a separate statement, not inline here.
  local call = { n = select("#", ...), ... }
  call.seq = spyCallSequence
  table.insert(self.calls, call)
  if not self.fn then
    return
  end
  -- pcall the wrapped function so a call that throws still gets recorded
  -- (with call.threw/call.error set, for .threw() below) -- then re-raise
  -- the exact same error (level 0, so no extra "file:line:" gets prepended)
  -- so the spy stays transparent: callers see identical behavior to
  -- calling the unwrapped function directly.
  local results = { pcall(self.fn, ...) }
  local ok = table.remove(results, 1)
  if ok then
    call.threw = false
    return unpack(results)
  end
  call.threw = true
  call.error = results[1]
  error(results[1], 0)
end

function Spy:reset()
  self.calls = {}
end

function M.spy(fn)
  return setmetatable({ calls = {}, fn = fn }, Spy)
end

function M.spyOn(target, key)
  if type(target) ~= "table" then
    error("chai.spyOn(target, key): target must be a table, got " .. util.typeName(target), 2)
  end
  local original = target[key]
  if type(original) ~= "function" and not (type(original) == "table" and getmetatable(original) == Spy) then
    error(string.format("chai.spyOn(target, %q): target.%s is not a function", key, key), 2)
  end
  local spy = setmetatable({ calls = {}, fn = original, target = target, key = key, restored = false }, Spy)
  target[key] = spy
  function spy:restore()
    if not self.restored then
      self.target[self.key] = self.fn
      self.restored = true
    end
  end
  return spy
end

--[[
  chai.watch(tbl, opts)

  Wraps `tbl` in a proxy that transparently tracks:
    .calls      -- method calls (same shape as Spy.calls: { n, ..., seq })
    .mutations  -- __newindex writes: { key, oldValue, newValue, seq }
    .reads      -- __index reads (non-function values only): { key, value, seq }

  Testcode MUST go through the returned proxy, not `tbl` directly -- writes/
  reads/calls on `tbl` itself are invisible to the watch (no in-place
  patching, unlike spyOn).

  opts:
    deep  (bool)   -- if true, nested table values are themselves wrapped
                      (lazily, on first access) instead of passed through.
    depth (number) -- how many levels deep to wrap when deep=true. Default
                      1 (only tbl's direct table-valued fields become
                      watched proxies; their children are passed through
                      raw). Ignored if deep is falsy.

  The proxy always reads/writes `tbl` via rawget/rawset -- any metatable
  `tbl` itself has (e.g. an OOP class __index) is deliberately ignored, as
  if `tbl` were a plain table.
]]

local TableWatch = {}
TableWatch.__name = "watch"

-- proxy -> { calls, mutations, reads, real, opts, visited, remainingDepth }
-- Deliberately kept as a MODULE-LOCAL upvalue, not a field on TableWatch
-- itself (e.g. NOT `TableWatch.__state`) -- if it were a visible field,
-- any generic pairs()-based inspection of the raw TableWatch metatable
-- value (e.g. util.inspect(getmetatable(someProxy)), which happens
-- naturally whenever an assertion's actual value IS a metatable rather
-- than a proxy -- see assertion.lua's selfToken()) would walk straight
-- into it and, via each state's `visited` table (which references OTHER
-- proxies, which are themselves keys into this very map), recurse into a
-- cycle with no visited/seen-guard -- inspect() has none. Keeping this
-- table off of TableWatch entirely means nothing exposes it to pairs()
-- except the accessor functions below, none of which recurse into
-- inspect(). __mode = "k": weak keys so a proxy that's no longer
-- reachable from user code can still be collected.
local watchState = setmetatable({}, { __mode = "k" })

TableWatch.__chaiInspect = function(v)
  return string.format(
    "watch(%d call%s, %d mutation%s, %d read%s)",
    #v.calls, #v.calls == 1 and "" or "s",
    #v.mutations, #v.mutations == 1 and "" or "s",
    #v.reads, #v.reads == 1 and "" or "s"
  )
end

-- See util.lua's M.unwrap(): lets deepEqual/isArray (and anything else
-- that opts in) operate on the real underlying table instead of silently
-- seeing an empty proxy shell via pairs(). Does NOT record this as a
-- read/mutation -- unwrapping is a structural-comparison escape hatch,
-- not a tracked table access.
TableWatch.__chaiUnwrap = function(proxy)
  return watchState[proxy].real
end

-- Shared call-sequence counter with Spy, so .calledBefore()/.calledAfter()
-- style comparisons stay meaningful across plain spies and watch calls/
-- mutations/reads that happen interleaved.
local function nextSeq()
  spyCallSequence = spyCallSequence + 1
  return spyCallSequence
end

-- real -> proxy, shared across an entire watch() tree so that repeated
-- access yields the identical sub-proxy (watched.a.b == watched.a.b) and
-- cyclic references (t.self = t) terminate instead of recursing forever.
-- `remainingDepth` is how many further levels below THIS proxy may still
-- be wrapped (1 = this proxy's own table-valued fields get wrapped, their
-- children don't) -- carried in `state` and decremented on each further
-- descent, rather than re-derived from a fixed opts.depth every time.
local function makeTableWatch(real, opts, visited, remainingDepth)
  if visited[real] then
    return visited[real]
  end

  local proxy = setmetatable({}, TableWatch)
  watchState[proxy] = {
    calls = {}, mutations = {}, reads = {},
    real = real, opts = opts, visited = visited,
    remainingDepth = remainingDepth,
  }
  visited[real] = proxy

  return proxy
end

-- Wraps `v` in a nested watch proxy if `opts.deep` is set and this proxy
-- still has depth budget remaining; otherwise passes `v` through raw.
-- The child proxy's own budget is one less than the parent's.
local function wrapValue(v, opts, visited, remainingDepth)
  if type(v) ~= "table" then
    return v
  end
  if not opts.deep or remainingDepth <= 0 then
    return v
  end
  if getmetatable(v) == TableWatch then
    -- already a watch proxy (shouldn't normally happen on read of `real`,
    -- but guards against re-wrapping)
    return v
  end
  return makeTableWatch(v, opts, visited, remainingDepth - 1)
end

-- Reserved keys: reading watched.calls / .mutations / .reads returns the
-- tracking lists themselves instead of going through to `real` -- lets
-- assertion.lua treat a watch proxy like a regular Spy (v.calls etc.)
-- without special-casing TableWatch. `reset` returns a callable that
-- clears all three tracking lists (see below) -- Spy has a real :reset()
-- method since it's not a proxy; TableWatch has to hand back a closure
-- through __index instead, since `watched:reset()` is itself a proxied
-- field access. If `real` itself happens to have a field literally named
-- "calls"/"mutations"/"reads"/"reset", it becomes unreachable through the
-- proxy -- documented limitation, not solved.
local RESERVED = { calls = true, mutations = true, reads = true, reset = true }

function TableWatch.__index(proxy, key)
  local state = watchState[proxy]
  if key == "reset" then
    -- Clears tracking history only -- state.real/opts/visited (the proxy
    -- tree's structure and any deep sub-proxies) are left untouched, so
    -- resetting a parent doesn't invalidate or detach already-created
    -- child proxies (they keep their own independent tracking lists).
    return function(_)
      state.calls = {}
      state.mutations = {}
      state.reads = {}
    end
  end
  if RESERVED[key] then
    return state[key]
  end
  local real = state.real
  local value = rawget(real, key)

  if type(value) == "function" then
    -- wrap so the call itself gets recorded; call the ORIGINAL function
    -- with self = real (not proxy!), so field access inside the method
    -- body isn't itself tracked as a read/mutation through this proxy.
    -- pcall + re-raise (level 0), same pattern as Spy.__call, so
    -- call.threw/call.error get set for .threw() (assertion.lua) and the
    -- proxy stays transparent to the caller (identical behavior to
    -- calling the unwrapped method directly).
    return function(selfArg, ...)
      local seq = nextSeq()
      local call = { n = select("#", ...), ... }
      call.seq = seq
      call.key = key
      table.insert(state.calls, call)
      -- selfArg is `proxy` when called as proxy:key(...); substitute real.
      local target = (selfArg == proxy) and real or selfArg
      local results = { pcall(value, target, ...) }
      local ok = table.remove(results, 1)
      if ok then
        call.threw = false
        return unpack(results)
      end
      call.threw = true
      call.error = results[1]
      error(results[1], 0)
    end
  end

  table.insert(state.reads, { key = key, value = value, seq = nextSeq() })

  return wrapValue(value, state.opts, state.visited, state.remainingDepth)
end

function TableWatch.__newindex(proxy, key, newValue)
  local state = watchState[proxy]
  if RESERVED[key] then
    error("chai.watch: '" .. key .. "' is reserved and cannot be written through the proxy", 2)
  end
  local real = state.real
  local oldValue = rawget(real, key)
  table.insert(state.mutations, { key = key, oldValue = oldValue, newValue = newValue, seq = nextSeq() })
  rawset(real, key, newValue)
end

-- rawlen(real), not tracked as a "read" -- cheap to support, so included.
TableWatch.__len = function(proxy)
  local state = watchState[proxy]
  return rawlen(state.real)
end

-- pairs(watched) -- iterates `real`'s actual fields via next(), not the
-- empty proxy shell. (CORRECTION, see PROGRESS.md Session 6: __pairs is
-- NOT removed in Lua 5.3+ -- that was a wrong claim in an earlier version
-- of this comment, confirmed both against the 5.3/5.4 reference manuals
-- and by testing directly against this project's lua5.4. Only __ipairs
-- is deprecated as of 5.4, and even that reportedly still works -- not
-- relevant here since this only implements __pairs.)
-- Deliberately NOT tracked as a series of reads, same reasoning as
-- __chaiUnwrap: iterating is a structural/bulk access, not a targeted
-- property read -- tracking every element as a .reads entry would make
-- unrelated code (e.g. deepEqual, or any incidental pairs() call) an
-- untraceable source of read-count noise. If `opts.deep` is set, values
-- are returned RAW (not as nested watch() proxies) for the same
-- consistency reason -- creating a sub-proxy as a side effect of mere
-- iteration would itself be an untracked but observable side effect
-- (populating state.visited). Revisit if deep-wrapped iteration turns
-- out to be wanted after all -- easy to change, just a design call made
-- for the first pass.
TableWatch.__pairs = function(proxy)
  local state = watchState[proxy]
  return next, state.real, nil
end

TableWatch.__eq = function(a, b)
  local stateA = watchState[a]
  local stateB = watchState[b]
  local realA = stateA and stateA.real or a
  local realB = stateB and stateB.real or b
  return realA == realB
end

function M.watch(tbl, opts)
  if type(tbl) ~= "table" then
    error("chai.watch(tbl, opts): tbl must be a table, got " .. util.typeName(tbl), 2)
  end
  opts = opts or {}
  if opts.deep and not opts.depth then
    opts.depth = 1
  end
  return makeTableWatch(tbl, opts, {}, opts.depth or 0)
end

-- Exposed so chai/assertion.lua can do `getmetatable(v) == Spy` (isSpy) /
-- `getmetatable(v) == TableWatch` (isWatch).
M.Spy = Spy
M.TableWatch = TableWatch

return M

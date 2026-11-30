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

local M = {}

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
-- without special-casing TableWatch. If `real` itself happens to have a
-- field literally named "calls"/"mutations"/"reads", it becomes
-- unreachable through the proxy -- documented limitation, not solved.
local RESERVED = { calls = true, mutations = true, reads = true }

function TableWatch.__index(proxy, key)
  local state = watchState[proxy]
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
-- NOTE: pairs(watched)/ipairs(watched) do NOT work correctly (iterate the
-- empty proxy table, not `real`) -- __pairs was removed again in Lua 5.3+,
-- so this can't be fixed the same cheap way. Documented limitation; not
-- solved. If iteration support becomes necessary, options are (a) a
-- manual watched:pairs()/iter() method, or (b) requiring callers to
-- iterate `real` directly (breaks tracking for that access pattern).
TableWatch.__len = function(proxy)
  local state = watchState[proxy]
  return rawlen(state.real)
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

M.TableWatch = TableWatch

return M

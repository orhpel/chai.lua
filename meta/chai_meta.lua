---@meta

--[[
LuaLS (https://luals.github.io) type definitions for chai.lua.

This file is never `require`d at runtime -- it exists purely so the
language server can offer autocomplete/hover/go-to-definition for the
chai API. It's needed at all because chai.Assertion's fields (.to, .not,
.equal, .property, ...) are produced dynamically by a metatable
`__index` *function* (see chai/assertion.lua), which is fundamentally
opaque to static analysis -- there's no static field for LuaLS to see,
so without this file `expect(x).to.equal` would just type as `any`.

How to enable it: add the folder this file lives in (the parent of
`chai/`, i.e. wherever `types/chai/init.lua` sits) to your
`.luarc.json`'s `workspace.library` list -- see the .luarc.json shipped
alongside this file. LuaLS then reads *this* file for chai's types
instead of trying (and failing) to infer them from the real,
dynamically-dispatched implementation.

Kept as a single file mapped to the public `chai` module surface
(require("chai")) rather than mirroring every internal submodule
(chai.util/chai.spy/chai.assertion/chai.suite) -- those are
implementation details client code doesn't normally require directly.

NOTE: this only documents the *shape* of the API for tooling purposes.
Wording/behavior details (what exactly a message says, error semantics,
etc.) still live as prose comments in the real implementation files --
intentionally not duplicated or reconciled here yet.

NOTE ON `---@field` ORDERING: all @field annotations for a class must
form one contiguous comment block directly above that class's `---@class`
  line -- that's why the chain-word/modifier fields (which are just
  self-referencing constants, no params to document) stay as one @field
  block. Actual check methods are declared as real functions below instead,
so each parameter can be documented individually.
]]

---@alias chai.TypeName
---|"string"
---|"number"
---|"table"
---|"function"
---|"boolean"
---|"nil"
---|"spy"
---|"watch"

---@alias chai.Matcher
---| string # substring match against the caught error message
---| any # exact equality against the caught error value

-- ============================================================
-- Assertion -- the fluent expect(...) chain object
-- ============================================================
--
-- Every field below returns another chai.Assertion so chaining keeps
-- type-checking no matter how deep -- e.g.
--   expect(x).to.have.property("a").that.equals(1)
-- LuaLS can't (and doesn't need to) track what self.value has narrowed to
-- at each step -- that's a dynamic runtime concept (see descend() in
-- chai/assertion.lua), not something meaningfully expressible statically.
---
---Language chains (no-ops for readability):
---@class chai.Assertion
---@field ["and"] chai.Assertion
---@field ["not"] chai.Assertion
---@field any chai.Assertion
---@field at chai.Assertion
---@field be chai.Assertion
---@field been chai.Assertion
---@field but chai.Assertion
---@field deep chai.Assertion
---@field does chai.Assertion
---@field each chai.Assertion
---@field every chai.Assertion
---@field has chai.Assertion
---@field have chai.Assertion
---@field is chai.Assertion
---@field of chai.Assertion
---@field same chai.Assertion
---@field still chai.Assertion
---@field strict chai.Assertion
---@field that chai.Assertion
---@field to chai.Assertion
---@field which chai.Assertion
---@field with chai.Assertion

local Assertion = {}

-- ---------- Equality ----------

---@param expected any
---@return chai.Assertion
function Assertion.equal(expected) end
Assertion.equals = Assertion.equal

---@param expected any
---@return chai.Assertion
function Assertion.eql(expected) end
Assertion.eqls = Assertion.eql

-- ---------- Type checks ----------

---@param typeName chai.TypeName
---@return chai.Assertion
function Assertion.a(typeName) end
Assertion.an = Assertion.a

---@param class table
---@return chai.Assertion
function Assertion.instanceOf(class) end
Assertion.instanceof = Assertion.instanceOf

-- ---------- Properties / structure ----------

---@param name string|number
---@param value any? # if given, also checks the property's value (== or deepEqual with .deep)
---@return chai.Assertion
function Assertion.property(name, value) end

---@param expected any
---@return chai.Assertion
function Assertion.include(expected) end
Assertion.includes = Assertion.include
Assertion.contain = Assertion.include
Assertion.contains = Assertion.include

---@param ... string|number # keys the table must have (subset by default, exact with .strict)
---@return chai.Assertion
function Assertion.keys(...) end

---@param n integer? # omit to just chain onto the length without asserting a value
---@return chai.Assertion
function Assertion.length(n) end
Assertion.lengthOf = Assertion.length

---@return chai.Assertion
function Assertion.empty() end

-- ---------- Strings ----------

---@param pattern string # a Lua pattern, or a literal substring with .strict
---@return chai.Assertion
function Assertion.match(pattern) end
Assertion.matches = Assertion.match

-- ---------- Functions / errors ----------

---@param matcher chai.Matcher?
---@return chai.Assertion
function Assertion.throw(matcher) end

---@param matcher chai.Matcher? # additionally checks the caught message from the previous chain step
---@return chai.Assertion
function Assertion.fail(matcher) end

-- ---------- Numeric comparisons ----------

---@param n number
---@return chai.Assertion
function Assertion.above(n) end
Assertion.gt = Assertion.above
Assertion.greaterThan = Assertion.above

---@param n number
---@return chai.Assertion
function Assertion.least(n) end
Assertion.gte = Assertion.least

---@param n number
---@return chai.Assertion
function Assertion.below(n) end
Assertion.lt = Assertion.below
Assertion.lessThan = Assertion.below

---@param n number
---@return chai.Assertion
function Assertion.most(n) end
Assertion.lte = Assertion.most

---@param min number
---@param max number
---@return chai.Assertion
function Assertion.within(min, max) end

---@param expected number
---@param precision integer? # decimal places to match to; default 2 (Jest's toBeCloseTo convention)
---@return chai.Assertion
function Assertion.closeTo(expected, precision) end
Assertion.approximately = Assertion.closeTo

-- ---------- Generic escape hatches ----------

---@param predicate fun(value: any): boolean
---@return chai.Assertion
function Assertion.satisfy(predicate) end

---@param list any[] # == by default, deepEqual per element with .deep
---@return chai.Assertion
function Assertion.oneOf(list) end

-- ---------- Spies (self.value must be a chai.Spy) ----------

---@param key string|number? # if given, only counts calls to that method (relevant for chai.TableWatch, where multiple methods share one .calls list); plain chai.Spy calls have no key
---@return chai.Assertion
function Assertion.called(key) end

---@return chai.Assertion
function Assertion.calledOnce() end

---@param n integer
---@param key string|number?
---@return chai.Assertion
function Assertion.calledTimes(n, key) end

---@param ... any # == by default, deepEqual per argument with .deep
---@return chai.Assertion
function Assertion.calledWith(...) end

---@param key string|number # restricts the match to calls of this method (see .called()'s key param)
---@param ... any # == by default, deepEqual per argument with .deep
---@return chai.Assertion
function Assertion.calledOnWith(key, ...) end

---@param matcher chai.Matcher?
---@return chai.Assertion
function Assertion.threw(matcher) end

---@param other chai.Spy
---@return chai.Assertion
function Assertion.calledBefore(other) end

---@param other chai.Spy
---@return chai.Assertion
function Assertion.calledAfter(other) end

-- ---------- Table watch (self.value must be a chai.TableWatch) ----------
-- .calls-based checks (.called()/.calledOnce()/.calledTimes()/.calledWith()/
-- .threw()/.calledBefore()/.calledAfter() above) also work against a
-- chai.TableWatch, not just chai.Spy -- no separate declarations needed
-- for those. Only .mutations/.reads need their own methods, since plain
-- Spy has neither.

---@param key string|number? # omit to match a mutation/read of ANY key
---@return chai.Assertion
function Assertion.mutated(key) end

---@param n integer
---@param key string|number?
---@return chai.Assertion
function Assertion.mutatedTimes(n, key) end

---@param old any # == by default, deepEqual with .deep
---@param key string|number?
---@return chai.Assertion
function Assertion.mutatedFrom(old, key) end

---@param new any # == by default, deepEqual with .deep
---@param key string|number?
---@return chai.Assertion
function Assertion.mutatedTo(new, key) end

---@param old any # == by default, deepEqual with .deep
---@param new any # == by default, deepEqual with .deep
---@param key string|number?
---@return chai.Assertion # requires BOTH old and new to match on the SAME recorded mutation (stricter than .mutatedFrom(old) + .mutatedTo(new) run separately, which can each match a different entry)
function Assertion.mutatedFromTo(old, new, key) end

---@param key string|number?
---@return chai.Assertion
function Assertion.read(key) end

---@param n integer
---@param key string|number?
---@return chai.Assertion
function Assertion.readTimes(n, key) end

-- ============================================================
-- Spy
-- ============================================================

---@class chai.SpyCall
---@field n integer # argument count (see chai.spy's header comment for why)
---@field seq integer # position in the global cross-spy call order
---@field threw boolean? # set once the call has run, if the wrapped fn had one
---@field error any # the caught error, if threw is true
---@field calls chai.SpyCall[]

---@class chai.Spy
---@overload fun(...: any): any
local Spy = {}

---@return nil
function Spy:reset() end

-- Only present on spies created via chai.spyOn(...) (not chai.spy(...),
-- which never patched anything in the first place).
---@class chai.SpyHandle : chai.Spy
local SpyHandle = {}

---@return nil
function SpyHandle:restore() end

-- ============================================================
-- TableWatch (chai.watch())
-- ============================================================

---@class chai.Mutation
---@field key string|number
---@field oldValue any
---@field newValue any
---@field seq integer # position in the same global cross-spy/watch call order as chai.SpyCall.seq

---@class chai.Read
---@field key string|number
---@field value any
---@field seq integer

---@class chai.WatchOptions
---@field deep boolean? # if true, nested table-valued fields become watched proxies too (lazily)
---@field depth integer? # how many levels deep to wrap when deep=true; default 1

---@class chai.TableWatch
---@field calls chai.SpyCall[] # method calls -- same shape/semantics as chai.Spy.calls
---@field mutations chai.Mutation[]
---@field reads chai.Read[]
local TableWatch = {}

---Clears .calls/.mutations/.reads (tracking history only) without
---detaching or affecting any deep sub-proxies -- their own tracking
---lists are independent and untouched by a parent's reset().
---@return nil
function TableWatch:reset() end

-- ============================================================
-- The chai module itself (require("chai"))
-- ============================================================

---`or` is a reserved word -- access via chai["or"](...), same as real usage.
---@class chai
---@field ["or"] fun(...: chai.Assertion): chai.Assertion
local chai = {}

---@param value any
---@param name string? # optional label used to build friendlier @{self} tokens in messages
---@return chai.Assertion
function chai.expect(value, name) end

---@param nameOrFn string|fun()
---@param fn fun()?
function chai.suite(nameOrFn, fn) end

chai.Suite = chai.suite

---@param ... chai.Assertion # assertion chains built inside the current chai.suite(...)
---@return chai.Assertion
function chai.Or(...) end

---@param fn fun(...: any): any
---@return chai.Spy
function chai.spy(fn) end

---@param target table
---@param key string
---@return chai.SpyHandle
function chai.spyOn(target, key) end

---@param tbl table
---@param opts chai.WatchOptions?
---@return chai.TableWatch
function chai.watch(tbl, opts) end

return chai

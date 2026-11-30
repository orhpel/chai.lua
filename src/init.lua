--[[
  chai/init.lua -- a Lua port of chai.js's `expect` BDD assertion style
  (core subset), split across a small package instead of one file:

    chai/init.lua       -- this file: wires everything together, defines
                           chai.expect() and re-exports the public API
    chai/util.lua       -- pure helpers (isArray, deepEqual, typeName,
                           inspect, fillTokens) -- no dependencies
    chai/spy.lua        -- the Spy metatable, chai.spy()/chai.spyOn()
                           -- depends only on chai.util
    chai/assertion.lua  -- the Assertion metatable: every .method(), the
                           @{token} message system, the __index dispatcher
                           -- depends on chai.util and chai.spy
    chai/suite.lua       -- chai.suite()/chai.Or() -- depends on neither
                           assertion nor spy; only ever touches plain
                           chain/entry tables built by assertion.lua's
                           dispatcher via registerChain()

  `require("chai")` (this file) is the only entry point client code needs;
  the submodules are implementation details (though nothing stops you from
  requiring e.g. "chai.spy" directly if you only want spies).

  See each submodule's own header comment for what it's responsible for.
  This file also carries the "big picture" documentation for the whole
  library -- supported chains/modifiers, message tokens, Suite/Or, spies,
  each/every/any, and the full assertion method list -- rather than
  scattering it, since that's what someone reads first to get oriented.

  Supported language chains (no-ops for readability, returned via __index):
    to, be, been, is, that, which, and, has, have, with, at, of, same, but, does, still

  Supported modifier chains:
    not    -> toggles negation for the *next* assertion call
    deep   -> makes the *next* assertion call use deep/structural comparison
              (and, for .property(), turns the name into a dot-separated
              path -- see below)
    strict -> makes the *next* assertion call stricter, where that concept
              applies:
                .property(path) -- a structurally broken deep path (an
                  intermediate segment isn't a table) raises an error
                  instead of just evaluating to "not found"
                .include(obj)/.contain(obj) -- forbids extra keys in the
                  target beyond what's in `obj` (exact shape, not just subset)
                .keys(...) -- forbids extra keys in the target beyond the
                  ones listed (exact key set, not just "has at least these")
                .match(pattern)/.matches(pattern) -- treats `pattern` as a
                  literal substring instead of a Lua pattern
              Not every assertion has a meaningful notion of "stricter" --
              .strict is a no-op for the rest (e.g. .equal, .a/.an, .fail,
              .length/.lengthOf, .empty, .satisfy, .oneOf).
    each   -> (alias: every) fans the *entire rest of the chain* out across
              every element of a table value, as if you'd written a
              separate expect(element)... for each one -- all of them must
              pass. Unlike not/deep/strict (which apply once, to the very
              next call, then reset), each/every/any is persistent: once
              set, it stays active for every remaining call in the chain.
              A failing element short-circuits the *rest of the chain for
              that element only* (mirroring how a normal chain aborts after
              its first failure), while other elements keep going
              independently -- e.g.
                expect(items, "Items").to.each.have.property("id").that.is.above(0)
              not/deep/strict set before or after .each/.any apply to each
              element's checks, not to the aggregate pass/fail decision.
              self.value itself is left untouched (there's no single
              derived value to chain onto, unlike .property()/.length()).
    any    -> like .each, but at least one element must pass rather than
              all of them; on failure, lists every element's failure as an
              alternative (same idea as chai.Or, just automatic over a
              table's elements instead of explicit chains).

  Supported assertion methods:
    .equal(x) / .equals(x)   -- strict equality (or deep, if .deep was used)
    .eql(x)   / .eqls(x)     -- always deep/structural equality
    .a(typeName) / .an(typeName)  -- type check ("string","number","table","function","boolean","nil","spy")
    .instanceOf(class) / .instanceof(class)
        -- walks self.value's metatable chain looking for `class` -- supports
        -- the common Lua idiom setmetatable(instance, Class), including
        -- single inheritance via setmetatable(SubClass, SuperClass).
        -- NOTE: write .to.be.instanceOf(X), not .to.be.an.instanceOf(X) --
        -- .a/.an are real methods here, not no-op connectors like in chai.js
    .property(name [, value])     -- table has key `name` [equal to `value`]; chainable on the value
        -- with .deep: `name` is a dot-separated path into nested tables/
        -- arrays, e.g. .deep.property("a.b.2.c") -- each segment is used
        -- as a number if tonumber() recognizes it (so array indices in
        -- the path work), otherwise as a string key. See `strict` above
        -- for how a structurally broken path is handled.
    .include(x) / .contain(x) / .includes(x) / .contains(x)
        -- string substring, array element, or object subset (all support .deep/.strict)
    .match(pattern) / .matches(pattern)
        -- self.value must be a string; pattern is a Lua pattern (or a
        -- literal substring, with .strict)
    .throw([matcher])
        -- self.value must be a function; matcher is a substring (string) or exact error value
    .fail([matcher])
        -- succeeds when the *previous step in the same chain* failed
        -- (any Lua error, not just a "normal" assertion mismatch);
        -- matcher (like .throw()'s) additionally checks the caught
        -- message. Only meaningful inside a chai.suite(...) -- outside
        -- one, a failing assertion raises immediately and never reaches
        -- .fail(). Formalizes the "assert that this assertion fails"
        -- pattern this library's own specs used to hand-roll:
        --   chai.suite(function()
        --     expect(5).to.equal(6).fail()
        --   end)
        -- Chains onto the caught message, same as .throw() does:
        --   expect(5).to.equal(6).fail().that.match("equal 6")
    .above(n) / .gt(n) / .greaterThan(n)   -- numeric: strictly greater than
    .least(n) / .gte(n)                    -- numeric: greater than or equal
    .below(n) / .lt(n) / .lessThan(n)      -- numeric: strictly less than
    .most(n) / .lte(n)                     -- numeric: less than or equal
    .within(min, max)                      -- numeric: min <= value <= max
    .closeTo(expected, precision) / .approximately(expected, precision)
        -- numeric: matches `expected` to `precision` decimal places
        -- (default 2) -- tolerance is 10^-precision / 2, same convention
        -- as Jest's toBeCloseTo
    .called() -- self.value must be a chai.spy(...)/chai.spyOn(...); was it called at all?
    .calledOnce() / .calledTimes(n)
    .calledWith(...) / .deep.calledWith(...)
        -- was it called with these args at least once? (== by default, deepEqual with .deep)
    .threw([matcher]) -- did the wrapped function raise on any call? matcher works like .throw()'s
    .calledBefore(otherSpy) / .calledAfter(otherSpy)
        -- compares each spy's *earliest* call against a shared global call
        -- order (spanning all spies, not just calls on the same one)
    .length(n) / .lengthOf(n)     -- table/string length (#); chainable on the length, like .property()
    .keys(...)                    -- table has all of these keys (subset by default, exact with .strict)
    .empty()                      -- string has zero length, or table has no keys at all
    .satisfy(predicate)           -- passes when predicate(value) returns truthy; generic escape hatch
    .oneOf(list) / .deep.oneOf(list)
        -- value equals at least one element of `list` (== by default, deepEqual with .deep)

  OR logic across assertions:
    Real chai has no `.or` chain word, and this library can't fake one
    either -- outside of a Suite, assertion failures raise immediately, so
    `.to.equal(1).or.equal(2)` would already have unwound before `.or` is
    ever reached. Instead, chai.Or(...) works *inside* a chai.suite(...)
    (see below), taking already-built assertion chains directly as
    arguments (bracket syntax for chai["or"], since `or` is reserved):
      chai.suite(function()
        chai.Or(
          expect(x).to.equal(1),
          expect(x).to.equal(2)
        )
      end)
    chai.Or(...) requires an active suite -- there's no meaningful way to
    combine already-thrown, already-unwound assertion failures otherwise.

  Suites -- collecting multiple assertions and running them together:
    chai.suite([name, ]fn) runs fn() with assertion collection enabled:
    every expect(...) call inside it opens a "chain" whose assertion
    methods (.equal, .property, ...) don't check anything immediately --
    they just queue up and keep returning self, so the usual fluent syntax
    is unaffected. Once fn() returns, the suite runs every queued chain in
    order and raises one combined error listing every failure, e.g.:
      chai.suite(function()
        expect(user.name).to.equal("Ada")
        expect(user.age).to.be.at.least(18)
        expect(user).to.have.property("email")
      end)
    If one step in a chain fails, the rest of *that same* chain is skipped
    (e.g. .property("x").that.equals(1) never reaches .equals if the
    property didn't exist) -- but independent chains elsewhere in the suite
    still run and get reported. This is also what makes the no-workaround
    chai.Or(...) above possible (see "OR logic" above).

  Naming a value & @{token} error messages:
    expect(value, name) accepts an optional label:
      expect(retries, "retries").to.be.below(5)
    Every assertion's error message is built from an `@{token}` template,
    filled in once the check actually runs:
      @{self}  -- `name` if one was given to expect(), otherwise falls
                  back to the inspected value (so messages read fine either
                  way)
      @{act}   -- the actual value currently under test
      @{exp}   -- the "expected" value, if the assertion has one (empty
                  string otherwise)
      @{not}   -- "not " if the .not modifier was set, otherwise "" --
                  lets one template cover both wordings, e.g.
                  "expected @{self} to @{not}equal @{exp}"
    Some methods add further tokens for their own use (e.g. `@{min}`/
    `@{max}` for .within(), `@{type}` for .a()/.an(), `@{name}` for
    .property()).

    A name also automatically extends as the chain descends into a derived
    value, so later messages stay informative instead of describing
    something the chain has since moved past:
      .property(key) -- appends ".key",  e.g. "Response" -> "Response.data"
      .length()       -- appends ".length", e.g. "Items" -> "Items.length"
      .each/.any      -- each element gets "[i]" appended, e.g.
                         "Items" -> "Items[2]" -- and further .property()
                         etc. on that element keeps extending from there,
                         e.g. "Items[2].id"
    This only happens when a name was already given -- without one,
    @{self} already falls back to inspect(value), which automatically
    reflects whatever self.value currently is, so there's nothing to fix.

  Usage:
    local expect = require("chai").expect
    expect(5).to.equal(5)
    expect({1,2,3}).to.include(2)
    expect("hello world").to.include("world")
    expect({a=1,b=2}).to.have.property("a").that.equals(1)
    expect(function() error("boom") end).to.throw("boom")
    expect(5).to["not"].equal(6)
    expect({1,{2,3}}).to.deep.equal({1,{2,3}})
    expect(retries, "retries").to.be.below(5) -- named, for nicer messages

  Each assertion method resets the `not` / `deep` flags once it runs, matching
  the "one modifier applies to the next real check" mental model used here.
  This is a prototype covering the core subset of the chai API, not the full
  library (no `.should` style; spies are minimal call-tracking wrappers, not
  a full sinon -- no stubbed return values, no argument matchers beyond
  positional ==/deepEqual, etc).
]]

local Assertion = require("chai.assertion")
local spy = require("chai.spy")
local suite = require("chai.suite")

local M = {}

-- expect(value [, name]) -- the one true entry point. `name` is an optional
-- label used to build friendlier @{self} tokens in messages (see the
-- "Naming a value" section above). Registers with the currently active
-- chai.suite(...), if any (see chai/suite.lua's registerChain()) -- a
-- no-op outside of one, so expect() behaves identically whether or not a
-- suite is active.
function M.expect(value, name)
  local self = setmetatable({ value = value, name = name, flags = {} }, Assertion)
  suite.registerChain(self)
  return self
end

M.suite = suite.suite
M.Suite = suite.suite
M["or"] = suite.Or
M.Or = suite.Or

M.spy = spy.spy
M.spyOn = spy.spyOn
M.watch = spy.watch
M.TableWatch = spy.TableWatch

return M

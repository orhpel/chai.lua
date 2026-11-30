--[[
  chai/assertion.lua

  The Assertion metatable itself: assertThat()/the @{token} message system,
  selfToken()/descend() (auto-naming), every .method() (equal, property,
  include, throw, fail, match, the numeric comparisons, length/keys/empty,
  satisfy/oneOf, the spy assertions, each/every/any), and the __index
  dispatcher that ties .not/.deep/.strict/.each/.any and Suite-deferral
  together.

  Depends on chai.util (pure helpers) and chai.spy (for the isSpy/spy
  assertions) -- NOT on chai.suite: the __index dispatcher only ever reads
  a plain `self.__chain` field (set from the outside, by chai.expect() in
  init.lua via chai.suite's registerChain()), so this file never needs to
  require chai.suite itself. That keeps the dependency graph a simple line
  (util, spy) <- assertion <- init, with suite as its own independent leaf
  next to util/spy (see chai/init.lua for how they're wired together).

  Exports just the Assertion table -- chai.expect() (init.lua) is what
  actually creates instances via setmetatable(self, Assertion).
]]

local util = require("chai.util")
local Spy = require("chai.spy").Spy
local TableWatch = require("chai.spy").TableWatch

local isArray = util.isArray
local deepEqual = util.deepEqual
local typeName = util.typeName
local inspect = util.inspect
local fillTokens = util.fillTokens
local unpack = util.unpack

-- ============================================================
-- Error message templates & tokens
-- ============================================================
--
-- Error message templates use `@{tokenName}` placeholders instead of being
-- pre-formatted strings. This keeps message *wording* in each assertion
-- method, while the actual value substitution happens centrally in
-- assertThat(), once the assertion is actually evaluated (which, inside a
-- Suite, may happen well after the template string was built - see below).
--
-- Tokens always available:
--   @{self}  -- the expect()'ed value's *name*, i.e. the optional label
--              passed as expect(value, "name"); empty string if no name
--              was given.
--   @{act}   -- the actual value currently under test (self.value at the
--              time the check runs -- this can have changed since the
--              chain started, e.g. after `.property(...)` re-targets it).
--   @{exp}   -- the "expected" value of the assertion, if the assertion
--              has one; empty string otherwise. Individual assertion
--              methods pass this in (and may add further custom tokens,
--              e.g. `@{min}`/`@{max}` for `.within()`) via the `extra`
--              table argument to assertThat().
--   @{not}   -- "not " (with trailing space) if the .not modifier was set
--              for this check, otherwise "". Lets a single message
--              template cover both the positive and negated wording, e.g.
--              "expected @{self} to @{not}equal @{exp}" reads as
--              "...to equal 5" or "...to not equal 5" depending on @{not}.
--              This is why negTemplate below is optional: whenever the
--              only difference between the pos/neg wording is that one
--              extra "not", posTemplate + @{not} covers both, and
--              negTemplate can be omitted (nil).
--   @{deep}  -- "deeply " if the .deep modifier was set, otherwise "".
--   @{strict}-- "strictly " if the .strict modifier was set, otherwise "".
--              Same idea as @{not}: only assertions whose wording actually
--              changes with .deep/.strict reference these (e.g. .equal,
--              .property, .include); the rest simply don't use the token,
--              which is harmless (an unused token is just never substituted).
local function selfToken(self)
  -- If a name was given via expect(value, "name"), @{self} shows it.
  -- Otherwise it falls back to the inspected actual value, so default
  -- message templates like "expected @{self} to equal @{exp}" always read
  -- naturally (this mirrors the un-named behavior chai.lua had before
  -- tokens existed). @{act} is still always available separately if you
  -- want the raw value regardless of whether a name was set.
  return self.name and tostring(self.name) or inspect(self.value)
end

-- Extends self.name to describe a derived value, for methods that
-- re-target self.value to something else (a resolved property, a length,
-- a per-element fork -- see .property()/.length()/.each() below). Without
-- this, a chain like .property("name") would keep the *original* object's
-- name (or its inspected value) in later messages even though self.value
-- no longer refers to that object at all -- e.g. "expected Element to
-- equal 5" instead of the far more useful "expected Element.name to equal
-- 5". Only rewrites the name if one was already set: with no name, @{self}
-- already falls back to inspect(self.value), which automatically reflects
-- whatever self.value currently is -- nothing to fix in that case.
local function descend(self, suffix)
  if self.name then
    self.name = self.name .. suffix
  end
end

-- Shared opening shared by most assertion message templates below (they
-- differ only in what comes after it). Not used by .property() ("object",
-- not "@{self}", is the grammatical subject there), .throw() ("function"),
-- or .fail() (talks about "the previous assertion", not "@{self}").
local EXPECTED = "expected @{self} to @{not}"

-- ============================================================
-- Assertion core
-- ============================================================

local Assertion = {}

-- Applies the pending not/deep flags to a computed boolean result and
-- raises a Lua error (like chai throwing an AssertionError) on failure.
-- Resets not/deep after use so they only affect the assertion just made.
--
-- `posTemplate` is a `@{token}`-templated string (see above) covering the
-- non-negated wording. `negTemplate` is optional: pass nil/false when the
-- only difference from posTemplate would be the word "not" -- posTemplate
-- combined with the `@{not}` token already covers that case. Only pass a
-- real negTemplate when the negated wording needs to differ more than that
-- (e.g. dropping a clause that doesn't make sense once negated).
-- `extra` is an optional table of additional tokens for this specific
-- assertion (typically at least `exp`; some methods add more, e.g. `name`,
-- `type`, `min`, `max`, `delta`).
local function assertThat(self, ok, posTemplate, negTemplate, extra)
  local negate = self.flags.negate
  local deep = self.flags.deep
  local strict = self.flags.strict
  self.flags.negate = false
  self.flags.deep = false
  self.flags.strict = false

  local failed = (negate and ok) or (not negate and not ok)
  if failed then
    local tokens = {
      self = selfToken(self),
      act = inspect(self.value),
      exp = "",
      ["not"] = negate and "not " or "",
      deep = deep and "deeply " or "",
      strict = strict and "strictly " or "",
    }
    if extra then
      for k, v in pairs(extra) do tokens[k] = v end
    end
    local template = negate and (negTemplate or posTemplate) or posTemplate
    error(fillTokens(template, tokens), 3)
  end
  return self
end

local CHAIN_WORDS = {
  to = true, be = true, been = true, is = true, that = true,
  ["and"] = true, has = true, have = true, with = true, at = true,
  of = true, same = true, but = true, does = true, still = true,
  which = true,
}

function Assertion.equal(self, expected)
  local ok
  if self.flags.deep then
    ok = deepEqual(self.value, expected)
  else
    ok = self.value == expected
  end
  return assertThat(
    self, ok,
    EXPECTED .. "@{deep}equal @{exp}",
    nil,
    { exp = inspect(expected) }
  )
end
Assertion.equals = Assertion.equal

function Assertion.eql(self, expected)
  return assertThat(
    self, deepEqual(self.value, expected),
    EXPECTED .. "deeply equal @{exp}",
    nil,
    { exp = inspect(expected) }
  )
end
Assertion.eqls = Assertion.eql

function Assertion.a(self, typeStr)
  local actual = typeName(self.value)
  return assertThat(
    self, actual == typeStr,
    EXPECTED .. "be a @{exp} but got @{type}",
    EXPECTED .. "be a @{exp}",
    { exp = typeStr, type = actual }
  )
end
Assertion.an = Assertion.a

-- .instanceOf(class) / .instanceof(class) -- walks self.value's metatable
-- chain looking for `class`. Supports the common Lua "class" idiom where
-- instances are setmetatable(instance, MyClass), and (single) inheritance
-- is expressed as setmetatable(SubClass, SuperClass) -- so this also
-- matches instances of a subclass against a superclass, not just an exact
-- metatable match.
--
-- NOTE: write `expect(x).to.be.instanceOf(Y)`, not `.to.be.an.instanceOf(Y)`
-- -- unlike real chai.js, `.a`/`.an` aren't no-op connector words here, they
-- ARE the type-check assertion (.a("string")), so `.an` on its own returns
-- a callable, not `self`, and chaining .instanceOf directly off of it fails.
function Assertion.instanceOf(self, class)
  if type(class) ~= "table" then
    error("expected a table (a class/metatable) for .instanceOf(), got " .. typeName(class), 3)
  end
  local ok = false
  local mt = getmetatable(self.value)
  while mt do
    if mt == class then
      ok = true
      break
    end
    mt = getmetatable(mt)
  end
  return assertThat(
    self, ok,
    EXPECTED .. "be an instance of @{exp}",
    nil,
    { exp = tostring(class) }
  )
end
Assertion.instanceof = Assertion.instanceOf

-- Resolves a dot-separated property path (e.g. "a.b.2.c") against `target`,
-- one segment at a time. Each segment is looked up as a number if
-- tonumber() recognizes it (so array/list indices in the path work), and
-- as a plain string key otherwise.
--
-- Only used when .deep is set on a .property(...) call (see below) -- a
-- plain, non-deep .property("a.b") still means "the literal key 'a.b'",
-- unchanged from before this existed.
--
-- Returns (value, found). A simply-missing final key is not an error --
-- that's exactly what .property() is meant to detect, so it just yields
-- found=false, same as ever. What `strict` controls is the OTHER failure
-- mode: the path is structurally broken (e.g. "a.b.c" but target.a.b is a
-- string, not a table, so ".c" can't be looked up at all). Non-strict
-- treats that the same as "not found" too, since a Suite collecting many
-- assertions shouldn't hard-abort on one malformed path; strict raises
-- immediately instead, since that's more likely a typo in the path than a
-- legitimate "value happens to be missing".
local function resolvePropertyPath(target, path, strict)
  local current = target
  for segment in tostring(path):gmatch("[^.]+") do
    if type(current) ~= "table" then
      if strict then
        error(
          string.format(
            "cannot resolve property path %q: reached non-table value %s before segment %q",
            path, inspect(current), segment
          ),
          0
        )
      end
      return nil, false
    end
    current = current[tonumber(segment) or segment]
  end
  return current, current ~= nil
end

function Assertion.property(self, name, expectedVal)
  local target = self.value
  local hasProp, actualVal

  if self.flags.deep and type(name) == "string" then
    actualVal, hasProp = resolvePropertyPath(target, name, self.flags.strict)
  else
    hasProp = type(target) == "table" and target[name] ~= nil
    actualVal = hasProp and target[name] or nil
  end

  local ok = hasProp

  if ok and expectedVal ~= nil then
    if self.flags.deep then
      ok = deepEqual(actualVal, expectedVal)
    else
      ok = actualVal == expectedVal
    end
  end

  local posTemplate
  local extra = { name = string.format("%q", name) }
  if expectedVal ~= nil then
    extra.exp = inspect(expectedVal)
    posTemplate = "expected object to @{not}have property @{name} @{deep}equal to @{exp}"
  else
    posTemplate = "expected object to @{not}have property @{name}"
  end

  assertThat(self, ok, posTemplate, nil, extra)

  -- Like real chai: after checking a property, the assertion's subject
  -- becomes that property's value, so you can keep chaining on it:
  --   expect(obj).to.have.property("a").that.equals(1)
  if hasProp then
    descend(self, "." .. tostring(name))
    self.value = actualVal
  end
  return self
end

local function includesCheck(self, expected)
  local target = self.value
  local ok = false

  if type(target) == "string" and type(expected) == "string" then
    ok = string.find(target, expected, 1, true) ~= nil
  elseif type(target) == "table" then
    if isArray(target) then
      for _, item in ipairs(target) do
        if self.flags.deep then
          if deepEqual(item, expected) then ok = true break end
        else
          if item == expected then ok = true break end
        end
      end
    elseif type(expected) == "table" then
      -- object subset check: every key/value in `expected` must match in target
      ok = true
      for k, v in pairs(expected) do
        local tv = target[k]
        local matches = self.flags.deep and deepEqual(tv, v) or tv == v
        if not matches then
          ok = false
          break
        end
      end
      -- .strict additionally forbids extra keys in target that aren't part
      -- of `expected` -- turns the subset check into an exact shape match.
      if ok and self.flags.strict then
        for k in pairs(target) do
          if expected[k] == nil then
            ok = false
            break
          end
        end
      end
    end
  end
  return ok
end

function Assertion.include(self, expected)
  return assertThat(
    self, includesCheck(self, expected),
    EXPECTED .. "@{deep}@{strict}include @{exp}",
    nil,
    { exp = inspect(expected) }
  )
end
Assertion.contain = Assertion.include
Assertion.includes = Assertion.include
Assertion.contains = Assertion.include

function Assertion.throw(self, matcher)
  local fn = self.value
  if type(fn) ~= "function" then
    error("expected a function to test for throw(), got " .. typeName(fn), 3)
  end

  local ok, err = pcall(fn)
  local threw = not ok
  local matches = true

  if threw and matcher ~= nil then
    if type(matcher) == "string" then
      matches = string.find(tostring(err), matcher, 1, true) ~= nil
    else
      matches = err == matcher
    end
  end

  local posTemplate
  local extra = {}
  if matcher ~= nil then
    extra.exp = inspect(matcher)
    posTemplate = "expected function to @{not}throw an error matching @{exp}"
  else
    posTemplate = "expected function to @{not}throw an error"
  end

  -- Chain onto the thrown error/value, e.g. expect(fn).to.throw().and... (future methods)
  if threw then
    self.value = err
  end

  return assertThat(self, threw and matches, posTemplate, nil, extra)
end

-- .fail([matcher]) -- succeeds when the *immediately preceding step in the
-- same chain* failed (an assertion that didn't hold, or literally any
-- other Lua error raised while running that step) -- and fails otherwise.
-- Formalizes the "assert that this assertion fails" pattern this
-- library's own specs used to hand-roll via an ad-hoc `expectAssertionFails`
-- helper, directly as a chain step:
--   chai.suite(function()
--     expect(5).to.equal(6).fail()              -- passes: .equal(6) failed
--     expect(5).to.equal(5).fail()               -- fails: .equal(5) passed, nothing to catch
--     expect(5).to.equal(6).fail("equal 6")      -- also checks the caught message
--   end)
--
-- This only works inside a chai.suite(...): that's what makes a failing
-- step *not* raise a real Lua error the instant it happens, so there's
-- something left for .fail() to look at afterwards. Outside a suite, the
-- preceding assertion (if it fails) unwinds the whole expression before
-- .fail() is ever reached, same as any other chain word would be -- so
-- .fail() used there always reports having nothing to catch.
--
-- Like .throw(), self.value becomes the caught message once there is one,
-- so you can keep chaining onto it: .fail().that.match("boom")
function Assertion.fail(self, matcher)
  local caught = self.__pendingFailure
  local didFail = caught ~= nil
  local matches = true

  if didFail and matcher ~= nil then
    if type(matcher) == "string" then
      matches = string.find(tostring(caught), matcher, 1, true) ~= nil
    else
      matches = caught == matcher
    end
  end

  if didFail then
    self.value = caught
  end

  local posTemplate
  local extra = {}
  if not didFail then
    posTemplate = self.__chain
      and "expected the previous assertion in this chain to @{not}fail, but it passed"
      or "expected the previous assertion in this chain to @{not}fail, but .fail() only catches"
        .. " failures inside a chai.suite(...) block (outside one, a failing assertion raises"
        .. " immediately and never reaches .fail())"
  elseif matcher ~= nil then
    extra.exp = inspect(matcher)
    if matches then
      posTemplate = "expected the previous failure to @{not}match @{exp}"
    else
      posTemplate = "expected the previous failure to @{not}match @{exp} (got: @{act})"
    end
  else
    posTemplate = "expected the previous assertion to @{not}fail"
  end

  return assertThat(self, didFail and matches, posTemplate, nil, extra)
end

-- ---------- string matching ----------

-- .match(pattern) / .matches(pattern) -- self.value must be a string;
-- `pattern` is a Lua pattern by default. With .strict, it's instead
-- matched as a literal substring (no pattern magic characters) -- the
-- same "strict = more literal, less magic" idea .property()'s path
-- resolution and .include()'s exact-shape check already use. .deep has no
-- meaningful analogue for a single string, so it's deliberately not
-- supported here.
function Assertion.match(self, pattern)
  if type(self.value) ~= "string" then
    error("expected a string to test with .match(), got " .. typeName(self.value), 3)
  end
  local plain = self.flags.strict
  local verb = plain and "match @{exp} as a literal substring" or "match the pattern @{exp}"
  return assertThat(
    self, string.find(self.value, pattern, 1, plain) ~= nil,
    EXPECTED .. verb,
    nil,
    { exp = inspect(pattern) }
  )
end
Assertion.matches = Assertion.match

local function requireNumber(self, label)
  if type(self.value) ~= "number" then
    error(string.format("expected %s to be a number (required for .%s)", inspect(self.value), label), 3)
  end
end

function Assertion.above(self, n)
  requireNumber(self, "above")
  return assertThat(
    self, self.value > n,
    EXPECTED .. "be above @{exp}",
    nil,
    { exp = inspect(n) }
  )
end
Assertion.gt = Assertion.above
Assertion.greaterThan = Assertion.above

function Assertion.least(self, n)
  requireNumber(self, "least")
  return assertThat(
    self, self.value >= n,
    EXPECTED .. "be at least @{exp}",
    nil,
    { exp = inspect(n) }
  )
end
Assertion.gte = Assertion.least

function Assertion.below(self, n)
  requireNumber(self, "below")
  return assertThat(
    self, self.value < n,
    EXPECTED .. "be below @{exp}",
    nil,
    { exp = inspect(n) }
  )
end
Assertion.lt = Assertion.below
Assertion.lessThan = Assertion.below

function Assertion.most(self, n)
  requireNumber(self, "most")
  return assertThat(
    self, self.value <= n,
    EXPECTED .. "be at most @{exp}",
    nil,
    { exp = inspect(n) }
  )
end
Assertion.lte = Assertion.most

function Assertion.within(self, min, max)
  requireNumber(self, "within")
  return assertThat(
    self, self.value >= min and self.value <= max,
    EXPECTED .. "be within @{min}..@{max}",
    nil,
    { min = inspect(min), max = inspect(max) }
  )
end

-- .closeTo(expected, precision) / .approximately(...) -- checks the value
-- against `expected` to `precision` decimal places (default 2), same
-- convention as Jest's toBeCloseTo: tolerance is half of one unit at that
-- precision (10^-precision / 2), so e.g. precision=2 tolerates being off
-- by up to 0.005 -- the two numbers "round to the same value" at that
-- many decimal places. Chosen over a raw +/- delta because "how many
-- decimal places do I actually care about" is usually the more natural
-- thing to reach for when comparing floats (avoiding float noise like
-- 0.1 + 0.2 ~= 0.3) than picking an absolute tolerance by hand.
function Assertion.closeTo(self, expected, precision)
  requireNumber(self, "closeTo")
  precision = precision or 2
  local tolerance = 0.5 * 10 ^ (-precision)
  return assertThat(
    self, math.abs(self.value - expected) < tolerance,
    EXPECTED .. "be close to @{exp} (within @{precision} decimal place(s))",
    nil,
    { exp = inspect(expected), precision = precision }
  )
end
Assertion.approximately = Assertion.closeTo

-- ---------- table/string utilities ----------

-- .length(n) / .lengthOf(n) -- table/string length via Lua's `#`. Like
-- .property(), chains onto the resulting value afterwards, and `n` is
-- optional for that reason -- .length() alone just re-targets self.value
-- to the length (always "passes"), so `.length().above(2)` works the same
-- way `.property("x").that.equals(1)` does. .deep/.strict don't apply to a
-- plain count, so they're deliberately not supported here.
function Assertion.length(self, n)
  local target = self.value
  if type(target) ~= "string" and type(target) ~= "table" then
    error("expected a string or table to test with .length()/.lengthOf(), got " .. typeName(target), 3)
  end
  local len = #target
  descend(self, ".length")
  local extra = { self = selfToken(self) } -- snapshot before self.value is re-targeted below
  self.value = len -- chain onto the length, like .property() chains onto its value

  if n ~= nil then
    extra.exp = inspect(n)
  end

  return assertThat(
    self, n == nil or len == n,
    EXPECTED .. "have length @{exp}",
    nil,
    extra
  )
end
Assertion.lengthOf = Assertion.length

-- .keys(...) -- table has all of the given keys. Plain .keys(...) is a
-- subset check (extra keys in the table are fine, mirroring .include's
-- default); .strict.keys(...) requires an exact match (no extra keys) --
-- same "strict = exact shape, not just subset" convention as .include.
-- .deep doesn't add anything here (key *names* aren't deep-compared), so
-- it's deliberately not supported.
function Assertion.keys(self, ...)
  local target = self.value
  if type(target) ~= "table" then
    error("expected a table to test with .keys(), got " .. typeName(target), 3)
  end
  local expectedKeys = { ... }

  local ok = true
  for _, k in ipairs(expectedKeys) do
    if target[k] == nil then
      ok = false
      break
    end
  end

  if ok and self.flags.strict then
    local expectedSet = {}
    for _, k in ipairs(expectedKeys) do
      expectedSet[k] = true
    end
    for k in pairs(target) do
      if not expectedSet[k] then
        ok = false
        break
      end
    end
  end

  return assertThat(
    self, ok,
    EXPECTED .. "@{strict}have keys @{exp}",
    nil,
    { exp = inspect(expectedKeys) }
  )
end

-- .empty() -- string has zero length, or table has no keys at all (uses
-- next(), not #, so { a = 1 } correctly counts as non-empty even though
-- its array part length is 0).
function Assertion.empty(self)
  local target = self.value
  local ok
  if type(target) == "string" then
    ok = (#target == 0)
  elseif type(target) == "table" then
    ok = (next(target) == nil)
  else
    error("expected a string or table to test with .empty(), got " .. typeName(target), 3)
  end
  return assertThat(
    self, ok,
    EXPECTED .. "be empty",
    nil,
    {}
  )
end

-- ---------- misc ----------

-- .satisfy(predicate) -- generic escape hatch: passes when predicate(value)
-- returns anything truthy. A bug in `predicate` itself (a Lua error, not a
-- falsy return) is NOT caught here -- it propagates like any other bug
-- would, same as e.g. a typo'd chain word blowing up elsewhere; only the
-- predicate's *return value* is what .satisfy() itself is judging.
function Assertion.satisfy(self, predicate)
  if type(predicate) ~= "function" then
    error("expected a function (predicate) for .satisfy(), got " .. typeName(predicate), 3)
  end
  return assertThat(
    self, predicate(self.value) and true or false,
    EXPECTED .. "satisfy the given predicate",
    nil,
    {}
  )
end

-- .oneOf(list) / .deep.oneOf(list) -- self.value must equal (== by
-- default, deepEqual with .deep) at least one element of `list`. .strict
-- doesn't add anything here (there's no subset/shape concept for a single
-- value), so it's deliberately not supported.
function Assertion.oneOf(self, list)
  if type(list) ~= "table" then
    error("expected a table (list of allowed values) for .oneOf(), got " .. typeName(list), 3)
  end
  local ok = false
  for _, candidate in ipairs(list) do
    local matches
    if self.flags.deep then
      matches = deepEqual(self.value, candidate)
    else
      matches = self.value == candidate
    end
    if matches then
      ok = true
      break
    end
  end
  return assertThat(
    self, ok,
    EXPECTED .. "be @{deep}one of @{exp}",
    nil,
    { exp = inspect(list) }
  )
end

-- ---------- spies ----------
-- (Spy itself -- M.spy/M.spyOn, the wrapper's __call, etc. -- now lives in
-- chai/spy.lua entirely; these are just the assertions that read it.)

local function isSpy(v)
  local mt = type(v) == "table" and getmetatable(v)
  -- TableWatch (chai.watch()) also has .calls (method calls recorded on
  -- the watched table), in the same { n, ..., seq, threw, error } shape
  -- as a plain Spy -- so .called()/.calledOnce()/.calledTimes()/
  -- .calledWith()/.threw()/.calledBefore()/.calledAfter() all work
  -- against it unchanged, no extra code needed here beyond this type check.
  return mt == Spy or mt == TableWatch
end

local function requireSpy(self, label)
  if not isSpy(self.value) then
    error(
      string.format(
        "expected a chai.spy(...)/chai.spyOn(...)/chai.watch(...) to test with .%s, got %s",
        label, inspect(self.value)
      ),
      3
    )
  end
end

-- TableWatch only (not plain Spy -- Spy has no .mutations/.reads).
local function requireWatch(self, label)
  if type(self.value) ~= "table" or getmetatable(self.value) ~= TableWatch then
    error(
      string.format("expected a chai.watch(...) table to test with .%s, got %s", label, inspect(self.value)),
      3
    )
  end
end

-- Compares one recorded call's arguments against `expected`, positionally.
-- Matches one recorded mutation/read/call entry against an optional key
-- filter. `key == nil` means "any key" (used by the bare forms like
-- .mutated()/.read()/.called() with no key argument).
local function keyMatches(entry, key)
  return key == nil or entry.key == key
end

-- Deep-compares each argument when .deep was used, `==` otherwise -- same
-- convention as the rest of the library.
local function callMatches(call, expected, deep)
  local n = math.max(call.n, #expected)
  for i = 1, n do
    local a, b = call[i], expected[i]
    local same = deep and deepEqual(a, b) or a == b
    if not same then
      return false
    end
  end
  return true
end

function Assertion.called(self, key)
  requireSpy(self, "called")
  local count = 0
  for _, call in ipairs(self.value.calls) do
    if keyMatches(call, key) then count = count + 1 end
  end
  return assertThat(
    self, count > 0,
    key ~= nil
      and (EXPECTED .. "have had method @{prop} called")
      or (EXPECTED .. "have been called"),
    nil,
    { prop = inspect(key) }
  )
end

function Assertion.calledOnce(self)
  requireSpy(self, "calledOnce")
  local count = #self.value.calls
  return assertThat(
    self, count == 1,
    EXPECTED .. "have been called exactly once (was called @{count} time(s))",
    nil,
    { count = count }
  )
end

function Assertion.calledTimes(self, n, key)
  requireSpy(self, "calledTimes")
  local count = 0
  for _, call in ipairs(self.value.calls) do
    if keyMatches(call, key) then count = count + 1 end
  end
  return assertThat(
    self, count == n,
    key ~= nil
      and (EXPECTED .. "have had method @{prop} called @{exp} time(s) (was called @{count} time(s))")
      or (EXPECTED .. "have been called @{exp} time(s) (was called @{count} time(s))"),
    nil,
    { exp = inspect(n), count = count, prop = inspect(key) }
  )
end

-- .calledWith(...) / .deep.calledWith(...) -- true if *any* recorded call's
-- arguments match `...` positionally (== by default, deepEqual with .deep).
function Assertion.calledWith(self, ...)
  requireSpy(self, "calledWith")
  local expected = { n = select("#", ...), ... }
  local matched = false
  for _, call in ipairs(self.value.calls) do
    if callMatches(call, expected, self.flags.deep) then
      matched = true
      break
    end
  end
  -- Display-only copy without the bookkeeping `n` field, so @{exp} renders
  -- as a clean "[ 5, 6 ]" instead of dumping { n: 2, 1: 5, 2: 6 }.
  local display = {}
  for i = 1, expected.n do
    display[i] = expected[i]
  end
  return assertThat(
    self, matched,
    EXPECTED .. "have been @{deep}called with @{exp}",
    nil,
    { exp = inspect(display) }
  )
end

-- .calledOnWith(key, ...) -- like .calledWith(...), but only considers
-- calls to a specific method -- relevant for chai.watch() proxies, where
-- multiple methods on the SAME watched table share one .calls list
-- (each entry's .key records which method was invoked; plain chai.spy()
-- calls have no such key, so this never matches anything on a plain Spy
-- unless key is explicitly nil, which .calledWith() already covers).
function Assertion.calledOnWith(self, key, ...)
  requireSpy(self, "calledOnWith")
  local expected = { n = select("#", ...), ... }
  local matched = false
  for _, call in ipairs(self.value.calls) do
    if keyMatches(call, key) and callMatches(call, expected, self.flags.deep) then
      matched = true
      break
    end
  end
  local display = {}
  for i = 1, expected.n do
    display[i] = expected[i]
  end
  return assertThat(
    self, matched,
    EXPECTED .. "have had method @{prop} @{deep}called with @{exp}",
    nil,
    { exp = inspect(display), prop = inspect(key) }
  )
end

-- .threw([matcher]) -- did the wrapped function raise an error on *any*
-- recorded call? matcher works like .throw()'s (substring or exact value).
-- Only meaningful for spies wrapping a real function (chai.spy() with no
-- argument never has anything to throw).
function Assertion.threw(self, matcher)
  requireSpy(self, "threw")
  local caught = nil
  for _, call in ipairs(self.value.calls) do
    if call.threw then
      caught = call.error
      break
    end
  end
  local didThrow = caught ~= nil
  local matches = true
  if didThrow and matcher ~= nil then
    if type(matcher) == "string" then
      matches = string.find(tostring(caught), matcher, 1, true) ~= nil
    else
      matches = caught == matcher
    end
  end
  local posTemplate
  local extra = {}
  if matcher ~= nil then
    extra.exp = inspect(matcher)
    posTemplate = didThrow
      and EXPECTED .. "have thrown a message matching @{exp} (got: @{act})"
      or EXPECTED .. "have thrown a message matching @{exp}"
  else
    posTemplate = EXPECTED .. "have thrown"
  end
  if didThrow then
    extra.act = inspect(caught)
  end
  return assertThat(self, didThrow and matches, posTemplate, nil, extra)
end

-- .calledBefore(otherSpy) / .calledAfter(otherSpy) -- compares each spy's
-- *earliest* recorded call against the other's, using a global call
-- counter shared by every spy (see spyCallSequence above) so calls made
-- through entirely different spies still have a well-defined order.
-- Both spies must have been called at least once.
local function firstCallSeq(spy)
  local first = spy.calls[1]
  return first and first.seq
end

function Assertion.calledBefore(self, other)
  requireSpy(self, "calledBefore")
  if not isSpy(other) then
    error("expected a chai.spy(...)/chai.spyOn(...) as the argument to .calledBefore(), got " .. inspect(other), 3)
  end
  local a, b = firstCallSeq(self.value), firstCallSeq(other)
  return assertThat(
    self, a ~= nil and b ~= nil and a < b,
    EXPECTED .. "have been called before @{exp}",
    nil,
    { exp = inspect(other) }
  )
end

function Assertion.calledAfter(self, other)
  requireSpy(self, "calledAfter")
  if not isSpy(other) then
    error("expected a chai.spy(...)/chai.spyOn(...) as the argument to .calledAfter(), got " .. inspect(other), 3)
  end
  local a, b = firstCallSeq(self.value), firstCallSeq(other)
  return assertThat(
    self, a ~= nil and b ~= nil and a > b,
    EXPECTED .. "have been called after @{exp}",
    nil,
    { exp = inspect(other) }
  )
end

-- ---------- table watch (self.value must be a chai.watch(...) proxy) ----------
-- (TableWatch itself -- chai.watch(), the __index/__newindex proxy, etc. --
-- lives entirely in chai/spy.lua; these are just the assertions that read
-- its .mutations/.reads lists. .calls -- i.e. .called()/.calledWith()/etc.
-- above -- already works against a watch() proxy too, via isSpy() accepting
-- both Spy and TableWatch; only .mutations/.reads need their own methods
-- here, since plain Spy has neither.)

function Assertion.mutated(self, key)
  requireWatch(self, "mutated")
  local count = 0
  for _, m in ipairs(self.value.mutations) do
    if keyMatches(m, key) then count = count + 1 end
  end
  local exp = key ~= nil and (" property " .. inspect(key)) or ""
  return assertThat(
    self, count > 0,
    EXPECTED .. "have had@{exp} mutated",
    nil,
    { exp = exp }
  )
end

function Assertion.mutatedTimes(self, n, key)
  requireWatch(self, "mutatedTimes")
  local count = 0
  for _, m in ipairs(self.value.mutations) do
    if keyMatches(m, key) then count = count + 1 end
  end
  local propSuffix = key ~= nil and (" property " .. inspect(key)) or ""
  return assertThat(
    self, count == n,
    EXPECTED .. "have had@{prop} mutated @{exp} time(s) (was mutated @{count} time(s))",
    nil,
    { exp = inspect(n), count = count, prop = propSuffix }
  )
end

-- .mutatedFrom(old [, key]) -- true if any recorded mutation's oldValue
-- matches `old` (== by default, deepEqual with .deep), optionally
-- restricted to a specific key. Mirrors .calledWith()'s "any recorded
-- entry matches" semantics.
function Assertion.mutatedFrom(self, old, key)
  requireWatch(self, "mutatedFrom")
  local deep = self.flags.deep
  local matched = false
  for _, m in ipairs(self.value.mutations) do
    if keyMatches(m, key) then
      local same = deep and deepEqual(m.oldValue, old) or m.oldValue == old
      if same then matched = true break end
    end
  end
  local propSuffix = key ~= nil and (" property " .. inspect(key)) or ""
  return assertThat(
    self, matched,
    EXPECTED .. "have had@{prop} mutated @{deep}from @{exp}",
    nil,
    { exp = inspect(old), prop = propSuffix }
  )
end

-- .mutatedTo(new [, key]) -- same idea, checks newValue instead of oldValue.
function Assertion.mutatedTo(self, new, key)
  requireWatch(self, "mutatedTo")
  local deep = self.flags.deep
  local matched = false
  for _, m in ipairs(self.value.mutations) do
    if keyMatches(m, key) then
      local same = deep and deepEqual(m.newValue, new) or m.newValue == new
      if same then matched = true break end
    end
  end
  local propSuffix = key ~= nil and (" property " .. inspect(key)) or ""
  return assertThat(
    self, matched,
    EXPECTED .. "have had@{prop} mutated @{deep}to @{exp}",
    nil,
    { exp = inspect(new), prop = propSuffix }
  )
end

-- .mutatedFromTo(old, new [, key]) -- stricter than .mutatedFrom(old) +
-- .mutatedTo(new) run separately: those two can each match a DIFFERENT
-- mutation entry (e.g. old matched entry #1's oldValue, new matched
-- entry #3's newValue, even though neither entry alone went old->new).
-- This requires BOTH oldValue and newValue to match on the SAME recorded
-- mutation -- i.e. asserts a single write actually changed the value
-- from `old` to `new`, not just that both values appeared somewhere in
-- the history.
function Assertion.mutatedFromTo(self, old, new, key)
  requireWatch(self, "mutatedFromTo")
  local deep = self.flags.deep
  local matched = false
  for _, m in ipairs(self.value.mutations) do
    if keyMatches(m, key) then
      local sameOld = deep and deepEqual(m.oldValue, old) or m.oldValue == old
      local sameNew = deep and deepEqual(m.newValue, new) or m.newValue == new
      if sameOld and sameNew then matched = true break end
    end
  end
  local propSuffix = key ~= nil and (" property " .. inspect(key)) or ""
  return assertThat(
    self, matched,
    EXPECTED .. "have had@{prop} mutated @{deep}from @{expOld} to @{expNew}",
    nil,
    { expOld = inspect(old), expNew = inspect(new), prop = propSuffix }
  )
end

function Assertion.read(self, key)
  requireWatch(self, "read")
  local count = 0
  for _, r in ipairs(self.value.reads) do
    if keyMatches(r, key) then count = count + 1 end
  end
  local exp = key ~= nil and (" property " .. inspect(key)) or ""
  return assertThat(
    self, count > 0,
    EXPECTED .. "have had@{exp} read",
    nil,
    { exp = exp }
  )
end

function Assertion.readTimes(self, n, key)
  requireWatch(self, "readTimes")
  local count = 0
  for _, r in ipairs(self.value.reads) do
    if keyMatches(r, key) then count = count + 1 end
  end
  local propSuffix = key ~= nil and (" property " .. inspect(key)) or ""
  return assertThat(
    self, count == n,
    EXPECTED .. "have had@{prop} read @{exp} time(s) (was read @{count} time(s))",
    nil,
    { exp = inspect(n), count = count, prop = propSuffix }
  )
end

-- .each/.every ("all") and .any -- run the *rest of the chain* against
-- every element of a table, as if you'd written expect(element)... once
-- per element. See the .each/.every/.any accessors and the dispatcher
-- below for how this gets wired into the normal method-call flow.
--
-- self.value itself is never touched by this -- only the per-element
-- forks are -- so .each/.any don't chain onto anything themselves (there's
-- no single derived value to chain onto, unlike .property()/.length()).
--
-- Forks are built once (lazily, on the first assertion call after
-- .each/.every/.any) and then reused for every subsequent call in the
-- chain, exactly like a real expect(element) would keep its own state
-- across .property()/.deep/etc. Once a fork fails, it *stays* failed for
-- the rest of this .each/.any usage (its recorded message is carried
-- forward instead of re-running further steps on it) -- the same
-- short-circuit-on-failure behavior a normal chain has, just per element.
local function runEach(self, method, args)
  if not self.__eachForks then
    local target = self.value
    if type(target) ~= "table" then
      error("expected a table for .each/.every/.any, got " .. typeName(target), 3)
    end
    self.__eachForks = {}
    self.__eachOrder = {}
    for i, elem in ipairs(target) do
      local name = self.name and (self.name .. "[" .. tostring(i) .. "]") or nil
      self.__eachForks[i] = setmetatable({ value = elem, name = name, flags = {} }, Assertion)
      table.insert(self.__eachOrder, i)
    end
  end

  -- Same snapshot-then-apply idea as the suite dispatcher: whatever
  -- not/deep/strict were active for *this* call apply to every fork's
  -- invocation of `method`, not just whichever fork happens to run first.
  local negate, deep, strict = self.flags.negate, self.flags.deep, self.flags.strict
  self.flags.negate, self.flags.deep, self.flags.strict = false, false, false

  local failures = {}
  local passedCount = 0

  for _, i in ipairs(self.__eachOrder) do
    local fork = self.__eachForks[i]
    if fork.__eachFailed then
      table.insert(failures, { index = i, message = fork.__eachFailedMessage })
    else
      fork.flags.negate, fork.flags.deep, fork.flags.strict = negate, deep, strict
      local ok, err = pcall(method, fork, unpack(args))
      if ok then
        passedCount = passedCount + 1
      else
        fork.__eachFailed = true
        fork.__eachFailedMessage = err
        table.insert(failures, { index = i, message = err })
      end
    end
  end

  if self.flags.each == "any" then
    if passedCount > 0 then
      return self
    end
    local lines = {}
    for _, f in ipairs(failures) do
      table.insert(lines, string.format("  [%s] %s", tostring(f.index), tostring(f.message)))
    end
    error(
      "expected at least one element to pass, but all failed:\n" .. table.concat(lines, "\n"),
      3
    )
  end

  -- "all"/.each/.every
  if #failures == 0 then
    return self
  end
  if #failures == 1 then
    error(failures[1].message, 0)
  end
  local lines = {}
  for _, f in ipairs(failures) do
    table.insert(lines, string.format("  [%s] %s", tostring(f.index), tostring(f.message)))
  end
  error(
    string.format("%d of %d elements failed:\n%s", #failures, #self.__eachOrder, table.concat(lines, "\n")),
    3
  )
end

Assertion.__index = function(self, key)
  -- NOTE: `not` is a reserved word in Lua, so `expect(x).to.not.equal(y)`
  -- cannot be parsed with dot syntax (Lua's grammar forbids reserved words
  -- as a field name after `.`). The table lookup itself works fine either
  -- way, so use one of:
  --   expect(x).to["not"].equal(y)   -- bracket syntax, closest to chai
  --   expect(x).to.Not.equal(y)      -- capitalized alias, reads nicely
  if key == "not" or key == "Not" then
    self.flags.negate = not self.flags.negate
    return self
  end
  if key == "deep" then
    self.flags.deep = true
    return self
  end
  if key == "strict" then
    self.flags.strict = true
    return self
  end
  if key == "each" or key == "every" then
    self.flags.each = "all"
    return self
  end
  if key == "any" then
    self.flags.each = "any"
    return self
  end
  if CHAIN_WORDS[key] then
    return self
  end

  local method = Assertion[key]
  if method then
    return function(...)
      local args = { ... }
      -- .each/.every ("all") or .any fans this call out across one
      -- persistent per-element fork per table entry, instead of running
      -- `method` against self.value directly -- see runEach() above.
      -- Excluded: .fail() is about *this chain's own* previous step, not
      -- per-element checking, so it always runs against self directly
      -- even while .each/.any is active (fanning it out would have it
      -- read each fork's own -- always empty -- __pendingFailure instead).
      local runStep
      if self.flags.each and method ~= Assertion.fail then
        runStep = function() return runEach(self, method, args) end
      else
        runStep = function() return method(self, unpack(args)) end
      end

      if self.__chain then
        -- Inside a Suite: don't run the check now. The tricky part is
        -- .not/.deep/.strict -- normally assertThat() consumes+resets them
        -- the instant the assertion runs, so "one modifier applies to the
        -- next call only" holds. Here nothing runs yet, so we must
        -- snapshot the current flags right now and reset the live flags
        -- ourselves (exactly what assertThat would have done), otherwise
        -- a later .Not/.deep/.strict further down the same chain would
        -- retroactively flip an earlier, already-queued assertion before
        -- either of them has actually been evaluated. (.each/.any is
        -- deliberately NOT part of this snapshot -- unlike the others it's
        -- meant to persist across the rest of the chain, not just the
        -- next call; see the .each/.every/.any accessors above.)
        local negate, deep, strict = self.flags.negate, self.flags.deep, self.flags.strict
        self.flags.negate = false
        self.flags.deep = false
        self.flags.strict = false
        -- Steps are {isFail, run} tables rather than bare functions so the
        -- chain runner (see runChain below) can tell .fail() apart from
        -- everything else: a normal failing step aborts the rest of the
        -- chain as before, but a failing step followed by .fail() doesn't
        -- -- .fail() is specifically meant to catch that failure.
        table.insert(self.__chain.steps, {
          isFail = (method == Assertion.fail),
          run = function()
            self.flags.negate = negate
            self.flags.deep = deep
            self.flags.strict = strict
            return runStep()
          end,
        })
        return self
      end
      return runStep()
    end
  end

  return nil
end

return Assertion

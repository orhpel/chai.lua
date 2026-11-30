-- chai_fail_match_spec.lua
-- Run with: lua chai_fail_match_spec.lua
--
-- Covers: .fail() (catches the previous chain step's failure), .match()/
-- .matches() string assertions (with .strict = literal substring), and
-- the @{deep}/@{strict} message tokens.

local chai = require("chai")
local expect = chai.expect

local passed, failed = 0, 0

local function test(name, fn)
  local ok, err = pcall(fn)
  if ok then
    passed = passed + 1
    print(string.format("  PASS  %s", name))
  else
    failed = failed + 1
    print(string.format("  FAIL  %s\n        %s", name, tostring(err)))
  end
end

local function expectAssertionFails(fn)
  local ok, err = pcall(fn)
  if ok then
    error("expected the assertion to fail, but it passed", 2)
  end
  return err
end

print("== .fail(): catches the previous step's failure ==")
test("passes when the previous assertion in the chain failed", function()
  chai.suite(function()
    expect(5).to.equal(6).fail()
  end)
end)
test("fails when the previous assertion in the chain actually passed", function()
  local err = expectAssertionFails(function()
    chai.suite(function()
      expect(5).to.equal(5).fail()
    end)
  end)
  if not tostring(err):find("but it passed", 1, true) then
    error("expected a 'but it passed' message, got: " .. tostring(err))
  end
end)
test("catches ANY error from the previous step, not just a normal mismatch", function()
  chai.suite(function()
    -- .above() on a non-number raises a plain Lua error (see requireNumber),
    -- not a normal assertThat()-templated assertion failure -- .fail()
    -- should catch that too, since the request was "any error, not just
    -- a regular assertion failure".
    expect("not a number").to.be.above(5).fail()
  end)
end)
test("with a matcher, also checks the caught message", function()
  chai.suite(function()
    expect(5).to.equal(6).fail("equal 6")
  end)
end)
test("a matcher that doesn't match the caught message still fails, showing what was actually caught", function()
  local err = expectAssertionFails(function()
    chai.suite(function()
      expect(5).to.equal(6).fail("something else entirely")
    end)
  end)
  if not tostring(err):find("equal 6", 1, true) then
    error("expected the actually-caught message to show up as context, got: " .. tostring(err))
  end
end)
test("chains onto the caught message afterwards", function()
  chai.suite(function()
    expect(5).to.equal(6).fail().that.match("equal 6")
  end)
end)
test("used outside a suite, always reports nothing to catch (documented limitation)", function()
  local err = expectAssertionFails(function()
    expect(5).to.equal(5).fail() -- immediate mode: .fail() itself runs immediately, nothing precedes it
  end)
  if not tostring(err):find("chai.suite", 1, true) then
    error("expected a hint about needing chai.suite(...), got: " .. tostring(err))
  end
end)
test("a failing step NOT immediately followed by .fail() still aborts the rest of that chain as before", function()
  local err = expectAssertionFails(function()
    chai.suite(function()
      expect(5).to.equal(6).equal(7) -- first fails, second is a normal step (not .fail()) -> chain aborts
    end)
  end)
  if not tostring(err):find("equal 6", 1, true) then
    error("expected the first failure's message, got: " .. tostring(err))
  end
end)
test("other independent chains in the suite are unaffected by a .fail() elsewhere", function()
  chai.suite(function()
    expect(5).to.equal(6).fail() -- passes via .fail()
    expect(10).to.equal(10)      -- independent, still just passes normally
  end)
end)

print("\n== .match()/.matches(): Lua-pattern (or literal, with .strict) string matching ==")
test("matches a Lua pattern by default", function()
  expect("hello world").to.match("w%a+d")
end)
test("fails when the pattern doesn't match", function()
  expectAssertionFails(function()
    expect("hello world").to.match("^bye")
  end)
end)
test("with .strict, magic pattern characters are treated literally", function()
  -- "a.b" as a Lua pattern would match "aXb" for any X (since "." is "any char");
  -- as a literal (.strict) substring, it must match the dot exactly.
  expect("a.b").to.strict.match("a.b")
  expectAssertionFails(function()
    expect("aXb").to.strict.match("a.b")
  end)
end)
test("without .strict, '.' really is pattern-any-char (sanity check for the test above)", function()
  expect("aXb").to.match("a.b")
end)
test(".matches is an alias for .match", function()
  expect("hello").to.matches("^h")
end)
test(".not.match negates as usual (bracket syntax, since 'not' is reserved)", function()
  expect("hello").to["not"].match("^bye")
end)

print("\n== @{deep}/@{strict} tokens show up in messages when relevant ==")
test("equal: plain failure doesn't mention 'deeply'", function()
  local err = expectAssertionFails(function() expect(5).to.equal(6) end)
  if tostring(err):find("deeply", 1, true) then
    error("did not expect 'deeply' in a non-deep failure, got: " .. tostring(err))
  end
end)
test("equal: .deep failure mentions 'deeply equal'", function()
  local err = expectAssertionFails(function()
    expect({1, 2}).to.deep.equal({1, 3})
  end)
  if not tostring(err):find("deeply equal", 1, true) then
    error("expected 'deeply equal' in the message, got: " .. tostring(err))
  end
end)
test("include: strict failure mentions 'strictly include'", function()
  local err = expectAssertionFails(function()
    expect({ a = 1, b = 2 }).to.strict.include({ a = 1 })
  end)
  if not tostring(err):find("strictly include", 1, true) then
    error("expected 'strictly include' in the message, got: " .. tostring(err))
  end
end)
test("include: deep + strict together compose ('deeply strictly include')", function()
  local err = expectAssertionFails(function()
    expect({ a = { 1, 2 }, b = 2 }).to.deep.strict.include({ a = { 1, 9 } })
  end)
  if not tostring(err):find("deeply strictly include", 1, true) then
    error("expected both tokens composed in the message, got: " .. tostring(err))
  end
end)

print(string.format("\n%d passed, %d failed", passed, failed))
if failed > 0 then os.exit(1) end

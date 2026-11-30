-- chai_strict_spec.lua
-- Run with: lua chai_strict_spec.lua
--
-- Covers: .deep.property("a.b.c") path resolution (incl. numeric segments
-- for array indices), and the .strict modifier for property-path errors
-- and object-subset include/contain checks.

local expect = require("chai").expect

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

print("== deep.property: dot-separated paths ==")
test("resolves a nested string path", function()
  local data = { user = { address = { city = "Berlin" } } }
  expect(data).to.deep.property("user.address.city", "Berlin")
end)
test("chains onto the resolved value, just like a plain .property", function()
  local data = { user = { address = { city = "Berlin" } } }
  expect(data).to.deep.property("user.address.city").that.equals("Berlin")
end)
test("numeric path segments index into arrays (tonumber() check)", function()
  local data = { users = { { name = "Ada" }, { name = "Grace" } } }
  expect(data).to.deep.property("users.2.name", "Grace")
end)
test("a plain (non-deep) .property does NOT treat '.' as a path separator", function()
  -- literal key "a.b", not a nested lookup -- backwards compatible with
  -- the pre-existing, non-deep .property() behavior.
  local data = { ["a.b"] = 42 }
  expect(data).to.have.property("a.b", 42)
end)
test("a missing final segment is just 'not found', same as a normal missing property", function()
  local data = { user = { address = {} } }
  expectAssertionFails(function()
    expect(data).to.deep.property("user.address.city")
  end)
end)

print("\n== strict: broken deep paths ==")
test("without strict, a structurally broken path is just 'not found'", function()
  local data = { user = "Ada" } -- user is a string, not a table
  local err = expectAssertionFails(function()
    expect(data).to.deep.property("user.address.city")
  end)
  if not tostring(err):find("have property", 1, true) then
    error("expected a normal 'have property' assertion failure, got: " .. tostring(err))
  end
end)
test("with strict, a structurally broken path raises immediately", function()
  local data = { user = "Ada" }
  local err = expectAssertionFails(function()
    expect(data).to.deep.strict.property("user.address.city")
  end)
  if not tostring(err):find("cannot resolve property path", 1, true) then
    error("expected a path-resolution error, got: " .. tostring(err))
  end
end)
test("strict still passes fine when the path resolves correctly", function()
  local data = { user = { address = { city = "Berlin" } } }
  expect(data).to.deep.strict.property("user.address.city", "Berlin")
end)

print("\n== strict: exact-shape include/contain ==")
test("without strict, extra keys in target are fine (pure subset)", function()
  expect({ a = 1, b = 2, c = 3 }).to.include({ a = 1 })
end)
test("with strict, extra keys in target make it fail (exact shape)", function()
  expectAssertionFails(function()
    expect({ a = 1, b = 2, c = 3 }).to.strict.include({ a = 1 })
  end)
end)
test("with strict, an exact match still passes", function()
  expect({ a = 1, b = 2 }).to.strict.include({ a = 1, b = 2 })
end)
test("strict failure message mentions 'strictly include'", function()
  local err = expectAssertionFails(function()
    expect({ a = 1, b = 2 }).to.strict.include({ a = 1 })
  end)
  if not tostring(err):find("strictly include", 1, true) then
    error("expected 'strictly include' in the message, got: " .. tostring(err))
  end
end)

print("\n== strict + suite: flag snapshot fix applies here too ==")
test("a later .strict on the same chain doesn't retroactively affect an earlier queued check", function()
  local chai = require("chai")
  chai.suite(function()
    expect({ a = 1, b = 2 }).to.include({ a = 1 }) -- non-strict subset check, should pass
    expect({ a = 1, b = 2 }).to.strict.include({ a = 1, b = 2 }) -- separate chain, unaffected
  end)
end)

print(string.format("\n%d passed, %d failed", passed, failed))
if failed > 0 then os.exit(1) end

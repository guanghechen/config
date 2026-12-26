local harness = require("__test__.support.harness")
local bootstrap = require("__test__.support.bootstrap")
local t = harness.new()
local native = bootstrap.with_native(t)

---@param language                      string
---@param lines                         string[]
---@return yoz.pairs.Document
local function parse(language, lines)
  local document = native.pairs.new(language, 4)
  document:edit(0, 0, lines)
  return document
end

t:test("filetypes map to blink.pairs' languages", function()
  t.assert_eq("javascript", native.pairs.language("typescriptreact"))
  t.assert_eq("latex", native.pairs.language("tex"))
  t.assert_eq("lua", native.pairs.language("lua"))
  t.assert_nil(native.pairs.language("sh"))
  t.assert_error(function()
    native.pairs.new("sh", 4)
  end, "unknown pairs language")
end)

t:test("an edit that changes the state entering later lines retokenizes them", function()
  local document = parse("c", { "int a;", "f(x);", "g(y);" })
  t.assert_same({ 1, 1, 2, 0, 1, 3, 4, 0, 2, 1, 2, 0, 2, 3, 4, 0 }, document:highlights(0, 0, 3, 0))
  document:edit(0, 1, { "/* int a;" })
  t.assert_same({}, document:highlights(0, 0, 3, 0))
  t.assert_eq("block_comment", document:inside(2, 0))
  document:edit(2, 3, { "g(y); */" })
  -- The comment closes on the last line and pairs with its opening.
  t.assert_same({ 0, 0, 2, 2, 6, 2 }, { document:surrounding_pair(2, 6) })
end)

t:test("highlights pack the delimiters of a range with their heights and -1 when unmatched", function()
  local document = parse("lua", { "f(a[1], {", "})", ")" })
  t.assert_same(
    { 0, 1, 2, 0, 0, 3, 4, 1, 0, 5, 6, 1, 0, 8, 9, 1, 1, 0, 1, 1, 1, 1, 2, 0, 2, 0, 1, -1 },
    document:highlights(0, 0, 3, 0)
  )
  t.assert_same({ 1, 0, 1, 1, 1, 1, 2, 0 }, document:highlights(1, 0, 2, 0))
  -- A long line contributes only the columns of the range.
  t.assert_same({ 0, 3, 4, 1, 0, 5, 6, 1 }, document:highlights(0, 3, 0, 8))
  t.assert_same({ 0, 8, 9, 1, 1, 0, 1, 1 }, document:highlights(0, 6, 1, 1))
end)

t:test("pair queries give both ends of a pair, or where an unmatched delimiter is", function()
  local document = parse("lua", { "--[[ a", "]] f(x) y) (z" })
  -- Row, column and length of the opening, then of the closing: on a token its own pair, off any the pair around.
  t.assert_same({ 0, 0, 4, 1, 0, 2 }, { document:surrounding_pair(0, 0) })
  t.assert_same({ 1, 4, 1, 1, 6, 1 }, { document:surrounding_pair(1, 5) })
  t.assert_nil(document:surrounding_pair(1, 9))
  t.assert_same({ 1, 9 }, { document:unmatched_closing_after("(", ")", 1, 8) })
  t.assert_same({ 1, 11 }, { document:unmatched_opening_before("(", ")", 1, 13) })
  t.assert_nil(document:unmatched_opening_before("(", ")", 1, 11))
end)

t:test("inside names the string, comment or span around a position", function()
  local document = parse("lua", { 'f("a", x) -- c', "y = [[C:\\]] .. g(z)" })
  t.assert_eq("string", document:inside(0, 3))
  t.assert_nil(document:inside(0, 5))
  t.assert_eq("line_comment", document:inside(0, 12))
  t.assert_eq("block_string", document:inside(1, 6))
  t.assert_nil(document:inside(1, 17))
end)

t:test("a new document never reuses the revision of another", function()
  local first = parse("lua", { "f()" })
  local second = parse("lua", { "f()" })
  t.assert_true(second:revision() > first:revision())
  local revision = second:revision()
  second:edit(0, 1, { "g()" })
  t.assert_true(second:revision() > revision)
end)

t:run()

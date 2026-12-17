local layout = require("era.dressing.treesitter_context.layout")
local t = require("__test__.support.harness").new()

---@param first                         integer
---@param last                          integer
---@param srow                          ?integer
---@return era.dressing.treesitter_context.ICandidate
local function candidate(first, last, srow)
  return { first = first, last = last, srow = srow }
end

t:test("ranges whose first row is above the topline join outermost first", function()
  t.assert_same({ 2, 10 }, layout.select({ candidate(2, 2), candidate(10, 10) }, 5), "rows")
end)

t:test("of two ranges on one row the inner one stays", function()
  t.assert_same({ 5 }, layout.select({ candidate(5, 7), candidate(5, 5) }, 5), "inner range")
end)

t:test("a range starting on a row the context covers joins, one below it does not", function()
  t.assert_same({ 2, 3, 40 }, layout.select({ candidate(2, 3), candidate(40, 40, 1) }, 5), "covered by two rows")
  t.assert_same({ 2, 3 }, layout.select({ candidate(2, 3), candidate(41, 41, 2) }, 5), "on the first free row")
end)

t:test("only rows within the height limit cover a range", function()
  -- Three rows are picked but one is shown, so the range on screen row 1 stays in view.
  t.assert_same({ 2 }, layout.select({ candidate(2, 4), candidate(40, 40, 1) }, 1), "rows")
end)

t:test("rows beyond the limit are cut from the outermost range, which keeps its first lines", function()
  t.assert_same({ 5, 10 }, layout.select({ candidate(1, 1), candidate(5, 6), candidate(10, 10) }, 2), "outer cut")
  t.assert_same({ 1, 2 }, layout.select({ candidate(1, 5) }, 2), "first lines")
end)

t:test("no rows fit without room above the cursor", function()
  t.assert_same({}, layout.select({ candidate(1, 1), candidate(3, 3) }, 0), "rows")
end)

t:run()

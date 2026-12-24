local t = require("__test__.support.harness").new()
require("__test__.support.bootstrap").with_global(t, "stl", {
  fn = { equals_shallow = require("stl.fn").equals_shallow },
  c = {
    CircularQueue = require("stl.c.circular_queue"),
    History = require("stl.c.history"),
  },
})
local InputHistory = require("stl.c.input_history")

t:test("push: moves a repeated input to the top", function()
  local history = InputHistory.new({ name = "input", capacity = 5 })
  history:push("a")
  history:push("b")
  history:push("a")
  t.assert_same({ "b", "a" }, history:dump().stack, "inputs")
  t.assert_eq("a", (history:present()), "present input")
  t.assert_eq("input -> stl.c.input_history", history.fullname, "fullname")
end)

t:test("fork: returns an InputHistory that keeps deduplicating", function()
  local history = InputHistory.new({ name = "input", capacity = 5 })
  history:push("a")
  history:push("b")
  local fork = history:fork({ name = "fork" })
  fork:push("a")
  t.assert_true(getmetatable(fork) == InputHistory, "fork class")
  t.assert_eq("fork -> stl.c.input_history", fork.fullname, "fork fullname")
  t.assert_same({ "b", "a" }, fork:dump().stack, "fork inputs")
  t.assert_same({ "a", "b" }, history:dump().stack, "source inputs")
end)

t:test("deserialize: returns an InputHistory that keeps deduplicating", function()
  local history = InputHistory.deserialize({
    name = "restored",
    capacity = 5,
    data = { present = 2, stack = { "x", "y" } },
  })
  history:push("x")
  t.assert_true(getmetatable(history) == InputHistory, "restored class")
  t.assert_eq("restored -> stl.c.input_history", history.fullname, "restored fullname")
  t.assert_same({ "y", "x" }, history:dump().stack, "restored inputs")
end)

t:run()

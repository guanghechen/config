local harness = require("__test__.support.harness")
require("ark.bootstrap").setup()

local t = harness.new()
local Tree = assert(loadfile("lua/era/dressing/whichkey/tree.lua"))()

t:test("a proxy group lists the mappings under its proxy prefix whatever its case", function()
  local bufnr = t:buffer(nil, { current = true })
  vim.keymap.set("n", "<C-w>X1", "<Nop>", { buf = bufnr, desc = "proxied window key" })
  local tree = Tree.new()
  Tree.add(tree, { "gw", group = "window", proxy = "<c-w>" })

  local child = Tree.get_children(tree, "gw", "n")["X1"]
  t.assert_eq("proxied window key", child and child.desc, "proxied child")
  t.assert_eq("gwX1", child and child.lhs, "child keys")
end)

t:run()

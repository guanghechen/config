local t = require("__test__.support.harness").new()
local bootstrap = require("__test__.support.bootstrap")
bootstrap.with_native(t)
local reports = bootstrap.with_reporter(t)
local picker = require("__test__.specs.era._support.picker")
local support = require("__test__.specs.ux.treeview._support.treeview")

t:test("a step back folds the expanded row itself, otherwise its parent row, and recurses on request", function()
  local source = require("era.view.result_source").new("root", { label = "root" })
  source:insert("root", "dir", { label = "dir" })
  source:insert("dir", "sub", { label = "sub" })
  source:insert("sub", "leaf", { label = "leaf" })
  source:insert("root", "top", { label = "top" })
  local tree = picker.result_tree(t, "native results", source)
  for _, key in ipairs({ "root", "dir", "sub" }) do
    tree:insert(key, { nodetype = "container" })
  end
  for _, key in ipairs({ "leaf", "top" }) do
    tree:insert(key, { nodetype = "leaf" })
  end
  support.applied(tree:publish({ mode = "tree", rootuuid = "root" }))
  local id = function(key)
    return tree._data:source():id(key)
  end
  ---@param key                         string
  ---@param recursive                   boolean
  ---@return integer|nil
  ---@return yoz.ux.treeview.Frame
  local function step_back(key, recursive)
    local row = tree:collapse_or_parent(key, recursive)
    return row, support.applied(tree:ready()).frame
  end

  local row, frame = step_back("leaf", false)
  t.assert_eq(frame:position(id("sub")), row, "a leaf moves onto its parent")
  t.assert_false(frame:flags(id("sub")).expanded)
  t.assert_true(frame:flags(id("dir")).expanded)

  row, frame = step_back("sub", false)
  t.assert_eq(frame:position(id("dir")), row, "a collapsed row folds its parent")
  t.assert_false(frame:flags(id("dir")).expanded)

  tree:collapse("dir", "expand", true)
  support.applied(tree:ready())
  row, frame = step_back("dir", true)
  t.assert_nil(row, "an expanded row folds itself in place")
  t.assert_false(frame:flags(id("dir")).expanded)
  t.assert_false(frame:flags(id("sub")).expanded, "a recursive step back folds the descendants")

  t.assert_nil(step_back("top", false), "a top-level row has no parent row below the display root")
  t.assert_same({}, reports.error)
end)

t:run()

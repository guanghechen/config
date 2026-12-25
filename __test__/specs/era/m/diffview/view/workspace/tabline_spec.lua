require("ark.bootstrap").setup()
local t = require("__test__.support.harness").new()
local diffview = require("__test__.specs.era.m.diffview._support.diffview")
local tabline = require("era.m.diffview.view.workspace.tabline")

t:test("workspace status marks the fold default and untracked flags with their keys", function()
  diffview.repository(t)
  local session = diffview.open_workspace(t)

  local component = tabline.status_component()
  local context = { tabnr = session.tabnr }
  local text = component.render(component.refresh(context), context, 120)
  t.assert_true(text:find(stl.icon.symbols.flag_fold .. "ᶻ", 1, true) ~= nil, "fold default flag, tz")
  t.assert_true(text:find(stl.icon.symbols.flag_untracked .. "ᵘ", 1, true) ~= nil, "untracked flag, tu")
end)

t:test("the viewtype and compact path buttons flip their flags, render the panes and mark the tabline dirty", function()
  diffview.panel_flags(t, "tree", true)
  diffview.repository(t)
  local session = diffview.open_workspace(t)
  local renders, dirty = 0, 0
  local render_panes = session.render_panes
  t:patch_table(session, "render_panes", function(self)
    renders = renders + 1
    return render_panes(self)
  end)
  t:patch_table(dot.state.status.dirtier_tabline, "mark_dirty", function()
    dirty = dirty + 1
  end)
  local component = tabline.status_component()
  local context = { tabnr = session.tabnr }

  diffview.click(component, context, stl.icon.symbols.flag_tree)
  t.assert_eq("list", dot.context.diffview.flag_panel_viewtype:snapshot(), "the list viewtype")
  diffview.click(component, context, stl.icon.symbols.flag_list)
  -- The tree viewtype alone has compact paths, and shows their button.
  diffview.click(component, context, stl.icon.symbols.flag_fold_empty_path)
  t.assert_false(dot.context.diffview.flag_foldempty:snapshot(), "full paths")
  t.assert_eq(3, renders, "each click renders the panes")
  t.assert_eq(3, dirty, "each click marks the tabline dirty")
end)

t:run()

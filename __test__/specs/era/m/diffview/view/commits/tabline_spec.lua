require("ark.bootstrap").setup()
local t = require("__test__.support.harness").new()
local diffview = require("__test__.specs.era.m.diffview._support.diffview")
local tabline = require("era.m.diffview.view.commits.tabline")

---The display width of statusline `text`.
---@param text                          string
---@return integer
local function display_width(text)
  return vim.api.nvim_eval_statusline(text, {}).width
end

t:test("layout 3 renders status buttons against the left side-by-side pane", function()
  diffview.repository(t)
  local session = diffview.open_log(t, { layout = 3 })

  local component = tabline.status_component()
  local context = { tabnr = session.tabnr }
  local text = component.render(component.refresh(context), context, 120)

  t.assert_true(text:find(stl.icon.symbols.flag_layout_3 .. "₃", 1, true) ~= nil, "layout button")
  t.assert_true(text:find(stl.icon.symbols.flag_fold .. "ᶻ", 1, true) ~= nil, "fold default button, tz")
end)

t:test("the commits pane remains the preferred status width", function()
  diffview.repository(t)
  local session = diffview.open_log(t, { layout = 2 })
  local commits_winnr = assert(session.layout.commits_winnr)
  vim.api.nvim_win_resize(commits_winnr, 10, -1)

  local component = tabline.status_component()
  local context = { tabnr = session.tabnr }
  local snapshot = component.refresh(context)
  local text = component.render(snapshot, context, 120)

  t.assert_eq(commits_winnr, snapshot.winnr, "preferred pane")
  t.assert_true(text:find(stl.icon.git.Git, 1, true) ~= nil, "commit count remains visible")
  t.assert_true(display_width(text) <= vim.api.nvim_win_get_width(commits_winnr), "status width")
end)

t:test("a log without a current commit shows no commit index", function()
  diffview.repository(t)
  local session = diffview.open_log(t, { layout = 1 })
  t.wait_until(function()
    return session.state:get_current_commit() ~= nil
  end, 5000, "the first commit")
  local component = tabline.status_component()
  local context = { tabnr = session.tabnr }
  ---@return string
  local function render()
    return component.render(component.refresh(context), context, 120)
  end

  t.assert_true(render():find(stl.icon.git.Git .. " 1/1", 1, true) ~= nil, "the first commit")
  -- No commit is current while a log loads or when it has none.
  session.state:set_current_commit(nil)
  t.assert_true(render():find(stl.icon.git.Git .. " -/1", 1, true) ~= nil, "no current commit")
end)

t:test("the viewtype and compact path buttons flip their flags, render the panes and mark the tabline dirty", function()
  diffview.panel_flags(t, "tree", true)
  diffview.repository(t)
  local session = diffview.open_log(t, { layout = 5 })
  -- The Filetree has the files of the current commit, so the renders start no load that would outlive the case.
  local commit = session.state:get_commits()[1]
  require("era.m.diffview.view.commits.action").__select_commit_for_filetree__(session, commit)
  t.wait_until(function()
    return commit.files ~= nil
  end, 5000, "the files of the current commit")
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

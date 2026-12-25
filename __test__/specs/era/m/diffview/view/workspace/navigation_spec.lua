require("ark.bootstrap").setup()
local t = require("__test__.support.harness").new()
local diffview = require("__test__.specs.era.m.diffview._support.diffview")
local treeview = require("__test__.specs.ux.treeview._support.treeview")
local fs = require("__test__.support.fs")
local git = require("__test__.support.git")
local action = require("era.m.diffview.view.workspace.action")
local commits_view = require("era.m.diffview.view.commits.view")
local tree = require("era.m.diffview.pane.tree")
local workspace_view = require("era.m.diffview.view.workspace.view")

---@class era.m.diffview.test.INavigationRepository
---@field edited                         ?string[] Committed, then edited.
---@field staged                         ?string[] Edited files that are also staged.
---@field untracked                      ?string[]

---Opens the workspace on a repository shaped by `opts`.
---@param opts                          era.m.diffview.test.INavigationRepository
---@return era.m.diffview.WorkspaceSession
---@return string root
local function open(opts)
  local files = {} ---@type table<string, string[]>
  for _, path in ipairs(opts.edited or {}) do
    files[path] = { "base" }
  end
  local root = diffview.committed(t, files)
  for _, path in ipairs(opts.edited or {}) do
    fs.write(root .. "/" .. path, { "changed" })
  end
  if opts.staged then git.run(root, vim.list_extend({ "add", "--" }, opts.staged)) end
  for _, path in ipairs(opts.untracked or {}) do
    fs.write(root .. "/" .. path, { "new" })
  end
  return diffview.open_workspace(t), root
end

---Records the previews opened for the rest of the case instead of opening them.
---@return era.m.diffview.IFileEntry[]
local function record_previews()
  local opened = {} ---@type era.m.diffview.IFileEntry[]
  t:patch_table(workspace_view, "open_entry", function(_, entry)
    opened[#opened + 1] = entry
  end)
  return opened
end

---Records the last row identity the Changes trees are asked to focus.
---@param session                       era.m.diffview.WorkspaceSession
---@return { key: string|nil }
local function record_tree_focus(session)
  local focus = { key = nil }
  for _, stage_type in ipairs({ "staged", "unstaged" }) do
    local owner = session.state:get_tree(stage_type)
    local focus_key = owner.focus_key
    t:patch_table(owner, "focus_key", function(self, key, ...)
      focus.key = key
      return focus_key(self, key, ...)
    end)
  end
  return focus
end

---Makes `path` in `stage_type` the current entry, leaving the cursor where it is.
---@param session                       era.m.diffview.WorkspaceSession
---@param path                          string
---@param stage_type                    "staged"|"unstaged"
---@return nil
local function set_current(session, path, stage_type)
  session.state:set_current_entry(assert(session.state:find_entry(path, stage_type)))
end

---@param session                       era.m.diffview.WorkspaceSession
---@return string|nil
local function current(session)
  local entry = session.state:get_current_entry()
  return entry and (entry.stage_type .. ":" .. entry.filepath)
end

t:test("hiding untracked files selects the first remaining rendered entry", function()
  local flag_untracked = dot.context.diffview.flag_untracked
  local initial = flag_untracked:snapshot() ---@type boolean
  t:defer(function()
    flag_untracked:next(initial)
  end)
  flag_untracked:next(true)
  local session = open({ edited = { "dir/hidden.lua", "tracked.lua" }, untracked = { "new.lua" } })
  diffview.collapse(t, session, "unstaged", "dir", "dir/hidden.lua")
  set_current(session, "new.lua", "unstaged")
  local opened = record_previews()
  local dirty = 0
  t:patch_table(dot.state.status.dirtier_tabline, "mark_dirty", function()
    dirty = dirty + 1
  end)

  action.toggle_untracked(session)

  t.assert_false(flag_untracked:snapshot(), "untracked visibility")
  t.assert_eq("unstaged:tracked.lua", current(session), "remaining selection")
  t.assert_eq("tracked.lua", opened[1] and opened[1].filepath, "remaining preview")
  t.assert_eq(1, dirty, "tabline dirtied")
end)

t:test("hiding untracked files while History previews moves the Changes selection without the preview", function()
  local flag_untracked = dot.context.diffview.flag_untracked
  local initial = flag_untracked:snapshot() ---@type boolean
  t:defer(function()
    flag_untracked:next(initial)
  end)
  flag_untracked:next(true)
  local session = open({ edited = { "tracked.lua" }, untracked = { "new.lua" } })
  set_current(session, "new.lua", "unstaged")
  session.history:begin_preview()
  local opened = record_previews()
  local cleared = 0
  t:patch_table(workspace_view, "clear_sbs", function()
    cleared = cleared + 1
  end)

  action.toggle_untracked(session)

  t.assert_eq("unstaged:tracked.lua", current(session), "remaining selection")
  t.assert_eq(0, #opened, "Changes previews opened")
  t.assert_eq(0, cleared, "previews cleared")
  t.assert_eq("history", session.layout.preview_source)
end)

t:test("cross-pane navigation follows visible changes order and wraps", function()
  local session = open({ edited = { "a.lua", "b.lua", "collapsed/hidden.lua" }, staged = { "a.lua" } })
  diffview.collapse(t, session, "unstaged", "collapsed", "collapsed/hidden.lua")
  set_current(session, "a.lua", "staged")
  diffview.cursor_on(session, "staged", "a.lua")
  local opened = record_previews()
  local focus = record_tree_focus(session)
  local staged_winnr = session.layout.changes.staged.winnr
  local unstaged_winnr = session.layout.changes.unstaged.winnr

  action.goto_next_entry(session)
  t.assert_eq("unstaged:b.lua", current(session), "next visible entry")
  t.assert_eq(unstaged_winnr, vim.api.nvim_get_current_win(), "next pane")
  t.assert_eq(tree.key(nil, "b.lua", false), focus.key, "next cursor identity")

  action.goto_next_entry(session)
  t.assert_eq("staged:a.lua", current(session), "next wraps")
  t.assert_eq(staged_winnr, vim.api.nvim_get_current_win(), "wrapped pane")
  t.assert_eq(tree.key(nil, "a.lua", false), focus.key, "wrapped cursor identity")

  action.goto_prev_entry(session)
  t.assert_eq("unstaged:b.lua", current(session), "previous wraps")
  t.assert_eq(3, #opened, "preview count")
  t.assert_eq("b.lua", opened[3].filepath, "previous preview")
end)

t:test("navigation skips a hidden current entry without losing direction", function()
  local session = open({ edited = { "a/before.lua", "b/hidden.lua", "c/after.lua" } })
  diffview.collapse(t, session, "unstaged", "b", "b/hidden.lua")
  local opened = record_previews()

  set_current(session, "b/hidden.lua", "unstaged")
  action.goto_next_entry(session)
  t.assert_eq("unstaged:c/after.lua", current(session), "next visible entry after hidden current")

  set_current(session, "b/hidden.lua", "unstaged")
  action.goto_prev_entry(session)
  t.assert_eq("unstaged:a/before.lua", current(session), "previous visible entry before hidden current")
  t.assert_eq(2, #opened, "preview count")
end)

t:test("navigation does not enter entries hidden by the rendered panel", function()
  local session = open({ edited = { "collapsed/hidden.lua" } })
  diffview.collapse(t, session, "unstaged", "collapsed", "collapsed/hidden.lua")
  set_current(session, "collapsed/hidden.lua", "unstaged")
  local opened = record_previews()

  action.goto_next_entry(session)
  t.assert_eq("unstaged:collapsed/hidden.lua", current(session), "selection unchanged")
  t.assert_eq(0, #opened, "no hidden preview")
end)

t:test("reveal expands hidden entry ancestors, focuses the entry, then hides Changes", function()
  local session = open({ edited = { "middle/hidden.lua" } })
  diffview.collapse(t, session, "unstaged", "middle", "middle/hidden.lua")
  set_current(session, "middle/hidden.lua", "unstaged")
  local focus = record_tree_focus(session)
  vim.api.nvim_set_current_win(session.layout.sbs_left_winnr)

  action.reveal(session)
  -- The expansion publishes asynchronously; read the tree once it is ready.
  treeview.await(session.state:get_tree("unstaged"):ready())
  t.assert_false(session.state:is_collapsed("unstaged", "middle"), "ancestor expanded")
  t.assert_eq(session.layout.changes.unstaged.winnr, vim.api.nvim_get_current_win(), "Changes focused")
  t.assert_eq(tree.key(nil, "middle/hidden.lua", false), focus.key, "entry cursor identity")

  action.reveal(session)
  t.assert_nil(session.layout.changes.staged.winnr, "Staged hidden")
  t.assert_nil(session.layout.changes.unstaged.winnr, "Unstaged hidden")
end)

t:test("navigation falls back to state order without a changes panel", function()
  local session = open({ edited = { "a.lua", "b.lua" }, staged = { "a.lua" } })
  set_current(session, "a.lua", "staged")
  workspace_view.hide_changes(session.layout)
  local opened = record_previews()

  action.goto_next_entry(session)
  t.assert_eq("unstaged:b.lua", current(session), "fallback next")
  action.goto_prev_entry(session)
  t.assert_eq("staged:a.lua", current(session), "fallback previous")
  t.assert_eq(2, #opened, "fallback previews")
end)

t:test("goto file preserves a literal POSIX backslash", function()
  if stl.env.IS_WIN then t.skip("a backslash is a path separator on Windows") end
  local relative = "back\\slash.lua"
  local target_tabnr = vim.api.nvim_get_current_tabpage() ---@type integer
  local session, root = open({ edited = { relative } })
  set_current(session, relative, "unstaged")
  local filepath = root .. "/" .. relative

  action.goto_file(session)
  local bufnr = vim.api.nvim_get_current_buf() ---@type integer
  t:defer(function()
    vim.api.nvim_buf_delete(bufnr, { force = true })
  end)

  t.assert_eq(target_tabnr, vim.api.nvim_get_current_tabpage(), "existing tab")
  t.assert_eq(vim.uv.fs_realpath(filepath), vim.api.nvim_buf_get_name(bufnr), "literal filepath")
end)

t:test("goto file in a new tab opens the file in a normal tab of its own", function()
  diffview.normal_tab(t)
  local session, root = open({ edited = { "a.lua" } })
  set_current(session, "a.lua", "unstaged")

  local tabnr, added, bufnr = diffview.open_file(t, function()
    action.goto_file_tab(session)
  end)
  t.assert_true(added, "neither the Diffview tab nor an earlier normal tab")
  t.assert_eq(stl.e.TabTypeEnum.NORMAL, vim.t[tabnr].tabtype, "a normal tab")
  local filepath = assert(vim.uv.fs_realpath(root .. "/a.lua")) ---@type string
  t.assert_eq(vim.uri.from_fname(filepath), vim.uri.from_buf(bufnr), "the file")
end)

t:test("toggle_sidebar restores Changes and History, then focuses the current entry", function()
  local session = open({ edited = { "a.lua" } })
  local calls = {} ---@type string[]
  local function record(target, name, label)
    local original = target[name]
    t:patch_table(target, name, function(...)
      calls[#calls + 1] = type(label) == "function" and label(...) or label
      return original(...)
    end)
  end
  record(workspace_view, "toggle_sidebar", "toggle")
  record(session, "setup_changes", "setup_changes")
  record(workspace_view, "render_changes", "render_changes")
  record(session, "setup_history", "setup_history")
  record(commits_view, "render_commits", function(ctx)
    t.assert_true(ctx == session.history, "the session's History")
    return "render_history"
  end)
  record(workspace_view, "focus_changes", function(_, stage_type)
    return "focus_" .. tostring(stage_type)
  end)

  action.toggle_sidebar(session)
  t.assert_eq("toggle", table.concat(calls, ","), "hiding renders nothing")
  calls = {}
  action.toggle_sidebar(session)
  t.assert_eq(
    "toggle,setup_changes,render_changes,setup_history,render_history,focus_unstaged",
    table.concat(calls, ","),
    "showing restores the sidebar"
  )
end)

t:test("l expands a directory or selects a file, and h collapses a directory or else its parent", function()
  local session = open({ edited = { "dir/a.lua", "dir/sub/b.lua" } })
  local opened = record_previews()
  local winnr = session.layout.changes.unstaged.winnr

  diffview.cursor_on(session, "unstaged", "dir/sub")
  action.collapse_or_parent(session)
  t.wait_until(function()
    return diffview.row(session, "unstaged", "dir/sub/b.lua") == nil
  end, 5000, "h collapses the expanded directory")
  diffview.cursor_on(session, "unstaged", "dir/sub")
  action.collapse_or_parent(session)
  t.assert_eq(
    diffview.row(session, "unstaged", "dir"),
    vim.api.nvim_win_get_cursor(winnr)[1],
    "h then goes to the parent"
  )
  t.wait_until(function()
    return diffview.row(session, "unstaged", "dir/a.lua") == nil
  end, 5000, "h then collapses the parent")

  diffview.cursor_on(session, "unstaged", "dir")
  action.expand_or_select(session)
  action.expand_or_select(session)
  t.wait_until(function()
    return diffview.row(session, "unstaged", "dir/sub") ~= nil
  end, 5000, "l on an expanded directory stays put")
  diffview.cursor_on(session, "unstaged", "dir/sub")
  action.expand_or_select(session)
  t.wait_until(function()
    return diffview.row(session, "unstaged", "dir/sub/b.lua") ~= nil
  end, 5000, "l expands the collapsed directory")
  diffview.cursor_on(session, "unstaged", "dir/a.lua")
  action.expand_or_select(session)
  t.assert_eq("unstaged:dir/a.lua", current(session), "l selects the file")
  t.wait_until(function()
    return #opened == 1
  end, 5000, "l previews the file")
end)

t:test("h typed ahead folds the parent its earlier h leaves collapsed", function()
  local session = open({ edited = { "dir/a.lua", "dir/sub/b.lua" } })
  record_previews()
  local winnr = session.layout.changes.unstaged.winnr
  diffview.cursor_on(session, "unstaged", "dir/sub/b.lua")
  -- Native changes wait here until released, so the second h is typed while the first is still in flight.
  local state = session.state:get_tree("unstaged").state
  local dispatch, releases = state.dispatch, {} ---@type function, fun(value: any)[]
  t:patch_table(state, "dispatch", function(self, ...)
    local held, release = stl.c.Future.new_with_resolver()
    local args = { ... }
    releases[#releases + 1] = release
    return held:then_(function()
      return dispatch(self, unpack(args))
    end)
  end)
  vim.api.nvim_feedkeys("hh", "x", false)
  t.wait_until(function()
    local pending = releases
    releases = {}
    for _, release in ipairs(pending) do
      release(true)
    end
    return diffview.row(session, "unstaged", "dir/a.lua") == nil
  end, 5000, "the second h folds dir")
  t.assert_eq(diffview.row(session, "unstaged", "dir"), vim.api.nvim_win_get_cursor(winnr)[1], "the cursor is on dir")
end)

t:run()
